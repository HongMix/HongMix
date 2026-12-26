// DeckLink scheduled playback bookkeeping + hotplug device matching (mc_dl_sched.h), no hardware.
#include "mc_dl_sched.h"
#include <stdio.h>

static int failed = 0;
#define CHECK(c, ...) do { if (!(c)) { failed++; printf("FAIL %s:%d: ", __FILE__, __LINE__); printf(__VA_ARGS__); printf("\n"); } } while (0)

/* A fake card: holds scheduled (slot, index) in order, shows one per tick, reports completions. */
typedef struct { int slot[64]; int64_t idx[64]; int n; int64_t on_air; } card;
static void card_schedule(card *c, int slot, int64_t idx) { c->slot[c->n] = slot; c->idx[c->n] = idx; c->n++; }
static int card_tick(card *c, mc_dl_sched *s) {   // shows the head frame; returns its slot (-1 = nothing queued)
    if (c->n == 0) { c->on_air++; return -1; }
    int slot = c->slot[0];
    int result = c->idx[0] < c->on_air ? MC_DL_DONE_LATE : MC_DL_DONE_COMPLETED;
    mc_dl_sched_completed(s, slot, result);
    for (int i = 1; i < c->n; i++) { c->slot[i - 1] = c->slot[i]; c->idx[i - 1] = c->idx[i]; }
    c->n--;
    c->on_air++;
    return slot;
}
static void pump(mc_dl_sched *s, card *c) {
    int slot; int64_t idx;
    while (mc_dl_sched_next(s, c->n, &slot, &idx)) card_schedule(c, slot, idx);
    if (mc_dl_sched_should_start(s)) s->started = 1;
}
static int new_picture(mc_dl_sched *s) {
    int slot = mc_dl_sched_free_slot(s);
    if (slot >= 0) mc_dl_sched_set_latest(s, slot);
    return slot;
}

int main(void) {
    mc_dl_sched s;
    card c = {0};

    // init clamps: preroll leaves room for the latest picture and one being written
    mc_dl_sched_init(&s, 6, 3);
    CHECK(s.nslots == 6 && s.preroll == 3 && s.latest == -1, "init");
    mc_dl_sched_init(&s, 3, 5);
    CHECK(s.preroll == 1, "preroll clamped to nslots-2 (got %d)", s.preroll);
    mc_dl_sched_init(&s, 99, 3);
    CHECK(s.nslots == MC_DL_SCHED_MAX_SLOTS, "nslots clamped");

    // nothing to schedule before the first picture
    mc_dl_sched_init(&s, 6, 3);
    int slot; int64_t idx;
    CHECK(!mc_dl_sched_next(&s, 0, &slot, &idx), "no picture: nothing scheduled");
    CHECK(!mc_dl_sched_should_start(&s), "no start before preroll");

    // first picture: preroll fills with it (1 fresh + 2 repeats), then playback starts
    int p0 = new_picture(&s);
    pump(&s, &c);
    CHECK(c.n == 3 && c.idx[0] == 0 && c.idx[1] == 1 && c.idx[2] == 2, "preroll schedules indices 0,1,2");
    CHECK(s.started, "started after preroll");
    CHECK(s.refs[p0] == 3 && s.repeated == 2, "same slot queued 3x, 2 repeats (refs %d rep %lld)", s.refs[p0], (long long)s.repeated);

    // steady state: one picture per tick, the card always holds `preroll`, indices consecutive
    int64_t expect = 3;
    for (int t = 0; t < 600; t++) {
        card_tick(&c, &s);
        int p = new_picture(&s);
        CHECK(p >= 0, "free slot in steady state (t=%d)", t);
        int before = c.n;
        pump(&s, &c);
        CHECK(c.n == 3, "card holds preroll (t=%d n=%d)", t, c.n);
        CHECK(c.n - before == 1 && c.idx[c.n - 1] == expect, "next index %lld (t=%d)", (long long)expect, t);
        expect++;
    }
    CHECK(s.repeated == 2, "no repeats while pictures keep up (%lld)", (long long)s.repeated);
    CHECK(s.late == 0 && s.skipped == 0, "no late/skipped in steady state");

    // underrun: render stalls 10 ticks -> the last picture repeats, the card never runs dry
    for (int t = 0; t < 10; t++) {
        card_tick(&c, &s);
        pump(&s, &c);
        CHECK(c.n == 3, "underrun refilled with the last frame (t=%d)", t);
    }
    CHECK(s.repeated == 12, "10 repeats during the stall (%lld)", (long long)s.repeated);

    // slots: never write into a slot the card still holds or the latest
    int f = mc_dl_sched_free_slot(&s);
    CHECK(f >= 0 && s.refs[f] == 0 && f != s.latest, "free slot is idle");

    // burst: many pictures between ticks -> newest wins, all slots stay consistent, none skipped (1 queued slot)
    for (int k = 0; k < 20; k++) CHECK(new_picture(&s) >= 0, "burst picture %d gets a slot", k);
    card_tick(&c, &s);
    pump(&s, &c);
    CHECK(c.slot[c.n - 1] == s.latest, "burst: newest picture scheduled");

    // all slots busy -> picture skipped and counted
    mc_dl_sched t2; mc_dl_sched_init(&t2, 2, 3);
    t2.refs[0] = 1; t2.latest = 1;
    CHECK(mc_dl_sched_free_slot(&t2) == -1 && t2.skipped == 1, "all busy: skipped");

    // refused scheduling is undone
    mc_dl_sched u; mc_dl_sched_init(&u, 6, 3);
    mc_dl_sched_set_latest(&u, 2);
    CHECK(mc_dl_sched_next(&u, 0, &slot, &idx) && idx == 0, "first schedule");
    mc_dl_sched_unschedule(&u, slot);
    CHECK(u.refs[2] == 0 && u.next == 0 && u.scheduled == 0, "unschedule restores state");

    // resync: card ran past the schedule (e.g. after a long stall) -> next moves ahead of it
    mc_dl_sched r; mc_dl_sched_init(&r, 6, 3);
    CHECK(!mc_dl_sched_resync(&r, 100), "no resync before start");
    r.started = 1; r.next = 50;
    CHECK(mc_dl_sched_resync(&r, 100) && r.next == 102 && r.resyncs == 1, "resync moves to stream+2 (%lld)", (long long)r.next);
    CHECK(!mc_dl_sched_resync(&r, 100), "ahead already: no resync");
    r.next = 101;
    CHECK(mc_dl_sched_resync(&r, 100), "next == stream+1 is too close: resync");

    // completions: results counted, refs never negative
    mc_dl_sched q; mc_dl_sched_init(&q, 6, 3);
    mc_dl_sched_completed(&q, 0, MC_DL_DONE_LATE);
    mc_dl_sched_completed(&q, 1, MC_DL_DONE_DROPPED);
    mc_dl_sched_completed(&q, -1, MC_DL_DONE_FLUSHED);
    mc_dl_sched_completed(&q, 77, MC_DL_DONE_COMPLETED);
    CHECK(q.refs[0] == 0 && q.refs[1] == 0 && q.late == 1 && q.dropped == 1 && q.flushed == 1, "completion counting");

    // where a saved device is now
    const char *duo[] = {"Mini Monitor 4K", "Duo (1)", "Duo (2)", "Duo (1)"};
    const int64_t none[4] = {0}, ids[] = {11, 21, 22, 31}, shared[] = {11, 21, 21, 31};
    CHECK(mc_dl_pick(duo, none, 4, "Mini Monitor 4K", 0, 0) == 0, "same place");
    CHECK(mc_dl_pick(duo, none, 4, "Duo (2)", 0, 7) == 2, "by name, place moved");
    CHECK(mc_dl_pick(duo, none, 4, "Duo (1)", 0, 3) == 3, "two of one name, no ids: the one at its place");
    CHECK(mc_dl_pick(duo, none, 4, "Duo (1)", 0, 0) == -1, "two of one name, neither at its place: not certain, none");
    CHECK(mc_dl_pick(duo, none, 4, "Duo", 0, 1) == -1, "the start of a name is not a match");
    CHECK(mc_dl_pick(duo, none, 4, "UltraStudio", 0, 0) == -1, "absent: never the one at its place");
    CHECK(mc_dl_pick(duo, none, 0, "X", 0, 0) == -1 && mc_dl_pick(duo, none, 4, "", 0, 0) == -1, "no devices, no name");
    CHECK(mc_dl_pick(duo, ids, 4, "Duo (1)", 31, 1) == 3, "two of one name: the id decides, not the place");
    CHECK(mc_dl_pick(duo, ids, 3, "Duo (1)", 31, 1) == -1, "its card is missing: not the other card of that model");
    CHECK(mc_dl_pick(duo, ids, 4, "Renamed", 22, 0) == 2, "renamed in Desktop Video: the id finds it");
    CHECK(mc_dl_pick(duo, ids, 4, "Duo (2)", 0, 0) == 2, "saved without an id: by name");
    CHECK(mc_dl_pick(duo, none, 4, "Duo (2)", 22, 0) == 2, "saved with an id, the driver gives none now: by name");
    CHECK(mc_dl_pick(duo, shared, 4, "Duo (2)", 21, 1) == 2, "one id for both parts of a card: the name decides");

    if (failed) { printf("%d check(s) failed\n", failed); return 1; }
    printf("dlsched: all checks passed\n");
    return 0;
}
