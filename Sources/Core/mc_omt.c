// OMT (Open Media Transport) receive and send. libomt (MIT, github.com/openmediatransport) is loaded at runtime (dlopen),
// like libndi, so HongMix runs without it: bundled in Contents/Frameworks (with libvmx), or installed in
// /usr/local/lib or /opt/homebrew/lib. Video arrives as BGRA, audio as planar float → 48 kHz interleaved stereo.
#include "mc_core.h"
#include "mc_util.h"
#include "libomt.h"
#include <CoreVideo/CoreVideo.h>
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
typedef omt_send_t *(*omt_send_create_fn)(const char *, OMTQuality);
typedef void (*omt_send_destroy_fn)(omt_send_t *);
typedef int (*omt_send_fn)(omt_send_t *, OMTMediaFrame *);
typedef int (*omt_send_connections_fn)(omt_send_t *);
typedef int (*omt_send_gettally_fn)(omt_send_t *, int, OMTTally *);
typedef void (*omt_send_getvideostatistics_fn)(omt_send_t *, OMTStatistics *);

static struct {
    omt_discovery_getaddresses_fn discovery;
    omt_receive_create_fn create;
    omt_receive_destroy_fn destroy;
    omt_receive_fn receive;
    omt_receive_settally_fn settally;
    omt_send_create_fn send_create;
    omt_send_destroy_fn send_destroy;
    omt_send_fn send;
    omt_send_connections_fn send_connections;
    omt_send_gettally_fn send_gettally;               // optional
    omt_send_getvideostatistics_fn send_videostats;   // optional
} g_omt;
static int g_omt_ok = 0;
static int g_omt_send_ok = 0;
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
        else { dlclose(h); continue; }
        g_omt.send_create = (omt_send_create_fn)dlsym(h, "omt_send_create");
        g_omt.send_destroy = (omt_send_destroy_fn)dlsym(h, "omt_send_destroy");
        g_omt.send = (omt_send_fn)dlsym(h, "omt_send");
        g_omt.send_connections = (omt_send_connections_fn)dlsym(h, "omt_send_connections");
        g_omt.send_gettally = (omt_send_gettally_fn)dlsym(h, "omt_send_gettally");
        g_omt.send_videostats = (omt_send_getvideostatistics_fn)dlsym(h, "omt_send_getvideostatistics");
        g_omt_send_ok = g_omt.send_create && g_omt.send_destroy && g_omt.send && g_omt.send_connections;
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

/* ---------------------------- sender ---------------------------- */
// libomt compresses a picture on the calling thread (it never waits for the network: a slow receiver loses
// frames inside the library). So pictures and sound each go out on their own thread; the render and audio
// threads only hand over. Pictures: a few may wait, so one slow compression (4K at 59.94 takes most of its 16.7 ms) loses
// nothing; when all places are taken the oldest goes and is counted as dropped.

#define OMT_WAIT 3              // pictures that may wait: at most 50 ms at 59.94
#define OMT_AUDIO_BLOCK 1920   // at most 40 ms per audio frame

struct mc_omt_send {
    omt_send_t *send;
    int fps_num, fps_den, alpha;   // alpha: 0 none, 1 premultiplied, 2 straight
    pthread_t vthread, athread;
    pthread_mutex_t vlock;
    pthread_cond_t vcond;
    CVPixelBufferRef pending[OMT_WAIT];   // under vlock: waiting pictures, oldest first
    int64_t pending_ts[OMT_WAIT];  // under vlock: their times
    int waiting;                   // under vlock
    int64_t v_ts, v_index;         // under vlock: time and number of the newest picture
    int stop;                      // under vlock
    pthread_mutex_t alock;
    pthread_cond_t acond;
    mc_audio_fifo afifo;           // under alock
    int astop;                     // under alock
    int64_t a_end;                 // under alock: time of the end of the sound handed over so far, 0 = none
    atomic_int receivers, tally_pgm, tally_pvw;
    atomic_llong sent, replaced, net_dropped;
    long long net_last;               // picture thread only: what the library said last
};

// Times are in 100 ns units on one clock. Picture and sound are told as a recording counts them: the sound handed over right
// after a picture begins with that picture. Hand-over is uneven (render load), so a time goes on evenly from the last one and
// follows the clock slowly; only a real gap (over 100 ms: a stall, no receivers) starts it anew.
static int64_t omt_follow(int64_t next) {
    int64_t now = mc_now_us() * 10, off = now - next;
    if (!next || off > 1000000 || off < -1000000) return now;
    off /= 256;
    return next + (off > 200 ? 200 : off < -200 ? -200 : off);   // at most 20 us at a time
}

// Receivers, tally and network drops, asked on the picture thread only.
static void omt_send_poll(mc_omt_send *s, int64_t *last_stats_us) {
    int c = g_omt.send_connections(s->send);
    atomic_store(&s->receivers, c > 0 ? (c + 1) / 2 : 0);   // a receiver opens one connection for video, one for audio
    if (g_omt.send_gettally) {
        OMTTally t = {0, 0};
        g_omt.send_gettally(s->send, 0, &t);
        atomic_store(&s->tally_pgm, c > 0 && t.program);
        atomic_store(&s->tally_pvw, c > 0 && t.preview);
    }
    if (g_omt.send_videostats && mc_now_us() - *last_stats_us >= 1000000) {
        *last_stats_us = mc_now_us();
        OMTStatistics st;
        memset(&st, 0, sizeof(st));
        g_omt.send_videostats(s->send, &st);
        // The library counts for the receivers that are there now: when one leaves, its number goes with it. Kept as a sum.
        if (st.FramesDropped > s->net_last) atomic_fetch_add(&s->net_dropped, st.FramesDropped - s->net_last);
        s->net_last = st.FramesDropped;
    }
}

static void omt_send_picture(mc_omt_send *s, CVPixelBufferRef pb, int64_t ts) {
    if (CVPixelBufferGetPixelFormatType(pb) != kCVPixelFormatType_32BGRA) return;
    if (CVPixelBufferLockBaseAddress(pb, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) return;
    OMTMediaFrame f;
    memset(&f, 0, sizeof(f));
    f.Type = OMTFrameType_Video;
    f.Codec = OMTCodec_BGRA;          // without the alpha flag libomt sends BGRX
    f.Width = (int)CVPixelBufferGetWidth(pb);
    f.Height = (int)CVPixelBufferGetHeight(pb);
    f.Stride = (int)CVPixelBufferGetBytesPerRow(pb);
    f.Flags = s->alpha == 1 ? (OMTVideoFlags)(OMTVideoFlags_Alpha | OMTVideoFlags_PreMultiplied)
                            : (s->alpha == 2 ? OMTVideoFlags_Alpha : OMTVideoFlags_None);
    f.FrameRateN = s->fps_num;
    f.FrameRateD = s->fps_den;
    f.AspectRatio = f.Height > 0 ? (float)f.Width / (float)f.Height : 0;
    f.Timestamp = ts;
    f.Data = CVPixelBufferGetBaseAddress(pb);
    f.DataLength = f.Stride * f.Height;
    if (f.Data) {
        g_omt.send(s->send, &f);
        atomic_fetch_add(&s->sent, 1);
    }
    CVPixelBufferUnlockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
}

// The oldest waiting picture, NULL when there is none. Under vlock.
static CVPixelBufferRef omt_next(mc_omt_send *s, int64_t *ts) {
    if (!s->waiting) return NULL;
    CVPixelBufferRef pb = s->pending[0];
    *ts = s->pending_ts[0];
    s->waiting--;
    memmove(s->pending, s->pending + 1, sizeof(s->pending[0]) * (size_t)s->waiting);
    memmove(s->pending_ts, s->pending_ts + 1, sizeof(s->pending_ts[0]) * (size_t)s->waiting);
    return pb;
}

static void *omt_send_video_thread(void *arg) {
    mc_omt_send *s = (mc_omt_send *)arg;
    pthread_setname_np("HongMix.omt.video");
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
    int64_t last_stats_us = 0;
    for (;;) {
        pthread_mutex_lock(&s->vlock);
        if (!s->stop && !s->waiting) {
            struct timespec wait = { 0, 100 * 1000000 };   // count receivers also while no picture arrives
            pthread_cond_timedwait_relative_np(&s->vcond, &s->vlock, &wait);
        }
        int stop = s->stop;
        int64_t ts = 0;
        CVPixelBufferRef pb = omt_next(s, &ts);
        pthread_mutex_unlock(&s->vlock);
        if (!stop) {
            omt_send_poll(s, &last_stats_us);
            // nobody connected: nothing is compressed
            if (pb && atomic_load(&s->receivers) > 0) omt_send_picture(s, pb, ts);
        }
        if (pb) CVPixelBufferRelease(pb);
        if (stop) return NULL;
    }
}

static void *omt_send_audio_thread(void *arg) {
    mc_omt_send *s = (mc_omt_send *)arg;
    pthread_setname_np("HongMix.omt.audio");
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
    float in[OMT_AUDIO_BLOCK * 2], planar[OMT_AUDIO_BLOCK * 2];
    for (;;) {
        pthread_mutex_lock(&s->alock);
        while (!s->astop && s->afifo.count == 0) pthread_cond_wait(&s->acond, &s->alock);
        if (s->astop) { pthread_mutex_unlock(&s->alock); return NULL; }
        int64_t ts = s->a_end - (int64_t)s->afifo.count * 10000000 / MC_AUDIO_RATE;
        int n = mc_afifo_read(&s->afifo, in, OMT_AUDIO_BLOCK);
        pthread_mutex_unlock(&s->alock);
        for (int i = 0; i < n; i++) { planar[i] = in[i * 2]; planar[n + i] = in[i * 2 + 1]; }
        OMTMediaFrame f;
        memset(&f, 0, sizeof(f));
        f.Type = OMTFrameType_Audio;
        f.Codec = OMTCodec_FPA1;
        f.SampleRate = MC_AUDIO_RATE;
        f.Channels = 2;
        f.SamplesPerChannel = n;
        f.Data = planar;
        f.DataLength = n * 2 * (int)sizeof(float);
        f.Timestamp = ts;
        g_omt.send(s->send, &f);
    }
}

int mc_omt_send_available(void) {
    pthread_once(&g_once, omt_load_once);
    return g_omt_send_ok;
}

static void omt_send_free(mc_omt_send *s) {
    for (int i = 0; i < s->waiting; i++) CVPixelBufferRelease(s->pending[i]);
    g_omt.send_destroy(s->send);
    mc_afifo_free(&s->afifo);
    pthread_mutex_destroy(&s->vlock);
    pthread_cond_destroy(&s->vcond);
    pthread_mutex_destroy(&s->alock);
    pthread_cond_destroy(&s->acond);
    free(s);
}

static void omt_send_stop_video(mc_omt_send *s) {
    pthread_mutex_lock(&s->vlock);
    s->stop = 1;
    pthread_cond_signal(&s->vcond);
    pthread_mutex_unlock(&s->vlock);
    pthread_join(s->vthread, NULL);
}

mc_omt_send *mc_omt_send_open(const char *name, int quality, int fps_num, int fps_den, int alpha) {
    if (!mc_omt_send_available() || !name) return NULL;
    mc_omt_send *s = (mc_omt_send *)calloc(1, sizeof(*s));
    if (!s) return NULL;
    s->send = g_omt.send_create(name, (OMTQuality)quality);
    if (!s->send) { free(s); return NULL; }
    s->fps_num = fps_num;
    s->fps_den = fps_den;
    s->alpha = alpha;
    pthread_mutex_init(&s->vlock, NULL);
    pthread_cond_init(&s->vcond, NULL);
    pthread_mutex_init(&s->alock, NULL);
    pthread_cond_init(&s->acond, NULL);
    mc_afifo_init(&s->afifo, MC_AUDIO_RATE);
    if (pthread_create(&s->vthread, NULL, omt_send_video_thread, s) != 0) { omt_send_free(s); return NULL; }
    if (pthread_create(&s->athread, NULL, omt_send_audio_thread, s) != 0) {
        omt_send_stop_video(s);
        omt_send_free(s);
        return NULL;
    }
    return s;
}

void mc_omt_send_pixelbuffer(mc_omt_send *s, void *pixel_buffer, int64_t index) {
    if (!s || !pixel_buffer) return;
    CVPixelBufferRef pb = CVPixelBufferRetain((CVPixelBufferRef)pixel_buffer);
    pthread_mutex_lock(&s->vlock);
    s->v_ts = omt_follow(s->v_ts ? s->v_ts + (index - s->v_index) * 10000000 * s->fps_den / s->fps_num : 0);
    s->v_index = index;
    int64_t gone;
    CVPixelBufferRef old = s->waiting == OMT_WAIT ? omt_next(s, &gone) : NULL;
    s->pending[s->waiting] = pb;
    s->pending_ts[s->waiting++] = s->v_ts;
    pthread_cond_signal(&s->vcond);
    pthread_mutex_unlock(&s->vlock);
    if (old) {
        atomic_fetch_add(&s->replaced, 1);
        CVPixelBufferRelease(old);
    }
}

void mc_omt_send_audio(mc_omt_send *s, const float *stereo, int frames) {
    if (!s || !stereo || atomic_load(&s->receivers) == 0) return;   // nobody listens: no old sound later
    pthread_mutex_lock(&s->alock);
    s->a_end = omt_follow(s->a_end) + (int64_t)frames * 10000000 / MC_AUDIO_RATE;
    mc_afifo_write(&s->afifo, stereo, frames);
    pthread_cond_signal(&s->acond);
    pthread_mutex_unlock(&s->alock);
}

int mc_omt_send_connections(mc_omt_send *s) {
    return s ? atomic_load(&s->receivers) : 0;
}

void mc_omt_send_get_stats(mc_omt_send *s, mc_omt_send_stats *out) {
    if (!out) return;
    memset(out, 0, sizeof(*out));
    if (!s) return;
    out->receivers = atomic_load(&s->receivers);
    out->tally_program = atomic_load(&s->tally_pgm);
    out->tally_preview = atomic_load(&s->tally_pvw);
    out->sent = atomic_load(&s->sent);
    out->dropped = atomic_load(&s->replaced);
    out->net_dropped = atomic_load(&s->net_dropped);
}

void mc_omt_send_close(mc_omt_send *s) {
    if (!s) return;
    omt_send_stop_video(s);
    pthread_mutex_lock(&s->alock);
    s->astop = 1;
    pthread_cond_signal(&s->acond);
    pthread_mutex_unlock(&s->alock);
    pthread_join(s->athread, NULL);
    omt_send_free(s);   // destroy only after both threads are gone (libomt's rule)
}
