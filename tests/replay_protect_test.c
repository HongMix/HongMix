// 3.0.2 Replay Simple Delay: mc_replay_store_protect_from keeps the segments a delay channel still has to show.
// The limit stops at them (the store stays over it), lifting the protection lets the limit delete again, and
// Replay without protection (-1) behaves as before. Safe under ASan/UBSan (scripts/test-sanitizers.sh).
#include "mc_core.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static int failures;
#define CHECK(c, ...) do { if (!(c)) { fprintf(stderr, "FAIL %s:%d: ", __FILE__, __LINE__); fprintf(stderr, __VA_ARGS__); fputc('\n', stderr); failures++; } } while (0)

enum { SIZE = 1000, SEG = 10 };

static void put(mc_replay_store *st, int64_t from, int64_t to) {
    uint8_t buf[SIZE];
    for (int64_t f = from; f < to; f++) {
        memset(buf, (int)(f & 0xff), SIZE);
        CHECK(mc_replay_store_write(st, 0, f, buf, SIZE) == 0, "write %lld", (long long)f);
    }
    mc_replay_store_flush(st);
}

static void settle(void) { usleep(200000); }   // the writer thread enforces the limit

int main(void) {
    char dir[] = "/tmp/replay_protect_XXXXXX";
    if (!mkdtemp(dir)) { perror("mkdtemp"); return 1; }
    mc_replay_store *st = mc_replay_store_open2(dir, 1, SEG, 1 << 20, 1);
    CHECK(st != NULL, "open");
    if (!st) return 1;

    // 1. Replay as before: no protection, the limit keeps the newest ~3 segments
    put(st, 0, 100);
    mc_replay_store_set_limit(st, 3 * SEG * SIZE);
    settle();
    int64_t first = mc_replay_store_first(st, 0);
    CHECK(first >= 60 && first <= 70, "unprotected limit: first %lld (want 60..70)", (long long)first);

    // 2. a delay shows frame 75 now: nothing from 75 on may go, even when the limit wants it
    mc_replay_store_protect_from(st, 75);
    put(st, 100, 160);
    settle();
    first = mc_replay_store_first(st, 0);
    CHECK(first <= 75 && first >= 70, "protected: first %lld (want 70..75: the segment holding 75 kept)", (long long)first);
    CHECK(mc_replay_store_bytes(st) > 3 * SEG * SIZE, "protected: store should be over its limit (%lld bytes)",
          (long long)mc_replay_store_bytes(st));
    uint8_t *d = NULL; int64_t got = -1;
    int n = mc_replay_store_read(st, 0, 75, &d, &got);
    CHECK(n == SIZE && got == 75 && d && d[0] == 75, "frame 75 readable (n %d got %lld)", n, (long long)got);
    free(d);

    // 3. the delay moves on (protect 140): older footage goes, the limit holds again
    mc_replay_store_protect_from(st, 140);
    settle();
    first = mc_replay_store_first(st, 0);
    CHECK(first >= 120 && first <= 140, "moved protection: first %lld (want 120..140)", (long long)first);

    // 4. protection off (Replay mode again): back to the plain limit
    mc_replay_store_protect_from(st, -1);
    put(st, 160, 200);
    settle();
    first = mc_replay_store_first(st, 0);
    CHECK(first >= 160 && first <= 170, "unprotected again: first %lld (want 160..170)", (long long)first);

    // 5. clear resets the protection
    mc_replay_store_protect_from(st, 190);
    mc_replay_store_clear(st);
    put(st, 0, 100);
    mc_replay_store_set_limit(st, 3 * SEG * SIZE);
    settle();
    first = mc_replay_store_first(st, 0);
    CHECK(first >= 60 && first <= 70, "after clear: first %lld (protection must be reset)", (long long)first);

    mc_replay_store_close(st, 1);
    rmdir(dir);
    if (failures) { fprintf(stderr, "%d failure(s)\n", failures); return 1; }
    printf("replay_protect: all checks passed\n");
    return 0;
}
