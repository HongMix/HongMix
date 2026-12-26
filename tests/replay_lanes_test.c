/* After 3.0.4: the read-ahead of a deck, pictures and sound, as a running Delay uses it. Every packet carries its stream and number.
   Slow opens and slow reads on every stream; mc_replay_store_ready must never wait for them. */
#include "mc_core.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
static int fails;
static void check(int ok, const char *what, long long a, long long b) { printf("%s  %s (%lld, %lld)\n", ok ? "PASS" : "FAIL", what, a, b); fails += !ok; }
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return (double)t.tv_sec + (double)t.tv_nsec / 1e9; }
static void put(mc_replay_store *st, int s, int64_t f, int size) {
    uint8_t *b = malloc((size_t)size); memset(b, (int)(f * 7 + s), (size_t)size); memcpy(b, &f, 8); memcpy(b + 8, &s, 4);
    if (mc_replay_store_write(st, s, f, b, size)) check(0, "write", s, f);
    free(b);
}
/* 1 = that packet, whole; 0 = none; -1 = not read yet; -2 = wrong */
static int is(int n, uint8_t *d, int64_t got, int s, int64_t f, int size) {
    if (n <= 0) return n;
    int64_t pf; int ps; memcpy(&pf, d, 8); memcpy(&ps, d + 8, 4);
    int ok = n == size && got == f && pf == f && ps == s && d[size - 1] == (uint8_t)(f * 7 + s);
    free(d); return ok ? 1 : -2;
}
static double longest;
static int ready(mc_replay_store *st, int deck, int lane, int stream, int64_t f, int s, int64_t want, int size) {
    uint8_t *d = NULL; int64_t got = -1; double t = now(); int n = mc_replay_store_ready(st, deck, lane, stream, f, &d, &got);
    if (now() - t > longest) longest = now() - t;
    return is(n, d, got, s, want, size);
}
int main(void) {
    enum { PIC = 30000, SND = 6400, N = 900 };
    char dir[] = "/tmp/hm-lanes-XXXXXX"; if (!mkdtemp(dir)) return 1;
    mc_replay_store *st = mc_replay_store_open2(dir, 9, 100, 64 << 20, 1);
    for (int64_t f = 0; f < N; f++) {                   /* CAM 1 lost 350-354; its sound is missing from 400 on, Program's is not */
        if (f < 350 || f > 354) put(st, 0, f, PIC);
        put(st, 4, f, SND);
        if (f < 400) put(st, 5, f, SND);
    }
    mc_replay_store_flush(st);
    check(ready(st, 0, 0, 0, 200, 0, 200, PIC) == -1, "nothing asked for: not there yet", 0, 0);
    /* every open 0.2 s, every 10th read 20 ms late, sound too: played on for 300 frames at 59.94, nothing is missed */
    mc_replay_debug_slow_opens(200); mc_replay_debug_slow_reads(20, 10);
    mc_replay_store_ahead_lane(st, 0, 0, 0, -1, 200, 1); mc_replay_store_ahead_lane(st, 0, 1, 5, 4, 200, 1);
    usleep(1500000);
    int pics = 0, sounds = 0, bad = 0, holes = 0;
    for (int64_t f = 200; f < 500; f++) {
        int hole = f >= 350 && f <= 354;
        int p = ready(st, 0, 0, 0, f, 0, hole ? 349 : f, PIC), s = ready(st, 0, 1, 5, f, f < 400 ? 5 : 4, f, SND);
        pics += p == 1; sounds += s == 1; bad += p == -2 || s == -2; holes += hole && p == 1;
        mc_replay_store_ahead_lane(st, 0, 0, 0, -1, f + 1, 1); mc_replay_store_ahead_lane(st, 0, 1, 5, 4, f + 1, 1);
        usleep(16683);
    }
    check(pics == 300 && !bad, "slow opens and reads: pictures there in time", pics, bad);
    check(holes == 5, "a lost picture: the one before it, with its own number", holes, 0);
    check(sounds == 300, "sound there in time, Program's where the camera has none", sounds, 0);
    check(longest < 0.05, "ready never waited (us)", (long long)(longest * 1e6), 0);
    mc_replay_debug_slow_opens(0); mc_replay_debug_slow_reads(0, 1);
    { uint8_t *d = NULL; int64_t got = -1; int n = mc_replay_store_read(st, 5, 520, &d, &got); check(n > 0 && got == 399, "reading the camera's sound never gives Program's", got, n); free(d); }
    /* backwards on the other deck, the first one untouched */
    mc_replay_store_ahead_lane(st, 1, 0, 0, -1, 340, -1); usleep(300000);
    int back = 0; for (int64_t f = 340; f > 340 - 32; f--) back += ready(st, 1, 0, 0, f, 0, f, PIC) == 1;
    check(back == 32 && ready(st, 0, 0, 0, 505, 0, 505, PIC) == 1, "backwards", back, 0);
    /* older than everything / not recorded yet */
    mc_replay_store_ahead_lane(st, 1, 0, 1, -1, 10, 1); mc_replay_store_ahead_lane(st, 0, 0, 0, -1, N - 1, 1); usleep(200000);
    check(ready(st, 1, 0, 1, 10, 1, 10, PIC) == -1, "a camera never recorded: not there", 0, 0);
    check(ready(st, 0, 0, 0, N - 1, 0, N - 1, PIC) == 1 && ready(st, 0, 0, 0, N, 0, N, PIC) == -1, "newest there, the next one not yet", 0, 0);
    put(st, 0, N, PIC); mc_replay_store_ahead_lane(st, 0, 0, 0, -1, N, 1); usleep(200000);
    check(ready(st, 0, 0, 0, N, 0, N, PIC) == 1, "… and there once it is recorded", 0, 0);
    /* nothing asked for: the memory goes back */
    for (int c = 0; c < 2; c++) for (int l = 0; l < 2; l++) mc_replay_store_ahead_lane(st, c, l, 0, -1, -1, 0);
    check(mc_replay_store_ahead_bytes(st) == 0, "memory given back", mc_replay_store_ahead_bytes(st), 0);
    /* a clear in between: numbers start again, never an old packet */
    mc_replay_debug_slow_reads(5, 1); mc_replay_store_ahead_lane(st, 0, 0, 0, -1, 100, 1); usleep(50000);
    mc_replay_store_clear(st); mc_replay_debug_slow_reads(0, 1);
    for (int64_t f = 0; f < 300; f++) put(st, 0, f, PIC / 2);
    mc_replay_store_flush(st); mc_replay_store_ahead_lane(st, 0, 0, 0, -1, 100, 1); usleep(400000);
    int fresh = 0; for (int64_t f = 100; f < 260; f++) fresh += ready(st, 0, 0, 0, f, 0, f, PIC / 2) == 1;
    check(fresh == 160, "after a clear: the new pictures, the whole reserve", fresh, 0);
    /* the limit in bytes: 2 MB pictures */
    mc_replay_store_clear(st);
    for (int64_t f = 0; f < 100; f++) put(st, 0, f, 2 << 20);
    mc_replay_store_flush(st); mc_replay_store_ahead_lane(st, 0, 0, 0, -1, 0, 1); usleep(1500000);
    long long held = mc_replay_store_ahead_bytes(st) >> 20;
    check(held >= 90 && held <= 98, "the reserve stops at its size in memory (MB)", held, 0);
    mc_replay_store_close(st, 1);
    check(access(dir, F_OK) != 0, "folder gone", 0, 0);
    printf(fails ? "%d FAILED\n" : "ALL PASS\n", fails); return fails != 0;
}
