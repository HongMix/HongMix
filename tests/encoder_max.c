/* 3.0.2: how many 1080p pictures a second can this Mac encode at once, with nothing of HongMix around it - and with only its output
   code (mc_output.c)? The difference to what the app manages is what the app wastes.
     encoder_max <raw 1920x1080 bgra file> vt <hevc:7,h264:2> <seconds> [nv12] [realtime=0|1] [speed] [kbps=8000]    as fast as it goes
     encoder_max <raw ...> out <hevc:7,h264:2> <seconds> <folder> [kbps=8000]                                         59.94, mc_output files
   Every session gets the same busy pictures (IOSurface buffers, as the app hands them over). */
#include "mc_core.h"
#include "mc_util.h"
#include <CoreVideo/CoreVideo.h>
#include <VideoToolbox/VideoToolbox.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static int W = 1920, H = 1080;         /* UHD=1 in the environment: 3840x2160 */
#define MAXP 32
static CVPixelBufferRef pic[MAXP]; static int npic, nv12, realtime = -1, speed, kbps = 8000, cap, fps = 60, maysw, level, win = 1, vbr, cbr, ctl, cuts; static atomic_int go_on = 1;
typedef struct { char codec[16]; VTCompressionSessionRef s; dispatch_semaphore_t room; atomic_llong done, lost; pthread_t t; int hw; atomic_llong sent; int64_t n, win, peak, all, seen, ten[10], peak10; } enc;
static CVPixelBufferRef make(OSType f) {
    const void *k[] = {kCVPixelBufferIOSurfacePropertiesKey, kCVPixelBufferMetalCompatibilityKey}; CFDictionaryRef e = CFDictionaryCreate(NULL, NULL, NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    const void *v[] = {e, kCFBooleanTrue}; CFDictionaryRef a = CFDictionaryCreate(NULL, k, v, 2, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CVPixelBufferRef p = NULL; CVPixelBufferCreate(NULL, W, H, f, a, &p); CFRelease(a); CFRelease(e); return p;
}
static void out(void *ref, void *fr, OSStatus st, VTEncodeInfoFlags fl, CMSampleBufferRef sb) { enc *e = ref; (void)fr; if (st == 0 && sb && !(fl & kVTEncodeInfo_FrameDropped)) { e->done++; size_t z = CMSampleBufferGetTotalSampleSize(sb); e->win += z; if (++e->n % fps == 0) { if (e->n > 2 * fps) { e->all += e->win; e->seen++; if (e->win > e->peak) e->peak = e->win; int64_t t = 0; e->ten[e->seen % 10] = e->win; for (int j = 0; j < 10; j++) t += e->ten[j]; if (e->seen >= 10 && t > e->peak10) e->peak10 = t; } e->win = 0; } } else e->lost++; atomic_fetch_add(&e->sent, st == 0 && sb ? CMSampleBufferGetTotalSampleSize(sb) : 0); dispatch_semaphore_signal(e->room); }
static void seti(VTCompressionSessionRef s, CFStringRef k, int v) { CFNumberRef n = CFNumberCreate(NULL, kCFNumberIntType, &v); VTSessionSetProperty(s, k, n); CFRelease(n); }
static OSStatus setr(VTCompressionSessionRef s, CFStringRef k, int v) { CFNumberRef n = CFNumberCreate(NULL, kCFNumberIntType, &v); OSStatus r = VTSessionSetProperty(s, k, n); CFRelease(n); return r; }
static void *run(void *a) {
    enc *e = a; for (int64_t i = 0; go_on; i++) {
        dispatch_semaphore_wait(e->room, DISPATCH_TIME_FOREVER);
        /* ctl: no limit; the app looks once a second at what has been written since the start and works the difference off over ctl seconds */
        if (ctl && i && i % fps == 0) { double want = kbps * 125.0 * i / fps, over = (atomic_load(&e->sent) - want) * 8 / ctl, b = kbps * 1000.0 - over; if (b > kbps * 1050.0) b = kbps * 1050.0; if (b < kbps * 300.0) b = kbps * 300.0; seti(e->s, kVTCompressionPropertyKey_AverageBitRate, (int)b); }
        int64_t m = npic / (cuts ? 2 : 1), j = i % (2 * m - 2); j = (j < m ? j : 2 * m - 2 - j) + (cuts && i / (fps / 2) % 2 ? m : 0);      /* cuts: the second half of the pictures is another scene; a hard cut every half second */
        if (VTCompressionSessionEncodeFrame(e->s, pic[j], CMTimeMake(i * 1001, fps * 1000), kCMTimeInvalid, NULL, NULL, NULL)) { e->lost++; dispatch_semaphore_signal(e->room); }
    }
    VTCompressionSessionCompleteFrames(e->s, kCMTimeInvalid); return NULL;
}
int main(int argc, char **argv) {
    if (argc < 5) return 2;
    int app = !strcmp(argv[2], "out"); double sec = atof(argv[4]); for (int i = 5; i < argc; i++) { if (!strcmp(argv[i], "nv12")) nv12 = 1; if (!strcmp(argv[i], "speed")) speed = 1; sscanf(argv[i], "realtime=%d", &realtime); sscanf(argv[i], "kbps=%d", &kbps); sscanf(argv[i], "cap=%d", &cap); sscanf(argv[i], "fps=%d", &fps); sscanf(argv[i], "level=%d", &level); sscanf(argv[i], "win=%d", &win); sscanf(argv[i], "vbr=%d", &vbr); sscanf(argv[i], "cbr=%d", &cbr); sscanf(argv[i], "ctl=%d", &ctl); if (!strcmp(argv[i], "cuts")) cuts = 1; if (!strcmp(argv[i], "allow_sw")) maysw = 1; }
    if (getenv("UHD")) { W = 3840; H = 2160; } if (getenv("SIZE")) sscanf(getenv("SIZE"), "%dx%d", &W, &H);
    FILE *f = fopen(argv[1], "rb"); if (!f) return 2; uint8_t *row = malloc(W * H * 4); VTPixelTransferSessionRef tr = NULL; VTPixelTransferSessionCreate(NULL, &tr);
    while (npic < MAXP && fread(row, W * H * 4, 1, f) == 1) {
        CVPixelBufferRef p = make(kCVPixelFormatType_32BGRA); CVPixelBufferLockBaseAddress(p, 0); size_t bpr = CVPixelBufferGetBytesPerRow(p); for (int y = 0; y < H; y++) memcpy((uint8_t *)CVPixelBufferGetBaseAddress(p) + y * bpr, row + y * W * 4, W * 4); CVPixelBufferUnlockBaseAddress(p, 0);
        if (nv12) { CVPixelBufferRef q = make(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange); VTPixelTransferSessionTransferImage(tr, p, q); CVPixelBufferRelease(p); p = q; }
        pic[npic++] = p;
    }
    if (npic < 2) return 2;
    enc e[24]; memset(e, 0, sizeof e); int n = 0; char list[256]; snprintf(list, sizeof list, "%s", argv[3]);
    for (char *t = strtok(list, ","); t; t = strtok(NULL, ",")) { char c[16]; int k = 1; sscanf(t, "%15[^:]:%d", c, &k); while (k-- > 0 && n < 24) strcpy(e[n++].codec, c); }
    if (app) {
        mc_output *o[24]; char path[24][1024]; mc_output_stats st;
        for (int i = 0; i < n; i++) { snprintf(path[i], 1024, "%s/e%02d.mov", argv[5], i); mc_output_config oc = {.url = path[i], .format = "mov", .width = W, .height = H, .fps_num = 60000, .fps_den = 1001, .video_kbps = kbps, .audio_kbps = 160, .video_codec = !strncmp(e[i].codec, "i_", 2) ? e[i].codec + 2 : !strncmp(e[i].codec, "sw_", 3) ? e[i].codec + 3 : e[i].codec, .keyint_frames = !strncmp(e[i].codec, "i_", 2) ? 1 : 60, .hardware = strncmp(e[i].codec, "sw_", 3) != 0, .pixelbuffer_input = 1}; if (!strcmp(e[i].codec, "i_hevc")) oc.video_kbps = -65; if (!strcmp(e[i].codec, "i_h264")) oc.video_kbps = 100000;      /* i_ = as Replay: every picture a keyframe, its default quality; sw_ = prefer hardware off */ if (!(o[i] = mc_output_open(&oc, NULL, NULL))) return 2; }
        for (int i = 0; i < n; i++) for (int k = 0; k < 600; k++) { mc_output_get_stats(o[i], &st); if (st.state == MC_STATE_RUNNING) break; mc_sleep_us(5000); }
        int64_t t0 = mc_now_us(), k = 0, end = 0, s0 = 0; float z[2 * 900] = {0};
        for (; k < (int64_t)(sec * 59.94); k++) { end = (k + 1) * 48000 * 1001 / 60000; for (int i = 0; i < n; i++) { mc_output_push_pixelbuffer(o[i], pic[k % npic], k); mc_output_push_audio(o[i], z, (int)(end - s0)); } s0 = end; int64_t d = t0 + (k + 1) * 1001000 / 60 - mc_now_us(); if (d > 0) mc_sleep_us(d); }
        int64_t lost = 0; for (int i = 0; i < n; i++) { char tx[1024] = ""; mc_output_timing_text(o[i], tx, sizeof tx); mc_output_finish(o[i], &st); lost += st.frames_lost; printf("  %s lost %lld  %s\n", e[i].codec, (long long)st.frames_lost, tx); }
        printf("out %s: %d x 59.94, %.0f s: %.1f pictures/s written, lost %lld of %lld\n", argv[3], n, sec, (double)(k * n - lost) / sec, (long long)lost, (long long)k * n); return 0;
    }
    for (int i = 0; i < n; i++) {
        e[i].room = dispatch_semaphore_create(6); if (i == 0 && getenv("UHD")) printf("UHD "); CMVideoCodecType ct = !strcmp(e[i].codec, "hevc") ? kCMVideoCodecType_HEVC : !strcmp(e[i].codec, "h264") ? kCMVideoCodecType_H264 : !strcmp(e[i].codec, "prores") ? kCMVideoCodecType_AppleProRes422 : !strcmp(e[i].codec, "prores_proxy") ? kCMVideoCodecType_AppleProRes422Proxy : kCMVideoCodecType_AppleProRes422LT;
        const void *k[] = {kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder}, *v[] = {kCFBooleanTrue}; CFDictionaryRef sp = maysw ? NULL : CFDictionaryCreate(NULL, k, v, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);      /* allow_sw: as the app asks */
        OSStatus r = VTCompressionSessionCreate(NULL, W, H, ct, sp, NULL, NULL, out, &e[i], &e[i].s); if (sp) CFRelease(sp); if (r) { printf("session %d %s: error %d\n", i, e[i].codec, (int)r); return 3; }
        if (e[i].codec[0] == 'h') {       /* vbr=120: the newer rate control with that percentage as its maximum over win seconds; cbr=1: constant rate */
            OSStatus a = 0; if (vbr) { a = setr(e[i].s, kVTCompressionPropertyKey_VariableBitRate, kbps * 1000); a |= setr(e[i].s, kVTCompressionPropertyKey_VBVMaxBitRate, (int)(kbps * 10LL * vbr)); float w = win; CFNumberRef x = CFNumberCreate(NULL, kCFNumberFloatType, &w); a |= VTSessionSetProperty(e[i].s, kVTCompressionPropertyKey_VBVBufferDuration, x); CFRelease(x); }
            else if (cbr) a = setr(e[i].s, kVTCompressionPropertyKey_ConstantBitRate, kbps * 1000); else a = setr(e[i].s, kVTCompressionPropertyKey_AverageBitRate, kbps * 1000);
            if (a) { printf("rate control refused (%d) ", (int)a); }
            seti(e[i].s, kVTCompressionPropertyKey_MaxKeyFrameInterval, 120); VTSessionSetProperty(e[i].s, kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse); seti(e[i].s, kVTCompressionPropertyKey_ExpectedFrameRate, fps); }
        if (cap && e[i].codec[0] == 'h') {       /* cap=1: the app's 1-second limit at the same rate; cap=150: one and a half times the rate */
            int64_t b = (int64_t)kbps * 5 / 4 * (cap == 1 ? 100 : cap) * win; int one = win; CFNumberRef x[2] = {CFNumberCreate(NULL, kCFNumberSInt64Type, &b), CFNumberCreate(NULL, kCFNumberIntType, &one)}; CFArrayRef l = CFArrayCreate(NULL, (const void **)x, 2, &kCFTypeArrayCallBacks);
            if (VTSessionSetProperty(e[i].s, kVTCompressionPropertyKey_DataRateLimits, l)) printf("cap refused "); CFRelease(l); CFRelease(x[0]); CFRelease(x[1]);
        }
        if (!strcmp(e[i].codec, "h264")) {       /* level: 0 = High, the level chosen by the encoder (as the app); else that level; 1 = Main */
            CFStringRef p = level == 1 ? kVTProfileLevel_H264_Main_AutoLevel : level == 51 ? kVTProfileLevel_H264_High_5_1 : level == 52 ? kVTProfileLevel_H264_High_5_2 : kVTProfileLevel_H264_High_AutoLevel;
            if (VTSessionSetProperty(e[i].s, kVTCompressionPropertyKey_ProfileLevel, p)) printf("profile refused ");
        }
        if (realtime >= 0) VTSessionSetProperty(e[i].s, kVTCompressionPropertyKey_RealTime, realtime ? kCFBooleanTrue : kCFBooleanFalse);
        if (speed) VTSessionSetProperty(e[i].s, kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality, kCFBooleanTrue);
        VTCompressionSessionPrepareToEncodeFrames(e[i].s);
        CFBooleanRef hw = NULL; e[i].hw = VTSessionCopyProperty(e[i].s, kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder, NULL, &hw) == 0 && hw == kCFBooleanTrue; if (hw) CFRelease(hw);
    }
    for (int i = 0; i < n; i++) pthread_create(&e[i].t, NULL, run, &e[i]);
    mc_sleep_us(2000000); int64_t a[24], t0 = mc_now_us(); for (int i = 0; i < n; i++) a[i] = e[i].done; mc_sleep_us((int64_t)(sec * 1e6)); double d = (mc_now_us() - t0) / 1e6, sum = 0, least = 1e9;
    for (int i = 0; i < n; i++) { double x = (e[i].done - a[i]) / d; sum += x; if (x < least) least = x; } go_on = 0; for (int i = 0; i < n; i++) pthread_join(e[i].t, NULL);
    int hws = 0; double mean = 0, top = 0, top10 = 0; for (int i = 0; i < n; i++) { hws += e[i].hw; if (e[i].seen) { double m = e[i].all * 8e-3 / e[i].seen / kbps, p = e[i].peak * 8e-3 / kbps; mean += m / n; if (p > top) top = p; double q = e[i].peak10 * 8e-4 / kbps; if (q > top10) top10 = q; } }
    printf("[%d of %d in hardware] kbps=%d cap=%d level=%d fps=%d%s ", hws, n, kbps, cap, level, fps, maysw ? " allow_sw" : "");
    printf("vt %s%s realtime=%d%s: %.1f pictures/s in all = %.1f streams of 59.94; the slowest session %.1f/s; written / set: average %.2f, fullest second %.2f, fullest 10 s %.2f%s%s\n", argv[3], nv12 ? " nv12" : " bgra", realtime, speed ? " speed" : "", sum, sum / 59.94, least, mean, top, top10, cuts ? " cuts" : "", ctl ? " ctl" : vbr ? " vbr" : cbr ? " cbr" : ""); return 0;
}
