/* 3.0.2 Replay store: slow deletes, a full or failing disk, leftovers of a killed app, playing the minute being deleted, jumps,
   the memory of the read-ahead, closing while the disk is slow.  replay_disk_test [folder on a small volume] */
#include "mc_core.h"
#include <dirent.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
static int fails;
#define CHECK(c, ...) do { int c_ = !!(c); printf("%s ", c_ ? "ok  " : "FAIL"); printf(__VA_ARGS__); putchar('\n'); fails += !c_; } while (0)
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return (double)t.tv_sec + (double)t.tv_nsec / 1e9; }
static void fill(uint8_t *b, int n, int s, int64_t f) { memset(b, (int)(f * 5 + s) & 255, (size_t)n); ((int64_t *)b)[0] = f; ((int64_t *)b)[1] = s; ((int64_t *)(b + n - 16))[0] = f; }
static int good(const uint8_t *b, int n, int s, int64_t f) { return ((const int64_t *)b)[0] == f && ((const int64_t *)b)[1] == s && ((const int64_t *)(b + n - 16))[0] == f && b[n / 2] == ((f * 5 + s) & 255); }
static int64_t on_disk(const char *d) { int64_t n = 0; DIR *x = opendir(d); struct dirent *e; char p[1200]; struct stat st;
    while (x && (e = readdir(x))) { snprintf(p, sizeof p, "%s/%s", d, e->d_name); if (!stat(p, &st) && S_ISREG(st.st_mode)) n += st.st_size; } if (x) closedir(x); return n; }
static void touch(const char *d, const char *n) { char p[1200]; snprintf(p, sizeof p, "%s/%s", d, n); FILE *f = fopen(p, "w"); fputs("x", f); fclose(f); }
static int there(const char *d, const char *n) { char p[1200]; snprintf(p, sizeof p, "%s/%s", d, n); return access(p, F_OK) == 0; }
static char *tmp(const char *root) { static char t[8][600]; static int k; char *d = t[k++ % 8]; snprintf(d, 600, "%s/hm-disk-XXXXXX", root); return mkdtemp(d); }
/* packets the full queue refused (counted by the store): the picture before is the right one then */
static _Atomic unsigned char lost[4][100000];
/* one read: exact picture, nothing, or (footage gone) nothing; any other picture is wrong */
static int get(mc_replay_store *st, int s, int64_t f, int *wrong, double *slowest) { uint8_t *d = NULL; int64_t g = -1; double t = now(); int n = mc_replay_store_read(st, s, f, &d, &g); t = now() - t; if (t > *slowest) *slowest = t;
    int64_t want = f; while (want > 0 && f < 100000 && atomic_load(&lost[s][want])) want--;
    if (n > 0 && (g != want || !good(d, n, s, want))) { (*wrong)++; if (*wrong < 4) printf("  wanted %d/%lld got %lld, inside %lld/%lld\n", s, (long long)f, (long long)g, (long long)((int64_t *)d)[1], (long long)((int64_t *)d)[0]); } free(d); return n > 0; }
typedef struct { mc_replay_store *st; int size; int us; int64_t frames; _Atomic int64_t head; _Atomic int stop; } feed;
static void *feeder(void *a) { feed *x = a; for (int s = 0; s < 4; s++) for (int k = 0; k < 100000; k++) atomic_store(&lost[s][k], 0); uint8_t *b = malloc((size_t)x->size); for (int64_t f = 0; f < x->frames && !atomic_load(&x->stop); f++) { for (int s = 0; s < 4; s++) { fill(b, x->size, s, f); if (f < 100000) atomic_store(&lost[s][f], mc_replay_store_write(x->st, s, f, b, x->size) != 0); } atomic_store(&x->head, f); usleep((useconds_t)x->us); } free(b); return NULL; }

int main(int argc, char **argv) {
#define FRESH() for (int s_ = 0; s_ < 4; s_++) for (int k_ = 0; k_ < 100000; k_++) atomic_store(&lost[s_][k_], 0)
    setvbuf(stdout, NULL, _IOLBF, 0); const char *root = argc > 1 ? argv[1] : "/tmp"; int wrong; double slow; pthread_t t; mc_replay_store_stats q;
    { // 1. deleting takes far longer than writing a segment
        char *d = tmp(root); mc_replay_store *st = mc_replay_store_open2(d, 4, 60, 64 << 20, 0); int64_t limit = 20 << 20, seg = 60LL * 4 * 20000; mc_replay_store_set_limit(st, limit); mc_replay_debug_slow_deletes(150);
        feed x = {.st = st, .size = 20000, .us = 1500, .frames = 4000}; atomic_store(&x.head, -1); pthread_create(&t, NULL, feeder, &x); int64_t most = 0; wrong = 0; slow = 0; int hit = 0; double t0 = now();
        while (now() - t0 < 8) { int64_t h = atomic_load(&x.head), n = on_disk(d); if (n > most) most = n; for (int k = 0; k < 20; k++) { int64_t f = h - 80 - k; if (f >= 0) hit += get(st, k % 4, f, &wrong, &slow); mc_replay_store_ahead(st, 0, 0, f + 1); } usleep(5000); }
        atomic_store(&x.stop, 1); pthread_join(t, NULL); mc_replay_store_get_stats(st, &q); mc_replay_debug_slow_deletes(0); mc_replay_store_flush(st);
        if (argc > 1) CHECK(most <= limit + 3 * seg, "slow delete, volume short of room: most on disk %.1f MB, limit %.1f + 3 segments of %.1f", most / 1e6, limit / 1e6, seg / 1e6);
        else CHECK(q.dropped_packets == 0 && most < 4000LL * 4 * 20000 && q.delete_most > 4, "slow delete, room on the volume: refused %lld, most on disk %.1f MB (limit %.1f), most files waiting %d", (long long)q.dropped_packets, most / 1e6, limit / 1e6, q.delete_most);
        { double w = now(); int64_t left = 1 << 30; while (now() - w < 10 && (left = on_disk(d)) > limit + 2 * seg) usleep(50000); CHECK(left <= limit + 2 * seg, "back to its size once the disk deletes normally: %.1f MB after %.1f s", left / 1e6, now() - w); }
        CHECK(!wrong && hit > 1000 && slow < .1, "slow delete: %d reads, wrong %d, slowest %.1f ms, packets refused %lld", hit, wrong, slow * 1e3, (long long)q.dropped_packets);
        mc_replay_store_close(st, 1); CHECK(access(d, F_OK) != 0, "folder gone after close"); }
    { // 2. what a killed app leaves is removed next time; nothing with another name is
        char *d = tmp(root); touch(d, "s00_000000.bin"); touch(d, "s04_000012.bin"); const char *mine[] = {"summer.bin", "s00_000000.bin.mov", "song.binary", "s0_1.bin", "s00_00000a.bin", "show.bin.txt", "S00_000001x.bin"}; for (int k = 0; k < 7; k++) touch(d, mine[k]);
        char sub[700]; snprintf(sub, sizeof sub, "%s/s00_000009.bin", d); mkdir(sub, 0755); mc_replay_store *st = mc_replay_store_open2(d, 4, 60, 0, 0);
        CHECK(!there(d, "s00_000000.bin") && !there(d, "s04_000012.bin"), "leftover footage removed at the next start"); int ok = 1; mc_replay_store_close(st, 1); for (int k = 0; k < 7; k++) ok &= there(d, mine[k]); CHECK(ok && there(d, "s00_000009.bin"), "other people's files and folders kept, also when the buffer is deleted"); }
    { // 3. playing right at the end that is being deleted
        char *d = tmp(root); mc_replay_store *st = mc_replay_store_open2(d, 4, 30, 64 << 20, 0); mc_replay_store_set_limit(st, 6 << 20); feed x = {.st = st, .size = 12000, .us = 900, .frames = 100000}; atomic_store(&x.head, -1); pthread_create(&t, NULL, feeder, &x); sleep(1); wrong = 0; slow = 0; int hit = 0, gone = 0; double t0 = now();
        while (now() - t0 < 6) { int64_t f = mc_replay_store_first(st, 1); if (f < 0) continue; for (int k = 0; k < 12; k++) { if (get(st, 1, f + k, &wrong, &slow)) hit++; else gone++; mc_replay_store_ahead(st, 1, 1, f + k + 1); usleep(700); } }
        atomic_store(&x.stop, 1); pthread_join(t, NULL); CHECK(!wrong && hit > 1000 && slow < .1, "oldest footage while it is deleted: %d read, %d already gone, wrong %d, slowest %.1f ms", hit, gone, wrong, slow * 1e3); mc_replay_store_close(st, 1); }
    { // 4. jumps: LIVE, -10 s, seek, reverse, slow, fast, other CAM; with a slow disk
        FRESH(); char *d = tmp(root); mc_replay_store *st = mc_replay_store_open2(d, 4, 600, 64 << 20, 1); uint8_t *b = malloc(30000); for (int64_t f = 0; f < 3000; f++) for (int s = 0; s < 4; s++) { fill(b, 30000, s, f); mc_replay_store_write(st, s, f, b, 30000); } free(b); mc_replay_store_flush(st);
        mc_replay_debug_slow_reads(15, 7); unsigned r = 5; wrong = 0; slow = 0; int hit = 0, none = 0; double pos[2] = {500, 900}, sp[2] = {1, 1}; int cam[2] = {0, 1};
        for (int k = 0; k < 6000; k++) for (int c = 0; c < 2; c++) { int z = rand_r(&r) % 60; if (z == 0) pos[c] -= 599; else if (z == 1) pos[c] = rand_r(&r) % 3000; else if (z == 2) cam[c] = rand_r(&r) % 4; else if (z == 3) sp[c] = -1; else if (z == 4) sp[c] = .33; else if (z == 5) sp[c] = 2; else if (z == 6) sp[c] = 1; else if (z == 7) pos[c] = 2999;
            pos[c] += sp[c]; if (pos[c] < 0) pos[c] = 0; if (pos[c] > 2999) pos[c] = 2999; int64_t f = (int64_t)pos[c]; if (get(st, cam[c], f, &wrong, &slow)) hit++; else none++; mc_replay_store_ahead(st, c, cam[c], z == 8 || sp[c] < 0 ? -1 : f + 1); if (c) usleep(300); }
        mc_replay_debug_slow_reads(0, 1); CHECK(!wrong && (!none || argc > 1), "jumps with a slow disk: %d reads, wrong %d, missing %d%s", hit, wrong, none, argc > 1 ? " (this volume is too small for all of it)" : "");
        // 5. the files vanish or shrink underneath
        char p[700]; for (int s = 0; s < 4; s++) for (int g = 0; g < 5; g++) { snprintf(p, sizeof p, "%s/s%02d_%06d.bin", d, s, g); if (g % 2) unlink(p); else if (truncate(p, 1000)) {} }
        wrong = 0; slow = 0; hit = none = 0; for (int64_t f = 100; f < 2900; f += 3) { if (get(st, (int)f % 4, f, &wrong, &slow)) hit++; else none++; mc_replay_store_ahead(st, 0, (int)f % 4, f + 1); } CHECK(!wrong && slow < .5 && none > 800, "unreadable files: %d refused, %d read, wrong %d, slowest %.1f ms", none, hit, wrong, slow * 1e3);
        double t0 = now(); mc_replay_store_close(st, 1); CHECK(now() - t0 < 2, "close after read errors took %.2f s", now() - t0); }
    { // 6. memory: pictures of 8 MB (above 4K ProRes HQ at 59.94), then small ones; both decks, jumping now and then
        char *d = tmp(root); int big = 8 << 20; mc_replay_store *st = mc_replay_store_open2(d, 4, 600, 200 << 20, 1); uint8_t *b = malloc((size_t)big); int64_t N = argc > 1 ? 6 : 60; for (int64_t f = 0; f < N; f++) for (int s = 0; s < 2; s++) { fill(b, big, s, f); mc_replay_store_write(st, s, f, b, big); } mc_replay_store_flush(st);
        int64_t most = 0; wrong = 0; slow = 0; for (int k = 0; k < 400; k++) for (int c = 0; c < 2; c++) { int64_t f = (k * (k % 90 == 0 ? 7 : 1) + c * 9) % N; get(st, c, f, &wrong, &slow); mc_replay_store_ahead(st, c, c, f + 1); int64_t n = mc_replay_store_ahead_bytes(st); if (n > most) most = n; if (c) usleep(1500); }
        CHECK(!wrong && most <= 2LL * (4LL * big) + 2 * big, "read-ahead memory with 8 MB pictures: most %.0f MB, wrong %d", most / 1e6, wrong); free(b); mc_replay_store_close(st, 1); }
    { // 7. close and clear while reads and deletes are slow: no deadlock
        for (int k = 0; k < 6; k++) { char *d = tmp(root); mc_replay_store *st = mc_replay_store_open2(d, 4, 30, 8 << 20, 0); mc_replay_store_set_limit(st, 3 << 20); mc_replay_debug_slow_deletes(60); mc_replay_debug_slow_reads(60, 2); feed x = {.st = st, .size = 12000, .us = 700, .frames = 600}; atomic_store(&x.head, -1); pthread_create(&t, NULL, feeder, &x); wrong = 0; slow = 0;
            for (int j = 0; j < 60; j++) { int64_t h = atomic_load(&x.head); if (h > 20) { get(st, 2, h - 20, &wrong, &slow); mc_replay_store_ahead(st, j % 2, 2, h - 19); } usleep(2000); } atomic_store(&x.stop, 1); pthread_join(t, NULL);
            double t0 = now(); if (k % 2) { mc_replay_store_clear(st); int64_t f = mc_replay_store_first(st, 0); if (f != -1) fails++; } mc_replay_store_close(st, 1); double s = now() - t0; if (k == 5 || s > 4 || wrong) CHECK(s < 4 && !wrong, "close with slow disk took %.2f s", s); } mc_replay_debug_slow_deletes(0); mc_replay_debug_slow_reads(0, 1); }
    if (argc > 1) { // 8. the volume is full: the oldest footage goes, recording continues, nothing wrong is shown
        FRESH(); char *d = tmp(root); mc_replay_store *st = mc_replay_store_open2(d, 4, 30, 32 << 20, 1); uint8_t *b = malloc(100000); wrong = 0; slow = 0; int hit = 0; for (int64_t f = 0; f < 3000; f++) { for (int s = 0; s < 4; s++) { fill(b, 100000, s, f); mc_replay_store_write(st, s, f, b, 100000); } if (f > 60) hit += get(st, (int)f % 4, f - 50, &wrong, &slow); } free(b); mc_replay_store_flush(st);
        mc_replay_store_get_stats(st, &q); CHECK(!wrong && hit > 2500 && mc_replay_store_last(st, 0) == 2999, "full volume: %d read, wrong %d, write errors %lld, kept %lld..%lld", hit, wrong, (long long)q.write_errors, (long long)mc_replay_store_first(st, 0), (long long)mc_replay_store_last(st, 0)); CHECK(q.write_errors == 0, "full volume: no packet lost"); mc_replay_store_close(st, 1); }
    printf("%s: %d failed\n", fails ? "FAIL" : "PASS", fails); return fails != 0;
}
