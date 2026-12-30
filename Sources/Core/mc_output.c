// FFmpeg-based output: RTMP/RTMPS (FLV), SRT/UDP (MPEG-TS) streaming and file recording.
// Video encoders prefer VideoToolbox (h264/hevc/prores) and fall back to software.
#include "mc_core.h"
#include "mc_cc608.h"
#include "mc_util.h"
#define MC_SRT_INTERNAL 1
#include "mc_srt.h"
#include "mc_stream_err.h"
#include "mc_frame_fit.h"
#include "mc_movie.h"

#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>
#include <libavcodec/bsf.h>
#include <libavutil/avutil.h>
#include <libavutil/opt.h>
#include <libavutil/channel_layout.h>
#include <libavutil/imgutils.h>
#include <libswscale/swscale.h>
#include <math.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdatomic.h>
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#ifdef __APPLE__
#include <sys/sysctl.h>
#endif
#ifdef __APPLE__
#include <CoreFoundation/CoreFoundation.h>
#include <CoreVideo/CoreVideo.h>
#include <VideoToolbox/VideoToolbox.h>
#endif

/* 3.0.2: pictures waiting for the encoder. Was 8 for every output (133 ms at 59.94), shorter than the stalls of a
   busy hardware encoder, so recordings and Replay lost pictures. Now up to 1 s, limited by memory (vq_capacity).
   Files and Replay keep their own times, so a longer queue delays nothing on air. */
#define VQ_SLOTS 60
#define VQ_BYTES (256LL * 1024 * 1024)
#define VQ_ROOM 120                      /* the shared encoder's own queue, and that of an output catching up after it failed, see SHARE_BYTES */

static int vq_capacity(const mc_output_config *c) {
    if (!c->pixelbuffer_input || c->width < 1 || c->height < 1) return 8;   /* CPU copies: as before */
    int64_t n = VQ_BYTES / ((int64_t)c->width * c->height * 4);
    return n < 12 ? 12 : n > VQ_SLOTS ? VQ_SLOTS : (int)n;
}

/* All outputs together never hold more than 1/8 of the Mac's memory (8 GB: 1 GB): past that a queue keeps only the old
   8 pictures. A picture shared by several outputs counts once per output, so the real use is at most this. */
static _Atomic int64_t g_held, g_held_max;
static int64_t held_limit(void) {
    static _Atomic int64_t lim;
    int64_t l = atomic_load(&lim);
    if (!l) {
        l = (int64_t)1 << 30;
#ifdef __APPLE__
        uint64_t mem = 0; size_t sz = sizeof mem;
        if (sysctlbyname("hw.memsize", &mem, &sz, NULL, 0) == 0 && mem > 0) l = (int64_t)(mem / 8);
#endif
        const char *qc = getenv("HONGMIX_QC_HELD_MB");      /* QC: the share a smaller Mac has */
        if (qc && atoi(qc) > 0) l = (int64_t)atoi(qc) << 20;
        atomic_store(&lim, l);
    }
    return l;
}
/* Encoded packets waiting for the disk (wq_*), and what the Replay store holds (mc_replay.c): the same 1/8 covers all of it. */
static _Atomic int64_t g_waiting;
__attribute__((weak)) _Atomic int64_t mc_replay_reserved;
static int64_t held_all(void) { return atomic_load(&g_held) + atomic_load(&g_waiting) + atomic_load(&mc_replay_reserved); }
static void held_add(const mc_output_config *c, int d) {
    int64_t v = atomic_fetch_add(&g_held, (int64_t)c->width * c->height * 4 * d) + (int64_t)c->width * c->height * 4 * d;
    int64_t m = atomic_load(&g_held_max);
    while (v > m && !atomic_compare_exchange_weak(&g_held_max, &m, v)) {}
}

/* 3.0.2: which outputs give way first when the encoder cannot keep up (mc_output_config.priority). While a more
   important one has a growing queue, a less important one takes every other picture (counted as lost). Time until
   which priority 0 / 1 / 2 gives way: further recordings first, then Replay, then streams (and the cameras a Simple Delay
   shows), the Program recording last. */
static _Atomic int64_t g_give_way[3][2];     /* for each of the two video engines */
static _Atomic int g_give_keep[3][2];       /* it keeps one picture in this many */
static _Atomic int64_t g_give_keep_until[3][2];
static _Atomic int g_give_why[3][2];        /* what the output that asked for it was waiting for (its stage) */

/* 3.0.2: macOS shares the encoder sessions out over the Mac's video engines when they open, and leaves them there. With Replay's
   cameras open first, the recordings and the stream that came after them ended up together on one engine, which then fell behind
   while the other had room (measured: 8 HD encoders lost up to half of their pictures; opened the other way round, none). So
   Replay makes way: before another H.264 / HEVC encoder opens, Replay's close, and they open again after it. Their pictures wait
   in their queues meanwhile, so nothing is lost. A camera shown within two seconds of the newest picture stays open. */
#define WAY_WAIT_US 1500000              /* an encoder opens without it after this */
#define WAY_CLOSED_US 330000             /* Replay opens again after this, whatever still waits: its queue holds about 0.5 s at 1080p60 */
static pthread_mutex_t g_way_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t g_way_cond = PTHREAD_COND_INITIALIZER;
/* macOS gives a new session to the engine with fewer pixels on it, when they are equal to the one with the oldest session, and takes no notice that H.264 costs
   more than HEVC: stream H.264, MultiCorder HEVC, Program H.264, MultiCorder HEVC put both H.264 on one engine. So the app keeps the same
   count and, where needed, has a short-lived session hold the other place while the new one opens. g_way_lock. */
static struct { const void *who; int64_t px; int h264, engine; int64_t seq; } g_way_on[64];
static int64_t g_way_seq;
static _Atomic int64_t g_way_last;       /* when Replay last opened again: for a moment it catches up, and every queue is longer */
static int g_way_want, g_way_open, g_way_busy;       /* g_way_lock: encoders about to open / Replay encoders open and able to close / one opens now */
static int64_t g_way_line[64];       /* g_way_lock: how heavy each one is that waits to open, 0 = free */
static void way_note(const char *fmt, ...) {                /* QC only */
    const char *path = getenv("HONGMIX_QC_HW");
    FILE *f = path ? fopen(path, "a") : NULL;
    if (!f) return;
    va_list a; va_start(a, fmt); fputs("way ", f); vfprintf(f, fmt, a); va_end(a); fclose(f);
}
static void way_wait(int64_t us) {       /* g_way_lock held */
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME, &ts);
    int64_t ns = ts.tv_nsec + us * 1000;
    ts.tv_sec += ns / 1000000000; ts.tv_nsec = ns % 1000000000;
    pthread_cond_timedwait(&g_way_cond, &g_way_lock, &ts);
}

typedef struct {
    uint8_t *data;   // BGRA copy (mc_output_push_video), allocated on first use
    void *pb;        // retained CVPixelBufferRef (mc_output_push_pixelbuffer)
    int64_t tick;
    int64_t pushed_us;
} vslot;

static void pb_release(void *pb) {
#ifdef __APPLE__
    if (pb) CFRelease((CFTypeRef)pb);
#else
    (void)pb;
#endif
}

typedef struct mc_share mc_share;         /* "shared encode" below */
typedef struct { AVPacket *p; int64_t tick; int key; } pk_ent;

/* 3.0.7: one pause of a recording, on the program's ticks. What came in it is in no file; pictures and sound go on without a hole. */
typedef struct {
    int64_t from, to;             /* first tick left out, first one recorded again (INT64_MAX = not known yet) */
    int64_t sum;                  /* ticks left out up to and including this one (while open: before it) */
    int64_t a_end, a_from;        /* sound: the recording's sample it stops at; the offered sample it goes on with */
} rec_cut;

struct mc_output {
    mc_cc608 *cc;                 /* 3.0.2 (#143): CEA-608 closed captions (H.264 only); NULL = off */
    mc_output_config cfg;
    char *url, *format, *vcodec;
    mc_status_cb status_cb;
    void *user;
    int is_network;

    pthread_t thread;
    pthread_mutex_t lock;
    pthread_cond_t cond;
    atomic_int stop;
    atomic_int abort_io;

    /* where frames wait, for "which part is the limit" (3.0.2). Plain counters; stage says what the thread is in. */
    atomic_int stage;             /* 0 waiting / not scheduled, 1 encoding, 2 writing (disk, network, replay store) */
    int64_t t_drop[3], t_queue_max, t_enc_max, t_mux_max, t_wake_max, t_enc_sum, t_mux_sum, t_n, t_mux_now;
    int64_t t_drop_first_us, t_drop_last_us;
    /* 3.0.2, lock: every picture by its number, in and out (see mc_output_stats.frames_lost) */
    int64_t c_in, c_out;          /* newest tick handed over / newest picture out of the encoder (this session) */
    int64_t c_skipped;            /* given up before they were handed over (mc_output_skipped) */
    int64_t c_unpushed, c_hole, c_after;   /* never handed over / missing in the encoder's output / lost behind it */
    int was_up;
    atomic_int way_hold;          /* Replay: this camera is shown near its newest picture, keep its encoder open */
    _Atomic int64_t way_us;       /* when it last made way (0 = caught up) */
    atomic_int way_closed;        /* its encoder is closed now */
    int way_in, way_held;         /* output thread: counted in g_way_open / is an encoder that makes way at all */
    int64_t way_rep;              /* output thread: Replay's camera, its first encoder has opened */
    int64_t way_until;            /* output thread: not again before this time */
    int64_t t_way_max;            /* longest time without an encoder */
    /* 3.0.2: work on files nobody writes to any more (a delay segment that has aired, the finished half of a split recording)
       is done on its own thread: on the output thread the encoder waits for it, and a slow disk costs pictures. */
    pthread_mutex_t j_lock;
    pthread_cond_t j_cond;
    struct out_job *j_head, *j_tail;
    pthread_t j_thread;
    int j_running, j_busy, j_stop;
    /* 3.0.2: files are written on their own thread. A disk that stands still no longer stops the encoder: up to 5 s or 256 MB of
       encoded packets wait in order, together with "this file is the old one now" and "close it". That thread alone touches the
       muxers, checkpoints, the backup and going on on another disk; the output thread has a copy of the streams. */
    pthread_mutex_t w_lock;
    pthread_cond_t w_work, w_room;
    struct wq_item *w_head, *w_tail;
    pthread_t w_thread;
    int w_running, w_busy, w_end;
    int64_t w_bytes, w_oldest_us;          /* waiting or being written; since when the oldest of them (0 = none) */
    _Atomic int64_t disk_us;               /* last time a picture had to wait here because the disk took nothing (0 = not behind) */
    void *way_place;                       /* way_hold_place: that short-lived session (VTCompressionSessionRef), output thread only */
    int way_tries;                         /* connection attempts in a row that failed (output thread) */
    int64_t way_last_us;                   /* when it last asked Replay to make way (output thread) */
    atomic_int w_err, w_drop;              /* the recording failed for good / stopped, and the disk took nothing for a minute: leave the rest out */
    _Atomic int64_t stop_us, w_behind_max;
    _Atomic int64_t moved_us, end_bytes;   /* last time something was written; after the stop: held by the delay, not written yet */
    struct mc_output *fin_next;            /* g_ends_lock: in the list of those being completed */
    struct osession_s *w_cur;              /* lock: the file recorded into now (not one a split has ended) */
    char *spill_req; atomic_int spill_busy;        /* lock: "go on there", from the write thread's free space check */
    // queues (lock)
    vslot vq[VQ_ROOM];           // more than VQ_SLOTS: shared encode only
    int vq_head, vq_count, vq_cap;
    unsigned shed_n;
    _Atomic int way_engine;      /* 1 << the video engine it is on, 0 = not known (Replay, ProRes, CPU) */
    int64_t t_shed;
    int giving_way;
    mc_audio_fifo afifo;
    mc_audio_fifo xfifo[MC_MAX_XTRACKS];   // multitrack: written/read in lockstep with afifo
    int nx;                                // extra tracks in use
    // Audio frames the FIFO dropped (oldest) while the encoder was stalled. Audio timestamps are a running
    // sample count, so they must skip the same amount — otherwise all later audio plays early by that
    // much, adding up with every stall (permanent lip-sync error until a reconnect).
    int64_t audio_dropped;
    int need_sync;       // next pushed video frame re-anchors timestamps
    int accepting;       // accept frames/audio
    int64_t base_tick;
    /* 3.0.7: pause (mc_output_pause). Everywhere ticks stay the program's; only o_pts() leaves the pauses out. lock. */
    atomic_int paused;
    rec_cut *cuts; int ncut, cutcap;
    int a_cut;                    /* the first one the sound has not passed */
    int64_t a_seen, a_in;         /* samples offered / taken since base_tick */
    int cut_wait;                 /* since the pause no picture has been recorded yet */
    int cut_key;                  /* the first picture after it has to be a keyframe */
    int cut_save;                 /* what came before it still has to be brought into the file (cut_due) */
    int cut_first;                /* it was paused before its first picture */
    int64_t sh_pd, sh_pl;         /* cut_wait: the shared queue's losses when the pause began (share_drops) */

    // stats (lock)
    mc_output_stats stats;
    int64_t kbps_bytes, kbps_t0;
    /* a stream on a line slower than its rate (rate_follow); output thread but for net_kbps */
    int64_t srt_t0, srt_drop, srt_at[5], srt_given[5], srt_taken[5], srt_sent[5], srt_lost[5]; double srt_rtt; const void *srt_for; int srt_n, srt_bad, srt_good, srt_broke, srt_least, srt_said;       /* srt_look */
    int64_t net_t0, net_bytes, net_wait, net_since, rate_at, rate_up, rate_calm, rate_hold, key_at; int rate_line;
    atomic_int srt_leave;     /* SRT on a line too slow, sharing an encoder: needs its own to make less */
    atomic_int net_kbps;      /* what the line takes, while it takes less than it is given; 0 = it takes all */
    atomic_int srt_slow;      /* SRT: the line has been too slow for a second */
    int64_t line_said, line_good; int line_told;        /* output thread: when it was said that the line is too slow; that is what the user reads now, and since when it is good again */
    atomic_int net_slow;      /* ... and for half a second already */
    int rate_shown;           /* ... as the app was told */
    int rate_now;             /* kbit/s its own encoder makes instead of cfg.video_kbps, 0 = that */

    int64_t io_deadline_us;
    pthread_mutex_t srt_lock;
    mc_srt *srt_live;

    // broadcast delay (output thread only, except dump_req)
    struct dq_ent *dq;        // FIFO of held packets (in RAM or spooled to disk)
    int dq_head, dq_count, dq_cap;
    atomic_int dump_req;
    int delay_off;            // set after a dump: no delay until restart
    // Held packets survive a network reconnect (before, a 2 s drop threw the whole delay away and
    // viewers got the full delay again as dead air). The output timeline continues across sessions.
    int64_t outage_us;        // wall time the connection was lost while packets were held (0 = none)
    int64_t content_end_us;   // end of the timeline produced so far (µs, incl. ts_offset_us)
    int64_t ts_offset_us;     // added to every new session's timestamps

    struct osession_s *old;   // files a split has ended that still have held packets (output thread)

    // disk spool for long delays (cfg.delay_dir): packets go into ~1-minute segment files
    char *spool_dir;          // our own subfolder, removed on close
    int spool_failed;         // could not create/write → new packets stay in RAM
    int w_fd, w_seg, r_fd, r_seg, low_seg;
    int64_t w_off, w_seg_t0;
    int64_t disk_bytes;       // bytes currently held on disk
    uint8_t *rbuf; int rbuf_cap;

    // "New file every N min" (mc_output_split): requested path, taken by the output thread (lock)
    char *split_req;
    char *cur_path;           // file being written now (lock), see mc_output_current_file

    // recording safety (files): backup mirror + continue on another disk
    char *mirror_dir, *spill_dir;   // owned copies of cfg.mirror_dir / cfg.spill_dir (NULL = off)
    char *backup_path;        // mirror file being written now (lock)
    char warning[256];        // last safety warning (lock)
    atomic_int tap_on; pthread_mutex_t tap_lock; mc_packet_tap tap_cb; void *tap_user;     /* mc_output_tap */
    int cbr_fallback;         // CBR was requested but the encoder refused it (capped VBR instead)
    int spill_split;          // the pending split is a "disk full" spill (output thread)
    int spill_warned;         // "low space, nowhere to continue" already reported (output thread)

    /* Shared encode (option): this output's pictures go to an encoder several outputs share, and its packets come back in pk.
       sh = NULL: off, or an encoder of its own; then nothing below is used. lock, unless said otherwise. */
    mc_share *sh;             // set and cleared by the output thread, under the lock
    mc_share *fan;            // the shared encoder's own mc_output only: where write_packets hands the packets
    pk_ent *pk; int pk_cap, pk_head, pk_n; int64_t pk_bytes;
    _Atomic int64_t net_from;     /* a stream: since when the packet being written now is on its way, 0 = none is */
    int stand; int64_t stood_us; int stood_n, stood_top; _Atomic int64_t dq_due;           /* lock: pk_stands; since when, or when it last got nearer, and how many waited then */
    int64_t late_us;              /* output thread: so old is what is written now (a shared encoder's, after the line stood still) */
    int pk_wait;              // takes nothing before a keyframe
    int sh_slow;              // leaves because this queue was full: first what is in it, with its sound
    int64_t sh_end;           // no picture of the shared encoder from this tick on
    int64_t sh_cut;           // a split: the picture that begins the next file, < 0 = none
    int64_t sh_key;           // the picture this output can begin with
    int64_t sh_d0, sh_l0;     // the shared queue's losses when this output began
    int sh_skip;              // pictures given up (mc_output_skipped) since the last one handed over
    atomic_int sh_leave;      // goes on with an encoder of its own
    int sh_never;             // output thread: has left a shared encoder in this run
    mc_share *sh_back;        // output thread: the shared encoder it left, while that still has pictures this output did not get
    int64_t sh_got;           // output thread: the last one it took from there
    int64_t sh_catch;         // lock: behind since it left a shared encoder that failed (0 = not any more); more pictures may wait then
    atomic_int sh_moved;      // its source was changed since it was started: share_key says something else now
};

typedef struct dq_ent {
    AVPacket *mem;            // packet in RAM, or NULL when on disk
    AVRational tb;            // time base of the session that produced it
    int64_t release;          // wall time (us) it may go out
    int64_t off, pts, dts, duration;
    int size, seg, stream_index, flags;
    struct osession_s *old;   // the file it belongs to when a split has ended that one; NULL = the file recorded now
} dq_ent;

struct osession_s;
static int way_kind(const mc_output *o);
static int way_ask(mc_output *o);
static void way_done(mc_output *o, struct osession_s *s, int asked);
static void way_count(mc_output *o, int on);
static void way_gone(const mc_output *o);
static int way_make(mc_output *o, struct osession_s *s);
#define WAY_FIRST_PTS (-(1LL << 30))      /* the picture way_first sends: never written */
typedef struct osession_s {
    AVFormatContext *oc;
    AVCodecContext *venc, *aenc;
    AVBSFContext *vbsf;        // h264_metadata: writes the frame rate into the SPS (VideoToolbox leaves it out)
    AVStream *vst, *ast;
    struct SwsContext *sws;
#ifdef __APPLE__
    VTPixelTransferSessionRef xfer;   // BGRA → NV12/sv22 for VideoToolbox
    CVPixelBufferPoolRef yuv_pool;
#endif
    int64_t audio_pts;
    mc_srt *srt;
    float *achunk;
    int achunk_frames;
    AVCodecContext *xenc[MC_MAX_XTRACKS];
    AVStream *xst[MC_MAX_XTRACKS];
    int64_t xpts[MC_MAX_XTRACKS];
    float *xchunk;
    int rate_seen;
    int rate_set;                           // rate_follow: what its encoder was told last, 0 = the full rate
    int64_t last_dts[2 + MC_MAX_XTRACKS];   // per stream, muxer time base (INT64_MIN = none yet)

    /* Seamless file split: the encoders keep running; at a forced keyframe the muxer switches files.
       Video packets before the cut still go to the old file (`prev`, which keeps the old muxer and its
       own audio encoders until the old audio reaches the cut sample), later ones to the new file with
       timestamps rebased by `v_off`. Audio is cut sample-exactly on the same instant: the old audio
       encoder gets the samples up to cut_a (last frame may be short) and is flushed, a fresh encoder
       starts the new file at pts 0, so each file has its own clean AAC priming. */
    int64_t v_off;            // video pts (encoder time base) where this file starts
    int64_t atl;              // audio timeline: samples taken from the FIFO (incl. dropped) since sync
    struct osession_s *prev;  // old file being finished after a split, or NULL
    int64_t cut_v, cut_a;     // split point: video pts / audio timeline sample
    int prev_vdone, prev_adone;
    int64_t prev_t0;          // when the split started (gives up waiting for audio that stopped)
    char *split_pending;      // requested path, waiting for a frame that is not behind the audio
    int force_key;            // next video frame is encoded as a keyframe
    /* Pictures nobody wants, sent only to push the real ones out of the encoder (venc_push_out): `blank` = one is going in now. The
       encoder's own numbers count them, the recording's do not. */
    int blank, blank_out;     // blank_out: one of the newest row has come out
    int64_t v_sent, v_came;   // the recording's number after the newest picture that went in / came out
    int64_t pad;              // numbers used up by such pictures that are long gone
    struct { int64_t from, to; } skip[8]; int nskip;        // the later ones, in the encoder's numbers
    int split_waits;          // frames the pending split waited for the audio to catch up

    /* Recording safety (files only). Packets are written to the main file and, when a backup folder is
       set, the same packets to a mirror muxer (moc). About once a second, right before a video keyframe,
       a checkpoint drains both muxers (fragment + avio flush) and records the good file size. Packets
       since the last checkpoint are kept (refs, only with a spill folder): if the main file fails, it is
       truncated to its last good size and either the mirror takes over as the main file, or a new file in
       the spill folder starts with the kept packets — nothing written since the checkpoint is lost. */
    char *path;               // main file path
    int64_t base_us;          // subtracted from timestamps written to the main file (spill file taking over
                              // mid-stream starts at 0); INT64_MIN = take it from the next packet
    int64_t good;             // main file size at the last good checkpoint
    AVFormatContext *moc;     // backup (mirror) muxer with the same streams, or NULL
    char *mpath;
    int64_t m_good;
    int64_t ck_us; int ck_n;            // timeline time of the last checkpoint (INT64_MIN = none yet)
    struct kpkt *keep;        // packets written since the last checkpoint (spill replay)
    int nkeep, ckeep;
    int is_prev;              // old file being finished after a split
    int nheld;                // old file: packets of it still held by the broadcast delay
    struct osession_s *next_old;
    int64_t tc; int timed;    // timecode: the frame of the day of this file's time 0, plus 1 (0 = none); looked up
    struct osession_s *w;     // what the write thread has of this file (oc here is then only a copy of its streams)
    int vi;                   // in such a part: index of the video stream
    int heard;                // sound has been written to this file
    int64_t v_us;             // time of its newest picture
    int fresh, m_fresh;       // the file / its backup did not exist before this output made it
    int has_tb; AVRational tbs[2 + MC_MAX_XTRACKS];         // and the time bases its packets come in
    AVFormatContext **dead; int ndead;        // files that failed: closed, but their streams are still looked at (sink_abandon)
    // Delay dump: the content skipped by a dump is cut out of the timeline. Subtracted (µs, converted to
    // each stream's time base) from every packet written after the dump, so receivers and files see a
    // continuous timeline instead of a multi-second jump.
    int64_t dump_off_us;
    int sh_gen;                                                     // shared encode: whose packets these are (mc_share.gen)
    AVCodecParameters *shpar; AVRational shtb, shfr; int shgh;      // shared encode: what venc would say (venc is NULL then)
} osession;
static void share_fan(mc_share *sh, int gen, const AVPacket *pkt);
static int share_attach(mc_output *o, osession *s, int gh, int skip);
static mc_share *share_part(mc_output *o);
static int share_room(const mc_output_config *c);
static void share_release(mc_share *sh);
static void share_watch(mc_share *sh, int alive);
static void *share_next(mc_output *o, int64_t *tick);
static void pk_clear(mc_output *o);

static void apply_dump_off(const osession *s, AVPacket *p, AVRational tb) {
    if (!s->dump_off_us) return;
    int64_t off = av_rescale_q(s->dump_off_us, AV_TIME_BASE_Q, tb);
    if (p->pts != AV_NOPTS_VALUE) p->pts -= off;
    if (p->dts != AV_NOPTS_VALUE) p->dts -= off;
}

static void open_timing_bsf(mc_output *o, osession *s);

typedef struct kpkt { AVPacket *p; AVRational tb; } kpkt;

/* Writes one packet; drops one whose dts doesn't move forward. That only happens at the seam between
   packets held across a reconnect and the new session's first audio (encoder priming overlaps), and a
   muxer error there would drop the connection again. */
static int file_write(mc_output *o, osession *s, AVPacket *p);

/* A picture that came out of the encoder and still does not reach the file or the stream. */
static void lost_after(mc_output *o) {
    pthread_mutex_lock(&o->lock);
    o->c_after++;
    pthread_mutex_unlock(&o->lock);
}

static int mux_write_now(mc_output *o, osession *s, AVPacket *p);
static int mux_write(mc_output *o, osession *s, AVPacket *p) {
    int was = atomic_exchange(&o->stage, 2);
    int64_t t = mc_now_us();
    if (o->is_network) atomic_store(&o->net_from, t);
    int r = mux_write_now(o, s, p);
    atomic_store(&o->net_from, 0);
    if (o->is_network && mc_now_us() - t > 50000) atomic_store(&o->disk_us, mc_now_us());    /* give_way: behind because of this until the queue is short again */
    int64_t took = mc_now_us() - t; o->t_mux_now += took;
    if (took > o->t_mux_max) o->t_mux_max = took;       /* sound too: write_max missed a line that stood still at a packet of sound */
    atomic_store(&o->stage, was);
    return r;
}

/* After each packet that went out: `us` = how long the line made it wait. A line that takes all hardly ever does. */
static int net_full(const mc_output *o) { return o->cfg.video_kbps + (o->cfg.audio_kbps > 0 ? o->cfg.audio_kbps : 160) * (1 + o->nx); }
static void net_note(mc_output *o, int64_t bytes, int64_t us) {
    int64_t now = mc_now_us();
    if (!o->net_t0) o->net_t0 = now - us;
    o->net_bytes += bytes; o->net_wait += us;
    int64_t t = now - o->net_t0;
    if (t < 250000) return;
    int kbps = (int)(o->net_bytes * 8000 / t), slow = o->net_wait * 10 >= t * 7 && kbps > 0;
    atomic_store(&o->net_kbps, slow ? kbps : 0);
    if (!slow || kbps * 100LL >= net_full(o) * 97LL) o->net_since = 0;          /* taking more than that: it catches up by itself */
    else if (!o->net_since) o->net_since = now;
    atomic_store(&o->net_slow, o->net_since && now - o->net_since >= 500000);
    o->net_t0 = now; o->net_bytes = o->net_wait = 0;
}

static void srt_look(mc_output *o, osession *s, int64_t now);
static int rate_least(const mc_output *o) { return o->cfg.video_kbps / 8; }
static int wq_put(mc_output *o, osession *w, AVPacket *p);
static int mux_write_now(mc_output *o, osession *s, AVPacket *p) {
    int i = p->stream_index;
    if (i >= 0 && i < (int)(sizeof(s->last_dts) / sizeof(s->last_dts[0])) && p->dts != AV_NOPTS_VALUE) {
        if (s->last_dts[i] != INT64_MIN && p->dts <= s->last_dts[i]) {
            if (s->vst && i == s->vst->index) lost_after(o);
            return 0;
        }
        s->last_dts[i] = p->dts;
    }
    if (s->w) return wq_put(o, s->w, p);
    if (!o->is_network) return file_write(o, s, p);
    return av_interleaved_write_frame(s->oc, p);
}

static void afifo_clear_all(mc_output *o) {
    mc_afifo_clear(&o->afifo);
    o->audio_dropped = 0;
    for (int i = 0; i < o->nx; i++) mc_afifo_clear(&o->xfifo[i]);
    o->ncut = o->a_cut = o->cut_wait = o->cut_key = o->cut_save = 0;       /* a new time 0 */
    o->a_seen = o->a_in = 0;
}

/* -- pauses; lock held -- */
/* The recording's picture number of a program tick. In a pause: the last picture before it. */
static int64_t o_pts(const mc_output *o, int64_t tick) {
    for (int i = o->ncut - 1; i >= 0; i--) {
        const rec_cut *c = &o->cuts[i];
        if (tick >= c->to) return tick - o->base_tick - c->sum;
        if (tick >= c->from) return c->from - o->base_tick - (i ? o->cuts[i - 1].sum : 0) - 1;
    }
    return tick - o->base_tick;
}
/* The other way round. */
static int64_t o_tick(const mc_output *o, int64_t pts) {
    int64_t t = o->base_tick + pts;
    for (int i = 0; i < o->ncut && o->cuts[i].to != INT64_MAX && t >= o->cuts[i].from; i++) t += o->cuts[i].to - o->cuts[i].from;
    return t;
}
static int cut_has(const mc_output *o, int64_t tick) {
    for (int i = o->ncut - 1; i >= 0 && tick < o->cuts[i].to; i--) if (tick >= o->cuts[i].from) return 1;
    return 0;
}
/* The first picture after the last pause, or a later one. */
static int cut_over(const mc_output *o, int64_t tick) { return o->ncut > 0 && tick >= o->cuts[o->ncut - 1].to; }
static int64_t cut_sound(const mc_output *o, int64_t pts) { return av_rescale(pts, (int64_t)MC_AUDIO_RATE * o->cfg.fps_den, o->cfg.fps_num); }

// lock held
static void note_drop(mc_output *o) {       /* lock held */
    o->stats.frames_dropped++;
    int k = atomic_load(&o->stage);
    o->t_drop[k < 0 || k > 2 ? 0 : k]++;
    if (o->giving_way) k = atomic_load(&g_give_why[o->cfg.priority > 2 ? 2 : o->cfg.priority][o->giving_way - 1]);     // not its own doing
    if (k == 1) o->stats.lost_encode++; else if (k == 2) o->stats.lost_write++;
    o->t_drop_last_us = mc_now_us();
    if (!o->t_drop_first_us) o->t_drop_first_us = o->t_drop_last_us;
}

static void ask_way(int p, int e, int64_t now, int why, int keep) {
    /* another one that is further behind may have asked for more less than half a second ago */
    if (keep >= atomic_load(&g_give_keep[p][e]) || now >= atomic_load(&g_give_keep_until[p][e])) {
        atomic_store(&g_give_keep[p][e], keep);
        atomic_store(&g_give_keep_until[p][e], now + 500000);
    }
    atomic_store(&g_give_way[p][e], now + 500000);
    atomic_store(&g_give_why[p][e], why);
}

/* Lock held, once per pushed picture. 1 = leave this one out so a more important output keeps all of its own. */
static int give_way(mc_output *o) {
    int p = o->cfg.priority, q = o->vq_count, cap = o->fan || o->cfg.share_key ? vq_capacity(&o->cfg) : o->vq_cap;
    if (p < 0) return 0;                         /* offline render: waits for the encoder itself */
    int64_t now = mc_now_us();
    int low = cap / 4 > 4 ? cap / 4 : 4, high = cap / 2 > 6 ? cap / 2 : 6, last = cap * 3 / 4 > 8 ? cap * 3 / 4 : 8,
        most = cap * 7 / 8 > last ? cap * 7 / 8 : last;
    if (now - atomic_load(&g_way_last) < 1000000) { if (low < last) low = last; if (high < last) high = last; }      /* that passes by itself */
    /* Behind because of the disk: other outputs leaving pictures out would not help, and a stream would lose some for a
       recording's disk. Until the queue is short again, or 3 s after the disk went on (then it is the encoder). */
    int64_t disk = atomic_load(&o->disk_us);
    int calm = cap / 4 > 4 ? cap / 4 : 4;
    if (disk && (q < calm || now - disk > 3000000)) { atomic_compare_exchange_strong(&o->disk_us, &disk, 0); disk = 0; }
    int64_t way = atomic_load(&o->way_us);       /* Replay made way for another encoder: waiting for that is not falling behind */
    if (way && !atomic_load(&o->way_closed) && (q < calm || now - way > 3000000)) { atomic_store(&o->way_us, 0); way = 0; }
    /* A stream whose upload stands still: its queue fills, but nobody leaving pictures out makes the network faster (3.0.1: only the stream lost some). */
    int net = o->is_network && atomic_load(&o->stage) == 2;
    if (disk || way || net) q = 0;
    int why = atomic_load(&o->stage);
    /* Only outputs on the same engine can help: the other one has room of its own. 3 = not known */
    int mine = atomic_load(&o->way_engine), from = -1;
    if (!mine) mine = 3;
    for (int e = 0; e < 2; e++) if (mine >> e & 1) {
        /* One in two is not enough when both important ones share an engine with most of the others: the longer the queue, the more
           the less important leave out, so a stream loses nothing while they still have something to give. */
        if (p >= 1 && q >= low) ask_way(0, e, now, why, q >= last ? 8 : q >= high ? 4 : 2);
        if (p >= 2 && q >= high) ask_way(1, e, now, why, q >= last ? 8 : q >= (high + last) / 2 ? 4 : 2);
        if (p >= 3 && q >= most) ask_way(2, e, now, why, 2);
    }
    if (p >= 3) return 0;
    for (int e = 0; e < 2; e++) if ((mine >> e & 1) && now < atomic_load(&g_give_way[p][e])) from = e;
    if (from < 0) return 0;
    if (++o->shed_n % (unsigned)atomic_load(&g_give_keep[p][from]) == 0) return 0;
    o->t_shed++;
    o->giving_way = from + 1;
    note_drop(o);
    o->giving_way = 0;
    return 1;
}

/* Replay: 1 = keep the encoder open (way_* above). Any thread. */
void mc_output_hold(mc_output *o, int on) { if (o) atomic_store(&o->way_hold, on); }

static void share_reprioritize(mc_output *o);
/* Any thread. From the next picture on; what is queued already stays, so the change itself loses nothing. */
void mc_output_set_priority(mc_output *o, int priority) {
    if (!o) return;
    pthread_mutex_lock(&o->lock);
    if (o->cfg.priority >= 0 && priority >= 0) o->cfg.priority = priority;
    pthread_mutex_unlock(&o->lock);
    if (o->cfg.share_key) share_reprioritize(o);
}

static void vq_drop_head(mc_output *o) {
    vslot *v = &o->vq[o->vq_head];
    if (v->pb) held_add(&o->cfg, -1);
    pb_release(v->pb);
    v->pb = NULL;
    o->vq_head = (o->vq_head + 1) % o->vq_cap;
    o->vq_count--;
}

// lock held
static void vq_clear(mc_output *o) {
    while (o->vq_count > 0) vq_drop_head(o);
}
/* An output that failed for good takes nothing any more: its pictures (up to 250 MB) count against the others' queues until it is closed. */
static void drop_left(mc_output *o) {
    pthread_mutex_lock(&o->lock);
    vq_clear(o);
    pthread_mutex_unlock(&o->lock);
}

static void ostatus(mc_output *o, int state, const char *fmt, ...) {
    char buf[1024];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    pthread_mutex_lock(&o->lock);
    o->stats.state = state;
    pthread_mutex_unlock(&o->lock);
    if (o->status_cb) o->status_cb(o->user, state, buf);
}

/* 2.9.5 (#124): FFmpeg error lines logged on this output thread since the connect began (mc_log.c). */
static __thread char t_avlog[400];
void mc_output_note_av_error(const char *line) {
    size_t have = strlen(t_avlog), add = strlen(line);
    if (have + add + 4 >= sizeof t_avlog) { t_avlog[0] = 0; have = 0; }   /* keep the newest */
    if (add >= sizeof t_avlog - 4) return;
    if (have) { memcpy(t_avlog + have, " · ", 4); have += strlen(" · "); }
    memcpy(t_avlog + have, line, add + 1);
}

/* "<class>\n<raw>" when the class is known, else `raw` alone (the app shows the first line, the rest on hover). */
static void stream_err_msg(mc_output *o, char *err, size_t errlen, const char *raw, int averr, int stage, double secs) {
    int deadline = averr == MC_SE_AVERROR_EXIT && !atomic_load(&o->abort_io) && !atomic_load(&o->stop);
    int c = o->is_network ? mc_stream_err_class(o->url, averr, t_avlog, deadline, stage, secs) : MC_SE_NONE;
    const char *t = mc_stream_err_text(c);
    if (!t) { snprintf(err, errlen, "%s", raw); return; }
    if (t_avlog[0]) snprintf(err, errlen, "%s\n%s · %s", t, raw, t_avlog);
    else snprintf(err, errlen, "%s\n%s", t, raw);
}

static int ointerrupt(void *opaque) {
    mc_output *o = (mc_output *)opaque;
    if (atomic_load(&o->abort_io)) return 1;
    if (o->io_deadline_us && mc_now_us() > o->io_deadline_us) return 1;
    return 0;
}

static const char *guess_format(const char *url) {
    if (strncmp(url, "rtmp://", 7) == 0 || strncmp(url, "rtmps://", 8) == 0) return "flv";
    if (strncmp(url, "srt://", 6) == 0 || strncmp(url, "udp://", 6) == 0 || strncmp(url, "rtp://", 6) == 0)
        return "mpegts";
    return NULL;  // decide by extension
}

static void set_color(AVCodecContext *c) {
    c->color_range = AVCOL_RANGE_MPEG;
    c->colorspace = AVCOL_SPC_BT709;
    c->color_primaries = AVCOL_PRI_BT709;
    c->color_trc = AVCOL_TRC_BT709;
}

/* "prores" = 422 standard; "prores_proxy" / "prores_lt" / "prores_hq" pick the ProRes profile. */
static int is_prores_name(const char *vc) { return vc && strncmp(vc, "prores", 6) == 0; }
static const char *prores_profile(const char *vc) {
    if (vc && strcmp(vc, "prores_proxy") == 0) return "proxy";
    if (vc && strcmp(vc, "prores_lt") == 0) return "lt";
    if (vc && strcmp(vc, "prores_hq") == 0) return "hq";
    return "standard";
}

/* QC, HONGMIX_QC_HW=<file>: asks the open VideoToolbox session itself whether it is a hardware encoder. FFmpeg does not say;
   the session is the third field of its private data (VTEncContext, FFmpeg 9.0.2), checked by type before it is used. */
static void qc_note_encoder(const mc_output *o, const AVCodecContext *c, const char *name) {
    const char *path = getenv("HONGMIX_QC_HW");
    if (!path) return;
    char hw[24] = "software (FFmpeg)", id[128] = "";
    if (strstr(name, "videotoolbox")) {
        const struct { const void *cls; enum AVCodecID codec; VTCompressionSessionRef session; } *v = c->priv_data;
        snprintf(hw, sizeof(hw), "unknown");
        if (v && v->codec == c->codec_id && v->session && CFGetTypeID(v->session) == VTCompressionSessionGetTypeID()) {
            CFTypeRef b = NULL, e = NULL;
            if (VTSessionCopyProperty(v->session, kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder, NULL, &b) == 0 && b)
                snprintf(hw, sizeof(hw), "%s", CFGetTypeID(b) == CFBooleanGetTypeID() && CFBooleanGetValue(b) ? "hardware" : "software");
            if (VTSessionCopyProperty(v->session, kVTCompressionPropertyKey_EncoderID, NULL, &e) == 0 && e && CFGetTypeID(e) == CFStringGetTypeID())
                CFStringGetCString(e, id, sizeof(id), kCFStringEncodingUTF8);
            if (b) CFRelease(b);
            if (e) CFRelease(e);
        }
    }
    FILE *f = fopen(path, "a");
    if (f) fprintf(f, "%s %s %dx%d %s %s\n", o->is_network ? "stream" : "file", name, c->width, c->height, hw, id), fclose(f);
}

/* The most a stream's hardware encoder may make in one second. The encoder stays about a third below its limit, so with the limit at
   the set rate only 60-70 % of it was sent. */
static int64_t stream_cap(int64_t br) {
    static int pct = -1;
    if (pct < 0) { const char *q = getenv("HONGMIX_QC_STREAMCAP"); pct = q ? atoi(q) : 150; if (pct < 100 || pct > 400) pct = 150; }
    return br * pct / 100;
}

static AVCodecContext *try_open_video(mc_output *o, const char *name, const enum AVPixelFormat *fmts,
                                      int global_header) {
    const AVCodec *codec = avcodec_find_encoder_by_name(name);
    if (!codec) return NULL;
    int fps_num = o->cfg.fps_num, fps_den = o->cfg.fps_den;
    int gop = o->cfg.keyint_frames > 0 ? o->cfg.keyint_frames : (2 * fps_num + fps_den - 1) / fps_den;
    for (int i = 0; fmts[i] != AV_PIX_FMT_NONE; i++) {
        AVCodecContext *c = avcodec_alloc_context3(codec);
        if (!c) return NULL;
        c->width = o->cfg.width;
        c->height = o->cfg.height;
        c->time_base = (AVRational){fps_den, fps_num};
        c->framerate = (AVRational){fps_num, fps_den};
        c->sample_aspect_ratio = (AVRational){1, 1};
        c->pix_fmt = fmts[i];
        if (fmts[i] == AV_PIX_FMT_VIDEOTOOLBOX) {
            // frames are CVPixelBuffers; sw_pix_fmt only tells vtenc which profile/codec variant to use
            // 3.0.7: ProRes gets the format its encoder works in. From 2vuy it converted every picture once more, on the GPU with a queue
            // of its own per encoder; the first job of those new queues waited up to 131 ms and held Program up (9 pictures at a Replay start).
            c->sw_pix_fmt = strstr(name, "prores") ? AV_PIX_FMT_P216 : AV_PIX_FMT_NV12;
        }
        c->gop_size = gop;
        c->max_b_frames = 0;
        set_color(c);
        AVDictionary *opts = NULL;
        int is_prores = strstr(name, "prores") != NULL;
        // video_kbps < 0 = constant quality (VideoToolbox 1–100, Apple Silicon): intra-only replay
        // otherwise undershoots its bitrate target and looks soft (measured: 35 → 25 Mb/s).
        int cq = !is_prores && o->cfg.video_kbps < 0 && strstr(name, "videotoolbox") ? -o->cfg.video_kbps : 0;
        if (cq > 0) {
            c->flags |= AV_CODEC_FLAG_QSCALE;
            c->global_quality = FF_QP2LAMBDA * (cq > 100 ? 100 : cq);
        } else if (!is_prores) {
            int64_t kb = o->cfg.video_kbps > 0 ? o->cfg.video_kbps : (o->cfg.video_kbps < 0 ? 40000 : 6000);
            int64_t br = kb * 1000;
            c->bit_rate = br;
            c->rc_max_rate = br;
            c->rc_buffer_size = (int)(br * (o->is_network ? 1 : 2));
            /* 3.0.2: files of H.264 / HEVC recordings and MultiCorder. With the 1-second limit equal to the average, only about 70 % of
               the set rate was written, and at 4K the encoder also fell behind. Up to 1080p the limit is 1.5 x the rate; above that there
               is none. Replay (packet_cb) keeps the limit. */
            if (!o->is_network && !o->cfg.packet_cb && !o->cfg.cbr) {
                if ((int64_t)o->cfg.width * o->cfg.height > 1920 * 1088) c->rc_max_rate = 0, c->rc_buffer_size = 0;
                else if (br < 1000000000) c->rc_max_rate = br + br / 2, c->rc_buffer_size = (int)(2 * (br + br / 2) < INT32_MAX ? 2 * (br + br / 2) : INT32_MAX);
            }
            /* 3.0.6: streams too. YouTube got 6 of the 9 Mbit/s that were set. */
            /* Constant rate too: with the limit at the rate itself Apple silicon made 67 % of it. */
            if (o->is_network && !o->cfg.packet_cb && strstr(name, "videotoolbox")) c->rc_max_rate = stream_cap(br);
            if (!o->is_network && getenv("HONGMIX_QC_NOCAP")) c->rc_max_rate = 0, c->rc_buffer_size = 0;
            if (o->cfg.cbr && !o->cbr_fallback) c->rc_min_rate = br;
        }
        int want_cbr = o->cfg.cbr && !o->cbr_fallback && cq == 0 && !is_prores;
        if (global_header) c->flags |= AV_CODEC_FLAG_GLOBAL_HEADER;
        if (strstr(name, "videotoolbox")) {
            /* 3.0.2: "realtime" was 1. On a busy Mac that made the hardware encoder slower (4 Replay cameras + 2
               H.264: up to 200 ms per picture, frames lost); left unset it took at most 48 ms. -1 = unset. */
            av_dict_set(&opts, "realtime", "-1", 0);
            if (!is_prores) av_dict_set(&opts, "prio_speed", "1", 0);
            av_dict_set(&opts, "allow_sw", "1", 0);
            if (strstr(name, "h264")) av_dict_set(&opts, "profile", "high", 0);
            if (is_prores) av_dict_set(&opts, "profile", prores_profile(o->vcodec), 0);
            if (want_cbr) av_dict_set(&opts, "constant_bit_rate", "1", 0);
        } else if (strcmp(name, "libx264") == 0) {
            av_dict_set(&opts, "preset", "veryfast", 0);
            if (o->is_network) av_dict_set(&opts, "tune", "zerolatency", 0);
            av_dict_set(&opts, "profile", "high", 0);
            if (want_cbr) av_dict_set(&opts, "nal-hrd", "cbr", 0);
        } else if (strcmp(name, "libx265") == 0) {
            av_dict_set(&opts, "preset", "veryfast", 0);
        } else if (strcmp(name, "prores_ks") == 0) {
            av_dict_set(&opts, "profile", prores_profile(o->vcodec), 0);
        }
        int ret = avcodec_open2(c, codec, &opts);
        av_dict_free(&opts);
        if (ret >= 0) { qc_note_encoder(o, c, name); return c; }
        if (want_cbr) {
            // This Mac/encoder can't do hardware CBR: same encoder as capped VBR (reported once opened).
            avcodec_free_context(&c);
            o->cbr_fallback = 1;
            return try_open_video(o, name, fmts, global_header);
        }
        if (cq > 0) {
            // Constant quality unsupported (older macOS / Intel): same encoder, fixed bitrate.
            avcodec_free_context(&c);
            c = avcodec_alloc_context3(codec);
            if (!c) return NULL;
            c->width = o->cfg.width; c->height = o->cfg.height;
            c->time_base = (AVRational){fps_den, fps_num};
            c->framerate = (AVRational){fps_num, fps_den};
            c->sample_aspect_ratio = (AVRational){1, 1};
            c->pix_fmt = fmts[i];
            if (fmts[i] == AV_PIX_FMT_VIDEOTOOLBOX) c->sw_pix_fmt = AV_PIX_FMT_NV12;
            c->gop_size = gop; c->max_b_frames = 0;
            set_color(c);
            c->bit_rate = c->rc_max_rate = (int64_t)cq * 900 * 1000;   // q65 ≈ 58 Mb/s ceiling
            c->rc_buffer_size = (int)(c->bit_rate * 2);
            if (global_header) c->flags |= AV_CODEC_FLAG_GLOBAL_HEADER;
            AVDictionary *o2 = NULL;
            av_dict_set(&o2, "realtime", "-1", 0);
            av_dict_set(&o2, "prio_speed", "1", 0);
            av_dict_set(&o2, "allow_sw", "1", 0);
            if (strstr(name, "h264")) av_dict_set(&o2, "profile", "high", 0);
            ret = avcodec_open2(c, codec, &o2);
            av_dict_free(&o2);
            if (ret >= 0) return c;
        }
        avcodec_free_context(&c);
    }
    return NULL;
}

/* HEVC in MP4/MOV: FFmpeg writes "hev1" by default, which QuickTime, Finder and other Apple apps refuse;
   "hvc1" (parameter sets in the sample description) opens everywhere. */
static void hevc_apple_tag(AVFormatContext *oc, AVStream *st) {
    if (!oc || !st || st->codecpar->codec_id != AV_CODEC_ID_HEVC || !oc->oformat) return;
    const char *n = oc->oformat->name;
    if (n && (strstr(n, "mp4") || strstr(n, "mov"))) st->codecpar->codec_tag = MKTAG('h', 'v', 'c', '1');
}

/* Video engines of this Mac: Max chips have 2, Ultra 4, the other M chips 1 (Apple's tech specs). 0 = not known. How macOS shares
   encoders out was measured with two, so only there does the app place them, has Replay make way, and lets one engine's outputs
   alone give way. With any other number macOS does the sharing, and every output gives way to a more important one. */
static int video_engines(void) {
    static _Atomic int known = -1;
    int n = atomic_load(&known);
    if (n >= 0) return n;
    char b[128] = "";
    n = 0;
#ifdef __APPLE__
    size_t z = sizeof b;
    if (sysctlbyname("machdep.cpu.brand_string", b, &z, NULL, 0) == 0 && !strncmp(b, "Apple M", 7)) n = strstr(b, "Ultra") ? 4 : strstr(b, "Max") ? 2 : 1;
#endif
    const char *qc = getenv("HONGMIX_QC_ENGINES");
    if (qc && *qc) n = atoi(qc);
    atomic_store(&known, n);
    return n;
}
/* What the Encoder Test found on this Mac with this macOS: 1 = two engines, shared out as way_pick expects; -1 = something else, so
   the app leaves it to macOS; 0 = not tested: the app places them, but does not rely on knowing which engine an output is on. */
static _Atomic int g_engines_checked;
void mc_output_engines_checked(int found) { atomic_store(&g_engines_checked, found); }
static int engines_checked(void) { return getenv("HONGMIX_QC_PLACED") ? atoi(getenv("HONGMIX_QC_PLACED")) : atomic_load(&g_engines_checked); }
int mc_output_places_encoders(void) { return video_engines() == 2 && engines_checked() >= 0; }
int mc_output_video_engines(void) { return video_engines(); }

/* The video engine's encoders only: ProRes has an engine of its own. */
static int way_kind(const mc_output *o) {
    if (!mc_output_places_encoders()) return 0;
    if (!o->cfg.hardware || !o->cfg.pixelbuffer_input) return 0;
    return !is_prores_name(o->vcodec);
}
#ifdef __APPLE__
static VTCompressionSessionRef way_hold(int w, int h, int fps) {      /* a session of this size, with one picture in it; fps 0 = not said */
    VTCompressionSessionRef v = NULL;
    if (VTCompressionSessionCreate(NULL, w, h, kCMVideoCodecType_HEVC, NULL, NULL, NULL, NULL, NULL, &v) || !v) return NULL;
    VTSessionSetProperty(v, kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse);
    if (fps > 0) { CFNumberRef n = CFNumberCreate(NULL, kCFNumberIntType, &fps); VTSessionSetProperty(v, kVTCompressionPropertyKey_ExpectedFrameRate, n); CFRelease(n); }
    CVPixelBufferRef pb = NULL;
    if (VTCompressionSessionPrepareToEncodeFrames(v) == 0 && VTCompressionSessionGetPixelBufferPool(v))
        CVPixelBufferPoolCreatePixelBuffer(NULL, VTCompressionSessionGetPixelBufferPool(v), &pb);
    if (!pb) CVPixelBufferCreate(NULL, (size_t)w, (size_t)h, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, NULL, &pb);
    if (pb) { VTCompressionSessionEncodeFrameWithOutputHandler(v, pb, CMTimeMake(0, 60), kCMTimeInvalid, NULL, NULL, ^(OSStatus st, VTEncodeInfoFlags f, CMSampleBufferRef b) { (void)st; (void)f; (void)b; }); CVPixelBufferRelease(pb); }
    mc_sleep_us(5000);
    return v;
}
static void way_hold_place(mc_output *o, int64_t px) {     /* at least this many pixels */
    int w = px <= 1280 * 720 ? 1280 : px <= 1920 * 1080 ? 1920 : 3840;
    o->way_place = way_hold(w, w * 9 / 16, 0);
}
static void way_free_place(mc_output *o) {
    VTCompressionSessionRef v = o->way_place;
    if (!v) return;
    o->way_place = NULL;
    VTCompressionSessionCompleteFrames(v, kCMTimeInvalid); VTCompressionSessionInvalidate(v); CFRelease(v);
}
#else
static void way_hold_place(mc_output *o, int64_t px) { (void)o; (void)px; }
static void way_free_place(mc_output *o) { (void)o; }
#endif
/* An iPad used as a screen (Sidecar) has an encoder of macOS's own on one engine. macOS weighs a session by pixels x expected
   pictures/s (none said = 30) and this one by 2.35 x the screen's pixels (2.30 and 2.36 on two iPads, M1 Max). So everything of ours
   went to the other engine, and with Replay that was too much for it: 40 % of its pictures lost. But while the iPad's picture moves, it
   really takes three quarters of its engine, so sharing out evenly is wrong as well when there is little to encode. Hence an idle
   session on the other engine, so that the iPad's engine counts three quarters of an HD encoder more than ours: the first goes to the
   other one, the second to the iPad's, and so on. macOS does not know that H.264 takes 1.4 x as much as HEVC, so with an iPad the heavier
   ones of those that start together go first (way_ask): H.264 1080p, H.264 720p, HEVC. In the order 1080p, 720p, 1080p both large ones
   met on one engine (measured: five of five starts lost pictures; large ones first: none). FFmpeg does not say how many pictures/s to expect:
   ours weigh their pixels.
   Whenever any session closes, macOS shares out all of those left again, in the order they were opened (measured, 11 of 11). So the
   idle one stays as it is while the iPad is there: exchanged for another one it would be the newest, too late to hold a place, and
   ours that ran all went to one engine (25 % of the pictures of two recordings lost). */
#define WAY_HD (1920 * 1080)
#define WAY_IPAD(px) ((px) * 235 / 100)
#define WAY_LEAD (WAY_HD * 3 / 4)
static struct { int64_t px, held, seq, held_seq; int engine, held_engine; } g_way_side;      /* g_way_lock; held = pixels of the screen the idle session is for, 0 = there is none */
/* g_way_lock held, an iPad is there or has just gone: which engine each one is on now, by macOS's own rule. */
static void way_again(void) {
    int64_t all[2] = {0}, last = 0;
    int first = 1;                           /* the oldest one's */
    for (int k = 0;; k++) {
        int64_t seq = INT64_MAX, px = 0;
        int *to = NULL;
        if (g_way_side.px > 0 && g_way_side.seq > last) { seq = g_way_side.seq; px = WAY_IPAD(g_way_side.px); to = &g_way_side.engine; }
        if (g_way_side.held > 0 && g_way_side.held_seq > last && g_way_side.held_seq < seq) { seq = g_way_side.held_seq; px = WAY_IPAD(g_way_side.held) - WAY_LEAD; to = &g_way_side.held_engine; }
        for (size_t i = 0; i < sizeof g_way_on / sizeof g_way_on[0]; i++)
            if (g_way_on[i].who && g_way_on[i].seq > last && g_way_on[i].seq < seq) { seq = g_way_on[i].seq; px = g_way_on[i].px; to = &g_way_on[i].engine; }
        if (!to) break;
        *to = k == 0 || all[0] == all[1] ? first : all[0] > all[1];
        all[*to] += px;
        last = seq;
    }
    for (size_t i = 0; i < sizeof g_way_on / sizeof g_way_on[0]; i++)
        if (g_way_on[i].who) atomic_store(&((mc_output *)g_way_on[i].who)->way_engine, engines_checked() > 0 ? 1 << g_way_on[i].engine : 0);
}
/* Before one of ours opens (g_way_busy is its own, g_way_lock is not held), and when the iPad has gone. */
static void way_side_place(void) {
#ifdef __APPLE__
    static pthread_mutex_t one = PTHREAD_MUTEX_INITIALIZER;
    static VTCompressionSessionRef on;
    pthread_mutex_lock(&one);
    pthread_mutex_lock(&g_way_lock);
    int64_t px = g_way_side.px, on_it[2] = {0};
    if (px > 0) way_again();
    for (size_t i = 0; i < sizeof g_way_on / sizeof g_way_on[0]; i++) if (g_way_on[i].who) on_it[g_way_on[i].engine] += g_way_on[i].px;
    int same = px == g_way_side.held;
    /* it would go to the iPad's own engine: ours already outweigh it on the other one, and the next goes to the iPad's by itself */
    int no = px > 0 && on_it[!g_way_side.engine] + WAY_HD / 4 >= on_it[g_way_side.engine] + WAY_IPAD(px);
    pthread_mutex_unlock(&g_way_lock);
    if (!same) {
        if (on) { VTCompressionSessionCompleteFrames(on, kCMTimeInvalid); VTCompressionSessionInvalidate(on); CFRelease(on); on = NULL; }
        int fps = (int)((WAY_IPAD(px) - WAY_LEAD) * 30 / WAY_HD);
        if (px > 0 && !no && fps > 0) on = way_hold(1920, 1080, fps);
        pthread_mutex_lock(&g_way_lock);
        g_way_side.held = on ? px : 0; g_way_side.held_seq = ++g_way_seq;
        way_again();                         /* one more or one less: all are shared out again */
        pthread_mutex_unlock(&g_way_lock);
        way_note("iPad screen: %lld pixels, held %d/s\n", (long long)px, on ? fps : 0);
    }
    pthread_mutex_unlock(&one);
#endif
}
static void *way_side_gone(void *u) { (void)u; way_side_place(); return NULL; }
/* Any thread. Only taken note of, the next encoder that opens goes by it. When the iPad has gone,
   the idle session goes at once: without the iPad it would send all of ours to the other engine. */
void mc_output_side_screen(int64_t px) {
    if (!mc_output_places_encoders()) px = 0;
    pthread_mutex_lock(&g_way_lock);
    int was = g_way_side.px > 0;
    if (px > 0 && px != g_way_side.px) g_way_side.seq = ++g_way_seq;
    g_way_side.px = px;
    int gone = px <= 0 && g_way_side.held > 0;
    if (!gone && (was || px > 0)) way_again();
    pthread_mutex_unlock(&g_way_lock);
    pthread_t t;
    if (gone && pthread_create(&t, NULL, way_side_gone, NULL) == 0) pthread_detach(t);
}
/* Not on the main thread: before the Encoder Test, which has to find the engines empty. */
void mc_output_side_free(void) { way_side_place(); }
/* Replay's camera, the first time its encoder opens: the others ask with way_ask. 1 = way_side_done has to end it. */
static int way_side_replay(mc_output *o) {
    if (!o->cfg.packet_cb || o->way_rep || !way_kind(o)) return 0;
    o->way_rep = 1;
    int64_t t0 = mc_now_us();
    pthread_mutex_lock(&g_way_lock);
    int any = g_way_side.px > 0 || g_way_side.held;
    if (any) { while ((g_way_busy || g_way_want) && !atomic_load(&o->stop) && mc_now_us() - t0 < WAY_WAIT_US) way_wait(50000); g_way_busy++; }
    pthread_mutex_unlock(&g_way_lock);
    if (any) way_side_place();
    return any;
}
static void way_side_done(void) {
    pthread_mutex_lock(&g_way_lock);
    g_way_busy--;
    pthread_cond_broadcast(&g_way_cond);
    pthread_mutex_unlock(&g_way_lock);
}
/* g_way_lock held: the engine this one should be on, so the H.264 ones are spread out, then all. Returns how many pixels have to hold
   the other place meanwhile, 0 = it goes there by itself. */
static int64_t way_pick(mc_output *o) {
    int64_t all[2] = {0}, mine[2] = {0}, px = (int64_t)o->cfg.width * o->cfg.height;
    int h264 = !(o->vcodec && (!strcmp(o->vcodec, "hevc") || !strcmp(o->vcodec, "h265"))), n = (int)(sizeof g_way_on / sizeof g_way_on[0]), at = -1, first = 0;
    int64_t oldest = INT64_MAX;
    if (g_way_side.px > 0) way_again();
    for (int i = 0; i < n; i++) {
        if (!g_way_on[i].who) { if (at < 0) at = i; continue; }
        all[g_way_on[i].engine] += g_way_on[i].px;
        if (g_way_on[i].seq < oldest) { oldest = g_way_on[i].seq; first = g_way_on[i].engine; }
        if (g_way_on[i].h264 == h264) mine[g_way_on[i].engine] += g_way_on[i].px;
    }
    if (g_way_side.px > 0) all[g_way_side.engine] += WAY_IPAD(g_way_side.px);
    if (g_way_side.held > 0) all[g_way_side.held_engine] += WAY_IPAD(g_way_side.held) - WAY_LEAD;
    int self = all[0] == all[1] ? first : all[0] > all[1], e = mine[0] != mine[1] && g_way_side.px <= 0 ? mine[0] > mine[1] : self;
    if (at >= 0) { g_way_on[at].who = o; g_way_on[at].px = px; g_way_on[at].h264 = h264; g_way_on[at].engine = e; atomic_store(&o->way_engine, engines_checked() > 0 ? 1 << e : 0); g_way_on[at].seq = ++g_way_seq; }
    way_note("%s goes to engine %d%s, pixels %lld %lld\n", h264 ? "H.264" : "HEVC", e, e == self ? "" : " (place held)", (long long)all[0], (long long)all[1]);
    return e == self ? 0 : (all[!e] < all[e] ? all[e] - all[!e] : 0) + 1;
}
static void way_gone(const mc_output *o) {
    ((mc_output *)o)->way_rep = 0;
    pthread_mutex_lock(&g_way_lock);
    atomic_store(&((mc_output *)o)->way_engine, 0);
    for (size_t i = 0; i < sizeof g_way_on / sizeof g_way_on[0]; i++) if (g_way_on[i].who == o) g_way_on[i].who = NULL;
    if (g_way_side.px > 0) way_again();
    pthread_mutex_unlock(&g_way_lock);
}
static int way_heavier(int64_t than) {       /* g_way_lock held */
    for (size_t i = 0; i < sizeof g_way_line / sizeof g_way_line[0]; i++) if (g_way_line[i] > than) return 1;
    return 0;
}
/* Before an encoder that is not Replay's opens: Replay's close. Returns 1 when way_done has to end it. */
static int way_ask(mc_output *o) {
    if (o->cfg.packet_cb || !way_kind(o) || getenv("HONGMIX_QC_NOWAY")) return 0;
    int64_t t0 = mc_now_us();
    pthread_mutex_lock(&g_way_lock);
    g_way_want++;
    int hevc = o->vcodec && (!strcmp(o->vcodec, "hevc") || !strcmp(o->vcodec, "h265")), at = 0;
    int64_t mine = (int64_t)o->cfg.width * o->cfg.height * (hevc ? 1 : 100);       /* H.264 before HEVC, then the larger picture */
    while (at < 63 && g_way_line[at]) at++;
    g_way_line[at] = mine;
    /* with an iPad the heavier ones go first, also one that comes a moment later */
    while ((g_way_open > 0 || g_way_busy || (g_way_side.px > 0 && (way_heavier(mine) || mc_now_us() - t0 < 25000))) && !atomic_load(&o->stop) && mc_now_us() - t0 < WAY_WAIT_US) way_wait(20000);
    g_way_line[at] = 0;
    int left = g_way_open;
    g_way_busy++;                            /* one after the other, so each one finds the engines as the last one left them */
    pthread_mutex_unlock(&g_way_lock);
    way_side_place();
    pthread_mutex_lock(&g_way_lock);
    int64_t hold = way_pick(o);
    pthread_mutex_unlock(&g_way_lock);
    if (hold) way_hold_place(o, hold);
    if (getenv("HONGMIX_QC_HW") && (left || mc_now_us() - t0 > 1000)) way_note("waited %lld ms for Replay to make way, %d left\n", (long long)(mc_now_us() - t0) / 1000, left);
    return 1;
}
static void way_count(mc_output *o, int on) {        /* Replay's own */
    if (o->way_in == on) return;
    pthread_mutex_lock(&g_way_lock);
    o->way_in = on;
    g_way_open += on ? 1 : -1;
    pthread_cond_broadcast(&g_way_cond);
    pthread_mutex_unlock(&g_way_lock);
}
/* An engine is chosen with the first picture, not when the session opens, and the first real one can be a while away (a stream
   that still connects, a MultiCorder camera that starts later). So one black picture goes in at once; write_packets leaves it
   out, and the first real picture is a keyframe again. */
static void free_pb(void *opaque, uint8_t *data);
static void way_first(osession *s) {
#ifdef __APPLE__
    if (!s->venc || s->venc->pix_fmt != AV_PIX_FMT_VIDEOTOOLBOX) return;
    CFDictionaryRef none = CFDictionaryCreate(NULL, NULL, NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    const void *k[] = {kCVPixelBufferIOSurfacePropertiesKey}, *v[] = {none};
    CFDictionaryRef attrs = CFDictionaryCreate(NULL, k, v, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CVPixelBufferRef pb = NULL;
    CVReturn cr = CVPixelBufferCreate(NULL, (size_t)s->venc->width, (size_t)s->venc->height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attrs, &pb);
    CFRelease(attrs); CFRelease(none);
    if (cr != kCVReturnSuccess || !pb) return;
    if (CVPixelBufferLockBaseAddress(pb, 0) == kCVReturnSuccess) {
        for (size_t i = 0; i < 2; i++) memset(CVPixelBufferGetBaseAddressOfPlane(pb, i), i ? 128 : 16, CVPixelBufferGetBytesPerRowOfPlane(pb, i) * CVPixelBufferGetHeightOfPlane(pb, i));
        CVPixelBufferUnlockBaseAddress(pb, 0);
    }
    AVFrame *f = av_frame_alloc();
    if (f) {
        f->format = AV_PIX_FMT_VIDEOTOOLBOX;
        f->width = s->venc->width; f->height = s->venc->height;
        f->data[3] = (uint8_t *)pb;
        f->buf[0] = av_buffer_create((uint8_t *)pb, 1, free_pb, pb, AV_BUFFER_FLAG_READONLY);
        f->color_range = AVCOL_RANGE_MPEG; f->colorspace = AVCOL_SPC_BT709; f->color_primaries = AVCOL_PRI_BT709; f->color_trc = AVCOL_TRC_BT709;
        f->pts = WAY_FIRST_PTS;
        if (f->buf[0]) { pb = NULL; if (avcodec_send_frame(s->venc, f) >= 0) s->force_key = 1; }
        av_frame_free(&f);
        mc_sleep_us(5000);
    }
    if (pb) CFRelease(pb);
#endif
}
static void way_done(mc_output *o, osession *s, int asked) {
    if (asked || (o->cfg.packet_cb && way_kind(o))) way_first(s);
    if (asked) { way_free_place(o); if (!s->venc) way_gone(o); }
    if (asked) {
        pthread_mutex_lock(&g_way_lock);
        g_way_want--;
        g_way_busy--;                        /* a count: after WAY_WAIT_US a second one goes on beside the first */
        pthread_cond_broadcast(&g_way_cond);
        pthread_mutex_unlock(&g_way_lock);
    } else if (o->cfg.packet_cb && s->venc && way_kind(o) && s->venc->codec && strstr(s->venc->codec->name, "videotoolbox")) {
        o->way_held = 1;
        way_count(o, !atomic_load(&o->way_hold));
    }
}

static AVCodecContext *open_video_encoder(mc_output *o, int global_header) {
    static const enum AVPixelFormat f420[] = {AV_PIX_FMT_NV12, AV_PIX_FMT_YUV420P, AV_PIX_FMT_NONE};
    static const enum AVPixelFormat f422[] = {AV_PIX_FMT_UYVY422, AV_PIX_FMT_YUV422P10LE, AV_PIX_FMT_P210LE,
                                              AV_PIX_FMT_NV16, AV_PIX_FMT_NONE};
#ifdef __APPLE__
    // zero-copy: mixer IOSurface → VideoToolbox (hardware does BGRA→YUV)
    static const enum AVPixelFormat vt_hw[] = {AV_PIX_FMT_VIDEOTOOLBOX, AV_PIX_FMT_NONE};
    if (o->cfg.pixelbuffer_input && o->cfg.hardware) {
        const char *vc0 = o->vcodec ? o->vcodec : "h264";
        const char *name = is_prores_name(vc0) ? "prores_videotoolbox"
                         : (strcmp(vc0, "hevc") == 0 || strcmp(vc0, "h265") == 0) ? "hevc_videotoolbox"
                         : "h264_videotoolbox";
        AVCodecContext *c = try_open_video(o, name, vt_hw, global_header);
        if (c) return c;
    }
#endif
    const char *vc = o->vcodec ? o->vcodec : "h264";
    const char *hw[4] = {0}, *sw[4] = {0};
    const enum AVPixelFormat *fmts = f420;
    if (strcmp(vc, "hevc") == 0 || strcmp(vc, "h265") == 0) {
        hw[0] = "hevc_videotoolbox";
        sw[0] = "libx265";
    } else if (is_prores_name(vc)) {
        hw[0] = "prores_videotoolbox";
        sw[0] = "prores_ks";
        sw[1] = "prores";
        fmts = f422;
    } else {
        hw[0] = "h264_videotoolbox";
        sw[0] = "libx264";
        sw[1] = "h264_v4l2m2m";
    }
    const char **order[2] = {o->cfg.hardware ? hw : sw, o->cfg.hardware ? sw : hw};
    for (int k = 0; k < 2; k++) {
        for (int i = 0; i < 4 && order[k][i]; i++) {
            AVCodecContext *c = try_open_video(o, order[k][i], fmts, global_header);
            if (c) return c;
        }
    }
    return NULL;
}

static AVCodecContext *open_audio_encoder(mc_output *o, int pcm, int global_header) {
    const AVCodec *codec = avcodec_find_encoder(pcm ? AV_CODEC_ID_PCM_S16LE : AV_CODEC_ID_AAC);
    if (!codec) return NULL;
    AVCodecContext *c = avcodec_alloc_context3(codec);
    if (!c) return NULL;
    c->sample_rate = MC_AUDIO_RATE;
    AVChannelLayout stereo = AV_CHANNEL_LAYOUT_STEREO;
    av_channel_layout_copy(&c->ch_layout, &stereo);
    c->sample_fmt = pcm ? AV_SAMPLE_FMT_S16 : AV_SAMPLE_FMT_FLTP;
    c->time_base = (AVRational){1, MC_AUDIO_RATE};
    if (!pcm) c->bit_rate = (int64_t)(o->cfg.audio_kbps > 0 ? o->cfg.audio_kbps : 160) * 1000;
    if (global_header) c->flags |= AV_CODEC_FLAG_GLOBAL_HEADER;
    if (avcodec_open2(c, codec, NULL) < 0) {
        avcodec_free_context(&c);
        return NULL;
    }
    return c;
}

/* Ends a file. A .mov/.mp4 becomes an ordinary movie here: ffmpeg adds the index at the end and then, last, changes a few bytes at the
   front. If the power went between the two, those bytes could reach the disk before the index, and the file would not open at all: so
   everything else has to be on the disk before the first step back. A kill or a full disk leaves the fragments as they were. */
static _Thread_local int64_t (*g_fin_seek)(void *, int64_t, int);
static _Thread_local AVIOContext *g_fin_pb;
static _Thread_local int g_fin_fd = -1;
static _Atomic int g_index_in_memory;    /* QC: 1 = ffmpeg keeps the index while recording and writes it at the stop (hybrid_fragmented) */
void mc_output_debug_index(int in_memory) { atomic_store(&g_index_in_memory, in_memory); }
/* A finished .mov/.mp4: closed as fragments, then made an ordinary movie on a thread of its own (mc_movie.c). */
static void index_later(mc_output *o, int is_movie, const char *path, int64_t tc) {
    mc_movie_timecode t = { tc - 1, o->cfg.fps_num, o->cfg.fps_den };
    if (is_movie && path && !o->is_network && !atomic_load(&g_index_in_memory)) mc_movie_finish_later_tc(path, &t);
}

/* ---- time of day: one meeting of tick and clock for all recordings (mc_output_clock) ---- */
static pthread_mutex_t g_clock_lock = PTHREAD_MUTEX_INITIALIZER;
static int64_t g_clock_tick, g_clock_frame;      /* that tick was this frame of the day */
static int g_clock_num, g_clock_den;             /* 0 = never said */
void mc_output_clock(int64_t tick, int num, int den) {
    struct timespec now; struct tm t; int drop;
    int64_t day = mc_movie_timecode_day(num, den, &drop);
    clock_gettime(CLOCK_REALTIME, &now);
    if (!day || !localtime_r(&now.tv_sec, &t)) num = 0;
    else {
        double s = t.tm_hour * 3600 + t.tm_min * 60 + t.tm_sec + now.tv_nsec / 1e9;
        /* 23.976: the label is right now and then counts 24 a "second", as every camera's does */
        day = (int64_t)(s * (drop ? (double)num / den : (double)(day / 86400))) % day;
    }
    pthread_mutex_lock(&g_clock_lock);
    g_clock_tick = tick; g_clock_frame = day; g_clock_num = num; g_clock_den = den;
    pthread_mutex_unlock(&g_clock_lock);
}
/* The frame of the day of this output's picture number `n`, plus 1; 0 = not known. */
static int64_t clock_frame(const mc_output *o, int64_t n) {
    int step = o->cfg.clock_step;
    if (step <= 0 || o->is_network || o->cfg.packet_cb) return 0;
    pthread_mutex_lock(&g_clock_lock);
    int64_t tick = g_clock_tick, frame = g_clock_frame; int num = g_clock_num, den = g_clock_den;
    pthread_mutex_unlock(&g_clock_lock);
    int64_t day = num > 0 ? mc_movie_timecode_day(num, den, NULL) : 0;
    if (!day || num != o->cfg.fps_num || (int64_t)den * step != o->cfg.fps_den || mc_movie_timecode_day(num, o->cfg.fps_den, NULL) * step != day) return 0;
    frame = (frame + n * step - tick) % day;
    return (frame < 0 ? frame + day : frame) / step + 1;
}
/* The same for the beginning of one of its files; `base_us` > 0: that file took over in the middle and leaves this much out.
   `v_off`: the picture the file it took over from began with; the pauses since then count too. */
static int64_t file_clock(mc_output *o, int64_t tc, int64_t base_us, int64_t v_off) {
    if (!tc || base_us <= 0) return tc;
    int64_t n = (int64_t)(((__int128)base_us * o->cfg.fps_num + (__int128)o->cfg.fps_den * 990000) / ((__int128)o->cfg.fps_den * 1000000));
    pthread_mutex_lock(&o->lock);
    if (o->ncut) n = o_tick(o, v_off + n) - o_tick(o, v_off);
    pthread_mutex_unlock(&o->lock);
    return tc + n;
}
static int is_movie(const AVFormatContext *oc) { return oc && (strcmp(oc->oformat->name, "mov") == 0 || strcmp(oc->oformat->name, "mp4") == 0); }
static _Atomic int g_fin_test_ms;        /* QC: the disk takes this much longer to put the index down */
void mc_output_debug_slow_finish(int ms) { atomic_store(&g_fin_test_ms, ms); }
static int64_t finish_seek(void *op, int64_t pos, int whence) {
    if (g_fin_fd >= 0 && !(whence & AVSEEK_SIZE)) {
        int r = -1, slow = atomic_load(&g_fin_test_ms);
        if (slow > 0) mc_sleep_us((int64_t)slow * 1000);
#ifdef F_BARRIERFSYNC
        r = fcntl(g_fin_fd, F_BARRIERFSYNC);
#endif
        if (r < 0) r = fsync(g_fin_fd);     // a volume without barriers (network, exFAT)
        if (r < 0) { int e = errno ? errno : EIO; g_fin_pb->error = AVERROR(e); return AVERROR(e); }   // leave the front alone
        close(g_fin_fd); g_fin_fd = -1;
    }
    return g_fin_seek(op, pos, whence);
}
static int write_trailer_safely(AVFormatContext *oc) {
    const char *m = oc->oformat->name;
    if ((strcmp(m, "mov") != 0 && strcmp(m, "mp4") != 0) || !oc->pb || !oc->pb->seek || !oc->url) return av_write_trailer(oc);
    g_fin_fd = open(strncmp(oc->url, "file:", 5) == 0 ? oc->url + 5 : oc->url, O_RDONLY);
    g_fin_pb = oc->pb; g_fin_seek = oc->pb->seek; oc->pb->seek = finish_seek;
    int r = av_write_trailer(oc);
    avio_flush(oc->pb);
    oc->pb->seek = g_fin_seek;
    if (g_fin_fd >= 0) { close(g_fin_fd); g_fin_fd = -1; }
    return r;
}
static void dq_clear(mc_output *o);
static void old_close(mc_output *o);
static int dq_flush(mc_output *o, osession *s, int all);
static int pk_first(mc_output *o);
static void split_finish(mc_output *o, osession *s, int force);
static void keep_clear(osession *s);
static int sink_close(AVFormatContext **poc, int trailer, const char *path, int64_t truncate_to);
static void close_failed(mc_output *o, const char *path, int r);
static _Atomic int g_test_write_every = 1;
static _Atomic int g_test_write_ms;      /* QC: every file's once-a-second checkpoint takes this much longer */

static void dead_free(osession *s);
static void owarn(mc_output *o, const char *fmt, ...);
static void end_lost(mc_output *o, int64_t n) {       /* pictures of a recording's end that do not get into it */
    if (n <= 0) return;
    pthread_mutex_lock(&o->lock);
    o->c_after += n;
    if (atomic_load(&o->stop)) o->stats.end_lost += n;
    pthread_mutex_unlock(&o->lock);
}
static void wq_take_back(mc_output *o, osession *s);
static void osession_close(mc_output *o, osession *s, int write_trailer, int keep_queue) {
    way_count(o, 0);
    o->way_held = 0;
    if (s->prev) split_finish(o, s, 1);   // stop right after a split: complete the old file too
    free(s->split_pending);
    s->split_pending = NULL;
    // Stopping means stopping now: held (delayed) packets never air. A network reconnect keeps them.
    // 2.9.3: a file is different — what was recorded belongs in it (a delayed recording that split by
    // restarting lost its last delay's worth): write the held packets before the trailer.
    if (!keep_queue && !o->is_network && write_trailer && s->oc && o->dq_count > 0) {
        int64_t n = 0;
        for (int i = 0; i < o->dq_count; i++) n += o->dq[(o->dq_head + i) % o->dq_cap].size;
        atomic_store(&o->end_bytes, n);
        dq_flush(o, s, 1);
        atomic_store(&o->end_bytes, 0);
        n = 0;
        for (int i = 0; s->vst && i < o->dq_count; i++) n += o->dq[(o->dq_head + i) % o->dq_cap].stream_index == s->vst->index;
        end_lost(o, n);            // only when the disk failed
    }
    if (o->old) { dq_clear(o); old_close(o); }      // left only when that failed; the write thread is still there to close them
    if (s->w) {
        wq_take_back(o, s);               // everything is in the file now; it is closed here as before
        /* the disk failed while the rest was written after the stop: nobody asks wq_put any more, so say it here */
        int we = atomic_load(&o->w_err);
        if (write_trailer && !s->oc && we < 0 && !o->is_network && atomic_load(&o->stop)) close_failed(o, s->path, we);
        if (atomic_load(&o->w_drop)) {
            pthread_mutex_lock(&o->lock);
            int64_t n = o->stats.end_lost;
            if (n > 0) o->stats.close_errors++;
            pthread_mutex_unlock(&o->lock);
            if (n > 0) owarn(o, "디스크가 오래 쓰지 못해 녹화의 끝부분이 파일에 없습니다");
        }
    }
    if (!keep_queue) dq_clear(o);
    else if (o->dq_count > 0 && o->outage_us == 0) o->outage_us = mc_now_us();
    int index = 0;
    /* paused before its first picture and ended like that: no file with nothing in it, but only one that was made here is taken away */
    if (write_trailer && o->cut_first && !s->timed && !o->is_network && !o->cfg.packet_cb && s->oc && s->oc->pb && s->path && s->fresh) {
        avio_closep(&s->oc->pb);
        unlink(s->path);
        if (s->moc) { sink_close(&s->moc, 0, NULL, 0); if (s->m_fresh && s->mpath) unlink(s->mpath); }
        write_trailer = 0;
        pthread_mutex_lock(&o->lock);
        o->stats.no_picture = 1;
        pthread_mutex_unlock(&o->lock);
        fprintf(stderr, "mc_output: %s: ended without a picture, the empty file is removed\n", s->path);
    }
    if (s->oc) {
        if (write_trailer) {
            o->io_deadline_us = o->is_network ? mc_now_us() + 3000000 : 0;
            int r = write_trailer_safely(s->oc);
            if (r >= 0 && s->oc->pb && s->oc->pb->error < 0) r = s->oc->pb->error;
            if (r < 0 && !o->is_network) close_failed(o, s->path, r);
            index = r >= 0 && is_movie(s->oc);
        }
        if (s->srt) {
            if (s->oc->pb) {
                avio_flush(s->oc->pb);
                av_freep(&s->oc->pb->buffer);
                avio_context_free(&s->oc->pb);
            }
            pthread_mutex_lock(&o->srt_lock);
            o->srt_live = NULL;
            pthread_mutex_unlock(&o->srt_lock);
            mc_srt_close(s->srt);
            s->srt = NULL;
        } else if (!(s->oc->oformat->flags & AVFMT_NOFILE) && s->oc->pb) {
            /* RTMP says goodbye here. With no time limit a dead connection held this up for minutes: "live" on screen, no reconnect */
            if (o->is_network) o->io_deadline_us = mc_now_us() + 2000000;
            avio_closep(&s->oc->pb);
            o->io_deadline_us = 0;
        }
        avformat_free_context(s->oc);
    }
    index_later(o, index, s->path, file_clock(o, s->tc, s->base_us, s->v_off));
    if (s->moc) { int mv = write_trailer && is_movie(s->moc), r = sink_close(&s->moc, write_trailer, NULL, 0); if (r < 0) close_failed(o, s->mpath, r); else index_later(o, mv, s->mpath, s->tc); }   // backup file
    free(s->path);
    free(s->mpath);
    keep_clear(s);
    free(s->keep);
    dead_free(s);
    if (s->vbsf) av_bsf_free(&s->vbsf);
    if (s->venc) avcodec_free_context(&s->venc);
    if (o->sh) share_release(share_part(o));       // the last one out closes the shared encoder
    if (s->shpar) avcodec_parameters_free(&s->shpar);
    way_gone(o);
    if (s->aenc) avcodec_free_context(&s->aenc);
    for (int i = 0; i < MC_MAX_XTRACKS; i++)
        if (s->xenc[i]) avcodec_free_context(&s->xenc[i]);
    free(s->xchunk);
#ifdef __APPLE__
    if (s->xfer) {
        VTPixelTransferSessionInvalidate(s->xfer);
        CFRelease(s->xfer);
    }
    if (s->yuv_pool) CVPixelBufferPoolRelease(s->yuv_pool);
#endif
    if (s->sws) sws_freeContext(s->sws);
    free(s->achunk);
    memset(s, 0, sizeof(*s));
}

#if LIBAVFORMAT_VERSION_MAJOR >= 61
static int srt_write_cb(void *opaque, const uint8_t *buf, int size) {
#else
static int srt_write_cb(void *opaque, uint8_t *buf, int size) {
#endif
    return mc_srt_write((mc_srt *)opaque, buf, size);
}

/* Crash-safe .mov/.mp4: write the file as movie fragments (index every ~1 s at a keyframe) instead of
   one index at the end. A crash, force quit or power loss keeps everything up to the last second;
   before, the whole recording was unplayable. Also replaces mp4 +faststart, which rewrote the whole
   file at stop (minutes for long recordings, file destroyed if interrupted). */
static void file_mux_opts(mc_output *o, AVFormatContext *oc, AVDictionary **mopts) {
    const char *muxname = oc->oformat->name;
    if (!o->is_network && (strcmp(muxname, "mp4") == 0 || strcmp(muxname, "mov") == 0)) {
        // Fragments are cut explicitly by the ~1 s checkpoints at video keyframes (file_write), which
        // also tell exactly what is safely on disk (needed to continue on another disk without a gap).
        // 3.0.2: delay_moov = the header goes out with the first fragment. Written before it, the header could not say that
        // the sound starts 1,024 samples early (AAC), and the first picture was shown 21 ms too long instead (38.0, not 16.7 ms).
        // After the stop the file gets an ordinary index (index_later): Apple's reader takes 1 of every 1,024 PCM samples from a
        // fragmented file (ProRes recordings had no sound) and plays AAC 44 ms early. ffmpeg's hybrid_fragmented does the same but
        // holds the index in memory: 1.4 GB for 12 hours with 8 sound tracks.
        av_dict_set(mopts, "movflags", atomic_load(&g_index_in_memory) ? "+frag_custom+empty_moov+delay_moov+default_base_moof+hybrid_fragmented"
                                                                       : "+frag_custom+empty_moov+delay_moov+default_base_moof", 0);
    }
    /* 3.0.6: a constant-rate transport stream is no longer filled up to a fixed rate (muxrate) with null packets. That rate was 1.12 x the
       set one, a busy second takes more, and then the pictures came after their time: VLC threw away 234 of 1,900, now 0 to 5. */
}

// ---- recording safety: backup mirror, continue on another disk, checkpoints (files only) ----

/* Safety warning: kept for mc_output_last_warning (warning_seq tells the app there is a new one) and
   sent through the status callback without changing the state. */
static void owarn(mc_output *o, const char *fmt, ...) {
    char buf[256];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    pthread_mutex_lock(&o->lock);
    snprintf(o->warning, sizeof(o->warning), "%s", buf);
    o->stats.warning_seq++;
    int state = o->stats.state;
    pthread_mutex_unlock(&o->lock);
    fprintf(stderr, "mc_output: %s\n", buf);
    if (o->status_cb) o->status_cb(o->user, state, buf);
}

/* A finished file whose end could not be written (disk full, unplugged): everything up to its last checkpoint is in it. */
static void close_failed(mc_output *o, const char *path, int r) {
    char e[128];
    av_strerror(r, e, sizeof(e));
    fprintf(stderr, "mc_output: the end of %s could not be written: %s\n", path ? path : "?", e);
    pthread_mutex_lock(&o->lock);
    o->stats.close_errors++;
    pthread_mutex_unlock(&o->lock);
    owarn(o, "이전 녹화 파일 마무리 중 쓰기 실패");
}

static void dir_of(const char *path, char *dir, size_t n) {
    snprintf(dir, n, "%s", path);
    char *sl = strrchr(dir, '/');
    if (!sl) snprintf(dir, n, ".");
    else if (sl == dir) sl[1] = 0;
    else *sl = 0;
}

/* Device of a folder (or of the folder holding a file); -1 if unknown. */
static long long dev_of(const char *path, int is_file) {
    char d[1100];
    if (is_file) dir_of(path, d, sizeof(d)); else snprintf(d, sizeof(d), "%s", path);
    struct stat st;
    return stat(d, &st) == 0 ? (long long)st.st_dev : -1;
}

static int same_volume(const char *file, const char *dir) {
    long long a = dev_of(file, 1), b = dev_of(dir, 0);
    return a >= 0 && a == b;
}

/* Bytes free for us on the volume holding `file` (-1 = unknown). */
static int64_t vol_free(const char *file) {
    char d[1100];
    dir_of(file, d, sizeof(d));
    struct statvfs v;
    if (statvfs(d, &v) != 0) return -1;
    return (int64_t)v.f_bavail * (int64_t)v.f_frsize;
}

/* `dir`/<name of path><suffix>[_n].<ext> that does not exist yet (malloc'd). */
static char *path_in_dir(const char *dir, const char *path, const char *suffix) {
    const char *base = strrchr(path, '/');
    base = base ? base + 1 : path;
    const char *dot = strrchr(base, '.');
    int stem = dot ? (int)(dot - base) : (int)strlen(base);
    const char *ext = dot ? dot : "";
    mkdir(dir, 0755);
    char buf[1400];
    for (int n = 1; n < 1000; n++) {
        if (n == 1) snprintf(buf, sizeof(buf), "%s/%.*s%s%s", dir, stem, base, suffix, ext);
        else snprintf(buf, sizeof(buf), "%s/%.*s%s_%d%s", dir, stem, base, suffix, n, ext);
        struct stat st;
        if (stat(buf, &st) != 0) return strdup(buf);
    }
    return NULL;
}

static void keep_clear(osession *s) {
    for (int i = 0; i < s->nkeep; i++) av_packet_free(&s->keep[i].p);
    s->nkeep = 0;
}

static void keep_push(osession *s, const AVPacket *p, AVRational tb) {
    if (s->nkeep == s->ckeep) {
        int nc = s->ckeep ? s->ckeep * 2 : 256;
        kpkt *nk = realloc(s->keep, (size_t)nc * sizeof(*nk));
        if (!nk) return;
        s->keep = nk;
        s->ckeep = nc;
    }
    AVPacket *c = av_packet_clone(p);
    if (!c) return;
    s->keep[s->nkeep].p = c;
    s->keep[s->nkeep].tb = tb;
    s->nkeep++;
}

/* Closes a file muxer; optionally cuts the file back to its last good checkpoint size. */
/* < 0: the end of the file could not be written. */
static int sink_close(AVFormatContext **poc, int trailer, const char *path, int64_t truncate_to) {
    AVFormatContext *oc = *poc;
    int r = 0;
    if (!oc) return 0;
    if (trailer) r = write_trailer_safely(oc);
    if (trailer && r >= 0 && oc->pb && oc->pb->error < 0) r = oc->pb->error;
    if (oc->pb) { int c = avio_closep(&oc->pb); if (trailer && r >= 0) r = c; }
    avformat_free_context(oc);
    *poc = NULL;
    if (path && truncate_to > 0 && truncate(path, truncate_to) != 0) { /* best effort */ }
    return r < 0 ? r : 0;
}

/* A file that failed. Its streams stay until the session (or the split's old half) ends: packets that come out of the encoders
   after it still read their stream's index and time base. Freed at once, that was memory no longer ours: a crash on air. */
static void sink_abandon(osession *s, AVFormatContext **poc, const char *path, int64_t truncate_to) {
    AVFormatContext *oc = *poc;
    if (!oc) return;
    if (oc->pb) avio_closep(&oc->pb);
    *poc = NULL;
    if (path && truncate_to > 0 && truncate(path, truncate_to) != 0) { /* best effort */ }
    AVFormatContext **d = realloc(s->dead, (size_t)(s->ndead + 1) * sizeof(*d));
    if (!d) return;                                  // never freed rather than too early
    s->dead = d;
    s->dead[s->ndead++] = oc;
}
static void dead_free(osession *s) {
    for (int i = 0; i < s->ndead; i++) avformat_free_context(s->dead[i]);
    free(s->dead);
    s->dead = NULL; s->ndead = 0;
}

/* Writes one timeline packet (time base tb) to a file muxer; `base_us` is subtracted. Takes p. */
static int sink_put(AVFormatContext *oc, AVPacket *p, AVRational tb, int64_t base_us) {
    if (p->stream_index < 0 || p->stream_index >= (int)oc->nb_streams) { av_packet_unref(p); return 0; }
    AVRational stb = oc->streams[p->stream_index]->time_base;
    if (av_cmp_q(tb, stb) != 0) av_packet_rescale_ts(p, tb, stb);
    if (base_us) {
        int64_t off = av_rescale_q(base_us, AV_TIME_BASE_Q, stb);
        if (p->pts != AV_NOPTS_VALUE) p->pts -= off;
        if (p->dts != AV_NOPTS_VALUE) p->dts -= off;
        if (p->dts != AV_NOPTS_VALUE && p->dts < 0) { av_packet_unref(p); return 0; }   // before the takeover
    }
    return av_interleaved_write_frame(oc, p);
}

/* Drains a file muxer to disk (interleaving queue, fragment, avio buffer). Sets *good on success. */
static int sink_flush(AVFormatContext *oc, int64_t *good) {
    int r = av_interleaved_write_frame(oc, NULL);
    if (r >= 0) r = av_write_frame(oc, NULL);   // muxers that can flush (mov fragment, mpegts PES) do so
    if (r >= 0) r = av_write_frame(oc, NULL);   // 3.0.2: .mov/.mp4 write only the header the first time; the pictures too (nothing left = nothing written)
    if (oc->pb) {
        avio_flush(oc->pb);
        if (r >= 0 && oc->pb->error < 0) r = oc->pb->error;
        if (r >= 0) *good = avio_tell(oc->pb);
    }
    return r < 0 ? r : 0;
}

/* New file muxer at `path` with the same container and streams as `src` (same encoded packets fit). */
static int open_like(mc_output *o, AVFormatContext *src, const char *path, AVFormatContext **out, char *e, int elen) {
    AVFormatContext *oc = NULL;
    *out = NULL;
    int r = avformat_alloc_output_context2(&oc, src->oformat, NULL, path);
    if (r < 0 || !oc) { snprintf(e, (size_t)elen, "alloc"); return -1; }
    for (unsigned i = 0; i < src->nb_streams; i++) {
        AVStream *st = avformat_new_stream(oc, NULL);
        if (!st || avcodec_parameters_copy(st->codecpar, src->streams[i]->codecpar) < 0) {
            avformat_free_context(oc);
            snprintf(e, (size_t)elen, "stream");
            return -1;
        }
        st->time_base = src->streams[i]->time_base;
        st->avg_frame_rate = src->streams[i]->avg_frame_rate;
    }
    r = avio_open2(&oc->pb, path, AVIO_FLAG_WRITE, NULL, NULL);
    if (r >= 0) {
        AVDictionary *mopts = NULL;
        file_mux_opts(o, oc, &mopts);
        r = avformat_write_header(oc, &mopts);
        av_dict_free(&mopts);
        if (r >= 0) avio_flush(oc->pb);
        if (r >= 0 && oc->pb->error < 0) r = oc->pb->error;
    }
    if (r < 0) {
        av_strerror(r, e, (size_t)elen);
        if (oc->pb) { avio_closep(&oc->pb); unlink(path); }
        avformat_free_context(oc);
        return -1;
    }
    *out = oc;
    return 0;
}

static void set_backup_path(mc_output *o, const char *path, int state) {
    pthread_mutex_lock(&o->lock);
    free(o->backup_path);
    o->backup_path = path ? strdup(path) : NULL;
    o->stats.mirror_state = state;
    pthread_mutex_unlock(&o->lock);
}

/* Opens the backup file for s->path / s->oc (session start and every split). */
static void mirror_open(mc_output *o, osession *s) {
    if (!o->mirror_dir || o->is_network || o->cfg.packet_cb || !s->oc || !s->path) return;
    mkdir(o->mirror_dir, 0755);
    if (same_volume(s->path, o->mirror_dir)) {
        set_backup_path(o, NULL, 2);
        owarn(o, "백업 폴더가 녹화 중인 디스크에 있어 백업 녹화를 하지 않음");
        return;
    }
    char *mp = path_in_dir(o->mirror_dir, s->path, "");
    char e[128] = "";
    s->m_fresh = mp && access(mp, F_OK) != 0;
    if (!mp || open_like(o, s->oc, mp, &s->moc, e, sizeof(e)) < 0) {
        fprintf(stderr, "mc_output: backup file %s: %s\n", mp ? mp : "?", e);
        free(mp);
        set_backup_path(o, NULL, 2);
        owarn(o, "백업 녹화 파일을 만들 수 없음 — 주 녹화만 계속");
        return;
    }
    s->mpath = mp;
    s->m_good = avio_tell(s->moc->pb);
    set_backup_path(o, mp, 1);
}

static void mirror_drop(mc_output *o, osession *s, int err) {
    char e[128];
    av_strerror(err, e, sizeof(e));
    fprintf(stderr, "mc_output: backup file %s failed: %s\n", s->mpath ? s->mpath : "?", e);
    sink_close(&s->moc, 0, s->mpath, s->m_good);
    pthread_mutex_lock(&o->lock);
    int cur = !o->w_cur || o->w_cur == s;
    pthread_mutex_unlock(&o->lock);
    if (!s->is_prev && cur) set_backup_path(o, s->mpath, 2);
    free(s->mpath);
    s->mpath = NULL;
    owarn(o, "백업 녹화 쓰기 실패 — 주 녹화는 계속됨");
}

/* Points the session's stream pointers at the streams of a new main muxer (same layout). */
static void repoint_streams(osession *s, AVFormatContext *oc) {
    if (s->vst) s->vst = oc->streams[s->vst->index];
    if (s->ast) s->ast = oc->streams[s->ast->index];
    for (int i = 0; i < MC_MAX_XTRACKS; i++)
        if (s->xst[i]) s->xst[i] = oc->streams[s->xst[i]->index];
}

static char *spill_target(mc_output *o, const char *cur) {
    if (!o->spill_dir || !cur) return NULL;
    mkdir(o->spill_dir, 0755);
    if (same_volume(cur, o->spill_dir)) return NULL;   // already on the spill disk
    return path_in_dir(o->spill_dir, cur, "_cont");
}

/* The main file failed (err). Keeps recording: the backup file becomes the main file, or a new file on the
   spill disk starts with the packets kept since the last checkpoint. Returns 0, or err if nothing can take over. */
static int main_failover(mc_output *o, osession *s, int err) {
    char e[128];
    av_strerror(err, e, sizeof(e));
    fprintf(stderr, "mc_output: main file %s failed: %s\n", s->path ? s->path : "?", e);
    AVFormatContext *dead = s->oc;
    pthread_mutex_lock(&o->lock);
    int ended = s->is_prev || (o->w_cur && o->w_cur != s);      // a split has ended this file (with a delay it still gets held packets)
    pthread_mutex_unlock(&o->lock);
    if (s->moc) {
        // The backup has every packet: it simply becomes the main file.
        repoint_streams(s, s->moc);   // before the dead muxer (and its streams) is freed
        sink_abandon(s, &dead, s->path, s->good);
        s->oc = s->moc;
        s->moc = NULL;
        free(s->path);
        s->path = s->mpath;
        s->mpath = NULL;
        s->good = s->m_good;
        s->base_us = 0;
        keep_clear(s);
        if (!ended) {       // a split's old file: the new one still has its own disk and backup
            pthread_mutex_lock(&o->lock);
            o->stats.main_failed = 1;
            o->stats.mirror_state = 0;
            free(o->backup_path);
            o->backup_path = NULL;
            free(o->cur_path);
            o->cur_path = strdup(s->path);
            pthread_mutex_unlock(&o->lock);
        }
        owarn(o, "녹화 디스크 쓰기 실패 — 백업 디스크에 계속 녹화 중");
        return 0;
    }
    char *sp = !s->is_prev ? spill_target(o, s->path) : NULL;
    AVFormatContext *nc = NULL;
    char e2[128] = "";
    if (sp && open_like(o, dead, sp, &nc, e2, sizeof(e2)) == 0) {
        repoint_streams(s, nc);
        sink_abandon(s, &dead, s->path, s->good);
        s->oc = nc;
        free(s->path);
        s->path = sp;
        s->good = avio_tell(nc->pb);
        // The new file starts at 0 with the oldest packet not safely in the old file.
        int64_t base = INT64_MAX;
        for (int i = 0; i < s->nkeep; i++) {
            AVPacket *k = s->keep[i].p;
            int64_t t = k->dts != AV_NOPTS_VALUE ? k->dts : k->pts;
            if (t != AV_NOPTS_VALUE) { t = av_rescale_q(t, s->keep[i].tb, AV_TIME_BASE_Q); if (t < base) base = t; }
        }
        s->base_us = base == INT64_MAX ? INT64_MIN : base;
        int r = 0;
        for (int i = 0; i < s->nkeep && r >= 0; i++) {
            AVPacket *c = av_packet_clone(s->keep[i].p);
            r = c ? sink_put(nc, c, s->keep[i].tb, s->base_us == INT64_MIN ? 0 : s->base_us) : AVERROR(ENOMEM);
            av_packet_free(&c);
        }
        if (r >= 0) r = sink_flush(nc, &s->good);
        if (r < 0 && ended) { sink_abandon(s, &s->oc, s->path, s->good); owarn(o, "이전 녹화 파일 마무리 중 쓰기 실패"); return 0; }
        if (r < 0) return r;
        keep_clear(s);
        pthread_mutex_lock(&o->lock);
        o->stats.spills++;
        if (!o->w_cur || o->w_cur == s) { free(o->cur_path); o->cur_path = strdup(s->path); }
        pthread_mutex_unlock(&o->lock);
        owarn(o, "녹화 디스크 쓰기 실패 — 다른 디스크에 이어서 녹화 중");
        return 0;
    }
    if (sp) fprintf(stderr, "mc_output: spill file %s: %s\n", sp, e2);
    free(sp);
    if (ended) {
        // old file being finished after a split: lose only its tail, the recording itself goes on
        sink_abandon(s, &s->oc, s->path, s->good);
        owarn(o, "이전 녹화 파일 마무리 중 쓰기 실패");
        return 0;
    }
    if (s->path && !o->is_network) {
        // nothing takes over (disk full, no backup / spill folder): end the file at the last complete
        // fragment instead of leaving a half-written one and writing a trailer onto the full disk
        sink_abandon(s, &s->oc, s->path, s->good);
    }
    return err;
}

/* Free space check (~1×/s, at checkpoints): below the reserve, continue on the spill disk by a seamless split. */
static void space_check(mc_output *o, osession *s) {
    if (s->is_prev || !s->path || s->prev || s->split_pending || o->cfg.spill_reserve_bytes <= 0) return;
    pthread_mutex_lock(&o->lock);
    int ended = o->w_cur && o->w_cur != s;
    pthread_mutex_unlock(&o->lock);
    if (ended || atomic_load(&o->spill_busy)) return;
    if (o->cfg.delay_ms > 0 && !o->delay_off) return;   // after a split the held packets would still go to the full disk
    int64_t fr = vol_free(s->path);
    if (fr < 0 || fr >= o->cfg.spill_reserve_bytes) return;
    char *sp = spill_target(o, s->path);
    if (!sp) {
        if (!o->spill_warned) owarn(o, "녹화 디스크 공간 부족 — 이어서 녹화할 다른 디스크가 없음");
        o->spill_warned = 1;
        return;
    }
    if (vol_free(sp) < o->cfg.spill_reserve_bytes) {   // the other disk is not better off
        free(sp);
        if (!o->spill_warned) owarn(o, "녹화 디스크 공간 부족 — 다른 디스크도 공간 부족");
        o->spill_warned = 1;
        return;
    }
    if (s->has_tb) {        // write thread: the output thread splits
        atomic_store(&o->spill_busy, 1);
        pthread_mutex_lock(&o->lock);
        free(o->spill_req);
        o->spill_req = sp;
        pthread_mutex_unlock(&o->lock);
        return;
    }
    s->split_pending = sp;
    s->split_waits = 0;
    o->spill_split = 1;
}

/* Checkpoint: everything written so far is on disk in both files (or a failure was handled). */
static int checkpoint(mc_output *o, osession *s) {
    if (s->moc) {
        int r = sink_flush(s->moc, &s->m_good);
        if (r < 0) mirror_drop(o, s, r);
    }
    if (s->oc) {
        int r = sink_flush(s->oc, &s->good);
        if (r < 0) return main_failover(o, s, r);
    }
    keep_clear(s);
    space_check(o, s);
    return 0;
}

/* A pause: what has been written so far is on disk now, not with the next keyframe after it. As at every checkpoint not before the
   first sound: the header would not say where that starts. The next one is a second of recording later. */
static int file_save(mc_output *o, osession *s) {
    if (!s->oc || s->is_prev || !s->heard || s->ck_us == INT64_MIN) return 0;
    s->ck_us = s->v_us;
    return checkpoint(o, s);
}

static int file_write(mc_output *o, osession *s, AVPacket *p) {
    if (!strstr(o->url, "/FREE/")) mc_qc_disk(0);       /* QC: a folder of that name is a disk of its own, which goes on */
    if (!s->oc || p->stream_index < 0 || p->stream_index >= (int)s->oc->nb_streams) {   // old file that failed
        if (s->has_tb ? p->stream_index == s->vi : s->vst && p->stream_index == s->vst->index) lost_after(o);
        av_packet_unref(p);
        return 0;
    }
    AVRational tb = s->has_tb ? s->tbs[p->stream_index] : s->oc->streams[p->stream_index]->time_base;
    if (s->vst && p->stream_index == s->vst->index && (p->flags & AV_PKT_FLAG_KEY) && p->dts != AV_NOPTS_VALUE) {
        int64_t t = av_rescale_q(p->dts, tb, AV_TIME_BASE_Q);
        // 3.0.2: none before the very first picture: that wrote the header with nothing in the file yet, so it could not say where the
        // sound starts. ffmpeg then showed the sound 21 ms late, Apple's players (which guess) up to 44 ms early.
        if (s->ck_us == INT64_MIN) s->ck_us = t;
        else if (t - s->ck_us >= 1000000) {       // new fragment at this keyframe
            s->ck_us = t;
            int slow = atomic_load(&g_test_write_ms);
            if (slow > 0 && ++s->ck_n % atomic_load(&g_test_write_every) == 0) mc_sleep_us((int64_t)slow * 1000);
            int r = checkpoint(o, s);
            if (r < 0) { av_packet_unref(p); return r; }
            if (!s->oc) { lost_after(o); av_packet_unref(p); return 0; }
            // (p keeps its time base tb; sink_put rescales if a file that took over differs)
        }
    }
    if (!s->vst || p->stream_index != s->vst->index) s->heard = 1;
    else if (p->dts != AV_NOPTS_VALUE) s->v_us = av_rescale_q(p->dts, tb, AV_TIME_BASE_Q);
    if (o->spill_dir && !s->is_prev) keep_push(s, p, tb);
    if (s->moc) {
        AVPacket *m = av_packet_clone(p);
        int r = m ? sink_put(s->moc, m, tb, 0) : AVERROR(ENOMEM);
        av_packet_free(&m);
        if (r < 0) mirror_drop(o, s, r);
    }
    if (s->base_us == INT64_MIN) {   // spill file that took over with nothing kept: starts here
        int64_t t = p->dts != AV_NOPTS_VALUE ? p->dts : p->pts;
        s->base_us = t != AV_NOPTS_VALUE ? av_rescale_q(t, tb, AV_TIME_BASE_Q) : 0;
    }
    int r = sink_put(s->oc, p, tb, s->base_us);
    if (r < 0) r = main_failover(o, s, r);
    return r;
}

// ---- the write thread (files) ----
enum { WQ_PACKET = 0, WQ_OLD_NOW, WQ_SAVE, WQ_CLOSE };
typedef struct wq_item { struct wq_item *next; osession *w; AVPacket *p; int what; int64_t at; } wq_item;
#define WQ_US 5000000
#define WQ_BYTES (256LL << 20)
#define WQ_LEAST (8LL << 20)               // this much may always wait, whatever else holds memory
static _Atomic int64_t g_stop_wait_us = 60000000;      // after a stop: this long without one write = the disk is gone (a sleeping disk or a NAS may need 30 s)
void mc_output_debug_stop_wait(int ms) { atomic_store(&g_stop_wait_us, (int64_t)ms * 1000); }

static void job_put(mc_output *o, const char *path, AVFormatContext *oc, int64_t tc);

static void w_wait(mc_output *o, pthread_cond_t *c, int ms) {       // w_lock held
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME, &ts);
    ts.tv_nsec += (long)ms * 1000000;
    if (ts.tv_nsec >= 1000000000) { ts.tv_sec++; ts.tv_nsec -= 1000000000; }
    pthread_cond_timedwait(c, &o->w_lock, &ts);
}

static void *wq_main(void *arg) {
    mc_output *o = (mc_output *)arg;
#ifdef __APPLE__
    pthread_setname_np("output.files");
    pthread_set_qos_class_self_np(o->cfg.priority > 0 ? QOS_CLASS_USER_INTERACTIVE : QOS_CLASS_USER_INITIATED, 0);
#endif
    pthread_mutex_lock(&o->w_lock);
    for (;;) {
        while (!o->w_head && !o->w_end) pthread_cond_wait(&o->w_work, &o->w_lock);
        wq_item *i = o->w_head;
        if (!i) break;
        o->w_head = i->next;
        if (!o->w_head) o->w_tail = NULL;
        o->w_busy = 1;
        o->w_oldest_us = i->at;
        pthread_mutex_unlock(&o->w_lock);
        int size = 0;
        osession *w = i->w;
        if (i->what == WQ_PACKET) {
            size = i->p->size;
            if (atomic_load(&o->w_drop)) end_lost(o, i->p->stream_index == w->vi);
            else {
                int r = file_write(o, w, i->p);
                if (r < 0) atomic_store(&o->w_err, r);
            }
            av_packet_free(&i->p);
        } else if (i->what == WQ_OLD_NOW) {
            w->is_prev = 1;
            keep_clear(w);
        } else if (i->what == WQ_SAVE) {
            int r = atomic_load(&o->w_drop) ? 0 : file_save(o, w);
            if (r < 0) atomic_store(&o->w_err, r);
        } else {
            if (w->oc) job_put(o, w->path, w->oc, file_clock(o, w->tc, w->base_us, w->v_off));
            if (w->moc) job_put(o, w->mpath, w->moc, w->tc);          // its backup file
            free(w->path); free(w->mpath);
            keep_clear(w); free(w->keep); dead_free(w); free(w);
        }
        int64_t late = mc_now_us() - i->at;
        if (late > atomic_load(&o->w_behind_max)) atomic_store(&o->w_behind_max, late);
        free(i);
        atomic_fetch_sub(&g_waiting, size);
        atomic_store(&o->moved_us, mc_now_us());
        pthread_mutex_lock(&o->w_lock);
        o->w_bytes -= size;
        o->w_busy = 0;
        o->w_oldest_us = o->w_head ? o->w_head->at : 0;
        pthread_cond_broadcast(&o->w_room);
    }
    pthread_mutex_unlock(&o->w_lock);
    return NULL;
}

/* w_lock held, something waits. A long delay may take minutes to write after the stop: only a disk that takes nothing ends it. */
static void wq_stopped_long(mc_output *o) {
    int64_t t = atomic_load(&o->stop_us), m = atomic_load(&o->moved_us);
    if (!t) return;
    if (m > t) t = m;
    if (o->w_oldest_us > t) t = o->w_oldest_us;
    if (mc_now_us() - t > atomic_load(&g_stop_wait_us) && !atomic_exchange(&o->w_drop, 1))
        fprintf(stderr, "mc_output: %s: the disk took nothing for too long after the stop, the file ends earlier\n", o->url);
}

static int wq_add(mc_output *o, osession *w, int what, AVPacket *p) {
    wq_item *i = (wq_item *)calloc(1, sizeof(*i));
    if (!i) { av_packet_free(&p); return AVERROR(ENOMEM); }
    i->w = w; i->what = what; i->p = p; i->at = mc_now_us();
    int size = p ? p->size : 0;
    pthread_mutex_lock(&o->w_lock);
    // full: wait here as before 3.0.2. Then pictures wait for the encoder and the oldest are left out there; taking out
    // packets would spoil every picture up to the next keyframe.
    while (p && (o->w_head || o->w_busy) && !atomic_load(&o->w_err) && !atomic_load(&o->w_drop)
           && (o->w_bytes + size > WQ_BYTES || mc_now_us() - o->w_oldest_us > WQ_US
               || (o->w_bytes + size > WQ_LEAST && held_all() + size > held_limit()))) {
        atomic_store(&o->disk_us, mc_now_us());
        w_wait(o, &o->w_room, 50);
        wq_stopped_long(o);
    }
    if (o->w_tail) o->w_tail->next = i; else o->w_head = i;
    o->w_tail = i;
    if (!o->w_oldest_us) o->w_oldest_us = i->at;
    o->w_bytes += size;
    atomic_fetch_add(&g_waiting, size);
    pthread_cond_signal(&o->w_work);
    pthread_mutex_unlock(&o->w_lock);
    return 0;
}

/* Takes p. < 0: the recording cannot go on (found out by an earlier packet). */
static int wq_put(mc_output *o, osession *w, AVPacket *p) {
    int r = atomic_load(&o->w_err);
    if (r < 0) { if (p->stream_index == w->vi) lost_after(o); av_packet_unref(p); return r; }
    AVPacket *q = av_packet_alloc();
    if (!q || av_packet_make_refcounted(p) < 0) { av_packet_free(&q); av_packet_unref(p); return AVERROR(ENOMEM); }
    av_packet_move_ref(q, p);
    return wq_add(o, w, WQ_PACKET, q);
}

/* The opened file goes to the write thread; s keeps a copy of its streams (index and time base are all it needs). */
static void wq_hand_over(mc_output *o, osession *s) {
    AVFormatContext *copy = NULL;
    osession *w = (osession *)calloc(1, sizeof(*w));
    if (!w || avformat_alloc_output_context2(&copy, s->oc->oformat, NULL, s->path) < 0 || !copy) { free(w); return; }   // written here, as before
    for (unsigned i = 0; i < s->oc->nb_streams; i++) {
        AVStream *t = i < 2 + MC_MAX_XTRACKS ? avformat_new_stream(copy, NULL) : NULL;
        if (!t || avcodec_parameters_copy(t->codecpar, s->oc->streams[i]->codecpar) < 0) { avformat_free_context(copy); free(w); return; }
        t->time_base = w->tbs[i] = s->oc->streams[i]->time_base;
        t->avg_frame_rate = s->oc->streams[i]->avg_frame_rate;
    }
    if (!o->w_running) {
        o->w_end = 0;
        if (pthread_create(&o->w_thread, NULL, wq_main, o) != 0) { avformat_free_context(copy); free(w); return; }
        o->w_running = 1;
    }
    w->has_tb = 1;
    w->oc = s->oc; w->vst = s->vst; w->ast = s->ast; w->vi = s->vst ? s->vst->index : -1;
    for (int i = 0; i < MC_MAX_XTRACKS; i++) w->xst[i] = s->xst[i];
    w->path = s->path; w->good = s->good; w->base_us = s->base_us; w->ck_us = s->ck_us; w->ck_n = s->ck_n;
    w->moc = s->moc; w->mpath = s->mpath; w->m_good = s->m_good; w->tc = s->tc; w->v_off = s->v_off;
    w->heard = s->heard; w->fresh = s->fresh; w->m_fresh = s->m_fresh;
    s->path = s->mpath = NULL; s->moc = NULL;
    repoint_streams(s, copy);
    s->oc = copy;
    s->w = w;
}

/* Stop, or the recording failed: waits until everything is written and takes the file back. */
static void wq_take_back(mc_output *o, osession *s) {
    osession *w = s->w;
    pthread_mutex_lock(&o->w_lock);
    while (o->w_head || o->w_busy) { w_wait(o, &o->w_room, 100); wq_stopped_long(o); }
    o->w_end = 1;
    pthread_cond_signal(&o->w_work);
    pthread_mutex_unlock(&o->w_lock);
    if (o->w_running) { pthread_join(o->w_thread, NULL); o->w_running = 0; }
    pthread_mutex_lock(&o->lock);
    o->w_cur = NULL;
    pthread_mutex_unlock(&o->lock);
    avformat_free_context(s->oc);
    s->vst = s->ast = NULL;
    s->oc = w->oc; s->path = w->path; s->good = w->good; s->moc = w->moc; s->mpath = w->mpath; s->m_good = w->m_good; s->base_us = w->base_us; s->fresh = w->fresh; s->m_fresh = w->m_fresh;
    s->keep = w->keep; s->nkeep = w->nkeep; s->ckeep = w->ckeep;
    s->w = NULL;
    dead_free(w);
    free(w);
}

static int osession_open(mc_output *o, osession *s, char *err, int errlen) {
    memset(s, 0, sizeof(*s));
    s->ck_us = INT64_MIN;
    for (size_t i = 0; i < sizeof(s->last_dts) / sizeof(s->last_dts[0]); i++) s->last_dts[i] = INT64_MIN;
    const char *fmtname = o->format && o->format[0] ? o->format : guess_format(o->url);
    int ret = avformat_alloc_output_context2(&s->oc, NULL, fmtname, o->url);
    if (ret < 0 || !s->oc) {
        snprintf(err, errlen, "컨테이너를 결정할 수 없음 (%s)", o->url);
        return -1;
    }
    s->oc->interrupt_callback.callback = ointerrupt;
    s->oc->interrupt_callback.opaque = o;
    if (o->is_network) s->oc->flush_packets = 1;
    int gh = (s->oc->oformat->flags & AVFMT_GLOBALHEADER) ? 1 : 0;

    /* A server that is away: each attempt opens an encoder before it connects, and Replay's closed and opened again every time.
       It makes way for the first attempt and then at most every 30 s; the engine of the others is macOS's choice. */
    int64_t asked = mc_now_us();
    int skip = o->is_network && asked - o->way_last_us < 30000000;
    if (!skip) o->way_last_us = asked;
    if (o->is_network) o->way_tries++;       /* 0 again when it has connected */
    if (!o->cfg.share_key || !share_attach(o, s, gh, skip)) {
        int way = skip ? 0 : way_ask(o);
        int side = way_side_replay(o);
        s->venc = open_video_encoder(o, gh);
        way_done(o, s, way);
        if (side) way_side_done();
    }
    if (!s->venc && !s->shpar) {
        snprintf(err, errlen, "비디오 인코더를 열 수 없음 (%s)", o->vcodec ? o->vcodec : "h264");
        return -1;
    }
    if (o->cfg.cbr && o->cbr_fallback == 1) {   // once per output, not on every reconnect
        o->cbr_fallback = 2;
        owarn(o, "CBR 미지원 인코더 — VBR(최대값 고정)로 송출 중");
    }
    int pcm = is_prores_name(o->vcodec) &&
              (strcmp(s->oc->oformat->name, "mov") == 0);
    s->aenc = open_audio_encoder(o, pcm, gh);
    if (!s->aenc) {
        snprintf(err, errlen, "오디오 인코더를 열 수 없음");
        return -1;
    }
    s->vst = avformat_new_stream(s->oc, NULL);
    s->ast = avformat_new_stream(s->oc, NULL);
    if (!s->vst || !s->ast) {
        snprintf(err, errlen, "스트림 생성 실패");
        return -1;
    }
    open_timing_bsf(o, s);
    if (s->shpar) avcodec_parameters_copy(s->vst->codecpar, s->shpar);
    else if (s->vbsf) avcodec_parameters_copy(s->vst->codecpar, s->vbsf->par_out);   // extradata with the timing
    else avcodec_parameters_from_context(s->vst->codecpar, s->venc);
    avcodec_parameters_from_context(s->ast->codecpar, s->aenc);
    hevc_apple_tag(s->oc, s->vst);
    s->vst->time_base = s->shpar ? s->shtb : s->venc->time_base;
    s->vst->avg_frame_rate = s->shpar ? s->shfr : s->venc->framerate;
    s->ast->time_base = s->aenc->time_base;
    for (int i = 0; i < o->nx; i++) {
        s->xenc[i] = open_audio_encoder(o, pcm, gh);
        s->xst[i] = s->xenc[i] ? avformat_new_stream(s->oc, NULL) : NULL;
        if (!s->xst[i]) {
            snprintf(err, errlen, "오디오 트랙 %d 생성 실패", i + 2);
            return -1;
        }
        avcodec_parameters_from_context(s->xst[i]->codecpar, s->xenc[i]);
        s->xst[i]->time_base = s->xenc[i]->time_base;
    }

    if (s->venc && s->venc->pix_fmt != AV_PIX_FMT_VIDEOTOOLBOX) {
        s->sws = mc_sws_get(o->cfg.width, o->cfg.height, AV_PIX_FMT_BGRA, o->cfg.width, o->cfg.height,
                            s->venc->pix_fmt, SWS_BILINEAR);
        if (!s->sws) {
            snprintf(err, errlen, "색 변환기 생성 실패");
            return -1;
        }
        const int *c709 = sws_getCoefficients(SWS_CS_ITU709);
        sws_setColorspaceDetails(s->sws, c709, 1, c709, 0, 0, 1 << 16, 1 << 16);
    }

    s->achunk_frames = s->aenc->frame_size > 0 ? s->aenc->frame_size : 1024;
    s->achunk = (float *)malloc((size_t)s->achunk_frames * 2 * sizeof(float));
    if (o->nx > 0) s->xchunk = (float *)malloc((size_t)s->achunk_frames * 2 * sizeof(float) * o->nx);

    if (strncmp(o->url, "srt://", 6) == 0 && mc_srt_supported()) {
        // direct libsrt (live link statistics); listener waits for a caller without timing out
        int listener = strstr(o->url, "mode=listener") != NULL || strstr(o->url, "listen=1") != NULL;
        if (listener) ostatus(o, MC_STATE_CONNECTING, "SRT 리스너 — 수신 측 접속 대기 중…");
        o->io_deadline_us = listener ? 0 : mc_now_us() + 15000000;
        s->srt = mc_srt_open(o->url, 1, ointerrupt, o, err, errlen);
        o->io_deadline_us = 0;
        if (!s->srt) return -1;
        uint8_t *iobuf = (uint8_t *)av_malloc(1316);
        s->oc->pb = avio_alloc_context(iobuf, 1316, 1, s->srt, NULL, srt_write_cb, NULL);
        if (!s->oc->pb) {
            snprintf(err, errlen, "SRT 출력 버퍼 생성 실패");
            return -1;
        }
        s->oc->pb->max_packet_size = 1316;
        s->oc->flags |= AVFMT_FLAG_CUSTOM_IO;
        pthread_mutex_lock(&o->srt_lock);
        o->srt_live = s->srt;
        pthread_mutex_unlock(&o->srt_lock);
    } else if (!(s->oc->oformat->flags & AVFMT_NOFILE)) {
        int listener = strstr(o->url, "mode=listener") != NULL || strstr(o->url, "listen=1") != NULL;
        o->io_deadline_us = (o->is_network && !listener) ? mc_now_us() + 15000000 : 0;
        t_avlog[0] = 0;
        /* 3.0.0 (#124): rtmps:// / https:// check the certificate chain and host name against the system's root
         * list (/etc/ssl/cert.pem, always on macOS) instead of OpenSSL's build-time path (Homebrew's, missing on
         * other Macs). "Verify TLS certificate" off (last resort, e.g. a self-signed server) skips the check. */
        AVDictionary *tls_opts = NULL;
        if (strncasecmp(o->url, "rtmps://", 8) == 0 || strncasecmp(o->url, "https://", 8) == 0) {
            /* set both ways: this FFmpeg build's own default may be either */
            av_dict_set(&tls_opts, "tls_verify", o->cfg.tls_insecure ? "0" : "1", 0);
            if (!o->cfg.tls_insecure && access("/etc/ssl/cert.pem", R_OK) == 0) av_dict_set(&tls_opts, "ca_file", "/etc/ssl/cert.pem", 0);
        }
        s->fresh = !o->is_network && access(o->url, F_OK) != 0;
        ret = avio_open2(&s->oc->pb, o->url, AVIO_FLAG_WRITE, &s->oc->interrupt_callback, &tls_opts);
        av_dict_free(&tls_opts);
        o->io_deadline_us = 0;
        if (!o->is_network) s->path = strdup(o->url);
        if (ret < 0 && !o->is_network && o->mirror_dir && !o->cfg.packet_cb) {
            // main disk unusable: record to the backup folder instead (no mirror then)
            mkdir(o->mirror_dir, 0755);
            char *bp = same_volume(o->url, o->mirror_dir) ? NULL : path_in_dir(o->mirror_dir, o->url, "");
            s->fresh = bp && access(bp, F_OK) != 0;
            if (bp && avio_open2(&s->oc->pb, bp, AVIO_FLAG_WRITE, &s->oc->interrupt_callback, NULL) >= 0) {
                free(s->path);
                s->path = bp;
                ret = 0;
                pthread_mutex_lock(&o->lock);
                o->stats.main_failed = 1;
                free(o->cur_path);
                o->cur_path = strdup(bp);
                pthread_mutex_unlock(&o->lock);
                owarn(o, "녹화 파일을 만들 수 없어 백업 폴더에 녹화 중");
            } else {
                free(bp);
            }
        }
        if (ret < 0) {
            char e[128], raw[200];
            av_strerror(ret, e, sizeof(e));
            snprintf(raw, sizeof raw, o->is_network ? "연결 실패: %s" : "녹화 파일을 만들 수 없음: %s", e);
            stream_err_msg(o, err, (size_t)errlen, raw, ret, MC_SE_STAGE_OPEN, 0);
            return -1;
        }
    }
    AVDictionary *mopts = NULL;
    file_mux_opts(o, s->oc, &mopts);
    o->io_deadline_us = o->is_network ? mc_now_us() + 10000000 : 0;
    ret = avformat_write_header(s->oc, &mopts);
    o->io_deadline_us = 0;
    av_dict_free(&mopts);
    if (ret < 0) {
        char e[128], raw[200];
        av_strerror(ret, e, sizeof(e));
        snprintf(raw, sizeof raw, "헤더 쓰기 실패: %s", e);
        stream_err_msg(o, err, (size_t)errlen, raw, ret, MC_SE_STAGE_OPEN, 0);
        return -1;
    }
    if (s->path && s->oc->pb) {
        s->good = avio_tell(s->oc->pb);
        pthread_mutex_lock(&o->lock);
        int main_ok = !o->stats.main_failed;
        pthread_mutex_unlock(&o->lock);
        if (main_ok) mirror_open(o, s);
        if (!o->is_network && !o->cfg.packet_cb && o->cfg.priority >= 0) {
            wq_hand_over(o, s);
            pthread_mutex_lock(&o->lock);
            o->w_cur = s->w;
            pthread_mutex_unlock(&o->lock);
        }
    }
    pthread_mutex_lock(&o->lock);
    if (s->venc) snprintf(o->stats.encoder, sizeof(o->stats.encoder), "%s", s->venc->codec->name);      // shared: share_attach wrote it
    pthread_mutex_unlock(&o->lock);
    return 0;
}

// ---- clean-up on its own thread ----
typedef struct out_job { struct out_job *next; AVFormatContext *oc; int64_t tc; char path[]; } out_job;
void mc_output_debug_block(int ms, int mask) {
    for (int k = 0; k < 4; k++) if (mask & 1 << k) __atomic_store_n(&mc_qc_block_until[k], mc_now_us() + (int64_t)ms * 1000, __ATOMIC_RELAXED);
}
void mc_output_debug_slow_every(int n) { atomic_store(&g_test_write_every, n > 0 ? n : 1); }
static _Atomic int g_test_clean_ms, g_test_clean_inline;
void mc_output_debug_slow_disk(int write_ms, int clean_ms, int inline_clean) {
    atomic_store(&g_test_write_ms, write_ms);
    atomic_store(&g_test_clean_ms, clean_ms);
    atomic_store(&g_test_clean_inline, inline_clean);
}

static void job_do(mc_output *o, out_job *j) {
    int ms = atomic_load(&g_test_clean_ms);
    if (ms > 0) mc_sleep_us((int64_t)ms * 1000);
    if (j->oc) { int mv = is_movie(j->oc), r = sink_close(&j->oc, 1, NULL, 0); if (r < 0) close_failed(o, j->path, r); else index_later(o, mv, j->path, j->tc); }
    else unlink(j->path);
    free(j);
}

static void *job_main(void *arg) {
    mc_output *o = (mc_output *)arg;
#ifdef __APPLE__
    pthread_setname_np("output.files");
    pthread_set_qos_class_self_np(QOS_CLASS_UTILITY, 0);
#endif
    pthread_mutex_lock(&o->j_lock);
    for (;;) {
        while (!o->j_head && !o->j_stop) pthread_cond_wait(&o->j_cond, &o->j_lock);
        out_job *j = o->j_head;
        if (!j) break;
        o->j_head = j->next;
        if (!o->j_head) o->j_tail = NULL;
        o->j_busy = 1;
        pthread_mutex_unlock(&o->j_lock);
        job_do(o, j);
        pthread_mutex_lock(&o->j_lock);
        o->j_busy = 0;
        pthread_cond_broadcast(&o->j_cond);
    }
    pthread_mutex_unlock(&o->j_lock);
    return NULL;
}

/* Deletes `path`, or completes and closes the file `oc` at `path` (taken over), soon. */
static void job_put(mc_output *o, const char *path, AVFormatContext *oc, int64_t tc) {
    out_job *j = (out_job *)malloc(sizeof(*j) + (path ? strlen(path) : 0) + 1);
    if (!j) {
        if (oc) { int mv = is_movie(oc), r = sink_close(&oc, 1, NULL, 0); if (r < 0) close_failed(o, path, r); else index_later(o, mv, path, tc); } else unlink(path);
        return;
    }
    j->next = NULL; j->oc = oc; j->tc = tc;
    strcpy(j->path, path ? path : "");
    pthread_mutex_lock(&o->j_lock);
    if (!o->j_running && !atomic_load(&g_test_clean_inline)) o->j_running = pthread_create(&o->j_thread, NULL, job_main, o) == 0;
    if (o->j_running) {
        if (o->j_tail) o->j_tail->next = j; else o->j_head = j;
        o->j_tail = j;
        j = NULL;
        pthread_cond_broadcast(&o->j_cond);
    }
    pthread_mutex_unlock(&o->j_lock);
    if (j) job_do(o, j);
}

/* Everything put there is done. */
static void job_drain(mc_output *o) {
    pthread_mutex_lock(&o->j_lock);
    while (o->j_head || o->j_busy) pthread_cond_wait(&o->j_cond, &o->j_lock);
    pthread_mutex_unlock(&o->j_lock);
}

static void job_end(mc_output *o) {
    pthread_mutex_lock(&o->j_lock);
    o->j_stop = 1;                     // it empties its list first
    pthread_cond_broadcast(&o->j_cond);
    int running = o->j_running;
    pthread_mutex_unlock(&o->j_lock);
    if (running) pthread_join(o->j_thread, NULL);
    pthread_mutex_destroy(&o->j_lock);
    pthread_cond_destroy(&o->j_cond);
}

// ---- broadcast delay queue (output thread) ----
#ifndef SPOOL_SEG_US
#define SPOOL_SEG_US   (60LL * 1000000)       // new segment file every minute …
#endif
#define SPOOL_SEG_MAX  (512LL * 1024 * 1024)  // … or every 512 MB

static void spool_path(mc_output *o, int seg, char *buf, size_t n) {
    snprintf(buf, n, "%s/seg%06d.bin", o->spool_dir, seg);
}

static int spool_open(mc_output *o) {
    if (o->spool_dir || o->spool_failed || !o->cfg.delay_dir || !o->cfg.delay_dir[0]) return o->spool_dir != NULL;
    char d[1024];
    snprintf(d, sizeof(d), "%s/HongMix-delay-%d-%lld", o->cfg.delay_dir, (int)getpid(), (long long)mc_now_us());
    mkdir(o->cfg.delay_dir, 0755);
    if (mkdir(d, 0700) != 0 && errno != EEXIST) {
        o->spool_failed = 1;
        if (o->status_cb) o->status_cb(o->user, MC_STATE_RUNNING, "딜레이: 디스크 버퍼 폴더를 만들 수 없어 메모리로 진행");
        return 0;
    }
    o->spool_dir = strdup(d);
    o->w_fd = o->r_fd = -1;
    o->w_seg = o->r_seg = o->low_seg = 0;
    o->w_off = 0;
    o->w_seg_t0 = 0;
    return 1;
}

/* Deletes segment files nobody needs any more (everything before the oldest held disk packet). */
static void spool_gc(mc_output *o) {
    if (!o->spool_dir) return;
    int keep = o->w_fd >= 0 ? o->w_seg : o->w_seg + 1;
    for (int i = 0; i < o->dq_count; i++) {
        dq_ent *e = &o->dq[(o->dq_head + i) % o->dq_cap];
        if (!e->mem) { keep = e->seg; break; }
    }
    char path[1100];
    while (o->low_seg < keep) {
        if (o->r_fd >= 0 && o->r_seg == o->low_seg) { close(o->r_fd); o->r_fd = -1; }
        spool_path(o, o->low_seg, path, sizeof(path));
        job_put(o, path, NULL, 0);
        o->low_seg++;
    }
}

static void spool_close(mc_output *o) {
    if (!o->spool_dir) return;
    if (o->w_fd >= 0) close(o->w_fd);
    if (o->r_fd >= 0) close(o->r_fd);
    o->w_fd = o->r_fd = -1;
    job_drain(o);                      // the folder goes too
    char path[1100];
    for (int i = o->low_seg; i <= o->w_seg; i++) { spool_path(o, i, path, sizeof(path)); unlink(path); }
    rmdir(o->spool_dir);
    free(o->spool_dir);
    o->spool_dir = NULL;
    o->disk_bytes = 0;
    free(o->rbuf);
    o->rbuf = NULL;
    o->rbuf_cap = 0;
}

/* Appends the packet data to the current segment. 0 = ok (e filled), -1 = keep it in RAM. */
static int spool_write(mc_output *o, const AVPacket *pkt, dq_ent *e) {
    mc_qc_disk(1);
    if (!spool_open(o)) return -1;
    int64_t now = mc_now_us();
    if (o->w_fd >= 0 && (now - o->w_seg_t0 >= SPOOL_SEG_US || o->w_off >= SPOOL_SEG_MAX)) {
        close(o->w_fd);
        o->w_fd = -1;
        o->w_seg++;
    }
    if (o->w_fd < 0) {
        char path[1100];
        spool_path(o, o->w_seg, path, sizeof(path));
        o->w_fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
        o->w_off = 0;
        o->w_seg_t0 = now;
        if (o->w_fd < 0) goto fail;
    }
    {
        const uint8_t *p = pkt->data;
        int left = pkt->size;
        while (left > 0) {
            ssize_t n = write(o->w_fd, p, (size_t)left);
            if (n < 0 && errno == EINTR) continue;
            if (n <= 0) goto fail;
            p += n; left -= (int)n;
        }
    }
    e->mem = NULL;
    e->off = o->w_off;
    e->seg = o->w_seg;
    o->w_off += pkt->size;
    o->disk_bytes += pkt->size;
    return 0;
fail:
    // disk full / unplugged: from here on the delay is held in RAM (what is already on disk still airs)
    if (o->w_fd >= 0 && ftruncate(o->w_fd, o->w_off) != 0) { /* best effort */ }
    o->spool_failed = 1;
    if (o->status_cb) o->status_cb(o->user, MC_STATE_RUNNING, "딜레이: 디스크 공간 부족 또는 쓰기 실패 — 이후 구간은 메모리로 계속");
    return -1;
}

/* Reads a spooled packet back. NULL = lost (read error). */
static AVPacket *spool_read(mc_output *o, const dq_ent *e) {
    mc_qc_disk(1);
    if (o->r_fd < 0 || o->r_seg != e->seg) {
        if (o->r_fd >= 0) close(o->r_fd);
        char path[1100];
        spool_path(o, e->seg, path, sizeof(path));
        o->r_fd = open(path, O_RDONLY);
        o->r_seg = e->seg;
        if (o->r_fd < 0) return NULL;
    }
    AVPacket *p = av_packet_alloc();
    if (!p || av_new_packet(p, e->size) < 0) { av_packet_free(&p); return NULL; }
    int got = 0;
    while (got < e->size) {
        ssize_t n = pread(o->r_fd, p->data + got, (size_t)(e->size - got), e->off + got);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) { av_packet_free(&p); return NULL; }
        got += (int)n;
    }
    p->pts = e->pts; p->dts = e->dts; p->duration = e->duration;
    p->stream_index = e->stream_index; p->flags = e->flags;
    return p;
}

static void dq_push(mc_output *o, AVPacket *pkt, int video, AVRational tb, int64_t release, osession *old) {
    if (o->dq_count == o->dq_cap) {
        int nc = o->dq_cap ? o->dq_cap * 2 : 4096;
        dq_ent *nq = calloc(nc, sizeof(*nq));
        for (int i = 0; i < o->dq_count; i++) nq[i] = o->dq[(o->dq_head + i) % o->dq_cap];
        free(o->dq);
        o->dq = nq; o->dq_head = 0; o->dq_cap = nc;
    }
    int t = (o->dq_head + o->dq_count) % o->dq_cap;
    dq_ent *e = &o->dq[t];
    memset(e, 0, sizeof(*e));
    e->tb = tb;
    e->release = release;
    e->pts = pkt->pts; e->dts = pkt->dts; e->duration = pkt->duration;
    e->size = pkt->size; e->stream_index = pkt->stream_index; e->flags = pkt->flags;
    // side data (rare: encoder parameter changes) only survives in RAM
    int disk = o->cfg.delay_dir && o->cfg.delay_dir[0] && !o->spool_failed && pkt->side_data_elems == 0;
    if (!disk || spool_write(o, pkt, e) != 0) {
        e->mem = av_packet_clone(pkt);
        if (!e->mem) { if (video) lost_after(o); return; }      // no memory left: leave it out (an empty entry would be read as one on disk)
    }
    e->old = old;
    if (old) old->nheld++;
    o->dq_count++;
}

/* Removes the head entry; returns its packet (caller frees) or NULL when only dropping. */
static AVPacket *dq_pop(mc_output *o, int want) {
    dq_ent *e = &o->dq[o->dq_head];
    AVPacket *p = NULL;
    if (e->old) e->old->nheld--;
    if (e->mem) {
        if (want) p = e->mem; else av_packet_free(&e->mem);
        e->mem = NULL;
    } else {
        if (want) p = spool_read(o, e);
        o->disk_bytes -= e->size;
    }
    o->dq_head = (o->dq_head + 1) % o->dq_cap;
    o->dq_count--;
    return p;
}

static void dq_clear(mc_output *o) {
    while (o->dq_count > 0) dq_pop(o, 0);
    spool_close(o);
}

/* Writes held packets whose time has come. `all` = write everything. Handles a pending dump. */
static int dq_flush(mc_output *o, osession *s, int all) {
    if (atomic_exchange(&o->dump_req, 0) && o->dq_count > 0) {
        // keep from the newest video keyframe on (decoders need one), drop the rest, go live
        int keep_from = -1;
        for (int i = o->dq_count - 1; i >= 0; i--) {
            dq_ent *e = &o->dq[(o->dq_head + i) % o->dq_cap];
            if (s->vst && e->stream_index == s->vst->index && (e->flags & AV_PKT_FLAG_KEY)) { keep_from = i; break; }
        }
        int drop = keep_from < 0 ? o->dq_count : keep_from;
        // Timeline gap the dump creates, measured on one reference stream (video, else audio) and applied
        // to all streams, so A/V stay in sync. Only when something already went out: before that there is
        // no timeline to continue. Small overlaps after the shift are dropped by mux_write's dts check.
        osession *t = keep_from >= 0 && o->dq[(o->dq_head + keep_from) % o->dq_cap].old ? o->dq[(o->dq_head + keep_from) % o->dq_cap].old : s;
        AVStream *ref = !t->oc ? NULL : t->vst ? t->vst : t->ast;
        int ri = ref ? ref->index : -1;
        if (drop > 0 && ri >= 0 && ri < (int)(sizeof(t->last_dts) / sizeof(t->last_dts[0])) &&
            t->last_dts[ri] != INT64_MIN) {
            int64_t first_us = INT64_MIN, dur_us = 0;
            if (keep_from >= 0) {      // the kept keyframe is what airs next
                dq_ent *e = &o->dq[(o->dq_head + keep_from) % o->dq_cap];
                int64_t at = e->dts != AV_NOPTS_VALUE ? e->dts : e->pts;
                if (at != AV_NOPTS_VALUE && e->tb.den > 0) {
                    first_us = av_rescale_q(at, e->tb, AV_TIME_BASE_Q);
                    dur_us = e->duration > 0 ? av_rescale_q(e->duration, e->tb, AV_TIME_BASE_Q) : 0;
                }
            } else {                   // all dropped: live packets continue right after the newest held one
                for (int i = o->dq_count - 1; i >= 0; i--) {
                    dq_ent *e = &o->dq[(o->dq_head + i) % o->dq_cap];
                    int64_t at = e->dts != AV_NOPTS_VALUE ? e->dts : e->pts;
                    if (e->old || e->stream_index != ri || at == AV_NOPTS_VALUE || e->tb.den <= 0) continue;
                    dur_us = e->duration > 0 ? av_rescale_q(e->duration, e->tb, AV_TIME_BASE_Q) : 0;
                    first_us = av_rescale_q(at, e->tb, AV_TIME_BASE_Q) + dur_us;
                    break;
                }
            }
            if (first_us != INT64_MIN) {
                // last_dts is what was written (already shifted); first_us is a held, unshifted timestamp
                int64_t last_us = av_rescale_q(t->last_dts[ri], ref->time_base, AV_TIME_BASE_Q);
                int64_t gap = first_us - t->dump_off_us - (last_us + dur_us);
                if (gap > 0) t->dump_off_us += gap;
            }
        }
        for (int i = 0; i < drop; i++) dq_pop(o, 0);
        o->delay_off = 1;
        all = 1;
        spool_gc(o);
    }
    int64_t now = mc_now_us();
    int popped = 0;
    while (o->dq_count > 0 && (all || o->dq[o->dq_head].release <= now)) {
        if (!all && pk_first(o)) break;
        atomic_store(&o->dq_due, all ? 0 : o->dq[o->dq_head].release);
        AVRational etb = o->dq[o->dq_head].tb;
        int si = o->dq[o->dq_head].stream_index;
        osession *t = o->dq[o->dq_head].old ? o->dq[o->dq_head].old : s;     // a split's old file gets what belongs to it
        int held = o->dq[o->dq_head].size;
        AVPacket *p = dq_pop(o, 1);
        if (atomic_load(&o->stop)) { atomic_fetch_sub(&o->end_bytes, held); atomic_store(&o->moved_us, mc_now_us()); }
        if (p && (!t->oc || p->stream_index < 0 || p->stream_index >= (int)t->oc->nb_streams)) av_packet_free(&p);
        if (p) {   // held from an earlier session: its time base may differ from this muxer's
            AVRational stb = t->oc->streams[p->stream_index]->time_base;
            if (etb.den > 0 && av_cmp_q(etb, stb) != 0) av_packet_rescale_ts(p, etb, stb);
            apply_dump_off(t, p, stb);
        }
        popped = 1;
        if (!p) {   // unreadable from disk: skip it (decoder recovers at the next keyframe)
            if (s->vst && si == s->vst->index) lost_after(o);      // (an old file has the same streams)
            continue;
        }
        int size = p->size;
        o->io_deadline_us = o->is_network ? mc_now_us() + 5000000 : 0;
        int64_t sent = mc_now_us();
        int ret = mux_write(o, t, p);
        if (s->srt) srt_look(o, s, mc_now_us());
        else if (o->is_network) net_note(o, size, mc_now_us() - sent);
        o->io_deadline_us = 0;
        av_packet_free(&p);
        if (ret < 0) return ret;
        pthread_mutex_lock(&o->lock);
        o->stats.bytes_written += size;
        o->kbps_bytes += size;
        if (now - o->kbps_t0 >= 1000000) {
            o->stats.kbps = (double)o->kbps_bytes * 8.0 / 1000.0 / ((now - o->kbps_t0) / 1e6);
            o->kbps_bytes = 0;
            o->kbps_t0 = now;
        }
        pthread_mutex_unlock(&o->lock);
    }
    atomic_store(&o->dq_due, !all && o->dq_count > 0 && o->dq[o->dq_head].release <= now ? o->dq[o->dq_head].release : 0);
    if (popped) spool_gc(o);
    if (o->old) old_close(o);
    pthread_mutex_lock(&o->lock);
    o->stats.delay_buffered_ms = o->dq_count > 0
        ? (int)((o->cfg.delay_ms > 0 ? o->cfg.delay_ms : 0) - (o->dq[o->dq_head].release - now) / 1000) : 0;
    if (o->stats.delay_buffered_ms < 0) o->stats.delay_buffered_ms = 0;
    o->stats.delay_on_disk = o->spool_dir != NULL && !o->spool_failed;
    o->stats.delay_disk_bytes = o->disk_bytes;
    pthread_mutex_unlock(&o->lock);
    return 0;
}

void mc_output_dump_delay(mc_output *o) {
    if (o) atomic_store(&o->dump_req, 1);
}

/* VideoToolbox's H.264 has no VUI timing, so receivers that read the frame rate from the stream
   header (e.g. AJA BRIDGE LIVE) estimate it from arrival and report 58.94 instead of 59.94.
   h264_metadata adds timing_info (time_scale / num_units_in_tick = 2 × fps) — header only, the
   picture data is untouched. On failure the output simply runs without it. */
static void open_timing_bsf(mc_output *o, osession *s) {
    if (!s->venc || s->venc->codec_id != AV_CODEC_ID_H264 || !s->venc->codec ||
        !strstr(s->venc->codec->name, "videotoolbox") || o->cfg.packet_cb) return;
    const AVBitStreamFilter *f = av_bsf_get_by_name("h264_metadata");
    AVBSFContext *b = NULL;
    if (!f || av_bsf_alloc(f, &b) < 0) return;
    char tick[48];
    snprintf(tick, sizeof tick, "%d/%d", 2 * o->cfg.fps_num, o->cfg.fps_den);
    if (avcodec_parameters_from_context(b->par_in, s->venc) < 0 ||
        av_opt_set(b->priv_data, "tick_rate", tick, 0) < 0) { av_bsf_free(&b); return; }
    b->time_base_in = s->venc->time_base;
    if (av_bsf_init(b) < 0) { av_bsf_free(&b); return; }
    s->vbsf = b;
}

/* 3.0.2 (#143): CEA-608 closed captions. Each encoded H.264 frame of an output with captions on gets one
   A/53 cc_data triple as an SEI NAL (user_data_registered_itu_t_t35, "GA94"), put right before the frame's first
   slice. Done on the encoded packet, not through FFmpeg's a53cc: FFmpeg 9's VideoToolbox encoder fails the frame
   ("Invalid data") when it appends captions to an SEI that VideoToolbox wrote itself. Any problem here leaves
   the packet as it was (the frame always goes out). Packets are Annex B (VideoToolbox/x264 in FFmpeg). */
static size_t cc_sei_nal(const uint8_t t[3], int count, uint8_t *out) {
    /* 3.0.2 review: A/53 wants a fixed cc_count per frame rate (20 at 29.97, 10 at 59.94, 24 at 25 …):
       the 608 triple first, then cc_valid = 0 padding (0xFA 00 00) */
    if (count < 1) count = 1;
    if (count > 31) count = 31;
    uint8_t payload[9 + 31 * 3 + 1];
    size_t m = 0;
    const uint8_t head[9] = {0xB5, 0x00, 0x31, 'G', 'A', '9', '4', 0x03, (uint8_t)(0x40 | count)};
    memcpy(payload, head, sizeof head); m = sizeof head;
    payload[m++] = 0xFF;                   /* em_data (reserved) */
    payload[m++] = t[0]; payload[m++] = t[1]; payload[m++] = t[2];
    for (int k = 1; k < count; k++) { payload[m++] = 0xFA; payload[m++] = 0x00; payload[m++] = 0x00; }
    payload[m++] = 0xFF;                   /* marker_bits */
    uint8_t raw[2 + sizeof payload + 1];
    size_t n = 0;
    raw[n++] = 0x04;                       /* payloadType 4 */
    raw[n++] = (uint8_t)m;                 /* payloadSize */
    memcpy(raw + n, payload, m); n += m;
    raw[n++] = 0x80;                       /* rbsp trailing bits */
    size_t o = 0;
    out[o++] = 0; out[o++] = 0; out[o++] = 0; out[o++] = 1; out[o++] = 0x06;   /* start code, nal_unit_type 6 */
    int zeros = 0;
    for (size_t i = 0; i < n; i++) {       /* emulation prevention */
        if (zeros >= 2 && raw[i] <= 3) { out[o++] = 0x03; zeros = 0; }
        out[o++] = raw[i];
        zeros = raw[i] == 0 ? zeros + 1 : 0;
    }
    return o;
}

static void insert_cc(mc_output *o, osession *s, AVPacket *pkt) {
    if (!o->cc || !s->venc || s->venc->codec_id != AV_CODEC_ID_H264 || !pkt->data || pkt->size < 5) return;
    uint8_t t[3];
    mc_cc608_next(o->cc, t);               /* one slot per frame (no B-frames: packet order = frame order) */
    const uint8_t *d = pkt->data;
    int at = -1;
    for (int i = 0; i + 3 < pkt->size; i++) {   /* first VCL NAL (1 = slice, 5 = IDR), 3- or 4-byte start code */
        if (d[i] == 0 && d[i + 1] == 0 && d[i + 2] == 1) {
            int type = d[i + 3] & 0x1F;
            if (type == 1 || type == 5) { at = (i > 0 && d[i - 1] == 0) ? i - 1 : i; break; }
            i += 2;
        }
    }
    if (at < 0) return;
    uint8_t nal[256];
    int fn = o->cfg.fps_num > 0 ? o->cfg.fps_num : 30000, fd = o->cfg.fps_den > 0 ? o->cfg.fps_den : 1001;
    size_t nn = cc_sei_nal(t, (int)((600.0 * fd) / fn + 0.5), nal);
    AVPacket *np = av_packet_alloc();
    if (!np) return;
    if (av_new_packet(np, pkt->size + (int)nn) < 0 || av_packet_copy_props(np, pkt) < 0) { av_packet_free(&np); return; }
    memcpy(np->data, d, (size_t)at);
    memcpy(np->data + at, nal, nn);
    memcpy(np->data + at + nn, d + at, (size_t)(pkt->size - at));
    av_packet_unref(pkt);
    av_packet_move_ref(pkt, np);
    av_packet_free(&np);
}

void mc_output_tap(mc_output *o, mc_packet_tap cb, void *user) {
    if (!o) return;
    pthread_mutex_lock(&o->tap_lock);
    o->tap_cb = cb; o->tap_user = user;
    atomic_store(&o->tap_on, cb != NULL);
    pthread_mutex_unlock(&o->tap_lock);
}

static void tap_packet(mc_output *o, const AVStream *st, AVRational tb, const AVPacket *pkt) {
    const AVCodecParameters *p = st->codecpar;
    if (p->codec_id != AV_CODEC_ID_H264 || pkt->pts == AV_NOPTS_VALUE || pkt->size < 4 || pkt->data[0] || pkt->data[1]) return;
    int annexb = p->extradata_size > 4 && !p->extradata[0] && !p->extradata[1];
    pthread_mutex_lock(&o->tap_lock);
    if (o->tap_cb) o->tap_cb(o->tap_user, pkt->data, pkt->size, (pkt->flags & AV_PKT_FLAG_KEY) != 0,
                             av_rescale_q(pkt->pts, tb, (AVRational){1, 1000}), annexb ? p->extradata : NULL, annexb ? p->extradata_size : 0);
    pthread_mutex_unlock(&o->tap_lock);
}

/* One packet that came out of an encoder (time base tb): to its file, into the delay, or out. < 0: this output cannot go on. */
static int write_one(mc_output *o, osession *s, AVStream *st, AVRational tb, AVPacket *pkt, int video) {
    osession *dst = s;   // muxer this packet goes to
    AVStream *dst_st = st;
    if (video && atomic_load_explicit(&o->tap_on, memory_order_relaxed)) tap_packet(o, st, tb, pkt);
    if (video) {
        // After a split, video packets of frames before the cut still belong to the old file.
        // No B-frames: packets come out in input order, so the first one at/after the cut ends it.
        if (s->prev && !s->prev_vdone && pkt->pts != AV_NOPTS_VALUE && pkt->pts < s->cut_v) {
            dst = s->prev;
            dst_st = s->prev->vst;
        } else if (s->prev) {
            s->prev_vdone = 1;
        }
        if (dst->v_off) {   // rebase: each file's video starts at 0
            if (pkt->pts != AV_NOPTS_VALUE) pkt->pts -= dst->v_off;
            if (pkt->dts != AV_NOPTS_VALUE) pkt->dts -= dst->v_off;
        }
    }
    st = dst_st;
    av_packet_rescale_ts(pkt, tb, st->time_base);
    pkt->stream_index = st->index;
    if (o->ts_offset_us) {      // continue the timeline of the held packets from before a reconnect
        int64_t off = av_rescale_q(o->ts_offset_us, AV_TIME_BASE_Q, st->time_base);
        if (pkt->pts != AV_NOPTS_VALUE) pkt->pts += off;
        if (pkt->dts != AV_NOPTS_VALUE) pkt->dts += off;
    }
    apply_dump_off(dst, pkt, st->time_base);   // after a delay dump (0 otherwise)
    {
        int64_t t = pkt->dts != AV_NOPTS_VALUE ? pkt->dts : pkt->pts;
        if (pkt->pts != AV_NOPTS_VALUE && pkt->pts > t) t = pkt->pts;
        if (t != AV_NOPTS_VALUE) {
            int64_t end = av_rescale_q(t + (pkt->duration > 0 ? pkt->duration : 0), st->time_base, AV_TIME_BASE_Q);
            if (end > o->content_end_us) o->content_end_us = end;
        }
    }
    int size = pkt->size;
    if (o->cfg.delay_ms > 0 && !o->delay_off) {
        // broadcast delay: hold the encoded packet (RAM, or disk segments for long delays; no re-encode, no quality loss)
        dq_push(o, pkt, st->codecpar->codec_type == AVMEDIA_TYPE_VIDEO, st->time_base, mc_now_us() + (int64_t)o->cfg.delay_ms * 1000 - o->late_us, dst->is_prev ? dst : NULL);
        av_packet_unref(pkt);
        if (s->is_prev) return 0;       // the end of an old file's sound: written when its time comes
        return dq_flush(o, s, 0);
    }
    o->io_deadline_us = o->is_network ? mc_now_us() + 5000000 : 0;
    int64_t sent = o->is_network ? mc_now_us() : 0;
    int ret = mux_write(o, dst, pkt);
    if (sent && s->srt) srt_look(o, s, mc_now_us());
    else if (sent) net_note(o, size, mc_now_us() - sent);
    o->io_deadline_us = 0;
    if (ret < 0) return ret;
    pthread_mutex_lock(&o->lock);
    o->stats.bytes_written += size;
    o->kbps_bytes += size;
    int64_t now = mc_now_us();
    if (now - o->kbps_t0 >= 1000000) {
        o->stats.kbps = (double)o->kbps_bytes * 8.0 / 1000.0 / ((now - o->kbps_t0) / 1e6);
        o->kbps_bytes = 0;
        o->kbps_t0 = now;
    }
    pthread_mutex_unlock(&o->lock);
    return 0;
}

/* The encoder's number of a picture that goes in, and back again when it comes out (0 = one of the blank ones). */
static int64_t venc_in(osession *s, int64_t pts) {
    if (!s->blank) s->v_sent = pts + 1;
    int64_t by = s->pad;
    for (int i = 0; i < s->nskip; i++) by += s->skip[i].to - s->skip[i].from;
    return pts + by;
}
static int venc_out(osession *s, AVPacket *p) {
    int64_t by = s->pad;
    for (int i = 0; i < s->nskip && p->pts >= s->skip[i].from; i++) {
        if (p->pts < s->skip[i].to) { s->blank_out = i == s->nskip - 1; return 0; }
        by += s->skip[i].to - s->skip[i].from;
    }
    p->pts -= by;
    if (p->dts != AV_NOPTS_VALUE) p->dts -= by;
    s->v_came = p->pts + 1;
    return 1;
}
static void venc_new(osession *s) { s->v_sent = s->v_came = s->pad = 0; s->nskip = 0; }      /* another encoder */

static int write_packets(mc_output *o, osession *s, AVCodecContext *enc, AVStream *st) {
    AVPacket *pkt = av_packet_alloc();
    int ret = 0;
    for (;;) {
        ret = avcodec_receive_packet(enc, pkt);
        if (ret == AVERROR(EAGAIN) || ret == AVERROR_EOF) {
            ret = 0;
            break;
        }
        if (ret < 0) break;
        if (enc == s->venc && pkt->pts == WAY_FIRST_PTS) { av_packet_unref(pkt); continue; }
        if (enc == s->venc && pkt->pts != AV_NOPTS_VALUE && !venc_out(s, pkt)) { av_packet_unref(pkt); continue; }
        if (enc == s->venc) insert_cc(o, s, pkt);      /* 3.0.2 (#143): off = returns at once */
        if (enc == s->venc && pkt->pts != AV_NOPTS_VALUE) {      // no B-frames: pictures come out in order, one per tick
            pthread_mutex_lock(&o->lock);
            if (pkt->pts > o->c_out + 1) o->c_hole += pkt->pts - o->c_out - 1;
            if (pkt->pts > o->c_out) o->c_out = pkt->pts;
            pthread_mutex_unlock(&o->lock);
        }
        if (enc == s->venc && s->vbsf) {
            // 1 packet in, 1 out (header rewrite); a packet the filter rejects is passed through as is
            AVPacket *raw = av_packet_clone(pkt);
            if (av_bsf_send_packet(s->vbsf, pkt) < 0 || av_bsf_receive_packet(s->vbsf, pkt) < 0) {
                av_packet_unref(pkt);
                if (raw) av_packet_move_ref(pkt, raw);
            }
            av_packet_free(&raw);
        }
        if (o->fan) { share_fan(o->fan, s->sh_gen, pkt); av_packet_unref(pkt); continue; }      // a shared encoder: to every output on it
        if (o->cfg.packet_cb) {
            // instant replay: hand the encoded frame to the replay store instead of muxing it
            if (st == s->vst) {
                int was = atomic_exchange(&o->stage, 2);
                int64_t t = mc_now_us();
                o->cfg.packet_cb(o->cfg.packet_user, pkt->data, pkt->size, pkt->pts + o->base_tick,
                                 (pkt->flags & AV_PKT_FLAG_KEY) != 0);
                int64_t took = mc_now_us() - t; o->t_mux_now += took;
                if (took > o->t_mux_max) o->t_mux_max = took;       /* sound too: write_max missed a line that stood still at a packet of sound */
                atomic_store(&o->stage, was);
            }
            pthread_mutex_lock(&o->lock);
            o->stats.bytes_written += pkt->size;
            pthread_mutex_unlock(&o->lock);
            av_packet_unref(pkt);
            continue;
        }
        ret = write_one(o, s, st, enc->time_base, pkt, enc == s->venc && s->venc);
        if (ret < 0) break;
    }
    av_packet_free(&pkt);
    return ret;
}

#ifdef __APPLE__
static void free_pb(void *opaque, uint8_t *data) {
    (void)data;
    CFRelease((CFTypeRef)opaque);
}
#endif

/* A stream on a line slower than its rate. Pictures were left out for it, and the encoder, which counts by time stamps, gave the next one
   all the bits of those: it took the line longer still, and more were left out (5, 58, 101 pictures in a row ... 4.5 s). So the encoder
   makes less than the line takes, until nothing waits any more, and then goes back up step by step. HONGMIX_QC_FULLRATE = as before. */
static int venc_rate(mc_output *o, AVCodecContext *c, int kbps) {
    int64_t br = (int64_t)kbps * 1000;
#ifdef __APPLE__
    if (strstr(c->codec->name, "videotoolbox")) {
        /* the session is the third field of its private data (qc_note_encoder); FFmpeg has no call for this */
        const struct { const void *cls; enum AVCodecID codec; VTCompressionSessionRef session; } *v = c->priv_data;
        if (avcodec_version() >> 16 != LIBAVCODEC_VERSION_MAJOR || !v || v->codec != c->codec_id || !v->session || CFGetTypeID(v->session) != VTCompressionSessionGetTypeID()) return -1;
        /* below the set rate the limit is tight, as the line is; back at it, the one from the start */
        int64_t full = (int64_t)o->cfg.video_kbps * 1000;
        int bytes = (int)((br >= full ? stream_cap(full) : br) / 8), one = 1;
        OSStatus r;
        CFNumberRef n = CFNumberCreate(NULL, kCFNumberSInt64Type, &br), b = CFNumberCreate(NULL, kCFNumberIntType, &bytes), t = CFNumberCreate(NULL, kCFNumberIntType, &one);
        const void *two[2] = { b, t };
        CFArrayRef lim = CFArrayCreate(NULL, two, 2, &kCFTypeArrayCallBacks);
        r = VTSessionSetProperty(v->session, kVTCompressionPropertyKey_AverageBitRate, n);
        if (!r) r = VTSessionSetProperty(v->session, kVTCompressionPropertyKey_DataRateLimits, lim);
        CFRelease(lim); CFRelease(n); CFRelease(b); CFRelease(t);
        return r ? -1 : 0;
    }
#endif
    /* libx264 looks at these before each picture; other encoders never do */
    if (strcmp(c->codec->name, "libx264")) return -1;
    c->bit_rate = c->rc_max_rate = br;
    if (c->rc_min_rate) c->rc_min_rate = br;
    c->rc_buffer_size = (int)br;
    return 0;
}
/* Output thread, before each picture of its own encoder; `waiting` = pictures behind it. */
static _Atomic int g_follow_line = 1;
/* What a delayed stream sends now was encoded a while ago: making less shows only after the delay, so the next step waits for that. A long
   delay (30 s and more) is left alone: by then the line is another one. */
static int rate_delayed(mc_output *o) { return o->cfg.delay_ms > 30000 && !o->delay_off; }
static int64_t rate_late(mc_output *o) { return o->cfg.delay_ms > 0 && !o->delay_off ? o->cfg.delay_ms * 1000LL : 0; }
/* CBR means the rate that was set, always. Only VBR makes less on a slow line. */
static int rate_follows(mc_output *o) { return !o->cfg.cbr && atomic_load(&g_follow_line) && !rate_delayed(o); }
/* SRT does not wait for a slow line: what comes too late is thrown away, the picture at the other end breaks up, and nothing here showed it.
   So its own numbers are looked at ten times a second. Packets lost and sent again in time are normal and change nothing. A line that is too
   slow shows before anything is lost: more and more waits for the answer of the other end, and the answers take longer. */
static void srt_look(mc_output *o, osession *s, int64_t now) {
    if (!s->srt || now - o->srt_t0 < 100000) return;
    mc_srt_stats st;
    mc_srt_get_stats(s->srt, &st);
    int first = !o->srt_t0 || o->srt_for != s->srt || !st.connected || st.given < o->srt_given[0] || now - o->srt_t0 > 5000000;
    int64_t drop = st.dropped - o->srt_drop;
    o->srt_t0 = now; o->srt_drop = st.dropped;
    int k = first ? 0 : o->srt_n < 5 ? o->srt_n : 5;
    if (first) { o->srt_n = o->srt_bad = o->srt_good = o->srt_broke = 0; o->srt_rtt = st.rtt_ms; o->srt_for = s->srt; }
    else if (st.rtt_ms < o->srt_rtt) o->srt_rtt = st.rtt_ms;
    else o->srt_rtt += (st.rtt_ms - o->srt_rtt) * 0.002;                       /* a longer way from now on: known after a minute or so */
    for (int i = k < 5 ? k : 4; i > 0; i--) { o->srt_at[i] = o->srt_at[i - 1]; o->srt_given[i] = o->srt_given[i - 1]; o->srt_taken[i] = o->srt_taken[i - 1]; o->srt_sent[i] = o->srt_sent[i - 1]; o->srt_lost[i] = o->srt_lost[i - 1]; }
    o->srt_at[0] = now; o->srt_given[0] = st.given; o->srt_taken[0] = st.taken; o->srt_sent[0] = st.pkts; o->srt_lost[0] = st.lost;
    if (o->srt_n < 5) o->srt_n++;
    int more = o->srt_n - 1;
    int64_t t = more > 0 ? now - o->srt_at[more] : 0, taken = st.taken - o->srt_taken[more], given = st.given - o->srt_given[more];
    int64_t sent = st.pkts - o->srt_sent[more], lost = st.lost - o->srt_lost[more], through = (sent > lost ? sent - lost : 0) * 1316;
    /* `taken` stands still or goes back while a lost packet is waited for: then what was sent less what was lost, a little too much by nature */
    if (taken < through / 2) taken = through * 85 / 100;
    int longer = st.rtt_ms > o->srt_rtt + (st.latency_ms > 80 ? st.latency_ms / 4 : 20);
    /* with a long latency much is lost and sent again before any of it is late: a queue in the line that grows and runs over shows it */
    int less = st.rtt_ms > o->srt_rtt + 60 && lost * 50 > sent;
    int bad = !first && (drop > 0 || less || (longer && st.buffer_ms * 10 > st.latency_ms * 6));
    o->srt_bad = bad ? o->srt_bad + 1 : 0;
    int can = rate_follows(o);
    /* loss alone, with the rest getting through as fast as it is made, does not get better with a smaller picture */
    int slow = o->srt_bad >= 3 && t > 0 && (longer || taken * 10 < given * 9);
    int kbps = slow ? (int)(taken * 8000 / t) : 0;
    if (slow && kbps < 1) kbps = 1;
    /* what is sent again and arrives late makes the line look faster than it is: the least of this time counts */
    if (!bad) o->srt_least = 0;
    else if (slow && (!o->srt_least || kbps < o->srt_least)) o->srt_least = kbps;
    if (slow && o->srt_bad > 6) kbps = o->srt_least;
    atomic_store(&o->net_kbps, kbps);
    atomic_store(&o->srt_leave, can && slow);
    atomic_store(&o->srt_slow, slow && o->srt_bad >= 10);
    /* what was thrown away stays in the picture until the next whole one: that one comes as soon as the line is free again */
    if (drop > 0 && !first) { o->srt_broke = 1; o->srt_good = 0; }
    else if (o->srt_broke && ++o->srt_good >= 3 && now - o->key_at >= 4000000) {
        o->srt_broke = 0;
        o->key_at = now;
        if (atomic_load(&g_follow_line) && s->venc && !rate_late(o)) s->force_key = 1;
    }
    if (o->srt_bad >= 10 && (!can || (!slow && !o->rate_now) || (o->rate_now && o->rate_now <= rate_least(o))) && !o->srt_said) { o->srt_said = o->line_told = 1; owarn(o, "인터넷이 이 스트림의 비트레이트보다 느립니다 — 받는 쪽 화면이 깨질 수 있습니다"); }
    if (o->srt_bad == 40 && o->rate_now && o->rate_now <= rate_least(o)) mc_srt_limit(s->srt, 0);      /* four seconds: the limit does not help, or is in the way */
    if (!bad && o->srt_said && ++o->srt_said > 300) o->srt_said = 0;       /* half a minute without: may be said again */
}

void mc_output_follow_line(int on) { atomic_store(&g_follow_line, on != 0); }
/* A stream that keeps its rate on a line too slow for it leaves pictures out: that is said, at most every half a minute. */
static void line_warn(mc_output *o, osession *s) {
    if (o->line_told) {        /* good for 5 s: the words go away again (a lowered rate has its own) */
        int64_t t = mc_now_us();
        if (atomic_load(&o->net_slow) || (s->srt && o->srt_bad) || o->rate_now) o->line_good = 0;
        else if (!o->line_good) o->line_good = t;
        else if (t - o->line_good >= 5000000) { o->line_told = 0; o->line_good = 0; ostatus(o, MC_STATE_RUNNING, "%s", "송출 중"); }
    }
    if (!o->is_network || s->srt || rate_follows(o) || !atomic_load(&o->net_slow)) return;       /* SRT: srt_look */
    int64_t now = mc_now_us();
    if (o->line_said && now - o->line_said < 30000000) return;
    o->line_said = now; o->line_told = 1; o->line_good = 0;
    owarn(o, "인터넷이 이 스트림의 비트레이트보다 느립니다 — 받는 쪽 화면이 깨질 수 있습니다");
}
static void rate_follow(mc_output *o, osession *s, int waiting) {
    static int off = -1;
    if (off < 0) off = getenv("HONGMIX_QC_FULLRATE") != NULL;
    int full = o->cfg.video_kbps;
    if (off || !o->is_network || !s->venc || full <= 0 || (!rate_follows(o) && !o->rate_now)) return;
    int64_t now = mc_now_us();
    int fps = o->cfg.fps_num / (o->cfg.fps_den > 0 ? o->cfg.fps_den : 1), cur = o->rate_now ? o->rate_now : full, line = atomic_load(&o->net_kbps);
    if (!s->rate_seen) { s->rate_seen = 1; o->rate_calm = o->rate_up = 0; o->rate_hold = 5000000; }        /* a new connection: perhaps another line */
    if (line > 0 && (s->srt || waiting >= (fps / 6 > 4 ? fps / 6 : 4))) {
        o->rate_calm = 0;
        if (now - o->rate_at >= 700000 + rate_late(o)) {
            /* SRT sends what was lost again on the same line, so it needs more room to get over it */
            int part = s->srt ? (o->srt_bad > 12 ? 60 : 75) : waiting > fps / 2 ? 65 : 85;
            int want = (int)((int64_t)(line - (net_full(o) - full)) * part / 100);
            if (s->srt && want < cur * 2 / 5) want = cur * 2 / 5;          /* perhaps only a gap in the line */
            if (want < rate_least(o)) want = rate_least(o);
            if (want < cur * 97LL / 100) {
                if (o->rate_up && now - o->rate_up < 15000000 + o->rate_hold + rate_late(o)) o->rate_hold = o->rate_hold * 2 > 120000000 ? 120000000 : o->rate_hold * 2;      /* that was too much */
                o->rate_up = 0;
                cur = want; o->rate_at = now; o->rate_line = line;
            }
        }
    } else if (line > 0 || waiting > 2 || (s->srt && (o->srt_bad || o->srt_broke))) o->rate_calm = 0;
    else if (!o->rate_calm) o->rate_calm = now;
    else if (cur >= full && now - o->rate_calm > 180000000) o->rate_hold = 5000000;       /* three good minutes */
    else if (cur < full && now - o->rate_calm >= o->rate_hold + rate_late(o)) {
        int step = full / 10;
        if (s->srt && step > cur * 15 / 100) step = cur * 15 / 100;          /* one step too many breaks the picture here */
        cur = cur + step >= full ? full : cur + step;
        o->rate_calm = o->rate_up = now;
        o->rate_line = 0;
    }
    if (!atomic_load(&g_follow_line)) cur = full;      /* switched off meanwhile */
    int was = o->rate_now;
    o->rate_now = cur < full ? cur : 0;
    if (s->rate_set != o->rate_now) {
        if (venc_rate(o, s->venc, cur) < 0) { o->rate_now = was; s->rate_set = was; o->rate_at = now + 60000000; return; }      /* it does not take one: nothing is claimed */
        fprintf(stderr, "mc_output: a stream goes on with %d of %d kbit/s (the line takes %d, %d pictures wait)\n", cur, full, line, waiting);
        s->rate_set = o->rate_now;
        if (s->srt && !rate_late(o)) {
            /* sending again what was lost filled the line as before, and nothing came in time. Never less than the stream itself needs */
            int all = net_full(o) - full + cur, need = o->rate_line ? all * 13 / 10 + 150 : all * 3 / 2 + 150, room = o->rate_line * 95 / 100;
            mc_srt_limit(s->srt, cur >= full ? 0 : room > need ? room : need);
        }
    }
    if (o->rate_shown == o->rate_now) return;
    int shown = o->rate_shown;
    o->rate_shown = o->rate_now;
    pthread_mutex_lock(&o->lock);
    o->stats.rate_kbps = o->rate_now;
    pthread_mutex_unlock(&o->lock);
    if (!shown) owarn(o, "인터넷이 느려 스트림 화질을 낮춰 계속 보냅니다");
    else if (!o->rate_now) owarn(o, "스트림 화질을 원래대로 되돌렸습니다");
}

static int encode_video(mc_output *o, osession *s, const uint8_t *bgra, int stride, int64_t pts);

#ifdef __APPLE__
static void cfdict_set_int(CFMutableDictionaryRef d, CFStringRef k, int v) {
    CFNumberRef n = CFNumberCreate(NULL, kCFNumberIntType, &v);
    CFDictionarySetValue(d, k, n);
    CFRelease(n);
}

static int yuv_setup(osession *s, int w, int h) {
    if (s->xfer && s->yuv_pool) return 0;
    OSType fmt = s->venc->sw_pix_fmt == AV_PIX_FMT_P216 ? kCVPixelFormatType_422YpCbCr16BiPlanarVideoRange
                                                           : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
    CFMutableDictionaryRef attrs = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks,
                                                             &kCFTypeDictionaryValueCallBacks);
    CFMutableDictionaryRef ios = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks,
                                                           &kCFTypeDictionaryValueCallBacks);
    cfdict_set_int(attrs, kCVPixelBufferPixelFormatTypeKey, (int)fmt);
    cfdict_set_int(attrs, kCVPixelBufferWidthKey, w);
    cfdict_set_int(attrs, kCVPixelBufferHeightKey, h);
    CFDictionarySetValue(attrs, kCVPixelBufferIOSurfacePropertiesKey, ios);
    CFRelease(ios);
    // #154: a failed transfer-session create below used to leave the pool, and the next frame made another one
    // over it (one pool leaked per frame). Make the pool only once.
    CVReturn r = s->yuv_pool ? kCVReturnSuccess : CVPixelBufferPoolCreate(NULL, NULL, attrs, &s->yuv_pool);
    CFRelease(attrs);
    if (r != kCVReturnSuccess) return -1;
    if (VTPixelTransferSessionCreate(NULL, &s->xfer) != noErr) return -1;
    VTSessionSetProperty(s->xfer, kVTPixelTransferPropertyKey_DestinationYCbCrMatrix, kCVImageBufferYCbCrMatrix_ITU_R_709_2);
    VTSessionSetProperty(s->xfer, kVTPixelTransferPropertyKey_DestinationColorPrimaries, kCVImageBufferColorPrimaries_ITU_R_709_2);
    VTSessionSetProperty(s->xfer, kVTPixelTransferPropertyKey_DestinationTransferFunction, kCVImageBufferTransferFunction_ITU_R_709_2);
    VTSessionSetProperty(s->xfer, kVTPixelTransferPropertyKey_RealTime, kCFBooleanTrue);
    return 0;
}

/* BGRA IOSurface → pooled NV12 (or sv22) IOSurface. Returns a +1 buffer or NULL. */
static CVPixelBufferRef yuv_convert(osession *s, CVPixelBufferRef src) {
    if (yuv_setup(s, s->venc->width, s->venc->height) < 0) return NULL;
    CVPixelBufferRef dst = NULL;
    if (CVPixelBufferPoolCreatePixelBuffer(NULL, s->yuv_pool, &dst) != kCVReturnSuccess || !dst) return NULL;
    if (VTPixelTransferSessionTransferImage(s->xfer, src, dst) != noErr) {
        CFRelease(dst);
        return NULL;
    }
    return dst;
}
#endif

/* Takes ownership of one retain on pb. */
static int encode_video_pb(mc_output *o, osession *s, void *pb, int64_t pts) {
#ifdef __APPLE__
    CVPixelBufferRef cv = (CVPixelBufferRef)pb;
    if (s->venc->pix_fmt == AV_PIX_FMT_VIDEOTOOLBOX) {
        if (CVPixelBufferGetPixelFormatType(cv) == kCVPixelFormatType_32BGRA) {
            CVPixelBufferRef yuv = yuv_convert(s, cv);
            if (yuv) {          // else hand BGRA to VideoToolbox and let it convert
                CFRelease(cv);
                cv = yuv;
            }
        }
        AVFrame *f = av_frame_alloc();
        if (!f) {
            CFRelease(cv);
            return AVERROR(ENOMEM);
        }
        f->format = AV_PIX_FMT_VIDEOTOOLBOX;
        f->width = s->venc->width;
        f->height = s->venc->height;
        f->data[3] = (uint8_t *)cv;
        f->buf[0] = av_buffer_create((uint8_t *)cv, 1, free_pb, cv, AV_BUFFER_FLAG_READONLY);
        if (!f->buf[0]) {
            CFRelease(cv);
            av_frame_free(&f);
            return AVERROR(ENOMEM);
        }
        f->color_range = AVCOL_RANGE_MPEG;
        f->colorspace = AVCOL_SPC_BT709;
        f->color_primaries = AVCOL_PRI_BT709;
        f->color_trc = AVCOL_TRC_BT709;
        f->pts = venc_in(s, pts);
        if (s->force_key) {   // split point: VideoToolbox maps this to kVTEncodeFrameOptionKey_ForceKeyFrame
            f->pict_type = AV_PICTURE_TYPE_I;
            s->force_key = 0;
        }
        int ret = avcodec_send_frame(s->venc, f);
        av_frame_free(&f);   // releases our reference; vtenc keeps its own until encoded
        if (ret < 0) return ret;
        return write_packets(o, s, s->venc, s->vst);
    }
    // software encoder: read the IOSurface directly (unified memory, no extra copy)
    int ret = AVERROR(EINVAL);
    if (CVPixelBufferLockBaseAddress(cv, kCVPixelBufferLock_ReadOnly) == kCVReturnSuccess) {
        const uint8_t *base = (const uint8_t *)CVPixelBufferGetBaseAddress(cv);
        int stride = (int)CVPixelBufferGetBytesPerRow(cv);
        if (!mc_frame_fits((int)CVPixelBufferGetWidth(cv), (int)CVPixelBufferGetHeight(cv), CVPixelBufferGetBytesPerRow(cv),
                           CVPixelBufferGetPixelFormatType(cv) == kCVPixelFormatType_32BGRA && !CVPixelBufferIsPlanar(cv),
                           o->cfg.width, o->cfg.height))
            ret = 0;   /* 2.9.5: wrong size / format: skip this frame (never read past the buffer) */
        else if (base) ret = encode_video(o, s, base, stride, pts);
        CVPixelBufferUnlockBaseAddress(cv, kCVPixelBufferLock_ReadOnly);
    }
    CFRelease(cv);
    return ret;
#else
    (void)o; (void)s; (void)pb; (void)pts;
    return AVERROR(ENOSYS);
#endif
}

static int encode_video(mc_output *o, osession *s, const uint8_t *bgra, int stride, int64_t pts) {
    if (!s->sws) return AVERROR(EINVAL);
    AVFrame *f = av_frame_alloc();
    if (!f) return AVERROR(ENOMEM);
    f->format = s->venc->pix_fmt;
    f->width = s->venc->width;
    f->height = s->venc->height;
    f->color_range = AVCOL_RANGE_MPEG;
    f->colorspace = AVCOL_SPC_BT709;
    f->color_primaries = AVCOL_PRI_BT709;
    f->color_trc = AVCOL_TRC_BT709;
    if (av_frame_get_buffer(f, 0) < 0) {
        av_frame_free(&f);
        return AVERROR(ENOMEM);
    }
    const uint8_t *src[4] = {bgra, NULL, NULL, NULL};
    int src_stride[4] = {stride, 0, 0, 0};
    sws_scale(s->sws, src, src_stride, 0, o->cfg.height, f->data, f->linesize);
    f->pts = venc_in(s, pts);
    if (s->force_key) {   // split point (libx264: IDR with the default closed GOP)
        f->pict_type = AV_PICTURE_TYPE_I;
        s->force_key = 0;
    }
    int ret = avcodec_send_frame(s->venc, f);
    av_frame_free(&f);
    if (ret < 0) return ret;
    return write_packets(o, s, s->venc, s->vst);
}

/* A pause: the last pictures come out of the encoder now, not with the next ones. It is neither closed nor opened for that (each time
   macOS shares its video engines out anew, for every output). What VideoToolbox has done waits in libavcodec, which hands out one packet
   per picture: so blank ones go in, write_packets leaves them out, and the next real picture is a keyframe. */
static int venc_push_out(mc_output *o, osession *s) {
    if (!s->venc || s->v_came >= s->v_sent) return 0;
    int w = o->cfg.width, h = o->cfg.height, ret = 0, n = 0;
    void *pb = NULL; uint8_t *black = NULL;
#ifdef __APPLE__
    if (strstr(s->venc->codec->name, "videotoolbox")) {      /* the session is the third field of its private data (qc_note_encoder) */
        const struct { const void *cls; enum AVCodecID codec; VTCompressionSessionRef session; } *v = s->venc->priv_data;
        if (avcodec_version() >> 16 == LIBAVCODEC_VERSION_MAJOR && v && v->codec == s->venc->codec_id && v->session && CFGetTypeID(v->session) == VTCompressionSessionGetTypeID())
            VTCompressionSessionCompleteFrames(v->session, kCMTimeInvalid);
        else mc_sleep_us(20000);
    }
    if (o->cfg.pixelbuffer_input) {
        CFDictionaryRef none = CFDictionaryCreate(NULL, NULL, NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        const void *k[] = {kCVPixelBufferIOSurfacePropertiesKey}, *a[] = {none};
        CFDictionaryRef attrs = CFDictionaryCreate(NULL, k, a, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        CVPixelBufferRef b = NULL;
        CVReturn cr = CVPixelBufferCreate(NULL, (size_t)w, (size_t)h, kCVPixelFormatType_32BGRA, attrs, &b);
        CFRelease(attrs); CFRelease(none);
        if (cr != kCVReturnSuccess || !b) return 0;
        if (CVPixelBufferLockBaseAddress(b, 0) == kCVReturnSuccess) {
            memset(CVPixelBufferGetBaseAddress(b), 0, CVPixelBufferGetBytesPerRow(b) * CVPixelBufferGetHeight(b));
            CVPixelBufferUnlockBaseAddress(b, 0);
        }
        pb = b;
    }
#endif
    if (!pb && (o->cfg.pixelbuffer_input || !(black = (uint8_t *)calloc((size_t)w * h, 4)))) return 0;
    if (s->nskip == 8) {                 /* the oldest is long out */
        s->pad += s->skip[0].to - s->skip[0].from;
        memmove(s->skip, s->skip + 1, 7 * sizeof(s->skip[0]));
        s->nskip = 7;
    }
    int64_t at = venc_in(s, s->v_sent - 1) + 1;
    int i = s->nskip++;
    s->skip[i].from = s->skip[i].to = at;
    s->blank = 1; s->blank_out = 0; s->force_key = 0;
    /* one that has come out itself has no real one before it any more; 64: a software encoder holds that many */
    while (ret >= 0 && n < 64 && s->v_came < s->v_sent && !(s->blank_out && n > 1) && !atomic_load(&o->stop)) {
        s->blank_out = 0;
        s->skip[i].to = at + n + 1;
        int64_t p = s->v_sent - 1;       /* venc_in adds what this row has already, this one too: at + n */
        n++;
#ifdef __APPLE__
        if (pb) { CFRetain((CFTypeRef)pb); ret = encode_video_pb(o, s, pb, p); } else
#endif
        ret = encode_video(o, s, black, w * 4, p);
    }
    s->blank = 0; s->force_key = 1;
    if (pb) pb_release(pb);
    free(black);
    return ret;
}

static int encode_audio_to(mc_output *o, osession *s, AVCodecContext *enc, AVStream *st, int64_t *ppts,
                           const float *stereo, int frames) {
    AVFrame *f = av_frame_alloc();
    if (!f) return AVERROR(ENOMEM);
    f->format = enc->sample_fmt;
    f->nb_samples = frames;
    f->sample_rate = MC_AUDIO_RATE;
    av_channel_layout_copy(&f->ch_layout, &enc->ch_layout);
    if (av_frame_get_buffer(f, 0) < 0) {
        av_frame_free(&f);
        return AVERROR(ENOMEM);
    }
    if (enc->sample_fmt == AV_SAMPLE_FMT_FLTP) {
        float *l = (float *)f->data[0], *r = (float *)f->data[1];
        for (int i = 0; i < frames; i++) {
            l[i] = stereo[i * 2];
            r[i] = stereo[i * 2 + 1];
        }
    } else {
        int16_t *d = (int16_t *)f->data[0];
        for (int i = 0; i < frames * 2; i++) {
            // rounded, not cut off: a cut (int16_t) made every quiet sound one step quieter and distorted;
            // x 32768 = the decoder's scale, so a 16-bit file goes through bit for bit
            float v = stereo[i] * 32768.f;
            d[i] = v >= 32767.f ? INT16_MAX : v <= -32768.f ? INT16_MIN : (int16_t)lrintf(v);
        }
    }
    f->pts = *ppts;
    *ppts += frames;
    int ret = avcodec_send_frame(enc, f);
    av_frame_free(&f);
    if (ret < 0) return ret;
    return write_packets(o, s, enc, st);
}

static int flush_encoders(mc_output *o, osession *s) {
    if (s->venc) {
        avcodec_send_frame(s->venc, NULL);
        write_packets(o, s, s->venc, s->vst);
    }
    if (s->aenc) {
        avcodec_send_frame(s->aenc, NULL);
        write_packets(o, s, s->aenc, s->ast);
    }
    for (int i = 0; i < MC_MAX_XTRACKS; i++)
        if (s->xenc[i]) {
            avcodec_send_frame(s->xenc[i], NULL);
            write_packets(o, s, s->xenc[i], s->xst[i]);
        }
    return 0;
}


// ---- shared encode (option, off by default) ----
/* Several outputs with the same picture and the same encoder settings (mc_output_config.share_key): one encoder, its packets go to
   each output's own queue (pk), and from there on everything is per output as without it: thread, sound, delay, muxer, network, files.
     e       a mc_output without a file or thread of its own: its picture queue, priority, place on the video engine (way_*) and encoder
             are used as an ordinary output's, so all that was learned about opening them holds here as well
     thread  the only one that encodes and closes. It never waits for a destination: a full pk loses its own oldest pictures
   Locks, always in this order: g_share_lock, sh->m, an output's lock, e->lock. None is held while an encoder opens, encodes or closes.
   An output whose picture is not the others' any more (its source was changed on air), or whose shared encoder failed for good,
   goes on with an encoder of its own from the next picture on (share_leave).
   When the encoder fails, everybody on it is hit, so no picture is let go before its packet is there (kept): the encoder that is
   opened next gets them again, from a keyframe on, with their own times. One that hangs is left behind with its thread, and a new
   thread opens another one (share_watch); gen says whose packets count. Only when that does not work either does each output open
   its own, and it takes the pictures it did not get from here first (share_next). */
#define SHARE_MAX 32
#define SHARE_HUNG_US 4000000            /* one call into the encoder takes longer: the outputs leave it */
/* The same once it has finished a picture and a second of pictures came meanwhile, so never while one is opened, nor because this whole
   process or the Mac stood still. The longest picture in 59 test runs took 0.2 s. */
#define SHARE_STUCK_US 1500000
/* So long, and with as many pictures handed over meanwhile, and it gets a successor. When it was only slow that costs a keyframe and
   no picture: its late packets do not count. Once, then not again before it has worked for two seconds. */
#define SHARE_LATE_US 400000
/* What may wait here meanwhile, once for all its outputs: 2 s at 1080p60, 1 s at 2160p60. Past 1/8 of the Mac's memory (held_limit) 8. */
#define SHARE_BYTES (2048LL * 1024 * 1024)
#define SHARE_KEEP 32
#define SHARE_OLD 3                      /* threads left behind at the same time */
#define SHARE_IDS 64
#define SHARE_PK_BYTES (64LL << 20)
#define SHARE_NONE INT64_MIN
enum { SHARE_OPENING = 0, SHARE_RUNNING, SHARE_DEAD };
typedef struct { mc_share *sh; osession es; } share_run;       /* one encoder thread and its encoder */
struct mc_share {
    struct mc_share *next;               /* g_share_lock: next, refs */
    int refs;
    int closed;                          /* g_share_lock: its picture is not what key says any more, nobody joins */
    int going[4];                        /* g_share_lock: outputs that open their own encoder now, by priority */
    atomic_int state;
    char *key;
    int gh;
    mc_output *e;
    share_run *run;                      /* its thread only (the first output's until that thread runs) */
    int gen;                             /* changed under m and e->lock: the thread at work, the others are left behind */
    AVCodecParameters *par;              /* what a muxer gets; does not change */
    AVRational tb, fr;
    uint8_t *extra; int extra_n;         /* the encoder's own header: a reopened one has to have the same */
    char name[48];
    pthread_mutex_t m;                   /* mem */
    mc_output *mem[SHARE_MAX];
    atomic_int n;
    /* e->lock */
    int64_t base, pushed, taken;         /* tick of pts 0 / newest handed over / newest the encoder got */
    int64_t key_tick, last_key;          /* the first picture from this tick on becomes a keyframe / the last one asked for */
    int64_t want, last_push_us;          /* somebody waits for everything up to here */
    int64_t ease;                        /* a pause: up to here it is brought out if no more pictures come, and the encoder stays open */
    struct { int64_t tick; uint64_t id; } ids[SHARE_IDS];
    struct { void *pb; int64_t tick; int key; } kept[SHARE_KEEP];     /* taken, packet not out yet; the encoder has the first k_sent */
    int k_head, k_n, k_sent;
    int fails, good;                     /* in a row / pictures since it was opened */
    atomic_int renewed;                  /* has had a successor and that one has not proved itself yet */
    _Atomic int64_t fan_tick;            /* being handed out now, or the last one that was */
    _Atomic int64_t out_tick;            /* everything up to here has been handed out (or is lost) */
    _Atomic int64_t busy_us;             /* since when it is inside the encoder, 0 = it is not */
    atomic_int busy_enc, busy_new;       /* it is with a picture, not the first one / pictures handed over since busy_us */
    pthread_t thread;
    pthread_mutex_t dl; pthread_cond_t dc;
    int done, orphan, old;               /* dl; old = threads left behind that still run */
};
static pthread_mutex_t g_share_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t g_share_cond = PTHREAD_COND_INITIALIZER;
static mc_share *g_shares;
static _Atomic int g_share_fail, g_share_refuse, g_share_hang_ms;        /* QC */
void mc_output_debug_share(int fail, int refuse, int hang_ms) {
    atomic_store(&g_share_fail, fail); atomic_store(&g_share_refuse, refuse); atomic_store(&g_share_hang_ms, hang_ms);
}
static int qc_take(_Atomic int *n) {
    int v = atomic_load(n);
    while (v > 0) if (atomic_compare_exchange_weak(n, &v, v - 1)) return 1;
    return 0;
}
static void share_wait(pthread_cond_t *c, pthread_mutex_t *m, int ms) {       /* m held */
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME, &ts);
    ts.tv_sec += ms / 1000;
    ts.tv_nsec += (long)(ms % 1000) * 1000000;
    if (ts.tv_nsec >= 1000000000) { ts.tv_sec++; ts.tv_nsec -= 1000000000; }
    pthread_cond_timedwait(c, m, &ts);
}
static int share_bad(mc_share *sh) {
    int64_t b = atomic_load(&sh->busy_us);
    if (atomic_load(&sh->state) == SHARE_DEAD) return 1;
    if (!b) return 0;
    b = mc_now_us() - b;
    return b > SHARE_HUNG_US || (b > SHARE_STUCK_US && atomic_load(&sh->renewed) && atomic_load(&sh->busy_enc)
                                 && (int64_t)atomic_load(&sh->busy_new) * sh->e->cfg.fps_den >= sh->e->cfg.fps_num);
}
/* Before and after every call that can hang. 0 = this thread was left behind meanwhile, nothing here is its business any more. */
static int share_busy(share_run *r, int on, int enc) {
    mc_share *sh = r->sh;
    pthread_mutex_lock(&sh->e->lock);
    int mine = sh->gen == r->es.sh_gen;
    if (mine) {
        atomic_store(&sh->busy_us, 0);
        atomic_store(&sh->busy_enc, enc);
        atomic_store(&sh->busy_new, 0);
        if (on) atomic_store(&sh->busy_us, mc_now_us());
    }
    pthread_mutex_unlock(&sh->e->lock);
    return mine;
}
/* -- pictures kept; e->lock held -- */
static void kept_pop(mc_share *sh) {
    pb_release(sh->kept[sh->k_head].pb);
    sh->kept[sh->k_head].pb = NULL;
    held_add(&sh->e->cfg, -1);
    sh->k_head = (sh->k_head + 1) % SHARE_KEEP;
    sh->k_n--;
    if (sh->k_sent > 0) sh->k_sent--;
}
static void kept_clear(mc_share *sh, int lost) { while (sh->k_n > 0) { kept_pop(sh); if (lost) note_drop(sh->e); } }
static int is_hevc_name(const char *vc) { return vc && (!strcmp(vc, "hevc") || !strcmp(vc, "h265")); }

/* The limit try_open_video sets. Above 1080p a recording has none and a stream does, so there those two are not the same encoder.
   (rc_buffer_size differs too, but videotoolboxenc.c does not read it.) */
static int64_t share_cap(const mc_output *o) {
    int64_t br = (int64_t)o->cfg.video_kbps * 1000;
    if (o->is_network) return stream_cap(br);
    if (o->cfg.cbr) return br;
    return (int64_t)o->cfg.width * o->cfg.height > 1920 * 1088 ? 0 : br + br / 2;
}
/* Only what is known to be the same and to restart cleanly: VideoToolbox H.264 / HEVC at a bitrate, no captions (they are in the packets). */
static int share_can(const mc_output *o) {
    const mc_output_config *c = &o->cfg;
    if (!c->share_key || !c->share_key[0] || o->sh_never || atomic_load(&o->sh_moved)) return 0;
    if (!c->hardware || !c->pixelbuffer_input || c->packet_cb || c->cc608 || c->priority < 0 || c->video_kbps <= 0) return 0;
    return !o->vcodec || !strcmp(o->vcodec, "h264") || is_hevc_name(o->vcodec);
}
static int share_same(mc_share *sh, const mc_output *o, int gh) {
    const mc_output_config *a = &sh->e->cfg, *b = &o->cfg;
    return !strcmp(sh->key, b->share_key) && sh->gh == gh && a->width == b->width && a->height == b->height && a->fps_num == b->fps_num
        && a->fps_den == b->fps_den && a->video_kbps == b->video_kbps && a->keyint_frames == b->keyint_frames && !a->cbr == !b->cbr
        && a->delay_ms == b->delay_ms && share_cap(sh->e) == share_cap(o) && is_hevc_name(sh->e->vcodec) == is_hevc_name(o->vcodec);
}

/* -- packets waiting in an output; its lock is held -- */
static int pk_ready(const mc_output *o) {      /* another output may hand a picture over first: it waits until this one has had it too */
    return o->pk_n > 0 && o->pk[o->pk_head].tick <= o->c_in;
}
static pk_ent pk_pop(mc_output *o) {
    pk_ent k = o->pk[o->pk_head];
    o->pk_head = (o->pk_head + 1) % o->pk_cap;
    o->pk_n--;
    o->pk_bytes -= k.p->size;
    atomic_fetch_sub(&g_waiting, k.p->size);
    return k;
}
static void pk_clear(mc_output *o) {
    while (o->pk_n > 0) { pk_ent k = pk_pop(o); av_packet_free(&k.p); }
    o->pk_wait = 1;
}
#define PK_FULL(o) (pk_room(&(o)->cfg))
static int pk_room(const mc_output_config *c) {      /* as much picture as an output without sharing has room for sound (2 s) */
    int n = 2 * c->fps_num / c->fps_den;
    return n < 60 ? 60 : n > 240 ? 240 : n;
}
/* 3.0.6: a line that stands still for a few seconds and then goes on (Wi-Fi, a router, a server) is not a slow line. The stream left for an
   encoder of its own after 2 s and never came back: one encoder more until the end of the show, too much for a Mac that had just enough, and
   a recording lost 8 pictures a second from then on (measured in a 3 h run). Packets are small, so it stays and loses nothing: up to
   PK_STAND seconds of them wait while one is on its way (that ends the connection after 5 s anyway) and until it has caught up, as long as
   it gets nearer. A line that is only slow does not: a large keyframe takes it as long, but what waits grows, and then the limits below
   hold as ever, until it is nearly empty once. */
#define PK_STAND 6
#define PK_STOOD_US 700000               /* one packet on its way for so long: it stands still */
enum { STAND_NO = 0, STAND_STILL, STAND_AFTER, STAND_SLOW };
static int pk_stands(mc_output *o) {     /* lock held */
    if (!o->is_network || (atomic_load(&o->net_slow) && rate_follows(o))) return 0;
    int64_t now = mc_now_us(), from = atomic_load(&o->net_from), due = atomic_load(&o->dq_due), late = due ? now - due : 0;
    int still = from && now - from >= PK_STOOD_US, full = PK_FULL(o);
    /* what still has to go out: with a broadcast delay that is what is overdue there, what waits here is for later */
    int n = late > 0 ? (int)av_rescale(late, o->cfg.fps_num, 1000000LL * o->cfg.fps_den) : o->cfg.delay_ms > 0 && !o->delay_off ? 0 : o->pk_n;
    if ((o->stand == STAND_AFTER || o->stand == STAND_SLOW) && n <= full / 8) o->stand = STAND_NO;
    if (o->stand == STAND_NO && still) o->stand = STAND_STILL;
    else if (o->stand == STAND_STILL && !still) { o->stand = STAND_AFTER; o->stood_us = now; o->stood_n = o->stood_top = n; }
    else if (o->stand == STAND_AFTER) {
        if (n <= o->stood_n - full / 8) { o->stood_us = now; o->stood_n = n; }
        if (still && o->stood_n <= o->stood_top - full / 4) o->stand = STAND_STILL;       /* it had got nearer, and stands still once more */
        else if (now - o->stood_us > 1500000) o->stand = STAND_SLOW;
    }
    return o->stand == STAND_STILL || o->stand == STAND_AFTER;
}
/* Output thread. With a broadcast delay, what waits here only moves on to where the delay is held: that comes before what is overdue there,
   or it would fill up while the line catches up. */
static int pk_first(mc_output *o) {
    if (!o->sh) return 0;
    pthread_mutex_lock(&o->lock);
    int r = (o->stand == STAND_STILL || o->stand == STAND_AFTER) && o->pk_n > PK_FULL(o) / 8;
    pthread_mutex_unlock(&o->lock);
    return r;
}
/* A destination that takes too little must cost the others nothing, so no keyframe is ordered for it: it goes on with an encoder of its
   own, and there leaves out single pictures before they are encoded, as without sharing. The queue has room for what is still on its way. */
static void pk_leave(mc_output *o) {
    if (atomic_load(&o->sh_leave)) return;
    o->sh_end = o->c_in + 1;
    o->sh_cut = -1;
    o->sh_slow = 1;
    atomic_store(&o->sh_leave, 1);
}
/* On a line known to be too slow it leaves at a quarter: what waits here goes out at the full rate, and its own pictures queue up meanwhile. */
static void pk_add(mc_output *o, const AVPacket *pkt, int64_t tick) {
    int key = (pkt->flags & AV_PKT_FLAG_KEY) != 0;
    if (o->pk_wait && !key) return;
    int full = pk_stands(o) ? o->pk_cap - SHARE_KEEP : atomic_load(&o->net_slow) && rate_follows(o) ? PK_FULL(o) / 4 : PK_FULL(o);
    if (!o->need_sync && (atomic_load(&o->srt_leave) || o->pk_n >= full || (o->pk_n > 0 && o->pk_bytes + pkt->size > SHARE_PK_BYTES))) pk_leave(o);
    AVPacket *p = o->pk_n < o->pk_cap ? av_packet_clone(pkt) : NULL;     /* a reference: nobody writes into the data */
    if (!p) { o->pk_wait = 1; note_drop(o); if (!o->need_sync) pk_leave(o); return; }       /* what follows cannot be shown without it */
    o->pk_wait = 0;
    o->pk[(o->pk_head + o->pk_n) % o->pk_cap] = (pk_ent){ p, tick, key };
    o->pk_n++;
    o->pk_bytes += p->size;
    atomic_fetch_add(&g_waiting, p->size);
}

/* -- its thread -- */
static void share_out(mc_share *sh, int64_t tick) { if (tick > atomic_load(&sh->out_tick)) atomic_store(&sh->out_tick, tick); }
static void share_fan(mc_share *sh, int gen, const AVPacket *pkt) {         /* from write_packets */
    int64_t tick = pkt->pts + sh->base;
    pthread_mutex_lock(&sh->m);
    /* from one that was left behind: another one makes, or has made, this picture. Out already: never twice. */
    if (gen != sh->gen || atomic_load(&sh->state) == SHARE_DEAD || tick <= atomic_load(&sh->out_tick)) { pthread_mutex_unlock(&sh->m); return; }
    atomic_store(&sh->fan_tick, tick);   /* before the first output's lock is taken (share_key) */
    for (int i = 0; i < atomic_load(&sh->n); i++) {
        mc_output *o = sh->mem[i];
        pthread_mutex_lock(&o->lock);
        /* One whose picture is reshaped is some pictures behind the others: what it will begin with is kept until it gets there. */
        int from = o->need_sync ? o->sh_key != SHARE_NONE && tick >= o->sh_key : tick >= o->base_tick && !cut_has(o, tick);
        if (o->accepting && from && tick < o->sh_end) {
            if (o->cut_key && cut_over(o, tick)) { o->pk_wait = 1; o->cut_key = 0; }      /* after a pause it goes on with the keyframe ordered for it */
            pk_add(o, pkt, tick);
            pthread_cond_signal(&o->cond);
        }
        pthread_mutex_unlock(&o->lock);
    }
    share_out(sh, tick);                 /* after the packets are in the queues (share_rest) */
    pthread_mutex_lock(&sh->e->lock);
    while (sh->k_n > 0 && sh->kept[sh->k_head].tick <= tick) kept_pop(sh);
    pthread_mutex_unlock(&sh->e->lock);
    pthread_mutex_unlock(&sh->m);
}
static void share_wake(mc_share *sh) {
    pthread_mutex_lock(&sh->m);
    for (int i = 0; i < atomic_load(&sh->n); i++) {
        pthread_mutex_lock(&sh->mem[i]->lock);
        pthread_cond_signal(&sh->mem[i]->cond);
        pthread_mutex_unlock(&sh->mem[i]->lock);
    }
    pthread_mutex_unlock(&sh->m);
}
static void share_close(share_run *r) {  /* the encoder only */
    if (r->es.vbsf) av_bsf_free(&r->es.vbsf);
    if (r->es.venc) avcodec_free_context(&r->es.venc);
    venc_new(&r->es);
}
static void share_shut(share_run *r) {
    share_close(r);
    way_gone(r->sh->e);
}
static int share_fits(mc_share *sh, const AVCodecContext *c) {         /* can go on in files and streams whose header is from the shared one */
    if (!c) return 0;
    return !sh->gh || (c->extradata_size == sh->extra_n && sh->extra_n > 0 && !memcmp(c->extradata, sh->extra, (size_t)sh->extra_n));
}
static int share_hw(const AVCodecContext *c) {
    return c && c->pix_fmt == AV_PIX_FMT_VIDEOTOOLBOX && c->codec && strstr(c->codec->name, "videotoolbox");
}
/* After an error, or when it was emptied for an output that stopped: opened as any other. Its first picture is a keyframe. */
static int share_reopen(share_run *r) {
    mc_share *sh = r->sh;
    mc_output *e = sh->e;
    for (int i = 0; i < 3 && !atomic_load(&e->stop); i++) {
        if (i) mc_sleep_us(200000);
        if (!share_busy(r, 1, 0)) return -1;
        int way = way_ask(e);
        r->es.venc = qc_take(&g_share_refuse) ? NULL : open_video_encoder(e, sh->gh);
        way_done(e, &r->es, way);
        share_busy(r, 0, 0);
        if (!r->es.venc) continue;
        if (!share_hw(r->es.venc) || !share_fits(sh, r->es.venc)) { share_shut(r); return -1; }
        open_timing_bsf(e, &r->es);
        pthread_mutex_lock(&e->lock);
        sh->good = 0;
        pthread_mutex_unlock(&e->lock);
        return 0;
    }
    return -1;
}
static void share_dead(mc_share *sh) {
    pthread_mutex_lock(&sh->m);          /* share_fan: from here on nothing goes out any more */
    atomic_store(&sh->state, SHARE_DEAD);
    pthread_mutex_unlock(&sh->m);
    share_wake(sh);
}
/* e->lock held. The next encoder gets what this one had. A third time in a row it may be one of these pictures itself: without them,
   and then the outputs do not get them for their own encoders either. */
static void share_again(mc_share *sh) {
    sh->k_sent = 0;
    if (++sh->fails >= 3) kept_clear(sh, 1);
    atomic_store(&sh->e->way_us, mc_now_us());       /* give_way: what waits here now is not too much work for the engine */
}
/* 0 = this thread was left behind. */
static int share_encode(share_run *r, void *pb, int64_t tick, int key) {
    mc_share *sh = r->sh;
    mc_output *e = sh->e;
    if (!r->es.venc && share_reopen(r) < 0) {
        pb_release(pb);
        if (!share_busy(r, 0, 0)) return 0;
        fprintf(stderr, "mc_output: the shared encoder could not be opened again, each output goes on with its own\n");
        share_dead(sh);
        return 1;
    }
    if (key) r->es.force_key = 1;
    int64_t t = mc_now_us();
    pthread_mutex_lock(&e->lock);
    int good = sh->good;
    pthread_mutex_unlock(&e->lock);
    if (!share_busy(r, 1, good > 0)) { pb_release(pb); return 0; }
    int hang = good > 0 ? atomic_exchange(&g_share_hang_ms, 0) : 0, ret;
    atomic_store(&e->stage, 1);
    if (hang > 0) mc_sleep_us((int64_t)hang * 1000);
    if (qc_take(&g_share_fail)) { pb_release(pb); ret = AVERROR_EXTERNAL; }
    else ret = encode_video_pb(e, &r->es, pb, tick - sh->base);
    if (!share_busy(r, ret < 0, 0)) return 0;
    atomic_store(&e->stage, 0);
    if (ret < 0) {
        char m[128];
        av_strerror(ret, m, sizeof m);
        fprintf(stderr, "mc_output: shared encoder: %s, opening it again\n", m);
        share_shut(r);                   /* the next picture opens it again */
        if (!share_busy(r, 0, 0)) return 0;
    }
    t = mc_now_us() - t;
    pthread_mutex_lock(&e->lock);
    if (ret < 0) share_again(sh);
    else if (++sh->good >= 120) { sh->fails = 0; atomic_store(&sh->renewed, 0); }
    int over = sh->fails > 3;
    if (t > e->t_enc_max) e->t_enc_max = t;
    e->t_enc_sum += t; e->t_n++;
    pthread_mutex_unlock(&e->lock);
    if (over) share_dead(sh);
    return 1;
}
/* e->lock held. A stopped output waits for its last pictures, and none come after them to push them out of the encoder. */
static int share_flush_due(mc_share *sh) {
    if (sh->want <= atomic_load(&sh->out_tick)) return 0;
    int64_t idle = 3000000LL * sh->e->cfg.fps_den / sh->e->cfg.fps_num;
    return atomic_load(&sh->n) <= 1 || mc_now_us() - sh->last_push_us > (idle > 100000 ? idle : 100000);
}
/* e->lock held. Every output on it is paused: nothing comes that would push out the last pictures. */
static int share_ease_due(mc_share *sh) {
    if (sh->ease == SHARE_NONE) return 0;
    if (sh->ease <= atomic_load(&sh->out_tick)) { sh->ease = SHARE_NONE; return 0; }
    return mc_now_us() - sh->last_push_us > 100000;
}
static void share_free(mc_share *sh) {
    mc_output *e = sh->e;
    free(sh->run);                       /* its thread never ran */
    if (e) {
        pthread_mutex_destroy(&e->lock);
        pthread_cond_destroy(&e->cond);
        free(e->url); free(e->vcodec); free(e);
    }
    avcodec_parameters_free(&sh->par);
    pthread_mutex_destroy(&sh->m);
    pthread_mutex_destroy(&sh->dl);
    pthread_cond_destroy(&sh->dc);
    free(sh->extra); free(sh->key); free(sh);
}
static void *share_main(void *arg) {
    share_run *r = (share_run *)arg;
    mc_share *sh = r->sh;
    mc_output *e = sh->e;
#ifdef __APPLE__
    pthread_setname_np("output.shared");
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
#endif
    pthread_mutex_lock(&e->lock);
    while (!atomic_load(&e->stop) && sh->gen == r->es.sh_gen) {
        if (atomic_load(&sh->state) == SHARE_DEAD) { share_wait(&e->cond, &e->lock, 100); continue; }     /* share_next takes the rest */
        if (sh->k_sent == sh->k_n && e->vq_count == 0) {
            if (!share_flush_due(sh) && r->es.venc && share_ease_due(sh)) {
                sh->ease = SHARE_NONE;   /* once */
                pthread_mutex_unlock(&e->lock);
                int mine = share_busy(r, 1, 0), ret = 0;
                if (mine) {
                    ret = venc_push_out(e, &r->es);
                    if (ret < 0) share_shut(r);
                    mine = share_busy(r, 0, 0);
                }
                pthread_mutex_lock(&e->lock);
                if (!mine) break;
                if (ret < 0) share_again(sh);
                continue;
            }
            if (!share_flush_due(sh)) { share_wait(&e->cond, &e->lock, sh->want > atomic_load(&sh->out_tick) ? 10 : 100); continue; }
            int64_t upto = sh->pushed;
            pthread_mutex_unlock(&e->lock);
            int mine = 1;
            if (r->es.venc) {            /* emptied and closed; the next picture, if there is one, opens it again */
                mine = share_busy(r, 1, 0);
                if (mine) {
                    avcodec_send_frame(r->es.venc, NULL);
                    write_packets(e, &r->es, r->es.venc, NULL);
                    share_shut(r);
                    mine = share_busy(r, 0, 0);
                }
            }
            pthread_mutex_lock(&e->lock);
            if (!mine) break;
            if (sh->k_n > 0) {           /* they did not come out */
                share_again(sh);
                if (sh->k_n > 0) continue;
            }
            pthread_mutex_unlock(&e->lock);
            share_out(sh, upto);
            share_wake(sh);
            pthread_mutex_lock(&e->lock);
            continue;
        }
        if (sh->k_sent == sh->k_n) {     /* the next one from the queue; it counts as held until its packet is out */
            if (sh->k_n == SHARE_KEEP || (sh->k_n > 4 && held_all() >= held_limit())) kept_pop(sh);
            vslot *v = &e->vq[e->vq_head];
            int at = (sh->k_head + sh->k_n) % SHARE_KEEP, key = sh->key_tick != SHARE_NONE && v->tick >= sh->key_tick;   /* also when that very picture was left out */
            if (key) sh->key_tick = SHARE_NONE;
            sh->kept[at].pb = v->pb; sh->kept[at].tick = v->tick; sh->kept[at].key = key;
            sh->k_n++;
            sh->taken = v->tick;
            v->pb = NULL;
            e->vq_head = (e->vq_head + 1) % e->vq_cap;
            e->vq_count--;
        }
        int at = (sh->k_head + sh->k_sent++) % SHARE_KEEP, key = sh->kept[at].key;
        int64_t tick = sh->kept[at].tick;
        void *pb = sh->kept[at].pb;
#ifdef __APPLE__
        CFRetain((CFTypeRef)pb);
#endif
        pthread_mutex_unlock(&e->lock);
        int mine = share_encode(r, pb, tick, key);
        pthread_mutex_lock(&e->lock);
        if (!mine) break;
    }
    int old = sh->gen != r->es.sh_gen;
    if (!old) { vq_clear(e); kept_clear(sh, 0); }
    pthread_mutex_unlock(&e->lock);
    if (old) share_close(r); else share_shut(r);       /* way_*: that place is its successor's now */
#ifdef __APPLE__
    if (r->es.xfer) { VTPixelTransferSessionInvalidate(r->es.xfer); CFRelease(r->es.xfer); }
    if (r->es.yuv_pool) CVPixelBufferPoolRelease(r->es.yuv_pool);
#endif
    free(r);
    pthread_mutex_lock(&sh->dl);
    if (old) sh->old--; else sh->done = 1;
    int last = sh->orphan && sh->done && !sh->old;
    pthread_cond_broadcast(&sh->dc);
    pthread_mutex_unlock(&sh->dl);
    if (last) share_free(sh);
    return NULL;
}
/* An output's thread, no lock held, the caller is on sh. Is the encoder still coming back? If not: another one, or the end of it.
   alive = this process ran all the while, although no pictures were handed over (at a stop). */
static void share_watch(mc_share *sh, int alive) {
    int64_t b = atomic_load(&sh->busy_us);
    if (!b || mc_now_us() - b < SHARE_LATE_US || atomic_load(&sh->state) != SHARE_RUNNING) return;
    mc_output *e = sh->e;
    share_run *r = (share_run *)calloc(1, sizeof(*r));
    pthread_t was, t;
    int over = 0;
    pthread_mutex_lock(&sh->m);
    pthread_mutex_lock(&e->lock);
    pthread_mutex_lock(&sh->dl);
    b = atomic_load(&sh->busy_us);
    int late = b && mc_now_us() - b >= SHARE_LATE_US && atomic_load(&sh->busy_enc) && atomic_load(&sh->state) == SHARE_RUNNING && !atomic_load(&e->stop)
        && (alive || (int64_t)atomic_load(&sh->busy_new) * e->cfg.fps_den * 1000000 >= (int64_t)e->cfg.fps_num * SHARE_LATE_US);
    int go = r && late && !atomic_load(&sh->renewed) && sh->old < SHARE_OLD;
    if (go) {
        sh->old++;
        was = sh->thread;
        r->sh = sh;
        r->es.sh_gen = ++sh->gen;
        sh->run = NULL;
        atomic_store(&sh->renewed, 1);
        atomic_store(&sh->busy_enc, 0);
        atomic_store(&sh->busy_us, mc_now_us());
        share_again(sh);
    } else if (share_bad(sh) && atomic_load(&sh->state) == SHARE_RUNNING) {
        /* twice in a row: what it had with it stays out, it may be the reason */
        if (atomic_load(&sh->renewed)) kept_clear(sh, 1);
        atomic_store(&sh->state, SHARE_DEAD);
        over = 1;
    }
    pthread_mutex_unlock(&sh->dl);
    pthread_mutex_unlock(&e->lock);
    pthread_mutex_unlock(&sh->m);
    if (go) {
        fprintf(stderr, "mc_output: the shared encoder does not come back, opening another one\n");
        pthread_detach(was);
        way_gone(e);
        if (pthread_create(&t, NULL, share_main, r) == 0) { sh->thread = t; r = NULL; }
        else {                           /* nobody works here any more */
            pthread_mutex_lock(&sh->dl); sh->done = 2; pthread_mutex_unlock(&sh->dl);
            over = 1;
        }
    }
    free(r);
    if (over) share_dead(sh);
}

/* -- the outputs -- */
/* e->lock held. Which picture, not before `tick`, will be a keyframe; asks for one if none is on order. At most one a second for all
   outputs together, but for one that begins (join) a tenth of one: it has no picture until then, and those that begin in the same moment
   share it. SHARE_NONE = cannot say yet, ask again with the next picture. */
static int64_t share_key(mc_share *sh, int64_t tick, int join) {
    /* Outputs that start together: the first one's keyframe is in the encoder already, but has not been handed to anybody. The caller
       holds its output's lock, so share_fan comes to that output only after it is ready. */
    if (tick == sh->last_key && sh->key_tick == SHARE_NONE && atomic_load(&sh->fan_tick) < tick) return tick;
    if (tick <= sh->taken) tick = sh->taken + 1;
    int64_t sec = (sh->e->cfg.fps_num + sh->e->cfg.fps_den - 1) / sh->e->cfg.fps_den;
    if (join) sec = (sec + 9) / 10;
    if (sh->key_tick != SHARE_NONE) return sh->key_tick >= tick ? sh->key_tick : SHARE_NONE;
    if (sh->last_key != SHARE_NONE && sh->last_key + sec > tick) tick = sh->last_key + sec;
    sh->key_tick = sh->last_key = tick;
    return tick;
}
/* The output's lock is held. */
static int64_t share_ask_key(mc_output *o, int64_t tick) {
    pthread_mutex_lock(&o->sh->e->lock);
    int64_t k = share_key(o->sh, tick, 0);
    pthread_mutex_unlock(&o->sh->e->lock);
    return k;
}
/* The output's lock is held: pictures the shared queue left out, which are missing here as well. */
static int64_t share_drops(mc_output *o, int64_t *busy) {
    *busy = 0;
    if (!o->sh || o->need_sync) return 0;
    if (o->cut_wait) { *busy = o->sh_pl; return o->sh_pd; }      /* paused: what the others lose now is not missing here */
    pthread_mutex_lock(&o->sh->e->lock);
    int64_t d = o->sh->e->stats.frames_dropped - o->sh_d0;
    *busy = o->sh->e->stats.lost_encode - o->sh_l0;
    pthread_mutex_unlock(&o->sh->e->lock);
    return d;
}

/* -- pause: the output's lock is held -- */
#define CUT_SLACK 8               /* samples: the sound of a tick is rounded */
static int cut_begin(mc_output *o) {
    if (o->ncut && o->cuts[o->ncut - 1].to == INT64_MAX) return 0;      /* paused again before the first picture came: the same pause */
    if (o->ncut == o->cutcap) {
        int cap = o->cutcap ? o->cutcap * 2 : 16;
        rec_cut *n = (rec_cut *)realloc(o->cuts, (size_t)cap * sizeof(*n));
        if (!n) return -1;
        o->cuts = n; o->cutcap = cap;
    }
    int64_t sum = o->ncut ? o->cuts[o->ncut - 1].sum : 0, p = o->c_in + 1, busy;
    if (o->ncut && o->cuts[o->ncut - 1].to > p) p = o->cuts[o->ncut - 1].to;
    while (cut_sound(o, p - o->base_tick - sum) + CUT_SLACK < o->a_in) p++;        /* its sound is there already: the picture too */
    if (!o->cut_wait) { o->sh_pd = share_drops(o, &busy); o->sh_pl = busy; }
    int64_t end = cut_sound(o, p - o->base_tick - sum);
    o->cuts[o->ncut++] = (rec_cut){ p, INT64_MAX, sum, end > o->a_in ? end : o->a_in, 0 };
    o->cut_wait = o->cut_key = o->cut_save = 1;
    mc_cc608_mark(o->cc);
    if (o->sh) {
        pthread_mutex_lock(&o->sh->e->lock);
        if (o->c_in > o->sh->ease) o->sh->ease = o->c_in;
        pthread_mutex_unlock(&o->sh->e->lock);
    }
    pthread_cond_signal(&o->cond);
    if (o->sh_cut >= p) o->sh_cut = -1;                                  /* a split waits for the first picture after it */
    while (o->pk_n > 0 && o->pk[(o->pk_head + o->pk_n - 1) % o->pk_cap].tick >= p) {      /* another output was ahead */
        pk_ent *k = &o->pk[(o->pk_head + --o->pk_n) % o->pk_cap];
        o->pk_bytes -= k->p->size;
        atomic_fetch_sub(&g_waiting, k->p->size);
        av_packet_free(&k->p);
    }
    return 0;
}
/* Paused, and everything handed over before has been written or, with an encoder of its own, sent to it. */
static int cut_due(mc_output *o) {
    return o->cut_save && o->cut_wait && !o->need_sync && !o->sh_back && o->vq_count == 0
        && (!o->sh || (!atomic_load(&o->sh_leave) && atomic_load(&o->sh->out_tick) >= o->c_in && !pk_ready(o)));
}
/* Every picture handed over goes through here first. 1 = it is not recorded. */
static int cut_gate(mc_output *o, int64_t tick) {
    if (!o->cut_wait && !atomic_load(&o->paused)) return 0;
    if (o->need_sync) return atomic_load(&o->paused);                    /* paused before it began: it begins when it goes on */
    if (!o->ncut) return 0;
    rec_cut *c = &o->cuts[o->ncut - 1];
    if (!atomic_load(&o->paused) && c->to == INT64_MAX) {
        int64_t k = tick > c->from ? tick : c->from;
        while (cut_sound(o, k - o->base_tick) + CUT_SLACK < o->a_seen) k++;
        if (o->sh && !atomic_load(&o->sh_leave) && !share_bad(o->sh)) {  /* as one that joins: it goes on with the shared encoder's next keyframe */
            pthread_mutex_lock(&o->sh->e->lock);
            k = share_key(o->sh, k, 1);
            pthread_mutex_unlock(&o->sh->e->lock);
        }
        if (k != SHARE_NONE) {
            c->to = k;
            c->sum += k - c->from;
            c->a_from = cut_sound(o, k - o->base_tick);
        }
    }
    if (tick < c->from) return cut_has(o, tick);
    if (tick < c->to) return 1;
    o->c_unpushed += o_pts(o, c->to) - 1 - o_pts(o, o->c_in);
    o->c_in = c->to - 1;
    o->cut_wait = 0;
    if (o->sh) {
        mc_output *e = o->sh->e;
        pthread_mutex_lock(&e->lock);
        o->sh_d0 = e->stats.frames_dropped - o->sh_pd; o->sh_l0 = e->stats.lost_encode - o->sh_pl;
        pthread_mutex_unlock(&e->lock);
    }
    o->sh_skip = 0;
    return 0;
}

/* mc_output_push_pixelbuffer, the output's lock is held and it accepts pictures. 0 = from this picture on it goes its own way. */
static int share_push(mc_output *o, void *pb, int64_t tick, uint64_t id) {
#ifdef __APPLE__
    mc_share *sh = o->sh;
    mc_output *e = sh->e;
    pthread_mutex_lock(&e->lock);
    int at = (int)(tick & (SHARE_IDS - 1)), known = sh->ids[at].tick == tick;
    if (share_bad(sh) || (known && sh->ids[at].id != id)) {
        pthread_mutex_unlock(&e->lock);
        o->sh_end = tick;
        o->sh_cut = -1;
        atomic_store(&o->sh_leave, 1);
        return 0;
    }
    if (!o->need_sync)
        for (int64_t t = tick - o->c_in > SHARE_IDS ? tick - SHARE_IDS : o->c_in + 1; t < tick; t++) {
            if (cut_has(o, t)) continue;
            if (sh->ids[t & (SHARE_IDS - 1)].tick != t) o->c_unpushed++;
            else if (o->sh_skip > 0) { o->sh_skip--; o->c_skipped--; }     /* another output handed that one over: it is not missing */
        }
    if (!o->need_sync && tick - o->c_in > SHARE_IDS) o->c_unpushed += o_pts(o, tick - SHARE_IDS) - o_pts(o, o->c_in) - 1;
    o->sh_skip = 0;
    o->c_in = tick;
    if (o->need_sync) {
        /* begins with a keyframe, and its sound with the same picture: as without sharing, only that picture is up to a second later */
        if (o->sh_key == SHARE_NONE || o->sh_key < tick) { o->sh_key = share_key(sh, tick, 1); pk_clear(o); }
        if (o->sh_key == tick) {
            o->need_sync = 0;
            o->base_tick = tick;
            o->sh_key = SHARE_NONE;      /* pk may hold this picture and later ones already (share_fan) */
            afifo_clear_all(o);
            o->sh_d0 = e->stats.frames_dropped; o->sh_l0 = e->stats.lost_encode;
        }
    }
    if (!known) {
        sh->ids[at].tick = tick; sh->ids[at].id = id;
        if (sh->pushed == SHARE_NONE) sh->base = tick;
        if (tick > sh->pushed) {
            sh->pushed = tick;
            sh->last_push_us = mc_now_us();
            atomic_fetch_add(&sh->busy_new, 1);
            /* one call that takes this long is a failure, not much work: nobody leaves pictures out for it */
            int64_t busy = atomic_load(&sh->busy_us);
            if (busy && sh->last_push_us - busy > 150000) atomic_store(&e->way_us, sh->last_push_us);
            if (!give_way(e)) {
                if (e->vq_count == e->vq_cap || (e->vq_count >= 8 && held_all() >= held_limit())) {
                    vq_drop_head(e);
                    note_drop(e);
                }
                vslot *v = &e->vq[(e->vq_head + e->vq_count) % e->vq_cap];
                v->pb = (void *)CFRetain((CFTypeRef)pb);
                held_add(&e->cfg, 1);
                v->tick = tick;
                v->pushed_us = sh->last_push_us;
                e->vq_count++;
                if (e->vq_count > e->t_queue_max) e->t_queue_max = e->vq_count;
                pthread_cond_signal(&e->cond);
            }
        }
    }
    pthread_mutex_unlock(&e->lock);
    if (o->pk_n > 0 || o->sh_cut >= 0) pthread_cond_signal(&o->cond);       /* a packet may have waited for this */
    return 1;
#else
    (void)o; (void)pb; (void)tick; (void)id;
    return 0;
#endif
}

/* sh->m held: the shared encoder is as important as the most important output on it. */
static void share_priority(mc_share *sh) {
    int most = 0;
    for (int i = 0; i < atomic_load(&sh->n); i++) {
        pthread_mutex_lock(&sh->mem[i]->lock);
        if (sh->mem[i]->cfg.priority > most) most = sh->mem[i]->cfg.priority;
        pthread_mutex_unlock(&sh->mem[i]->lock);
    }
    pthread_mutex_lock(&sh->e->lock);
    sh->e->cfg.priority = most;
    pthread_mutex_unlock(&sh->e->lock);
}
static void share_reprioritize(mc_output *o) {
    pthread_mutex_lock(&g_share_lock);   /* share_part needs it: o->sh stays meanwhile */
    pthread_mutex_lock(&o->lock);
    mc_share *sh = o->sh;
    pthread_mutex_unlock(&o->lock);
    if (sh) { pthread_mutex_lock(&sh->m); share_priority(sh); pthread_mutex_unlock(&sh->m); }
    pthread_mutex_unlock(&g_share_lock);
}
static void share_release(mc_share *sh) {
    pthread_mutex_lock(&g_share_lock);
    int last = --sh->refs == 0;
    if (last) for (mc_share **pp = &g_shares; *pp; pp = &(*pp)->next) if (*pp == sh) { *pp = sh->next; break; }
    pthread_mutex_unlock(&g_share_lock);
    if (!last) return;
    mc_output *e = sh->e;
    if (!e || !e->accepting) { share_free(sh); return; }      /* its thread never ran */
    pthread_mutex_lock(&e->lock);
    atomic_store(&e->stop, 1);
    pthread_cond_signal(&e->cond);
    pthread_mutex_unlock(&e->lock);
    int64_t until = mc_now_us() + (share_bad(sh) ? 200000 : 5000000);
    pthread_mutex_lock(&sh->dl);
    while (!sh->done && mc_now_us() < until) share_wait(&sh->dc, &sh->dl, 50);
    int done = sh->done, left = !done || sh->old;
    pthread_mutex_unlock(&sh->dl);
    if (done == 1) pthread_join(sh->thread, NULL); else if (!done) { pthread_detach(sh->thread); way_gone(e); }
    if (left) {                          /* it hangs: nobody waits for it, the last thread cleans up when it ever comes back */
        pthread_mutex_lock(&e->lock);
        vq_clear(e);
        kept_clear(sh, 0);
        pthread_mutex_unlock(&e->lock);
        fprintf(stderr, "mc_output: a shared encoder does not end, left behind\n");
        pthread_mutex_lock(&sh->dl);
        sh->orphan = 1;
        left = !sh->done || sh->old;     /* it came back just now: then it did not see that it is the last */
        pthread_mutex_unlock(&sh->dl);
        if (left) return;
    }
    share_free(sh);
}
/* Output thread, after share_leave: the next picture this output did not get from the shared encoder, NULL = it has all. */
static void *share_next(mc_output *o, int64_t *tick) {
    mc_share *sh = o->sh_back;
    mc_output *e = sh->e;
    void *pb = NULL;
    pthread_mutex_lock(&o->lock);
    int64_t end = o->sh_end;
    pthread_mutex_unlock(&o->lock);
    pthread_mutex_lock(&e->lock);
    for (int i = 0; i < sh->k_n && !pb; i++) {
        int at = (sh->k_head + i) % SHARE_KEEP;
        if (sh->kept[at].tick > o->sh_got) { pb = sh->kept[at].pb; *tick = sh->kept[at].tick; }
    }
    for (int i = 0; i < e->vq_count && !pb; i++) {
        vslot *v = &e->vq[(e->vq_head + i) % e->vq_cap];
        if (v->tick > o->sh_got) { pb = v->pb; *tick = v->tick; }
    }
    if (pb && *tick >= end) pb = NULL;   /* those are in its own queue */
#ifdef __APPLE__
    if (pb) CFRetain((CFTypeRef)pb);
#endif
    pthread_mutex_unlock(&e->lock);
    if (!pb) return NULL;
    o->sh_got = *tick;
    pthread_mutex_lock(&o->lock);
    int out = cut_has(o, *tick);         /* it came while this one was paused */
    pthread_mutex_unlock(&o->lock);
    if (!out) return pb;
    pb_release(pb);
    return share_next(o, tick);
}
/* Output thread. No more pictures to it, no more packets from it. The caller still has to share_release what it returns. */
static mc_share *share_part(mc_output *o) {
    mc_share *sh = o->sh;
    if (!sh) return NULL;
    pthread_mutex_lock(&g_share_lock);
    pthread_mutex_lock(&sh->m);
    int n = atomic_load(&sh->n);
    for (int i = 0; i < n; i++) if (sh->mem[i] == o) { sh->mem[i] = sh->mem[n - 1]; atomic_store(&sh->n, n - 1); break; }
    pthread_mutex_lock(&o->lock);
    int64_t busy, d = share_drops(o, &busy);
    o->stats.frames_dropped += d; o->stats.lost_encode += busy;
    o->sh = NULL;
    atomic_store(&o->sh_leave, 0);
    o->sh_cut = -1;
    pk_clear(o);
    pthread_mutex_unlock(&o->lock);
    share_priority(sh);
    pthread_mutex_unlock(&sh->m);
    pthread_mutex_unlock(&g_share_lock);
    return sh;
}

static int share_room(const mc_output_config *c) {
    int n = vq_capacity(c);
    if (!c->pixelbuffer_input || c->width < 1 || c->height < 1) return n;
    int64_t room = SHARE_BYTES / ((int64_t)c->width * c->height * 4);
    return room <= n ? n : room > VQ_ROOM ? VQ_ROOM : (int)room;
}
static mc_share *share_new(mc_output *o, int gh) {
    mc_share *sh = (mc_share *)calloc(1, sizeof(*sh));
    mc_output *e = (mc_output *)calloc(1, sizeof(*e));
    if (!sh || !e) { free(sh); free(e); return NULL; }
    sh->e = e;
    sh->run = (share_run *)calloc(1, sizeof(share_run));
    if (sh->run) sh->run->sh = sh;
    sh->gh = gh;
    sh->refs = 1;
    sh->key = strdup(o->cfg.share_key);
    sh->par = avcodec_parameters_alloc();
    sh->pushed = sh->taken = sh->key_tick = sh->last_key = sh->want = sh->ease = SHARE_NONE;
    for (int i = 0; i < SHARE_IDS; i++) sh->ids[i].tick = SHARE_NONE;
    atomic_init(&sh->out_tick, SHARE_NONE);
    atomic_init(&sh->fan_tick, SHARE_NONE);
    pthread_mutex_init(&sh->m, NULL);
    pthread_mutex_init(&sh->dl, NULL);
    pthread_cond_init(&sh->dc, NULL);
    pthread_mutex_init(&e->lock, NULL);
    pthread_cond_init(&e->cond, NULL);
    e->cfg = o->cfg;
    e->cfg.url = e->cfg.format = e->cfg.delay_dir = e->cfg.mirror_dir = e->cfg.spill_dir = e->cfg.share_key = NULL;
    e->url = strdup("shared encoder");
    e->vcodec = o->vcodec ? strdup(o->vcodec) : NULL;
    e->cfg.video_codec = e->vcodec;
    e->is_network = o->is_network;
    e->cbr_fallback = o->cbr_fallback;
    e->vq_cap = share_room(&e->cfg);
    e->c_out = -1;
    e->sh_cut = -1;
    e->w_fd = e->r_fd = -1;
    e->fan = sh;
    if (!sh->key || !sh->par || !sh->run || !e->url || (o->vcodec && !e->vcodec)) { share_free(sh); return NULL; }
    return sh;
}
/* The first output opens the encoder, on its own thread and in its own turn, as it would open its own. */
static int share_begin(mc_share *sh, int skip) {
    mc_output *e = sh->e;
    share_run *r = sh->run;
    int way = skip ? 0 : way_ask(e);
    r->es.venc = open_video_encoder(e, sh->gh);
    way_done(e, &r->es, way);
    AVCodecContext *c = r->es.venc;
    int ok = share_hw(c) && (!sh->gh || (c->extradata && c->extradata_size > 0));
    if (ok) {
        open_timing_bsf(e, &r->es);
        ok = (r->es.vbsf ? avcodec_parameters_copy(sh->par, r->es.vbsf->par_out) : avcodec_parameters_from_context(sh->par, c)) >= 0;
        sh->tb = c->time_base;
        sh->fr = c->framerate;
        snprintf(sh->name, sizeof sh->name, "%s", c->codec->name);
        if (sh->gh) {
            sh->extra = (uint8_t *)malloc((size_t)c->extradata_size);
            if (sh->extra) { memcpy(sh->extra, c->extradata, (size_t)c->extradata_size); sh->extra_n = c->extradata_size; } else ok = 0;
        }
    }
    if (ok) {
        e->accepting = 1;                /* share_release: there is a thread */
        sh->run = NULL;                  /* the thread's from here on */
        if (pthread_create(&sh->thread, NULL, share_main, r) != 0) { sh->run = r; e->accepting = 0; ok = 0; }
    }
    if (!ok) share_shut(r);
    return ok;
}
/* Output thread, while a session opens. 1 = it uses a shared encoder (s->shpar is what its muxer needs), 0 = open its own. */
static int share_attach(mc_output *o, osession *s, int gh, int skip) {
    if (o->sh_never == 2) o->sh_never = 0;                    /* only its line was too slow: a new connection, a new try */
    if (!share_can(o)) return 0;
    int cap = (o->is_network ? PK_STAND / 2 : 1) * PK_FULL(o) + SHARE_KEEP;
    if (!o->pk) {
        o->pk = (pk_ent *)calloc((size_t)cap, sizeof(pk_ent));
        if (!o->pk) return 0;
        o->pk_cap = cap;
    }
    pthread_mutex_lock(&g_share_lock);
    mc_share *sh = g_shares;
    while (sh && (sh->closed || share_bad(sh) || sh->refs >= SHARE_MAX || !share_same(sh, o, gh))) sh = sh->next;
    if (sh) {
        sh->refs++;
        int64_t until = mc_now_us() + 5000000;
        while (atomic_load(&sh->state) == SHARE_OPENING && !atomic_load(&o->stop) && mc_now_us() < until) share_wait(&g_share_cond, &g_share_lock, 50);
        pthread_mutex_unlock(&g_share_lock);
    } else {
        sh = share_new(o, gh);
        if (!sh) { pthread_mutex_unlock(&g_share_lock); return 0; }
        sh->next = g_shares;
        g_shares = sh;
        pthread_mutex_unlock(&g_share_lock);
        int ok = share_begin(sh, skip);
        pthread_mutex_lock(&g_share_lock);
        atomic_store(&sh->state, ok ? SHARE_RUNNING : SHARE_DEAD);
        pthread_cond_broadcast(&g_share_cond);
        pthread_mutex_unlock(&g_share_lock);
    }
    s->shpar = avcodec_parameters_alloc();
    if (atomic_load(&sh->state) != SHARE_RUNNING || !s->shpar || avcodec_parameters_copy(s->shpar, sh->par) < 0) {
        avcodec_parameters_free(&s->shpar);
        share_release(sh);
        return 0;
    }
    s->shtb = sh->tb;
    s->shfr = sh->fr;
    s->shgh = gh;
    pthread_mutex_lock(&sh->m);
    sh->mem[atomic_load(&sh->n)] = o;    /* refs < SHARE_MAX, and every member has one */
    atomic_fetch_add(&sh->n, 1);
    pthread_mutex_lock(&o->lock);
    pk_clear(o);
    o->need_sync = 1;                    /* what the others lose before this one has begun is not its loss */
    o->sh = sh;
    o->sh_end = INT64_MAX;
    o->sh_cut = -1;
    o->sh_key = SHARE_NONE;
    o->sh_skip = 0;
    o->sh_slow = 0;
    o->stand = STAND_NO; atomic_store(&o->dq_due, 0);
    o->stats.share_left = 0;
    atomic_store(&o->sh_leave, 0);
    snprintf(o->stats.encoder, sizeof(o->stats.encoder), "%s", sh->name);
    pthread_mutex_lock(&sh->e->lock);
    o->sh_d0 = sh->e->stats.frames_dropped; o->sh_l0 = sh->e->stats.lost_encode;
    int vbr = sh->e->cbr_fallback;
    pthread_mutex_unlock(&sh->e->lock);
    pthread_mutex_unlock(&o->lock);
    share_priority(sh);
    pthread_mutex_unlock(&sh->m);
    if (vbr && !o->cbr_fallback) o->cbr_fallback = 1;
    if (atomic_load(&o->sh_moved)) mc_output_share_moved(o);        /* just now */
    return 1;
}
/* Any thread. This output shows another source from now on. It leaves the others; alone on its encoder it keeps it, and nobody joins. */
void mc_output_share_moved(mc_output *o) {
    if (!o || !o->cfg.share_key) return;
    atomic_store(&o->sh_moved, 1);
    pthread_mutex_lock(&g_share_lock);
    pthread_mutex_lock(&o->lock);
    if (o->sh && !atomic_load(&o->sh_leave)) {
        if (o->sh->refs > 1) {
            o->sh_end = o->c_in + 1;
            o->sh_cut = -1;
            atomic_store(&o->sh_leave, 1);
            pthread_cond_signal(&o->cond);
        } else o->sh->closed = 1;
    }
    pthread_mutex_unlock(&o->lock);
    pthread_mutex_unlock(&g_share_lock);
}
/* A recording that joins an encoder already at work: its first picture is up to a second away. */
static int share_late(mc_output *o) {
    if (!o->sh || o->is_network) return 0;
    pthread_mutex_lock(&o->sh->e->lock);
    int r = o->sh->pushed != SHARE_NONE;
    pthread_mutex_unlock(&o->sh->e->lock);
    return r;
}
static int share_lost(mc_output *o) { return o->sh && (atomic_load(&o->sh_leave) || share_bad(o->sh)); }

/* One picture of the shared encoder: from here on as if this output had encoded it. Takes what is in k. */
/* Broadcast delay: what waited here has used up that much of it already, or viewers see the line stand still a second time. */
static int64_t late_for(int64_t us) { return us < 200000 ? 0 : us - 200000; }      /* 0.2 s: as ever. It can be more than the delay: then it was due by now, and pk_stands sees how long ago */
static int share_write(mc_output *o, osession *s, pk_ent *k) {
    AVPacket *p = k->p;
    pthread_mutex_lock(&o->lock);
    int64_t pts = o_pts(o, k->tick), by = pts - p->pts;
    p->pts = pts;
    if (p->dts != AV_NOPTS_VALUE) p->dts += by;
    if (pts > o->c_out + 1) o->c_hole += pts - o->c_out - 1;
    if (pts > o->c_out) o->c_out = pts;
    int64_t behind = o_pts(o, o->c_in) - pts;
    pthread_mutex_unlock(&o->lock);
    o->t_mux_now = 0;
    o->late_us = late_for(av_rescale(behind, 1000000LL * o->cfg.fps_den, o->cfg.fps_num));
    int ret = write_one(o, s, s->vst, s->shtb, p, 1);
    o->late_us = 0;
    av_packet_free(&k->p);
    if (o->t_mux_now > o->t_mux_max) o->t_mux_max = o->t_mux_now;
    o->t_mux_sum += o->t_mux_now; o->t_n++;
    if (ret >= 0) {
        pthread_mutex_lock(&o->lock);
        o->stats.frames_encoded++;
        pthread_mutex_unlock(&o->lock);
    }
    return ret;
}
/* Output thread: writes everything of the shared encoder before sh_end, and waits for it for so long. */
static int share_rest(mc_output *o, osession *s, int64_t us) {
    mc_share *sh = o->sh;
    int64_t until = mc_now_us() + us;
    int waits = 0;
    for (;;) {
        share_watch(sh, waits >= 30);
        pk_ent k = { 0 };
        int over = share_bad(sh) || mc_now_us() > until;
        pthread_mutex_lock(&o->lock);
        int64_t last = o->sh_end - 1;
        if (o->need_sync) pk_clear(o);   /* it has not begun */
        if (o->need_sync || atomic_load(&sh->out_tick) >= last) over = 1;
        while (o->pk_n > 0 && !k.p) {
            k = pk_pop(o);
            if (k.tick > last || k.tick < o->base_tick) av_packet_free(&k.p);          /* handed over by another output only */
        }
        if (!k.p && !over) {
            pthread_mutex_lock(&sh->e->lock);
            if (last > sh->want) { sh->want = last; pthread_cond_signal(&sh->e->cond); }
            pthread_mutex_unlock(&sh->e->lock);
            share_wait(&o->cond, &o->lock, 10);
            waits++;
        }
        pthread_mutex_unlock(&o->lock);
        if (k.p) {
            int ret = share_write(o, s, &k);
            if (ret < 0) return ret;
        } else if (over) return 0;
    }
}
/* The shared encoder failed and all its outputs open one at once: the most important first, the others wait for it, a second at most
   (their pictures are queued). Returns the place in sh->going, which the caller gives back. */
static int share_turn(mc_output *o) {
    mc_share *sh = o->sh;
    int64_t until = mc_now_us() + 1000000;
    pthread_mutex_lock(&o->lock);
    int pri = o->cfg.priority < 0 ? 0 : o->cfg.priority > 3 ? 3 : o->cfg.priority;
    pthread_mutex_unlock(&o->lock);
    pthread_mutex_lock(&g_share_lock);
    for (;;) {
        int before = 0;
        for (int q = pri + 1; q < 4; q++) before += sh->going[q];
        if (share_bad(sh)) {             /* if it came back after all, those still on it stay */
            pthread_mutex_lock(&sh->m);
            for (int i = 0; i < atomic_load(&sh->n); i++) {
                mc_output *a = sh->mem[i];
                pthread_mutex_lock(&a->lock);
                if (a != o && a->cfg.priority > pri && !atomic_load(&a->stop)) before++;
                pthread_mutex_unlock(&a->lock);
            }
            pthread_mutex_unlock(&sh->m);
        }
        if (!before || atomic_load(&o->stop) || mc_now_us() > until) break;
        share_wait(&g_share_cond, &g_share_lock, 20);
    }
    sh->going[pri]++;
    pthread_mutex_unlock(&g_share_lock);
    return pri;
}
/* Output thread: an encoder of its own from here on, in the same file or connection. Its pictures wait in its own queue meanwhile. */
static int share_leave(mc_output *o, osession *s) {
    pthread_mutex_lock(&o->lock);
    if (!atomic_load(&o->sh_leave)) { o->sh_end = o->c_in + 1; o->sh_cut = -1; atomic_store(&o->sh_leave, 1); }
    pthread_mutex_unlock(&o->lock);
    share_watch(o->sh, 0);
    int bad = share_bad(o->sh);
    int ret = share_rest(o, s, 500000);
    int turn = bad ? share_turn(o) : -1;
    pthread_mutex_lock(&o->lock);
    int rest = bad && ret >= 0 && !o->need_sync && atomic_load(&o->sh->state) == SHARE_DEAD;
    if (rest || (o->sh_slow && !bad)) o->sh_catch = mc_now_us();       /* sh_slow: what came while its queue was written */
    pthread_mutex_unlock(&o->lock);
    mc_share *sh = share_part(o);
    o->sh_never = o->sh_slow && !bad && o->is_network ? 2 : 1;           /* until it is started again; 2 = only until it connects again */
    for (int i = 0; ret >= 0 && !s->venc && i < 5 && (!i || !atomic_load(&o->stop)); i++) {
        if (i) mc_sleep_us(200000);
        int way = way_ask(o);
        s->venc = open_video_encoder(o, s->shgh);
        way_done(o, s, way);
    }
    /* another header than the one the file or the connection began with: that has to end, as when an encoder fails without sharing */
    if (ret >= 0 && !share_fits(sh, s->venc)) ret = AVERROR_EXTERNAL;
    if (ret >= 0 && s->venc->pix_fmt != AV_PIX_FMT_VIDEOTOOLBOX && !s->sws) {
        s->sws = mc_sws_get(o->cfg.width, o->cfg.height, AV_PIX_FMT_BGRA, o->cfg.width, o->cfg.height, s->venc->pix_fmt, SWS_BILINEAR);
        const int *c709 = sws_getCoefficients(SWS_CS_ITU709);
        if (s->sws) sws_setColorspaceDetails(s->sws, c709, 1, c709, 0, 0, 1 << 16, 1 << 16);
        else ret = AVERROR(ENOMEM);
    }
    if (ret >= 0) {
        open_timing_bsf(o, s);
        pthread_mutex_lock(&o->lock);
        snprintf(o->stats.encoder, sizeof(o->stats.encoder), "%s", s->venc->codec->name);
        o->stats.share_left = 1;
        pthread_mutex_unlock(&o->lock);
    }
    fprintf(stderr, "mc_output: %s leaves the shared encoder%s\n", o->is_network ? "a stream" : o->url, ret < 0 ? " and has to begin anew" : "");
    if (turn >= 0) {
        pthread_mutex_lock(&g_share_lock);
        sh->going[turn]--;
        pthread_cond_broadcast(&g_share_cond);
        pthread_mutex_unlock(&g_share_lock);
    }
    if (rest && ret >= 0) {              /* first the pictures the shared encoder still owes, then its own queue */
        o->sh_back = sh;
        pthread_mutex_lock(&o->lock);
        o->sh_got = o_tick(o, o->c_out);
        pthread_mutex_unlock(&o->lock);
        atomic_store(&o->way_us, mc_now_us());       /* give_way: that is not too much work for the engine */
    } else share_release(sh);
    return ret;
}

// ---- seamless file split (files only; see osession) ----

/* Opens the next file with the running video encoder's parameters and fresh audio encoders, then moves
   the current file into s->prev. cut_v = pts of the frame about to be encoded (as a keyframe). */
static int split_begin(mc_output *o, osession *s, const char *path, int64_t cut_v) {
    osession *n = (osession *)calloc(1, sizeof(*n));
    if (!n) return -1;
    for (size_t i = 0; i < sizeof(n->last_dts) / sizeof(n->last_dts[0]); i++) n->last_dts[i] = INT64_MIN;
    const char *fmtname = o->format && o->format[0] ? o->format : guess_format(path);
    char e[128] = "";
    int ok = avformat_alloc_output_context2(&n->oc, NULL, fmtname, path) >= 0 && n->oc;
    int gh = ok && (n->oc->oformat->flags & AVFMT_GLOBALHEADER) ? 1 : 0;
    int pcm = s->aenc && s->aenc->codec_id == AV_CODEC_ID_PCM_S16LE;
    if (ok) {
        n->vst = avformat_new_stream(n->oc, NULL);
        n->aenc = open_audio_encoder(o, pcm, gh);
        n->ast = n->aenc ? avformat_new_stream(n->oc, NULL) : NULL;
        ok = n->vst && n->ast;
    }
    if (ok) {
        if (!s->venc) avcodec_parameters_copy(n->vst->codecpar, s->shpar);          // shared encode
        else if (s->vbsf) avcodec_parameters_copy(n->vst->codecpar, s->vbsf->par_out);   // same encoder, same extradata
        else avcodec_parameters_from_context(n->vst->codecpar, s->venc);
        n->vst->time_base = s->venc ? s->venc->time_base : s->shtb;
        n->vst->avg_frame_rate = s->venc ? s->venc->framerate : s->shfr;
        hevc_apple_tag(n->oc, n->vst);   /* 2.9.2: file 2, 3 … were "hev1" — QuickTime/Finder refused them */
        avcodec_parameters_from_context(n->ast->codecpar, n->aenc);
        n->ast->time_base = n->aenc->time_base;
        for (int i = 0; i < o->nx && ok; i++) {
            n->xenc[i] = open_audio_encoder(o, pcm, gh);
            n->xst[i] = n->xenc[i] ? avformat_new_stream(n->oc, NULL) : NULL;
            if (!n->xst[i]) { ok = 0; break; }
            avcodec_parameters_from_context(n->xst[i]->codecpar, n->xenc[i]);
            n->xst[i]->time_base = n->xenc[i]->time_base;
        }
    }
    if (ok && !(n->oc->oformat->flags & AVFMT_NOFILE)) {
        int r = avio_open2(&n->oc->pb, path, AVIO_FLAG_WRITE, NULL, NULL);
        if (r < 0) { av_strerror(r, e, sizeof(e)); ok = 0; }
    }
    if (ok) {
        AVDictionary *mopts = NULL;
        file_mux_opts(o, n->oc, &mopts);
        int r = avformat_write_header(n->oc, &mopts);
        av_dict_free(&mopts);
        if (r < 0) { av_strerror(r, e, sizeof(e)); ok = 0; }
    }
    if (!ok) {
        fprintf(stderr, "mc_output: split to %s failed: %s\n", path, e);
        if (n->oc) {
            if (n->oc->pb) {   // opened but the header failed: don't leave an empty file behind
                avio_closep(&n->oc->pb);
                unlink(path);
            }
            avformat_free_context(n->oc);
        }
        if (n->aenc) avcodec_free_context(&n->aenc);
        for (int i = 0; i < MC_MAX_XTRACKS; i++) if (n->xenc[i]) avcodec_free_context(&n->xenc[i]);
        free(n);
        o->spill_split = 0;
        return -1;
    }
    // Recording safety: the new file gets its own backup file (both files split together).
    n->path = strdup(path);
    n->good = n->oc->pb ? avio_tell(n->oc->pb) : 0;
    n->ck_us = INT64_MIN;
    if (o->mirror_dir && !o->is_network) {
        pthread_mutex_lock(&o->lock);
        int failed = o->stats.main_failed;
        pthread_mutex_unlock(&o->lock);
        if ((o->spill_split || failed) && same_volume(path, o->mirror_dir)) {
            // continuing on the backup disk: that file is now the recording itself, no second copy there
            set_backup_path(o, NULL, 0);
            if (o->spill_split) owarn(o, "백업 디스크에 이어서 녹화 — 백업 녹화는 중지");
        } else {
            mirror_open(o, n);
        }
    }
    pthread_mutex_lock(&o->lock);
    int64_t from = o_tick(o, cut_v);
    pthread_mutex_unlock(&o->lock);
    n->tc = clock_frame(o, from); n->timed = 1; n->v_off = cut_v;
    if (s->w) wq_hand_over(o, n);
    // Swap: n becomes the old file (muxer + its audio encoders), s continues with the new file.
#define SWAPF(f) do { __typeof__(s->f) t_ = s->f; s->f = n->f; n->f = t_; } while (0)
    SWAPF(oc); SWAPF(vst); SWAPF(ast); SWAPF(aenc); SWAPF(audio_pts); SWAPF(v_off);
    for (int i = 0; i < MC_MAX_XTRACKS; i++) { SWAPF(xenc[i]); SWAPF(xst[i]); SWAPF(xpts[i]); }
    for (size_t i = 0; i < sizeof(s->last_dts) / sizeof(s->last_dts[0]); i++) SWAPF(last_dts[i]);
    SWAPF(path); SWAPF(good); SWAPF(base_us); SWAPF(moc); SWAPF(mpath); SWAPF(m_good); SWAPF(ck_us); SWAPF(w);
    SWAPF(tc); SWAPF(timed); SWAPF(dump_off_us); SWAPF(heard);
#undef SWAPF
    keep_clear(s);    // kept packets belonged to the old file
    n->is_prev = 1;
    pthread_mutex_lock(&o->lock);
    o->w_cur = s->w;
    pthread_mutex_unlock(&o->lock);
    for (int i = 0; i < o->dq_count; i++) {            // broadcast delay: what is held now goes to the old file when its time comes
        dq_ent *e = &o->dq[(o->dq_head + i) % o->dq_cap];
        if (!e->old) { e->old = n; n->nheld++; }
    }
    // after its packets that wait already. With held ones it stays a full recording: if its disk fails, the next one takes over
    if (n->w && !(o->cfg.delay_ms > 0 && !o->delay_off)) wq_add(o, n->w, WQ_OLD_NOW, NULL);
    if (o->spill_split) {
        o->spill_split = 0;
        pthread_mutex_lock(&o->lock);
        o->stats.spills++;
        pthread_mutex_unlock(&o->lock);
        owarn(o, "녹화 디스크 공간 부족 — 다른 디스크에 이어서 녹화 중");
    }
    n->achunk_frames = s->achunk_frames;
    s->audio_pts = 0;
    for (int i = 0; i < MC_MAX_XTRACKS; i++) s->xpts[i] = 0;
    s->v_off = cut_v;
    s->prev = n;
    s->cut_v = cut_v;
    s->cut_a = av_rescale(cut_v, (int64_t)MC_AUDIO_RATE * o->cfg.fps_den, o->cfg.fps_num);
    s->prev_vdone = s->prev_adone = 0;
    s->prev_t0 = mc_now_us();
    s->force_key = 1;
    pthread_mutex_lock(&o->lock);
    free(o->cur_path);
    o->cur_path = strdup(path);
    pthread_mutex_unlock(&o->lock);
    return 0;
}

/* A recording ends: the last sound, less than one packet (21 ms) of it. Only the last packet may be short, so this comes right before the end. */
static void sound_rest(mc_output *o, osession *s) {
    if (s->prev || !s->aenc || !s->achunk) return;
    pthread_mutex_lock(&o->lock);
    int got = !o->need_sync && o->afifo.count > 0 && o->afifo.count < s->achunk_frames ? mc_afifo_read(&o->afifo, s->achunk, (int)o->afifo.count) : 0;
    for (int i = 0; i < o->nx && got > 0; i++) {
        float *dst = s->xchunk + (size_t)i * s->achunk_frames * 2;
        int gx = mc_afifo_read(&o->xfifo[i], dst, got);
        if (gx < got) memset(dst + gx * 2, 0, (size_t)(got - gx) * 2 * sizeof(float));
    }
    pthread_mutex_unlock(&o->lock);
    if (got <= 0) return;
    int ret = encode_audio_to(o, s, s->aenc, s->ast, &s->audio_pts, s->achunk, got);
    for (int i = 0; i < o->nx && ret >= 0; i++)
        ret = encode_audio_to(o, s, s->xenc[i], s->xst[i], &s->xpts[i], s->xchunk + (size_t)i * s->achunk_frames * 2, got);
    s->atl += got;
}

/* The old file's audio reached the cut: flush its encoders (the last frame may have been short). */
static void split_finish_audio(mc_output *o, osession *s) {
    osession *p = s->prev;
    if (!p || s->prev_adone) return;
    if (p->aenc) { avcodec_send_frame(p->aenc, NULL); write_packets(o, p, p->aenc, p->ast); }
    for (int i = 0; i < MC_MAX_XTRACKS; i++)
        if (p->xenc[i]) { avcodec_send_frame(p->xenc[i], NULL); write_packets(o, p, p->xenc[i], p->xst[i]); }
    s->prev_adone = 1;
    // New file's audio starts at the cut (later only if the FIFO dropped samples across it).
    int64_t start = s->atl > s->cut_a ? s->atl - s->cut_a : 0;
    s->audio_pts = start;
    for (int i = 0; i < o->nx; i++) s->xpts[i] = start;
}

/* A split's old file, everything written: closes it. */
static void old_free(mc_output *o, osession *p) {
    if (p->w) { wq_add(o, p->w, WQ_CLOSE, NULL); p->w = NULL; avformat_free_context(p->oc); p->oc = NULL; }
    if (p->oc) job_put(o, p->path, p->oc, file_clock(o, p->tc, p->base_us, p->v_off));
    if (p->moc) job_put(o, p->mpath, p->moc, p->tc);          // its backup file
    p->oc = p->moc = NULL;
    free(p->path);
    free(p->mpath);
    keep_clear(p);
    free(p->keep);
    dead_free(p);
    if (p->aenc) avcodec_free_context(&p->aenc);
    for (int i = 0; i < MC_MAX_XTRACKS; i++) if (p->xenc[i]) avcodec_free_context(&p->xenc[i]);
    free(p);
}

/* Broadcast delay: closes the old files whose last held packet has gone out. */
static void old_close(mc_output *o) {
    for (osession **pp = &o->old; *pp;) {
        osession *p = *pp;
        if (p->nheld > 0) { pp = &p->next_old; continue; }
        *pp = p->next_old;
        old_free(o, p);
    }
}

/* Closes the old file once both its video and audio are complete (or `force`, at stop). */
static void split_finish(mc_output *o, osession *s, int force) {
    osession *p = s->prev;
    if (!p) return;
    // Normally when both halves are complete; if audio stopped arriving, don't hold the old file open.
    int timed_out = s->prev_vdone && mc_now_us() - s->prev_t0 > 3000000;
    if (!force && !(s->prev_vdone && s->prev_adone) && !timed_out) return;
    split_finish_audio(o, s);
    s->prev = NULL;
    p->next_old = o->old;
    o->old = p;
    old_close(o);             // now, or after its last held packet
}

/* Replay's output thread, between two pictures: closes the encoder while others open (g_way_want), then opens it again. */
static int way_make(mc_output *o, osession *s) {
    if (!o->way_held) return 0;
    int hold = atomic_load(&o->way_hold);
    if (o->way_in == hold) way_count(o, !hold);
    if (hold || mc_now_us() < o->way_until) return 0;
    pthread_mutex_lock(&g_way_lock);
    int want = g_way_want;
    pthread_mutex_unlock(&g_way_lock);
    if (!want) return 0;
    int64_t t0 = mc_now_us();
    atomic_store(&o->way_closed, 1); atomic_store(&o->way_us, t0);
    avcodec_send_frame(s->venc, NULL);
    int ret = write_packets(o, s, s->venc, s->vst);
    avcodec_free_context(&s->venc);
    way_count(o, 0);
    int64_t t1 = mc_now_us();
    pthread_mutex_lock(&g_way_lock);
    while (g_way_want > 0 && !atomic_load(&o->stop) && mc_now_us() - t0 < WAY_CLOSED_US) way_wait(WAY_CLOSED_US - (mc_now_us() - t0) + 1000);
    pthread_mutex_unlock(&g_way_lock);
    int64_t t2 = mc_now_us();
    s->venc = open_video_encoder(o, s->oc->oformat->flags & AVFMT_GLOBALHEADER ? 1 : 0);
    for (int i = 0; !s->venc && i < 20 && !atomic_load(&o->stop); i++) {     /* refused for a moment: not the end of this camera */
        mc_sleep_us(100000);
        s->venc = open_video_encoder(o, s->oc->oformat->flags & AVFMT_GLOBALHEADER ? 1 : 0);
    }
    if (!s->venc) return AVERROR(ENODEV);
    way_first(s);
    way_count(o, 1);
    int64_t now = mc_now_us();
    atomic_store(&g_way_last, now);
    atomic_store(&o->way_us, now); atomic_store(&o->way_closed, 0);
    o->way_until = now + 1000000;                /* time to catch up */
    if (now - t0 > o->t_way_max) o->t_way_max = now - t0;
    if (getenv("HONGMIX_QC_HW")) way_note("Replay made way: closed in %lld, waited %lld, opened in %lld ms\n", (long long)(t1 - t0) / 1000, (long long)(t2 - t1) / 1000, (long long)(now - t2) / 1000);
    return ret < 0 ? ret : 0;
}

/* A new connection: nothing that was measured on the last one counts. */
static void line_new(mc_output *o, const osession *s) {
    atomic_store(&o->net_kbps, 0); atomic_store(&o->net_slow, 0); atomic_store(&o->srt_leave, 0); atomic_store(&o->srt_slow, 0);
    o->net_t0 = o->net_bytes = o->net_wait = o->net_since = 0;
    o->srt_t0 = 0; o->srt_n = o->srt_bad = o->srt_good = o->srt_broke = o->srt_least = 0; o->rate_line = 0; o->rate_at = 0;
    if (!s->shpar) return;
    o->rate_now = o->rate_shown = 0;          /* on a shared encoder: at its full rate */
    pthread_mutex_lock(&o->lock);
    o->stats.rate_kbps = 0;
    pthread_mutex_unlock(&o->lock);
}

static void *output_thread(void *arg) {
    mc_output *o = (mc_output *)arg;
#ifdef __APPLE__
    pthread_set_qos_class_self_np(o->cfg.priority > 0 ? QOS_CLASS_USER_INTERACTIVE : QOS_CLASS_USER_INITIATED, 0);
#endif
    size_t fsize = (size_t)o->cfg.width * o->cfg.height * 4;
    uint8_t *local = o->cfg.pixelbuffer_input ? NULL : (uint8_t *)malloc(fsize);
    int attempt = 0;
    int sessions = 0;   /* 2.9.5: connections made since start (a hang-up after a reconnect is not the key) */
    while (!atomic_load(&o->stop)) {
        osession s;
        char err[768] = {0};
        ostatus(o, MC_STATE_CONNECTING, o->is_network ? "연결 중…" : "녹화 준비 중…");
        if (osession_open(o, &s, err, sizeof(err)) < 0) {
            osession_close(o, &s, 0, o->is_network && o->cfg.reconnect);
            if (atomic_load(&o->stop)) break;
            ostatus(o, MC_STATE_ERROR, "%s", err);
            if (!(o->is_network && o->cfg.reconnect)) {
                // Keep the ERROR visible: falling through to the final "중지됨" (STOPPED) made a recording
                // that never opened (disk full, no write access, encoder failure) look like it was running.
                free(local);
                return NULL;
            }
            attempt++;
            int64_t until = mc_now_us() + (attempt < 3 ? 2000000 : 5000000);
            while (!atomic_load(&o->stop) && mc_now_us() < until) mc_sleep_us(50000);
            continue;
        }
        attempt = 0;
        if (o->is_network) line_new(o, &s);
        if (o->dq_count > 0 && o->outage_us > 0) {
            // Reconnected with held packets: air them from where airing stopped. Move every release time
            // by the outage length (the delay stays the same), start at a video keyframe (the receiver
            // needs one on a new connection), and continue the timeline after the held packets.
            int64_t shift = mc_now_us() - o->outage_us;
            int vi = s.vst ? s.vst->index : -1;
            while (o->dq_count > 0) {
                dq_ent *h = &o->dq[o->dq_head];
                if (vi < 0 || (h->stream_index == vi && (h->flags & AV_PKT_FLAG_KEY))) break;
                if (h->stream_index == vi) lost_after(o);
                dq_pop(o, 0);
            }
            for (int i = 0; i < o->dq_count; i++) o->dq[(o->dq_head + i) % o->dq_cap].release += shift;
            o->ts_offset_us = o->content_end_us;
        }
        o->outage_us = 0;
        pthread_mutex_lock(&o->lock);
        vq_clear(o);
        afifo_clear_all(o);
        o->need_sync = 1;
        o->accepting = 1;
        o->was_up = 1;
        o->c_out = -1;
        o->kbps_t0 = mc_now_us();
        o->kbps_bytes = 0;
        pthread_mutex_unlock(&o->lock);
        o->way_tries = 0;
        int late = share_late(o);               /* shared encode: still preparing until it has its first picture */
        if (!late) ostatus(o, MC_STATE_RUNNING, "%s", o->is_network ? "송출 중" : "녹화 중");

        int failed = 0;
        int keyed = 0;                          /* 2.9.5: err holds "<class>\n<raw>" */
        int64_t session_us = mc_now_us();       /* connected at (a hang-up soon after = key refused) */
        sessions++;
        t_avlog[0] = 0;
        int held = 0;                           /* shared encode: the sound waits for a split's first picture */
        int64_t fed = -1;                       /* newest picture its own encoder got */
        for (;;) {
            int idle = 0, left = 0;
            if (late) {
                pthread_mutex_lock(&o->lock);
                late = o->need_sync;
                pthread_mutex_unlock(&o->lock);
                if (!late) ostatus(o, MC_STATE_RUNNING, "%s", "녹화 중");
            }
            if (o->sh) share_watch(o->sh, 0);
            if (o->sh && share_lost(o)) {       /* its own encoder from here on (not for nothing after a stop) */
                pthread_mutex_lock(&o->lock);
                int go = !atomic_load(&o->stop) || (!o->is_network && o->vq_count > 0);
                if (o->sh_slow && o->pk_n > 0 && !share_bad(o->sh)) go = 0;       /* below, one by one with their sound */
                pthread_mutex_unlock(&o->lock);
                if (go) left = share_leave(o, &s);
            }
            int64_t back_tick = 0;
            void *back = left >= 0 && o->sh_back ? share_next(o, &back_tick) : NULL;
            if (o->sh_back && !back) { share_release(o->sh_back); o->sh_back = NULL; }
            pthread_mutex_lock(&o->lock);
            if (o->sh_catch && !back && (o->vq_count <= 1 || mc_now_us() - o->sh_catch > 5000000)) o->sh_catch = 0;
            while (left >= 0 && !back && !atomic_load(&o->stop) && o->vq_count == 0 && (o->afifo.count < s.achunk_frames || held) && !pk_ready(o)
                   && !share_lost(o) && !(o->sh_cut >= 0 && o->c_in >= o->sh_cut) && !cut_due(o)) {
                idle = 1;
                struct timespec ts;
                clock_gettime(CLOCK_REALTIME, &ts);
                ts.tv_nsec += 100 * 1000000;
                if (ts.tv_nsec >= 1000000000) {
                    ts.tv_sec++;
                    ts.tv_nsec -= 1000000000;
                }
                pthread_cond_timedwait(&o->cond, &o->lock, &ts);
            }
            int stopping = atomic_load(&o->stop);
            int have_video = (back || o->vq_count > 0) && !o->sh;       /* with sh: its own pictures wait for share_leave */
            int remaining = o->vq_count - (have_video && !back ? 1 : 0) + (back ? 1 : 0);
            int64_t pts = 0, base = o->base_tick;
            void *pb = NULL;
            int have_bgra = 0;
            if (back) {
                pb = back;
                pts = o_pts(o, back_tick);
                if (o->cut_key && cut_over(o, back_tick)) { s.force_key = 1; o->cut_key = 0; mc_cc608_skip(o->cc); }
            } else if (have_video) {
                vslot *v = &o->vq[o->vq_head];
                pts = o_pts(o, v->tick);
                if (o->cut_key && cut_over(o, v->tick)) { s.force_key = 1; o->cut_key = 0; mc_cc608_skip(o->cc); }      /* the first one after a pause */
                int64_t waited = mc_now_us() - v->pushed_us;
                if (idle && waited > o->t_wake_max) o->t_wake_max = waited;
                if (v->pb) {
                    pb = v->pb;          // ownership moves to the encoder
                    v->pb = NULL;
                    held_add(&o->cfg, -1);
                } else if (local && v->data) {
                    memcpy(local, v->data, fsize);
                    have_bgra = 1;
                }
                o->vq_head = (o->vq_head + 1) % o->vq_cap;
                o->vq_count--;
            }
            if (o->split_req) {
                o->spill_split = 0;   // an explicit split replaces a pending spill (re-checked at the next checkpoint)
                free(s.split_pending);
                s.split_pending = o->split_req;
                o->split_req = NULL;
                s.split_waits = 0;
                free(o->spill_req);
                o->spill_req = NULL;
                atomic_store(&o->spill_busy, 0);
            } else if (o->spill_req && !s.split_pending && !s.prev) {
                s.split_pending = o->spill_req;
                o->spill_req = NULL;
                s.split_waits = 0;
                o->spill_split = 1;
            }
            pk_ent pk = { 0 };
            int cut_now = 0;
            int64_t cut = -1, cut_at = 0;           /* its tick, its picture in the recording */
            if (o->sh && !o->need_sync) {
                /* A split has to be a keyframe of the shared encoder: it is ordered a few pictures ahead, and the sound stops there until
                   that picture has been handed over. Then the files are cut on it as below. */
                if (s.split_pending && !s.prev && !atomic_load(&o->sh_leave) && o->sh_cut < 0 && !o->cut_wait) o->sh_cut = share_ask_key(o, o->c_in + 3);
                cut = o->sh_cut;
                if (cut >= 0) cut_at = o_pts(o, cut);
                if (cut >= 0 && o->c_in >= cut) { cut_now = 1; o->sh_cut = -1; }
                if (pk_ready(o)) pk = pk_pop(o);
            }
            pthread_mutex_unlock(&o->lock);
            if ((have_video || pk.p) && !s.timed) {      // the first picture: the file's time of day
                s.timed = 1; s.tc = clock_frame(o, base);
                if (s.w) s.w->tc = s.tc;
            }

            int ret = left < 0 ? left : way_make(o, &s);
            if (ret < 0 && pb) { pb_release(pb); pb = NULL; }
            if (ret < 0 && pk.p) av_packet_free(&pk.p);
            if (ret >= 0 && cut_now && s.split_pending && !s.prev) {
                char *path = s.split_pending;
                s.split_pending = NULL;
                atomic_store(&o->disk_us, mc_now_us());
                if (split_begin(o, &s, path, cut_at) < 0)
                    ostatus(o, MC_STATE_RUNNING, "다음 녹화 파일을 열 수 없어 현재 파일에 계속 녹화 중");
                atomic_store(&o->disk_us, mc_now_us());
                free(path);
                atomic_store(&o->spill_busy, 0);
            }
            if (pk.p) ret = share_write(o, &s, &pk);
            int64_t hold = cut >= 0 && !cut_now && o->sh && !stopping && s.split_pending ? cut_sound(o, cut_at) : -1;
            held = 0;
            if (ret >= 0 && have_video && (pb || have_bgra) && s.split_pending && !s.prev) {
                // Cut on this frame unless the audio already went past its instant (then the old file
                // would get audio beyond its last picture); a frame or two later it is in line again.
                int64_t at = av_rescale(pts, (int64_t)MC_AUDIO_RATE * o->cfg.fps_den, o->cfg.fps_num);
                /* one that left a shared encoder first catches up, its sound is ahead until then */
                if (at >= s.atl || (!o->sh_catch && ++s.split_waits > 15)) {
                    char *path = s.split_pending;
                    s.split_pending = NULL;
                    atomic_store(&o->disk_us, mc_now_us());      /* give_way: opening a file on a slow disk is not the encoder */
                    if (split_begin(o, &s, path, pts) < 0)
                        ostatus(o, MC_STATE_RUNNING, "다음 녹화 파일을 열 수 없어 현재 파일에 계속 녹화 중");
                    atomic_store(&o->disk_us, mc_now_us());      /* again: opening it can take longer than the mark lasts */
                    free(path);
                    atomic_store(&o->spill_busy, 0);
                }
            }
            if (ret >= 0 && have_video && (pb || have_bgra)) {
                int64_t te = mc_now_us();
                /* the files were cut while a shared encoder still owed older pictures: those come first, the keyframe is due here */
                if (s.prev && fed < s.cut_v && pts >= s.cut_v) s.force_key = 1;
                fed = pts;
                o->t_mux_now = 0;
                atomic_store(&o->stage, 1);
                rate_follow(o, &s, remaining);
                line_warn(o, &s);
                ret = pb ? encode_video_pb(o, &s, pb, pts) : encode_video(o, &s, local, o->cfg.width * 4, pts);
                atomic_store(&o->stage, 0);
                te = mc_now_us() - te - o->t_mux_now;
                if (te > o->t_enc_max) o->t_enc_max = te;
                if (o->t_mux_now > o->t_mux_max) o->t_mux_max = o->t_mux_now;
                o->t_enc_sum += te; o->t_mux_sum += o->t_mux_now; o->t_n++;
                if (ret >= 0) {
                    pthread_mutex_lock(&o->lock);
                    o->stats.frames_encoded++;
                    pthread_mutex_unlock(&o->lock);
                }
            }
            while (ret >= 0) {
                pthread_mutex_lock(&o->lock);
                int got = 0;
                int64_t skipped = o->audio_dropped;   // dropped samples were older than what we read now
                o->audio_dropped = 0;
                // After a split the old file takes audio up to the cut sample, the new one from there on.
                osession *as = (s.prev && !s.prev_adone) ? s.prev : &s;
                if (skipped > 0) {
                    as->audio_pts += skipped;
                    for (int i = 0; i < o->nx; i++) as->xpts[i] += skipped;   // extra tracks drop in lockstep
                    s.atl += skipped;
                }
                int want = s.achunk_frames;
                if (as != &s) {
                    int64_t left = s.cut_a - s.atl;
                    if (left < want) want = (int)(left > 0 ? left : 0);
                }
                if (hold >= 0 && as == &s && hold - s.atl < want) { want = 0; held = 1; }
                /* with a broadcast delay sound and picture go on in the order they are due: no sound past the next picture that waits */
                if (o->sh && o->cfg.delay_ms > 0 && o->pk_n > 2 && pk_ready(o) && cut_sound(o, o_pts(o, o->pk[o->pk_head].tick)) - s.atl < want) want = 0;
                if (want > 0 && o->afifo.count >= want) {
                    got = mc_afifo_read(&o->afifo, s.achunk, want);
                    for (int i = 0; i < o->nx; i++) {
                        float *dst = s.xchunk + (size_t)i * s.achunk_frames * 2;
                        int gx = mc_afifo_read(&o->xfifo[i], dst, got);
                        if (gx < got) memset(dst + gx * 2, 0, (size_t)(got - gx) * 2 * sizeof(float));
                    }
                }
                int64_t waits_us = o->afifo.count * 1000000LL / MC_AUDIO_RATE;
                pthread_mutex_unlock(&o->lock);
                if (as != &s && s.atl >= s.cut_a) {   // old file's audio is complete
                    split_finish_audio(o, &s);
                    continue;
                }
                if (!got) break;
                if (o->sh) o->late_us = late_for(waits_us);
                ret = encode_audio_to(o, as, as->aenc, as->ast, &as->audio_pts, s.achunk, got);
                for (int i = 0; i < o->nx && ret >= 0; i++)
                    ret = encode_audio_to(o, as, as->xenc[i], as->xst[i], &as->xpts[i],
                                          s.xchunk + (size_t)i * s.achunk_frames * 2, got);
                s.atl += got;
            }
            o->late_us = 0;
            if (s.prev) split_finish(o, &s, 0);
            if (ret >= 0) {                      /* a pause can be long, and the Mac can fail in it: what was recorded is in the file now */
                pthread_mutex_lock(&o->lock);
                int due = cut_due(o);
                if (due) o->cut_save = 0;
                pthread_mutex_unlock(&o->lock);
                if (due && !stopping) {
                    ret = venc_push_out(o, &s);
                    if (ret >= 0 && !(o->cfg.delay_ms > 0 && !o->delay_off)) ret = s.w ? wq_add(o, s.w, WQ_SAVE, NULL) : file_save(o, &s);
                }
            }
            if (ret < 0) {
                char e[128];
                av_strerror(ret, e, sizeof(e));
                snprintf(err, sizeof(err), "%s", e);
                if (o->is_network) {   /* 2.9.5: a hang-up right after publish = the key was refused */
                    char cls[512];
                    stream_err_msg(o, cls, sizeof cls, e, ret, MC_SE_STAGE_WRITE, sessions == 1 ? (mc_now_us() - session_us) / 1e6 : -1);
                    if (strchr(cls, '\n')) { snprintf(err, sizeof(err), "%s", cls); keyed = 1; }
                }
                failed = 1;
                break;
            }
            if (stopping && (o->is_network || remaining <= 0)) break;
        }
        if (!failed && o->sh && !o->is_network && !o->need_sync) {      /* a recording stops: what was handed over and is still on its way */
            pthread_mutex_lock(&o->lock);
            if (!atomic_load(&o->sh_leave)) o->sh_end = o->c_in + 1;
            pthread_mutex_unlock(&o->lock);
            share_rest(o, &s, 3000000);
            if (share_bad(o->sh)) {             /* it failed just now: the rest with an encoder of its own */
                int64_t t = 0; void *pb;
                int ret = share_leave(o, &s);
                while (ret >= 0 && o->sh_back && (pb = share_next(o, &t))) {
                    pthread_mutex_lock(&o->lock);
                    t = o_pts(o, t);
                    pthread_mutex_unlock(&o->lock);
                    if (s.prev && fed < s.cut_v && t >= s.cut_v) s.force_key = 1;
                    fed = t;
                    ret = encode_video_pb(o, &s, pb, t);
                    if (ret >= 0) { pthread_mutex_lock(&o->lock); o->stats.frames_encoded++; pthread_mutex_unlock(&o->lock); }
                }
            }
        }
        if (o->sh_back) { share_release(o->sh_back); o->sh_back = NULL; }
        pthread_mutex_lock(&o->lock);
        o->accepting = 0;
        o->sh_catch = 0;
        pthread_mutex_unlock(&o->lock);
        if (!failed) {
            if (!o->is_network) sound_rest(o, &s);
            flush_encoders(o, &s);
            pthread_mutex_lock(&o->lock);
            int64_t tail = !o->need_sync && !o->is_network ? o_pts(o, o->c_in) - o->c_out : 0;
            if (tail > 0) o->c_hole += tail;
            pthread_mutex_unlock(&o->lock);
            if (tail > 0) fprintf(stderr, "mc_output: %lld picture(s) missing at the end of %s\n", (long long)tail, o->url);
        }
        osession_close(o, &s, !failed || !o->is_network,
                       failed && o->is_network && o->cfg.reconnect && !atomic_load(&o->stop));
        if (failed && o->is_network && !atomic_load(&o->stop)) {     // handed over, but still before or in the encoder when the connection broke
            pthread_mutex_lock(&o->lock);
            int64_t in = !o->need_sync ? o->c_in - o->base_tick - o->c_out : 0;
            if (in > 0) o->c_hole += in;
            pthread_mutex_unlock(&o->lock);
        }
        if (failed) drop_left(o);      /* also while a stream waits to reconnect: its pictures count against every output's memory */
        if (atomic_load(&o->stop)) break;
        if (failed) {
            if (keyed) {   /* "<class>\n<raw>": the class first, so it stays readable */
                char *nl = strchr(err, '\n');
                *nl = 0;
                if (o->is_network && o->cfg.reconnect) {
                    ostatus(o, MC_STATE_ERROR, "%s — 재연결 중\n%s", err, nl + 1);
                    int64_t until = mc_now_us() + 2000000;
                    while (!atomic_load(&o->stop) && mc_now_us() < until) mc_sleep_us(50000);
                    continue;
                }
                ostatus(o, MC_STATE_ERROR, "%s\n%s", err, nl + 1);
                free(local);
                return NULL;
            }
            if (o->is_network && o->cfg.reconnect) {
                ostatus(o, MC_STATE_ERROR, "전송 오류: %s — 재연결 중", err);
                int64_t until = mc_now_us() + 2000000;
                while (!atomic_load(&o->stop) && mc_now_us() < until) mc_sleep_us(50000);
                continue;
            }
            ostatus(o, MC_STATE_ERROR, "쓰기 오류: %s", err);
            free(local);
            return NULL;
        }
    }
    free(local);
    ostatus(o, MC_STATE_STOPPED, "중지됨");
    return NULL;
}

mc_output *mc_output_open(const mc_output_config *cfg, mc_status_cb status_cb, void *user) {
    if (!cfg || !cfg->url || cfg->width <= 0 || cfg->height <= 0 || cfg->fps_num <= 0 || cfg->fps_den <= 0)
        return NULL;
    mc_output *o = (mc_output *)calloc(1, sizeof(mc_output));
    if (!o) return NULL;
    o->cfg = *cfg;
    o->url = strdup(cfg->url);
    o->format = cfg->format ? strdup(cfg->format) : NULL;
    o->vcodec = cfg->video_codec ? strdup(cfg->video_codec) : NULL;
    o->cfg.delay_dir = cfg->delay_dir && cfg->delay_dir[0] ? strdup(cfg->delay_dir) : NULL;
    o->cur_path = strdup(cfg->url);
    o->mirror_dir = cfg->mirror_dir && cfg->mirror_dir[0] ? strdup(cfg->mirror_dir) : NULL;
    o->spill_dir = cfg->spill_dir && cfg->spill_dir[0] ? strdup(cfg->spill_dir) : NULL;
    o->cfg.mirror_dir = o->mirror_dir;
    o->cfg.spill_dir = o->spill_dir;
    o->w_fd = o->r_fd = -1;
    o->cfg.url = o->url;
    o->cfg.format = o->format;
    o->cfg.video_codec = o->vcodec;
    o->cfg.share_key = cfg->share_key && cfg->share_key[0] ? strdup(cfg->share_key) : NULL;
    o->sh_cut = -1;
    o->status_cb = status_cb;
    o->user = user;
    o->is_network = strstr(o->url, "://") != NULL && strncmp(o->url, "file:", 5) != 0;
    if (cfg->cc608 && !cfg->packet_cb) o->cc = mc_cc608_new(cfg->fps_num, cfg->fps_den);   /* 3.0.2 (#143) */
    pthread_mutex_init(&o->w_lock, NULL);
    pthread_cond_init(&o->w_work, NULL);
    pthread_cond_init(&o->w_room, NULL);
    pthread_mutex_init(&o->lock, NULL);
    pthread_mutex_init(&o->srt_lock, NULL);
    pthread_mutex_init(&o->tap_lock, NULL);
    pthread_mutex_init(&o->j_lock, NULL);
    pthread_cond_init(&o->j_cond, NULL);
    pthread_cond_init(&o->cond, NULL);
    atomic_init(&o->stop, 0);
    atomic_init(&o->abort_io, 0);
    atomic_init(&o->stage, 0);
    o->vq_cap = o->cfg.share_key ? share_room(&o->cfg) : vq_capacity(&o->cfg);
    int sound = MC_AUDIO_RATE * (o->is_network && o->cfg.share_key ? PK_STAND + 1 : 2);        /* pk_stands */
    mc_afifo_init(&o->afifo, sound);
    o->nx = cfg->extra_audio_tracks < 0 ? 0 : (cfg->extra_audio_tracks > MC_MAX_XTRACKS ? MC_MAX_XTRACKS : cfg->extra_audio_tracks);
    for (int i = 0; i < o->nx; i++) mc_afifo_init(&o->xfifo[i], sound);
    avformat_network_init();
    if (pthread_create(&o->thread, NULL, output_thread, o) != 0) {
        for (int i = 0; i < VQ_ROOM; i++) free(o->vq[i].data);
        mc_cc608_free(o->cc);
        free(o->url);
        free(o->format);
        free(o->vcodec);
        free(o->cur_path);
        free((char *)o->cfg.delay_dir);
        free((char *)o->cfg.share_key);
        free(o->mirror_dir);
        free(o->spill_dir);
        free(o);
        return NULL;
    }
    return o;
}

void mc_output_push_video(mc_output *o, const uint8_t *bgra, int stride, int64_t tick) {
    if (!o || !bgra) return;
    int w = o->cfg.width, h = o->cfg.height;
    pthread_mutex_lock(&o->lock);
    if (!o->accepting) {
        if (o->is_network && o->was_up && !atomic_load(&o->stop)) o->stats.frames_offline++;
        pthread_mutex_unlock(&o->lock);
        return;
    }
    if (cut_gate(o, tick)) { pthread_mutex_unlock(&o->lock); return; }
    if (!o->need_sync && tick > o->c_in + 1) o->c_unpushed += o_pts(o, tick) - o_pts(o, o->c_in) - 1;
    o->c_in = tick;
    if (o->need_sync) {
        o->need_sync = 0;
        o->base_tick = tick;
        vq_clear(o);
        afifo_clear_all(o);
    }
    if (give_way(o)) {
        pthread_mutex_unlock(&o->lock);
        return;
    }
    if (o->vq_count == o->vq_cap) {
        // encoder is behind: drop the oldest queued frame
        vq_drop_head(o);
        note_drop(o);
    }
    vslot *v = &o->vq[(o->vq_head + o->vq_count) % o->vq_cap];
    if (!v->data) v->data = (uint8_t *)malloc((size_t)w * h * 4);
    if (!v->data) {
        pthread_mutex_unlock(&o->lock);
        return;
    }
    if (stride == w * 4) memcpy(v->data, bgra, (size_t)w * h * 4);
    else
        for (int y = 0; y < h; y++) memcpy(v->data + (size_t)y * w * 4, bgra + (size_t)y * stride, (size_t)w * 4);
    v->tick = tick;
    v->pushed_us = mc_now_us();
    o->vq_count++;
    if (o->vq_count > o->t_queue_max) o->t_queue_max = o->vq_count;
    o->stats.queue_depth = o->vq_count;
    pthread_cond_signal(&o->cond);
    pthread_mutex_unlock(&o->lock);
}

void mc_output_push_pixelbuffer(mc_output *o, void *pixel_buffer, int64_t tick) {
    mc_output_push_pixelbuffer_id(o, pixel_buffer, tick, (uint64_t)(uintptr_t)pixel_buffer);
}
void mc_output_push_pixelbuffer_id(mc_output *o, void *pixel_buffer, int64_t tick, uint64_t id) {
#ifdef __APPLE__
    if (!o || !pixel_buffer) return;
    pthread_mutex_lock(&o->lock);
    if (!o->accepting) {
        if (o->is_network && o->was_up && !atomic_load(&o->stop)) o->stats.frames_offline++;
        pthread_mutex_unlock(&o->lock);
        return;
    }
    if (cut_gate(o, tick)) { pthread_mutex_unlock(&o->lock); return; }
    if (o->sh && !atomic_load(&o->sh_leave) && share_push(o, pixel_buffer, tick, id)) {
        pthread_mutex_unlock(&o->lock);
        return;
    }
    if (!o->need_sync && tick > o->c_in + 1) o->c_unpushed += o_pts(o, tick) - o_pts(o, o->c_in) - 1;
    o->c_in = tick;
    if (o->need_sync) {
        o->need_sync = 0;
        o->base_tick = tick;
        if (o->sh) { pk_clear(o); o->sh_end = tick; }       /* left before it began: what it was to begin with is older than its time 0 */
        vq_clear(o);
        afifo_clear_all(o);
    }
    if (give_way(o)) {
        pthread_mutex_unlock(&o->lock);
        return;
    }
    int most = !o->cfg.share_key || o->sh_catch || o->sh ? o->vq_cap : vq_capacity(&o->cfg);
    while (o->vq_count > most) { vq_drop_head(o); note_drop(o); }        /* has caught up: the usual room again */
    if (o->vq_count == most || (o->vq_count >= 8 && held_all() >= held_limit())) {
        vq_drop_head(o);
        note_drop(o);
    }
    vslot *v = &o->vq[(o->vq_head + o->vq_count) % o->vq_cap];
    v->pb = (void *)CFRetain((CFTypeRef)pixel_buffer);
    held_add(&o->cfg, 1);
    v->tick = tick;
    v->pushed_us = mc_now_us();
    o->vq_count++;
    if (o->vq_count > o->t_queue_max) o->t_queue_max = o->vq_count;
    o->stats.queue_depth = o->vq_count;
    pthread_cond_signal(&o->cond);
    pthread_mutex_unlock(&o->lock);
#else
    (void)o; (void)pixel_buffer; (void)tick; (void)id;
#endif
}

void mc_output_skipped(mc_output *o) {
    if (!o) return;
    pthread_mutex_lock(&o->lock);
    if (o->accepting && !o->need_sync && !o->cut_wait) { o->c_skipped++; if (o->sh) o->sh_skip++; }
    pthread_mutex_unlock(&o->lock);
}

void mc_output_push_audio(mc_output *o, const float *stereo, int frames) {
    mc_output_push_audio_tracks(o, stereo, NULL, 0, frames);
}

/* Lock held: `frames` of what was offered, from sample `at` on. */
static void sound_in(mc_output *o, const float *stereo, const float *const *extra, int nextra, int at, int frames) {
    int64_t over = mc_afifo_write(&o->afifo, stereo + (size_t)at * 2, frames);
    o->audio_dropped += over; o->stats.audio_lost += over;
    for (int i = 0; i < o->nx; i++) {
        if (extra && i < nextra && extra[i]) mc_afifo_write(&o->xfifo[i], extra[i] + (size_t)at * 2, frames);
        else {
            float z[512];
            memset(z, 0, sizeof(z));
            for (int left = frames; left > 0; left -= 256) mc_afifo_write(&o->xfifo[i], z, left > 256 ? 256 : left);
        }
    }
    o->a_in += frames;
}

void mc_output_push_audio_tracks(mc_output *o, const float *stereo, const float *const *extra, int nextra, int frames) {
    if (!o || !stereo || frames <= 0) return;
    pthread_mutex_lock(&o->lock);
    if (o->accepting && !o->need_sync) {
        /* A pause leaves out exactly the sound of the pictures it leaves out: each time counted from the beginning, so nothing adds up. */
        for (int at = 0; at < frames;) {
            int n = frames - at, take = 1;
            if (o->a_cut < o->ncut) {
                const rec_cut *c = &o->cuts[o->a_cut];
                if (o->a_in < c->a_end) { if (n > c->a_end - o->a_in) n = (int)(c->a_end - o->a_in); }
                else if (c->to == INT64_MAX) take = 0;
                else if (o->a_seen < c->a_from) { take = 0; if (n > c->a_from - o->a_seen) n = (int)(c->a_from - o->a_seen); }
                else { o->a_cut++; continue; }
            }
            if (take) sound_in(o, stereo, extra, nextra, at, n);
            o->a_seen += n;
            at += n;
        }
        pthread_cond_signal(&o->cond);
    }
    pthread_mutex_unlock(&o->lock);
}

int mc_output_pause(mc_output *o, int on) {
    if (!o || o->is_network || o->cfg.packet_cb) return -1;
    int r = 0;
    pthread_mutex_lock(&o->lock);
    if (!on) atomic_store(&o->paused, 0);        /* the next picture handed over decides where it goes on (cut_gate) */
    else if (!atomic_load(&o->paused)) {
        if (!o->accepting || o->need_sync) { o->sh_key = SHARE_NONE; o->cut_first = 1; }       /* it has not begun */
        else r = cut_begin(o);
        if (r == 0) atomic_store(&o->paused, 1);
    }
    pthread_mutex_unlock(&o->lock);
    return r;
}

/* Lock held. The holes seen in the output include what the queue dropped; until those get there, the queue's own count. */
static int64_t lost_now(mc_output *o) {
    int64_t h = o->c_hole - o->c_unpushed, busy, d = o->stats.frames_dropped + share_drops(o, &busy);
    return (h > d ? h : d) + o->c_after + o->c_skipped;
}

int mc_output_timing_text(mc_output *o, char *buf, int n) {
    if (!o || !buf || n < 1) return 0;
    pthread_mutex_lock(&o->lock);
    double k = o->t_n > 0 ? 1.0 / (double)o->t_n / 1000.0 : 0;
    int r = snprintf(buf, (size_t)n, "enc=%s frames=%lld lost=%lld gave_way=%lld queue_size=%d at_cpu=%lld at_encode=%lld at_write=%lld queue_max=%lld "
                     "encode_avg=%.2f encode_max=%.1f write_avg=%.2f write_max=%.1f wake_max=%.1f held_max_mb=%lld behind_encoder=%lld not_handed_over=%lld offline=%lld audio_lost=%lld",
                     o->stats.encoder, (long long)o->stats.frames_encoded, (long long)lost_now(o), (long long)o->t_shed, o->cfg.share_key ? vq_capacity(&o->cfg) : o->vq_cap,
                     (long long)o->t_drop[0], (long long)o->t_drop[1], (long long)o->t_drop[2], (long long)o->t_queue_max,
                     (double)o->t_enc_sum * k, (double)o->t_enc_max / 1000, (double)o->t_mux_sum * k, (double)o->t_mux_max / 1000,
                     (double)o->t_wake_max / 1000, (long long)(atomic_load(&g_held_max) >> 20), (long long)o->c_after, (long long)o->c_unpushed,
                     (long long)o->stats.frames_offline, (long long)o->stats.audio_lost);
    if (o->sh && r > 0 && r < n) {       /* the encoder's own times are the shared one's */
        mc_output *e = o->sh->e;
        pthread_mutex_lock(&e->lock);
        r += snprintf(buf + r, (size_t)(n - r), " shared_with=%d shared_encode_avg=%.2f shared_encode_max=%.1f shared_queue_max=%lld", atomic_load(&o->sh->n),
                      e->t_n > 0 ? (double)e->t_enc_sum / (double)e->t_n / 1000 : 0, (double)e->t_enc_max / 1000, (long long)e->t_queue_max);
        pthread_mutex_unlock(&e->lock);
    }
    pthread_mutex_unlock(&o->lock);
    return r;
}

void mc_output_get_stats(mc_output *o, mc_output_stats *st) {
    if (!o || !st) return;
    pthread_mutex_lock(&o->lock);
    *st = o->stats;
    st->queue_depth = o->vq_count;
    st->queue_size = o->cfg.share_key ? vq_capacity(&o->cfg) : o->vq_cap;
    if (o->cfg.share_key && st->queue_depth > st->queue_size) st->queue_depth = st->queue_size;
    st->line_slow = o->is_network && (st->rate_kbps > 0 || atomic_load(&o->net_slow) || (atomic_load(&o->srt_slow) != 0));
    st->shared_with = 0;
    if (o->sh) {
        mc_output *e = o->sh->e;
        int64_t busy, d = share_drops(o, &busy);
        st->shared_with = atomic_load(&o->sh->n);
        st->frames_dropped += d; st->lost_encode += busy;
        pthread_mutex_lock(&e->lock);
        int q = e->vq_count, most = vq_capacity(&e->cfg);
        if (q > most) q = most;
        pthread_mutex_unlock(&e->lock);
        /* two queues now, before the encoder and before this destination: the fuller one */
        if (o->pk_n * most > q * PK_FULL(o)) { most = PK_FULL(o); q = o->pk_n < most ? o->pk_n : most; }
        if (!atomic_load(&o->sh_leave)) { st->queue_depth = q; st->queue_size = most; }
    }
    st->frames_lost = lost_now(o);
    st->frames_unpushed = o->c_unpushed;
    st->paused = atomic_load(&o->paused);
    if (st->paused) st->kbps = 0;
    st->frames_in = !o->was_up || o->need_sync ? 0 : o_pts(o, o->c_in) + 1;
    pthread_mutex_unlock(&o->lock);
    pthread_mutex_lock(&o->w_lock);
    st->write_waiting_bytes = o->w_bytes;
    st->write_behind_ms = o->w_oldest_us ? (int)((mc_now_us() - o->w_oldest_us) / 1000) : 0;
    pthread_mutex_unlock(&o->w_lock);
    int most = (int)(atomic_load(&o->w_behind_max) / 1000);
    st->write_behind_most_ms = most > st->write_behind_ms ? most : st->write_behind_ms;
}

void mc_output_close(mc_output *o) { mc_output_finish(o, NULL); }

static pthread_mutex_t g_ends_lock = PTHREAD_MUTEX_INITIALIZER;
static mc_output *g_ends;               /* recordings being completed */
int64_t mc_output_finishing(const mc_output *which, int *stalled_ms) {
    int64_t left = -1, still = INT64_MAX, now = mc_now_us();
    pthread_mutex_lock(&g_ends_lock);
    for (mc_output *o = g_ends; o; o = o->fin_next) {
        if (which && o != which) continue;
        int64_t t = atomic_load(&o->stop_us), m = atomic_load(&o->moved_us), b = atomic_load(&o->end_bytes);
        if (m > t) t = m;
        if (now - t < still) still = now - t;
        pthread_mutex_lock(&o->w_lock);
        b = (b > 0 ? b : 0) + o->w_bytes;
        pthread_mutex_unlock(&o->w_lock);
        left = (left < 0 ? 0 : left) + b;
    }
    pthread_mutex_unlock(&g_ends_lock);
    if (stalled_ms) *stalled_ms = left < 0 || still < 0 ? 0 : (int)(still / 1000);
    return left;
}

void mc_output_finish(mc_output *o, mc_output_stats *last) {
    if (!o) return;
    atomic_store(&o->stop_us, mc_now_us());
    atomic_store(&o->stop, 1);
    int file = !o->is_network && !o->cfg.packet_cb;
    if (file) { pthread_mutex_lock(&g_ends_lock); o->fin_next = g_ends; g_ends = o; pthread_mutex_unlock(&g_ends_lock); }
    if (o->is_network) atomic_store(&o->abort_io, 1);
    pthread_mutex_lock(&o->lock);
    pthread_cond_signal(&o->cond);
    pthread_mutex_unlock(&o->lock);
    pthread_join(o->thread, NULL);
    dq_clear(o);
    job_end(o);                // a split's old file is complete before this returns, and an error at its end is in the numbers below
    if (file) {
        pthread_mutex_lock(&g_ends_lock);
        for (mc_output **pp = &g_ends; *pp; pp = &(*pp)->fin_next) if (*pp == o) { *pp = o->fin_next; break; }
        pthread_mutex_unlock(&g_ends_lock);
    }
    if (last) mc_output_get_stats(o, last);
    vq_clear(o);
    for (int i = 0; i < VQ_ROOM; i++) {
        pb_release(o->vq[i].pb);
        free(o->vq[i].data);
    }
    mc_afifo_free(&o->afifo);
    for (int i = 0; i < MC_MAX_XTRACKS; i++) mc_afifo_free(&o->xfifo[i]);
    pthread_mutex_destroy(&o->lock);
    pthread_mutex_destroy(&o->srt_lock);
    pthread_mutex_destroy(&o->tap_lock);
    pthread_cond_destroy(&o->cond);
    free(o->url);
    free(o->format);
    free(o->vcodec);
    free(o->dq);
    free(o->split_req);
    free(o->spill_req);
    pthread_mutex_destroy(&o->w_lock);
    pthread_cond_destroy(&o->w_work);
    pthread_cond_destroy(&o->w_room);
    free(o->cur_path);
    free((char *)o->cfg.delay_dir);
    free((char *)o->cfg.share_key);
    if (o->pk) { pk_clear(o); free(o->pk); }
    free(o->mirror_dir);
    free(o->spill_dir);
    free(o->backup_path);
    free(o->cuts);
    mc_cc608_free(o->cc);      /* after the join: the output thread no longer reads it */
    free(o);
}

/* 3.0.2 (#143): closed captions. Same thread rules as push_video (the caller owns `o` until close). */
int mc_output_push_cc(mc_output *o, const uint16_t *pairs, int n) {
    if (o && o->cc && atomic_load(&o->paused)) return n;       /* captions of what is not recorded */
    return o && o->cc ? mc_cc608_push(o->cc, pairs, n) : 0;
}

int mc_output_cc_pending(mc_output *o) {
    return o && o->cc ? mc_cc608_pending(o->cc) : -1;
}

int mc_output_split(mc_output *o, const char *new_path) {
    // Files only: a stream has no file to split.
    if (!o || !new_path || !new_path[0] || o->is_network || o->cfg.packet_cb) return -1;
    pthread_mutex_lock(&o->lock);
    int ok = o->accepting && o->stats.state == MC_STATE_RUNNING;
    if (ok) {
        free(o->split_req);
        o->split_req = strdup(new_path);
        ok = o->split_req != NULL;
        pthread_cond_signal(&o->cond);
    }
    pthread_mutex_unlock(&o->lock);
    return ok ? 0 : -1;
}

int mc_output_current_file(mc_output *o, char *buf, int len) {
    if (!o || !buf || len <= 0) return 0;
    pthread_mutex_lock(&o->lock);
    snprintf(buf, (size_t)len, "%s", o->cur_path ? o->cur_path : "");
    pthread_mutex_unlock(&o->lock);
    return (int)strlen(buf);
}

int mc_output_backup_file(mc_output *o, char *buf, int len) {
    if (!o || !buf || len <= 0) return 0;
    pthread_mutex_lock(&o->lock);
    snprintf(buf, (size_t)len, "%s", o->backup_path ? o->backup_path : "");
    pthread_mutex_unlock(&o->lock);
    return (int)strlen(buf);
}

int mc_output_last_warning(mc_output *o, char *buf, int len) {
    if (!o || !buf || len <= 0) return 0;
    pthread_mutex_lock(&o->lock);
    snprintf(buf, (size_t)len, "%s", o->warning);
    pthread_mutex_unlock(&o->lock);
    return (int)strlen(buf);
}

int mc_output_srt_stats(mc_output *o, mc_srt_stats *out) {
    memset(out, 0, sizeof(*out));
    if (!o) return 0;
    pthread_mutex_lock(&o->srt_lock);
    int ok = o->srt_live != NULL;
    if (ok) mc_srt_get_stats(o->srt_live, out);
    pthread_mutex_unlock(&o->srt_lock);
    return ok;
}
