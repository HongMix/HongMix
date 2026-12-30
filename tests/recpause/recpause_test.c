// Recording pause (mc_output_pause): what is recorded around the pauses, and that nobody else notices.
//   recpause_test <case> <folder>      tests/recpause/run.sh runs all cases and reads the files (check.py)
// 640x360, real time, 60 or 59.94 pictures a second. Every picture carries its number as 16 fields; every 60th comes with a click.
// Prints "pause"/"resume" with the number of the first picture handed over after the call, and one line per output.
#include "mc_core.h"
#include "mc_movie.h"
#include "mc_util.h"
#include <CoreVideo/CoreVideo.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

enum { MAX = 3, W = 640, H = 360 };
typedef struct { mc_output *o; char path[1100]; atomic_int up, errors; int closed, no_picture; int64_t lost, dropped, in; } out_t;
static out_t out[MAX];
static const char *dir, *spill;
static int num = 60, den = 1;

static void on_status(void *u, int state, const char *msg) {
    out_t *t = u;
    fprintf(stderr, "  [%d] state %d %s\n", (int)(t - out), state, msg ? msg : "");
    if (state == MC_STATE_RUNNING) atomic_store(&t->up, 1);
    if (state == MC_STATE_ERROR) atomic_fetch_add(&t->errors, 1);
}
static void begin(int i, const char *ext, const char *codec, const char *key, const char *mirror) {
    out_t *t = &out[i];
    snprintf(t->path, sizeof t->path, "%s/out%d.%s", dir, i, ext);
    mc_output_config c = { .url = t->path, .format = ext, .width = W, .height = H, .fps_num = num, .fps_den = den, .video_kbps = 6000, .audio_kbps = 160,
                           .video_codec = codec, .keyint_frames = 120, .hardware = 1, .pixelbuffer_input = 1, .priority = 2, .share_key = key, .mirror_dir = mirror, .spill_dir = spill, .spill_reserve_bytes = spill ? 1LL << 30 : 0 };
    t->o = mc_output_open(&c, on_status, t);
    if (!t->o) exit(2);
}
static void end(int i) {
    out_t *t = &out[i];
    mc_output_stats st = { 0 };
    mc_output_get_stats(t->o, &st); t->in = st.frames_in;
    mc_output_finish(t->o, &st);
    t->lost = st.frames_lost; t->dropped = st.frames_dropped; t->no_picture = st.no_picture; t->closed = 1;
}
static void pause_it(int i, int on, int64_t k) {
    int r = mc_output_pause(out[i].o, on);
    printf("%s i=%d k=%lld rc=%d\n", on ? "pause" : "resume", i, (long long)k, r);
}
/* The file as it is on disk now, while it is paused. */
static void snap(int i, int64_t k) {
    char p[1200]; static char b[1 << 16]; size_t r;
    snprintf(p, sizeof p, "%s/snap%d%s", dir, i, strrchr(out[i].path, '.'));
    FILE *f = fopen(out[i].path, "rb"), *g = fopen(p, "wb");
    if (!f || !g) exit(2);
    while ((r = fread(b, 1, sizeof b, f)) > 0) fwrite(b, 1, r, g);
    fclose(f); fclose(g);
    printf("snap i=%d k=%lld file=%s\n", i, (long long)k, p);
}
static CVPixelBufferRef picture(CVPixelBufferPoolRef pool, int64_t k) {
    CVPixelBufferRef pb = NULL;
    if (CVPixelBufferPoolCreatePixelBuffer(NULL, pool, &pb) || !pb) exit(2);
    CVPixelBufferLockBaseAddress(pb, 0);
    uint8_t *d = CVPixelBufferGetBaseAddress(pb); size_t row = CVPixelBufferGetBytesPerRow(pb);
    memset(d, 40, row * H);
    for (int b = 0; b < 16; b++)
        for (int y = H / 4; y < H / 2; y++) memset(d + (size_t)y * row + (size_t)(b * (W / 16)) * 4, k >> b & 1 ? 255 : 0, (size_t)(W / 16) * 4);
    for (int y = H / 2; y < H; y++) memset(d + (size_t)y * row + (size_t)(k * 8 % (W - 40)) * 4, 255, 160);
    CVPixelBufferUnlockBaseAddress(pb, 0);
    return pb;
}

int main(int argc, char **argv) {
    if (argc < 3) return 2;          // a third one: record there, and the folder of case "disk" is the other disk
    signal(SIGPIPE, SIG_IGN);
    setvbuf(stdout, NULL, _IOLBF, 0);
    const char *what = argv[1]; dir = argv[2];
#define IS(x) (!strcmp(what, x))
    int shared = !strncmp(what, "shared", 6), n = shared ? 3 : 1, secs = IS("many") || IS("ntsc") ? 24 : IS("empty") ? 2 : 12;
    if (IS("ntsc") || IS("sharedntsc")) { num = 60000; den = 1001; }
    char mirror[1100]; snprintf(mirror, sizeof mirror, "%s/backup-%s", argc > 3 ? argv[3] : dir, what);      /* a backup is only made on another disk */
    char other[1100]; snprintf(other, sizeof other, "%s/other", dir);
    if (IS("disk")) { if (argc < 4) return 2; spill = other; dir = argv[3]; }
    const char *codec = IS("prores") ? "prores" : IS("hevc") ? "hevc" : "h264";
    for (int i = 0; i < n; i++) begin(i, IS("mp4") ? "mp4" : "mov", codec, shared ? "program" : NULL, IS("backup") || IS("empty") ? mirror : NULL);
    if (IS("before") || IS("empty")) pause_it(0, 1, 0);         // paused before its first picture, as after an automatic restart
    for (int i = 0; i < n; i++) for (int k = 0; k < 1000 && !atomic_load(&out[i].up); k++) usleep(5000);

    const void *ks[] = { kCVPixelBufferPixelFormatTypeKey, kCVPixelBufferWidthKey, kCVPixelBufferHeightKey, kCVPixelBufferIOSurfacePropertiesKey };
    int fmt = kCVPixelFormatType_32BGRA, w = W, h = H;
    CFNumberRef a = CFNumberCreate(NULL, kCFNumberIntType, &fmt), b = CFNumberCreate(NULL, kCFNumberIntType, &w), c = CFNumberCreate(NULL, kCFNumberIntType, &h);
    CFDictionaryRef none = CFDictionaryCreate(NULL, NULL, NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    const void *vs[] = { a, b, c, none };
    CFDictionaryRef attrs = CFDictionaryCreate(NULL, ks, vs, 4, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CVPixelBufferPoolRef pool = NULL;
    if (CVPixelBufferPoolCreate(NULL, NULL, attrs, &pool)) return 2;

    static float sound[1024 * 2], click[1024 * 2];
    for (int i = 0; i < 96; i++) click[i] = i / 2 % 8 < 4 ? 0.9f : -0.9f;           // 1 ms
    int64_t t0 = mc_now_us(), pushed = 0, count = (int64_t)secs * num / den; int split_rc = -9;
    for (int64_t k = 0; k < count; k++) {
        if (IS("many") || IS("ntsc")) {          // 15 pauses of 1 to 45 pictures
            int64_t r = k / 90, at = k % 90;
            if (r && at == 20) pause_it(0, 1, k);
            if (r && at == 20 + 1 + (r * 7) % 45) pause_it(0, 0, k);
        } else if (shared) {                     // out0 four times, out2 across one of them; out1 never (but in sharedall)
            if (k % 150 == 60 && k < 600) pause_it(0, 1, k);
            if (k % 150 == 110 && k < 600) pause_it(0, 0, k);
            if (k == 220) pause_it(2, 1, k);
            if (k == 300) pause_it(2, 0, k);
            if (IS("sharedall")) { if (k == 210) pause_it(1, 1, k); if (k == 250) pause_it(1, 0, k); }
            if (IS("sharedall") && k == 245) for (int i = 0; i < n; i++) snap(i, k);      // all three are paused: nobody pushes the last pictures out
            if (IS("sharedstop") && k == 230) end(0);              // ended while paused, the others go on
        } else if (IS("empty")) {                // paused all the time
        } else if (IS("disk")) {                 // the pause brings the file up to date, and that finds the disk too full: it moves with the first picture after it
            if (k == 100) pause_it(0, 1, k);
            if (k == 220) pause_it(0, 0, k);
            if (k == 500) pause_it(0, 1, k);
            if (k == 560) pause_it(0, 0, k);
        } else if (IS("before")) {
            if (k == 100) pause_it(0, 0, k);
        } else if (IS("stop")) {
            if (k == 100) pause_it(0, 1, k);
            if (k == 200) pause_it(0, 0, k);
            if (k == 500) pause_it(0, 1, k);     // and never on again
        } else {
            if (k == 130) pause_it(0, 1, k);
            if (k == 190) snap(0, k);
            if (k == 250) pause_it(0, 0, k);
            if (k == 253) pause_it(0, 1, k);     // again at once
            if (k == 260) pause_it(0, 0, k);
            if (k == 420) pause_it(0, 1, k);
            if (k == 480) pause_it(0, 0, k);
            if (IS("split") && k == 330) { char p[1100]; snprintf(p, sizeof p, "%s/out0b.mov", dir); split_rc = mc_output_split(out[0].o, p); printf("split k=%lld\n", (long long)k); }
        }
        CVPixelBufferRef pb = picture(pool, k);
        int64_t upto = (k + 1) * 48000 * den / num; int samples = (int)(upto - pushed); pushed = upto;       // as the audio clock hands it over
        for (int i = 0; i < n; i++) {
            if (out[i].closed) continue;
            mc_output_push_pixelbuffer(out[i].o, pb, 1000 + k);
            mc_output_push_audio(out[i].o, k % 60 == 0 ? click : sound, samples);
        }
        CVPixelBufferRelease(pb);
        int64_t due = t0 + (k + 1) * 1000000 * den / num, now = mc_now_us();
        if (due > now) mc_sleep_us(due - now);
    }
    for (int i = 0; i < n; i++) if (!out[i].closed) end(i);
    mc_movie_finish_wait(60000);
    for (int i = 0; i < n; i++)
        printf("out=%d file=%s lost=%lld dropped=%lld frames_in=%lld errors=%d no_picture=%d\n", i, out[i].path, (long long)out[i].lost, (long long)out[i].dropped, (long long)out[i].in, atomic_load(&out[i].errors), out[i].no_picture);
    printf("run count=%lld fps_num=%d fps_den=%d split_rc=%d\n", (long long)count, num, den, split_rc);
    return 0;
}
