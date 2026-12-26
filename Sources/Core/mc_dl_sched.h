/* DeckLink scheduled playback bookkeeping and device matching (eng/core).
   Pure C, no SDK: mc_decklink.cpp drives it, tests/dlsched checks it without hardware.

   Scheduled mode (option `decklinkScheduledOutput`): the card's clock pulls frames. A small pool of card
   frames ("slots") is used; `latest` is the newest converted picture. Whenever the card holds fewer than
   `preroll` frames, the latest picture is scheduled at the next frame time — the same slot again when no new
   picture came (underrun: the last frame repeats instead of the card going black). A slot is reused only
   when the card has completed every scheduling of it (refs == 0) and it is not the latest picture. */
#ifndef MC_DL_SCHED_H
#define MC_DL_SCHED_H

#include <stdint.h>
#include <string.h>

#define MC_DL_SCHED_MAX_SLOTS 8

enum { MC_DL_DONE_COMPLETED = 0, MC_DL_DONE_LATE = 1, MC_DL_DONE_DROPPED = 2, MC_DL_DONE_FLUSHED = 3 };

typedef struct {
    int nslots;
    int refs[MC_DL_SCHED_MAX_SLOTS];   /* schedulings of the slot the card has not completed yet */
    int latest;                        /* slot holding the newest picture, -1 = none yet */
    int fresh;                         /* latest not scheduled yet */
    int preroll;                       /* frames kept queued on the card */
    int64_t next;                      /* frame index of the next scheduling (display time = next * duration) */
    int started;                       /* StartScheduledPlayback was called */
    int64_t scheduled, repeated, late, dropped, flushed, skipped, resyncs;
} mc_dl_sched;

static inline void mc_dl_sched_init(mc_dl_sched *s, int nslots, int preroll) {
    memset(s, 0, sizeof(*s));
    s->nslots = nslots < 2 ? 2 : (nslots > MC_DL_SCHED_MAX_SLOTS ? MC_DL_SCHED_MAX_SLOTS : nslots);
    s->preroll = preroll < 1 ? 1 : preroll;
    if (s->preroll > s->nslots - 2) s->preroll = s->nslots - 2 > 0 ? s->nslots - 2 : 1;
    s->latest = -1;
}

/* A slot a new picture may be written into, or -1 (all busy: the picture is skipped). */
static inline int mc_dl_sched_free_slot(mc_dl_sched *s) {
    for (int i = 0; i < s->nslots; i++)
        if (s->refs[i] == 0 && i != s->latest) return i;
    s->skipped++;
    return -1;
}

static inline void mc_dl_sched_set_latest(mc_dl_sched *s, int slot) {
    if (slot < 0 || slot >= s->nslots) return;
    s->latest = slot;
    s->fresh = 1;
}

/* Call while it returns 1: schedule *slot at frame index *index. buffered = frames the card holds now
   (counting the ones scheduled in this loop). */
static inline int mc_dl_sched_next(mc_dl_sched *s, int buffered, int *slot, int64_t *index) {
    if (s->latest < 0 || buffered >= s->preroll) return 0;
    *slot = s->latest;
    *index = s->next++;
    s->refs[s->latest]++;
    s->scheduled++;
    if (!s->fresh) s->repeated++;
    s->fresh = 0;
    return 1;
}

/* The scheduling of *slot at *index was refused by the card: undo it. */
static inline void mc_dl_sched_unschedule(mc_dl_sched *s, int slot) {
    if (slot < 0 || slot >= s->nslots) return;
    if (s->refs[slot] > 0) s->refs[slot]--;
    s->next--;
    s->scheduled--;
}

static inline int mc_dl_sched_should_start(const mc_dl_sched *s) { return !s->started && s->next >= s->preroll; }

static inline void mc_dl_sched_completed(mc_dl_sched *s, int slot, int result) {
    if (slot >= 0 && slot < s->nslots && s->refs[slot] > 0) s->refs[slot]--;
    if (result == MC_DL_DONE_LATE) s->late++;
    else if (result == MC_DL_DONE_DROPPED) s->dropped++;
    else if (result == MC_DL_DONE_FLUSHED) s->flushed++;
}

/* The card's playback position is `stream_frame` (frame index now on air). Frames scheduled at or before it
   would be shown late or dropped: move the schedule ahead of it. Returns 1 when it moved. */
static inline int mc_dl_sched_resync(mc_dl_sched *s, int64_t stream_frame) {
    if (!s->started || s->next > stream_frame + 1) return 0;
    s->next = stream_frame + 2;
    s->resyncs++;
    return 1;
}

/* Where the device a project was saved with is now (0-based), among `n` devices with these names and ids (0 = the card has none).
   Its id decides (two cards of one model have the same name), else its name; several left: the one at `index`.
   -1 = not present, or not certain which one: never another connector. */
static inline int mc_dl_pick(const char *const *names, const int64_t *ids, int n, const char *name, int64_t id, int index) {
    int by_id = 0;
    for (int i = 0; id && i < n; i++) by_id += ids[i] == id;
    for (int strict = 0; strict < 2; strict++) {     /* parts of one card may share an id: then the name too */
        int hits = 0, at = -1;
        for (int i = 0; i < n; i++) {
            int same = name && name[0] && names[i] && strcmp(names[i], name) == 0;
            int hit = by_id ? ids[i] == id && (!strict || same) : same && (!id || !ids[i]);
            if (hit && (hits++ == 0 || i == index)) at = i;
        }
        if (hits == 1) return at;
        if (hits > 1 && strict) return at == index ? at : -1;
    }
    return -1;
}

#endif
