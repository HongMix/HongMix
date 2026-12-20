/* 3.0.2: two decks read while four cameras are written, old segments are deleted at the limit, the store is cleared now and
   then, and an "export" reads too. Every packet carries its stream and number: a wrong, torn or stale one fails. */
#include "mc_core.h"
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
static mc_replay_store *st; static _Atomic int stop, bad, reads, hits; static _Atomic long long head = -1;
static unsigned char lost[4][5000];       /* packets the queue refused: the one before is the right answer then */
static pthread_rwlock_t gen = PTHREAD_RWLOCK_INITIALIZER;       /* the app never reads across a clear's renumbering either */
static void fill(uint32_t *p, int n, int s, int64_t f) { for (int i = 0; i < n; i++) p[i] = (uint32_t)(f * 8 + s) ^ (uint32_t)i; }
static int ok(const uint8_t *d, int size, int s, int64_t f) { const uint32_t *p = (const uint32_t *)d; for (int i = 0; i < size / 4; i++) if (p[i] != ((uint32_t)(f * 8 + s) ^ (uint32_t)i)) return 0; return 1; }
static void *writer(void *a) { (void)a; uint32_t *b = malloc(65536); int64_t f = 0;
    for (; !atomic_load(&stop); f++) { for (int s = 0; s < 4; s++) { int n = 8000 + (int)((f * 37 + s * 911) % 6000); fill(b, n, s, f); lost[s][f] = mc_replay_store_write(st, s, f, (uint8_t *)b, n * 4) != 0; } atomic_store(&head, f);
        usleep(300);
        if (f % 4000 == 3999) { pthread_rwlock_wrlock(&gen); mc_replay_store_clear(st); atomic_store(&head, -1); f = -1; pthread_rwlock_unlock(&gen); } }
    free(b); return NULL; }
static void *deck(void *a) { int c = (int)(long)a; unsigned r = 7 + (unsigned)c;
    while (!atomic_load(&stop)) { int s = rand_r(&r) % 4, lag = 40 + rand_r(&r) % 200;
        for (int k = 0; k < 400 && !atomic_load(&stop); k++) { pthread_rwlock_rdlock(&gen); int64_t f = atomic_load(&head) - lag;
            if (f >= 0) { uint8_t *d = NULL; int64_t g = -1; int n = mc_replay_store_read(st, s, f, &d, &g); int64_t want = f; while (want > 0 && lost[s][want]) want--;
                if (n > 0) { if (g > f || !ok(d, n, s, g) || (g != want)) { atomic_fetch_add(&bad, 1); printf("deck %d wanted %lld got %lld\n", c, (long long)f, (long long)g); } free(d); atomic_fetch_add(&reads, 1); }
                if (c < 2) mc_replay_store_ahead(st, c, s, k % 97 == 96 ? -1 : f + 1); }
            pthread_rwlock_unlock(&gen); usleep(400); } }
    return NULL; }
int main(int n, char **v) { char dir[] = "/tmp/hm-ahead-XXXXXX"; mkdtemp(dir); st = mc_replay_store_open2(dir, 4, 60, 8 << 20, 0);
    mc_replay_store_set_limit(st, 60LL << 20); mc_replay_debug_slow_reads(5, 50);
    pthread_t t[4]; pthread_create(&t[0], NULL, writer, NULL); for (long i = 0; i < 3; i++) pthread_create(&t[i + 1], NULL, deck, (void *)i);
    sleep(n > 1 ? atoi(v[1]) : 12); atomic_store(&stop, 1); for (int i = 0; i < 4; i++) pthread_join(t[i], NULL);
    mc_replay_store_flush(st); long long b = mc_replay_store_bytes(st); mc_replay_store_stats q; mc_replay_store_get_stats(st, &q); mc_replay_store_close(st, 1);
    int left = access(dir, F_OK) == 0; printf("%s reads %d bad %d bytes kept %lld dropped %lld write errors %lld folder left %d\n", !bad && reads > 1000 && b <= (80LL << 20) && !left && !q.write_errors ? "PASS" : "FAIL", reads, bad, b, (long long)q.dropped_packets, (long long)q.write_errors, left); return bad || left; }
