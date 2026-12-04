// A seek during the last moments of a playlist item, while paused, is meant for that item.
// Before: the end-of-file drain waited for the (paused) video thread with no way out, the seek was
// ignored, and after resuming it landed in the *next* file. Software decode (hwaccel 0) also runs the
// seek-then-pause path where two threads used to share swscale at once (deliver_video lock).
#include "mc_core.h"
#include "mc_util.h"
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>

static atomic_int vframes;
static void on_video(void *u, const uint8_t *d, int w, int h, int stride, int64_t pts) {
    (void)u; (void)d; (void)w; (void)h; (void)stride; (void)pts;
    atomic_fetch_add(&vframes, 1);
}
static void on_audio(void *u, const float *s, int n) { (void)u; (void)s; (void)n; }

int main(int argc, char **argv) {
    if (argc < 3) { fprintf(stderr, "usage: tail_seek_test a_2s.mp4 b_6s.mp4\n"); return 2; }
    mc_input_config ic = {.url = argv[1], .loop = 0, .realtime = -1, .hwaccel = 0};
    mc_callbacks cb = {0};
    cb.on_video = on_video;
    cb.on_audio = on_audio;
    mc_input *in = mc_input_open(&ic, cb);
    if (!in) { fprintf(stderr, "open failed\n"); return 2; }
    mc_input_queue_next(in, argv[2]);
    int64_t pos = 0, dur = 0; int fin = 0;
    int64_t t0 = mc_now_us();
    while (pos < 1700000 && mc_now_us() - t0 < 5000000) { mc_sleep_us(5000); mc_input_get_position(in, &pos, &dur, &fin); }
    mc_input_set_paused(in, 1);          // operator pauses on the tail
    mc_sleep_us(800000);
    mc_input_seek(in, 500000);           // ... and seeks back into the same item
    mc_sleep_us(400000);
    mc_input_set_paused(in, 0);
    mc_sleep_us(500000);
    mc_input_get_position(in, &pos, &dur, &fin);
    mc_input_close(in);
    printf("after seek to 0.5 s + 0.5 s play: position %.2f s, duration %.2f s, %d frames\n",
           pos / 1e6, dur / 1e6, atomic_load(&vframes));
    int ok = dur > 1500000 && dur < 3000000 &&      // still item A (2 s), not B (6 s)
             pos > 500000 && pos < 1600000;         // near 0.5 s + played time
    puts(ok ? "PASS" : "FAIL");
    return ok ? 0 : 1;
}
