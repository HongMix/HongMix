// NDI send/receive. libndi is loaded at runtime (dlopen) so the app runs without NDI installed.
// Build requires the NDI SDK headers (NDI SDK for Apple: "/Library/NDI SDK for Apple/include").
#include "mc_core.h"
#include "mc_util.h"
#include <CoreVideo/CoreVideo.h>

#include <dlfcn.h>
#include <stdio.h>
#include <string.h>
#include <stdatomic.h>
#include <time.h>
#include <dns_sd.h>
#include <ifaddrs.h>
#include <arpa/inet.h>
#include <sys/select.h>

#if __has_include(<Processing.NDI.Lib.h>)
#define MC_HAVE_NDI 1
#include <Processing.NDI.Lib.h>
#else
#define MC_HAVE_NDI 0
#endif

#if MC_HAVE_NDI

static const NDIlib_v6 *g_ndi = NULL;
static pthread_once_t g_once = PTHREAD_ONCE_INIT;
static char g_version[128] = "NDI 런타임 없음";
static NDIlib_find_instance_t g_finder = NULL;
static pthread_mutex_t g_find_lock = PTHREAD_MUTEX_INITIALIZER;
static char g_extra_ips[1024] = {0};

static void ndi_load_once(void) {
    const char *candidates[12];
    char bundled[1200] = {0};
    int n = 0;
    char envpath[1024] = {0};
    const char *rt = getenv(NDILIB_REDIST_FOLDER);
    if (rt && rt[0]) {
        snprintf(envpath, sizeof(envpath), "%s/%s", rt, NDILIB_LIBRARY_NAME);
        candidates[n++] = envpath;
    }
#ifdef __APPLE__
    {   // copy shipped inside the app (Contents/Frameworks) by make-dmg.sh
        Dl_info info;
        if (dladdr((const void *)&ndi_load_once, &info) && info.dli_fname) {
            char exe[1024];
            snprintf(exe, sizeof(exe), "%s", info.dli_fname);
            char *slash = strrchr(exe, '/');
            if (slash) { *slash = 0; snprintf(bundled, sizeof(bundled), "%s/../Frameworks/libndi.dylib", exe); candidates[n++] = bundled; }
        }
    }
    candidates[n++] = "/Library/NDI SDK for Apple/lib/macOS/libndi.dylib";
    candidates[n++] = "/usr/local/lib/libndi.dylib";
    candidates[n++] = "/opt/homebrew/lib/libndi.dylib";
    candidates[n++] = "/Library/NDI Advanced SDK for Apple/lib/macOS/libndi_advanced.dylib";
#endif
    candidates[n++] = NDILIB_LIBRARY_NAME;  // default search path
    for (int i = 0; i < n && !g_ndi; i++) {
        void *h = dlopen(candidates[i], RTLD_LOCAL | RTLD_LAZY);
        if (!h) continue;
        typedef const NDIlib_v6 *(*load_fn)(void);
        load_fn f = (load_fn)dlsym(h, "NDIlib_v6_load");
        if (!f) f = (load_fn)dlsym(h, "NDIlib_v5_load");
        if (!f) {
            dlclose(h);
            continue;
        }
        const NDIlib_v6 *lib = f();
        if (!lib || !lib->initialize || !lib->initialize()) {
            dlclose(h);
            continue;
        }
        g_ndi = lib;
        snprintf(g_version, sizeof(g_version), "%s", lib->version ? lib->version() : "NDI");
    }
}

int mc_ndi_available(void) {
    pthread_once(&g_once, ndi_load_once);
    return g_ndi != NULL;
}

const char *mc_ndi_version(void) {
    mc_ndi_available();
    return g_version;
}

int mc_ndi_list_sources(char *buf, int bufsize, int wait_ms) {
    if (buf && bufsize > 0) buf[0] = 0;
    if (!mc_ndi_available()) return 0;
    pthread_mutex_lock(&g_find_lock);
    if (!g_finder) {
        NDIlib_find_create_t fc;
        memset(&fc, 0, sizeof(fc));
        fc.show_local_sources = true;
        if (g_extra_ips[0]) fc.p_extra_ips = g_extra_ips;
        g_finder = g_ndi->find_create_v2(&fc);
    }
    int count = 0;
    if (g_finder) {
        if (wait_ms > 0) g_ndi->find_wait_for_sources(g_finder, (uint32_t)wait_ms);
        uint32_t n = 0;
        const NDIlib_source_t *src = g_ndi->find_get_current_sources(g_finder, &n);
        int pos = 0;
        for (uint32_t i = 0; i < n && src; i++) {
            const char *name = src[i].p_ndi_name ? src[i].p_ndi_name : "";
            int len = (int)strlen(name);
            if (buf && pos + len + 2 < bufsize) {
                memcpy(buf + pos, name, len);
                pos += len;
                buf[pos++] = '\n';
                buf[pos] = 0;
            }
            count++;
        }
    }
    pthread_mutex_unlock(&g_find_lock);
    return count;
}

void mc_ndi_set_extra_ips(const char *ips) {
    pthread_mutex_lock(&g_find_lock);
    const char *v = ips ? ips : "";
    if (strcmp(v, g_extra_ips) != 0) {
        snprintf(g_extra_ips, sizeof(g_extra_ips), "%s", v);
        if (g_finder && g_ndi) {
            g_ndi->find_destroy(g_finder);
            g_finder = NULL;
        }
    }
    pthread_mutex_unlock(&g_find_lock);
}

/* ---------------------------- receiver ---------------------------- */

static int64_t mc_now_us_ndi(void) {
    struct timespec ts; clock_gettime(CLOCK_MONOTONIC, &ts);
    return (int64_t)ts.tv_sec * 1000000 + ts.tv_nsec / 1000;
}

struct mc_ndi_recv {
    char *name;
    int low_bw;
    mc_callbacks cb;
    pthread_t thread;
    atomic_int stop;
    atomic_int tally_pgm, tally_pvw, tally_dirty;
    atomic_int link;          // 1 = the NDI connection to the sender is up (even if no new frames arrive)
    atomic_int reconnect;     // 1 = operator asked to reconnect now (mc_ndi_recv_reconnect): skip the backoff
    float *abuf;
    int abuf_frames;
    /* resampler state, carried from block to block as in mc_omt.c (receive thread only) */
    int rs_rate;              // input rate the state belongs to (0 = none yet)
    double rs_pos;            // next output position in input samples, relative to the next block (-1 … 0 = between blocks)
    float rs_prevL, rs_prevR;
    NDIlib_recv_instance_t ptz_inst;   // PTZ: live recv instance (guarded by g_ptz_lock), NULL when not connected
    struct mc_ndi_recv *ptz_next;      // PTZ: registry of open receivers (guarded by g_ptz_lock)
    /* diagnostics (µs, max since the last mc_ndi_recv_diag): video callback time, gap between audio frames */
    atomic_llong diag_video_cb_us, diag_audio_gap_us;
    int64_t last_audio_us;
    /* receive stats (read-only, mc_ndi_recv_get_stats): written by the receive thread only —
       format per video frame (plain atomic stores), SDK counters every 500 ms. Times: mc_now_us_ndi µs. */
    atomic_int st_active, st_conns, st_w, st_h, st_fps_n, st_fps_d, st_q_video, st_q_audio;
    atomic_llong st_v_total, st_v_drop, st_a_total, st_a_drop, st_last_video_us, st_last_drop_us;
};

/* PTZ: open receivers, so the PTZ engine can reach an input's recv instance by NDI source name. */
static pthread_mutex_t g_ptz_lock = PTHREAD_MUTEX_INITIALIZER;
static mc_ndi_recv *g_ptz_list = NULL;

static void ndi_rstatus(mc_ndi_recv *r, int st, const char *msg) {
    if (r->cb.on_status) r->cb.on_status(r->cb.user, st, msg);
}

/* Convert NDI planar float audio to 48k interleaved stereo. Other rates are resampled linearly, continuous over the block
   edges and exactly 48000 output samples per second of input (each block on its own made a small step at every edge). */
static void deliver_ndi_audio(mc_ndi_recv *r, const NDIlib_audio_frame_v3_t *a) {
    if (!r->cb.on_audio || a->no_samples <= 0 || a->no_channels <= 0) return;
    if (a->FourCC != NDIlib_FourCC_audio_type_FLTP) return;
    int in_n = a->no_samples;
    int rate = a->sample_rate > 0 ? a->sample_rate : MC_AUDIO_RATE;
    if (rate < 1000 || rate > 768000) return;
    double step = (double)rate / MC_AUDIO_RATE;          // input samples per output sample
    int cap = (int)((in_n + 2) / step) + 4;
    if (cap > r->abuf_frames) {
        free(r->abuf);
        r->abuf = (float *)malloc((size_t)cap * 2 * sizeof(float));
        r->abuf_frames = r->abuf ? cap : 0;
        if (!r->abuf) return;
    }
    int out_n = 0;
    const float *L = (const float *)a->p_data;
    const float *R = a->no_channels > 1 ? (const float *)(a->p_data + a->channel_stride_in_bytes) : L;
    if (rate == MC_AUDIO_RATE) {
        for (int i = 0; i < in_n; i++) {
            r->abuf[i * 2] = L[i];
            r->abuf[i * 2 + 1] = R[i];
        }
        out_n = in_n;
        r->rs_rate = 0;
    } else {
        double p = r->rs_rate == rate ? r->rs_pos : 0;   // continue where the last block left off
        while (p < in_n - 1 && out_n < cap) {
            int i0 = p < 0 ? -1 : (int)p;
            float t = (float)(p - i0);
            float l0 = i0 < 0 ? r->rs_prevL : L[i0], r0 = i0 < 0 ? r->rs_prevR : R[i0];
            r->abuf[out_n * 2] = l0 + (L[i0 + 1] - l0) * t;
            r->abuf[out_n * 2 + 1] = r0 + (R[i0 + 1] - r0) * t;
            out_n++;
            p += step;
        }
        r->rs_pos = p - in_n;                            // >= -1: between this block's last sample and the next
        r->rs_prevL = L[in_n - 1];
        r->rs_prevR = R[in_n - 1];
        r->rs_rate = rate;
    }
    if (out_n > 0) r->cb.on_audio(r->cb.user, r->abuf, out_n);
}

/// Is this IPv4 address on one of this Mac's own networks?
static int ndi_ip_local(struct in_addr a) {
    struct ifaddrs *ifs = NULL;
    if (getifaddrs(&ifs) != 0) return 0;
    int local = 0;
    for (struct ifaddrs *i = ifs; i && !local; i = i->ifa_next) {
        if (!i->ifa_addr || !i->ifa_netmask || i->ifa_addr->sa_family != AF_INET) continue;
        uint32_t ip = ((struct sockaddr_in *)i->ifa_addr)->sin_addr.s_addr;
        uint32_t mask = ((struct sockaddr_in *)i->ifa_netmask)->sin_addr.s_addr;
        local = (ip & mask) == (a.s_addr & mask);
    }
    freeifaddrs(ifs);
    return local;
}

struct ndi_resolved { char host[256]; uint16_t port; char local[INET_ADDRSTRLEN]; };

static void ndi_resolve_cb(DNSServiceRef sd, DNSServiceFlags fl, uint32_t ifi, DNSServiceErrorType err,
                           const char *full, const char *host, uint16_t port, uint16_t tl, const unsigned char *t,
                           void *ctx) {
    (void)sd; (void)fl; (void)ifi; (void)full; (void)tl; (void)t;
    struct ndi_resolved *r = ctx;
    if (err == kDNSServiceErr_NoError) { snprintf(r->host, sizeof(r->host), "%s", host); r->port = ntohs(port); }
}

static void ndi_addr_cb(DNSServiceRef sd, DNSServiceFlags fl, uint32_t ifi, DNSServiceErrorType err,
                        const char *host, const struct sockaddr *addr, uint32_t ttl, void *ctx) {
    (void)sd; (void)fl; (void)ifi; (void)host; (void)ttl;
    struct ndi_resolved *r = ctx;
    if (err != kDNSServiceErr_NoError || !addr || addr->sa_family != AF_INET || r->local[0]) return;
    struct in_addr a = ((const struct sockaddr_in *)addr)->sin_addr;
    if (ndi_ip_local(a)) inet_ntop(AF_INET, &a, r->local, sizeof(r->local));
}

/// Handles the Bonjour answers that arrive within 100 ms; 0 on a broken query.
static int ndi_dns_step(DNSServiceRef sd) {
    int fd = DNSServiceRefSockFD(sd);
    fd_set rf; FD_ZERO(&rf); FD_SET(fd, &rf);
    struct timeval tv = { 0, 100000 };
    return select(fd + 1, &rf, NULL, NULL, &tv) <= 0 || DNSServiceProcessResult(sd) == kDNSServiceErr_NoError;
}

/// A sender with two networks (camera on cable + its own Wi-Fi) announces both addresses and NDI may pick the
/// one this Mac can't reach (connects only after minutes, by chance). If the finder's address isn't on one of
/// our networks (or the finder doesn't know it yet: right after launch), look the sender up by name (Bonjour,
/// ≤ 2 s) and take an address that is. Returns a new "ip:port" or NULL to keep the original.
static char *ndi_local_url(const char *name, const char *url) {
    if (url) {
        char ip[64]; const char *colon = strrchr(url, ':');
        if (!colon || colon - url >= (long)sizeof(ip)) return NULL;
        memcpy(ip, url, colon - url); ip[colon - url] = 0;
        struct in_addr a;
        if (inet_pton(AF_INET, ip, &a) != 1 || ndi_ip_local(a)) return NULL;
    }
    struct ndi_resolved rs;
    memset(&rs, 0, sizeof(rs));
    DNSServiceRef sd = NULL;
    if (DNSServiceResolve(&sd, 0, 0, name, "_ndi._tcp", "local.", ndi_resolve_cb, &rs) != kDNSServiceErr_NoError)
        return NULL;
    for (int64_t end = mc_now_us() + 1000000; !rs.port && mc_now_us() < end && ndi_dns_step(sd);) {}
    DNSServiceRefDeallocate(sd);
    if (!rs.host[0] || !rs.port) return NULL;
    // every address of that host, until one is on our network (a sender answers with each of its networks)
    if (DNSServiceGetAddrInfo(&sd, 0, 0, kDNSServiceProtocol_IPv4, rs.host, ndi_addr_cb, &rs) != kDNSServiceErr_NoError)
        return NULL;
    for (int64_t end = mc_now_us() + 1000000; !rs.local[0] && mc_now_us() < end && ndi_dns_step(sd);) {}
    DNSServiceRefDeallocate(sd);
    if (!rs.local[0]) return NULL;
    size_t len = strlen(rs.local) + 8;
    char *out = malloc(len);
    if (out) snprintf(out, len, "%s:%u", rs.local, rs.port);
    return out;
}

/// Receiver for r->name at the address the finder knows *now* (works without mDNS / across subnets);
/// looked up again on every reconnect, because a restarted sender usually comes back on another port.
static NDIlib_recv_instance_t ndi_recv_make(mc_ndi_recv *r) {
    NDIlib_source_t src;
    memset(&src, 0, sizeof(src));
    src.p_ndi_name = r->name;
    char *url = NULL;
    pthread_mutex_lock(&g_find_lock);
    if (g_finder) {
        uint32_t n = 0;
        const NDIlib_source_t *list = g_ndi->find_get_current_sources(g_finder, &n);
        for (uint32_t i = 0; i < n && list; i++) {
            if (list[i].p_ndi_name && strcmp(list[i].p_ndi_name, r->name) == 0 && list[i].p_url_address) {
                url = strdup(list[i].p_url_address);
                break;
            }
        }
    }
    pthread_mutex_unlock(&g_find_lock);
    char *better = ndi_local_url(r->name, url);
    // our address only: with the name NDI may still try the sender's other announced address first
    if (better) { free(url); url = better; src.p_ndi_name = NULL; }
    src.p_url_address = url;
    NDIlib_recv_create_v3_t rc;
    memset(&rc, 0, sizeof(rc));
    rc.source_to_connect_to = src;
    // 2.9.6 (option): UYVY for opaque senders — half the bytes of BGRA and no SDK colour conversion; a sender
    // with alpha still arrives as BGRA (the SDK picks per frame), so keys/fills keep their alpha.
    rc.color_format = r->cb.on_video_uyvy ? NDIlib_recv_color_format_UYVY_BGRA : NDIlib_recv_color_format_BGRX_BGRA;
    rc.bandwidth = r->low_bw ? NDIlib_recv_bandwidth_lowest : NDIlib_recv_bandwidth_highest;
    rc.allow_video_fields = false;
    rc.p_ndi_recv_name = "HongMix";
    NDIlib_recv_instance_t recv = g_ndi->recv_create_v3(&rc);
    free(url);
    return recv;
}

static void *ndi_recv_thread(void *arg) {
    mc_ndi_recv *r = (mc_ndi_recv *)arg;
    int retry = 0;   // after the first receiver: say "no signal", not "connecting", on every new one
    /* reconnect after 5 s down, backing off 10 / 20 / 40 s while a slow source (discovery across subnets)
       never connects, so it isn't torn down before it can come up; back to 5 s once frames arrive */
    int64_t retry_us = 5000000;
    int manual = 0;  // the next receiver comes from an operator reconnect: show "connecting"
    while (!atomic_load(&r->stop)) {
        NDIlib_recv_instance_t recv = ndi_recv_make(r);
        if (!recv) {
            ndi_rstatus(r, MC_STATE_ERROR, "NDI 수신기 생성 실패");
            for (int i = 0; i < 10 && !atomic_load(&r->stop); i++) {   // retry in 2 s (at once on a reconnect request)
                if (atomic_exchange(&r->reconnect, 0)) break;
                mc_sleep_us(200000);
            }
            continue;
        }
        pthread_mutex_lock(&g_ptz_lock);   // PTZ: publish the instance for mc_ndi_recv_ptz
        r->ptz_inst = recv;
        pthread_mutex_unlock(&g_ptz_lock);
        atomic_store(&r->tally_dirty, 1);  // a new receiver starts without tally
        r->rs_rate = 0;                    // … and its sound does not continue the old one's
        atomic_store(&r->reconnect, 0);    // this new receiver is the reconnect: drop a request made meanwhile
        ndi_rstatus(r, MC_STATE_CONNECTING, (retry++ && !manual) ? "NDI 신호 없음 — 대기 중" : "NDI 연결 중");
        manual = 0;
        int connected = 0;
        int64_t last_frame = mc_now_us();
        int64_t last_link_check = 0, link_down_since = 0;
        int64_t made_at = mc_now_us();
        int64_t last_stats_poll = 0, prev_dropped = 0;   // SDK counters start at 0 with every new receiver
        atomic_store(&r->st_active, 1);
        while (!atomic_load(&r->stop)) {
            if (atomic_exchange(&r->tally_dirty, 0)) {
                NDIlib_tally_t t;
                t.on_program = atomic_load(&r->tally_pgm) != 0;
                t.on_preview = atomic_load(&r->tally_pvw) != 0;
                g_ndi->recv_set_tally(recv, &t);
            }
            NDIlib_video_frame_v2_t v;
            NDIlib_audio_frame_v3_t a;
            memset(&v, 0, sizeof(v));
            memset(&a, 0, sizeof(a));
            NDIlib_frame_type_e t = g_ndi->recv_capture_v3(recv, &v, &a, NULL, 200);
            switch (t) {
            case NDIlib_frame_type_video:
                if (!connected) {
                    connected = 1;
                    ndi_rstatus(r, MC_STATE_RUNNING, "NDI 수신 중");
                }
                last_frame = mc_now_us();
                retry_us = 5000000;
                int64_t vt0 = mc_now_us_ndi();
                atomic_store(&r->st_last_video_us, vt0);   // stats: format as received
                atomic_store(&r->st_w, v.xres);
                atomic_store(&r->st_h, v.yres);
                atomic_store(&r->st_fps_n, v.frame_rate_N);
                atomic_store(&r->st_fps_d, v.frame_rate_D);
                if (r->cb.on_video && v.p_data &&
                    (v.FourCC == NDIlib_FourCC_video_type_BGRA || v.FourCC == NDIlib_FourCC_video_type_BGRX)) {
                    int stride = v.line_stride_in_bytes > 0 ? v.line_stride_in_bytes : v.xres * 4;
                    r->cb.on_video(r->cb.user, v.p_data, v.xres, v.yres, stride, v.timestamp / 10);
                } else if (r->cb.on_video_uyvy && v.p_data && v.FourCC == NDIlib_FourCC_video_type_UYVY &&
                           v.xres > 1 && (v.xres & 1) == 0) {
                    int stride = v.line_stride_in_bytes > 0 ? v.line_stride_in_bytes : v.xres * 2;
                    r->cb.on_video_uyvy(r->cb.user, v.p_data, v.xres, v.yres, stride, v.timestamp / 10);
                }
                g_ndi->recv_free_video_v2(recv, &v);
                { int64_t d = mc_now_us_ndi() - vt0; if (d > atomic_load(&r->diag_video_cb_us)) atomic_store(&r->diag_video_cb_us, d); }
                break;
            case NDIlib_frame_type_audio:
                { int64_t now = mc_now_us_ndi();
                  if (r->last_audio_us > 0 && now - r->last_audio_us > atomic_load(&r->diag_audio_gap_us))
                      atomic_store(&r->diag_audio_gap_us, now - r->last_audio_us);
                  r->last_audio_us = now; }
                deliver_ndi_audio(r, &a);
                g_ndi->recv_free_audio_v3(recv, &a);
                break;
            case NDIlib_frame_type_error:
                ndi_rstatus(r, MC_STATE_ERROR, "NDI 연결 오류");
                connected = 0;               // the next picture says "connected" again
                break;
            default:
                break;
            }
            // Screen-capture style senders (NDI Screen Capture, Scan Converter …) only send a frame when the
            // picture changes, so "no new frame" is not "no signal": judge by the NDI connection instead.
            int64_t now = mc_now_us();
            if (now - last_link_check >= 250000) {
                last_link_check = now;
                int nconn = g_ndi->recv_get_no_connections(recv);
                int up = nconn > 0;
                atomic_store(&r->link, up);
                atomic_store(&r->st_conns, nconn > 0 ? nconn : 0);
                if (up) link_down_since = 0;
                else if (!link_down_since) link_down_since = now;
            }
            // Stats (read-only): SDK performance/queue counters at 2 Hz, on this thread only.
            if (now - last_stats_poll >= 500000) {
                last_stats_poll = now;
                NDIlib_recv_performance_t tot, drop;
                NDIlib_recv_queue_t q;
                memset(&tot, 0, sizeof(tot)); memset(&drop, 0, sizeof(drop)); memset(&q, 0, sizeof(q));
                if (g_ndi->recv_get_performance) g_ndi->recv_get_performance(recv, &tot, &drop);
                if (g_ndi->recv_get_queue) g_ndi->recv_get_queue(recv, &q);
                atomic_store(&r->st_v_total, tot.video_frames);
                atomic_store(&r->st_v_drop, drop.video_frames);
                atomic_store(&r->st_a_total, tot.audio_frames);
                atomic_store(&r->st_a_drop, drop.audio_frames);
                atomic_store(&r->st_q_video, q.video_frames);
                atomic_store(&r->st_q_audio, q.audio_frames);
                int64_t dsum = drop.video_frames + drop.audio_frames;
                if (dsum > prev_dropped) atomic_store(&r->st_last_drop_us, mc_now_us_ndi());
                prev_dropped = dsum;
            }
            if (connected && link_down_since && now - link_down_since > 1500000) {
                connected = 0;
                ndi_rstatus(r, MC_STATE_CONNECTING, "NDI 신호 없음 — 대기 중");
            }
            // Operator reconnect (menu / API): start over now with a fresh receiver (the sender's address is
            // looked up again), and back to the 5 s wait so a source that comes back is picked up quickly.
            if (atomic_exchange(&r->reconnect, 0)) {
                retry_us = 5000000;
                manual = 1;
                break;
            }
            // Down for 5 s: start over with a fresh receiver at the sender's current address.
            if (link_down_since && now - link_down_since > retry_us && now - made_at > retry_us) {
                if (retry_us < 40000000) retry_us *= 2;
                break;
            }
        }
        pthread_mutex_lock(&g_ptz_lock);   // PTZ: no PTZ call may use the instance from here on
        r->ptz_inst = NULL;
        pthread_mutex_unlock(&g_ptz_lock);
        atomic_store(&r->st_active, 0);
        atomic_store(&r->st_conns, 0);
        g_ndi->recv_destroy(recv);
    }
    ndi_rstatus(r, MC_STATE_STOPPED, "중지됨");
    return NULL;
}

mc_ndi_recv *mc_ndi_recv_open(const char *source_name, int low_bandwidth, mc_callbacks cb) {
    if (!source_name || !mc_ndi_available()) return NULL;
    mc_ndi_recv *r = (mc_ndi_recv *)calloc(1, sizeof(*r));
    if (!r) return NULL;
    r->name = strdup(source_name);
    r->low_bw = low_bandwidth;
    r->cb = cb;
    atomic_init(&r->stop, 0);
    atomic_init(&r->tally_pgm, 0);
    atomic_init(&r->tally_pvw, 0);
    atomic_init(&r->tally_dirty, 0);
    atomic_init(&r->reconnect, 0);
    if (pthread_create(&r->thread, NULL, ndi_recv_thread, r) != 0) {
        free(r->name);
        free(r);
        return NULL;
    }
    pthread_mutex_lock(&g_ptz_lock);   // PTZ registry
    r->ptz_next = g_ptz_list;
    g_ptz_list = r;
    pthread_mutex_unlock(&g_ptz_lock);
    return r;
}

/* ------------------------------- PTZ ------------------------------- */

// Caller holds g_ptz_lock.
static int ndi_ptz_locked(mc_ndi_recv *r, int cmd, float a, float b) {
    NDIlib_recv_instance_t in = r ? r->ptz_inst : NULL;
    if (!in) return -1;
    if (!g_ndi->recv_ptz_is_supported(in)) return 0;
    bool ok = false;
    switch (cmd) {
    case MC_NDI_PTZ_SUPPORTED: ok = true; break;
    case MC_NDI_PTZ_PAN_TILT_SPEED: ok = g_ndi->recv_ptz_pan_tilt_speed(in, a, b); break;
    case MC_NDI_PTZ_PAN_TILT: ok = g_ndi->recv_ptz_pan_tilt(in, a, b); break;
    case MC_NDI_PTZ_ZOOM_SPEED: ok = g_ndi->recv_ptz_zoom_speed(in, a); break;
    case MC_NDI_PTZ_ZOOM: ok = g_ndi->recv_ptz_zoom(in, a); break;
    case MC_NDI_PTZ_FOCUS_AUTO: ok = g_ndi->recv_ptz_auto_focus(in); break;
    case MC_NDI_PTZ_FOCUS_SPEED: ok = g_ndi->recv_ptz_focus_speed(in, a); break;
    case MC_NDI_PTZ_FOCUS: ok = g_ndi->recv_ptz_focus(in, a); break;
    case MC_NDI_PTZ_STORE_PRESET: ok = g_ndi->recv_ptz_store_preset(in, (int)a); break;
    case MC_NDI_PTZ_RECALL_PRESET: ok = g_ndi->recv_ptz_recall_preset(in, (int)a, b); break;
    default: ok = false; break;
    }
    return ok ? 1 : 0;
}

int mc_ndi_recv_ptz(mc_ndi_recv *r, int cmd, float a, float b) {
    if (!r || !g_ndi) return -1;
    pthread_mutex_lock(&g_ptz_lock);
    int rc = ndi_ptz_locked(r, cmd, a, b);
    pthread_mutex_unlock(&g_ptz_lock);
    return rc;
}

int mc_ndi_ptz_source(const char *source_name, int cmd, float a, float b) {
    if (!source_name || !g_ndi) return -1;
    int rc = -1;
    pthread_mutex_lock(&g_ptz_lock);
    for (mc_ndi_recv *r = g_ptz_list; r; r = r->ptz_next) {
        if (!r->name || strcmp(r->name, source_name) != 0) continue;
        int x = ndi_ptz_locked(r, cmd, a, b);
        if (x > rc) rc = x;
        if (rc == 1) break;   // first receiver with PTZ control wins
    }
    pthread_mutex_unlock(&g_ptz_lock);
    return rc;
}

void mc_ndi_recv_set_tally(mc_ndi_recv *r, int program, int preview) {
    if (!r) return;
    if (atomic_load(&r->tally_pgm) == program && atomic_load(&r->tally_pvw) == preview) return;
    atomic_store(&r->tally_pgm, program);
    atomic_store(&r->tally_pvw, preview);
    atomic_store(&r->tally_dirty, 1);
}

void mc_ndi_recv_diag(mc_ndi_recv *r, double *video_cb_ms, double *audio_gap_ms) {
    if (!r) { *video_cb_ms = 0; *audio_gap_ms = 0; return; }
    *video_cb_ms = (double)atomic_exchange(&r->diag_video_cb_us, 0) / 1000.0;
    *audio_gap_ms = (double)atomic_exchange(&r->diag_audio_gap_us, 0) / 1000.0;
}

void mc_ndi_recv_reconnect(mc_ndi_recv *r) {
    if (r) atomic_store(&r->reconnect, 1);   // the receive thread picks it up within ~200 ms; never blocks
}

int mc_ndi_recv_link(mc_ndi_recv *r) {
    return r ? atomic_load(&r->link) : 0;
}

void mc_ndi_recv_get_stats(mc_ndi_recv *r, mc_ndi_recv_stats *out) {
    if (!out) return;
    memset(out, 0, sizeof(*out));
    out->frame_age_ms = -1;
    out->drop_age_ms = -1;
    if (!r) return;
    int64_t now = mc_now_us_ndi();
    out->active = atomic_load(&r->st_active);
    out->connections = atomic_load(&r->st_conns);
    out->width = atomic_load(&r->st_w);
    out->height = atomic_load(&r->st_h);
    out->fps_num = atomic_load(&r->st_fps_n);
    out->fps_den = atomic_load(&r->st_fps_d);
    out->video_frames = atomic_load(&r->st_v_total);
    out->video_dropped = atomic_load(&r->st_v_drop);
    out->audio_frames = atomic_load(&r->st_a_total);
    out->audio_dropped = atomic_load(&r->st_a_drop);
    out->queue_video = atomic_load(&r->st_q_video);
    out->queue_audio = atomic_load(&r->st_q_audio);
    int64_t lv = atomic_load(&r->st_last_video_us), ld = atomic_load(&r->st_last_drop_us);
    if (lv > 0) out->frame_age_ms = (now - lv) / 1000;
    if (ld > 0) out->drop_age_ms = (now - ld) / 1000;
}

void mc_ndi_recv_close(mc_ndi_recv *r) {
    if (!r) return;
    pthread_mutex_lock(&g_ptz_lock);   // PTZ: unregister
    for (mc_ndi_recv **pp = &g_ptz_list; *pp; pp = &(*pp)->ptz_next)
        if (*pp == r) { *pp = r->ptz_next; break; }
    pthread_mutex_unlock(&g_ptz_lock);
    atomic_store(&r->stop, 1);
    pthread_join(r->thread, NULL);
    free(r->abuf);
    free(r->name);
    free(r);
}

/* ----------------------------- sender ----------------------------- */

struct mc_ndi_send {
    NDIlib_send_instance_t send;
    int fps_num, fps_den;
    _Atomic int interlaced;   /* set after open, read by the send thread */
    pthread_t thread;
    mc_mailbox box;
    pthread_mutex_t alock;
    mc_audio_fifo afifo;
    /* 2.9.4: a retained CVPixelBufferRef handed over by the render thread (mc_ndi_send_pixelbuffer),
       under box.lock. The send thread copies it out itself, so the render thread no longer copies
       the whole frame (≈1 ms per 1080p frame, waiting on this lock while the sender copied too). */
    CVPixelBufferRef pending_pb;
    /* 2.9.6 (246): audio goes out on its own thread. It used to ride with the video frames, after
       send_send_video_async_v2, which blocks until NDI has compressed the previous frame: when the CPU was
       busy (a tool window opening, 6 senders at 1080p50) the sound of every NDI output came 100 ms – 3 s late
       in one burst and the receivers' audio ran dry. Video stays on its thread; audio no longer waits for it. */
    pthread_t athread;
    pthread_cond_t acond;   /* under alock */
    int astop;              /* under alock */
};

static void *ndi_send_thread(void *arg) {
    mc_ndi_send *s = (mc_ndi_send *)arg;
    // Two buffers + async send: NDI compresses frame N while we copy frame N+1 (the buffer handed to
    // send_send_video_async_v2 must stay untouched until the next call).
    uint8_t *bufs[2] = {NULL, NULL};
    int cur = 0;
    uint8_t *local = NULL;
    int lw = 0, lh = 0;
    float *abuf = NULL;
    int abuf_frames = 0;
    for (;;) {
        pthread_mutex_lock(&s->box.lock);
        while (!s->box.has_frame && !s->pending_pb && !s->box.stop) pthread_cond_wait(&s->box.cond, &s->box.lock);
        if (s->box.stop) {
            pthread_mutex_unlock(&s->box.lock);
            break;
        }
        CVPixelBufferRef pb = s->pending_pb;
        s->pending_pb = NULL;
        int fw = s->box.width, fh = s->box.height;
        if (pb) {
            fw = (int)CVPixelBufferGetWidth(pb);
            fh = (int)CVPixelBufferGetHeight(pb);
            if (s->box.has_frame) s->box.dropped++;      // the newer frame wins
            s->box.has_frame = 0;
            pthread_mutex_unlock(&s->box.lock);          // copy out of the pixel buffer without the lock
        }
        if (!bufs[0] || lw != fw || lh != fh) {
            if (bufs[0] || bufs[1]) g_ndi->send_send_video_async_v2(s->send, NULL);   // flush before freeing
            free(bufs[0]);
            free(bufs[1]);
            lw = fw;
            lh = fh;
            bufs[0] = (uint8_t *)malloc((size_t)lw * lh * 4);
            bufs[1] = (uint8_t *)malloc((size_t)lw * lh * 4);
        }
        local = bufs[cur];
        if (pb) {
            int ok = 0;
            if (local && CVPixelBufferGetPixelFormatType(pb) == kCVPixelFormatType_32BGRA &&
                CVPixelBufferLockBaseAddress(pb, kCVPixelBufferLock_ReadOnly) == kCVReturnSuccess) {
                const uint8_t *src = (const uint8_t *)CVPixelBufferGetBaseAddress(pb);
                size_t st = CVPixelBufferGetBytesPerRow(pb), row = (size_t)lw * 4;
                if (src) {
                    if (st == row) memcpy(local, src, row * lh);
                    else for (int y = 0; y < lh; y++) memcpy(local + (size_t)y * row, src + (size_t)y * st, row);
                    ok = 1;
                }
                CVPixelBufferUnlockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
            }
            CVPixelBufferRelease(pb);
            if (!ok) continue;
        } else {
            if (local) memcpy(local, s->box.data, (size_t)lw * lh * 4);
            s->box.has_frame = 0;
            pthread_mutex_unlock(&s->box.lock);
        }
        if (!local) continue;

        NDIlib_video_frame_v2_t v;
        memset(&v, 0, sizeof(v));
        v.xres = lw;
        v.yres = lh;
        v.FourCC = NDIlib_FourCC_video_type_BGRA;
        v.frame_rate_N = s->fps_num;
        v.frame_rate_D = s->fps_den;
        v.picture_aspect_ratio = (float)lw / (float)lh;
        v.frame_format_type = s->interlaced ? NDIlib_frame_format_type_interleaved : NDIlib_frame_format_type_progressive;
        v.timecode = NDIlib_send_timecode_synthesize;
        v.p_data = local;
        v.line_stride_in_bytes = lw * 4;
        g_ndi->send_send_video_async_v2(s->send, &v);
        cur ^= 1;
    }
    if (bufs[0] || bufs[1]) g_ndi->send_send_video_async_v2(s->send, NULL);   // wait until NDI is done with them
    free(bufs[0]);
    free(bufs[1]);
    return NULL;
}

/* Audio: sent as soon as the render thread has pushed it (once per output tick), never behind a video frame. */
static void *ndi_send_audio_thread(void *arg) {
    mc_ndi_send *s = (mc_ndi_send *)arg;
    float *abuf = NULL;
    int abuf_frames = 0;
    for (;;) {
        pthread_mutex_lock(&s->alock);
        while (s->afifo.count == 0 && !s->astop) pthread_cond_wait(&s->acond, &s->alock);
        if (s->astop) {
            pthread_mutex_unlock(&s->alock);
            break;
        }
        int n = s->afifo.count;
        if (n > abuf_frames) {
            free(abuf);
            abuf = (float *)malloc((size_t)n * 2 * sizeof(float));
            abuf_frames = abuf ? n : 0;
        }
        if (abuf && n > 0) n = mc_afifo_read(&s->afifo, abuf, n);
        else { mc_afifo_clear(&s->afifo); n = 0; }      // out of memory: drop it rather than spin
        pthread_mutex_unlock(&s->alock);
        if (n > 0) {
            NDIlib_audio_frame_interleaved_32f_t a;
            memset(&a, 0, sizeof(a));
            a.sample_rate = MC_AUDIO_RATE;
            a.no_channels = 2;
            a.no_samples = n;
            a.timecode = NDIlib_send_timecode_synthesize;
            a.p_data = abuf;
            g_ndi->util_send_send_audio_interleaved_32f(s->send, &a);
        }
    }
    free(abuf);
    return NULL;
}

void mc_ndi_send_set_interlaced(mc_ndi_send *s, int interlaced) { if (s) s->interlaced = interlaced ? 1 : 0; }

mc_ndi_send *mc_ndi_send_open(const char *name, int fps_num, int fps_den) {
    if (!mc_ndi_available()) return NULL;
    mc_ndi_send *s = (mc_ndi_send *)calloc(1, sizeof(*s));
    if (!s) return NULL;
    NDIlib_send_create_t sc;
    memset(&sc, 0, sizeof(sc));
    sc.p_ndi_name = name ? name : "HongMix Program";
    sc.clock_video = false;
    sc.clock_audio = false;
    s->send = g_ndi->send_create(&sc);
    if (!s->send) {
        free(s);
        return NULL;
    }
    s->fps_num = fps_num;
    s->fps_den = fps_den;
    mc_mailbox_init(&s->box);
    pthread_mutex_init(&s->alock, NULL);
    mc_afifo_init(&s->afifo, MC_AUDIO_RATE);
    pthread_cond_init(&s->acond, NULL);
    if (pthread_create(&s->thread, NULL, ndi_send_thread, s) != 0) {
        g_ndi->send_destroy(s->send);
        mc_mailbox_destroy(&s->box);
        pthread_cond_destroy(&s->acond);
        pthread_mutex_destroy(&s->alock);
        free(s);
        return NULL;
    }
    if (pthread_create(&s->athread, NULL, ndi_send_audio_thread, s) != 0) {
        pthread_mutex_lock(&s->box.lock);
        s->box.stop = 1;
        pthread_cond_signal(&s->box.cond);
        pthread_mutex_unlock(&s->box.lock);
        pthread_join(s->thread, NULL);
        g_ndi->send_destroy(s->send);
        mc_mailbox_destroy(&s->box);
        pthread_cond_destroy(&s->acond);
        pthread_mutex_destroy(&s->alock);
        free(s);
        return NULL;
    }
    return s;
}

void mc_ndi_send_video(mc_ndi_send *s, const uint8_t *bgra, int width, int height, int stride) {
    if (s && bgra) mc_mailbox_put(&s->box, bgra, width, height, stride);
}

void mc_ndi_send_pixelbuffer(mc_ndi_send *s, void *pixel_buffer) {
    if (!s || !pixel_buffer) return;
    CVPixelBufferRef pb = CVPixelBufferRetain((CVPixelBufferRef)pixel_buffer);
    pthread_mutex_lock(&s->box.lock);
    CVPixelBufferRef old = s->pending_pb;
    if (old) s->box.dropped++;
    s->pending_pb = pb;
    pthread_cond_signal(&s->box.cond);
    pthread_mutex_unlock(&s->box.lock);
    if (old) CVPixelBufferRelease(old);
}

void mc_ndi_send_audio(mc_ndi_send *s, const float *stereo, int frames) {
    if (!s || !stereo) return;
    pthread_mutex_lock(&s->alock);
    mc_afifo_write(&s->afifo, stereo, frames);
    pthread_cond_signal(&s->acond);
    pthread_mutex_unlock(&s->alock);
}

int mc_ndi_send_connections(mc_ndi_send *s) {
    if (!s) return 0;
    return g_ndi->send_get_no_connections(s->send, 0);
}

void mc_ndi_send_close(mc_ndi_send *s) {
    if (!s) return;
    pthread_mutex_lock(&s->box.lock);
    s->box.stop = 1;
    pthread_cond_signal(&s->box.cond);
    pthread_mutex_unlock(&s->box.lock);
    pthread_join(s->thread, NULL);
    pthread_mutex_lock(&s->alock);
    s->astop = 1;
    pthread_cond_signal(&s->acond);
    pthread_mutex_unlock(&s->alock);
    pthread_join(s->athread, NULL);
    if (s->pending_pb) { CVPixelBufferRelease(s->pending_pb); s->pending_pb = NULL; }
    g_ndi->send_destroy(s->send);
    mc_mailbox_destroy(&s->box);
    mc_afifo_free(&s->afifo);
    pthread_cond_destroy(&s->acond);
    pthread_mutex_destroy(&s->alock);
    free(s);
}

#else /* !MC_HAVE_NDI — stubs so the app builds without the SDK */

int mc_ndi_available(void) { return 0; }
void mc_ndi_set_extra_ips(const char *ips) { (void)ips; }
const char *mc_ndi_version(void) { return "NDI SDK 없이 빌드됨"; }
int mc_ndi_list_sources(char *buf, int bufsize, int wait_ms) {
    (void)wait_ms;
    if (buf && bufsize > 0) buf[0] = 0;
    return 0;
}
mc_ndi_recv *mc_ndi_recv_open(const char *n, int l, mc_callbacks cb) {
    (void)n; (void)l; (void)cb;
    return NULL;
}
void mc_ndi_recv_set_tally(mc_ndi_recv *r, int p, int v) { (void)r; (void)p; (void)v; }
void mc_ndi_recv_close(mc_ndi_recv *r) { (void)r; }
int mc_ndi_recv_link(mc_ndi_recv *r) { (void)r; return 0; }
void mc_ndi_recv_reconnect(mc_ndi_recv *r) { (void)r; }
void mc_ndi_recv_get_stats(mc_ndi_recv *r, mc_ndi_recv_stats *out) {
    (void)r; if (out) { memset(out, 0, sizeof(*out)); out->frame_age_ms = -1; out->drop_age_ms = -1; }
}
void mc_ndi_recv_diag(mc_ndi_recv *r, double *v, double *a) { (void)r; *v = 0; *a = 0; }
int mc_ndi_recv_ptz(mc_ndi_recv *r, int c, float a, float b) { (void)r; (void)c; (void)a; (void)b; return -1; }
int mc_ndi_ptz_source(const char *n, int c, float a, float b) { (void)n; (void)c; (void)a; (void)b; return -1; }
void mc_ndi_send_set_interlaced(mc_ndi_send *s, int i) { (void)s; (void)i; }
mc_ndi_send *mc_ndi_send_open(const char *n, int a, int b) {
    (void)n; (void)a; (void)b;
    return NULL;
}
void mc_ndi_send_video(mc_ndi_send *s, const uint8_t *p, int w, int h, int st) { (void)s; (void)p; (void)w; (void)h; (void)st; }
void mc_ndi_send_pixelbuffer(mc_ndi_send *s, void *pb) { (void)s; (void)pb; }
void mc_ndi_send_audio(mc_ndi_send *s, const float *p, int f) { (void)s; (void)p; (void)f; }
int mc_ndi_send_connections(mc_ndi_send *s) { (void)s; return 0; }
void mc_ndi_send_close(mc_ndi_send *s) { (void)s; }

#endif
