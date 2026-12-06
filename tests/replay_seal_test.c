// Replay store seal under load: readers keep reading while the store is sealed, and a producer blocked on a
// full queue at that moment returns instead of writing into the freed queue. No timing asserts: safe to run
// under ASan/TSan (scripts/test-sanitizers.sh).
//
//   cc -std=gnu11 -O1 -g -fsanitize=thread -ISources/Core $(pkg-config --cflags libavcodec) tests/replay_seal_test.c \
//      Sources/Core/mc_replay.c $(pkg-config --libs libavcodec libswscale libavutil) \
//      -framework CoreVideo -framework CoreFoundation -o /tmp/replay_seal_test && /tmp/replay_seal_test
#include "mc_core.h"

#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

extern void (*mc_replay_debug_write_hook)(int stream, int size);

enum { SIZE = 300000, MAXF = 1000, READERS = 4 };

static atomic_int failures;
#define CHECK(c, ...) do { if (!(c)) { fprintf(stderr, "FAIL %s:%d: ", __FILE__, __LINE__); fprintf(stderr, __VA_ARGS__); fputc('\n', stderr); atomic_fetch_add(&failures, 1); } } while (0)

static void fill(uint8_t *p, int64_t frame) {
    for (int i = 0; i < SIZE; i++) p[i] = (uint8_t)(frame * 31 + i * 7);
}

static atomic_int slow = 1;
static void slow_disk(int stream, int size) { (void)stream; (void)size; if (atomic_load(&slow)) usleep(20000); }

static mc_replay_store *st;
static atomic_llong accepted = -1;      // newest frame the producer got 0 for
static atomic_int producer_in_write, stop_readers, producer_result = 99;
static atomic_long reads_ok;

static void *produce(void *arg) {
    (void)arg;
    uint8_t *buf = malloc(SIZE);
    for (int64_t f = 0; f < MAXF; f++) {
        fill(buf, f);
        atomic_store(&producer_in_write, 1);
        int r = mc_replay_store_write(st, 0, f, buf, SIZE);   // blocks while the 1 MB queue is full
        atomic_store(&producer_in_write, 0);
        if (r != 0) { atomic_store(&producer_result, r); break; }
        atomic_store(&accepted, f);
    }
    free(buf);
    return NULL;
}

// flush racing the seal: it reads thread_ok/pq_count under q_lock while the seal joins and clears them
static atomic_int stop_flusher;
static void *flush_loop(void *arg) {
    (void)arg;
    while (!atomic_load(&stop_flusher)) { mc_replay_store_flush(st); usleep(500); }
    return NULL;
}

static void *read_loop(void *arg) {
    unsigned seed = (unsigned)(uintptr_t)arg;
    uint8_t *ref = malloc(SIZE);
    while (!atomic_load(&stop_readers)) {
        int64_t top = atomic_load(&accepted);
        if (top < 0) { usleep(100); continue; }
        int64_t f = rand_r(&seed) % (top + 1);
        uint8_t *d = NULL;
        int64_t got = -1;
        int n = mc_replay_store_read(st, 0, f, &d, &got);
        CHECK(n == SIZE && got == f, "frame %lld: read %d bytes, frame %lld", (long long)f, n, (long long)got);
        if (n == SIZE) { fill(ref, f); CHECK(memcmp(d, ref, SIZE) == 0, "frame %lld corrupted", (long long)f); }
        free(d);
        atomic_fetch_add(&reads_ok, 1);
    }
    free(ref);
    return NULL;
}

int main(void) {
    alarm(60);      // a producer stuck forever in the seal would otherwise hang the run
    char dir[] = "/tmp/replay_seal_XXXXXX";
    if (!mkdtemp(dir)) return 1;
    mc_replay_debug_write_hook = slow_disk;
    st = mc_replay_store_open2(dir, 1, 4 * 3600, 1 << 20, 1);      // 1 MB: three packets fill it
    pthread_t prod, rd[READERS], fl;
    pthread_create(&prod, NULL, produce, NULL);
    pthread_create(&fl, NULL, flush_loop, NULL);
    for (int i = 0; i < READERS; i++) pthread_create(&rd[i], NULL, read_loop, (void *)(uintptr_t)(i + 1));

    // let the queue fill and the producer block on it, readers hitting queue and disk meanwhile
    while (atomic_load(&accepted) < 8) usleep(1000);
    for (int i = 0; i < 200 && !atomic_load(&producer_in_write); i++) usleep(1000);
    mc_replay_store_stats qs;
    mc_replay_store_get_stats(st, &qs);
    CHECK(qs.queued_packets > 0, "queue empty before seal: the producer was not blocked");
    atomic_store(&slow, 0);
    mc_replay_store_seal(st);
    pthread_join(prod, NULL);
    CHECK(atomic_load(&producer_result) == -1, "blocked producer returned %d after seal (want -1)", atomic_load(&producer_result));

    long before = atomic_load(&reads_ok);
    usleep(200000);                                  // readers keep going on the sealed store
    CHECK(atomic_load(&reads_ok) > before, "no reads after seal");
    atomic_store(&stop_flusher, 1);
    pthread_join(fl, NULL);
    atomic_store(&stop_readers, 1);
    for (int i = 0; i < READERS; i++) pthread_join(rd[i], NULL);

    // everything accepted is on disk and intact; queue memory is gone; writes refused; a second seal is harmless
    uint8_t *ref = malloc(SIZE);
    int64_t top = atomic_load(&accepted);
    for (int64_t f = 0; f <= top; f++) {
        uint8_t *d = NULL;
        int64_t got = -1;
        int n = mc_replay_store_read(st, 0, f, &d, &got);
        fill(ref, f);
        CHECK(n == SIZE && got == f && memcmp(d, ref, SIZE) == 0, "frame %lld lost after seal", (long long)f);
        free(d);
    }
    mc_replay_store_get_stats(st, &qs);
    CHECK(qs.queued_packets == 0 && qs.queued_bytes == 0, "queue not drained: %d packets", qs.queued_packets);
    CHECK(mc_replay_store_write(st, 0, top + 1, ref, SIZE) == -1, "sealed store accepted a write");
    mc_replay_store_seal(st);
    mc_replay_store_flush(st);
    mc_replay_store_close(st, 1);
    free(ref);

    int f = atomic_load(&failures);
    printf("%lld frames accepted, %ld reads; %s\n", (long long)top + 1, atomic_load(&reads_ok), f ? "FAILED" : "OK");
    return f ? 1 : 0;
}
