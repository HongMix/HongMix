/* See mc_movie.h. Layout while it works:
 *   ftyp | moov (no samples) | moof mdat | moof mdat | … | free[ moov (the index) ]      still the fragmented file, players skip "free"
 * and after the 16-byte write over the first moov's header:
 *   ftyp | mdat ………………………………………………………………………… (up to the end of free's own header) | moov (the index)  */
#include "mc_movie.h"
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define T4(a, b, c, d) ((uint32_t)(a) << 24 | (uint32_t)(b) << 16 | (uint32_t)(c) << 8 | (uint32_t)(d))
#define MAX_TRACKS 32
#define MAX_HEAD   (64 << 20)        /* a moov or moof larger than this is not one of ours */
#define MAX_COUNT  0x7fffffff
enum { E_IO = -1, E_FORM = -2, E_MEM = -3, E_STOP = -4, E_SPACE = -5 };

static int64_t (*_Atomic g_write)(int, const void *, int64_t, int64_t);
static _Atomic int g_read_us;
void mc_movie_debug(int64_t (*w)(int, const void *, int64_t, int64_t), int read_us) { atomic_store(&g_write, w); atomic_store(&g_read_us, read_us); }

static int64_t now_us(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return (int64_t)t.tv_sec * 1000000 + t.tv_nsec / 1000; }
static uint32_t r32(const uint8_t *p) { return T4(p[0], p[1], p[2], p[3]); }
static uint64_t r64(const uint8_t *p) { return (uint64_t)r32(p) << 32 | r32(p + 4); }
static void p32(uint8_t *p, uint32_t v) { p[0] = (uint8_t)(v >> 24); p[1] = (uint8_t)(v >> 16); p[2] = (uint8_t)(v >> 8); p[3] = (uint8_t)v; }
static void p64(uint8_t *p, uint64_t v) { p32(p, (uint32_t)(v >> 32)); p32(p + 4, (uint32_t)v); }

/* ---- number lists, 1–10 bytes a number, in pages that go back to the system at once ---- */
#define PAGE 65536
typedef struct page { struct page *next; uint32_t n; uint8_t d[]; } page;
typedef struct { page *first, *last; int64_t *total; } list;
typedef struct { const page *p; uint32_t at; } iter;

static int put(list *l, uint64_t v) {
    uint8_t b[10]; uint32_t n = 0;
    do { b[n] = (uint8_t)(v & 127) | (v > 127 ? 128 : 0); v >>= 7; n++; } while (v);
    if (!l->last || l->last->n + n > PAGE - sizeof(page)) {
        page *p = (page *)mmap(NULL, PAGE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
        if (p == MAP_FAILED) return E_MEM;
        if (l->last) l->last->next = p; else l->first = p;
        l->last = p;
        if (l->total) *l->total += PAGE;
    }
    memcpy(l->last->d + l->last->n, b, n);
    l->last->n += n;
    return 0;
}
static uint64_t get(iter *i) {       /* only what put() wrote, as often as it was called */
    uint64_t v = 0; int s = 0;
    for (;;) {
        while (i->p && i->at >= i->p->n) { i->p = i->p->next; i->at = 0; }
        if (!i->p) return v;
        uint8_t c = i->p->d[i->at++];
        v |= (uint64_t)(c & 127) << s; s += 7;
        if (!(c & 128) || s > 63) return v;
    }
}
static void drop(list *l) { for (page *p = l->first, *n; p; p = n) { n = p->next; munmap(p, PAGE); } l->first = l->last = NULL; }

/* a list of (how often, value) */
typedef struct { list l; uint32_t entries; uint64_t value; int64_t count; } runs;
static int run_flush(runs *r) {
    if (!r->count) return 0;
    if (put(&r->l, (uint64_t)r->count) || put(&r->l, r->value)) return E_MEM;
    r->entries++; r->count = 0;
    return 0;
}
static int run_add(runs *r, uint64_t v, int64_t n) {
    if (r->count && r->value != v && run_flush(r)) return E_MEM;
    r->value = v; r->count += n;
    return 0;
}

typedef struct {
    uint32_t id, timescale, kind, codec, frame_bytes;                /* kind: 'vide' / 'soun'; frame_bytes > 0: PCM */
    const uint8_t *trak; uint32_t trak_n;
    uint32_t d_dur, d_size, d_flags;                                 /* trex */
    runs stts, ctts; list sizes, keys, chunks;
    int64_t samples, n_keys, n_chunks, bytes;
    uint32_t size0; int size_same, any_cts, neg_cts; int32_t last_cts;
    uint64_t end; uint32_t last_dur; int begun;                      /* decode time after the last sample */
    uint64_t shown;                                                  /* when the last picture or sound to be shown ends */
    uint64_t chunk_off, chunk_end; int64_t chunk_count;
    uint64_t start;                                                  /* the track begins this much later than the movie */
} track;

typedef struct {
    int fd; int64_t size; const _Atomic int *stop;
    uint8_t *win; int64_t win_off, win_n, win_cap;                   /* what was read last */
    uint8_t *moov; uint32_t moov_n; int64_t moov_off;
    track t[MAX_TRACKS]; int n_t;
    int64_t pages, mdat_bytes; mc_movie_info *info; const char *why;
    int64_t zero;                                                    /* bytes of silence put before the index: pauses in PCM point there */
    int tc_vid, tc_drop, tc_mov; uint32_t tc_id, tc_n, tc_run, tc_num, tc_den;      /* the timecode track: tc_n numbers after `zero`, 0 = none */
    int64_t tc_first, tc_frames, tc_day;
} movie;
#define ZERO 65536

static int bad(movie *m, const char *why) { if (!m->why) m->why = why; return E_FORM; }

/* `n` bytes of the file at `off`; NULL = not there. Valid until the next call. */
static const uint8_t *at(movie *m, int64_t off, int64_t n) {
    if (off < 0 || n < 0 || off > m->size || n > m->size - off) return NULL;
    if (off >= m->win_off && off + n <= m->win_off + m->win_n) return m->win + (off - m->win_off);
    int64_t want = n > 8192 ? n : 8192;
    if (want > m->size - off) want = m->size - off;
    if (want > m->win_cap) {
        uint8_t *p = (uint8_t *)realloc(m->win, (size_t)want);
        if (!p) return NULL;
        m->win = p; m->win_cap = want;
    }
    int us = atomic_load(&g_read_us);
    if (us > 0) usleep((useconds_t)us);
    m->win_n = 0; m->win_off = off;
    while (m->win_n < want) {
        ssize_t r = pread(m->fd, m->win + m->win_n, (size_t)(want - m->win_n), off + m->win_n);
        if (r < 0 && errno == EINTR) continue;
        if (r <= 0) break;
        m->win_n += r;
    }
    return m->win_n >= n ? m->win : NULL;
}

/* Next box inside [*p, e): its type, body and body length. 0 = none left, < 0 = damaged. */
static int box(const uint8_t **p, const uint8_t *e, uint32_t *type, const uint8_t **body, uint32_t *n) {
    if (*p == e) return 0;
    if (e - *p < 8) return E_FORM;
    uint32_t s = r32(*p);
    if (s < 8 || s > (uint64_t)(e - *p)) return E_FORM;
    *type = r32(*p + 4); *body = *p + 8; *n = s - 8; *p += s;
    return 1;
}
static const uint8_t *child(const uint8_t *b, uint32_t n, uint32_t want, uint32_t *len) {
    const uint8_t *p = b, *c; uint32_t t, k;
    while (box(&p, b + n, &t, &c, &k) > 0) if (t == want) { *len = k; return c; }
    return NULL;
}

static int read_track(movie *m, const uint8_t *b, uint32_t n) {
    if (m->n_t >= MAX_TRACKS) return bad(m, "too many tracks");
    track *t = &m->t[m->n_t]; memset(t, 0, sizeof *t);
    uint32_t k, dn, mn, sn; const uint8_t *c, *mdia, *minf, *stbl;
    if (!(c = child(b, n, T4('t','k','h','d'), &k)) || k < 84) return bad(m, "track header");
    t->id = c[0] == 1 ? r32(c + 20) : r32(c + 12);
    if (!(mdia = child(b, n, T4('m','d','i','a'), &dn))) return bad(m, "track without media");
    if (!(c = child(mdia, dn, T4('m','d','h','d'), &k)) || k < 24 || (c[0] == 1 && k < 36)) return bad(m, "media header");
    t->timescale = c[0] == 1 ? r32(c + 20) : r32(c + 12);
    if (!(c = child(mdia, dn, T4('h','d','l','r'), &k)) || k < 12) return bad(m, "media handler");
    t->kind = r32(c + 8);
    if (!(minf = child(mdia, dn, T4('m','i','n','f'), &mn)) || !(stbl = child(minf, mn, T4('s','t','b','l'), &sn))) return bad(m, "track without tables");
    if (!(c = child(stbl, sn, T4('s','t','s','d'), &k)) || k < 24 || r32(c + 4) != 1) return bad(m, "sample description");
    t->codec = r32(c + 12);
    if (!t->timescale || !t->id) return bad(m, "track without a clock");
    if (t->kind == T4('s','o','u','n') && k >= 8 + 36) {             /* PCM: one entry a packet in fragments, one a sample in a movie */
        uint32_t ch = (uint32_t)c[8 + 24] << 8 | c[8 + 25], bits = (uint32_t)c[8 + 26] << 8 | c[8 + 27];
        uint32_t q = t->codec; int ver = c[8 + 16] << 8 | c[8 + 17];
        if (ver == 0 && (q == T4('s','o','w','t') || q == T4('t','w','o','s') || q == T4('i','n','2','4') || q == T4('i','p','c','m') || q == T4('l','p','c','m')) && ch && bits >= 8 && bits % 8 == 0)
            t->frame_bytes = (q == T4('i','n','2','4') ? 3 : bits / 8) * ch;
        else if (q == T4('s','o','w','t') || q == T4('t','w','o','s') || q == T4('l','p','c','m') || q == T4('i','p','c','m') || q == T4('i','n','2','4')) return bad(m, "this kind of PCM");
    }
    for (int i = 0; i < m->n_t; i++) if (m->t[i].id == t->id) return bad(m, "track number twice");
    t->trak = b; t->trak_n = n; t->size_same = 1;
    t->stts.l.total = t->ctts.l.total = t->sizes.total = t->keys.total = t->chunks.total = &m->pages;
    m->n_t++;
    return 0;
}

static int read_moov(movie *m, int64_t off, uint32_t n) {
    const uint8_t *b = at(m, off + 8, n - 8), *p, *c, *q; uint32_t t, k, kk; int r, mvex = 0;
    if (!b) return E_IO;
    if (!(m->moov = (uint8_t *)malloc(n))) return E_MEM;
    memcpy(m->moov, b, n - 8); m->moov_n = n - 8; m->moov_off = off;
    p = m->moov;
    while ((r = box(&p, m->moov + m->moov_n, &t, &c, &k)) > 0) {
        if (t == T4('t','r','a','k') && (r = read_track(m, c, k))) return r;
        if (t == T4('m','v','h','d') && k < (c[0] == 1 ? 112 : 100)) return bad(m, "movie header");
    }
    if (r < 0) return bad(m, "movie header");
    if (!child(m->moov, m->moov_n, T4('m','v','h','d'), &k) || !m->n_t) return bad(m, "movie without tracks");
    p = m->moov;
    while (box(&p, m->moov + m->moov_n, &t, &c, &k) > 0) {
        if (t != T4('m','v','e','x')) continue;
        mvex = 1; q = c;
        const uint8_t *x;
        while (box(&q, c + k, &t, &x, &kk) > 0) {
            if (t != T4('t','r','e','x') || kk < 24) continue;
            for (int i = 0; i < m->n_t; i++)
                if (m->t[i].id == r32(x + 4)) { m->t[i].d_dur = r32(x + 12); m->t[i].d_size = r32(x + 16); m->t[i].d_flags = r32(x + 20); }
        }
    }
    return mvex ? 0 : 1;
}

static int chunk_end(track *t) {
    if (!t->chunk_count) return 0;
    if (put(&t->chunks, t->chunk_off) || put(&t->chunks, (uint64_t)t->chunk_count)) return E_MEM;
    t->n_chunks++; t->chunk_count = 0;
    return 0;
}

static void show_until(track *t) { int64_t s = (int64_t)t->end + t->last_cts; if (s > (int64_t)t->shown) t->shown = (uint64_t)s; }

/* `n` samples of one size and length (n > 1 only for PCM). */
static int add_sample(movie *m, track *t, uint64_t off, uint32_t dur, uint32_t flags, int32_t cts, int64_t n, uint32_t each) {
    uint64_t bytes = (uint64_t)n * each;
    if (t->samples + n > MAX_COUNT) return bad(m, "too many samples");
    if (!t->chunk_count || t->chunk_end != off) {
        if (chunk_end(t)) return E_MEM;
        t->chunk_off = off;
    }
    t->chunk_end = off + bytes; t->chunk_count += n;
    if (!t->samples) t->size0 = each; else if (t->size0 != each) t->size_same = 0;
    if (!t->frame_bytes && put(&t->sizes, each)) return E_MEM;
    if (t->kind == T4('v','i','d','e') && !(flags & 0x10000)) {
        if (put(&t->keys, (uint64_t)t->samples + 1)) return E_MEM;
        t->n_keys++;
    }
    if (cts) t->any_cts = 1;
    if (cts < 0) t->neg_cts = 1;
    if (run_add(&t->stts, dur, n) || run_add(&t->ctts, (uint32_t)cts, n)) return E_MEM;
    t->samples += n; t->bytes += (int64_t)bytes; t->last_dur = dur; t->end += (uint64_t)dur * (uint64_t)n;
    t->last_cts = cts; show_until(t);
    return 0;
}

/* A pause in PCM becomes silence. Left as one long sample, ffmpeg would read the whole track one sample at a time (gigabytes of memory). */
static int add_silence(movie *m, track *t, uint64_t n) {
    uint32_t each = ZERO / t->frame_bytes;
    if (t->frame_bytes > ZERO || n > (uint64_t)t->timescale * 43200 || t->samples + (int64_t)n > MAX_COUNT) return bad(m, "gap in a track");
    if (chunk_end(t)) return E_MEM;
    m->zero = ZERO;
    if (run_add(&t->stts, 1, (int64_t)n)) return E_MEM;
    t->samples += (int64_t)n; t->end += n; show_until(t);
    while (n) {
        uint64_t k = n < each ? n : each;
        if (put(&t->chunks, (uint64_t)m->size + 8) || put(&t->chunks, k)) return E_MEM;
        t->n_chunks++; n -= k;
    }
    return 0;
}

/* The next fragment begins at `when`: the sample before it lasted until then, whatever was guessed for it. */
static int set_time(movie *m, track *t, uint64_t when) {
    if (!t->begun) { t->begun = 1; if (when > (uint64_t)t->timescale * 86400) return bad(m, "begins too late"); t->start = when; return 0; }
    if (when < t->start) return bad(m, "time goes back");
    when -= t->start;                                                /* the track's own clock starts with it */
    if (when == t->end) return 0;
    if (t->frame_bytes) return when > t->end ? add_silence(m, t, when - t->end) : bad(m, "time goes back");
    int64_t d = (int64_t)(when - t->end) + t->last_dur;
    if (!t->samples || d <= 0 || d > INT_MAX) return bad(m, "gap in a track");
    /* take the last sample out of its run and put it back with its real length */
    if (!t->stts.count) return bad(m, "gap in a track");
    t->stts.count--; uint64_t v = t->stts.value;
    if (t->stts.count) { if (run_flush(&t->stts)) return E_MEM; } else t->stts.value = v;
    if (run_add(&t->stts, (uint64_t)d, 1)) return E_MEM;
    t->end = when; t->last_dur = (uint32_t)d; show_until(t);
    return 0;
}

/* One moof; `b` is its body. */
static int read_moof(movie *m, int64_t moof, const uint8_t *b, uint32_t n) {
    const uint8_t *p = b, *c, *q, *x; uint32_t ty, k, kk; int r;
    while ((r = box(&p, b + n, &ty, &c, &k)) > 0) {
        if (ty != T4('t','r','a','f')) continue;
        uint32_t hn; const uint8_t *h = child(c, k, T4('t','f','h','d'), &hn);
        if (!h || hn < 8) return bad(m, "fragment header");
        uint32_t f = r32(h) & 0xffffff, o = 8; track *t = NULL;
        for (int i = 0; i < m->n_t; i++) if (m->t[i].id == r32(h + 4)) t = &m->t[i];
        if (!t) return bad(m, "fragment of an unknown track");
        uint32_t need = 8 + (f & 1 ? 8 : 0) + (f & 2 ? 4 : 0) + (f & 8 ? 4 : 0) + (f & 16 ? 4 : 0) + (f & 32 ? 4 : 0);
        if (hn < need) return bad(m, "fragment header");
        uint64_t base = (uint64_t)moof;
        if (f & 1) { base = r64(h + o); o += 8; } else if (!(f & 0x20000)) return bad(m, "fragment without its place");
        if (f & 2) { if (r32(h + o) != 1) return bad(m, "second sample description"); o += 4; }
        uint32_t dd = t->d_dur, ds = t->d_size, df = t->d_flags;
        if (f & 8) { dd = r32(h + o); o += 4; }
        if (f & 16) { ds = r32(h + o); o += 4; }
        if (f & 32) { df = r32(h + o); o += 4; }
        uint64_t pos = base; int timed = 0;
        q = c;
        while ((r = box(&q, c + k, &ty, &x, &kk)) > 0) {
            if (ty == T4('t','f','d','t')) {
                if (kk < (kk && x[0] == 1 ? 12u : 8u)) return bad(m, "fragment time");
                if ((r = set_time(m, t, x[0] == 1 ? r64(x + 4) : r32(x + 4)))) return r;
                timed = 1;
            }
            if (ty != T4('t','r','u','n')) continue;
            if (!timed) return bad(m, "fragment without its time");
            if (kk < 8) return bad(m, "fragment table");
            uint32_t rf = r32(x) & 0xffffff, cnt = r32(x + 4), a = 8, per = (rf & 0x100 ? 4 : 0) + (rf & 0x200 ? 4 : 0) + (rf & 0x400 ? 4 : 0) + (rf & 0x800 ? 4 : 0);
            uint32_t head = 8 + (rf & 1 ? 4 : 0) + (rf & 4 ? 4 : 0);
            if (kk < head || (per && cnt > (kk - head) / per) || (!per && cnt > 1000000)) return bad(m, "fragment table");
            if (rf & 1) { pos = base + (uint64_t)(int64_t)(int32_t)r32(x + a); a += 4; }
            uint32_t ff = 0; if (rf & 4) { ff = r32(x + a); a += 4; }
            for (uint32_t i = 0; i < cnt; i++) {
                uint32_t dur = dd, size = ds, fl = i == 0 && (rf & 4) ? ff : df; int32_t cts = 0;
                if (rf & 0x100) { dur = r32(x + a); a += 4; }
                if (rf & 0x200) { size = r32(x + a); a += 4; }
                if (rf & 0x400) { fl = r32(x + a); a += 4; }
                if (rf & 0x800) { cts = (int32_t)r32(x + a); a += 4; }
                if (pos < (uint64_t)moof || pos > (uint64_t)m->size || size > (uint64_t)m->size - pos) {
                    return bad(m, "sample outside the file");
                }
                if (!size || dur > INT_MAX) return bad(m, "empty sample");
                if (t->frame_bytes) {
                    if (size % t->frame_bytes) return bad(m, "PCM length");
                    uint32_t k = size / t->frame_bytes;
                    r = add_sample(m, t, pos, 1, fl, 0, k, t->frame_bytes);
                    if (!r && dur > k && i + 1 < cnt) r = add_silence(m, t, dur - k);      /* after the last one the next fragment's time says it */
                    if (!r && dur < k && i + 1 < cnt) r = bad(m, "PCM length");
                } else r = add_sample(m, t, pos, dur, fl, cts, 1, size);
                if (r) return r;
                pos += size;
            }
        }
        if (r < 0) return bad(m, "damaged fragment");
    }
    return r < 0 ? bad(m, "damaged fragment") : 0;
}

/* Reads every header in the file. */
static int scan(movie *m) {
    int64_t o = 0; int r = 0;
    while (o < m->size) {
        if (m->stop && atomic_load(m->stop)) return E_STOP;
        const uint8_t *h = at(m, o, m->size - o < 16 ? 8 : 16);
        if (!h) return m->size - o < 16 ? bad(m, "half a header at the end") : E_IO;
        uint64_t n = r32(h); uint32_t ty = r32(h + 4); int hd = 8;
        if (n == 1 && m->size - o >= 16) { n = r64(h + 8); hd = 16; }
        if (n == 0) n = (uint64_t)(m->size - o);
        int over = n > (uint64_t)(m->size - o);
        if (n < (uint64_t)hd || (over && ty != T4('m','d','a','t'))) return bad(m, "damaged box");
        if (ty == T4('m','o','o','v')) {
            if (m->moov) return bad(m, "second movie header");
            if (n > MAX_HEAD || n < 16 || hd != 8) return bad(m, "movie header");
            if ((r = read_moov(m, o, (uint32_t)n))) return r;
        } else if (ty == T4('m','o','o','f')) {
            if (!m->moov) return bad(m, "fragment before the movie header");
            if (n > MAX_HEAD || hd != 8) return bad(m, "fragment too large");
            if (!(h = at(m, o, (int64_t)n))) return E_IO;
            if ((r = read_moof(m, o, h + 8, (uint32_t)n - 8))) return r;
            m->info->fragments++;
        } else if (ty == T4('m','d','a','t')) {
            if (!m->moov) return 1;                                  /* an ordinary movie: its index comes at the end */
            if (over) return bad(m, "data goes past the end");
            m->mdat_bytes += (int64_t)n - hd;
        } else if (!(ty == T4('f','t','y','p') || ty == T4('f','r','e','e') || ty == T4('w','i','d','e') || ty == T4('s','k','i','p') || ty == T4('m','f','r','a') || ty == T4('s','t','y','p') || ty == T4('s','i','d','x') || ty == T4('u','u','i','d') || ty == T4('p','r','f','t'))) return bad(m, "unknown box");
        o += (int64_t)n;
    }
    if (!m->moov) return bad(m, "no movie header");
    int64_t used = 0, some = 0;
    for (int i = 0; i < m->n_t; i++) {
        track *t = &m->t[i];
        if (chunk_end(t) || run_flush(&t->stts) || run_flush(&t->ctts)) return E_MEM;
        used += t->bytes; some += t->samples; m->info->samples += t->samples;
    }
    if (!some) return bad(m, "nothing recorded");
    if (used != m->mdat_bytes) return bad(m, "data that no track uses");       /* every byte must be accounted for */
    return 0;
}

/* ---- writing the index ---- */
#define OUT_CAP (1 << 20)
typedef struct { movie *m; int64_t start, off; uint32_t n; uint8_t *b; int err; } out;
static int put_at(out *w, const void *p, int64_t n, int64_t off) {
    int64_t (*f)(int, const void *, int64_t, int64_t) = atomic_load(&g_write);
    while (n > 0) {
        int64_t r = f ? f(w->m->fd, p, n, off) : pwrite(w->m->fd, p, (size_t)n, off);
        if (r < 0 && errno == EINTR) continue;
        if (r <= 0) return w->err = errno == ENOSPC ? E_SPACE : E_IO;
        p = (const uint8_t *)p + r; n -= r; off += r;
    }
    return 0;
}
static void out_flush(out *w) {
    if (!w->err && w->n) {
        if (w->m->stop && atomic_load(w->m->stop)) w->err = E_STOP; else put_at(w, w->b, w->n, w->off);
    }
    w->off += w->n; w->n = 0;
}
static void wr(out *w, const void *p, uint32_t n) {
    while (n) {
        if (w->n == OUT_CAP) out_flush(w);
        uint32_t k = OUT_CAP - w->n; if (k > n) k = n;
        memcpy(w->b + w->n, p, k); w->n += k; n -= k; p = (const uint8_t *)p + k;
    }
}
static void w32(out *w, uint32_t v) { uint8_t b[4]; p32(b, v); wr(w, b, 4); }
static void w64(out *w, uint64_t v) { uint8_t b[8]; p64(b, v); wr(w, b, 8); }
static int64_t begin(out *w, uint32_t type) { int64_t s = w->off + w->n; w32(w, 0); w32(w, type); return s; }
static void end(out *w, int64_t s) {
    int64_t n = w->off + w->n - s; uint8_t b[4];
    if (n > 0xffffffffLL) { w->err = E_FORM; return; }
    p32(b, (uint32_t)n);
    for (int i = 0; i < 4; i++)                                       /* the size may lie across what is written already */
        if (s + i >= w->off) w->b[s + i - w->off] = b[i]; else if (!w->err) put_at(w, b + i, 1, s + i);
}
static void copy(out *w, uint32_t type, const uint8_t *b, uint32_t n) { w32(w, n + 8); w32(w, type); wr(w, b, n); }

static uint64_t rescale_up(uint64_t v, uint32_t to, uint32_t from) { return (uint64_t)(((__uint128_t)v * to + from - 1) / from); }

/* tkhd / mdhd / mvhd with its length filled in; `at32` = where the length is in version 0 */
static void header(out *w, uint32_t type, const uint8_t *b, uint32_t n, uint32_t at32, uint64_t dur) {
    int v1 = b[0] == 1; uint32_t from = v1 ? at32 + (type == T4('t','k','h','d') ? 8 : 8) : at32;
    /* version 0: 4 flags, 4 created, 4 changed, …  version 1: the two times and the length have 8 bytes */
    int64_t s = begin(w, type); int big = v1 || dur > 0xfffffffeULL;
    uint8_t f[4] = { (uint8_t)(big ? 1 : 0), b[1], b[2], b[3] }; wr(w, f, 4);
    if (v1) wr(w, b + 4, 16); else if (big) { w64(w, r32(b + 4)); w64(w, r32(b + 8)); } else wr(w, b + 4, 8);
    uint32_t mid = v1 ? 20 : 12;
    wr(w, b + mid, from - mid);
    if (big) w64(w, dur); else w32(w, (uint32_t)dur);
    uint32_t rest = from + (v1 ? 8 : 4);
    if (type == T4('m','v','h','d')) {                                /* ends with the next free track number */
        uint32_t top = 0; for (int i = 0; i < w->m->n_t; i++) if (w->m->t[i].id > top) top = w->m->t[i].id;
        if (w->m->tc_n) top = w->m->tc_id;
        wr(w, b + rest, n - rest - 4); w32(w, top + 1);
    } else wr(w, b + rest, n - rest);
    end(w, s);
}

static void tables(out *w, track *t, const uint8_t *stbl, uint32_t n) {
    int64_t s = begin(w, T4('s','t','b','l')), x; const uint8_t *p = stbl, *c; uint32_t ty, k;
    c = child(stbl, n, T4('s','t','s','d'), &k); copy(w, T4('s','t','s','d'), c, k);
    x = begin(w, T4('s','t','t','s')); w32(w, 0); w32(w, t->stts.entries);
    iter i = { t->stts.l.first, 0 };
    for (uint32_t j = 0; j < t->stts.entries; j++) { uint32_t a = (uint32_t)get(&i); w32(w, a); w32(w, (uint32_t)get(&i)); }
    end(w, x);
    if (t->kind == T4('v','i','d','e') && t->n_keys < t->samples) {
        x = begin(w, T4('s','t','s','s')); w32(w, 0); w32(w, (uint32_t)t->n_keys);
        i = (iter){ t->keys.first, 0 }; for (int64_t j = 0; j < t->n_keys; j++) w32(w, (uint32_t)get(&i));
        end(w, x);
    }
    if (t->any_cts) {
        x = begin(w, T4('c','t','t','s')); w32(w, t->neg_cts ? 1u << 24 : 0); w32(w, t->ctts.entries);
        i = (iter){ t->ctts.l.first, 0 };
        for (uint32_t j = 0; j < t->ctts.entries; j++) { uint32_t a = (uint32_t)get(&i); w32(w, a); w32(w, (uint32_t)get(&i)); }
        end(w, x);
    }
    x = begin(w, T4('s','t','s','c')); w32(w, 0);
    uint32_t groups = 0; uint64_t last = 0;
    i = (iter){ t->chunks.first, 0 }; for (int64_t j = 0; j < t->n_chunks; j++) { get(&i); uint64_t a = get(&i); if (a != last) { groups++; last = a; } }
    w32(w, groups); last = 0;
    i = (iter){ t->chunks.first, 0 }; for (int64_t j = 0; j < t->n_chunks; j++) { get(&i); uint64_t a = get(&i); if (a != last) { w32(w, (uint32_t)j + 1); w32(w, (uint32_t)a); w32(w, 1); last = a; } }
    end(w, x);
    x = begin(w, T4('s','t','s','z')); w32(w, 0); w32(w, t->size_same ? t->size0 : 0); w32(w, (uint32_t)t->samples);
    if (!t->size_same) { i = (iter){ t->sizes.first, 0 }; for (int64_t j = 0; j < t->samples; j++) w32(w, (uint32_t)get(&i)); }
    end(w, x);
    int big = w->m->size + 8 + w->m->zero > 0xffffffffLL;
    x = begin(w, big ? T4('c','o','6','4') : T4('s','t','c','o')); w32(w, 0); w32(w, (uint32_t)t->n_chunks);
    i = (iter){ t->chunks.first, 0 }; for (int64_t j = 0; j < t->n_chunks; j++) { uint64_t a = get(&i); get(&i); if (big) w64(w, a); else w32(w, (uint32_t)a); }
    end(w, x);
    if (t->codec == T4('m','p','4','a') && t->samples) {              /* AAC needs the packet before it, as ffmpeg's own index says */
        x = begin(w, T4('s','g','p','d')); w32(w, 1u << 24); w32(w, T4('r','o','l','l')); w32(w, 2); w32(w, 1); uint8_t d[2] = { 255, 255 }; wr(w, d, 2); end(w, x);
        x = begin(w, T4('s','b','g','p')); w32(w, 0); w32(w, T4('r','o','l','l')); w32(w, 1); w32(w, (uint32_t)t->samples); w32(w, 1); end(w, x);
    }
    while (box(&p, stbl + n, &ty, &c, &k) > 0)
        if (ty != T4('s','t','s','d') && ty != T4('s','t','t','s') && ty != T4('s','t','s','c') && ty != T4('s','t','s','z') && ty != T4('s','t','c','o') && ty != T4('c','o','6','4') &&
            ty != T4('s','t','s','s') && ty != T4('c','t','t','s') && ty != T4('s','g','p','d') && ty != T4('s','b','g','p')) copy(w, ty, c, k);
    end(w, s);
}

/* Edit list: what is in the fragmented header (gap before the first picture or sound, AAC's lead-in), with the real length.
   Returns the track's length in the movie's clock; w NULL = only that. < 0: not one of ours. */
static int64_t edits(movie *m, out *w, track *t, uint32_t scale) {
    uint32_t en, ln = 0; const uint8_t *e = child(t->trak, t->trak_n, T4('e','d','t','s'), &en), *l = e ? child(e, en, T4('e','l','s','t'), &ln) : NULL;
    uint64_t all = 0, dur[10]; int64_t media[10]; uint32_t n = 0;
    if (t->start) { dur[n] = ((uint64_t)t->start * scale + t->timescale / 2) / t->timescale; media[n++] = -1; }
    if (!l) { dur[n] = 0; media[n++] = 0; }
    else {
        uint32_t v = ln >= 8 ? l[0] : 9, cnt = ln >= 8 ? r32(l + 4) : 0, each = v == 1 ? 20 : 12;
        if (v > 1 || !cnt || cnt > 8 || ln < 8 + cnt * each) { bad(m, "edit list"); return -1; }
        for (uint32_t i = 0; i < cnt; i++) {
            const uint8_t *q = l + 8 + i * each;
            dur[n] = v == 1 ? r64(q) : r32(q); media[n] = v == 1 ? (int64_t)r64(q + 8) : (int32_t)r32(q + 4);
            if (r32(q + each - 4) != 0x10000 || media[n] < -1 || (media[n] >= 0 && i + 1 < cnt) || (media[n] < 0 && dur[n] > (uint64_t)scale * 86400)) { bad(m, "edit list"); return -1; }
            n++;
        }
    }
    for (uint32_t i = 0; i < n; i++) {
        if (media[i] >= 0) dur[i] = t->shown > (uint64_t)media[i] ? rescale_up(t->shown - (uint64_t)media[i], scale, t->timescale) : 0;
        all += dur[i];
    }
    if (w && (l || t->start || t->codec == T4('m','p','4','a'))) {      /* without one Apple guesses a lead-in of 2,112 samples */
        int big = all > 0xfffffffeULL; int64_t s = begin(w, T4('e','d','t','s')), x = begin(w, T4('e','l','s','t'));
        w32(w, big ? 1u << 24 : 0); w32(w, n);
        for (uint32_t i = 0; i < n; i++) {
            if (big) { w64(w, dur[i]); w64(w, (uint64_t)media[i]); } else { w32(w, (uint32_t)dur[i]); w32(w, (uint32_t)media[i]); }
            w32(w, 0x10000);
        }
        end(w, x); end(w, s);
    }
    return (int64_t)all;
}

/* ---- time of day ---- */
int64_t mc_movie_timecode_day(int num, int den, int *drop) {
    int64_t fps = num > 0 && den > 0 ? ((int64_t)num + den / 2) / den : 0;
    if (drop) *drop = 0;
    if (fps < 1 || fps > 255) return 0;
    if (fps % 30 == 0 && (int64_t)num * 1001 == fps * 1000 * den) { if (drop) *drop = 1; return fps / 30 * 2589408; }
    return fps * 86400;
}

/* Everything that could speak against a timecode track is looked at here, before a byte is written. */
static void timecode_plan(movie *m, const mc_movie_timecode *tc, uint32_t scale) {
    int64_t day = tc && tc->frame >= 0 ? mc_movie_timecode_day(tc->num, tc->den, &m->tc_drop) : 0, d, n; uint32_t top = 0, k, dn, mn; int v = -1;
    if (!day) return;
    for (int i = 0; i < m->n_t; i++) { if (m->t[i].id > top) top = m->t[i].id; if (v < 0 && m->t[i].kind == T4('v','i','d','e') && m->t[i].samples) v = i; }
    if (v < 0 || top > 0xfffffff0u || m->n_t >= MAX_TRACKS) return;
    const track *t = &m->t[v];
    const uint8_t *mdia = child(t->trak, t->trak_n, T4('m','d','i','a'), &dn), *minf = child(mdia, dn, T4('m','i','n','f'), &mn);
    if (child(t->trak, t->trak_n, T4('t','r','e','f'), &k) || !child(minf, mn, T4('d','i','n','f'), &k)) return;
    if ((d = edits(m, NULL, &m->t[v], scale)) <= 0) return;
    n = (int64_t)(((__int128)d * tc->num + (__int128)tc->den * scale / 2) / ((__int128)tc->den * scale)); if (n < 1) n = 1;      /* as long as the picture */
    m->tc_run = (uint32_t)(INT_MAX / tc->den);                       /* one number holds until the length no longer fits 31 bits: 9.9 h at 59.94 */
    if (n > (int64_t)m->tc_run * 64) return;
    const uint8_t *f = at(m, 0, 12);
    m->tc_mov = f && r32(f + 4) == T4('f','t','y','p') && r32(f + 8) == T4('q','t',' ',' ');
    m->tc_vid = v; m->tc_id = top + 1; m->tc_num = (uint32_t)tc->num; m->tc_den = (uint32_t)tc->den;
    m->tc_first = tc->frame % day; m->tc_day = day; m->tc_frames = n;
    m->tc_n = (uint32_t)((n + m->tc_run - 1) / m->tc_run);
}

/* The same boxes ffmpeg writes for -timecode, in .mov and .mp4. */
static void write_timecode(out *w, uint32_t scale) {
    movie *m = w->m; track *t = &m->t[m->tc_vid]; uint32_t k, dn, mn; const uint8_t *c;
    const uint8_t *mdia = child(t->trak, t->trak_n, T4('m','d','i','a'), &dn), *minf = child(mdia, dn, T4('m','i','n','f'), &mn);
    static const uint32_t matrix[9] = { 0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x40000000 };
    static const uint8_t gmin[12] = { 0, 0x40, 0x80, 0, 0x80, 0, 0x80, 0, 0, 0, 0, 0 }, font[15] = "\x0dLucida Grande", name[16] = "TimeCodeHandler";
    static const uint8_t look[20] = { 0, 0, 0, 0, 0, 12, 0, 0, 0, 0, 0, 0, 0, 0, 255, 255, 255, 255, 255, 255 };
    uint64_t dur = (uint64_t)edits(m, NULL, t, scale), len = (uint64_t)m->tc_frames * m->tc_den; int big = dur > 0xfffffffeULL, long_ = len > 0xfffffffeULL;
    int64_t s = begin(w, T4('t','r','a','k')), x = begin(w, T4('t','k','h','d')), s2, s3, s4;
    w32(w, big ? 1u << 24 | 2 : 2);
    if (big) { w64(w, 0); w64(w, 0); } else w64(w, 0);
    w32(w, m->tc_id); w32(w, 0);
    if (big) w64(w, dur); else w32(w, (uint32_t)dur);
    w64(w, 0); w64(w, 0);
    for (int i = 0; i < 9; i++) w32(w, matrix[i]);
    w64(w, 0); end(w, x);
    s2 = begin(w, T4('m','d','i','a'));
    x = begin(w, T4('m','d','h','d')); w32(w, long_ ? 1u << 24 : 0);
    if (long_) { w64(w, 0); w64(w, 0); } else w64(w, 0);
    w32(w, m->tc_num);
    if (long_) w64(w, len); else w32(w, (uint32_t)len);
    c = child(mdia, dn, T4('m','d','h','d'), &k); wr(w, c + k - 4, 4); end(w, x);            /* language as the picture's */
    x = begin(w, T4('h','d','l','r')); w32(w, 0); w32(w, m->tc_mov ? T4('m','h','l','r') : 0); w32(w, T4('t','m','c','d')); w32(w, 0); w64(w, 0);
    if (m->tc_mov) { wr(w, "\x0f", 1); wr(w, name, 15); } else wr(w, name, 16);
    end(w, x);
    s3 = begin(w, T4('m','i','n','f'));
    if (m->tc_mov) {
        x = begin(w, T4('g','m','h','d')); int64_t y = begin(w, T4('g','m','i','n')); w32(w, 0); wr(w, gmin, 12); end(w, y);
        y = begin(w, T4('t','m','c','d')); int64_t z = begin(w, T4('t','c','m','i')); w32(w, 0); wr(w, look, 20); wr(w, font, 14); end(w, z); end(w, y); end(w, x);
    } else { x = begin(w, T4('n','m','h','d')); w32(w, 0); end(w, x); }
    if ((c = child(minf, mn, T4('h','d','l','r'), &k))) copy(w, T4('h','d','l','r'), c, k);
    c = child(minf, mn, T4('d','i','n','f'), &k); copy(w, T4('d','i','n','f'), c, k);
    s4 = begin(w, T4('s','t','b','l'));
    x = begin(w, T4('s','t','s','d')); w32(w, 0); w32(w, 1);
    { int64_t y = begin(w, T4('t','m','c','d')); uint8_t e[2] = { (uint8_t)((m->tc_num + m->tc_den / 2) / m->tc_den), 0 };
      w32(w, 0); w32(w, 1); w32(w, 0); w32(w, m->tc_drop ? 3 : 2); w32(w, m->tc_num); w32(w, m->tc_den); wr(w, e, 2); end(w, y); }      /* 1 = drop-frame, 2 = begins again at midnight */
    end(w, x);
    uint32_t rest = (uint32_t)(m->tc_frames - (int64_t)(m->tc_n - 1) * m->tc_run);
    x = begin(w, T4('s','t','t','s')); w32(w, 0); w32(w, m->tc_n > 1 ? 2 : 1);
    if (m->tc_n > 1) { w32(w, m->tc_n - 1); w32(w, m->tc_run * m->tc_den); }
    w32(w, 1); w32(w, rest * m->tc_den); end(w, x);
    x = begin(w, T4('s','t','s','c')); w32(w, 0); w32(w, 1); w32(w, 1); w32(w, m->tc_n); w32(w, 1); end(w, x);
    x = begin(w, T4('s','t','s','z')); w32(w, 0); w32(w, 4); w32(w, m->tc_n); end(w, x);
    uint64_t where = (uint64_t)(m->size + 8 + m->zero); int far = where > 0xffffffffULL;
    x = begin(w, far ? T4('c','o','6','4') : T4('s','t','c','o')); w32(w, 0); w32(w, 1); if (far) w64(w, where); else w32(w, (uint32_t)where); end(w, x);
    end(w, s4); end(w, s3); end(w, s2); end(w, s);
}

static void write_track(out *w, track *t, uint32_t scale) {
    int64_t dur = edits(w->m, NULL, t, scale), s = begin(w, T4('t','r','a','k')), s2, s3; const uint8_t *p = t->trak, *q, *z, *c, *d, *g; uint32_t ty, k, t2, k2, t3, k3;
    if (dur < 0) { w->err = E_FORM; return; }
    while (box(&p, t->trak + t->trak_n, &ty, &c, &k) > 0) {
        if (ty == T4('t','k','h','d')) {
            header(w, ty, c, k, 20, (uint64_t)dur); edits(w->m, w, t, scale);
            if (w->m->tc_n && t == &w->m->t[w->m->tc_vid]) { s2 = begin(w, T4('t','r','e','f')); w32(w, 12); w32(w, T4('t','m','c','d')); w32(w, w->m->tc_id); end(w, s2); }
        }
        else if (ty == T4('e','d','t','s')) continue;
        else if (ty == T4('m','d','i','a')) {
            s2 = begin(w, ty); q = c;
            while (box(&q, c + k, &t2, &d, &k2) > 0) {
                if (t2 == T4('m','d','h','d')) header(w, t2, d, k2, 16, t->end);
                else if (t2 == T4('m','i','n','f')) {
                    s3 = begin(w, t2); z = d;
                    while (box(&z, d + k2, &t3, &g, &k3) > 0) if (t3 == T4('s','t','b','l')) tables(w, t, g, k3); else copy(w, t3, g, k3);
                    end(w, s3);
                } else copy(w, t2, d, k2);
            }
            end(w, s2);
        } else copy(w, ty, c, k);
    }
    end(w, s);
}

static int barrier(int fd) {
#ifdef F_BARRIERFSYNC
    if (fcntl(fd, F_BARRIERFSYNC) == 0) return 0;
#endif
    return fsync(fd);
}

static int finish_fd(int fd, const _Atomic int *stop, const mc_movie_timecode *tc, mc_movie_info *info) {
    movie *m = (movie *)calloc(1, sizeof *m); struct stat st; mc_movie_info none; int r, grown = 0; int64_t t0 = now_us();
    if (!info) info = &none;
    memset(info, 0, sizeof *info);
    if (!m) return E_MEM;
    m->fd = fd; m->stop = stop; m->info = info;
    if (fstat(fd, &st) || !S_ISREG(st.st_mode)) { r = E_IO; goto done; }
    m->size = st.st_size;
    r = scan(m);
    info->scan_us = now_us() - t0; info->tracks = m->n_t; info->memory_bytes = m->pages + m->win_cap + OUT_CAP;
    if (r) goto done;
    {   /* room for the index, and some left for what is being recorded */
        int64_t need = 1 << 20; struct statfs fs;
        for (int i = 0; i < m->n_t; i++) { track *t = &m->t[i]; need += (t->size_same ? 0 : t->samples * 4) + t->n_keys * 4 + t->n_chunks * 20 + ((int64_t)t->stts.entries + (t->any_cts ? t->ctts.entries : 0)) * 8 + t->trak_n; }
        if (!fstatfs(fd, &fs) && (int64_t)fs.f_bavail * fs.f_bsize < need * 2) { r = E_SPACE; goto done; }
    }
    out w = { m, m->size, m->size, 0, (uint8_t *)malloc(OUT_CAP), 0 };
    if (!w.b) { r = E_MEM; goto done; }
    grown = 1;
    const uint8_t *c, *p = m->moov; uint32_t ty, k, scale; uint64_t longest = 0;
    c = child(m->moov, m->moov_n, T4('m','v','h','d'), &k); scale = c[0] == 1 ? r32(c + 20) : r32(c + 12);
    if (!scale) { free(w.b); r = bad(m, "movie without a clock"); goto done; }
    for (int i = 0; i < m->n_t; i++) { int64_t d = edits(m, NULL, &m->t[i], scale); if (d < 0) w.err = E_FORM; else if ((uint64_t)d > longest) longest = (uint64_t)d; }
    if (!w.err) timecode_plan(m, tc, scale);
    int64_t f = begin(&w, T4('f','r','e','e'));
    if (m->zero) { static const uint8_t none[4096]; for (int i = 0; i < ZERO / 4096; i++) wr(&w, none, 4096); }
    for (uint32_t i = 0; i < m->tc_n; i++) w32(&w, (uint32_t)((m->tc_first + (int64_t)i * m->tc_run) % m->tc_day));
    int64_t s = begin(&w, T4('m','o','o','v')); int n = 0;
    while (box(&p, m->moov + m->moov_n, &ty, &c, &k) > 0) {
        if (ty == T4('m','v','h','d')) header(&w, ty, c, k, 16, longest);
        else if (ty == T4('t','r','a','k')) { if (m->t[n].samples) write_track(&w, &m->t[n], scale); if (++n == m->n_t && m->tc_n) write_timecode(&w, scale); }
        else if (ty != T4('m','v','e','x')) copy(&w, ty, c, k);
        if (w.err) break;
    }
    end(&w, s); end(&w, f); out_flush(&w);
    info->index_bytes = w.off - m->size;
    if (!w.err && barrier(fd)) w.err = E_IO;
    if (!w.err && stop && atomic_load(stop)) w.err = E_STOP;
    if (!w.err) {                                                    /* the one change: the old header becomes the start of the data */
        uint8_t h[16]; p32(h, 1); p32(h + 4, T4('m','d','a','t')); p64(h + 8, (uint64_t)(m->size + 8 + m->zero + 4 * (int64_t)m->tc_n - m->moov_off));
        uint8_t was[16]; int known = pread(fd, was, 16, m->moov_off) == 16;
        if (put_at(&w, h, 16, m->moov_off) && known) pwrite(fd, was, 16, m->moov_off);
    }
    r = w.err; free(w.b);
done:
    if (r < 0 && grown) ftruncate(fd, m->size);                       /* exactly what it was; if even this fails, a "free" box stays at the end */
    if (r < 0) snprintf(info->why, sizeof info->why, "%s", r == E_IO ? "read or write failed" : r == E_MEM ? "no memory" : r == E_STOP ? "given up at quitting" : r == E_SPACE ? "disk full" : m->why ? m->why : "unknown");
    info->total_us = now_us() - t0;
    for (int i = 0; i < m->n_t; i++) { track *t = &m->t[i]; drop(&t->stts.l); drop(&t->ctts.l); drop(&t->sizes); drop(&t->keys); drop(&t->chunks); }
    free(m->moov); free(m->win); free(m);
    return r;
}

int mc_movie_finish(const char *path, mc_movie_info *info) { return mc_movie_finish_tc(path, NULL, info); }
int mc_movie_finish_tc(const char *path, const mc_movie_timecode *tc, mc_movie_info *info) {
    int fd = open(path, O_RDWR | O_CLOEXEC);
    if (fd < 0) { if (info) { memset(info, 0, sizeof *info); snprintf(info->why, sizeof info->why, "cannot be opened"); } return E_IO; }
    int r = finish_fd(fd, NULL, tc, info);
    if (close(fd) && !r) r = 0;      /* the index was on the disk before the front was changed */
    return r;
}

/* ---- in the background ---- */
typedef struct todo { struct todo *next; int fd; mc_movie_timecode tc; char path[]; } todo;
#define AT_ONCE 2
static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t g_cond = PTHREAD_COND_INITIALIZER;
static todo *g_head, *g_tail;
static int g_busy, g_threads, g_failed;
static _Atomic int g_stop;
static void (*g_log)(const char *, int, const mc_movie_info *);

static void *worker(void *arg) {
    (void)arg;
#ifdef __APPLE__
    pthread_setname_np("output.index");
    pthread_set_qos_class_self_np(QOS_CLASS_UTILITY, 0);
#endif
    pthread_mutex_lock(&g_lock);
    while (g_head) {
        todo *j = g_head; g_head = j->next; if (!g_head) g_tail = NULL;
        g_busy++;
        void (*log)(const char *, int, const mc_movie_info *) = g_log;
        pthread_mutex_unlock(&g_lock);
        mc_movie_info i; int r = finish_fd(j->fd, &g_stop, &j->tc, &i);
        close(j->fd);
        if (log) log(j->path, r, &i);
        free(j);
        pthread_mutex_lock(&g_lock);
        g_busy--; if (r < 0) g_failed++;
        pthread_cond_broadcast(&g_cond);
    }
    g_threads--;
    pthread_cond_broadcast(&g_cond);
    pthread_mutex_unlock(&g_lock);
    return NULL;
}

void mc_movie_finish_later(const char *path) { mc_movie_finish_later_tc(path, NULL); }
void mc_movie_finish_later_tc(const char *path, const mc_movie_timecode *tc) {
    int fd = open(path, O_RDWR | O_CLOEXEC); size_t n = strlen(path) + 1;
    todo *j = fd >= 0 ? (todo *)malloc(sizeof *j + n) : NULL;
    pthread_mutex_lock(&g_lock);
    if (!j) { g_failed++; pthread_mutex_unlock(&g_lock); if (fd >= 0) close(fd); return; }
    j->next = NULL; j->fd = fd; j->tc = tc ? *tc : (mc_movie_timecode){ -1, 0, 0 }; memcpy(j->path, path, n);
    if (g_tail) g_tail->next = j; else g_head = j;
    g_tail = j;
    if (g_threads < AT_ONCE) {
        pthread_t t; pthread_attr_t a; pthread_attr_init(&a); pthread_attr_setdetachstate(&a, PTHREAD_CREATE_DETACHED);
        if (!pthread_create(&t, &a, worker, NULL)) g_threads++;
        pthread_attr_destroy(&a);
    }
    pthread_mutex_unlock(&g_lock);
}

int mc_movie_finish_wait(int ms) {
    struct timespec e; clock_gettime(CLOCK_REALTIME, &e);
    e.tv_sec += ms / 1000; e.tv_nsec += (long)(ms % 1000) * 1000000; if (e.tv_nsec >= 1000000000) { e.tv_sec++; e.tv_nsec -= 1000000000; }
    pthread_mutex_lock(&g_lock);
    while ((g_head || g_busy) && g_threads) if (pthread_cond_timedwait(&g_cond, &g_lock, &e) == ETIMEDOUT) break;
    int left = g_busy; for (todo *j = g_head; j; j = j->next) left++;
    if (left) {                       /* they stop at their next step and put the file back; a stuck disk is not waited for */
        atomic_store(&g_stop, 1);
        clock_gettime(CLOCK_REALTIME, &e); e.tv_nsec += 500000000; if (e.tv_nsec >= 1000000000) { e.tv_sec++; e.tv_nsec -= 1000000000; }
        while (g_busy && pthread_cond_timedwait(&g_cond, &g_lock, &e) != ETIMEDOUT) {}
    }
    pthread_mutex_unlock(&g_lock);
    return left;
}

int mc_movie_finish_pending(int *failed) {
    pthread_mutex_lock(&g_lock);
    int n = g_busy; for (todo *j = g_head; j; j = j->next) n++;
    if (failed) *failed = g_failed;
    pthread_mutex_unlock(&g_lock);
    return n;
}
void mc_movie_finish_log(void (*log)(const char *, int, const mc_movie_info *)) { pthread_mutex_lock(&g_lock); g_log = log; pthread_mutex_unlock(&g_lock); }
