// Instant replay: frame-indexed packet store on disk + intra-frame decoder.
//
// Each stream (one per recorded camera, one for audio) is written as segment files that cover the same
// frame range for every stream (seg_frames frames each), so the oldest segment can be dropped for all
// streams at once (ring buffer when the disk limit is reached). The index (frame → file offset) is kept
// in memory; video packets are intra-only H.264, so any frame decodes on its own (scrub, slow motion, reverse).
#include "mc_core.h"
#include "mc_util.h"

#include <libavcodec/avcodec.h>
#include <libavutil/imgutils.h>
#include <libswscale/swscale.h>
#include <libavutil/hwcontext.h>
#ifdef __APPLE__
#include <CoreVideo/CoreVideo.h>
#include <CoreMedia/CoreMedia.h>
#include <VideoToolbox/VideoToolbox.h>
#endif
#include <libavutil/opt.h>
#include <errno.h>
#include <stdatomic.h>
#include <fcntl.h>
#include <stdio.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <unistd.h>
#include <dirent.h>

#ifdef __APPLE__
#include <pthread/qos.h>
#endif

/* Threading:
 *  - Producers (render thread: audio streams; encoder threads: video packets) call mc_replay_store_write,
 *    which only memcpys the packet into a bounded byte ring (q_lock) and never touches the disk or waits
 *    for it. When the ring is full the packet is dropped and counted (or, for a store opened with
 *    block_when_full, the caller waits — used for non-real-time stores such as AI clip renders).
 *  - One writer thread per store drains the ring FIFO: open/write/ftruncate/unlink happen only there.
 *    It holds w_lock around each packet; the index (lock) gets the packet's entry only after its bytes
 *    are on disk, so readers never see an entry for data that is not there yet.
 *  - Readers look in the not-yet-written queue first (newest packets), then in the index.
 *  Lock order: w_lock → q_lock, w_lock → lock. q_lock and lock are never held together. */

typedef struct {
    int64_t frame;
    int64_t off;
    int size;
    int seg;
} rp_entry;

typedef struct {
    rp_entry *e;
    int64_t head, count, cap;   // ring of entries (oldest at head)
    int w_fd, w_seg;            // writer side: only touched under w_lock
    int64_t w_off;
    int r_fd, r_seg;            // reader side: lock
} rp_stream;

typedef struct {
    int64_t frame;
    uint64_t start, end;        // absolute ring offsets: data at start % ring_cap; popping frees up to end
    int size;
    int stream;
} rp_pending;

#define RP_DECKS 2
#define RP_AHEAD 32                         /* packets: 0.53 s at 59.94 */
#define RP_AHEAD_BYTES (32LL << 20)         /* and at most this much per deck */
typedef struct { uint8_t *data; int size, stream; int64_t frame; } rp_ahead;
typedef struct { rp_ahead p[RP_AHEAD]; int64_t from, last; int stream, window; } rp_deck;
#define RP_TRASH_THREADS 4                 // one as a rule; the others help when the disk deletes slowly
/* Behind with deleting, the writer waits when the volume has less than this free, or this much waits to be deleted.
   4 recordings of ProRes 422 1080p59.94 write 147 MB/s: 6 GB last 27 s down to the 2 GB at which a recording goes to another disk. */
#define RP_TRASH_ROOM 6000000000LL        // at least; more where the volume fills faster than those 147 MB/s (trash_room)
#define RP_TRASH_MOST 12000000000LL        // two minutes of 4 cameras in ProRes LT (6.1 GB a minute); also with what decks hold back
#define RP_FREE_LAST 3000000000LL          // less free than this: the recordings come first, decks protect nothing any more
typedef struct rp_trash { struct rp_trash *next; int fd[2]; int64_t size; char path[]; } rp_trash;

__attribute__((weak)) _Atomic int64_t mc_replay_reserved;      // memory of all stores: what recordings may hold counts it (mc_output.c)
#define RP_RESERVED(st) ((int64_t)(st)->ring_cap + RP_DECKS * RP_AHEAD_BYTES)

struct mc_replay_store {
    char *dir;
    int n;
    int seg_frames;
    int64_t frame0;             // first frame ever written (-1 = none): segment = (frame - frame0) / seg_frames
    int64_t bytes, limit;
    int low_seg;                // oldest segment still on disk
    int64_t protect_from;       // 3.0.2 Simple Delay (lock): segments holding frames >= this are never deleted (-1 = none)
    int64_t protect_deck;       // 3.0.2 (lock): the same for a deck that plays or is on air, but only while there is room (deck_pressure)
    int64_t free_bytes;         // lock: free space of the volume, asked once a second while a deck is protected (-1 = not asked)
    int64_t free_ns;            // writer
    int64_t last_free, last_gone, writes;       // writer: bytes/s written to this volume by everybody, over about 10 s
    int short_now, short_dropped;       // writer: the volume is short and a Simple Delay holds footage: nothing new is kept
    _Atomic int pressure;       // see mc_replay_store_pressure
    rp_stream *s;
    pthread_mutex_t lock;       // index, bytes, limit, read fds. Mutated only by w_lock holders (+ limit).

    // write queue (q_lock)
    pthread_mutex_t q_lock;
    pthread_cond_t q_work;      // writer: packets queued, limit changed, or stop
    pthread_cond_t q_done;      // a packet left the queue (blocking producers, flush)
    uint8_t *ring;
    uint64_t ring_cap, ring_w, ring_r;
    rp_pending *pq;
    int pq_cap, pq_head, pq_count;
    uint64_t pq_seq;            // sequence number of pq[pq_head]; monotonic, also across clear
    int *pend_n;                // per stream: packets still queued
    int64_t *last_enq;          // per stream: newest frame accepted (-1 = none)
    int block_when_full;
    int stop, enforce;
    int64_t dropped, dropped_bytes, write_errors, written;
    int64_t refused;            // not newer than the stream's newest frame: thrown away
    uint64_t max_queued;

    pthread_mutex_t w_lock;     // writer holds it around each packet's I/O; clear/close take it to exclude it
    pthread_t thread;
    int thread_ok;

    uint64_t epoch;             // lock; +1 per clear: file names start over
    // read-ahead (a_lock, a leaf lock)
    pthread_mutex_t a_lock;
    pthread_cond_t a_work;
    rp_deck ah[RP_DECKS];
    uint64_t a_epoch;
    pthread_t a_thread;
    int a_thread_ok, a_stop;
    // 3.0.2: dropped segments wait here for their own thread (t_lock, a leaf lock): deleting a minute of 4 cameras took
    // 100-270 ms, and with the index locked both decks stood still for that long, once a minute
    pthread_mutex_t t_lock;
    pthread_cond_t t_work, t_done;
    rp_trash *t_head, *t_tail;
    int t_count, t_busy, t_stop, t_threads, t_most;   // files waiting or in work, in work, threads running, most that waited
    pthread_t t_thread[RP_TRASH_THREADS];
    int64_t t_bytes, t_bytes_most;                     // size of the files waiting
    int64_t t_gone;                                    // deleted so far
    int64_t roomy_ns;                                  // writer: the volume had room when last asked
};

/* Test hook: called on the writer thread before each packet's write (simulates a slow disk). */
void (*mc_replay_debug_write_hook)(int stream, int size) = NULL;
/* Test hook: every `n`th read from the disk takes `ms` longer (0 = off). */
static _Atomic int g_test_delete_ms;
void mc_replay_debug_slow_deletes(int ms) { atomic_store(&g_test_delete_ms, ms); }
static _Atomic int g_test_read_ms, g_test_read_every, g_test_read_n;
void mc_replay_debug_slow_reads(int ms, int every) { atomic_store(&g_test_read_every, every > 0 ? every : 1); atomic_store(&g_test_read_ms, ms); }

#define RP_DEFAULT_QUEUE (64LL << 20)
#define RP_QUEUE_PACKETS 16384

static void seg_path(mc_replay_store *st, int stream, int seg, char *buf, size_t n) {
    snprintf(buf, n, "%s/s%02d_%06d.bin", st->dir, stream, seg);
}

static void *writer_main(void *arg);

static void ahead_free(mc_replay_store *st) {
    for (int c = 0; c < RP_DECKS; c++) for (int k = 0; k < RP_AHEAD; k++) { free(st->ah[c].p[k].data); st->ah[c].p[k].data = NULL; }
}

static void store_free(mc_replay_store *st) {
    for (int i = 0; st->s && i < st->n; i++) free(st->s[i].e);
    free(st->s);
    if (st->ring) atomic_fetch_sub(&mc_replay_reserved, RP_RESERVED(st));
    free(st->ring);
    free(st->pq);
    free(st->pend_n);
    free(st->last_enq);
    free(st->dir);
    ahead_free(st);
    pthread_mutex_destroy(&st->a_lock);
    pthread_cond_destroy(&st->a_work);
    pthread_mutex_destroy(&st->t_lock);
    pthread_cond_destroy(&st->t_work);
    pthread_cond_destroy(&st->t_done);
    pthread_mutex_destroy(&st->lock);
    pthread_mutex_destroy(&st->q_lock);
    pthread_mutex_destroy(&st->w_lock);
    pthread_cond_destroy(&st->q_work);
    pthread_cond_destroy(&st->q_done);
    free(st);
}

mc_replay_store *mc_replay_store_open2(const char *dir, int streams, int seg_frames, int64_t queue_bytes,
                                       int block_when_full) {
    if (!dir || streams <= 0) return NULL;
    mkdir(dir, 0755);
    if (queue_bytes <= 0) queue_bytes = RP_DEFAULT_QUEUE;
    if (queue_bytes < (1 << 20)) queue_bytes = 1 << 20;
    mc_replay_store *st = (mc_replay_store *)calloc(1, sizeof(*st));
    pthread_mutex_init(&st->lock, NULL);
    pthread_mutex_init(&st->q_lock, NULL);
    pthread_mutex_init(&st->w_lock, NULL);
    pthread_mutex_init(&st->a_lock, NULL);
    pthread_cond_init(&st->a_work, NULL);
    pthread_mutex_init(&st->t_lock, NULL);
    pthread_cond_init(&st->t_work, NULL);
    pthread_cond_init(&st->t_done, NULL);
    for (int c = 0; c < RP_DECKS; c++) {
        st->ah[c].from = -1; st->ah[c].window = RP_AHEAD;
        for (int k = 0; k < RP_AHEAD; k++) st->ah[c].p[k].frame = -1;
    }
    pthread_cond_init(&st->q_work, NULL);
    pthread_cond_init(&st->q_done, NULL);
    st->dir = strdup(dir);
    st->n = streams;
    st->seg_frames = seg_frames > 0 ? seg_frames : 3600;
    st->protect_from = st->protect_deck = st->free_bytes = st->last_free = -1;
    st->frame0 = -1;
    st->block_when_full = block_when_full;
    st->s = (rp_stream *)calloc((size_t)streams, sizeof(rp_stream));
    // preallocated once: producers never allocate
    st->ring_cap = (uint64_t)queue_bytes;
    st->ring = (uint8_t *)malloc((size_t)st->ring_cap);
    if (st->ring) atomic_fetch_add(&mc_replay_reserved, RP_RESERVED(st));
    st->pq_cap = RP_QUEUE_PACKETS;
    st->pq = (rp_pending *)calloc((size_t)st->pq_cap, sizeof(rp_pending));
    st->pend_n = (int *)calloc((size_t)streams, sizeof(int));
    st->last_enq = (int64_t *)malloc((size_t)streams * sizeof(int64_t));
    if (!st->dir || !st->s || !st->ring || !st->pq || !st->pend_n || !st->last_enq) { store_free(st); return NULL; }
    memset(st->ring, 0, (size_t)st->ring_cap);   // fault the pages in now, not on the render thread's first lap
    for (int i = 0; i < streams; i++) {
        st->s[i].w_fd = st->s[i].r_fd = -1;
        st->s[i].w_seg = st->s[i].r_seg = -1;
        st->last_enq[i] = -1;
    }
    // leftovers from an earlier session in this folder are not indexed → remove them
    DIR *d = opendir(dir);
    if (d) {
        struct dirent *de;
        char p[1100];
        while ((de = readdir(d))) {
            int a = -1, b = -1, len = 0;                      // only names this store writes itself: s00_000000.bin
            if (sscanf(de->d_name, "s%2d_%6d.bin%n", &a, &b, &len) == 2 && len == (int)strlen(de->d_name) && len == 14) {
                snprintf(p, sizeof(p), "%s/%s", dir, de->d_name);
                unlink(p);
            }
        }
        closedir(d);
    }
    if (pthread_create(&st->thread, NULL, writer_main, st) != 0) { store_free(st); return NULL; }
    st->thread_ok = 1;
    return st;
}

static int64_t slow_now(void);

static void trash_one(rp_trash *t) {
    for (int k = 0; k < 2; k++) if (t->fd[k] >= 0) close(t->fd[k]);
    unlink(t->path);
    free(t);
}

static void *trash_main(void *arg) {
    mc_replay_store *st = (mc_replay_store *)arg;
#ifdef __APPLE__
    pthread_setname_np("replay.delete");
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INITIATED, 0);      // as the writer, which waits for it when it falls behind
#endif
    pthread_mutex_lock(&st->t_lock);
    for (;;) {
        while (!st->t_head && !st->t_stop) pthread_cond_wait(&st->t_work, &st->t_lock);
        rp_trash *t = st->t_head;
        if (!t) break;
        st->t_head = t->next;
        if (!st->t_head) st->t_tail = NULL;
        st->t_busy++;
        pthread_mutex_unlock(&st->t_lock);
        int64_t q0 = slow_now();
        int test_ms = atomic_load(&g_test_delete_ms);
        if (test_ms > 0) usleep((useconds_t)test_ms * 1000);
        int64_t size = t->size;
        trash_one(t);
        mc_replay_slow_note(6, q0);
        pthread_mutex_lock(&st->t_lock);
        st->t_bytes -= size;
        st->t_gone += size;
        st->t_busy--;
        st->t_count--;
        pthread_cond_broadcast(&st->t_done);
    }
    pthread_mutex_unlock(&st->t_lock);
    return NULL;
}

/* Deletes `path` soon, on its own thread. */
static void trash_put(mc_replay_store *st, const char *path, int64_t size, int fd0, int fd1) {
    rp_trash *t = (rp_trash *)malloc(sizeof(rp_trash) + strlen(path) + 1);
    if (!t) { if (fd0 >= 0) close(fd0); if (fd1 >= 0) close(fd1); unlink(path); return; }
    t->next = NULL; t->size = size; t->fd[0] = fd0; t->fd[1] = fd1;
    strcpy(t->path, path);
    pthread_mutex_lock(&st->t_lock);
    // more than one dropped segment waits: one thread does not keep up, files are independent of each other
    if (st->t_threads == 0 || (st->t_count >= st->n && st->t_threads < RP_TRASH_THREADS))
        if (pthread_create(&st->t_thread[st->t_threads], NULL, trash_main, st) == 0) st->t_threads++;
    if (st->t_threads > 0) {
        if (st->t_tail) st->t_tail->next = t; else st->t_head = t;
        st->t_tail = t;
        st->t_bytes += size;
        if (st->t_bytes > st->t_bytes_most) st->t_bytes_most = st->t_bytes;
        if (++st->t_count > st->t_most) st->t_most = st->t_count;
        t = NULL;
        pthread_cond_signal(&st->t_work);
    }
    pthread_mutex_unlock(&st->t_lock);
    if (t) trash_one(t);
}

/* Waits until everything put there is gone. Not with `lock` held. */
static void trash_drain(mc_replay_store *st) {
    pthread_mutex_lock(&st->t_lock);
    while (st->t_head || st->t_busy) pthread_cond_wait(&st->t_done, &st->t_lock);
    pthread_mutex_unlock(&st->t_lock);
}

/* Writer thread, no lock held. A disk that deletes more slowly than footage comes in must not cost footage while there is
   room: recording goes on and the buffer is larger than its set size for a while. Only when that grows past RP_TRASH_MOST or
   the volume gets short
   does the writer wait here (its queue takes the packets meanwhile) until at most one dropped segment is left. */
static void trash_keep_up(mc_replay_store *st) {
    pthread_mutex_lock(&st->t_lock);
    while (st->t_count > st->n) {
        int64_t now = (int64_t)clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        int much = st->t_bytes > RP_TRASH_MOST;
        if (!much && st->roomy_ns && now - st->roomy_ns < 500000000) break;
        pthread_mutex_unlock(&st->t_lock);
        struct statvfs v;
        int roomy = !much && statvfs(st->dir, &v) == 0 && (int64_t)v.f_bavail * (int64_t)v.f_frsize > RP_TRASH_ROOM;
        pthread_mutex_lock(&st->t_lock);
        st->roomy_ns = roomy ? now : 0;
        if (roomy) break;
        struct timespec ts;
        clock_gettime(CLOCK_REALTIME, &ts);
        ts.tv_nsec += 100000000;
        if (ts.tv_nsec >= 1000000000) { ts.tv_sec++; ts.tv_nsec -= 1000000000; }
        if (st->t_count > st->n) pthread_cond_timedwait(&st->t_done, &st->t_lock, &ts);
    }
    pthread_mutex_unlock(&st->t_lock);
}

/* Caller holds w_lock and lock. The index forgets it now; the files go on their own thread. */
static void drop_segment_locked(mc_replay_store *st, int seg) {
    char p[1100];
    for (int i = 0; i < st->n; i++) {
        rp_stream *s = &st->s[i];
        int64_t size = 0;
        while (s->count > 0 && s->e[s->head % s->cap].seg <= seg) {
            size += s->e[s->head % s->cap].size;
            st->bytes -= s->e[s->head % s->cap].size;
            s->head++;
            s->count--;
        }
        int r = -1, w = -1;
        if (s->r_seg == seg && s->r_fd >= 0) { r = s->r_fd; s->r_fd = -1; s->r_seg = -1; }
        if (s->w_seg == seg && s->w_fd >= 0) { w = s->w_fd; s->w_fd = -1; }
        seg_path(st, i, seg, p, sizeof(p));
        trash_put(st, p, size, r, w);
    }
    if (st->low_seg <= seg) st->low_seg = seg + 1;
}

/* Oldest segment that is not being written by any stream. -1 = none can be dropped. */
static int droppable_segment_locked(mc_replay_store *st) {
    int newest = -1;
    for (int i = 0; i < st->n; i++) if (st->s[i].w_seg > newest) newest = st->s[i].w_seg;
    return st->low_seg < newest ? st->low_seg : -1;
}

/* 3.0.2 (Simple Delay): the segment holds frames a delay channel has not shown yet. Lock held. */
static int segment_protected_locked(mc_replay_store *st, int seg) {
    return st->protect_from >= 0 && st->frame0 >= 0
        && st->frame0 + (int64_t)(seg + 1) * st->seg_frames > st->protect_from;
}

/* A deck that plays (or stands on air) needs this segment: deleting it would throw the picture on air forward. How long may it
   hold the limit up? 0 = keep it. 1 = the buffer is RP_TRASH_MOST over its size: keep it, but the deck may not fall further
   behind. 2 = the volume is short: keep it, the deck closes up a little faster than it records. 3 = delete it now. Lock held. */
static int64_t g_test_most;          // test: instead of RP_TRASH_MOST (0 = off)
static _Atomic int64_t g_test_free = -1;       // test: free space of the volume (-1 = the real one)
void mc_replay_debug_room(int64_t most, int64_t free_bytes) { g_test_most = most; atomic_store(&g_test_free, free_bytes); }

/* The same 27 s (7 s for the last of it) down to 2 GB when everything on this volume together writes faster than
   4 cameras of ProRes 422. Never less than the fixed sizes: with less than that written nothing changes. */
static int64_t trash_room(const mc_replay_store *st) { int64_t v = 2000000000LL + st->writes * 27; return v > RP_TRASH_ROOM ? v : RP_TRASH_ROOM; }
static int64_t free_last(const mc_replay_store *st) { int64_t v = 2000000000LL + st->writes * 7; return v > RP_FREE_LAST ? v : RP_FREE_LAST; }

static int deck_pressure_locked(mc_replay_store *st) {
    if (st->free_bytes >= 0 && st->free_bytes < free_last(st)) return 3;
    if (st->free_bytes >= 0 && st->free_bytes < trash_room(st)) return 2;
    pthread_mutex_lock(&st->t_lock);
    int64_t waiting = st->t_bytes;
    pthread_mutex_unlock(&st->t_lock);
    return st->bytes - st->limit + waiting > (g_test_most > 0 ? g_test_most : RP_TRASH_MOST) ? 1 : 0;
}

static void enforce_limit_locked(mc_replay_store *st) {
    int p = 0;
    while (st->limit > 0 && st->bytes > st->limit) {
        int seg = droppable_segment_locked(st);
        if (seg < 0 || segment_protected_locked(st, seg)) break;   // over the limit rather than delete what is still to air
        if (st->protect_deck >= 0 && st->frame0 >= 0 && st->frame0 + (int64_t)(seg + 1) * st->seg_frames > st->protect_deck) {
            p = deck_pressure_locked(st);
            int was = atomic_load(&st->pressure);
            if (p < was && was < 3) p = was;        // it stays until the buffer fits again: the speed on air must not go up and down
            if (p < 3) break;
        }
        drop_segment_locked(st, seg);
    }
    atomic_store(&st->pressure, p);
}

/* Writer thread, no lock held. */
static void ask_free(mc_replay_store *st) {
    int64_t now = (int64_t)clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if (st->free_ns && now - st->free_ns < 1000000000) return;
    st->free_ns = now;
    pthread_mutex_lock(&st->lock);
    int want = st->protect_from >= 0 || (st->protect_deck >= 0 && st->limit > 0 && st->bytes > st->limit);
    pthread_mutex_unlock(&st->lock);
    struct statvfs v;
    int64_t pretend = atomic_load(&g_test_free);
    int64_t f = want && pretend >= 0 ? pretend : want && statvfs(st->dir, &v) == 0 ? (int64_t)v.f_bavail * (int64_t)v.f_frsize : -1;
    pthread_mutex_lock(&st->t_lock);
    int64_t gone = st->t_gone;
    pthread_mutex_unlock(&st->t_lock);
    pthread_mutex_lock(&st->lock);
    if (f >= 0 && st->last_free >= 0) {             /* a second ago: what the free space lost, and what was deleted meanwhile */
        int64_t w = st->last_free - f + gone - st->last_gone;
        if (w < 2000000000LL) st->writes += (w - st->writes) / 10;      /* more is something else: a copy, a snapshot */
        if (st->writes < 0) st->writes = 0;
    } else if (f < 0) st->writes = 0;
    st->last_gone = gone;
    st->last_free = f;
    st->free_bytes = f;
    pthread_mutex_unlock(&st->lock);
    st->short_dropped = 0;
    if (f < 0 || f >= trash_room(st)) st->short_now = 0; else if (f < free_last(st)) st->short_now = 1;
}

/* Writer. A short volume (under 3 GB, until there are 6 GB again): the recordings come first. A Simple Delay keeps the footage it
   still has to show, so its picture stays right for the length of the delay; older footage goes, and new footage is not kept
   (counted as a failed write). In one piece: the delay stands still once for that long, not on and off. 1 = do not write. */
static int short_volume(mc_replay_store *st) {
    if (!st->short_now) return 0;
    pthread_mutex_lock(&st->lock);
    int delay = st->protect_from >= 0, seg = st->short_dropped ? -1 : droppable_segment_locked(st);
    if (delay && seg >= 0 && !segment_protected_locked(st, seg)) { drop_segment_locked(st, seg); st->short_dropped = 1; }
    pthread_mutex_unlock(&st->lock);
    return delay;
}

/* ---- QC: which step of Replay was slow ---- */
static const char *const slow_names[] = {"read: lock wait", "read: disk", "read: open", "decode", "write: disk", "write: lock wait",
    "write: delete old", "write: open", "deck: waited to run", "deck: whole tick", "read: queue lock", "write: index grow",
    "clip: handed over late", "clip: converting the picture", "program: tick late", "ahead: disk", "cam 1: recorded"};
#define SLOW_MAX 80000
static struct { int64_t at_ns; int64_t us; int kind; } *slow_ev;
static _Atomic int slow_n, slow_is_on;

static int64_t slow_now(void) {
#ifdef __APPLE__
    return atomic_load_explicit(&slow_is_on, memory_order_relaxed) ? (int64_t)clock_gettime_nsec_np(CLOCK_UPTIME_RAW) : 0;
#else
    return 0;
#endif
}

void mc_replay_slow_on(int on) {
    if (on && !slow_ev) slow_ev = calloc(SLOW_MAX, sizeof(*slow_ev));
    if (on) atomic_store(&slow_n, 0);
    atomic_store(&slow_is_on, on && slow_ev != NULL);
}

void mc_replay_slow_note(int kind, int64_t t0_ns) {
    int64_t now = slow_now();
    if (!now || t0_ns <= 0 || now - t0_ns < (kind == 9 ? 20000000 : 6000000)) return;
    int i = atomic_fetch_add(&slow_n, 1);
    if (i < SLOW_MAX) { slow_ev[i].at_ns = t0_ns; slow_ev[i].us = (now - t0_ns) / 1000; slow_ev[i].kind = kind; }
}

/* QC: when CAM 1's picture came out of its encoder (the last column is its frame number, not a time). */
static void slow_recorded(int64_t frame) {
    int64_t now = slow_now();
    if (!now) return;
    int i = atomic_fetch_add(&slow_n, 1);
    if (i < SLOW_MAX) { slow_ev[i].at_ns = now; slow_ev[i].us = frame; slow_ev[i].kind = 16; }
}

int mc_replay_slow_dump(const char *path) {
    atomic_store(&slow_is_on, 0);
    FILE *f = path ? fopen(path, "w") : NULL;
    if (!f) return -1;
    int n = atomic_load(&slow_n);
    if (n > SLOW_MAX) n = SLOW_MAX;
    for (int i = 0; i < n; i++)
        fprintf(f, "%.6f,%s,%lld\n", (double)slow_ev[i].at_ns / 1e9, slow_names[slow_ev[i].kind], (long long)slow_ev[i].us);
    fclose(f);
    return n;
}

/* Writer thread (w_lock held): writes one queued packet, then publishes its index entry. 0 = ok. */
static int writer_put(mc_replay_store *st, const rp_pending *d) {
    const uint8_t *data = st->ring + d->start % st->ring_cap;
    rp_stream *s = &st->s[d->stream];
    pthread_mutex_lock(&st->lock);
    if (st->frame0 < 0) st->frame0 = d->frame;
    int dup = s->count > 0 && d->frame <= s->e[(s->head + s->count - 1) % s->cap].frame;
    int seg = (int)((d->frame - st->frame0) / st->seg_frames);
    pthread_mutex_unlock(&st->lock);
    if (dup) return 0;                                  // out of order: ignore
    mc_qc_disk(2);
    if (short_volume(st)) return -1;
    int64_t q0 = slow_now();
    if (mc_replay_debug_write_hook) mc_replay_debug_write_hook(d->stream, d->size);
    int ok = 0;
    for (int attempt = 0; attempt < 2 && !ok; attempt++) {
        if (seg < st->low_seg) seg = st->low_seg;       // low_seg only moves under w_lock (held)
        if (s->w_fd < 0 || s->w_seg != seg) {
            if (s->w_fd >= 0) close(s->w_fd);
            char p[1100];
            seg_path(st, d->stream, seg, p, sizeof(p));
            s->w_fd = open(p, O_WRONLY | O_CREAT | O_APPEND, 0600);
            s->w_seg = seg;
            struct stat sb;
            s->w_off = (s->w_fd >= 0 && fstat(s->w_fd, &sb) == 0) ? sb.st_size : 0;
            mc_replay_slow_note(7, q0);
        }
        q0 = slow_now();
        if (s->w_fd >= 0) {
            const uint8_t *p = data;
            int left = d->size;
            while (left > 0) {
                ssize_t w = write(s->w_fd, p, (size_t)left);
                if (w < 0 && errno == EINTR) continue;
                if (w <= 0) break;
                p += w; left -= (int)w;
            }
            mc_replay_slow_note(4, q0);
            if (left == 0) { ok = 1; break; }
            // disk full: give back the partial write
            if (ftruncate(s->w_fd, s->w_off) != 0) { /* best effort */ }
        }
        if (attempt == 1) break;
        // drop the oldest segment (all streams) and try once more; this may close our own fd (reopened above)
        pthread_mutex_lock(&st->lock);
        int old = droppable_segment_locked(st);
        if (old >= 0 && segment_protected_locked(st, old)) old = -1;   // a delay still needs it: the write fails (counted)
        if (old >= 0) drop_segment_locked(st, old);
        pthread_mutex_unlock(&st->lock);
        if (old < 0) break;
        trash_drain(st);                                // the room is needed now
    }
    if (!ok) return -1;
    int64_t off = s->w_off;
    s->w_off += d->size;
    // publish only now that the bytes are in the file
    q0 = slow_now();
    pthread_mutex_lock(&st->lock);
    mc_replay_slow_note(5, q0);
    q0 = slow_now();
    int indexed = 1;
    if (s->count == s->cap) {
        int64_t nc = s->cap ? s->cap * 2 : 1048576;      // almost 5 h: growing copies it under the lock, on air (memory is used only as it fills)
        rp_entry *ne = (rp_entry *)malloc((size_t)nc * sizeof(rp_entry));
        if (ne) {
            for (int64_t i = 0; i < s->count; i++) ne[i] = s->e[(s->head + i) % s->cap];
            free(s->e);
            s->e = ne; s->cap = nc; s->head = 0;
        } else {
            indexed = 0;
        }
    }
    if (indexed) {
        rp_entry *e = &s->e[(s->head + s->count) % s->cap];
        e->frame = d->frame; e->off = off; e->size = d->size; e->seg = seg;
        s->count++;
        st->bytes += d->size;
        mc_replay_slow_note(11, q0);
        enforce_limit_locked(st);
    }
    pthread_mutex_unlock(&st->lock);
    return indexed ? 0 : -1;
}

/* q_lock held: forget every queued packet (the writer is excluded by w_lock, so none is in flight). */
static void discard_queue_locked(mc_replay_store *st) {
    st->pq_seq += (uint64_t)st->pq_count;
    st->pq_count = 0;
    st->pq_head = 0;
    st->ring_r = st->ring_w = 0;
    for (int i = 0; i < st->n; i++) { st->pend_n[i] = 0; st->last_enq[i] = -1; }
    pthread_cond_broadcast(&st->q_done);
}

static void *writer_main(void *arg) {
    mc_replay_store *st = (mc_replay_store *)arg;
#ifdef __APPLE__
    pthread_setname_np("replay.writer");
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INITIATED, 0);
#endif
    for (;;) {
        pthread_mutex_lock(&st->q_lock);
        while (st->pq_count == 0 && !st->enforce && !st->stop) pthread_cond_wait(&st->q_work, &st->q_lock);
        int quit = st->stop && st->pq_count == 0;
        pthread_mutex_unlock(&st->q_lock);
        if (quit) break;

        pthread_mutex_lock(&st->w_lock);
        pthread_mutex_lock(&st->q_lock);
        int have = st->pq_count > 0;
        rp_pending d;
        if (have) d = st->pq[st->pq_head];
        int enforce = st->enforce;
        st->enforce = 0;
        pthread_mutex_unlock(&st->q_lock);
        if (enforce) {
            pthread_mutex_lock(&st->lock);
            enforce_limit_locked(st);
            pthread_mutex_unlock(&st->lock);
        }
        if (have) {
            int err = writer_put(st, &d);
            // clear/close cannot have touched the queue meanwhile (they need w_lock): the head is still d
            pthread_mutex_lock(&st->q_lock);
            st->pq_head = (st->pq_head + 1) % st->pq_cap;
            st->pq_count--;
            st->pq_seq++;
            st->pend_n[d.stream]--;
            st->ring_r = d.end;
            if (st->pq_count == 0) st->ring_r = st->ring_w = 0;   // empty: restart at 0 (no wrap padding)
            if (err) st->write_errors++; else st->written += d.size;
            pthread_cond_broadcast(&st->q_done);
            pthread_mutex_unlock(&st->q_lock);
        }
        pthread_mutex_unlock(&st->w_lock);
        ask_free(st);
        trash_keep_up(st);
    }
    return NULL;
}

/* Real-time safe: one memcpy under q_lock, no I/O, no allocation. */
int mc_replay_store_write(mc_replay_store *st, int stream, int64_t frame, const uint8_t *data, int size) {
    if (!st || stream < 0 || stream >= st->n || !data || size <= 0) return -1;
    int r = -1;
    pthread_mutex_lock(&st->q_lock);
    if (st->stop) goto out;
    if (frame <= st->last_enq[stream]) { st->refused++; r = 0; goto out; }   // out of order: not stored, counted
    for (;;) {
        if (st->stop) goto out;              // sealed/closed while a blocking producer waited
        uint64_t pos = st->ring_w % st->ring_cap;
        uint64_t pad = pos + (uint64_t)size > st->ring_cap ? st->ring_cap - pos : 0;   // keep packets contiguous
        if ((uint64_t)size <= st->ring_cap && st->pq_count < st->pq_cap &&
            st->ring_w - st->ring_r + pad + (uint64_t)size <= st->ring_cap) {
            uint64_t start = st->ring_w + pad;
            memcpy(st->ring + start % st->ring_cap, data, (size_t)size);
            st->ring_w = start + (uint64_t)size;
            rp_pending *d = &st->pq[(st->pq_head + st->pq_count) % st->pq_cap];
            d->frame = frame; d->start = start; d->end = st->ring_w; d->size = size; d->stream = stream;
            st->pq_count++;
            st->pend_n[stream]++;
            st->last_enq[stream] = frame;
            if (st->ring_w - st->ring_r > st->max_queued) st->max_queued = st->ring_w - st->ring_r;
            pthread_cond_signal(&st->q_work);
            r = 0;
            break;
        }
        // full: the disk is not keeping up. Real-time callers drop rather than stall.
        if (!st->block_when_full || st->stop || (uint64_t)size > st->ring_cap) {
            st->dropped++;
            st->dropped_bytes += size;
            break;
        }
        pthread_cond_wait(&st->q_done, &st->q_lock);
    }
out:
    pthread_mutex_unlock(&st->q_lock);
    return r;
}

/* Newest still-queued packet of `stream` with frame <= `frame`, copied out.
   1 = found, 0 = none queued (look in the index), -1 = it was written meanwhile (look in the index). */
static int read_pending(mc_replay_store *st, int stream, int64_t frame, uint8_t **data, int *size, int64_t *got) {
    rp_pending d;
    uint64_t seq = 0;
    int found = 0;
    pthread_mutex_lock(&st->q_lock);
    if (st->pend_n[stream] > 0) {
        for (int i = st->pq_count - 1; i >= 0; i--) {
            const rp_pending *p = &st->pq[(st->pq_head + i) % st->pq_cap];
            if (p->stream == stream && p->frame <= frame) { d = *p; seq = st->pq_seq + (uint64_t)i; found = 1; break; }
        }
    }
    pthread_mutex_unlock(&st->q_lock);
    if (!found) return 0;
    uint8_t *buf = (uint8_t *)malloc((size_t)d.size + AV_INPUT_BUFFER_PADDING_SIZE);   // outside q_lock
    if (!buf) return 0;
    pthread_mutex_lock(&st->q_lock);
    int still = seq >= st->pq_seq && seq < st->pq_seq + (uint64_t)st->pq_count;
    if (still) memcpy(buf, st->ring + d.start % st->ring_cap, (size_t)d.size);
    pthread_mutex_unlock(&st->q_lock);
    if (!still) { free(buf); return -1; }
    memset(buf + d.size, 0, AV_INPUT_BUFFER_PADDING_SIZE);
    *data = buf; *size = d.size; *got = d.frame;
    return 1;
}

/* Oldest (newest = 0) or newest (newest = 1) queued frame of a stream, -1 = none. */
static int64_t pending_edge(mc_replay_store *st, int stream, int newest) {
    int64_t f = -1;
    pthread_mutex_lock(&st->q_lock);
    if (st->pend_n[stream] > 0) {
        for (int k = 0; k < st->pq_count; k++) {
            int i = newest ? st->pq_count - 1 - k : k;
            const rp_pending *p = &st->pq[(st->pq_head + i) % st->pq_cap];
            if (p->stream == stream) { f = p->frame; break; }
        }
    }
    pthread_mutex_unlock(&st->q_lock);
    return f;
}

int64_t mc_replay_store_first(mc_replay_store *st, int stream) {
    if (!st || stream < 0 || stream >= st->n) return -1;
    // queue first: a packet moving to the index meanwhile is then found there
    int64_t q = pending_edge(st, stream, 0);
    pthread_mutex_lock(&st->lock);
    rp_stream *s = &st->s[stream];
    int64_t f = s->count > 0 ? s->e[s->head % s->cap].frame : q;
    pthread_mutex_unlock(&st->lock);
    return f;
}

int64_t mc_replay_store_holes(mc_replay_store *st, int stream, int64_t *stored) {
    int64_t miss = 0, n = 0;
    if (st && stream >= 0 && stream < st->n) {
        pthread_mutex_lock(&st->lock);
        rp_stream *s = &st->s[stream];
        n = s->count;
        for (int64_t k = 1; k < s->count; k++)
            miss += s->e[(s->head + k) % s->cap].frame - s->e[(s->head + k - 1) % s->cap].frame - 1;
        pthread_mutex_unlock(&st->lock);
    }
    if (stored) *stored = n;
    return miss;
}

int64_t mc_replay_store_last(mc_replay_store *st, int stream) {
    if (!st || stream < 0 || stream >= st->n) return -1;
    int64_t q = pending_edge(st, stream, 1);      // queued packets are newer than any indexed one
    if (q >= 0) return q;
    pthread_mutex_lock(&st->lock);
    rp_stream *s = &st->s[stream];
    int64_t f = s->count > 0 ? s->e[(s->head + s->count - 1) % s->cap].frame : -1;
    pthread_mutex_unlock(&st->lock);
    return f;
}

/* As mc_replay_store_last without a search: the newest picture taken in (also one a full disk then refused). */
int64_t mc_replay_store_newest(mc_replay_store *st, int stream) {
    if (!st || stream < 0 || stream >= st->n) return -1;
    pthread_mutex_lock(&st->q_lock);
    int64_t f = st->last_enq[stream];
    pthread_mutex_unlock(&st->q_lock);
    return f;
}

/* Reads one packet from the queue or the disk. 3.0.2: the index lock is held only to look the packet up, never during
   disk I/O: one slow read used to hold up the writer and both decks. `by_deck`: for the QC timing only. */
static int store_read_now(mc_replay_store *st, int stream, int64_t frame, uint8_t **data, int64_t *got_frame, int by_deck) {
    // Not yet on disk? Serve it from the queue. Queued packets are newer than every indexed one of the
    // stream, and a packet is indexed before it leaves the queue, so queue-then-index never misses one.
    int psize = 0;
    int64_t pframe = 0;
    int64_t q0 = slow_now();
    int queued = read_pending(st, stream, frame, data, &psize, &pframe);
    if (by_deck) mc_replay_slow_note(10, q0);
    if (queued == 1) {
        if (got_frame) *got_frame = pframe;
        return psize;
    }
    q0 = slow_now();
    pthread_mutex_lock(&st->lock);
    if (by_deck) mc_replay_slow_note(0, q0);
    rp_stream *s = &st->s[stream];
    if (s->count == 0 || frame < s->e[s->head % s->cap].frame) { pthread_mutex_unlock(&st->lock); return -1; }
    // binary search: newest entry with e.frame <= frame
    int64_t lo = 0, hi = s->count - 1;
    while (lo < hi) {
        int64_t mid = (lo + hi + 1) / 2;
        if (s->e[(s->head + mid) % s->cap].frame <= frame) lo = mid; else hi = mid - 1;
    }
    rp_entry e = s->e[(s->head + lo) % s->cap];
    int fd = s->r_fd >= 0 && s->r_seg == e.seg ? dup(s->r_fd) : -1;      // our own: the segment may be dropped meanwhile
    uint64_t epoch = st->epoch;
    pthread_mutex_unlock(&st->lock);
    if (fd < 0) {
        char p[1100];
        seg_path(st, stream, e.seg, p, sizeof(p));
        q0 = slow_now();
        fd = open(p, O_RDONLY);
        if (by_deck) mc_replay_slow_note(2, q0);
        if (fd < 0) return -1;                                           // deleted just now
        int keep = dup(fd), old = -1;
        pthread_mutex_lock(&st->lock);
        if (st->epoch != epoch) {                                        // cleared meanwhile: this name may be a new file
            pthread_mutex_unlock(&st->lock);
            close(fd);
            if (keep >= 0) close(keep);
            return -1;
        }
        if (e.seg >= st->low_seg) { old = s->r_fd; s->r_fd = keep; s->r_seg = e.seg; } else old = keep;
        pthread_mutex_unlock(&st->lock);
        if (old >= 0) close(old);
    }
    uint8_t *buf = (uint8_t *)malloc((size_t)e.size + AV_INPUT_BUFFER_PADDING_SIZE);
    int got = 0;
    q0 = slow_now();
    mc_qc_disk(2);
    int test_ms = atomic_load(&g_test_read_ms);
    if (test_ms > 0 && stream < 4 && atomic_fetch_add(&g_test_read_n, 1) % atomic_load(&g_test_read_every) == 0) usleep((useconds_t)test_ms * 1000);
    while (buf && got < e.size) {
        ssize_t r = pread(fd, buf + got, (size_t)(e.size - got), e.off + got);
        if (r < 0 && errno == EINTR) continue;
        if (r <= 0) break;
        got += (int)r;
    }
    mc_replay_slow_note(by_deck ? 1 : 15, q0);
    close(fd);
    if (!buf || got != e.size) { free(buf); return -1; }
    memset(buf + e.size, 0, AV_INPUT_BUFFER_PADDING_SIZE);
    *data = buf;
    if (got_frame) *got_frame = e.frame;
    return e.size;
}

/* ---- 3.0.2: read-ahead. A deck playing forward has its next packets in memory (about half a second), read by a thread of
   their own: a disk that answers late for a moment no longer reaches the picture. ---- */

/* a_lock held. */
static void ahead_purge_locked(mc_replay_store *st) {
    for (int c = 0; c < RP_DECKS; c++) {
        for (int k = 0; k < RP_AHEAD; k++) { free(st->ah[c].p[k].data); memset(&st->ah[c].p[k], 0, sizeof(rp_ahead)); st->ah[c].p[k].frame = -1; }
        st->ah[c].from = -1;
    }
    st->a_epoch++;
}

static void *ahead_main(void *arg) {
    mc_replay_store *st = (mc_replay_store *)arg;
#ifdef __APPLE__
    pthread_setname_np("replay.ahead");
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INITIATED, 0);
#endif
    pthread_mutex_lock(&st->a_lock);
    while (!st->a_stop) {
        int deck = -1, stream = 0;
        int64_t frame = -1;
        for (int k = 0; k < RP_AHEAD && deck < 0; k++)
            for (int c = 0; c < RP_DECKS; c++) {
                rp_deck *d = &st->ah[c];
                if (d->from < 0 || k >= d->window) continue;
                rp_ahead *p = &d->p[(d->from + k) % RP_AHEAD];
                if (p->frame == d->from + k && p->stream == d->stream) continue;
                if (d->from + k > d->last) continue;                     // not recorded yet
                deck = c; stream = d->stream; frame = d->from + k;
                break;
            }
        if (deck < 0) { pthread_cond_wait(&st->a_work, &st->a_lock); continue; }
        uint64_t epoch = st->a_epoch;
        pthread_mutex_unlock(&st->a_lock);
        uint8_t *data = NULL;
        int64_t got = -1;
        int n = store_read_now(st, stream, frame, &data, &got, 0);
        if (n > 0 && got != frame) { free(data); data = NULL; n = 0; }   // no such picture: the deck asks itself
        pthread_mutex_lock(&st->a_lock);
        rp_deck *d = &st->ah[deck];
        if (epoch == st->a_epoch && d->stream == stream && d->from >= 0 && frame >= d->from && frame < d->from + RP_AHEAD) {
            rp_ahead *p = &d->p[frame % RP_AHEAD];
            free(p->data);
            p->data = data; p->size = n > 0 ? n : 0; p->frame = frame; p->stream = stream;
            if (n > 0) { int64_t w = RP_AHEAD_BYTES / n; d->window = w < 4 ? 4 : w > RP_AHEAD ? RP_AHEAD : (int)w; }
        } else {
            free(data);
        }
    }
    pthread_mutex_unlock(&st->a_lock);
    return NULL;
}

void mc_replay_store_ahead(mc_replay_store *st, int deck, int stream, int64_t frame) {
    if (!st || deck < 0 || deck >= RP_DECKS || stream < 0 || stream >= st->n) return;
    int64_t last = -1;
    if (frame >= 0) {                                                    // newest one on disk: the queue is memory already
        pthread_mutex_lock(&st->lock);
        rp_stream *s = &st->s[stream];
        if (s->count > 0) last = s->e[(s->head + s->count - 1) % s->cap].frame;
        pthread_mutex_unlock(&st->lock);
    }
    pthread_mutex_lock(&st->a_lock);
    rp_deck *d = &st->ah[deck];
    if (frame < 0 && d->from >= 0)
        for (int k = 0; k < RP_AHEAD; k++) { free(d->p[k].data); d->p[k].data = NULL; d->p[k].frame = -1; }
    d->from = frame; d->stream = stream; d->last = last;
    if (frame >= 0)                                                      // shown already, or of another CAM: give the memory back
        for (int k = 0; k < RP_AHEAD; k++) {
            rp_ahead *p = &d->p[k];
            if (p->data && (p->frame < frame || p->frame >= frame + d->window || p->stream != stream)) { free(p->data); p->data = NULL; p->frame = -1; }
        }
    if (frame >= 0 && !st->a_thread_ok && !st->a_stop) st->a_thread_ok = pthread_create(&st->a_thread, NULL, ahead_main, st) == 0;
    pthread_cond_signal(&st->a_work);
    pthread_mutex_unlock(&st->a_lock);
}

/* Memory the read-ahead holds now. */
int64_t mc_replay_store_ahead_bytes(mc_replay_store *st) {
    int64_t n = 0;
    if (!st) return 0;
    pthread_mutex_lock(&st->a_lock);
    for (int c = 0; c < RP_DECKS; c++) for (int k = 0; k < RP_AHEAD; k++) if (st->ah[c].p[k].data) n += st->ah[c].p[k].size;
    pthread_mutex_unlock(&st->a_lock);
    return n;
}

int mc_replay_store_read(mc_replay_store *st, int stream, int64_t frame, uint8_t **data, int64_t *got_frame) {
    if (!st || stream < 0 || stream >= st->n || !data) return -1;
    *data = NULL;
    if (frame >= 0) {
        pthread_mutex_lock(&st->a_lock);
        for (int c = 0; c < RP_DECKS; c++) {
            rp_ahead *p = &st->ah[c].p[frame % RP_AHEAD];
            if (!p->data || p->frame != frame || p->stream != stream) continue;
            uint8_t *buf = (uint8_t *)malloc((size_t)p->size + AV_INPUT_BUFFER_PADDING_SIZE);
            int n = p->size;
            if (buf) { memcpy(buf, p->data, (size_t)n); memset(buf + n, 0, AV_INPUT_BUFFER_PADDING_SIZE); }
            pthread_mutex_unlock(&st->a_lock);
            if (!buf) return -1;
            *data = buf;
            if (got_frame) *got_frame = frame;
            return n;
        }
        pthread_mutex_unlock(&st->a_lock);
    }
    return store_read_now(st, stream, frame, data, got_frame, 1);
}

void mc_replay_store_set_limit(mc_replay_store *st, int64_t max_bytes) {
    if (!st) return;
    pthread_mutex_lock(&st->lock);
    st->limit = max_bytes > 0 ? max_bytes : 0;
    pthread_mutex_unlock(&st->lock);
    // deleting segments is disk I/O: the writer thread does it
    pthread_mutex_lock(&st->q_lock);
    st->enforce = 1;
    pthread_cond_signal(&st->q_work);
    pthread_mutex_unlock(&st->q_lock);
}

void mc_replay_store_protect_from(mc_replay_store *st, int64_t frame) {
    if (!st) return;
    pthread_mutex_lock(&st->lock);
    int64_t was = st->protect_from;
    st->protect_from = frame >= 0 ? frame : -1;
    pthread_mutex_unlock(&st->lock);
    if (was >= 0 && (frame < 0 || frame > was)) {      // less is protected now: the limit may delete again (writer thread)
        pthread_mutex_lock(&st->q_lock);
        st->enforce = 1;
        pthread_cond_signal(&st->q_work);
        pthread_mutex_unlock(&st->q_lock);
    }
}

void mc_replay_store_protect_deck(mc_replay_store *st, int64_t frame) {
    if (!st) return;
    pthread_mutex_lock(&st->lock);
    st->protect_deck = frame >= 0 ? frame : -1;         // the next packet written applies it
    pthread_mutex_unlock(&st->lock);
}

int mc_replay_store_pressure(mc_replay_store *st) { return st ? atomic_load(&st->pressure) : 0; }

int64_t mc_replay_store_bytes(mc_replay_store *st) {
    if (!st) return 0;
    pthread_mutex_lock(&st->lock);
    int64_t b = st->bytes;
    pthread_mutex_unlock(&st->lock);
    return b;
}

void mc_replay_store_flush(mc_replay_store *st) {
    if (!st) return;
    pthread_mutex_lock(&st->q_lock);
    while (st->pq_count > 0 && st->thread_ok) pthread_cond_wait(&st->q_done, &st->q_lock);
    pthread_mutex_unlock(&st->q_lock);
}

void mc_replay_store_seal(mc_replay_store *st) {
    if (!st) return;
    pthread_mutex_lock(&st->q_lock);
    st->stop = 1;                       // the writer drains the queue, then exits; writes are refused from here
    pthread_cond_signal(&st->q_work);
    pthread_cond_broadcast(&st->q_done);
    pthread_mutex_unlock(&st->q_lock);
    if (st->thread_ok) pthread_join(st->thread, NULL);
    // Queue is empty and stays so (stop refuses writes before they touch ring/pq). Readers never touch
    // ring/pq while pend_n == 0 / pq_count == 0. thread_ok is cleared under q_lock: flush reads it there.
    pthread_mutex_lock(&st->q_lock);
    st->thread_ok = 0;
    if (st->ring) atomic_fetch_sub(&mc_replay_reserved, RP_RESERVED(st));      // store_free sees no ring any more
    free(st->ring); st->ring = NULL;
    free(st->pq); st->pq = NULL;
    pthread_mutex_unlock(&st->q_lock);
    // No writer any more: close the write fds (a sealed clip kept one open per stream; many marked events
    // would pile up open files). w_seg stays, so droppable_segment_locked still sees the newest segment.
    pthread_mutex_lock(&st->w_lock);
    for (int i = 0; i < st->n; i++)
        if (st->s[i].w_fd >= 0) { close(st->s[i].w_fd); st->s[i].w_fd = -1; }
    pthread_mutex_unlock(&st->w_lock);
}

void mc_replay_store_get_stats(mc_replay_store *st, mc_replay_store_stats *out) {
    if (!out) return;
    memset(out, 0, sizeof(*out));
    if (!st) return;
    pthread_mutex_lock(&st->q_lock);
    out->queued_packets = st->pq_count;
    out->queued_bytes = (int64_t)(st->ring_w - st->ring_r);
    out->max_queued_bytes = (int64_t)st->max_queued;
    out->queue_capacity = (int64_t)st->ring_cap;
    out->dropped_packets = st->dropped;
    out->dropped_bytes = st->dropped_bytes;
    out->write_errors = st->write_errors;
    out->refused_packets = st->refused;
    out->written_bytes = st->written;
    pthread_mutex_lock(&st->t_lock);
    out->delete_bytes = st->t_bytes; out->delete_bytes_most = st->t_bytes_most;
    out->delete_waiting = st->t_count; out->delete_most = st->t_most;
    pthread_mutex_unlock(&st->t_lock);
    pthread_mutex_unlock(&st->q_lock);
}

/* Caller holds w_lock and lock. */
static void clear_locked(mc_replay_store *st) {
    char p[1100];
    int top = st->low_seg;
    for (int i = 0; i < st->n; i++) if (st->s[i].w_seg > top) top = st->s[i].w_seg;
    for (int i = 0; i < st->n; i++) {
        rp_stream *s = &st->s[i];
        if (s->w_fd >= 0) close(s->w_fd);
        if (s->r_fd >= 0) close(s->r_fd);
        s->w_fd = s->r_fd = -1; s->w_seg = s->r_seg = -1;
        s->head = s->count = 0;
        for (int g = st->low_seg; g <= top; g++) { seg_path(st, i, g, p, sizeof(p)); unlink(p); }
    }
    st->bytes = 0;
    st->frame0 = -1;
    st->low_seg = 0;
    st->protect_from = st->protect_deck = -1;
    atomic_store(&st->pressure, 0);
}

void mc_replay_store_clear(mc_replay_store *st) {
    if (!st) return;
    pthread_mutex_lock(&st->w_lock);           // waits for the packet in flight (if any)
    pthread_mutex_lock(&st->q_lock);
    discard_queue_locked(st);
    pthread_mutex_unlock(&st->q_lock);
    trash_drain(st);                           // the new files get the same names
    pthread_mutex_lock(&st->a_lock);           // in one step for a deck: no old picture under a new number
    pthread_mutex_lock(&st->lock);
    clear_locked(st);
    st->epoch++;
    pthread_mutex_unlock(&st->lock);
    ahead_purge_locked(st);
    pthread_mutex_unlock(&st->a_lock);
    pthread_mutex_unlock(&st->w_lock);
}

/* Producers must be gone (encoders closed, render hook detached) before this is called. */
void mc_replay_store_close(mc_replay_store *st, int delete_files) {
    if (!st) return;
    if (delete_files) {
        // the files go away anyway: don't write what is still queued
        pthread_mutex_lock(&st->w_lock);
        pthread_mutex_lock(&st->q_lock);
        discard_queue_locked(st);
        st->stop = 1;
        pthread_cond_signal(&st->q_work);
        pthread_mutex_unlock(&st->q_lock);
        pthread_mutex_unlock(&st->w_lock);
    } else {
        // keep the footage: the writer drains the queue before it exits
        pthread_mutex_lock(&st->q_lock);
        st->stop = 1;
        pthread_cond_signal(&st->q_work);
        pthread_cond_broadcast(&st->q_done);
        pthread_mutex_unlock(&st->q_lock);
    }
    if (st->thread_ok) pthread_join(st->thread, NULL);
    st->thread_ok = 0;
    pthread_mutex_lock(&st->a_lock);
    st->a_stop = 1;
    pthread_cond_signal(&st->a_work);
    int a = st->a_thread_ok;
    pthread_mutex_unlock(&st->a_lock);
    if (a) pthread_join(st->a_thread, NULL);
    pthread_mutex_lock(&st->t_lock);
    st->t_stop = 1;                            // it empties its list first
    pthread_cond_broadcast(&st->t_work);
    int t = st->t_threads;
    pthread_mutex_unlock(&st->t_lock);
    for (int k = 0; k < t; k++) pthread_join(st->t_thread[k], NULL);
    st->t_threads = 0;
    pthread_mutex_lock(&st->w_lock);
    pthread_mutex_lock(&st->lock);
    if (delete_files) {
        clear_locked(st);
        rmdir(st->dir);
    } else {
        for (int i = 0; i < st->n; i++) {
            if (st->s[i].w_fd >= 0) close(st->s[i].w_fd);
            if (st->s[i].r_fd >= 0) close(st->s[i].r_fd);
        }
    }
    pthread_mutex_unlock(&st->lock);
    pthread_mutex_unlock(&st->w_lock);
    store_free(st);
}

/* ---- packet sink ---- */

struct mc_replay_sink {
    mc_replay_store *st;
    int stream;
};

mc_replay_sink *mc_replay_sink_new(mc_replay_store *st, int stream) {
    mc_replay_sink *s = (mc_replay_sink *)calloc(1, sizeof(*s));
    s->st = st;
    s->stream = stream;
    return s;
}

void mc_replay_sink_free(mc_replay_sink *s) { free(s); }

void mc_replay_sink_cb(void *user, const uint8_t *data, int size, int64_t frame, int key) {
    (void)key;
    mc_replay_sink *s = (mc_replay_sink *)user;
    if (s && s->st) {
        mc_replay_store_write(s->st, s->stream, frame, data, size);
        if (s->stream == 0) slow_recorded(frame);
    }
}


/* ---- decoder ---- */

struct mc_replay_dec {
    AVCodecContext *c;
    AVPacket *pkt;
    AVFrame *frm;
    struct SwsContext *sws;
    int sw, sh, sfmt, dw, dh;
    AVBufferRef *hw;            // VideoToolbox device (hardware decode)
#ifdef __APPLE__
    CVPixelBufferPoolRef pool;  // BGRA output when a frame comes back in software
    int pw, ph;
    int prores;                 // 1 = Proxy, 3 = LT, 0 = not ProRes or hardware not asked for
    VTDecompressionSessionRef vt;
    CMVideoFormatDescriptionRef vfd;
    int vw, vh, vt_bad;         // vt_bad: this Mac's VideoToolbox refused ProRes: software from then on
#endif
};

#ifdef __APPLE__
/* 3.0.2: ProRes through VideoToolbox itself. FFmpeg's hardware path needs the ProRes type from a file header, which a
   Replay packet does not have ("Unknown prores profile"), so every ProRes replay picture was decoded on the CPU
   (~10 ms of CPU each); and it returns 10-bit pictures the mixer cannot draw. Here: 8-bit 4:2:2, two planes. */
static void prores_out(void *ref, void *frame, OSStatus st, VTDecodeInfoFlags fl, CVImageBufferRef img, CMTime pts, CMTime dur) {
    (void)ref; (void)fl; (void)pts; (void)dur;
    if (st == noErr && img && frame) *(CVPixelBufferRef *)frame = CVPixelBufferRetain(img);
}

static void prores_close(mc_replay_dec *d) {
    if (d->vt) { VTDecompressionSessionInvalidate(d->vt); CFRelease(d->vt); d->vt = NULL; }
    if (d->vfd) { CFRelease(d->vfd); d->vfd = NULL; }
}

static int prores_open(mc_replay_dec *d, int w, int h) {
    prores_close(d);
    const void *ek[] = {kCMFormatDescriptionExtension_ColorPrimaries, kCMFormatDescriptionExtension_TransferFunction,
                        kCMFormatDescriptionExtension_YCbCrMatrix};
    const void *ev[] = {kCMFormatDescriptionColorPrimaries_ITU_R_709_2, kCMFormatDescriptionTransferFunction_ITU_R_709_2,
                        kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2};
    CFDictionaryRef ext = CFDictionaryCreate(NULL, ek, ev, 3, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    OSStatus e = CMVideoFormatDescriptionCreate(NULL, d->prores == 3 ? kCMVideoCodecType_AppleProRes422LT : kCMVideoCodecType_AppleProRes422Proxy,
                                                w, h, ext, &d->vfd);
    CFRelease(ext);
    if (e != noErr) return -1;
    int fmt = kCVPixelFormatType_422YpCbCr8BiPlanarVideoRange;
    CFNumberRef cf = CFNumberCreate(NULL, kCFNumberIntType, &fmt);
    CFDictionaryRef ios = CFDictionaryCreate(NULL, NULL, NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    const void *k[] = {kCVPixelBufferPixelFormatTypeKey, kCVPixelBufferIOSurfacePropertiesKey, kCVPixelBufferMetalCompatibilityKey};
    const void *v[] = {cf, ios, kCFBooleanTrue};
    CFDictionaryRef attrs = CFDictionaryCreate(NULL, k, v, 3, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    VTDecompressionOutputCallbackRecord cb = {prores_out, NULL};
    e = VTDecompressionSessionCreate(NULL, d->vfd, NULL, attrs, &cb, &d->vt);
    CFRelease(attrs); CFRelease(ios); CFRelease(cf);
    if (e != noErr) { prores_close(d); return -1; }
    VTSessionSetProperty(d->vt, kVTDecompressionPropertyKey_RealTime, kCFBooleanTrue);
    d->vw = w; d->vh = h;
    return 0;
}

/* One ProRes packet -> retained picture, or NULL (the caller decodes it in software). */
static CVPixelBufferRef prores_decode(mc_replay_dec *d, const uint8_t *data, int size) {
    if (!d->prores || d->vt_bad || size < 20 || memcmp(data + 4, "icpf", 4) != 0) return NULL;
    int w = data[16] << 8 | data[17], h = data[18] << 8 | data[19];      /* frame header: the picture's own size */
    if (w < 2 || h < 2) return NULL;
    if (!d->vt || d->vw != w || d->vh != h) if (prores_open(d, w, h) < 0) { d->vt_bad = 1; return NULL; }
    CMBlockBufferRef bb = NULL; CMSampleBufferRef sb = NULL; CVPixelBufferRef out = NULL;
    size_t n = (size_t)size;
    if (CMBlockBufferCreateWithMemoryBlock(NULL, (void *)data, n, kCFAllocatorNull, NULL, 0, n, 0, &bb) == noErr &&
        CMSampleBufferCreateReady(NULL, bb, d->vfd, 1, 0, NULL, 1, &n, &sb) == noErr) {
        OSStatus e = VTDecompressionSessionDecodeFrame(d->vt, sb, 0, &out, NULL);      /* no async flag: done on return */
        if (e == noErr) VTDecompressionSessionWaitForAsynchronousFrames(d->vt);
        if (e == kVTInvalidSessionErr) prores_close(d);                                /* opened again for the next picture */
    }
    if (sb) CFRelease(sb);
    if (bb) CFRelease(bb);
    return out;
}
#endif


static enum AVPixelFormat replay_hw_format(AVCodecContext *c, const enum AVPixelFormat *fmts) {
    (void)c;
    for (const enum AVPixelFormat *p = fmts; *p != AV_PIX_FMT_NONE; p++)
        if (*p == AV_PIX_FMT_VIDEOTOOLBOX) return *p;
    for (const enum AVPixelFormat *p = fmts; *p != AV_PIX_FMT_NONE; p++) {
        const AVPixFmtDescriptor *dsc = av_pix_fmt_desc_get(*p);
        if (dsc && !(dsc->flags & AV_PIX_FMT_FLAG_HWACCEL)) return *p;
    }
    return fmts[0];
}

static mc_replay_dec *dec_open(int codec_kind, int hardware) {
    enum AVCodecID id = codec_kind == 1 || codec_kind == 3 ? AV_CODEC_ID_PRORES : codec_kind == 2 ? AV_CODEC_ID_HEVC : AV_CODEC_ID_H264;
    const AVCodec *codec = avcodec_find_decoder(id);
    if (!codec) return NULL;
    mc_replay_dec *d = (mc_replay_dec *)calloc(1, sizeof(*d));
    d->c = avcodec_alloc_context3(codec);
    if (id == AV_CODEC_ID_PRORES) d->c->codec_tag = codec_kind == 3 ? MKTAG('a', 'p', 'c', 's') : MKTAG('a', 'p', 'c', 'o');
#ifdef __APPLE__
    if (id == AV_CODEC_ID_PRORES && hardware) { d->prores = codec_kind; hardware = 0; }      // see prores_decode
#endif
    d->c->flags |= AV_CODEC_FLAG_LOW_DELAY;     // intra-only: one packet in, one picture out
    d->c->thread_count = codec_kind == 0 ? 2 : 0;   // ProRes/HEVC slices scale across all performance cores
    d->c->thread_type = FF_THREAD_SLICE;
    if (hardware && av_hwdevice_ctx_create(&d->hw, AV_HWDEVICE_TYPE_VIDEOTOOLBOX, NULL, NULL, 0) == 0) {
        d->c->hw_device_ctx = av_buffer_ref(d->hw);
        d->c->get_format = replay_hw_format;
    }
    if (avcodec_open2(d->c, codec, NULL) < 0) {
        if (d->hw) av_buffer_unref(&d->hw);
        avcodec_free_context(&d->c);
        free(d);
        return NULL;
    }
    d->pkt = av_packet_alloc();
    d->frm = av_frame_alloc();
    return d;
}

/* codec: 0 = H.264 intra, 1 = ProRes Proxy, 2 = HEVC intra, 3 = ProRes LT. Software decode into BGRA (mc_replay_dec_decode). */
mc_replay_dec *mc_replay_dec_open_codec(int codec_kind) { return dec_open(codec_kind, 0); }

/* Same, decoding on the VideoToolbox engine (Apple Silicon: ~0.3 ms per 1080p frame vs 2–4 ms in
   software) for mc_replay_dec_decode_pb. Falls back to software per frame if the hardware declines. */
mc_replay_dec *mc_replay_dec_open_hw(int codec_kind) { return dec_open(codec_kind, 1); }

/* One packet in, one picture out (in d->frm). */
static int dec_frame(mc_replay_dec *d, const uint8_t *data, int size) {
    av_packet_unref(d->pkt);
    d->pkt->data = (uint8_t *)data;
    d->pkt->size = size;
    d->pkt->flags = AV_PKT_FLAG_KEY;
    if (avcodec_send_packet(d->c, d->pkt) < 0) {
        avcodec_flush_buffers(d->c);
        if (avcodec_send_packet(d->c, d->pkt) < 0) return -1;
    }
    int ret = avcodec_receive_frame(d->c, d->frm);
    if (ret == AVERROR(EAGAIN)) {          // a decoder that still buffers: drain this one picture
        avcodec_send_packet(d->c, NULL);
        ret = avcodec_receive_frame(d->c, d->frm);
        avcodec_flush_buffers(d->c);
    }
    return ret < 0 ? -1 : 0;
}

static int to_bgra(mc_replay_dec *d, AVFrame *f, uint8_t *bgra, int stride, int w, int h) {
    if (!d->sws || d->sw != f->width || d->sh != f->height || d->sfmt != f->format || d->dw != w || d->dh != h) {
        if (d->sws) sws_freeContext(d->sws);
        d->sws = sws_alloc_context();
        if (d->sws) {
            av_opt_set_int(d->sws, "srcw", f->width, 0);
            av_opt_set_int(d->sws, "srch", f->height, 0);
            av_opt_set_int(d->sws, "src_format", f->format, 0);
            av_opt_set_int(d->sws, "dstw", w, 0);
            av_opt_set_int(d->sws, "dsth", h, 0);
            av_opt_set_int(d->sws, "dst_format", AV_PIX_FMT_BGRA, 0);
            av_opt_set_int(d->sws, "sws_flags", SWS_BILINEAR, 0);
            av_opt_set_int(d->sws, "threads", 0, 0);
            if (sws_init_context(d->sws, NULL, NULL) < 0) { sws_freeContext(d->sws); d->sws = NULL; }
        }
        if (d->sws) {
            const int *c709 = sws_getCoefficients(SWS_CS_ITU709);
            sws_setColorspaceDetails(d->sws, c709, f->color_range == AVCOL_RANGE_JPEG, c709, 1, 0, 1 << 16, 1 << 16);
        }
        d->sw = f->width; d->sh = f->height; d->sfmt = f->format; d->dw = w; d->dh = h;
    }
    if (!d->sws) return -1;
    uint8_t *dst[4] = {bgra, NULL, NULL, NULL};
    int dstride[4] = {stride, 0, 0, 0};
    sws_scale(d->sws, (const uint8_t *const *)f->data, f->linesize, 0, f->height, dst, dstride);
    return 0;
}

static int dec_decode_pb(mc_replay_dec *d, const uint8_t *data, int size, int w, int h, void **out_pb);
int mc_replay_dec_decode_pb(mc_replay_dec *d, const uint8_t *data, int size, int w, int h, void **out_pb) {
    int64_t q0 = slow_now();
    int r = dec_decode_pb(d, data, size, w, h, out_pb);
    mc_replay_slow_note(3, q0);
    return r;
}

static int dec_decode_pb(mc_replay_dec *d, const uint8_t *data, int size, int w, int h, void **out_pb) {
#ifdef __APPLE__
    if (!d || !data || size <= 0 || !out_pb) return -1;
    *out_pb = NULL;
    CVPixelBufferRef fast = prores_decode(d, data, size);
    if (fast) { *out_pb = fast; return 0; }
    if (dec_frame(d, data, size) < 0) return -1;
    AVFrame *f = d->frm;
    if (f->format == AV_PIX_FMT_VIDEOTOOLBOX && f->data[3]) {
        CVPixelBufferRef pb = (CVPixelBufferRef)f->data[3];
        CVPixelBufferRetain(pb);
        av_frame_unref(f);
        *out_pb = pb;
        return 0;
    }
    if (!d->pool || d->pw != w || d->ph != h) {
        if (d->pool) { CVPixelBufferPoolRelease(d->pool); d->pool = NULL; }
        int fmt = kCVPixelFormatType_32BGRA;
        CFNumberRef cw = CFNumberCreate(NULL, kCFNumberIntType, &w), ch = CFNumberCreate(NULL, kCFNumberIntType, &h);
        CFNumberRef cf = CFNumberCreate(NULL, kCFNumberIntType, &fmt);
        CFDictionaryRef ios = CFDictionaryCreate(NULL, NULL, NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        const void *k[] = {kCVPixelBufferWidthKey, kCVPixelBufferHeightKey, kCVPixelBufferPixelFormatTypeKey,
                           kCVPixelBufferIOSurfacePropertiesKey, kCVPixelBufferMetalCompatibilityKey};
        const void *v[] = {cw, ch, cf, ios, kCFBooleanTrue};
        CFDictionaryRef attrs = CFDictionaryCreate(NULL, k, v, 5, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        CVPixelBufferPoolCreate(NULL, NULL, attrs, &d->pool);
        CFRelease(attrs); CFRelease(ios); CFRelease(cf); CFRelease(ch); CFRelease(cw);
        d->pw = w; d->ph = h;
        if (!d->pool) { av_frame_unref(f); return -1; }
    }
    CVPixelBufferRef pb = NULL;
    if (CVPixelBufferPoolCreatePixelBuffer(NULL, d->pool, &pb) != kCVReturnSuccess || !pb) { av_frame_unref(f); return -1; }
    CVPixelBufferLockBaseAddress(pb, 0);
    int r = to_bgra(d, f, (uint8_t *)CVPixelBufferGetBaseAddress(pb), (int)CVPixelBufferGetBytesPerRow(pb), w, h);
    CVPixelBufferUnlockBaseAddress(pb, 0);
    av_frame_unref(f);
    if (r < 0) { CVPixelBufferRelease(pb); return -1; }
    *out_pb = pb;
    return 0;
#else
    (void)d; (void)data; (void)size; (void)w; (void)h; (void)out_pb;
    return -1;
#endif
}

int mc_replay_dec_decode(mc_replay_dec *d, const uint8_t *data, int size, uint8_t *bgra, int stride, int w, int h) {
    if (!d || !data || size <= 0 || !bgra) return -1;
    if (dec_frame(d, data, size) < 0) return -1;
    AVFrame *f = d->frm;
    if (f->hw_frames_ctx || f->format == AV_PIX_FMT_VIDEOTOOLBOX) {     // hardware decoder used for BGRA output
        AVFrame *sw = av_frame_alloc();
        if (!sw || av_hwframe_transfer_data(sw, f, 0) < 0) { av_frame_free(&sw); av_frame_unref(f); return -1; }
        sw->color_range = f->color_range;
        av_frame_unref(f);
        int r = to_bgra(d, sw, bgra, stride, w, h);
        av_frame_free(&sw);
        return r;
    }
    int r = to_bgra(d, f, bgra, stride, w, h);
    av_frame_unref(f);
    return r;
}

void mc_replay_dec_close(mc_replay_dec *d) {
    if (!d) return;
#ifdef __APPLE__
    prores_close(d);
#endif
    if (d->sws) sws_freeContext(d->sws);
#ifdef __APPLE__
    if (d->pool) CVPixelBufferPoolRelease(d->pool);
#endif
    av_frame_free(&d->frm);
    av_packet_free(&d->pkt);
    avcodec_free_context(&d->c);
    if (d->hw) av_buffer_unref(&d->hw);
    free(d);
}
