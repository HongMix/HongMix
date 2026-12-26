// Broadcast delay dump keeps the output timeline continuous (HongMix eng/core).
// Records 30 fps test frames + audio to a file with a 3 s delay, dumps the delay at `dump_s`, records on
// and closes. tests/dump_delay_test.sh then checks there is no timestamp jump where the dump cut content.
#include "mc_core.h"
#include "mc_util.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static void on_status(void *u, int state, const char *msg) {
    (void)u;
    fprintf(stderr, "state=%d %s\n", state, msg ? msg : "");
}

int main(int argc, char **argv) {
    const char *path = argc > 1 ? argv[1] : "/tmp/hm-dump.ts";
    int secs = argc > 2 ? atoi(argv[2]) : 10;
    int dump_s = argc > 3 ? atoi(argv[3]) : 6;
    mc_output_config oc = {.url = path, .format = "mpegts", .width = 640, .height = 360, .fps_num = 30, .fps_den = 1,
                           .video_kbps = 1500, .audio_kbps = 128, .video_codec = "h264", .hardware = 1,
                           .delay_ms = 3000, .keyint_frames = argc > 4 ? 30 : 0};
    mc_output *o = mc_output_open(&oc, on_status, NULL);
    if (!o) return 1;
    uint8_t *frame = malloc(640 * 360 * 4);
    float audio[1600 * 2];
    // pictures given before the recording is open are not part of it (about 0.1 s): begin when it says so
    mc_output_stats up;
    for (int i = 0; i < 500; i++) { mc_output_get_stats(o, &up); if (up.state == MC_STATE_RUNNING) break; mc_sleep_us(10000); }
    int64_t t0 = mc_now_us();
    for (int64_t tick = 0; tick < (int64_t)secs * 30; tick++) {
        if (tick == (int64_t)dump_s * 30) { fprintf(stderr, "dump at %lld\n", (long long)tick); mc_output_dump_delay(o); }
        memset(frame, (int)(tick * 7 % 255), 640 * 360 * 4);
        mc_output_push_video(o, frame, 640 * 4, tick);
        for (int i = 0; i < 1600; i++) audio[i * 2] = audio[i * 2 + 1] = 0.2f * (float)sin((tick * 1600 + i) * 0.0571);
        mc_output_push_audio(o, audio, 1600);
        int64_t due = t0 + (tick + 1) * 1000000 / 30;
        int64_t now = mc_now_us();
        if (due > now) usleep((useconds_t)(due - now));
    }
    if (argc > 4) mc_output_debug_slow_disk(atoi(argv[4]), 0, 0);      // after the stop every second of recording takes the disk this much longer
    int64_t t1 = mc_now_us();
    mc_output_stats st; mc_output_finish(o, &st);
    fprintf(stderr, "stop_s=%.1f end_lost=%lld pushed=%d\n", (mc_now_us() - t1) / 1e6, (long long)st.end_lost, secs * 30);
    free(frame);
    return 0;
}
