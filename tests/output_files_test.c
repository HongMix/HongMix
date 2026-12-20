// 3.0.2: recordings that are cut short, split quickly, killed, or written to a slow or full disk. One run, one line of counters;
// tests/output_files_test.sh reads the files.
//   output_files_test <path with %d> <codec> <seconds> [split=<every s>] [kill=<after ms>] [write=<ms>,<every n-th second>] [clean=<ms>] [mirror=<folder on another disk>]
// 640x360 at 59.94: a white flash and a beep start together every half second (30 pictures).
#include "mc_core.h"
#include "mc_util.h"
#include <math.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#define W 640
#define H 360
static double now(void) { return mc_now_us() / 1e6; }
int main(int argc, char **argv) {
    if (argc < 4) return 2;
    double sec = atof(argv[3]), split = 0; int kill_ms = 0, wms = 0, every = 1, clean = 0; const char *mirror = NULL;
    for (int i = 4; i < argc; i++) {
        sscanf(argv[i], "split=%lf", &split); sscanf(argv[i], "kill=%d", &kill_ms);
        sscanf(argv[i], "write=%d,%d", &wms, &every); sscanf(argv[i], "clean=%d", &clean); if (!strncmp(argv[i], "mirror=", 7)) mirror = argv[i] + 7;
    }
    char path[1024]; int part = 0; snprintf(path, sizeof path, argv[1], part);
    const char *ext = strrchr(path, '.');
    mc_output_config oc = {.url = path, .format = !strcmp(ext, ".ts") ? "mpegts" : !strcmp(ext, ".mp4") ? "mp4" : "mov", .width = W, .height = H,
                           .fps_num = 60000, .fps_den = 1001, .video_kbps = 4000, .audio_kbps = 160, .video_codec = argv[2], .keyint_frames = 60, .hardware = 1, .mirror_dir = mirror};
    { extern void mc_output_debug_slow_finish(int) __attribute__((weak)); int fin = 0; for (int i = 4; i < argc; i++) sscanf(argv[i], "finish=%d", &fin); if (mc_output_debug_slow_finish) mc_output_debug_slow_finish(fin); }
    mc_output_debug_slow_disk(wms, clean, 0); mc_output_debug_slow_every(every);
    mc_output *o = mc_output_open(&oc, NULL, NULL); if (!o) return 2;
    mc_output_stats st; for (int i = 0; i < 500; i++) { mc_output_get_stats(o, &st); if (st.state == MC_STATE_RUNNING) break; mc_sleep_us(5000); }
    uint8_t *img[2]; for (int k = 0; k < 2; k++) { img[k] = malloc(W * H * 4); for (int i = 0; i < W * H; i++) { img[k][i * 4] = img[k][i * 4 + 1] = img[k][i * 4 + 2] = k ? 235 : (uint8_t)(20 + i % 23); img[k][i * 4 + 3] = 255; } }
    int64_t frames = (int64_t)(sec * 60000 / 1001 + .5), sample = 0, next = split > 0 ? (int64_t)(split * 60) : INT64_MAX; float a[2 * 900]; double t0 = now(), slowest = 0; int splits = 0, refused = 0;
    for (int64_t k = 0; k < frames; k++) {
        double p0 = now(); mc_output_push_video(o, img[k % 30 < 2], W * 4, k);
        int64_t end = (k + 1) * 48000 * 1001 / 60000; int n = (int)(end - sample);
        for (int i = 0; i < n; i++, sample++) { int64_t in = sample % 24024; a[2 * i] = a[2 * i + 1] = in < 1600 ? 0.6f * (float)sin(2 * M_PI * 1000 * in / 48000.0) : 0; }
        mc_output_push_audio(o, a, n); if (now() - p0 > slowest) slowest = now() - p0;
        if (k == next) { snprintf(path, sizeof path, argv[1], part + 1); if (mc_output_split(o, path) == 0) { part++; splits++; } else refused++; next += (int64_t)(split * 60); }
        if (kill_ms && now() - t0 > kill_ms / 1e3) { printf("killed=1 pushed=%lld\n", (long long)k + 1); fflush(stdout); kill(getpid(), SIGKILL); }
        double d = t0 + (k + 1) * 1001 / 60000.0 - now(); if (d > 0) mc_sleep_us((int64_t)(d * 1e6));
    }
    double c0 = now(); mc_output_finish(o, &st);
    printf("pushed=%lld parts=%d refused=%d lost=%lld dropped=%lld audio_lost=%lld close_errors=%d state=%d warnings=%d push_max_ms=%.1f close_s=%.2f\n", (long long)frames, splits + 1, refused,
           (long long)st.frames_lost, (long long)st.frames_dropped, (long long)st.audio_lost, st.close_errors, st.state, st.warning_seq, slowest * 1e3, now() - c0);
    { extern int mc_movie_finish_wait(int) __attribute__((weak)); if (mc_movie_finish_wait) mc_movie_finish_wait(60000); }      // the index is made after the stop
    return 0;
}
