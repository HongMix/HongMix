/* 2.9.5: local "OBS-like" NDI test senders (no LAN devices). Two senders like OBS's NDI plugin:
 *   "<prefix> PGM" and "<prefix> Preview", 4:2:2 (UYVY) or 4:2:2+alpha (UYVA), 1080p60, with audio.
 *
 *   ndi_obs_sender [--alpha] [--flap] [--change] [--seed N] [--fps N] [--prefix "HongMix OBS-like"] [--seconds N]
 *     (default)  UYVY 1920x1080 at 60 fps, 48 kHz stereo, clocked to video, both senders running all the time
 *     --alpha    UYVA (alpha plane after the UYVY plane), like OBS with alpha kept
 *     --flap     each sender is destroyed and created again every 3–10 s (random, seeded), and sometimes stops
 *                sending frames for 2–5 s while it stays up (receivers see the source come and go / stall)
 *     --change   every 20 s: 1920x1080 UYVY ↔ 1280x720 UYVA (resolution and format change mid-stream)
 *     --seconds  stop after N seconds (default: run until killed)
 * Build: bash tests/ndi_obs_sender/build.sh   (NDI SDK for Apple 6.4+)
 */
#include <Processing.NDI.Lib.h>
#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <time.h>
#include <unistd.h>

static int g_alpha = 0, g_flap = 0, g_change = 0, g_fps = 60;
static unsigned g_seed = 1;
static double g_seconds = 0;
static const char *g_prefix = "HongMix OBS-like";
static volatile sig_atomic_t g_stop = 0;

static double now_s(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec / 1e9; }
static double rnd(unsigned *s, double a, double b) { return a + (b - a) * (rand_r(s) / (double)RAND_MAX); }

typedef struct { const char *suffix; int index; } job;

/* One video frame: UYVY plane (stride w*2), then for UYVA an alpha plane (stride w). A moving bar and a
   frame-dependent shade, so every frame differs like a live program (SpeedHQ can't skip it). */
static void paint(uint8_t *buf, int w, int h, int alpha, long n, int index) {
    int stride = w * 2;
    uint8_t y = (uint8_t)(60 + (n * 2) % 150), u = (uint8_t)(index ? 90 : 160), v = (uint8_t)(index ? 170 : 100);
    for (int row = 0; row < h; row++) {
        uint8_t *p = buf + (size_t)row * stride;
        int bar = (int)((n * 8 + row / 4) % w) & ~1;
        for (int x = 0; x < w; x += 2) {
            uint8_t yy = (x >= bar && x < bar + 64) ? 235 : (uint8_t)(y + ((x ^ row) & 15));
            p[x * 2 + 0] = u; p[x * 2 + 1] = yy; p[x * 2 + 2] = v; p[x * 2 + 3] = yy;
        }
    }
    if (alpha) {
        uint8_t *a = buf + (size_t)stride * h;
        for (int row = 0; row < h; row++)       /* lower third opaque, the rest half transparent */
            memset(a + (size_t)row * w, row > h * 2 / 3 ? 255 : 128, (size_t)w);
    }
}

static void *run(void *arg) {
    job *j = (job *)arg;
    unsigned seed = g_seed * 7919u + (unsigned)j->index * 104729u;
    char name[256];
    snprintf(name, sizeof(name), "%s %s", g_prefix, j->suffix);
    uint8_t *buf = malloc((size_t)1920 * 1080 * 3);         /* UYVA at the largest size */
    float *aud = malloc(sizeof(float) * 2 * 48000);
    long n = 0;
    double t0 = now_s(), phase = 0;
    while (!g_stop) {
        NDIlib_send_create_t sc = { .p_ndi_name = name, .p_groups = NULL, .clock_video = true, .clock_audio = false };
        NDIlib_send_instance_t s = NDIlib_send_create(&sc);
        if (!s) { fprintf(stderr, "%s: send_create failed\n", name); sleep(1); continue; }
        double up_until = g_flap ? now_s() + rnd(&seed, 3, 10) : 1e18;
        double stall_at = g_flap && rnd(&seed, 0, 1) < 0.4 ? now_s() + rnd(&seed, 1, 3) : 1e18;
        fprintf(stderr, "%s: up\n", name);
        while (!g_stop && now_s() < up_until) {
            double t = now_s();
            if (g_seconds > 0 && t - t0 > g_seconds) { g_stop = 1; break; }
            if (t >= stall_at) {                              /* sender stays, frames stop */
                double d = rnd(&seed, 2, 5);
                fprintf(stderr, "%s: stall %.1f s\n", name, d);
                usleep((useconds_t)(d * 1e6));
                stall_at = 1e18;
                continue;
            }
            int big = !g_change || ((long)((t - t0) / 20) % 2 == 0);
            int w = big ? 1920 : 1280, h = big ? 1080 : 720;
            int alpha = g_change ? !big : g_alpha;
            paint(buf, w, h, alpha, n, j->index);
            NDIlib_video_frame_v2_t v;
            memset(&v, 0, sizeof(v));
            v.xres = w; v.yres = h;
            v.FourCC = alpha ? NDIlib_FourCC_video_type_UYVA : NDIlib_FourCC_video_type_UYVY;
            v.frame_rate_N = g_fps * 1000; v.frame_rate_D = 1000;
            v.picture_aspect_ratio = (float)w / (float)h;
            v.frame_format_type = NDIlib_frame_format_type_progressive;
            v.timecode = NDIlib_send_timecode_synthesize;
            v.p_data = buf;
            v.line_stride_in_bytes = w * 2;
            int ns = 48000 / g_fps;                           /* audio first, like OBS (one video frame's worth) */
            for (int i = 0; i < ns; i++) {
                float x = 0.1f * (float)sin(phase); phase += 2 * M_PI * (j->index ? 660.0 : 440.0) / 48000.0;
                aud[i] = x; aud[ns + i] = x;
            }
            NDIlib_audio_frame_v2_t a;
            memset(&a, 0, sizeof(a));
            a.sample_rate = 48000; a.no_channels = 2; a.no_samples = ns;
            a.timecode = NDIlib_send_timecode_synthesize;
            a.p_data = aud; a.channel_stride_in_bytes = ns * (int)sizeof(float);
            NDIlib_send_send_audio_v2(s, &a);
            NDIlib_send_send_video_v2(s, &v);                 /* clocked: paces to the frame rate */
            n++;
        }
        NDIlib_send_destroy(s);
        fprintf(stderr, "%s: down\n", name);
        if (g_flap && !g_stop) usleep((useconds_t)(rnd(&seed, 0.2, 2.0) * 1e6));
    }
    free(buf); free(aud);
    return NULL;
}

static void on_sig(int s) { (void)s; g_stop = 1; }

int main(int argc, char **argv) {
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--alpha")) g_alpha = 1;
        else if (!strcmp(argv[i], "--flap")) g_flap = 1;
        else if (!strcmp(argv[i], "--change")) g_change = 1;
        else if (!strcmp(argv[i], "--seed") && i + 1 < argc) g_seed = (unsigned)strtoul(argv[++i], NULL, 10);
        else if (!strcmp(argv[i], "--fps") && i + 1 < argc) g_fps = atoi(argv[++i]);
        else if (!strcmp(argv[i], "--prefix") && i + 1 < argc) g_prefix = argv[++i];
        else if (!strcmp(argv[i], "--seconds") && i + 1 < argc) g_seconds = atof(argv[++i]);
        else { fprintf(stderr, "unknown option %s\n", argv[i]); return 2; }
    }
    if (g_fps < 1 || g_fps > 120) g_fps = 60;
    if (!NDIlib_initialize()) { fprintf(stderr, "NDI runtime not available\n"); return 1; }
    signal(SIGINT, on_sig); signal(SIGTERM, on_sig);
    job jobs[2] = { { "PGM", 0 }, { "Preview", 1 } };
    pthread_t th[2];
    for (int k = 0; k < 2; k++) pthread_create(&th[k], NULL, run, &jobs[k]);
    for (int k = 0; k < 2; k++) pthread_join(th[k], NULL);
    NDIlib_destroy();
    return 0;
}
