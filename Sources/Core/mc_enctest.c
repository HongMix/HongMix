#include "mc_enctest.h"
#include "mc_util.h"
#include <CoreVideo/CoreVideo.h>
#include <VideoToolbox/VideoToolbox.h>
#include <pthread.h>
#include <pthread/qos.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define MAXJOBS 64
#define PICS 8
#define SHIFT 6             /* pixels from one picture to the next */

static struct { int w, h; CVPixelBufferRef p[PICS]; } g_pics[2];

/* Detail at several sizes, moving sideways: about as much work as a camera picture. IOSurface BGRA, as the mixer hands it over. */
#ifdef ENCTEST_TUNE      /* tests/enctest.c only: other pictures, to compare with */
static int tune(const char *n, int d) { return getenv(n) ? atoi(getenv(n)) : d; }
#else
#define tune(n, d) (d)
#endif
static CVPixelBufferRef *pictures(int w, int h) {
    const int NOISE = tune("NOISE", 4), FINE = tune("FINE", 4), MOVE = tune("MOVE", SHIFT);
    int k = 0;
    for (; k < 2; k++) if (g_pics[k].w == w && g_pics[k].h == h) return g_pics[k].p;
    k = g_pics[0].w ? 1 : 0;
    for (int i = 0; i < PICS; i++) if (g_pics[k].p[i]) CVPixelBufferRelease(g_pics[k].p[i]), g_pics[k].p[i] = NULL;
    g_pics[k].w = g_pics[k].h = 0;
    int cw = w + MOVE * PICS;
    uint8_t *c = malloc((size_t)cw * h * 4);
    if (!c) return NULL;
    uint32_t seed = 12345, *rnd = malloc(257 * 257 * sizeof *rnd);
    if (!rnd) { free(c); return NULL; }
    for (int i = 0; i < 257 * 257; i++) { seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5; rnd[i] = seed; }
    for (int y = 0; y < h; y++) for (int x = 0; x < cw; x++) {
        int v[3] = {0, 0, 0};
        for (int o = FINE; o <= FINE + 4; o += 2) {                   /* patches of 16, 64 and 256 pixels, blended */
            int s = 1 << o, X = x >> o, Y = y >> o, fx = x & (s - 1), fy = y & (s - 1);
            for (int q = 0; q < 4; q++) {
                uint32_t r = rnd[((Y + (q >> 1)) & 255) * 257 + ((X + (q & 1)) & 255)];
                int f = ((q & 1) ? fx : s - fx) * ((q >> 1) ? fy : s - fy);
                for (int b = 0; b < 3; b++) v[b] += (int)(((int64_t)((r >> (b * 8)) & 255) * f) >> (2 * o));
            }
        }
        uint32_t n = rnd[(y & 255) * 257 + (x & 255)];
        uint8_t *d = c + ((size_t)y * cw + x) * 4;
        for (int b = 0; b < 3; b++) { int z = v[b] / 3 + (int)(((n >> (b * 8)) & 255) * NOISE >> 8) - NOISE / 2; d[b] = (uint8_t)(z < 0 ? 0 : z > 255 ? 255 : z); }
        d[3] = 255;
    }
    free(rnd);
    const void *ek[] = {kCVPixelBufferIOSurfacePropertiesKey, kCVPixelBufferMetalCompatibilityKey};
    CFDictionaryRef e = CFDictionaryCreate(NULL, NULL, NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    const void *ev[] = {e, kCFBooleanTrue};
    CFDictionaryRef a = CFDictionaryCreate(NULL, ek, ev, 2, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    int ok = 1;
    for (int i = 0; i < PICS && ok; i++) {
        CVPixelBufferRef p = NULL;
        if (CVPixelBufferCreate(NULL, w, h, kCVPixelFormatType_32BGRA, a, &p) || !p) { ok = 0; break; }
        g_pics[k].p[i] = p;
        CVPixelBufferLockBaseAddress(p, 0);
        size_t bpr = CVPixelBufferGetBytesPerRow(p);
        for (int y = 0; y < h; y++) memcpy((uint8_t *)CVPixelBufferGetBaseAddress(p) + y * bpr, c + ((size_t)y * cw + i * MOVE) * 4, (size_t)w * 4);
        CVPixelBufferUnlockBaseAddress(p, 0);
        CVBufferSetAttachment(p, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, kCVAttachmentMode_ShouldPropagate);
        CVBufferSetAttachment(p, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, kCVAttachmentMode_ShouldPropagate);
        CVBufferSetAttachment(p, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, kCVAttachmentMode_ShouldPropagate);
    }
#ifdef ENCTEST_TUNE
    if (getenv("RAW")) {
        FILE *f = fopen(getenv("RAW"), "rb");
        for (int i = 0; f && i < PICS && ok; i++) {
            CVPixelBufferLockBaseAddress(g_pics[k].p[i], 0);
            size_t bpr = CVPixelBufferGetBytesPerRow(g_pics[k].p[i]);
            for (int y = 0; y < h; y++) ok &= fread((uint8_t *)CVPixelBufferGetBaseAddress(g_pics[k].p[i]) + y * bpr, (size_t)w * 4, 1, f) == 1;
            CVPixelBufferUnlockBaseAddress(g_pics[k].p[i], 0);
        }
        if (f) fclose(f);
        else ok = 0;
    }
#endif
    CFRelease(a); CFRelease(e); free(c);
    if (!ok) return NULL;
    g_pics[k].w = w; g_pics[k].h = h;
    return g_pics[k].p;
}

void mc_enctest_free(void) {
    for (int k = 0; k < 2; k++) {
        for (int i = 0; i < PICS; i++) if (g_pics[k].p[i]) CVPixelBufferRelease(g_pics[k].p[i]), g_pics[k].p[i] = NULL;
        g_pics[k].w = g_pics[k].h = 0;
    }
}

typedef struct {
    const mc_enctest_job *j;
    VTCompressionSessionRef s;
    CVPixelBufferRef *pic;
    dispatch_semaphore_t room;          /* as fast as it goes: six under way at most */
    atomic_llong done;
    int64_t t0, lost;
    atomic_int *stop, off;
    int realtime;
    pthread_t t;
} sess;

static void on_packet(void *ref, void *fr, OSStatus st, VTEncodeInfoFlags fl, CMSampleBufferRef sb) {
    (void)fr; (void)st; (void)fl; (void)sb;
    sess *e = ref;
    atomic_fetch_add(&e->done, 1);
    if (!e->realtime) dispatch_semaphore_signal(e->room);
}

static void set_int(VTCompressionSessionRef s, CFStringRef k, int64_t v) {
    CFNumberRef n = CFNumberCreate(NULL, kCFNumberSInt64Type, &v);
    VTSessionSetProperty(s, k, n);
    CFRelease(n);
}

static OSStatus open_session(sess *e) {
    const mc_enctest_job *j = e->j;
    int hevc = !strcmp(j->codec, "hevc"), h264 = !strcmp(j->codec, "h264");
    CMVideoCodecType t = hevc ? kCMVideoCodecType_HEVC : h264 ? kCMVideoCodecType_H264
        : !strcmp(j->codec, "prores_proxy") ? kCMVideoCodecType_AppleProRes422Proxy : !strcmp(j->codec, "prores_lt") ? kCMVideoCodecType_AppleProRes422LT
        : !strcmp(j->codec, "prores_hq") ? kCMVideoCodecType_AppleProRes422HQ : kCMVideoCodecType_AppleProRes422;
    const void *k[] = {kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder}, *v[] = {kCFBooleanTrue};
    CFDictionaryRef spec = CFDictionaryCreate(NULL, k, v, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    OSStatus r = VTCompressionSessionCreate(NULL, j->width, j->height, t, spec, NULL, NULL, on_packet, e, &e->s);
    CFRelease(spec);
    if (r) return r;
    double fps = (double)j->fps_num / j->fps_den;
    VTSessionSetProperty(e->s, kVTCompressionPropertyKey_ColorPrimaries, kCVImageBufferColorPrimaries_ITU_R_709_2);
    VTSessionSetProperty(e->s, kVTCompressionPropertyKey_TransferFunction, kCVImageBufferTransferFunction_ITU_R_709_2);
    VTSessionSetProperty(e->s, kVTCompressionPropertyKey_YCbCrMatrix, kCVImageBufferYCbCrMatrix_ITU_R_709_2);
    if (tune("EXPECT", 1)) set_int(e->s, kVTCompressionPropertyKey_ExpectedFrameRate, (int64_t)(fps + .5));
#ifdef ENCTEST_TUNE
    if (tune("RT", -1) >= 0) VTSessionSetProperty(e->s, kVTCompressionPropertyKey_RealTime, tune("RT", -1) ? kCFBooleanTrue : kCFBooleanFalse);
    if (tune("POWER", -1) >= 0) VTSessionSetProperty(e->s, kVTCompressionPropertyKey_MaximizePowerEfficiency, tune("POWER", -1) ? kCFBooleanTrue : kCFBooleanFalse);
#endif
    if (hevc || h264) {
        VTSessionSetProperty(e->s, kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse);
        VTSessionSetProperty(e->s, kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality, kCFBooleanTrue);
        if (h264) VTSessionSetProperty(e->s, kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_H264_High_AutoLevel);
        if (j->kbps < 0) {
            float q = (float)-j->kbps / 100;
            CFNumberRef n = CFNumberCreate(NULL, kCFNumberFloatType, &q);
            VTSessionSetProperty(e->s, kVTCompressionPropertyKey_Quality, n);
            CFRelease(n);
            set_int(e->s, kVTCompressionPropertyKey_MaxKeyFrameInterval, tune("FORCEKEY", 0) ? 120 : 1);
        } else {
            set_int(e->s, kVTCompressionPropertyKey_AverageBitRate, j->kbps * 1000LL);
            set_int(e->s, kVTCompressionPropertyKey_MaxKeyFrameInterval, (int64_t)(2 * fps + .99));
            if (j->limit_pct > 0) {
                int64_t b = j->kbps * 125LL * j->limit_pct / 100, one = 1;
                CFNumberRef x[2] = {CFNumberCreate(NULL, kCFNumberSInt64Type, &b), CFNumberCreate(NULL, kCFNumberSInt64Type, &one)};
                CFArrayRef l = CFArrayCreate(NULL, (const void **)x, 2, &kCFTypeArrayCallBacks);
                VTSessionSetProperty(e->s, kVTCompressionPropertyKey_DataRateLimits, l);
                CFRelease(l); CFRelease(x[0]); CFRelease(x[1]);
            }
        }
    }
    return VTCompressionSessionPrepareToEncodeFrames(e->s);
}

static void *feed(void *a) {
    sess *e = a;
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INITIATED, 0);
    const mc_enctest_job *j = e->j;
    CFDictionaryRef key = NULL;
#ifdef ENCTEST_TUNE
    if (j->kbps < 0 && tune("FORCEKEY", 0)) {
        const void *kk[] = {kVTEncodeFrameOptionKey_ForceKeyFrame}, *kv[] = {kCFBooleanTrue};
        key = CFDictionaryCreate(NULL, kk, kv, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    }
#endif
    for (int64_t i = 0; !atomic_load(e->stop) && !atomic_load(&e->off); i++) {
        if (e->realtime) {
            int64_t at = e->t0 + i * 1000000 * j->fps_den / j->fps_num, now;
            while ((now = mc_now_us()) < at && !atomic_load(e->stop)) mc_sleep_us(at - now > 20000 ? 20000 : at - now);
            if (atomic_load(e->stop)) break;
            if ((now - e->t0) * j->fps_num / j->fps_den / 1000000 - e->lost - atomic_load(&e->done) >= j->fps_num / j->fps_den) { e->lost++; continue; }       /* a second behind: what the app drops too */
        } else {
            if (dispatch_semaphore_wait(e->room, dispatch_time(DISPATCH_TIME_NOW, 100000000))) { i--; continue; }
        }
        int64_t m = i % (2 * PICS - 2);
        CVPixelBufferRef p = e->pic[m < PICS ? m : 2 * PICS - 2 - m];
        if (VTCompressionSessionEncodeFrame(e->s, p, CMTimeMake(i * j->fps_den, j->fps_num), kCMTimeInvalid, key, NULL, NULL)) {
            e->lost++;
            if (!e->realtime) dispatch_semaphore_signal(e->room);
        }
    }
    return NULL;
}

void mc_enctest_run(const mc_enctest_job *jobs, int n, double seconds, int realtime, const int *cancel, mc_enctest_result *r) {
    memset(r, 0, sizeof *r);
    if (n < 1 || n > MAXJOBS) { r->error = -2; return; }
    sess *e = calloc((size_t)n, sizeof *e);
    if (!e) { r->error = -2; return; }
    atomic_int stop = 0;
    int threads = 0;
    const volatile int *c = cancel;
    for (int i = 0; i < n && !r->error; i++) {
        e[i].j = &jobs[i]; e[i].stop = &stop; e[i].realtime = realtime;
        e[i].room = dispatch_semaphore_create(0);       /* made empty and filled: libdispatch traps when one goes away with less than it was made with */
        for (int k = 0; k < 6; k++) dispatch_semaphore_signal(e[i].room);
        if (!(e[i].pic = pictures(jobs[i].width, jobs[i].height))) { r->error = -2; break; }
#ifdef ENCTEST_TUNE
        int way = tune("MAKEWAY", 0) && jobs[i].kbps >= 0;
        int64_t w0 = mc_now_us();
        if (way) {
            for (int k = 0; k < i; k++) if (jobs[k].kbps < 0) e[k].off = 1;
            for (int k = 0; k < i; k++) if (jobs[k].kbps < 0) {
                pthread_join(e[k].t, NULL);
                VTCompressionSessionCompleteFrames(e[k].s, kCMTimeInvalid); VTCompressionSessionInvalidate(e[k].s); CFRelease(e[k].s); e[k].s = NULL;
            }
        }
#endif
#ifdef ENCTEST_TUNE
        if (tune("TEMP", 0) && jobs[i].kbps >= 0) {     /* FFmpeg opens one first to learn the header */
            open_session(&e[i]); VTCompressionSessionEncodeFrame(e[i].s, e[i].pic[0], CMTimeMake(0, 60), kCMTimeInvalid, NULL, NULL, NULL);
            VTCompressionSessionCompleteFrames(e[i].s, kCMTimeInvalid); VTCompressionSessionInvalidate(e[i].s); CFRelease(e[i].s); e[i].s = NULL;
        }
#endif
        OSStatus s = open_session(&e[i]);
#ifdef ENCTEST_TUNE
        if (!s && tune("PRIME", 0)) {                   /* one picture at once, the rest when all are open */
            VTCompressionSessionEncodeFrame(e[i].s, e[i].pic[1], CMTimeMake(-60, 60), kCMTimeInvalid, NULL, NULL, NULL);
            VTCompressionSessionCompleteFrames(e[i].s, kCMTimeInvalid); atomic_store(&e[i].done, 0);
            mc_sleep_us(tune("PRIME", 0) * 1000);
        }
#endif
        if (s) { r->error = (int)s; break; }
        CFTypeRef hw = NULL;
        if (VTSessionCopyProperty(e[i].s, kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder, NULL, &hw) == 0 && hw) {
            r->hardware += hw == kCFBooleanTrue;
            CFRelease(hw);
        }
        if (c && *c) r->error = -1;
        if (realtime == 3) { e[i].t0 = mc_now_us(); if (!pthread_create(&e[i].t, NULL, feed, &e[i])) threads++; else r->error = -2; mc_sleep_us(60000); }
#ifdef ENCTEST_TUNE
        if (tune("STAGGER", 0) && realtime) { e[i].t0 = mc_now_us(); if (!pthread_create(&e[i].t, NULL, feed, &e[i])) threads++; mc_sleep_us(tune("STAGGER", 0) * 1000); }
        if (way) {
            e[i].t0 = mc_now_us(); if (!pthread_create(&e[i].t, NULL, feed, &e[i])) threads++;
            mc_sleep_us(tune("MAKEWAY", 1) * 1000);
            for (int k = 0; k < i; k++) if (jobs[k].kbps < 0) {
                open_session(&e[k]); e[k].off = 0; atomic_store(&e[k].done, 0); e[k].lost = 0; e[k].t0 = mc_now_us(); pthread_create(&e[k].t, NULL, feed, &e[k]);
            }
            fprintf(stderr, "gap %.0f ms  ", (mc_now_us() - w0) / 1e3);
        }
        if (getenv("DELAYS") && realtime) {      /* as the app starts them: ms after each one */
            const char *d = getenv("DELAYS");
            for (int k = 0; k < i && d; k++) if ((d = strchr(d, ','))) d++;
            if (!way) { e[i].t0 = mc_now_us(); if (!pthread_create(&e[i].t, NULL, feed, &e[i])) threads++; }
            mc_sleep_us((d ? atoi(d) : 0) * 1000);
        }
#endif
    }
#ifdef ENCTEST_TUNE
    if (tune("REOPEN", 0) && !r->error) {        /* 1: Replay's, one after the other; 2: everything else; 3: Replay's, all closed before they open again */
        int which = tune("REOPEN", 0);
        mc_sleep_us(300000);
        for (int pass = 0; pass < (which == 3 ? 2 : 1); pass++) for (int i = 0; i < n; i++) {
            if ((jobs[i].kbps < 0) == (which == 2)) continue;
            if (which != 3 || pass == 0) {
                e[i].off = 1; pthread_join(e[i].t, NULL); e[i].off = 0;
                VTCompressionSessionCompleteFrames(e[i].s, kCMTimeInvalid); VTCompressionSessionInvalidate(e[i].s); CFRelease(e[i].s); e[i].s = NULL;
            }
            if (which != 3 || pass == 1) {
                open_session(&e[i]); atomic_store(&e[i].done, 0); e[i].lost = 0; e[i].t0 = mc_now_us(); pthread_create(&e[i].t, NULL, feed, &e[i]); mc_sleep_us(tune("STAGGER", 50) * 1000);
            }
        }
    }
#endif
    if (!r->error) {
#ifdef ENCTEST_TUNE
        mc_sleep_us(tune("IDLE", 0) * 1000);
#endif
        int64_t t0 = mc_now_us() + 20000;
        for (int i = threads; i < n; i++) { e[i].t0 = t0; if (pthread_create(&e[i].t, NULL, feed, &e[i])) { r->error = -2; break; } threads++; }
        /* the first pictures are slower: they start the clock of the free run only after a while */
        int64_t warm = realtime == 2 ? 1000000 : realtime ? 0 : 400000, from = t0 + warm, to = from + (int64_t)(seconds * 1e6), a[MAXJOBS] = {0}, now;
        while ((now = mc_now_us()) < from && !(c && *c)) mc_sleep_us(5000);
        from = mc_now_us();
        for (int i = 0; i < n; i++) a[i] = atomic_load(&e[i].done);
        while ((now = mc_now_us()) < to && !(c && *c) && !r->error) mc_sleep_us(5000);
        double s = (mc_now_us() - from) / 1e6;
        r->least = 1e9;
        for (int i = 0; i < n; i++) {
            int64_t d = atomic_load(&e[i].done);
            double x = s > 0 ? (d - a[i]) / s : 0;
            r->total += x;
            if (x < r->least) r->least = x;
#ifdef ENCTEST_TUNE
            if (realtime) printf("%s%s%.0f", i ? " " : "each ", jobs[i].kbps < 0 ? "R" : jobs[i].codec[0] == 'h' && jobs[i].codec[1] == '2' ? "A" : "H", x);
            if (realtime && i == n - 1) printf("  ");
#endif
            if (realtime) {      /* against the clock: the encoder holds up the thread that feeds it once about 12 pictures wait */
                int b = (int)((mc_now_us() - e[i].t0) * jobs[i].fps_num / jobs[i].fps_den / 1000000 - e[i].lost - d);
                if (b > r->behind) r->behind = b;
                r->lost += (int)e[i].lost;
            }
        }
        if (c && *c && !r->error) r->error = -1;
    }
    atomic_store(&stop, 1);
    for (int i = 0; i < threads; i++) pthread_join(e[i].t, NULL);
    for (int i = 0; i < n; i++) {
        if (e[i].s) {
            VTCompressionSessionCompleteFrames(e[i].s, kCMTimeInvalid);
            VTCompressionSessionInvalidate(e[i].s);
            CFRelease(e[i].s);
        }
        if (e[i].room) dispatch_release(e[i].room);
    }
    free(e);
}
