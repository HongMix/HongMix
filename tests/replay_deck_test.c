/* 3.0.2: footage a playing deck still needs is not deleted under it (mc_replay_store_protect_deck), up to one cap shared with
   files not deleted yet; a short volume puts the recordings first. Files of any length, also ones another version left. */
#include "mc_core.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
static int fails;
#define CHECK(c, ...) do { int c_ = !!(c); printf("%s ", c_ ? "ok  " : "FAIL"); printf(__VA_ARGS__); putchar('\n'); fails += !c_; } while (0)
enum { SIZE = 1000, SEG = 10 };
static int64_t head;
static void put(mc_replay_store *st, int64_t n) {
    uint8_t b[SIZE];
    for (int64_t to = head + n; head < to; head++) { memset(b, (int)(head & 255), SIZE); mc_replay_store_write(st, 0, head, b, SIZE); }
    mc_replay_store_flush(st);
}
static long long first(mc_replay_store *st) { return (long long)mc_replay_store_first(st, 0); }
int main(void) {
    char dir[] = "/tmp/replay_deck_XXXXXX", p[200];
    if (!mkdtemp(dir)) return 1;
    for (int k = 0; k < 3; k++) { snprintf(p, sizeof p, "%s/s00_%06d.bin", dir, k * 7); FILE *f = fopen(p, "w"); fputs("one minute of an older version", f); fclose(f); }
    mc_replay_debug_room(100 * SIZE, 50000000000LL);
    mc_replay_store *st = mc_replay_store_open2(dir, 1, SEG, 1 << 20, 1);
    snprintf(p, sizeof p, "%s/s00_%06d.bin", dir, 14);
    CHECK(access(p, F_OK) != 0, "files another version left are gone after opening");
    mc_replay_store_set_limit(st, 50 * SIZE);
    put(st, 100);
    CHECK(first(st) >= 40 && first(st) <= 50, "no deck: plain limit, first %lld", first(st));
    mc_replay_store_protect_deck(st, 60);
    put(st, 80);                                                      // 120 pictures from 60 on: 70 over the limit of 50
    CHECK(first(st) == 60 && mc_replay_store_pressure(st) == 0, "deck at 60, room left: first %lld, pressure %d", first(st), mc_replay_store_pressure(st));
    uint8_t *d = NULL; int64_t got = -1;
    CHECK(mc_replay_store_read(st, 0, 60, &d, &got) == SIZE && got == 60, "its picture can be read (%lld)", (long long)got); free(d);
    put(st, 40);                                                      // 110 over: more than the cap of 100
    CHECK(first(st) == 60 && mc_replay_store_pressure(st) == 1, "cap passed: still kept (first %lld), pressure %d", first(st), mc_replay_store_pressure(st));
    int jumps = 0; long long was = first(st);
    for (int k = 0; k < 100; k++) { mc_replay_store_protect_deck(st, 61 + k); put(st, 1); if (first(st) > 61 + k || first(st) - was > SEG) jumps++; was = first(st); }
    CHECK(jumps == 0, "a deck that keeps up is never overtaken by the deleting (%d times), never more than one file at once", jumps);
    CHECK(mc_replay_store_pressure(st) == 1, "pressure stays while the deck is that far behind (%d)", mc_replay_store_pressure(st));
    mc_replay_store_protect_deck(st, head - 20);
    put(st, 2);
    CHECK(mc_replay_store_pressure(st) == 0 && mc_replay_store_bytes(st) <= 50 * SIZE, "deck moved to the newest: limit holds, pressure %d, %lld bytes", mc_replay_store_pressure(st), (long long)mc_replay_store_bytes(st));
    long long at = first(st);
    mc_replay_store_protect_deck(st, at);
    put(st, 30);
    mc_replay_debug_room(100 * SIZE, 5000000000LL); usleep(1100000); put(st, 2);
    CHECK(mc_replay_store_pressure(st) == 2 && first(st) <= at, "volume under 6 GB: pressure %d, kept (first %lld)", mc_replay_store_pressure(st), first(st));
    mc_replay_debug_room(100 * SIZE, 2000000000LL); usleep(1100000); put(st, 2);
    CHECK(mc_replay_store_pressure(st) == 3 && mc_replay_store_bytes(st) <= 50 * SIZE, "volume under 3 GB: recordings first, pressure %d, %lld bytes", mc_replay_store_pressure(st), (long long)mc_replay_store_bytes(st));
    mc_replay_debug_room(100 * SIZE, 50000000000LL); usleep(1100000);
    mc_replay_store_protect_deck(st, -1); put(st, 60);
    CHECK(mc_replay_store_pressure(st) == 0, "room again, no deck: pressure %d", mc_replay_store_pressure(st));
    mc_replay_store_protect_from(st, head - 30); mc_replay_store_protect_deck(st, -1); put(st, 200);
    CHECK(first(st) <= head - 230 && mc_replay_store_pressure(st) == 0, "Simple Delay's own protection is as before, without a cap (first %lld)", first(st));
    /* Simple Delay on a short volume: what it still has to show stays, nothing new is kept, one hole; then it goes on */
    mc_replay_store_stats a, b; long long f0 = first(st), last0;
    mc_replay_debug_room(100 * SIZE, 2000000000LL); usleep(1100000); put(st, 1);
    last0 = (long long)mc_replay_store_last(st, 0); int64_t need = head - 150;
    mc_replay_store_protect_from(st, need); mc_replay_store_get_stats(st, &a); put(st, 50); mc_replay_store_get_stats(st, &b);
    CHECK((long long)mc_replay_store_last(st, 0) == last0 && b.write_errors - a.write_errors == 50, "under 3 GB: nothing new kept (last %lld), %lld counted", (long long)mc_replay_store_last(st, 0), (long long)(b.write_errors - a.write_errors));
    d = NULL; CHECK(mc_replay_store_read(st, 0, need, &d, &got) == SIZE && got == need, "what the delay still has to show is there (first was %lld, now %lld)", f0, first(st)); free(d);
    mc_replay_debug_room(100 * SIZE, 4000000000LL); usleep(1100000); put(st, 10); mc_replay_store_get_stats(st, &a);
    CHECK(a.write_errors > b.write_errors, "4 GB: still one hole, not on and off");
    mc_replay_debug_room(100 * SIZE, 50000000000LL); usleep(1100000); put(st, 10);
    CHECK((long long)mc_replay_store_last(st, 0) == head - 1, "room again: recording goes on (%lld of %lld)", (long long)mc_replay_store_last(st, 0), (long long)head - 1);
    mc_replay_store_close(st, 1); rmdir(dir);
    printf("%s\n", fails ? "replay_deck: FAILED" : "replay_deck: all checks passed");
    return fails != 0;
}
