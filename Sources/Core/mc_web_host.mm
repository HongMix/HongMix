// 2.9.6 (experimental): "HongMix Web Host" — runs Chromium (CEF) for HongMix in its own process, so Chromium's
// allocator never becomes HongMix's malloc. See mc_web_ipc.h. Started by mc_web_remote.mm; ends with HongMix.
//
// It uses the same in-process engine as HongMix itself (mc_web.mm) and only relays: commands from HongMix call
// mc_web_*; frames are copied on the GPU into a few IOSurfaces of our own (Chromium reuses its surface after the
// callback) and sent as Mach ports; each slot is reused only after HongMix has copied it (MCW_FRAME_ACK).
#import <AppKit/AppKit.h>
#import <IOSurface/IOSurface.h>
#import <Metal/Metal.h>
#include "mc_web.h"
#include "mc_web_ipc.h"
#include <servers/bootstrap.h>
#include <unistd.h>
#include <array>
#include <map>
#include <string>
#include <vector>

namespace {

mach_port_t g_app = MACH_PORT_NULL;      // send right to HongMix (set once, before any browser)
mach_port_t g_rcv = MACH_PORT_NULL;
id<MTLDevice> g_dev = nil;
id<MTLCommandQueue> g_queue = nil;

struct Slot {
    IOSurfaceRef surf = nullptr;
    id<MTLTexture> tex = nil;
    bool busy = false;                   // sent, HongMix has not acked yet
};

struct HostWeb {
    uint32_t bid = 0;                    // browser id (HongMix's)
    mc_web *w = nullptr;
    Slot slots[MCW_FRAME_SLOTS];
    int sw = 0, sh = 0;                  // slot size
    std::vector<std::pair<IOSurfaceRef, id<MTLTexture>>> srcCache;   // Chromium's surfaces we have wrapped
    unsigned dropped = 0;
    ~HostWeb() {
        for (auto &s : slots) if (s.surf) CFRelease(s.surf);
        for (auto &p : srcCache) CFRelease(p.first);
    }
};

std::map<uint32_t, HostWeb *> g_webs;    // main thread

void sendTo(uint32_t msgid, uint32_t id, std::initializer_list<int32_t> a, const void *data, uint32_t len,
            mach_port_t port = MACH_PORT_NULL) {
    std::vector<int32_t> v(a);
    mcw_send(g_app, msgid, id, v.data(), (int)v.size(), data, len, port, MACH_MSG_TYPE_COPY_SEND, 0);
}

IOSurfaceRef makeSurface(int w, int h) {
    NSDictionary *p = @{(id)kIOSurfaceWidth: @(w), (id)kIOSurfaceHeight: @(h), (id)kIOSurfaceBytesPerElement: @4,
                        (id)kIOSurfacePixelFormat: @((uint32_t)'BGRA')};
    return IOSurfaceCreate((__bridge CFDictionaryRef)p);
}

// A free slot of the right size (nil = all in flight: drop this frame, Chromium paints again soon).
Slot *freeSlot(HostWeb *hw, int w, int h) {
    if (hw->sw != w || hw->sh != h) {
        for (auto &s : hw->slots) {
            if (s.busy) continue;            // still with HongMix: replaced when it comes back
            if (s.surf) { CFRelease(s.surf); s.surf = nullptr; }
            s.tex = nil;
        }
        hw->sw = w;
        hw->sh = h;
    }
    for (auto &s : hw->slots) {
        if (s.busy) continue;
        if (s.surf && ((int)IOSurfaceGetWidth(s.surf) != w || (int)IOSurfaceGetHeight(s.surf) != h)) {
            CFRelease(s.surf);
            s.surf = nullptr;
            s.tex = nil;
        }
        if (!s.surf) {
            s.surf = makeSurface(w, h);
            if (!s.surf) return nullptr;
        }
        return &s;
    }
    return nullptr;
}

void sendSlot(HostWeb *hw, Slot *s, int w, int h) {
    mach_port_t port = IOSurfaceCreateMachPort(s->surf);
    if (port == MACH_PORT_NULL) return;
    s->busy = true;
    int slot = (int)(s - hw->slots);
    int32_t a[3] = {slot, w, h};
    kern_return_t kr = mcw_send(g_app, MCW_FRAME, hw->bid, a, 3, nullptr, 0, port,
                                MACH_MSG_TYPE_COPY_SEND, 0);
    mach_port_deallocate(mach_task_self(), port);
    if (kr != KERN_SUCCESS) s->busy = false;
}

// Main thread (CEF UI thread): Chromium's surface is valid only during this call — copy it on the GPU now.
void onFrame(void *user, void *iosurface, int w, int h) {
    HostWeb *hw = (HostWeb *)user;
    if (!g_queue || w <= 0 || h <= 0) return;
    Slot *s = freeSlot(hw, w, h);
    if (!s) { hw->dropped++; return; }
    IOSurfaceRef src = (IOSurfaceRef)iosurface;
    id<MTLTexture> st = nil;
    for (auto &p : hw->srcCache)
        if (p.first == src && (int)p.second.width == w && (int)p.second.height == h) { st = p.second; break; }
    if (!st) {
        MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                     width:w height:h mipmapped:NO];
        d.usage = MTLTextureUsageShaderRead;
        d.storageMode = MTLStorageModeShared;
        st = [g_dev newTextureWithDescriptor:d iosurface:src plane:0];
        if (!st) return;
        // Chromium's pool is a handful of surfaces; more than this = a new pool, start over
        if (hw->srcCache.size() >= 8) {
            for (auto &p : hw->srcCache) CFRelease(p.first);
            hw->srcCache.clear();
        }
        CFRetain(src);
        hw->srcCache.push_back({src, st});
    }
    if (!s->tex) {
        MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                     width:w height:h mipmapped:NO];
        d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
        d.storageMode = MTLStorageModeShared;
        s->tex = [g_dev newTextureWithDescriptor:d iosurface:s->surf plane:0];
        if (!s->tex) return;
    }
    id<MTLCommandBuffer> cmd = [g_queue commandBuffer];
    id<MTLBlitCommandEncoder> blit = [cmd blitCommandEncoder];
    [blit copyFromTexture:st sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0)
               sourceSize:MTLSizeMake(w, h, 1) toTexture:s->tex destinationSlice:0 destinationLevel:0
        destinationOrigin:MTLOriginMake(0, 0, 0)];
    [blit endEncoding];
    [cmd commit];
    [cmd waitUntilCompleted];
    sendSlot(hw, s, w, h);
}

// Main thread: software paint (no GPU path) — copy the pixels into a slot.
void onCPUFrame(void *user, const uint8_t *bgra, int w, int h, int stride) {
    HostWeb *hw = (HostWeb *)user;
    if (w <= 0 || h <= 0) return;
    Slot *s = freeSlot(hw, w, h);
    if (!s) { hw->dropped++; return; }
    if (IOSurfaceLock(s->surf, 0, nullptr) != kIOReturnSuccess) return;
    uint8_t *dst = (uint8_t *)IOSurfaceGetBaseAddress(s->surf);
    size_t dstride = IOSurfaceGetBytesPerRow(s->surf);
    for (int y = 0; y < h; y++) memcpy(dst + y * dstride, bgra + (size_t)y * stride, (size_t)w * 4);
    IOSurfaceUnlock(s->surf, 0, nullptr);
    sendSlot(hw, s, w, h);
}

// Chromium's audio thread: planar float, sent in packets that fit one message.
void onAudio(void *user, const float *const *planes, int channels, int frames, int rate) {
    HostWeb *hw = (HostWeb *)user;
    if (channels <= 0 || channels > 16 || frames <= 0) return;
    int maxFrames = (int)(MCW_MAX_DATA / (sizeof(float) * channels));
    std::vector<float> buf;
    for (int off = 0; off < frames; off += maxFrames) {
        int n = std::min(maxFrames, frames - off);
        buf.resize((size_t)n * channels);
        for (int c = 0; c < channels; c++) memcpy(&buf[(size_t)c * n], planes[c] + off, sizeof(float) * n);
        sendTo(MCW_AUDIO, hw->bid, {channels, n, rate}, buf.data(), (uint32_t)(buf.size() * sizeof(float)));
    }
}

void onStatus(void *user, int state, const char *message) {
    HostWeb *hw = (HostWeb *)user;
    const char *m = message ? message : "";
    sendTo(MCW_STATUS, hw->bid, {state}, m, (uint32_t)strlen(m) + 1);
}

// Any thread, exactly once: the browser is gone — tell HongMix, free the record on the main thread.
void onClosed(void *user) {
    HostWeb *hw = (HostWeb *)user;
    uint32_t id = hw->bid;
    sendTo(MCW_CLOSED, id, {}, nullptr, 0);
    dispatch_async(dispatch_get_main_queue(), ^{
        auto it = g_webs.find(id);
        if (it != g_webs.end() && it->second == hw) g_webs.erase(it);
        delete hw;
    });
}

void handle(uint32_t msgid, uint32_t id, const int32_t *a, const std::string &text) {
    if (msgid == MCW_SHUTDOWN) {
        mc_web_shutdown();
        _exit(0);
    }
    if (msgid == MCW_OPEN) {
        if (g_webs.count(id)) return;
        HostWeb *hw = new HostWeb();
        hw->bid = id;
        g_webs[id] = hw;
        mc_web_callbacks cb{};
        cb.on_frame = onFrame;
        cb.on_cpu_frame = onCPUFrame;
        cb.on_audio = onAudio;
        cb.on_status = onStatus;
        cb.on_closed = onClosed;
        cb.user = hw;
        hw->w = mc_web_open(text.c_str(), a[0], a[1], a[2], a[3], a[4], cb);   // failure → onClosed already ran
        return;
    }
    auto it = g_webs.find(id);
    if (it == g_webs.end()) return;
    HostWeb *hw = it->second;
    if (msgid == MCW_FRAME_ACK) {
        int slot = a[0];
        if (slot >= 0 && slot < MCW_FRAME_SLOTS) hw->slots[slot].busy = false;
        return;
    }
    mc_web *w = hw->w;
    if (!w) return;
    const char *t = text.c_str();
    switch (msgid) {
    case MCW_CLOSE: hw->w = nullptr; mc_web_close(w); break;
    case MCW_NAVIGATE: mc_web_navigate(w, t); break;
    case MCW_RELOAD: mc_web_reload(w); break;
    case MCW_BACK: mc_web_back(w); break;
    case MCW_FORWARD: mc_web_forward(w); break;
    case MCW_SET_FPS: mc_web_set_fps(w, a[0]); break;
    case MCW_EVAL_JS: mc_web_eval_js(w, t); break;
    case MCW_MOUSE_MOVE: mc_web_mouse_move(w, a[0], a[1], a[2], a[3]); break;
    case MCW_MOUSE_BUTTON: mc_web_mouse_button(w, a[0], a[1], a[2], a[3], a[4], a[5]); break;
    case MCW_MOUSE_WHEEL: mc_web_mouse_wheel(w, a[0], a[1], a[2], a[3], a[4]); break;
    case MCW_KEY: mc_web_key(w, a[0], a[1], a[2], (uint16_t)a[3], (uint16_t)a[4], a[5]); break;
    case MCW_FOCUS: mc_web_focus(w, a[0]); break;
    case MCW_IME_SET: mc_web_ime_set_composition(w, t, a[0], a[1]); break;
    case MCW_IME_COMMIT: mc_web_ime_commit(w, t); break;
    case MCW_IME_CANCEL: mc_web_ime_cancel(w); break;
    case MCW_EDIT: mc_web_edit(w, a[0]); break;
    }
}

void receiveLoop() {
    uint8_t *buf = (uint8_t *)malloc(MCW_RCV_SIZE);
    for (;;) {
        mach_msg_header_t *hdr = (mach_msg_header_t *)buf;
        kern_return_t kr = mach_msg(hdr, MACH_RCV_MSG, 0, (mach_msg_size_t)MCW_RCV_SIZE, g_rcv,
                                    MACH_MSG_TIMEOUT_NONE, MACH_PORT_NULL);
        if (kr != KERN_SUCCESS) continue;
        mcw_msg *m = (mcw_msg *)buf;
        bool ok = (hdr->msgh_bits & MACH_MSGH_BITS_COMPLEX) && hdr->msgh_size >= sizeof(mcw_msg) &&
                  m->body.msgh_descriptor_count == 1 && m->magic == MCW_MAGIC &&
                  m->len <= hdr->msgh_size - sizeof(mcw_msg) && m->port.name == MACH_PORT_NULL;
        if (!ok) { mach_msg_destroy(hdr); continue; }
        uint32_t msgid = hdr->msgh_id, id = m->id;
        std::array<int32_t, 8> a;
        memcpy(a.data(), m->a, sizeof(int32_t) * 8);
        std::string text(m->len ? strnlen((const char *)m->data, m->len) : 0, '\0');
        if (!text.empty()) memcpy(&text[0], m->data, text.size());
        dispatch_async(dispatch_get_main_queue(), ^{ handle(msgid, id, a.data(), text); });
    }
}

std::string argValue(int argc, char **argv, const char *key) {
    size_t n = strlen(key);
    for (int i = 1; i < argc; i++)
        if (strncmp(argv[i], key, n) == 0) return std::string(argv[i] + n);
    return "";
}

}  // namespace

extern "C" int mc_web_host_main(int argc, char **argv) {
    @autoreleasepool {
        std::string name = argValue(argc, argv, "--hongmix-web-host=");
        std::string bundle = argValue(argc, argv, "--hongmix-app-bundle=");
        int parent = atoi(argValue(argc, argv, "--hongmix-parent=").c_str());
        if (name.empty() || bundle.empty()) {
            fprintf(stderr, "HongMix Web Host is started by HongMix (option chromiumOutOfProcess).\n");
            return 64;
        }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        if (bootstrap_look_up(bootstrap_port, name.c_str(), &g_app) != KERN_SUCCESS) return 65;
#pragma clang diagnostic pop
        // HongMix ends (or crashes): end too, right away (Chromium's own helpers follow their browser process)
        if (parent > 0) {
            // 3.0.7: kept for good. ARC let go of it at the end of this block, so a crash of HongMix was never noticed and this process
            // and its helpers stayed. On a queue of its own: the main thread may be waiting for the app that is gone.
            static dispatch_source_t ps;
            ps = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, (uintptr_t)parent,
                                        DISPATCH_PROC_EXIT, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
            dispatch_source_set_event_handler(ps, ^{ _exit(0); });
            dispatch_resume(ps);
            if (getppid() != parent) _exit(0);
        }
        Class appClass = NSClassFromString(@"HongMixApplication") ?: [NSApplication class];
        [appClass sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];   // no Dock icon, no menu bar

        g_dev = MTLCreateSystemDefaultDevice();
        g_queue = [g_dev newCommandQueue];
        mc_web_set_app_bundle(bundle.c_str());
        if (!mc_web_preload() || !mc_web_init()) {
            NSLog(@"[mc_web host] Chromium could not start");
            return 70;
        }
        mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &g_rcv);
        mach_port_limits_t lim = {MACH_PORT_QLIMIT_LARGE};
        mach_port_set_attributes(mach_task_self(), g_rcv, MACH_PORT_LIMITS_INFO, (mach_port_info_t)&lim,
                                 MACH_PORT_LIMITS_INFO_COUNT);
        NSThread *t = [[NSThread alloc] initWithBlock:^{ receiveLoop(); }];
        t.qualityOfService = NSQualityOfServiceUserInteractive;
        [t start];
        // hello: hands HongMix a send right to our receive port
        mcw_send(g_app, MCW_HELLO, 0, nullptr, 0, nullptr, 0, g_rcv, MACH_MSG_TYPE_MAKE_SEND, 5000);
        [NSApp run];
    }
    return 0;
}

int main(int argc, char **argv) { return mc_web_host_main(argc, argv); }
