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

/* Index (0-based) of the device called `name` in a newline-separated list as mc_decklink_list writes it
   ("1: Name\n2: Name\n"). Several with the same name: `prev_index` if it is one of them, else the first.
   -1 = not present. */
static inline int mc_dl_match_device(const char *list, const char *name, int prev_index) {
    if (!list || !name || !name[0]) return -1;
    int idx = 0, first = -1;
    const char *p = list;
    size_t nlen = strlen(name);
    while (*p) {
        const char *eol = strchr(p, '\n');
        size_t len = eol ? (size_t)(eol - p) : strlen(p);
        const char *n = p;
        const char *colon = (const char *)memchr(p, ':', len);
        if (colon && colon + 1 < p + len && colon[1] == ' ') n = colon + 2;   /* skip "N: " */
        size_t l = len - (size_t)(n - p);
        if (l == nlen && memcmp(n, name, nlen) == 0) {
            if (idx == prev_index) return idx;
            if (first < 0) first = idx;
        }
        idx++;
        if (!eol) break;
        p = eol + 1;
    }
    return first;
}

#endif
