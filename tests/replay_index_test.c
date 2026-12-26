/* The index of the Replay store lives in chunks: nothing is copied, freed or deleted for long under the index lock,
   and its memory follows the footage kept. Built twice (tests/replay-index.sh): with tiny chunks for the borders, and as
   shipped for 6 hours of 9 streams. RP_OLD + RP_SRC: the same against an older mc_replay.c. */
#include <libavcodec/avcodec.h>
#include <libavutil/hwcontext.h>
#include <libavutil/imgutils.h>
#include <libavutil/opt.h>
#include <libswscale/swscale.h>
#include <CoreMedia/CoreMedia.h>
#include <CoreVideo/CoreVideo.h>
#include <VideoToolbox/VideoToolbox.h>
#include <dirent.h>
#include <malloc/malloc.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

/* What happens while the index lock (`watched`) is held. */
static pthread_mutex_t *_Atomic watched;
static __thread int held, mallocs;
static __thread uint64_t t0_cpu, t0_wall;
static _Atomic uint64_t max_cpu, max_wall;
static _Atomic int max_mallocs, big_mem, unlinks, fake_write, no_memory;
static uint64_t cpu_ns(void) { return clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID); }
static uint64_t wall_ns(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }
static int t_lock(pthread_mutex_t *m) {
    int r = pthread_mutex_lock(m);
    if (m == atomic_load(&watched)) { held = 1; mallocs = 0; t0_wall = wall_ns(); t0_cpu = cpu_ns(); }
    return r;
}
static int t_unlock(pthread_mutex_t *m) {
    if (held && m == atomic_load(&watched)) {
        uint64_t c = cpu_ns() - t0_cpu, w = wall_ns() - t0_wall;
        held = 0;
        for (uint64_t o = atomic_load(&max_cpu); c > o && !atomic_compare_exchange_weak(&max_cpu, &o, c); ) {}
        for (uint64_t o = atomic_load(&max_wall); w > o && !atomic_compare_exchange_weak(&max_wall, &o, w); ) {}
        for (int o = atomic_load(&max_mallocs); mallocs > o && !atomic_compare_exchange_weak(&max_mallocs, &o, mallocs); ) {}
    }
    return pthread_mutex_unlock(m);
}
static size_t chunk_size;
static void *t_malloc(size_t n) {
    if (held) { mallocs++; if (n > 65536) atomic_fetch_add(&big_mem, 1); }
    if (atomic_load(&no_memory) && n == chunk_size) return NULL;
    return malloc(n);
}
static void t_free(void *p) { if (held && p && malloc_size(p) > 65536) atomic_fetch_add(&big_mem, 1); free(p); }
static int t_unlink(const char *p) { if (held) atomic_fetch_add(&unlinks, 1); return unlink(p); }
static ssize_t t_write(int fd, const void *p, size_t n) { return atomic_load(&fake_write) ? (ssize_t)n : write(fd, p, n); }
#define pthread_mutex_lock(m) t_lock(m)
#define pthread_mutex_unlock(m) t_unlock(m)
#define malloc(n) t_malloc(n)
#define free(p) t_free(p)
#define unlink(p) t_unlink(p)
#define write(f, p, n) t_write(f, p, n)
#ifndef RP_SRC
#define RP_SRC "../Sources/Core/mc_replay.c"
#endif
#include RP_SRC

static int bad;
#define CHECK(c, ...) do { int ok_ = (c); printf("%s ", ok_ ? "PASS" : "FAIL"); printf(__VA_ARGS__); puts(""); bad += !ok_; } while (0)

static mc_replay_store *open_store(char *dir, int streams, int seg) {
    strcpy(dir, "/tmp/hm-replay-index-XXXXXX");
    if (!mkdtemp(dir)) exit(2);
    mc_replay_store *st = mc_replay_store_open2(dir, streams, seg, 8 << 20, 1);
    if (!st) exit(2);
    atomic_store(&watched, &st->lock);
    return st;
}
static void close_store(mc_replay_store *st) { atomic_store(&watched, NULL); mc_replay_store_close(st, 1); }

/* Chunks a stream holds; -1 = an older index. */
static int chunks(mc_replay_store *st, int stream) {
#ifdef RP_OLD
    (void)st; (void)stream;
    return -1;
#else
    int n = 0;
    (pthread_mutex_lock)(&st->lock);
    for (int k = 0; k < RP_DIR; k++) n += st->s[stream].dir[k] != NULL;
    (pthread_mutex_unlock)(&st->lock);
    return n;
#endif
}

static void shrink(mc_replay_store *st, int64_t limit) {
    mc_replay_store_set_limit(st, limit);
    int64_t was = -1;
    for (int same = 0; same < 10; usleep(20000)) {       // until nothing more goes
        int64_t b = mc_replay_store_bytes(st);
        same = b == was ? same + 1 : 0;
        was = b;
    }
}

#if defined(RP_CHUNK_BITS) && RP_CHUNK_BITS < 10
/* ---- tiny chunks: 16 entries, segments of 10 frames, so every border falls everywhere ---- */
enum { SEG = 10, SIZE = 24 };
static int there(int64_t f) { return f % 37 != 5 && !(f % 53 >= 10 && f % 53 <= 12); }       // gaps of 1 and of 3
static void put(mc_replay_store *st, int64_t from, int64_t to) {
    for (int64_t f = from; f < to; f++) if (there(f)) for (int s = 0; s < 2; s++) {
        int64_t b[3] = {f, s, ~f};
        mc_replay_store_write(st, s, f, (uint8_t *)b, SIZE);
    }
    mc_replay_store_flush(st);
}
static int good(mc_replay_store *st, int s, int64_t ask, int64_t want) {
    uint8_t *d = NULL; int64_t got = -1;
    int n = mc_replay_store_read(st, s, ask, &d, &got);
    int64_t b[3] = {0};
    if (n == SIZE) memcpy(b, d, SIZE);
    free(d);
    return want < 0 ? n < 0 : n == SIZE && got == want && b[0] == want && b[1] == s && b[2] == ~want;
}
/* Everything from the store's first frame to `last`: each frame, the gaps, both ends, the count of missing ones. 0 = right. */
static int wrong(mc_replay_store *st, int64_t last) {
    int w = 0;
    while (!there(last)) last--;
    for (int s = 0; s < 2; s++) {
        int64_t first = mc_replay_store_first(st, s), n = 0, stored = 0, have = first;
        if (first < 0 || !there(first) || mc_replay_store_last(st, s) != last) { w++; continue; }
        w += !good(st, s, first - 1, -1) + !good(st, s, last + 1000, last);
        for (int64_t f = first; f <= last; f++) { if (there(f)) { have = f; n++; } w += !good(st, s, f, have); }
        int64_t miss = mc_replay_store_holes(st, s, &stored);
        w += stored != n || miss != last - first + 1 - n;
#ifndef RP_OLD
        w += chunks(st, s) > n / RP_CHUNK + 2;
#endif
    }
    return w;
}

static _Atomic int stop_reader, reads, read_bad;
static void *reader(void *a) {
    mc_replay_store *st = a;
    unsigned r = 7;
    while (!atomic_load(&stop_reader)) {
        int64_t lo = mc_replay_store_first(st, 1), hi = mc_replay_store_last(st, 1);
        if (lo < 0 || hi <= lo) continue;
        int64_t ask = lo + rand_r(&r) % (hi - lo + 1), got = -1;
        uint8_t *d = NULL;
        int n = mc_replay_store_read(st, 1, ask, &d, &got);
        if (n > 0) {
            int64_t b[3]; memcpy(b, d, SIZE);
            if (n != SIZE || got > ask || b[0] != got || b[1] != 1 || b[2] != ~got) atomic_fetch_add(&read_bad, 1);
            atomic_fetch_add(&reads, 1);
        }
        free(d);
    }
    return NULL;
}

int main(void) {
    char dir[64];
    mc_replay_store *st = open_store(dir, 2, SEG);
#ifndef RP_OLD
    mc_replay_store_stats q;
    chunk_size = sizeof(rp_chunk);
#endif
    put(st, 0, 1000);
    CHECK(wrong(st, 999) == 0, "1000 frames over many chunks: every frame, gap and end is found");

    mc_replay_store_set_limit(st, 5 * SEG * 2 * SIZE);
    int w = 0;
    for (int64_t f = 1000; f < 3000; f += 7) { put(st, f, f + 7); w += wrong(st, f + 6); }
    CHECK(w == 0, "2000 more with the oldest trimmed all the time: right after every step, chunks given back (%d wrong)", w);

    mc_replay_store_set_limit(st, 0);
    put(st, 3000, 5000);
    atomic_store(&max_mallocs, 0);
    shrink(st, 1);
    CHECK(wrong(st, 4999) == 0 && mc_replay_store_first(st, 0) >= 4980, "limit far smaller: only the newest segment is left (first %lld)", (long long)mc_replay_store_first(st, 0));
    CHECK(atomic_load(&max_mallocs) <= 2, "... one segment per hold of the lock (%d files dropped in one)", atomic_load(&max_mallocs));
    mc_replay_store_set_limit(st, 0);
    put(st, 5000, 5100);
    CHECK(wrong(st, 5099) == 0, "recording goes on after it");

    atomic_store(&unlinks, 0);
    mc_replay_store_clear(st);
    CHECK(mc_replay_store_first(st, 0) == -1 && mc_replay_store_last(st, 1) == -1 && good(st, 0, 5050, -1) && mc_replay_store_holes(st, 0, NULL) == 0 && chunks(st, 0) <= 0, "clear: empty, no chunk left");
    CHECK(atomic_load(&unlinks) == 0, "clear deletes no file under the lock (%d)", atomic_load(&unlinks));
    put(st, 0, 333);
    CHECK(wrong(st, 332) == 0, "restart at frame 0 after a clear");

#ifndef RP_OLD
    mc_replay_store_get_stats(st, &q);
    int64_t errors = q.write_errors;
    atomic_store(&no_memory, 1);
    put(st, 333, 433);
    atomic_store(&no_memory, 0);
    mc_replay_store_get_stats(st, &q);
    int64_t last = mc_replay_store_last(st, 0);
    CHECK(q.write_errors > errors && last < 433 && good(st, 0, 432, last) && good(st, 1, 100, 100), "no memory for a chunk: counted (%lld), what was there still plays", (long long)(q.write_errors - errors));
    put(st, 433, 500);
    CHECK(good(st, 0, 432, last) && good(st, 0, 499, 499) && good(st, 1, 450, 450), "memory again: recording goes on");

    mc_replay_store_clear(st);
    int64_t room = RP_CHUNK * RP_DIR, n = 0, end = 0;
    while (n < room) n += there(end++);
    mc_replay_store_get_stats(st, &q);
    errors = q.write_errors;
    put(st, 0, end);
    CHECK(wrong(st, end - 1) == 0, "index filled to its last place (%lld entries)", (long long)room);
    put(st, end, end + 100);
    mc_replay_store_get_stats(st, &q);
    CHECK(q.write_errors > errors && wrong(st, end - 1) == 0, "index full: new ones are counted as not written, the rest is untouched");
    shrink(st, 20 * SEG * 2 * SIZE);
    put(st, end + 100, end + 200);
    CHECK(good(st, 0, end + 199, there(end + 199) ? end + 199 : mc_replay_store_last(st, 0)) && mc_replay_store_last(st, 0) > end + 190, "trimmed: recording goes on");
#endif

    mc_replay_store_clear(st);
    mc_replay_store_set_limit(st, 5 * SEG * 2 * SIZE);
    pthread_t t;
    pthread_create(&t, NULL, reader, st);
    for (int64_t f = 0; f < 60000; f += 20) put(st, f, f + 20);
    atomic_store(&stop_reader, 1);
    pthread_join(t, NULL);
    CHECK(atomic_load(&read_bad) == 0 && atomic_load(&reads) > 1000, "reading while the oldest goes: %d reads, %d wrong", atomic_load(&reads), atomic_load(&read_bad));
    close_store(st);
    CHECK(access(dir, F_OK) != 0, "close deletes the folder");
    return bad != 0;
}
#else
/* ---- as shipped: 6 hours of 9 streams at 60, passed through as fast as it goes (the bytes are not written) ---- */
enum { STREAMS = 9, FRAMES = 6 * 3600 * 60, SIZE = 8, KEEP = 30 * 60 * 60 };
static _Atomic int stop_tick;
static uint64_t tick_most;
static void *tick(void *a) {                        // as Replay's tick: asks something of the index all the time
    while (!atomic_load(&stop_tick)) {
        uint64_t t = wall_ns();
        mc_replay_store_bytes(a);
        t = wall_ns() - t;
        if (t > tick_most) tick_most = t;
        usleep(200);
    }
    return NULL;
}
static void report(const char *what) {
    printf("     %s: lock held at most %.3f ms (%.3f ms of it working), a tick waited at most %.3f ms\n", what,
           (double)atomic_load(&max_wall) / 1e6, (double)atomic_load(&max_cpu) / 1e6, (double)tick_most / 1e6);
}

int main(void) {
    char dir[64];
#ifndef RP_OLD
    chunk_size = sizeof(rp_chunk);
#endif
    mc_replay_store *st = open_store(dir, STREAMS, 3600);
    atomic_store(&fake_write, 1);
    pthread_t t;
    pthread_create(&t, NULL, tick, st);
    uint64_t a = wall_ns();
    int64_t b = 0;
    for (int64_t f = 0; f < FRAMES; f++) for (int s = 0; s < STREAMS; s++) mc_replay_store_write(st, s, f, (uint8_t *)&b, SIZE);
    mc_replay_store_flush(st);
    int64_t n = 0;
    mc_replay_store_holes(st, 8, &n);
    CHECK(n == FRAMES && mc_replay_store_first(st, 0) == 0 && mc_replay_store_last(st, 0) == FRAMES - 1, "6 h of %d streams stored (%lld each, %.0f s, %d chunks each)", STREAMS, (long long)n, (double)(wall_ns() - a) / 1e9, chunks(st, 0));
    report("6 h");
    CHECK(atomic_load(&big_mem) == 0, "no large memory taken or given back under the lock (%d times)", atomic_load(&big_mem));
    CHECK(atomic_load(&max_cpu) < 2000000, "never 2 ms of work under the lock (%.3f ms)", (double)atomic_load(&max_cpu) / 1e6);

    atomic_store(&max_cpu, 0); atomic_store(&max_wall, 0); atomic_store(&max_mallocs, 0); atomic_store(&big_mem, 0);
    shrink(st, (int64_t)KEEP * STREAMS * SIZE);
    report("6 h cut to 30 min");
    CHECK(mc_replay_store_bytes(st) <= (int64_t)KEEP * STREAMS * SIZE && atomic_load(&max_mallocs) <= STREAMS && atomic_load(&big_mem) == 0, "cut to 30 min one segment at a time (%d files dropped in one hold)", atomic_load(&max_mallocs));
#ifndef RP_OLD
    int most = 0;
    for (int s = 0; s < STREAMS; s++) if (chunks(st, s) > most) most = chunks(st, s);
    CHECK(most <= KEEP / RP_CHUNK + 2, "memory follows the footage: %d chunks a stream (%.1f MB)", most, most * (double)sizeof(rp_chunk) / 1e6);
#endif
    atomic_store(&stop_tick, 1);
    pthread_join(t, NULL);
    close_store(st);
    return bad != 0;
}
#endif
