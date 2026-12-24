/* 3.0.2 (#143): closed captions through the real output path. Records ~10 s of H.264 with mc_output (VideoToolbox,
   BGRA push or zero-copy pixel buffers), sends two caption lines as CEA-608 roll-up pairs, then clears them.
   tests/cc608_core_test.sh extracts the captions with ffmpeg and compares them with the lines sent here.
   usage: cc608_core_test <file> <mpegts|mov|mp4|flv> <pixelbuffer 0|1> <cc 0|1> <fps_num> <fps_den> */
#include "mc_core.h"
#include "mc_util.h"
#include <CoreVideo/CoreVideo.h>
#include <CoreFoundation/CoreFoundation.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
int mc_pic_trace_flag = 0;   // 3.0.2: lives in mc_input.c, which this test does not link

#define W 640
#define H 360

static const char *LINES[] = {"HELLO FROM HONGMIX", "THIS IS THE SECOND CAPTION LINE, WRAPPED ACROSS TWO ROWS"};

static uint8_t par(uint8_t b) { b &= 0x7F; return __builtin_popcount(b) % 2 ? b : (uint8_t)(b | 0x80); }
static uint16_t pr(uint8_t a, uint8_t b) { return (uint16_t)(par(a) << 8 | par(b)); }

/* the same roll-up 2 sequence as CEA608.encodeLine (ASCII only): RU2×2, then per row CR×2, PAC row 15×2, chars */
static int encode(const char *text, uint16_t *out) {
    int n = 0;
    out[n++] = pr(0x14, 0x25); out[n++] = pr(0x14, 0x25);
    const char *p = text;
    while (*p) {
        int len = (int)strlen(p), take = len;
        if (len > 32) { take = 32; while (take > 0 && p[take] != ' ') take--; if (take == 0) take = 32; }
        out[n++] = pr(0x14, 0x2D); out[n++] = pr(0x14, 0x2D);
        out[n++] = pr(0x14, 0x60); out[n++] = pr(0x14, 0x60);
        for (int i = 0; i < take; i += 2) out[n++] = pr((uint8_t)p[i], i + 1 < take ? (uint8_t)p[i + 1] : 0);
        p += take; while (*p == ' ') p++;
    }
    return n;
}

static void on_status(void *u, int st, const char *m) { (void)u; fprintf(stderr, "  [out] state=%d %s\n", st, m ? m : ""); }

int main(int argc, char **argv) {
    if (argc < 7) { fprintf(stderr, "usage: cc608_core_test file format pixelbuffer cc fps_num fps_den\n"); return 2; }
    int pbuf = atoi(argv[3]), cc = atoi(argv[4]), num = atoi(argv[5]), den = atoi(argv[6]);
    mc_output_config oc = {.url = argv[1], .format = argv[2], .width = W, .height = H, .fps_num = num, .fps_den = den,
                           .video_kbps = 3000, .audio_kbps = 128, .video_codec = "h264", .keyint_frames = 2 * num / den,
                           .hardware = 1, .pixelbuffer_input = pbuf, .cc608 = cc};
    mc_output *o = mc_output_open(&oc, on_status, NULL);
    if (!o) { fprintf(stderr, "open failed\n"); return 2; }
    mc_output_stats st;
    for (int i = 0; i < 300; i++) { mc_output_get_stats(o, &st); if (st.state == MC_STATE_RUNNING) break; mc_sleep_us(10000); }
    double fps = (double)num / den;
    int frames = (int)(10 * fps);
    uint8_t *img = malloc(W * H * 4);
    float tone[4800 * 2];
    int64_t t0 = mc_now_us(), sample = 0;
    uint16_t pairs[256];
    int pushed = 0;
    for (int tick = 0; tick < frames; tick++) {
        double t = tick / fps;
        for (int y = 0; y < H; y++)
            for (int x = 0; x < W; x++) {
                uint8_t *p = img + ((size_t)y * W + x) * 4;
                p[0] = (uint8_t)(x + tick); p[1] = (uint8_t)(y + tick * 2); p[2] = (uint8_t)(tick * 3); p[3] = 255;
            }
        if (pbuf) {
            CVPixelBufferRef pb = NULL;
            CFDictionaryRef empty = CFDictionaryCreate(NULL, NULL, NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
            const void *k[] = {kCVPixelBufferIOSurfacePropertiesKey}; const void *v[] = {empty};
            CFDictionaryRef attrs = CFDictionaryCreate(NULL, k, v, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
            CVPixelBufferCreate(NULL, W, H, kCVPixelFormatType_32BGRA, attrs, &pb);
            CFRelease(attrs); CFRelease(empty);
            CVPixelBufferLockBaseAddress(pb, 0);
            uint8_t *dst = CVPixelBufferGetBaseAddress(pb); size_t bpr = CVPixelBufferGetBytesPerRow(pb);
            for (int y = 0; y < H; y++) memcpy(dst + y * bpr, img + (size_t)y * W * 4, W * 4);
            CVPixelBufferUnlockBaseAddress(pb, 0);
            mc_output_push_pixelbuffer(o, pb, tick);
            CVPixelBufferRelease(pb);
        } else {
            mc_output_push_video(o, img, W * 4, tick);
        }
        int na = (int)(48000 * (tick + 1) / fps) - (int)sample;
        for (int i = 0; i < na; i++, sample++) tone[i * 2] = tone[i * 2 + 1] = 0.2f * (float)sin(2 * M_PI * 440.0 * sample / 48000.0);
        mc_output_push_audio(o, tone, na);
        if (cc && pushed < 2 && t >= 1.0 + pushed * 3.0) {
            int n = encode(LINES[pushed], pairs);
            int r = mc_output_push_cc(o, pairs, n);
            fprintf(stderr, "  [cc] line %d: %d pairs pushed=%d pending=%d\n", pushed + 1, n, r, mc_output_cc_pending(o));
            pushed++;
        }
        if (cc && tick == (int)(8.5 * fps)) { uint16_t edm[2] = {pr(0x14, 0x2C), pr(0x14, 0x2C)}; mc_output_push_cc(o, edm, 2); }
        int64_t target = t0 + (int64_t)((tick + 1) * 1e6 / fps);
        mc_sleep_us(target - mc_now_us());
    }
    mc_sleep_us(300000);
    mc_output_get_stats(o, &st);
    printf("encoder=%s frames_encoded=%lld dropped=%lld cc_pending=%d\n", st.encoder, (long long)st.frames_encoded,
           (long long)st.frames_dropped, mc_output_cc_pending(o));
    mc_output_close(o);
    free(img);
    return 0;
}
