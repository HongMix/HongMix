// OMT (Open Media Transport) receive. libomt (MIT, github.com/openmediatransport) is loaded at runtime (dlopen),
// like libndi, so HongMix runs without it: bundled in Contents/Frameworks (with libvmx), or installed in
// /usr/local/lib or /opt/homebrew/lib. Video arrives as BGRA, audio as planar float → 48 kHz interleaved stereo.
#include "mc_core.h"
#include "mc_util.h"
#include "libomt.h"
#include <dlfcn.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

typedef char **(*omt_discovery_getaddresses_fn)(int *);
typedef omt_receive_t *(*omt_receive_create_fn)(const char *, OMTFrameType, OMTPreferredVideoFormat, OMTReceiveFlags);
typedef void (*omt_receive_destroy_fn)(omt_receive_t *);
typedef OMTMediaFrame *(*omt_receive_fn)(omt_receive_t *, OMTFrameType, int);
typedef void (*omt_receive_settally_fn)(omt_receive_t *, OMTTally *);

static struct {
    omt_discovery_getaddresses_fn discovery;
    omt_receive_create_fn create;
    omt_receive_destroy_fn destroy;
    omt_receive_fn receive;
    omt_receive_settally_fn settally;
} g_omt;
static int g_omt_ok = 0;
static pthread_once_t g_once = PTHREAD_ONCE_INIT;
static pthread_mutex_t g_discovery_lock = PTHREAD_MUTEX_INITIALIZER;

static void omt_load_once(void) {
    const char *candidates[4];
    int n = 0;
    static char bundled[1100];
    Dl_info info;
    if (dladdr((const void *)&omt_load_once, &info) && info.dli_fname) {
        char exe[1024];
        snprintf(exe, sizeof(exe), "%s", info.dli_fname);
        char *slash = strrchr(exe, '/');
        if (slash) { *slash = 0; snprintf(bundled, sizeof(bundled), "%s/../Frameworks/libomt.dylib", exe); candidates[n++] = bundled; }
    }
    candidates[n++] = "/usr/local/lib/libomt.dylib";
    candidates[n++] = "/opt/homebrew/lib/libomt.dylib";
    for (int i = 0; i < n && !g_omt_ok; i++) {
        void *h = dlopen(candidates[i], RTLD_LOCAL | RTLD_LAZY);
        if (!h) continue;
        g_omt.discovery = (omt_discovery_getaddresses_fn)dlsym(h, "omt_discovery_getaddresses");
        g_omt.create = (omt_receive_create_fn)dlsym(h, "omt_receive_create");
        g_omt.destroy = (omt_receive_destroy_fn)dlsym(h, "omt_receive_destroy");
        g_omt.receive = (omt_receive_fn)dlsym(h, "omt_receive");
        g_omt.settally = (omt_receive_settally_fn)dlsym(h, "omt_receive_settally");
        if (g_omt.discovery && g_omt.create && g_omt.destroy && g_omt.receive) g_omt_ok = 1;
        else dlclose(h);
    }
}

int mc_omt_available(void) {
    pthread_once(&g_once, omt_load_once);
    return g_omt_ok;
}

int mc_omt_list_sources(char *buf, int bufsize) {
    if (bufsize > 0) buf[0] = 0;
    if (!mc_omt_available()) return 0;
    pthread_mutex_lock(&g_discovery_lock);   // the list is valid until the next call
    int count = 0;
    char **list = g_omt.discovery(&count);
    int used = 0, listed = 0;
    for (int i = 0; i < count && list; i++) {
        if (!list[i]) continue;
        int len = (int)strlen(list[i]);
        if (used + len + 2 > bufsize) break;
        memcpy(buf + used, list[i], (size_t)len);
        used += len;
        buf[used++] = '\n';
        listed++;
    }
    if (used > 0) buf[used - 1] = 0; else if (bufsize > 0) buf[0] = 0;
    pthread_mutex_unlock(&g_discovery_lock);
    return listed;
}

struct mc_omt_recv {
    char *address;
    mc_callbacks cb;
    pthread_t thread;
    atomic_int stop;
    atomic_int tally_pgm, tally_pvw, tally_dirty;
    atomic_llong last_frame_us;
    float *abuf;
    int abuf_frames;
    /* resampler state, carried across packets (a fresh start per packet clicked at every boundary and lost
       the fractional sample each time, so 44.1 kHz drifted) */
    int rs_rate;          // input rate the state belongs to (0 = none yet)
    double rs_pos;        // next output position in input samples, relative to the next packet (-1 … 0 = between packets)
    float rs_prevL, rs_prevR;
    int bad_codec;        // last unsupported video codec reported (0 = none)
};

static void omt_status(mc_omt_recv *r, int st, const char *msg) {
    if (r->cb.on_status) r->cb.on_status(r->cb.user, st, msg);
}

/* Planar float (any channel count, any rate) → 48 kHz interleaved stereo (channels 1 and 2). Other rates are
   resampled linearly with the position and the last sample carried from packet to packet: continuous at the
   boundaries and exactly 48000 output samples per second of input. */
static void deliver_omt_audio(mc_omt_recv *r, const OMTMediaFrame *a) {
    if (!r->cb.on_audio || !a->Data || a->Codec != OMTCodec_FPA1 || a->SamplesPerChannel <= 0 || a->Channels <= 0) return;
    int in_n = a->SamplesPerChannel;
    const float *L = (const float *)a->Data;
    const float *R = a->Channels > 1 ? L + in_n : L;
    int rate = a->SampleRate > 0 ? a->SampleRate : MC_AUDIO_RATE;
    if (rate < 8000 || rate > 192000) return;
    double step = (double)rate / MC_AUDIO_RATE;          // input samples per output sample
    int cap = (int)((in_n + 2) / step) + 4;
    if (cap > r->abuf_frames) {
        free(r->abuf);
        r->abuf = (float *)malloc((size_t)cap * 2 * sizeof(float));
        r->abuf_frames = r->abuf ? cap : 0;
        if (!r->abuf) return;
    }
    int out_n = 0;
    if (rate == MC_AUDIO_RATE) {
        for (int i = 0; i < in_n; i++) { r->abuf[i * 2] = L[i]; r->abuf[i * 2 + 1] = R[i]; }
        out_n = in_n;
        r->rs_rate = 0;
    } else {
        double p = 0;
        int prev = 0;
        if (r->rs_rate == rate) { p = r->rs_pos; prev = 1; }   // continue where the last packet left off
        while (p < in_n - 1 && out_n < cap) {
            int i0 = (int)floor(p);
            float t = (float)(p - i0);
            float l0, r0;
            if (i0 < 0) {
                if (!prev) { p = 0; continue; }
                l0 = r->rs_prevL; r0 = r->rs_prevR; i0 = -1;
            } else { l0 = L[i0]; r0 = R[i0]; }
            float l1 = L[i0 + 1], r1 = R[i0 + 1];
            r->abuf[out_n * 2] = l0 + (l1 - l0) * t;
            r->abuf[out_n * 2 + 1] = r0 + (r1 - r0) * t;
            out_n++;
            p += step;
        }
        r->rs_pos = p - in_n;                                   // ≥ -1: between this packet's last sample and the next
        r->rs_prevL = L[in_n - 1]; r->rs_prevR = R[in_n - 1];
        r->rs_rate = rate;
    }
    if (out_n > 0) r->cb.on_audio(r->cb.user, r->abuf, out_n);
}

static void *omt_recv_thread(void *arg) {
    mc_omt_recv *r = (mc_omt_recv *)arg;
    omt_receive_t *recv = NULL;
    while (!atomic_load(&r->stop)) {   // a failed create retries every 2 s instead of ending the input
        recv = g_omt.create(r->address, (OMTFrameType)(OMTFrameType_Video | OMTFrameType_Audio),
                            OMTPreferredVideoFormat_BGRA, OMTReceiveFlags_None);
        if (recv) break;
        omt_status(r, MC_STATE_ERROR, "OMT 수신기 생성 실패");
        // 2 s in 40 ms steps: stopping the input joins this thread on the main thread
        for (int i = 0; i < 50 && !atomic_load(&r->stop); i++) mc_sleep_us(40000);
    }
    if (!recv) { omt_status(r, MC_STATE_STOPPED, "중지됨"); return NULL; }
    omt_status(r, MC_STATE_CONNECTING, "OMT 연결 중");
    int connected = 0;
    while (!atomic_load(&r->stop)) {
        if (atomic_exchange(&r->tally_dirty, 0) && g_omt.settally) {
            OMTTally t = { atomic_load(&r->tally_pvw) != 0, atomic_load(&r->tally_pgm) != 0 };
            g_omt.settally(recv, &t);
        }
        // the frame stays valid until the next omt_receive on this receiver. A short wait: stopping the input
        // joins this thread on the main thread (200 ms here stalled the UI up to 0.2 s)
        OMTMediaFrame *f = g_omt.receive(recv, (OMTFrameType)(OMTFrameType_Video | OMTFrameType_Audio), 40);
        int64_t now = mc_now_us();
        if (f && f->Type == OMTFrameType_Video && f->Data && f->Codec != OMTCodec_BGRA) {
            // a picture we can't show: say so instead of "running" over a black input
            if (r->bad_codec != (int)f->Codec) {
                char msg[96];
                unsigned c = (unsigned)f->Codec;
                snprintf(msg, sizeof(msg), "OMT 영상 형식을 지원하지 않음: %c%c%c%c",
                         (char)(c & 0xff), (char)((c >> 8) & 0xff), (char)((c >> 16) & 0xff), (char)((c >> 24) & 0xff));
                omt_status(r, MC_STATE_ERROR, msg);
                r->bad_codec = (int)f->Codec;
                connected = 0;
            }
        } else if (f && f->Type == OMTFrameType_Video && f->Data) {
            atomic_store(&r->last_frame_us, now);
            r->bad_codec = 0;
            if (!connected) { connected = 1; omt_status(r, MC_STATE_RUNNING, "OMT 수신 중"); }
            if (r->cb.on_video) {
                int stride = f->Stride > 0 ? f->Stride : f->Width * 4;
                r->cb.on_video(r->cb.user, (const uint8_t *)f->Data, f->Width, f->Height, stride, f->Timestamp / 10);
            }
        } else if (f && f->Type == OMTFrameType_Audio) {
            deliver_omt_audio(r, f);
        }
        if (connected && now - atomic_load(&r->last_frame_us) > 1500000) {
            connected = 0;
            omt_status(r, MC_STATE_CONNECTING, "OMT 신호 없음 — 대기 중");
        }
    }
    g_omt.destroy(recv);
    omt_status(r, MC_STATE_STOPPED, "중지됨");
    return NULL;
}

mc_omt_recv *mc_omt_recv_open(const char *address, mc_callbacks cb) {
    if (!mc_omt_available() || !address || !*address) return NULL;
    mc_omt_recv *r = (mc_omt_recv *)calloc(1, sizeof(*r));
    if (!r) return NULL;
    r->address = strdup(address);
    r->cb = cb;
    if (pthread_create(&r->thread, NULL, omt_recv_thread, r) != 0) {
        free(r->address);
        free(r);
        return NULL;
    }
    return r;
}

void mc_omt_recv_set_tally(mc_omt_recv *r, int program, int preview) {
    if (!r) return;
    atomic_store(&r->tally_pgm, program);
    atomic_store(&r->tally_pvw, preview);
    atomic_store(&r->tally_dirty, 1);
}

int mc_omt_recv_link(mc_omt_recv *r) {
    return r && mc_now_us() - atomic_load(&r->last_frame_us) < 1500000;
}

void mc_omt_recv_close(mc_omt_recv *r) {
    if (!r) return;
    atomic_store(&r->stop, 1);
    pthread_join(r->thread, NULL);
    free(r->abuf);
    free(r->address);
    free(r);
}
