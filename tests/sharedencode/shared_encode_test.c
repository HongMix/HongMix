// Shared encode (mc_output_config.share_key): three recordings on one hardware encoder, and what must not touch the others.
//   shared_encode_test <case> <folder>      tests/sharedencode/run.sh runs all cases and reads the files (check.py)
// 1280x720 at 60 (HM_SIZE=3840x2160: another size), real time. Every picture carries its number as 16 fields, and every 60th comes
// with a click, so check.py sees what is missing, twice, out of order or beside its sound. Prints one line per output, and "conn" lines for what the stand-in server received.
#include "mc_core.h"
#include "mc_movie.h"
#include "mc_util.h"
#include <CoreVideo/CoreVideo.h>
#include <arpa/inet.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

enum { FPS = 60, MAX = 5 };
static int W = 1280, H = 720;
typedef struct {
    mc_output *o;
    char path[1024], key[32];
    atomic_int up, errors;
    int64_t pushed;                      // pictures handed over since it runs
    int64_t up_at;                       // the first picture after "recording" was said
    int most, left, with_end;            // shared_with: most seen / share_left / at the end
    mc_output_stats last;
    atomic_int state;
    int closed;
} out_t;
static out_t out[MAX];
static const char *dir;

static void on_status(void *u, int state, const char *msg) {
    out_t *t = u;
    fprintf(stderr, "  [%d] state %d %s\n", (int)(t - out), state, msg ? msg : "");
    if (state == MC_STATE_RUNNING && atomic_exchange(&t->state, state) != state) atomic_fetch_add(&t->up, 1);      // a warning comes with the state it is in
    atomic_store(&t->state, state);
    if (state == MC_STATE_ERROR) atomic_fetch_add(&t->errors, 1);
}

// ---- a server on this Mac that can stop reading and hang up; each connection goes into a file ----
static atomic_int hold, hang, conns, throttle;      // throttle = bytes a second, 0 = all it gets
static int lfd = -1;
static void *reader(void *u) {
    int c = (int)(intptr_t)u;
    char buf[16384], p[1100]; snprintf(p, sizeof p, "%s/conn%d.ts", dir, atomic_fetch_add(&conns, 1));
    FILE *f = fopen(p, "wb"); memcpy(strrchr(p, '.'), ".at", 4); FILE *at = fopen(p, "w"); int64_t all = 0;       // when each byte arrived
    int rate = 0; int64_t got = 0, since = 0;
    for (;;) {
        if (atomic_exchange(&hang, 0)) break;
        if (atomic_load(&hold)) { usleep(10000); continue; }
        int most = atomic_load(&throttle);
        ssize_t n = recv(c, buf, sizeof buf, 0);
        if (most != rate) { rate = most; got = 0; since = mc_now_us(); }
        if (most && n > 0) { got += n; int64_t early = since + got * 1000000 / most - mc_now_us(); if (early > 0) usleep((useconds_t)early); }
        if (n <= 0) break;
        if (f) fwrite(buf, 1, (size_t)n, f);
        all += n; if (at) fprintf(at, "%lld %lld\n", (long long)mc_now_us(), (long long)all);
    }
    if (f) fclose(f);
    if (at) fclose(at);
    close(c);
    return NULL;
}
static void *server(void *u) {
    (void)u;
    for (;;) {
        pthread_t t; int c = accept(lfd, NULL, NULL);
        if (c < 0) return NULL;
        if (pthread_create(&t, NULL, reader, (void *)(intptr_t)c) == 0) pthread_detach(t);
    }
}
static int listen_here(int room) {
    struct sockaddr_in a = { .sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK) };
    socklen_t al = sizeof a; int small = room; pthread_t t;
    lfd = socket(AF_INET, SOCK_STREAM, 0);
    setsockopt(lfd, SOL_SOCKET, SO_RCVBUF, &small, sizeof small);
    if (bind(lfd, (struct sockaddr *)&a, sizeof a) || listen(lfd, 4) || getsockname(lfd, (struct sockaddr *)&a, &al)) exit(2);
    pthread_create(&t, NULL, server, NULL);
    return ntohs(a.sin_port);
}

static int delay;                        // broadcast delay of the stream, ms
static int turns;                        // out1 is the most important one
static void begin(int i, const char *ext, const char *key, const char *url, int cbr) {
    out_t *t = &out[i];
    if (url && url != t->path) snprintf(t->path, sizeof t->path, "%s", url); else if (!url) snprintf(t->path, sizeof t->path, "%s/out%d.%s", dir, i, ext);
    mc_output_config c = { .url = t->path, .format = !strcmp(ext, "ts") ? "mpegts" : ext, .width = W, .height = H, .fps_num = FPS, .fps_den = 1,
                           .video_kbps = 12000, .audio_kbps = 160, .video_codec = getenv("HM_CODEC") ? getenv("HM_CODEC") : "h264", .keyint_frames = 2 * FPS, .hardware = 1, .pixelbuffer_input = 1,
                           .reconnect = url && url[0] == 't', .cbr = cbr, .priority = turns && i == 1 ? 3 : 2, .share_key = key, .delay_ms = !url ? 0 : getenv("HM_DELAY") ? atoi(getenv("HM_DELAY")) : delay };
    t->o = mc_output_open(&c, on_status, t);
    if (!t->o) exit(2);
}
static void wait_up(int i) { for (int k = 0; k < 1000 && !atomic_load(&out[i].up); k++) usleep(5000); }
static void end(int i) {
    out_t *t = &out[i];
    mc_output_stats st;
    mc_output_get_stats(t->o, &st);
    t->left = st.share_left; t->with_end = st.shared_with;
    mc_output_finish(t->o, &t->last);
    t->closed = 1;
}
static int plain;          // faint noise: pictures that can be made smaller (slow line)
static CVPixelBufferRef picture(CVPixelBufferPoolRef pool, int64_t k, int other) {       // noise and a moving bar, another picture every time
    CVPixelBufferRef pb = NULL;
    if (CVPixelBufferPoolCreatePixelBuffer(NULL, pool, &pb) || !pb) exit(2);
    CVPixelBufferLockBaseAddress(pb, 0);
    uint8_t *d = CVPixelBufferGetBaseAddress(pb); size_t row = CVPixelBufferGetBytesPerRow(pb);
    static uint8_t *noise; size_t line = (size_t)W * 4, all = line * (size_t)(H / 4);
    if (!noise) { noise = malloc(all + 65536); arc4random_buf(noise, all + 65536); if (plain) for (size_t i = 0; i < all + 65536; i++) noise[i] = 60 + (noise[i] & (getenv("HM_MASK") ? atoi(getenv("HM_MASK")) : 127)); }
    memset(d, other ? 200 : 40, row * (size_t)H);
    for (int y = 0; y < H / 4; y++) memcpy(d + (size_t)y * row, noise + (size_t)y * line + (size_t)(k * 7919 % 16384) * 4, line);
    for (int b = 0; b < 16; b++)                                                     // the number of the picture
        for (int y = H / 4; y < H / 2; y++) memset(d + (size_t)y * row + (size_t)(b * (W / 16)) * 4, k >> b & 1 ? 255 : 0, (size_t)(W / 16) * 4);
    for (int y = H / 2; y < H; y++) memset(d + (size_t)y * row + (size_t)(k * 8 % (W - 40)) * 4, 255, 160);
    CVPixelBufferUnlockBaseAddress(pb, 0);
    return pb;
}

// 2 and 5 equal outputs that begin together or one after the other, 20 times: which picture is the first in each file
static int joins_run(const char *key, CVPixelBufferPoolRef pool) {
    static const int gaps[10] = { 0, 50, 0, 100, 200, 300, 450, 600, 750, 900 };       // ms
    static float sound[800 * 2];
    int64_t k = 0, t0 = mc_now_us();
    for (int r = 0; r < 20; r++) {
        int n = r % 2 ? 5 : 2, gap = gaps[r / 2] * FPS / 1000, opened = 0; int64_t from = k, at[MAX] = { 0 };
        memset(out, 0, sizeof out);
        for (; k < from + gap * (n - 1) + 100; k++) {
            while (opened < n && k >= from + gap * opened) {
                char ext[32]; snprintf(ext, sizeof ext, "r%d.mov", r);
                out_t *t = &out[opened]; snprintf(t->path, sizeof t->path, "%s/out%d.%s", dir, opened, ext);
                begin(opened, "mov", key, t->path, 0); at[opened++] = k;
            }
            CVPixelBufferRef pb = picture(pool, k, 0);
            for (int i = 0; i < opened; i++) { mc_output_push_pixelbuffer(out[i].o, pb, 1000 + k); mc_output_push_audio(out[i].o, sound, 800); }
            CVPixelBufferRelease(pb);
            int64_t due = t0 + (k + 1) * 1000000 / FPS, now = mc_now_us();
            if (due > now) mc_sleep_us(due - now);
        }
        for (int i = 0; i < n; i++) { end(i); printf("join round=%d n=%d gap=%d i=%d opened=%lld lost=%lld file=%s\n", r, n, gaps[r / 2], i, (long long)at[i], (long long)out[i].last.frames_lost, out[i].path); }
        t0 = mc_now_us() - k * 1000000 / FPS;
    }
    mc_movie_finish_wait(60000);
    return 0;
}

int main(int argc, char **argv) {
    if (argc < 3) return 2;
    signal(SIGPIPE, SIG_IGN);
    setvbuf(stdout, NULL, _IOLBF, 0);
    const char *what = argv[1], *size = getenv("HM_SIZE"); dir = argv[2];
    if (size) sscanf(size, "%dx%d", &W, &H);
#define IS(x) (!strcmp(what, x))
    int join_at = !strncmp(what, "joinrefused", 11) ? atoi(what + 11) : 0;      // the encoder fails for good at that picture, while out2 is just beginning
    int lag = IS("lag") || join_at, joins = IS("late") || lag, moved = IS("moved");
    turns = IS("fallback") || IS("hang") || IS("hangrefused");
    int five = IS("five") || IS("fivefail") || IS("fiverefused"), files = five ? 2 : 3;
    int free_line = IS("rate"), slowly = IS("throttled") || IS("throttledoff") || free_line, twice = IS("standstwice"), later = IS("standsdelay") || IS("standsdelayslow"), stands = IS("stands") || IS("standslong") || twice || later, blocked = IS("blocked") || stands || IS("hangblocked") || slowly, n = 3, seconds = later ? 26 : twice ? 20 : IS("stands") ? 16 : IS("standslong") ? 22 : free_line ? 12 : slowly ? 26 : IS("blocked") ? 14 : IS("hang") || IS("hangblocked") || IS("hangtwice") ? 12 : 8;
    if (later) delay = 3000;
    plain = slowly;
    const char *key = IS("off") || free_line || IS("throttledoff") || IS("joinsoff") ? NULL : "program", *ext = slowly ? "flv" : blocked || five ? "ts" : "mov";       // the header of MPEG-TS is in the packets: only like with like
    int joining = IS("joins") || IS("joinsoff");
    if (blocked) {
        char url[128]; const char *srt = getenv("HM_SRT");      // srt://...: a line made slow from outside
        if (srt) snprintf(url, sizeof url, "%s", srt); else snprintf(url, sizeof url, "tcp://127.0.0.1:%d", listen_here(slowly ? 262144 : 16384));
        begin(3, srt ? "ts" : ext, key, url, getenv("HM_CBR") != NULL);
        wait_up(3);
        n = 4;
    }
    for (int i = 0; i < files && !joining; i++) if (!(joins && i == 2)) begin(i, ext, key, NULL, 0);     // the app never records at a constant rate
    if (five) {
        char url[64]; snprintf(url, sizeof url, "tcp://127.0.0.1:%d", listen_here(16384));
        n = 5;
        for (int i = 2; i < 5; i++) { begin(i, "ts", key, url, 0); wait_up(i); }
    }
    for (int i = 0; i < 3; i++) if (out[i].o) wait_up(i);

    const void *ks[] = { kCVPixelBufferPixelFormatTypeKey, kCVPixelBufferWidthKey, kCVPixelBufferHeightKey, kCVPixelBufferIOSurfacePropertiesKey };
    int fmt = kCVPixelFormatType_32BGRA, w = W, h = H;
    CFNumberRef a = CFNumberCreate(NULL, kCFNumberIntType, &fmt), b = CFNumberCreate(NULL, kCFNumberIntType, &w), c = CFNumberCreate(NULL, kCFNumberIntType, &h);
    CFDictionaryRef none = CFDictionaryCreate(NULL, NULL, NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    const void *vs[] = { a, b, c, none };
    CFDictionaryRef attrs = CFDictionaryCreate(NULL, ks, vs, 4, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CVPixelBufferPoolRef pool = NULL;
    if (CVPixelBufferPoolCreate(NULL, NULL, attrs, &pool)) return 2;

    if (joining) return joins_run(key, pool);
    static float sound[800 * 2], click[800 * 2];
    for (int i = 0; i < 96; i++) click[i] = i / 2 % 8 < 4 ? 0.9f : -0.9f;           // 1 ms
    enum { BEHIND = 4 };
    CVPixelBufferRef old[BEHIND] = { 0 };    // lag: out2 gets everything 4 pictures after the others, as one that is reshaped
    int64_t t0 = mc_now_us(); double slowest = 0; int split_rc = -9, held = -1;
    for (int64_t k = 0; k < (int64_t)seconds * FPS; k++) {
        int64_t tick = 1000 + k;
        if (joins && k == 150) begin(2, ext, key, NULL, 0);                       // 2.5 s in: joins the two that run
        if (IS("stopfirst") && k == 180) end(0);
        if (join_at && k == join_at) mc_output_debug_share(1, 3, 0);
        if (IS("fail") && k == 200) mc_output_debug_share(1, 0, 0);
        if (IS("fallback") && k == 200) mc_output_debug_share(1, 3, 0);
        if (IS("failtwice") && k == 200) mc_output_debug_share(2, 0, 0);
        if (IS("failmore") && k == 200) mc_output_debug_share(4, 0, 0);
        if (IS("failsplit") && k == 201) mc_output_debug_share(1, 0, 0);
        if (IS("refusedsplit") && k == 201) mc_output_debug_share(1, 3, 0);
        if (IS("hangsplit") && k == 201) mc_output_debug_share(0, 0, 4000);
        if ((IS("hang") || IS("five")) && k == 200) mc_output_debug_share(0, 0, 7000);
        if (IS("fivefail") && k == 200) mc_output_debug_share(1, 0, 0);
        if (IS("fiverefused") && k == 200) mc_output_debug_share(1, 3, 0);
        if (IS("hangrefused") && k == 200) mc_output_debug_share(0, 3, 4000);
        if (IS("hangtwice") && (k == 200 || k == 250)) mc_output_debug_share(0, 0, 5000);
        if (IS("hangblocked") && k == 240) mc_output_debug_share(0, 0, 4000);
        if (IS("failstop") && k == seconds * FPS - 2) mc_output_debug_share(1, 0, 0);
        if (IS("refusedstop") && k == seconds * FPS - 2) mc_output_debug_share(1, 3, 0);
        if (IS("hangstop") && k == seconds * FPS - 6) mc_output_debug_share(0, 0, 4000);
        if (IS("slow") && k == 200) mc_output_debug_share(0, 0, 1000);
        if (moved && k == 200) mc_output_share_moved(out[0].o);
        if ((IS("split") || IS("failsplit") || IS("refusedsplit") || IS("hangsplit")) && k == 200) { char p[1100]; snprintf(p, sizeof p, "%s/out1b.mov", dir); split_rc = mc_output_split(out[1].o, p); }
        if (free_line) ; else if (slowly) { if (k == 120) atomic_store(&throttle, (getenv("HM_THROTTLE") ? atoi(getenv("HM_THROTTLE")) : 6000) * 1000 / 8); if (k == 120 + 20 * FPS) atomic_store(&throttle, 0); }
        else if (blocked && k == (later ? 420 : 120)) atomic_store(&hold, 1);
        if (later) { if (k == 660) { if (IS("standsdelayslow")) atomic_store(&throttle, 18000000 / 8); atomic_store(&hold, 0); } }        // 1.5 times what it needs
        else if (twice) {      // 3 s, 1.5 s to get nearer on a line of twice what it needs, 2 s
            if (k == 300 || k == 510) { atomic_store(&throttle, 24000000 / 8 + (int)k); atomic_store(&hold, 0); }
            if (k == 390) atomic_store(&hold, 1);
        } else if (stands) { if (k == 120 + (IS("stands") ? 4 : 11) * FPS) atomic_store(&hold, 0); }
        else if (blocked && !slowly && k == 120 + 7 * FPS) { atomic_store(&hang, 1); atomic_store(&hold, 0); }
        CVPixelBufferRef pb = picture(pool, k, 0), other = (IS("differs") || moved) && k >= 200 ? picture(pool, k, 1) : NULL;
        for (int i = 0; i < n; i++) {
            out_t *t = &out[i];
            if (!t->o || t->closed) continue;
            int up = atomic_load(&t->up) > 0, late = lag && i == 2;
            CVPixelBufferRef p = late ? old[k % BEHIND] : other && i == (moved ? 0 : 2) ? other : pb;
            if (!p) continue;
            if (up && !t->up_at) t->up_at = k;
            int64_t p0 = mc_now_us();
            mc_output_push_pixelbuffer(t->o, p, late ? tick - BEHIND : tick);
            mc_output_push_audio(t->o, (late ? k - BEHIND : k) % 60 == 0 ? click : sound, 800);
            double ms = (double)(mc_now_us() - p0) / 1000;
            if (ms > slowest) slowest = ms;
            if (up) t->pushed++;
            if (i == 0 && k == seconds * FPS - 1) { char tt[1024]; mc_output_timing_text(t->o, tt, sizeof tt); char *m = strstr(tt, "held_max_mb="); if (m) held = atoi(m + 12); }
            if (k % 6 == 0) { mc_output_stats st; mc_output_get_stats(t->o, &st); if (st.shared_with > t->most) t->most = st.shared_with; }
        }
        if (lag) { CVPixelBufferRef was = old[k % BEHIND]; old[k % BEHIND] = pb; pb = was; }
        if (pb) CVPixelBufferRelease(pb);
        if (other) CVPixelBufferRelease(other);
        int64_t due = t0 + (k + 1) * 1000000 / FPS, now = mc_now_us();
        if (due > now) mc_sleep_us(due - now);
    }
    if (stands) { out_t *t = &out[3]; char tt[1024]; mc_output_timing_text(t->o, tt, sizeof tt); char *m = strstr(tt, "write_max="); printf("  the longest write of the stream: %.0f ms\n", m ? atof(m + 10) : -1); }
    for (int i = 0; i < n; i++) if (out[i].o && !out[i].closed) end(i);
    if (lfd >= 0) { usleep(300000); close(lfd); }
    mc_movie_finish_wait(60000);         // the index is made after the stop
    for (int i = 0; i < n; i++) {
        out_t *t = &out[i];
        printf("out=%d file=%s pushed=%lld encoded=%lld lost=%lld dropped=%lld audio_lost=%lld offline=%lld ups=%d errors=%d shared_most=%d shared_end=%d left=%d close_errors=%d up_at=%lld encoder=%s\n",
               i, i >= files ? "-" : t->path, (long long)t->pushed, (long long)t->last.frames_encoded, (long long)t->last.frames_lost, (long long)t->last.frames_dropped,
               (long long)t->last.audio_lost, (long long)t->last.frames_offline, atomic_load(&t->up), atomic_load(&t->errors), t->most, t->with_end, t->left,
               t->last.close_errors, (long long)t->up_at, t->last.encoder);
    }
    printf("run push_max_ms=%.1f split_rc=%d conns=%d held_max_mb=%d\n", slowest, split_rc, atomic_load(&conns), held);
    return 0;
}
