/* 3.0.2: a Mac with two H.264/HEVC encoding engines: does macOS spread the sessions evenly, also after some are stopped and others started?
     encoder_engines <raw 1920x1080 bgra file> split <h264:6> <rounds>            as fast as it goes: sessions that share an engine share its speed
     encoder_engines <raw ...> cpu <sw_h264|sw_hevc|sw_prores_lt|h264|hevc>:<n> <seconds>     59.94; Apple's own CPU encoders; what they cost the CPU
   No API names or chooses the engine, so it is read from the speeds: 6 equal sessions all at the same speed = 3 + 3; four slow and two fast = 4 + 2. */
#include <CoreVideo/CoreVideo.h>
#include <VideoToolbox/VideoToolbox.h>
#include <mach/mach.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
enum { W = 1920, H = 1080, PICS = 24, MOST = 16 };
typedef struct { VTCompressionSessionRef s; dispatch_semaphore_t room; atomic_llong done, late; atomic_int on; pthread_t t; char codec[16]; } enc;
static CVPixelBufferRef pic[PICS]; static int npic, paced;
static double now(void) { return (double)clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9; }
static void out(void *r, void *f, OSStatus st, VTEncodeInfoFlags fl, CMSampleBufferRef b) { enc *e = r; (void)f; (void)fl; if (!st && b) e->done++; dispatch_semaphore_signal(e->room); }
static void *run(void *a) {
    enc *e = a; double t0 = now();
    for (int64_t i = 0; e->on; i++) {
        if (paced) { double d = t0 + (double)i * 1001 / 60000 - now(); if (d > 0) usleep((useconds_t)(d * 1e6)); else if (d < -.5) { e->late++; t0 = now() - (double)i * 1001 / 60000; } }
        dispatch_semaphore_wait(e->room, DISPATCH_TIME_FOREVER); int m = 2 * npic - 2, j = (int)(i % m); if (j >= npic) j = m - j;
        if (VTCompressionSessionEncodeFrame(e->s, pic[j], CMTimeMake(i * 1001, 60000), kCMTimeInvalid, NULL, NULL, NULL)) dispatch_semaphore_signal(e->room);
    }
    VTCompressionSessionCompleteFrames(e->s, kCMTimeInvalid); return NULL;
}
static int start(enc *e) {
    int sw = !strncmp(e->codec, "sw_", 3); const char *c = e->codec + (sw ? 3 : 0); CMVideoCodecType t = !strcmp(c, "h264") ? kCMVideoCodecType_H264 : !strcmp(c, "hevc") ? kCMVideoCodecType_HEVC : kCMVideoCodecType_AppleProRes422LT;
    CFStringRef id = !strcmp(c, "h264") ? CFSTR("com.apple.videotoolbox.videoencoder.h264") : !strcmp(c, "hevc") ? CFSTR("com.apple.videotoolbox.videoencoder.hevc.vcp") : CFSTR("com.apple.videotoolbox.videoencoder.prores-422lt");
    const void *k1[] = {kVTVideoEncoderSpecification_EncoderID}, *v1[] = {id}, *k2[] = {kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder}, *v2[] = {kCFBooleanTrue};
    CFDictionaryRef sp = CFDictionaryCreate(NULL, sw ? k1 : k2, sw ? v1 : v2, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    e->done = 0; e->late = 0; e->room = dispatch_semaphore_create(6); OSStatus r = VTCompressionSessionCreate(NULL, W, H, t, sp, NULL, NULL, out, e, &e->s); CFRelease(sp); if (r) { printf("%s: no session (%d)\n", e->codec, (int)r); return -1; }
    if (t != kCMVideoCodecType_AppleProRes422LT) { int b = 8000000, g = 120, f = 60; CFNumberRef n; n = CFNumberCreate(NULL, kCFNumberIntType, &b); VTSessionSetProperty(e->s, kVTCompressionPropertyKey_AverageBitRate, n); CFRelease(n); n = CFNumberCreate(NULL, kCFNumberIntType, &g); VTSessionSetProperty(e->s, kVTCompressionPropertyKey_MaxKeyFrameInterval, n); CFRelease(n); n = CFNumberCreate(NULL, kCFNumberIntType, &f); VTSessionSetProperty(e->s, kVTCompressionPropertyKey_ExpectedFrameRate, n); CFRelease(n);
        VTSessionSetProperty(e->s, kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse); VTSessionSetProperty(e->s, kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality, kCFBooleanTrue); }
    CFBooleanRef hw = NULL; VTSessionCopyProperty(e->s, kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder, NULL, &hw); if ((hw == kCFBooleanTrue) == sw) printf("(%s runs in %s) ", e->codec, sw ? "HARDWARE" : "SOFTWARE"); if (hw) CFRelease(hw);
    e->on = 1; return pthread_create(&e->t, NULL, run, e);
}
static void stop(enc *e) { e->on = 0; pthread_join(e->t, NULL); VTCompressionSessionInvalidate(e->s); CFRelease(e->s); e->s = NULL; }
static void cpu(uint64_t *busy, uint64_t *all) { host_cpu_load_info_data_t c; mach_msg_type_number_t n = HOST_CPU_LOAD_INFO_COUNT; if (host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, (host_info_t)&c, &n)) return; *busy = (uint64_t)c.cpu_ticks[CPU_STATE_USER] + c.cpu_ticks[CPU_STATE_SYSTEM] + c.cpu_ticks[CPU_STATE_NICE]; *all = *busy + c.cpu_ticks[CPU_STATE_IDLE]; }
int main(int argc, char **argv) {
    if (argc < 5) return 2; paced = !strcmp(argv[2], "cpu"); FILE *f = fopen(argv[1], "rb"); if (!f) return 2; uint8_t *row = malloc(W * H * 4); VTPixelTransferSessionRef tr = NULL; VTPixelTransferSessionCreate(NULL, &tr);
    const void *k[] = {kCVPixelBufferIOSurfacePropertiesKey}; CFDictionaryRef none = CFDictionaryCreate(NULL, NULL, NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks); const void *v[] = {none}; CFDictionaryRef at = CFDictionaryCreate(NULL, k, v, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    while (npic < PICS && fread(row, W * H * 4, 1, f) == 1) {
        CVPixelBufferRef p = NULL; CVPixelBufferCreate(NULL, W, H, kCVPixelFormatType_32BGRA, at, &p); CVPixelBufferLockBaseAddress(p, 0); size_t b = CVPixelBufferGetBytesPerRow(p); for (int y = 0; y < H; y++) memcpy((uint8_t *)CVPixelBufferGetBaseAddress(p) + y * b, row + y * W * 4, W * 4); CVPixelBufferUnlockBaseAddress(p, 0);
        CVPixelBufferCreate(NULL, W, H, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, at, &pic[npic]); VTPixelTransferSessionTransferImage(tr, p, pic[npic++]); CVPixelBufferRelease(p);
    }
    if (npic < 2) return 2; static enc e[MOST]; char c[16]; int n = 0, rounds = atoi(argv[4]); if (sscanf(argv[3], "%15[^:]:%d", c, &n) != 2 || n < 1 || n > MOST) return 2;
    uint64_t b0 = 0, a0 = 0, b1 = 0, a1 = 0; if (paced) { cpu(&b0, &a0); sleep(5); cpu(&b1, &a1); } double idle = a1 > a0 ? 100.0 * (double)(b1 - b0) / (double)(a1 - a0) : 0;
    for (int i = 0; i < n; i++) { strcpy(e[i].codec, c); if (start(&e[i])) return 3; }
    if (paced) {
        sleep(3); long long d0[MOST]; for (int i = 0; i < n; i++) d0[i] = e[i].done; cpu(&b0, &a0); double t = now(); sleep((unsigned)rounds); cpu(&b1, &a1); t = now() - t; double least = 1e9; for (int i = 0; i < n; i++) { double x = (double)(e[i].done - d0[i]) / t; if (x < least) least = x; }
        printf("cpu %s: slowest %.1f of 59.94 pictures/s; CPU of the whole Mac %.0f %%, before %.0f %%\n", argv[3], least, 100.0 * (double)(b1 - b0) / (double)(a1 - a0), idle); for (int i = 0; i < n; i++) stop(&e[i]); return 0;
    }
    srand(7); for (int r = 0; r < rounds; r++) {
        long long d0[MOST]; sleep(1); for (int i = 0; i < n; i++) d0[i] = e[i].done; double t = now(); sleep(3); t = now() - t; double sum = 0, lo = 1e9, hi = 0; printf("round %d:", r); for (int i = 0; i < n; i++) { double x = (double)(e[i].done - d0[i]) / t; sum += x; if (x < lo) lo = x; if (x > hi) hi = x; printf(" %.0f", x); }
        printf("  total %.0f  %s\n", sum, hi < lo * 1.15 ? "even" : "UNEVEN"); fflush(stdout);
        if (r + 1 < rounds && n > 2) { int x = rand() % n, y = (x + 1 + rand() % (n - 1)) % n; stop(&e[x]); stop(&e[y]); if (start(&e[x]) || start(&e[y])) return 3; }      /* as when the operator stops two recordings and starts two others */
    }
    for (int i = 0; i < n; i++) stop(&e[i]); return 0;
}
