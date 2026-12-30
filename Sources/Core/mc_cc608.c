#include "mc_cc608.h"
#include <stdatomic.h>
#include <stdlib.h>

struct mc_cc608 {
    uint16_t ring[MC_CC608_CAP];
    _Atomic unsigned head;     /* consumer */
    _Atomic unsigned tail;     /* producer */
    _Atomic int dropped;
    _Atomic unsigned mark;     /* producer: everything before it waited when a pause began */
    int erase;                 /* consumer: pairs of k_erase still to go out */
    int64_t credit, step, slot; /* frame slots at 30000/1001 pairs a second */
};

mc_cc608 *mc_cc608_new(int fps_num, int fps_den) {
    if (fps_num <= 0 || fps_den <= 0) return NULL;
    mc_cc608 *c = (mc_cc608 *)calloc(1, sizeof *c);
    if (!c) return NULL;
    atomic_init(&c->head, 0);
    atomic_init(&c->tail, 0);
    atomic_init(&c->dropped, 0);
    /* a slot every frame while fps <= 29.97; above that, 30000/1001 slots a second */
    c->step = 30000LL * fps_den;
    c->slot = 1001LL * fps_num;
    c->credit = c->slot;        /* the first frame has a slot */
    return c;
}

void mc_cc608_free(mc_cc608 *c) { free(c); }

int mc_cc608_push(mc_cc608 *c, const uint16_t *pairs, int n) {
    if (!c || !pairs || n <= 0) return 0;
    unsigned t = atomic_load_explicit(&c->tail, memory_order_relaxed);
    unsigned h = atomic_load_explicit(&c->head, memory_order_acquire);
    if ((unsigned)n > MC_CC608_CAP - (t - h)) {
        atomic_fetch_add_explicit(&c->dropped, 1, memory_order_relaxed);
        return 0;
    }
    for (int i = 0; i < n; i++) c->ring[(t + (unsigned)i) & (MC_CC608_CAP - 1)] = pairs[i];
    atomic_store_explicit(&c->tail, t + (unsigned)n, memory_order_release);
    return n;
}

/* erase displayed, erase waiting text (CC1), each twice as the standard asks, with odd parity */
static const uint16_t k_erase[4] = {0x942C, 0x942C, 0x94AE, 0x94AE};

void mc_cc608_mark(mc_cc608 *c) {
    if (c) atomic_store_explicit(&c->mark, atomic_load_explicit(&c->tail, memory_order_relaxed), memory_order_release);
}

void mc_cc608_skip(mc_cc608 *c) {
    if (!c) return;
    unsigned h = atomic_load_explicit(&c->head, memory_order_relaxed), m = atomic_load_explicit(&c->mark, memory_order_acquire);
    if ((int)(m - h) > 0) atomic_store_explicit(&c->head, m, memory_order_release);
    c->erase = 4;
}

int mc_cc608_pending(mc_cc608 *c) {
    if (!c) return 0;
    return (int)(atomic_load_explicit(&c->tail, memory_order_acquire) - atomic_load_explicit(&c->head, memory_order_acquire));
}

int mc_cc608_dropped(mc_cc608 *c) { return c ? atomic_load_explicit(&c->dropped, memory_order_relaxed) : 0; }

int mc_cc608_next(mc_cc608 *c, uint8_t out[3]) {
    out[0] = 0xFA; out[1] = 0x00; out[2] = 0x00;          /* no slot this frame: cc_valid 0 */
    if (!c) return 0;
    if (c->credit < c->slot) { c->credit += c->step; return 0; }
    c->credit -= c->slot;
    c->credit += c->step;
    if (c->credit > 2 * c->slot) c->credit = 2 * c->slot; /* below 29.97 fps every frame is a slot; don't bank */
    out[0] = 0xFC;                                         /* cc_valid 1, field 1 (NTSC_CC_FIELD_1) */
    out[1] = 0x80; out[2] = 0x80;                          /* padding (null with odd parity) */
    if (c->erase > 0) {
        uint16_t e = k_erase[4 - c->erase--];
        out[1] = (uint8_t)(e >> 8); out[2] = (uint8_t)(e & 0xFF);
        return 1;
    }
    unsigned h = atomic_load_explicit(&c->head, memory_order_relaxed);
    unsigned t = atomic_load_explicit(&c->tail, memory_order_acquire);
    if (h == t) return 0;
    uint16_t p = c->ring[h & (MC_CC608_CAP - 1)];
    atomic_store_explicit(&c->head, h + 1, memory_order_release);
    out[1] = (uint8_t)(p >> 8); out[2] = (uint8_t)(p & 0xFF);
    return 1;
}
