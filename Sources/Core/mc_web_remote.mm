// 2.9.6 (experimental): the app side of "Chromium in its own process" (option `chromiumOutOfProcess`).
// See mc_web_ipc.h for why and for the wire format. mc_web.mm forwards the mc_web_* API here when the option is
// on; this file never loads the Chromium framework, so PartitionAlloc never becomes HongMix's malloc.
//
// Threads: every mcr_* function runs on the main thread (as the mc_web API). One receive thread reads the host's
// messages: page audio is handed to the input right there (as Chromium's audio thread does in-process), frames /
// status / close go to the main thread in order. A record leaves the table (under g_lock) before its on_closed
// runs, so no audio callback can still be running for it afterwards.
#import <Foundation/Foundation.h>
#import <IOSurface/IOSurface.h>
#include "mc_web.h"
#include "mc_web_ipc.h"
#include <servers/bootstrap.h>
#include <spawn.h>
#include <signal.h>
#include <sys/wait.h>
#include <unistd.h>
#include <atomic>
#include <deque>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

extern char **environ;

// ------------------------------------------------------------------------------------------------
// Shared by app and host.
extern "C" kern_return_t mcw_send(mach_port_t to, uint32_t msgid, uint32_t id, const int32_t *a, int na,
                                  const void *data, uint32_t len, mach_port_t port,
                                  mach_msg_type_name_t disposition, mach_msg_timeout_t timeout) {
    if (to == MACH_PORT_NULL || to == MACH_PORT_DEAD) return MACH_SEND_INVALID_DEST;
    if (len > MCW_MAX_DATA) len = MCW_MAX_DATA;
    size_t size = (sizeof(mcw_msg) + len + 3) & ~(size_t)3;
    // small messages (input events, acks) on the stack; audio / text on the heap
    uint8_t stackBuf[512];
    uint8_t *buf = size <= sizeof(stackBuf) ? stackBuf : (uint8_t *)malloc(size);
    if (!buf) return KERN_RESOURCE_SHORTAGE;
    memset(buf, 0, sizeof(mcw_msg));
    mcw_msg *m = (mcw_msg *)buf;
    m->header.msgh_bits = MACH_MSGH_BITS_SET(MACH_MSG_TYPE_COPY_SEND, 0, 0, MACH_MSGH_BITS_COMPLEX);
    m->header.msgh_size = (mach_msg_size_t)size;
    m->header.msgh_remote_port = to;
    m->header.msgh_local_port = MACH_PORT_NULL;
    m->header.msgh_id = (mach_msg_id_t)msgid;
    m->body.msgh_descriptor_count = 1;
    m->port.name = port;
    m->port.disposition = port == MACH_PORT_NULL ? MACH_MSG_TYPE_COPY_SEND : disposition;
    m->port.type = MACH_MSG_PORT_DESCRIPTOR;
    m->magic = MCW_MAGIC;
    m->pid = getpid();
    m->id = id;
    for (int i = 0; i < na && i < 8; i++) m->a[i] = a[i];
    m->len = len;
    if (len && data) memcpy(m->data, data, len);
    kern_return_t kr = mach_msg(&m->header, MACH_SEND_MSG | MACH_SEND_TIMEOUT, (mach_msg_size_t)size, 0,
                                MACH_PORT_NULL, timeout, MACH_PORT_NULL);
    if (buf != stackBuf) free(buf);
    return kr;
}

static void mcwSetQueueLimit(mach_port_t p) {
    mach_port_limits_t lim = {MACH_PORT_QLIMIT_LARGE};
    mach_port_set_attributes(mach_task_self(), p, MACH_PORT_LIMITS_INFO, (mach_port_info_t)&lim,
                             MACH_PORT_LIMITS_INFO_COUNT);
}

// ------------------------------------------------------------------------------------------------
namespace {

struct Remote {
    uint32_t id = 0;
    mc_web_callbacks cb{};
    std::string url;                 // last URL asked for / reported (reopened with it after a host restart)
    int w = 0, h = 0, fps = 60, transparent = 0, popups = 0;
    bool closing = false;            // the app closed it (main thread)
    bool delivered = false;          // on_closed ran (main thread)
};

std::mutex g_lock;                                     // g_table (receive thread reads it for audio)
std::map<uint32_t, std::shared_ptr<Remote>> g_table;
uint32_t g_nextId = 1;

mach_port_t g_rcv = MACH_PORT_NULL;                    // our receive right (bootstrap name g_name)
std::string g_name;
mach_port_t g_host = MACH_PORT_NULL;                   // send right to the host (main thread)
std::atomic<int> g_pid{0};                             // host process (0 = none)
bool g_ready = false;                                  // HELLO received from g_pid
dispatch_source_t g_exitSource = nil;
std::deque<double> g_restarts;                         // host deaths in the last minute
bool g_gaveUp = false;
bool g_spawnPending = false;
bool g_shutdown = false;

std::string appBundle() { return std::string([[[NSBundle mainBundle] bundlePath] UTF8String]); }
std::string hostPath() {
    return appBundle() + "/Contents/Helpers/HongMix Web Host.app/Contents/MacOS/HongMix Web Host";
}

void send(uint32_t msgid, uint32_t id, std::initializer_list<int32_t> a = {}, const std::string *text = nullptr) {
    if (!g_ready) return;
    std::vector<int32_t> v(a);
    mcw_send(g_host, msgid, id, v.data(), (int)v.size(), text ? text->c_str() : nullptr,
             text ? (uint32_t)text->size() + 1 : 0, MACH_PORT_NULL, MACH_MSG_TYPE_COPY_SEND, 0);
}

void sendOpen(const Remote &r) {
    send(MCW_OPEN, r.id, {r.w, r.h, r.fps, r.transparent, r.popups}, &r.url);
}

// Main thread: the input is done with (closed by the app, or the session ends). Exactly once per record.
void deliverClosed(const std::shared_ptr<Remote> &r) {
    if (r->delivered) return;
    {
        std::lock_guard<std::mutex> l(g_lock);
        g_table.erase(r->id);
    }
    r->delivered = true;
    if (r->cb.on_closed) r->cb.on_closed(r->cb.user);
}

void status(const std::shared_ptr<Remote> &r, int state, const char *msg) {
    if (!r->delivered && !r->closing && r->cb.on_status) r->cb.on_status(r->cb.user, state, msg);
}

std::vector<std::shared_ptr<Remote>> liveRecords() {
    std::vector<std::shared_ptr<Remote>> v;
    std::lock_guard<std::mutex> l(g_lock);
    for (auto &kv : g_table) v.push_back(kv.second);
    return v;
}

void spawnHost();

// Main thread: the host process ended (crash, kill, or never said hello).
void hostEnded(int pid, int wstatus) {
    if (pid != g_pid.load()) return;
    if (g_exitSource) { dispatch_source_cancel(g_exitSource); g_exitSource = nil; }
    if (g_host != MACH_PORT_NULL) { mach_port_deallocate(mach_task_self(), g_host); g_host = MACH_PORT_NULL; }
    g_pid = 0;
    g_ready = false;
    NSLog(@"[mc_web] Chromium host %d ended (status 0x%x)", pid, wstatus);
    if (g_shutdown) return;
    bool anyLive = false;
    for (auto &r : liveRecords()) {
        if (r->closing) deliverClosed(r);          // closed by the app and its host is gone: done
        else anyLive = true;
    }
    if (!anyLive) return;                          // nothing to bring back: the next open starts a host
    double now = CFAbsoluteTimeGetCurrent();
    while (!g_restarts.empty() && now - g_restarts.front() > 60) g_restarts.pop_front();
    g_restarts.push_back(now);
    int n = (int)g_restarts.size();
    if (n > 3) {
        g_gaveUp = true;
        for (auto &r : liveRecords()) status(r, 5, "");
        return;
    }
    std::string attempt = std::to_string(n);
    for (auto &r : liveRecords()) status(r, 4, attempt.c_str());
    g_spawnPending = true;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((1 << (n - 1)) * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        g_spawnPending = false;
        if (!g_shutdown && g_pid.load() == 0) spawnHost();
    });
}

// Receive thread → main thread handlers --------------------------------------------------------------
void onHello(int pid, mach_port_t port) {
    if (pid != g_pid.load() || g_ready) {
        if (port != MACH_PORT_NULL) mach_port_deallocate(mach_task_self(), port);
        return;
    }
    g_host = port;
    g_ready = true;
    for (auto &r : liveRecords())
        if (!r->closing) sendOpen(*r);
}

void onFrame(int pid, uint32_t id, int slot, int w, int h, IOSurfaceRef surf) {
    std::shared_ptr<Remote> r;
    {
        std::lock_guard<std::mutex> l(g_lock);
        auto it = g_table.find(id);
        if (it != g_table.end()) r = it->second;
    }
    if (r && !r->delivered && !r->closing && r->cb.on_frame) r->cb.on_frame(r->cb.user, (void *)surf, w, h);
    CFRelease(surf);
    // the input copied the frame (BrowserInput.engineFrame waits for its GPU copy): the host may reuse the slot
    if (pid == g_pid.load()) send(MCW_FRAME_ACK, id, {slot});
}

void onStatus(int pid, uint32_t id, int state, const std::string &msg) {
    if (pid != g_pid.load()) return;
    std::shared_ptr<Remote> r;
    {
        std::lock_guard<std::mutex> l(g_lock);
        auto it = g_table.find(id);
        if (it != g_table.end()) r = it->second;
    }
    if (!r) return;
    if ((state == 0 || state == 1) && !msg.empty() && msg.compare(0, 5, "__bm:") != 0) r->url = msg;
    status(r, state, msg.c_str());
}

void onClosed(int pid, uint32_t id) {
    if (pid != g_pid.load()) return;
    std::shared_ptr<Remote> r;
    {
        std::lock_guard<std::mutex> l(g_lock);
        auto it = g_table.find(id);
        if (it != g_table.end()) r = it->second;
    }
    if (!r) return;
    if (r->closing) { deliverClosed(r); return; }
    // the host could not open it (or closed it by itself): tell the input, keep the record for a host restart
    status(r, 2, "Chromium (별도 프로세스) 브라우저를 열지 못했습니다");
}

void receiveLoop() {
    uint8_t *buf = (uint8_t *)malloc(MCW_RCV_SIZE);
    for (;;) {
        mach_msg_header_t *hdr = (mach_msg_header_t *)buf;
        kern_return_t kr = mach_msg(hdr, MACH_RCV_MSG, 0, (mach_msg_size_t)MCW_RCV_SIZE, g_rcv,
                                    MACH_MSG_TIMEOUT_NONE, MACH_PORT_NULL);
        if (kr != KERN_SUCCESS) {
            if (kr == MACH_RCV_INVALID_NAME || kr == MACH_RCV_PORT_DIED) break;
            continue;
        }
        mcw_msg *m = (mcw_msg *)buf;
        bool ok = (hdr->msgh_bits & MACH_MSGH_BITS_COMPLEX) && hdr->msgh_size >= sizeof(mcw_msg) &&
                  m->body.msgh_descriptor_count == 1 && m->magic == MCW_MAGIC &&
                  m->len <= hdr->msgh_size - sizeof(mcw_msg);
        if (!ok) { mach_msg_destroy(hdr); continue; }
        mach_port_t port = m->port.name;
        int pid = m->pid;
        uint32_t id = m->id;
        switch (hdr->msgh_id) {
        case MCW_HELLO:
            dispatch_async(dispatch_get_main_queue(), ^{ onHello(pid, port); });
            break;
        case MCW_FRAME: {
            IOSurfaceRef s = port != MACH_PORT_NULL ? IOSurfaceLookupFromMachPort(port) : nullptr;
            if (port != MACH_PORT_NULL) mach_port_deallocate(mach_task_self(), port);
            if (!s) break;
            int slot = m->a[0], w = m->a[1], h = m->a[2];
            dispatch_async(dispatch_get_main_queue(), ^{ onFrame(pid, id, slot, w, h, s); });
            break;
        }
        case MCW_AUDIO: {
            if (port != MACH_PORT_NULL) mach_port_deallocate(mach_task_self(), port);
            int ch = m->a[0], frames = m->a[1], rate = m->a[2];
            if (ch <= 0 || ch > 16 || frames <= 0 || (size_t)ch * frames * sizeof(float) > m->len) break;
            const float *planes[16];
            for (int c = 0; c < ch; c++) planes[c] = (const float *)m->data + (size_t)c * frames;
            std::lock_guard<std::mutex> l(g_lock);        // held during the callback: see the file comment
            auto it = g_table.find(id);
            if (it != g_table.end() && it->second->cb.on_audio)
                it->second->cb.on_audio(it->second->cb.user, planes, ch, frames, rate);
            break;
        }
        case MCW_STATUS: {
            if (port != MACH_PORT_NULL) mach_port_deallocate(mach_task_self(), port);
            std::string text(m->len ? strnlen((const char *)m->data, m->len) : 0, '\0');
            if (!text.empty()) memcpy(&text[0], m->data, text.size());
            int state = m->a[0];
            dispatch_async(dispatch_get_main_queue(), ^{ onStatus(pid, id, state, text); });
            break;
        }
        case MCW_CLOSED:
            if (port != MACH_PORT_NULL) mach_port_deallocate(mach_task_self(), port);
            dispatch_async(dispatch_get_main_queue(), ^{ onClosed(pid, id); });
            break;
        default:
            mach_msg_destroy(hdr);
        }
    }
    free(buf);
}

bool ensurePort() {
    if (g_rcv != MACH_PORT_NULL) return true;
    char name[128];
    snprintf(name, sizeof(name), "com.hongseunghoon.HongMix.webhost.%d", getpid());
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    kern_return_t kr = bootstrap_check_in(bootstrap_port, name, &g_rcv);
#pragma clang diagnostic pop
    if (kr != KERN_SUCCESS) {
        NSLog(@"[mc_web] out-of-process Chromium: bootstrap_check_in failed (%d)", kr);
        g_rcv = MACH_PORT_NULL;
        return false;
    }
    g_name = name;
    mcwSetQueueLimit(g_rcv);
    NSThread *t = [[NSThread alloc] initWithBlock:^{ receiveLoop(); }];
    t.name = @"HongMix Chromium host receive";
    t.qualityOfService = NSQualityOfServiceUserInteractive;
    [t start];
    return true;
}

void spawnHost() {
    if (g_pid.load() != 0 || g_shutdown || !ensurePort()) return;
    std::string exe = hostPath();
    std::string a1 = "--hongmix-web-host=" + g_name;
    std::string a2 = "--hongmix-app-bundle=" + appBundle();
    std::string a3 = "--hongmix-parent=" + std::to_string(getpid());
    char *argv[] = {(char *)exe.c_str(), (char *)a1.c_str(), (char *)a2.c_str(), (char *)a3.c_str(), nullptr};
    posix_spawnattr_t attr;
    posix_spawnattr_init(&attr);
    // only stdin/out/err go to the host: HongMix's sockets and files (NDI, recordings, …) must not stay open in it
    posix_spawnattr_setflags(&attr, POSIX_SPAWN_CLOEXEC_DEFAULT);
    posix_spawn_file_actions_t fa;
    posix_spawn_file_actions_init(&fa);
    for (int fd = 0; fd <= 2; fd++) posix_spawn_file_actions_addinherit_np(&fa, fd);
    pid_t pid = 0;
    int err = posix_spawn(&pid, exe.c_str(), &fa, &attr, argv, environ);
    posix_spawn_file_actions_destroy(&fa);
    posix_spawnattr_destroy(&attr);
    if (err != 0) {
        NSLog(@"[mc_web] out-of-process Chromium: could not start %s (%d)", exe.c_str(), err);
        for (auto &r : liveRecords()) status(r, 2, "Chromium 호스트를 시작하지 못했습니다");
        return;
    }
    g_pid = pid;
    g_ready = false;
    g_exitSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, (uintptr_t)pid, DISPATCH_PROC_EXIT,
                                          dispatch_get_main_queue());
    dispatch_source_set_event_handler(g_exitSource, ^{
        int st = 0;
        waitpid(pid, &st, 0);
        hostEnded(pid, st);
    });
    dispatch_resume(g_exitSource);
    // no hello in 20 s (hung while starting): stop it; the exit handler restarts it
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (g_pid.load() == pid && !g_ready) {
            NSLog(@"[mc_web] Chromium host %d did not start in 20 s, stopping it", pid);
            kill(pid, SIGKILL);
        }
    });
    NSLog(@"[mc_web] Chromium host started (pid %d)", pid);
}

Remote *rec(mc_web *w) { return (Remote *)w; }

}  // namespace

// ------------------------------------------------------------------------------------------------
extern "C" {

int mcr_init(void) {
    g_shutdown = false;
    if (g_pid.load() == 0 && !g_spawnPending) spawnHost();
    return g_pid.load() != 0 || g_spawnPending;
}

void mcr_shutdown(void) {
    g_shutdown = true;
    if (g_ready) send(MCW_SHUTDOWN, 0);
    for (auto &r : liveRecords()) { r->closing = true; deliverClosed(r); }
    int pid = g_pid.load();
    if (pid > 0) {
        if (g_exitSource) { dispatch_source_cancel(g_exitSource); g_exitSource = nil; }
        int st = 0;
        bool gone = false;
        for (int i = 0; i < 100 && !gone; i++) {          // up to 1 s for a clean Chromium shutdown
            if (waitpid(pid, &st, WNOHANG) == pid) gone = true;
            else usleep(10000);
        }
        if (!gone) { kill(pid, SIGKILL); waitpid(pid, &st, 0); }
    }
    g_pid = 0;
    g_ready = false;
    if (g_host != MACH_PORT_NULL) { mach_port_deallocate(mach_task_self(), g_host); g_host = MACH_PORT_NULL; }
}

mc_web *mcr_open(const char *url, int width, int height, int fps, int transparent, int popups,
                 mc_web_callbacks cb) {
    if (g_gaveUp) { g_gaveUp = false; g_restarts.clear(); }   // the operator restarted an input: try again
    auto r = std::make_shared<Remote>();
    r->id = g_nextId++;
    r->cb = cb;
    r->url = url ? url : "about:blank";
    r->w = width;
    r->h = height;
    r->fps = fps > 0 ? (fps > 60 ? 60 : fps) : 60;
    r->transparent = transparent;
    r->popups = popups;
    {
        std::lock_guard<std::mutex> l(g_lock);
        g_table[r->id] = r;
    }
    if (!mcr_init()) {
        std::lock_guard<std::mutex> l(g_lock);
        g_table.erase(r->id);
        if (cb.on_closed) cb.on_closed(cb.user);
        return nullptr;
    }
    if (g_ready) sendOpen(*r);                 // otherwise opened when the host says hello
    return (mc_web *)r.get();
}

void mcr_close(mc_web *w) {
    if (!w) return;
    uint32_t id = rec(w)->id;
    std::shared_ptr<Remote> r;
    {
        std::lock_guard<std::mutex> l(g_lock);
        auto it = g_table.find(id);
        if (it != g_table.end()) r = it->second;
    }
    if (!r || r->closing) return;
    r->closing = true;
    if (g_ready) send(MCW_CLOSE, id);   // the host answers MCW_CLOSED (or dies: hostEnded answers)
    else deliverClosed(r);              // no host, or one still starting: it never got this browser
}

void mcr_simple(mc_web *w, uint32_t msgid, const int32_t *a, int na, const char *text) {
    if (!w) return;
    Remote *r = rec(w);
    if (r->closing || r->delivered) return;
    if (msgid == MCW_NAVIGATE && text) r->url = text;
    if (msgid == MCW_SET_FPS && na > 0) r->fps = a[0] > 60 ? 60 : a[0];
    if (!g_ready) return;
    std::string t = text ? text : "";
    mcw_send(g_host, msgid, r->id, a, na, text ? t.c_str() : nullptr, text ? (uint32_t)t.size() + 1 : 0,
             MACH_PORT_NULL, MACH_MSG_TYPE_COPY_SEND, 0);
}

}  // extern "C"
