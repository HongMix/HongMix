/* 3.0.2: a write fails right after a split (the old file still gets its last pictures and sound), or at the very end of a recording.
   The disk failure: the file's descriptor is swapped for a read-only one, so every later write to it fails at once.
   Meant for -fsanitize=address: a freed stream read there crashed, or worse, did not.   split_fail_test <folder> <ts|mov|mp4> <split|end> [rounds] */
#include "mc_core.h"
#include "mc_util.h"
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/syslimits.h>
#include <unistd.h>
#ifdef BEFORE_283          /* the older code has neither */
#define mc_output_finish(o, st) mc_output_close(o)
#define frames_lost frames_dropped
#define close_errors state
#endif
#define W 1280
#define H 720
static int cut_off(const char *path) {
    char real[PATH_MAX], p[PATH_MAX]; int n = 0, ro = open("/dev/null", O_RDONLY);
    if (!realpath(path, real)) return 0;
    for (int fd = 3; fd < 256; fd++) if (fd != ro && fcntl(fd, F_GETPATH, p) == 0 && !strcmp(p, real)) { dup2(ro, fd); n++; }
    close(ro); return n;
}
int main(int argc, char **argv) {
    if (argc < 4) return 2;
    int split = !strcmp(argv[3], "split"), rounds = argc > 4 ? atoi(argv[4]) : 10, cut = 0;
    char path[1024], old[1024], cur[1024]; int part = 0; snprintf(path, sizeof path, "%s/p%03d.%s", argv[1], part, argv[2]);
    uint32_t *img[8]; for (int k = 0; k < 8; k++) { img[k] = malloc(W * H * 4); for (int i = 0; i < W * H; i++) img[k][i] = arc4random(); }
    float a[2 * 801] = {0}; mc_output_stats st = {0};
    mc_output_config oc = {.url = path, .format = !strcmp(argv[2], "ts") ? "mpegts" : argv[2], .width = W, .height = H, .fps_num = 60, .fps_den = 1, .video_kbps = 60000, .audio_kbps = 160, .video_codec = "h264", .keyint_frames = 60, .hardware = 1};
    for (int run = 0; run < (split ? 1 : rounds); run++) {
        mc_output *o = mc_output_open(&oc, NULL, NULL); if (!o) return 2;
        for (int i = 0; i < 500; i++) { mc_output_get_stats(o, &st); if (st.state == MC_STATE_RUNNING) break; mc_sleep_us(5000); }
        int64_t t0 = mc_now_us(), k = 0; int waiting = 0;
        for (int total = split ? rounds * 60 + 60 : 40; k < total; k++) {
            mc_output_push_video(o, (uint8_t *)img[k % 8], W * 4, k); mc_output_push_audio(o, a, 800);
            if (split && k % 60 == 30 && k < rounds * 60) { snprintf(old, sizeof old, "%s", path); snprintf(path, sizeof path, "%s/p%03d.%s", argv[1], ++part, argv[2]); waiting = mc_output_split(o, path) == 0; }
            int64_t due = t0 + (k + 1) * 1000000 / 60;
            do {        // the moment the recording goes on in the new file, the old one's disk is gone
                if (waiting && mc_output_current_file(o, cur, sizeof cur) && !strcmp(cur, path)) { cut += cut_off(old) > 0; waiting = 0; }
                mc_sleep_us(200);
            } while (mc_now_us() < due);
        }
        if (!split) cut += cut_off(path) > 0;
        mc_output_finish(o, &st);
    }
    printf("rounds=%d failed_on_purpose=%d lost=%lld close_errors=%d warnings=%d state=%d\n", rounds, cut, (long long)st.frames_lost, st.close_errors, st.warning_seq, st.state);
    return cut ? 0 : 3;
}
