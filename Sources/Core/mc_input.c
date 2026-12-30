#include <math.h>
// FFmpeg-based input: media files, SRT (caller/listener), RTMP, UDP/TS, HLS.
// Decodes video to BGRA and audio to 48 kHz stereo float, delivered via callbacks.
#ifdef __APPLE__
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <mach/thread_policy.h>
#endif
#include "mc_core.h"
#include "mc_util.h"
#define MC_SRT_INTERNAL 1
#include "mc_srt.h"

#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>
#include <libavutil/avutil.h>
#include <libavutil/imgutils.h>
#include <libavutil/hwcontext.h>
#include <libavutil/channel_layout.h>
#include <libavutil/opt.h>
#include <libavutil/display.h>
#include <libswscale/swscale.h>
#include <libswresample/swresample.h>
#include <stdio.h>
#include <stdarg.h>
#include <stdatomic.h>
#ifdef __APPLE__
#include <CoreVideo/CoreVideo.h>
#include <VideoToolbox/VideoToolbox.h>
#include <dispatch/dispatch.h>
#endif

typedef struct session session;
#define FILE_AUDIO_LEAD_US 100000
typedef struct audio_chunk {
    float *samples;
    int frames;
    int64_t pos_us;            // media position; its deadline comes from the shared media clock
    int64_t queued_play_us;    // play clock when queued (fallback if the clock never starts)
    struct audio_chunk *next;
} audio_chunk;
// Audio more than this behind the shared clock is dropped instead of being played out of sync.
#define FILE_AUDIO_DROP_LATE_US 80000
// Compressed video packet (NULL pkt = end-of-stream drain marker).
typedef struct vpkt {
    AVPacket *pkt;
    int64_t dur_us;
    struct vpkt *next;
} vpkt;
// Compressed read-ahead limits (ffplay/mpv-style packet queue). Camera MP4s store video up to
// ~0.6 s before the matching audio; a decoded-frame cap alone (12 frames ≈ 0.2 s) blocked the
// demuxer before it reached that audio, so the mixer starved and picture + sound stuttered.
// Compressed packets are cheap (4K 80 Mb/s ≈ 30 MB for 3 s).
#define VPQ_MAX_US 3000000
#define VPQ_MAX_BYTES (256LL * 1024 * 1024)
#define VPQ_MAX_COUNT 1200
typedef struct video_chunk {
    AVFrame *frame;
    int64_t pos_us;             // timeline position (file position + loop offset)
    int64_t loop_off_us;        // loop offset it was decoded with (file position = pos_us - loop_off_us)
    unsigned generation;
    struct video_chunk *next;
} video_chunk;

struct mc_input {
    char *url;
    mc_input_config cfg;
    mc_callbacks cb;
    pthread_t thread;
    atomic_int stop;
    atomic_int restart;
    atomic_int paused;
    atomic_int loop;
    atomic_int finished;          // reached the end (or mark out) without looping
    atomic_int rate_milli;        // playback rate * 1000 (files)
    atomic_llong audio_extra_lead_us; // files: release audio this much earlier still (negative audio delay), 0..1 s
    atomic_llong seek_req_us;     // -1 = none
    atomic_llong mark_in_us;      // -1 = none
    atomic_llong mark_out_us;     // -1 = none
    atomic_llong position_us;     // current media position (files)
    atomic_llong duration_us;     // 0 = unknown / live
    atomic_int nominal_fps_milli; // stream's declared frame rate * 1000 (0 = unknown)
    atomic_int open_failed;       // files: the thread has ended: 1 = could not be opened, 2 = could not be read on
    atomic_llong pic_due_us;      // files: the next picture is ready and due then (file clock), 0 = none (watchdog, see mc_input_holds_picture)
    atomic_int preroll;           // files: the first picture waits for a few more (see gather_pictures): the sound does not start by itself
    atomic_int tail_only;         // files: every picture is out, the clip's last moment runs (watchdog)
    atomic_int sound_starts;      // files: cued on the last picture, none is left that could start the clock on Play: the sound does so at once
    atomic_int video_decode_mode; // 0 = pending, 1 = VideoToolbox, 2 = software
    atomic_llong io_deadline_us;   // 0 = none; written by the input thread only (#154: not by a List preload), read by both
    int is_file;
    pthread_mutex_t srt_lock;     // guards srt_live (stats are read from the UI)
    mc_srt *srt_live;
    session *file_live;           // srt_lock: the file session that plays (watchdog)
    int64_t srt_quiet_us;         // input thread: SRT connected and nothing received yet: say so then (0 = no)
    pthread_mutex_t next_lock;
    char *next_url;
    pthread_t preload_thread;
    int preload_running;
    session *preloaded;
    char *preloaded_url;          // next_lock: the file `preloaded` is (the queued one may have been taken back)
    // File audio is released on its own clock. Waiting for audio PTS on the demux/video thread made
    // high-bitrate MP4 packet interleaving stall picture delivery for 100–200 ms at a time.
    pthread_t audio_thread;
    pthread_mutex_t audio_lock;
    pthread_cond_t audio_cond;
    audio_chunk *audio_head, *audio_tail;
    int64_t audio_queue_frames;       // guarded by audio_lock
    int64_t audio_queue_peak_frames;  // guarded by audio_lock
    int64_t audio_released_us;        // guarded by audio_lock: file clock of the last chunk handed on
    uint64_t audio_late_chunks;       // guarded by audio_lock
    int64_t audio_max_lateness_us;    // guarded by audio_lock
    // "Play clock": monotonic time that stands still while paused. File audio deadlines use it so
    // queued audio survives a pause and resumes exactly where it stopped (guarded by audio_lock).
    int64_t pause_offset_us;
    int64_t paused_since_us;          // 0 = playing
    // Shared media clock (guarded by audio_lock), in play-clock time. The video presentation
    // thread sets it when it shows a frame after a start/seek/pause/rate change; audio follows it.
    // Two independent anchors drifted apart by the keyframe decode time after every seek.
    int clk_valid;
    int64_t clk_play_us, clk_pos_us;
    int clk_rate;
};

/* 3.0.2: the clock of file playback (picture, its sound, its pauses), and of nothing else. Program renders on the Mac's
   raw hardware clock; files were paced on CLOCK_MONOTONIC, which macOS keeps steering to network time. The two ran
   8 ppm apart (measured), so about every half hour a clip's pictures arrived right at the render tick for minutes and
   were doubled and skipped. Live inputs, network and timeouts stay on mc_now_us. */
static _Atomic int64_t g_tick_us, g_tick_ns;        /* latest Program tick (file clock, us) and its length (ns); 0 = none yet */
static _Atomic int64_t g_tick_base_us;              /* file clock when it was reported */
static _Atomic int g_clip_mode;                     /* QC: 0 = normal, 1 = no alignment (phase below kept), 2 = starts at that phase, then aligns */
static _Atomic int g_clip_phase_us, g_clip_drift_ppm;
static _Atomic int64_t g_clip_drift_t0;

static int64_t raw_now_us(void) {
#ifdef __APPLE__
    int64_t t = (int64_t)(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000);
#else
    int64_t t = mc_now_us();
#endif
    return t;
}

/* QC picture trace (mc_core.h): events go to a ring; a background thread writes those older than a second. */
typedef struct { int64_t t_ns, pts_us, a, b; int kind; } pic_event;
#define PIC_RING 65536
int mc_pic_trace_flag = 0;
static pic_event *g_pic;
static _Atomic uint64_t g_pic_n;
static pthread_once_t g_pic_once = PTHREAD_ONCE_INIT;

__attribute__((constructor)) static void pic_trace_init(void) {
    const char *p = getenv("HONGMIX_PIC_TRACE");
    mc_pic_trace_flag = p && *p;
}

static void *pic_trace_thread(void *arg) {
    FILE *f = (FILE *)arg;
    uint64_t done = 0, upto = 0;
#ifdef __APPLE__
    pthread_set_qos_class_self_np(QOS_CLASS_UTILITY, 0);
#endif
    fprintf(f, "kind,t_ns,pts_us,a,b\n");
    for (;;) {
        mc_sleep_us(1000000);
        uint64_t n = atomic_load(&g_pic_n);
        for (; done < upto; done++) {
            pic_event e = g_pic[done % PIC_RING];
            fprintf(f, "%d,%lld,%lld,%lld,%lld\n", e.kind, (long long)e.t_ns, (long long)e.pts_us, (long long)e.a, (long long)e.b);
        }
        fflush(f);
        upto = n;
    }
    return NULL;
}

static void pic_trace_open(void) {      /* first event: only the process that has pictures opens the file */
    FILE *f = fopen(getenv("HONGMIX_PIC_TRACE"), "w");
    pic_event *ring = f ? (pic_event *)calloc(PIC_RING, sizeof(pic_event)) : NULL;
    pthread_t t;
    if (ring) g_pic = ring;
    if (!ring || pthread_create(&t, NULL, pic_trace_thread, f) != 0) { mc_pic_trace_flag = 0; return; }
    pthread_detach(t);
}

void mc_pic_trace_write(int kind, int64_t pts_us, int64_t a, int64_t b) {
    int64_t now = raw_now_us() * 1000;
    pthread_once(&g_pic_once, pic_trace_open);
    if (!mc_pic_trace_flag) return;
    pic_event *e = &g_pic[atomic_fetch_add(&g_pic_n, 1) % PIC_RING];
    e->t_ns = now; e->pts_us = pts_us; e->a = a; e->b = b; e->kind = kind;
}

static int64_t file_now_us(void) {
    int64_t t = raw_now_us();
    int ppm = atomic_load_explicit(&g_clip_drift_ppm, memory_order_relaxed);
    return ppm ? t + (int64_t)((double)(t - atomic_load(&g_clip_drift_t0)) * ppm / 1e6) : t;
}

/* Render thread, every tick: when it was due (raw uptime, ns) and the frame length. */
void mc_input_note_program_tick(int64_t due_ns, int64_t frame_ns) {
    int64_t now = file_now_us();
    atomic_store(&g_tick_us, due_ns / 1000 + (now - raw_now_us()));     /* the two differ only in the QC drift test */
    atomic_store(&g_tick_base_us, now);
    atomic_store(&g_tick_ns, frame_ns);
    mc_pic_trace(6, 0, due_ns, frame_ns);
}

void mc_input_test_clip_clock(int mode, int phase_us, int drift_ppm) {
    atomic_store(&g_clip_mode, mode);
    atomic_store(&g_clip_phase_us, phase_us);
    atomic_store(&g_clip_drift_t0, raw_now_us());
    atomic_store(&g_clip_drift_ppm, drift_ppm);
}

/* How far (us) a file picture due at `t` is from where it is safest: half way between two Program ticks. `rate` as in
   rate_milli. Returns 0 with *ok = 0 when the file's rate is not a whole multiple or fraction of Program's (25 on 59.94:
   its pictures fall anywhere by nature) or no tick is known. */
static int64_t file_phase_error(int64_t t, int nominal_fps_milli, int rate, int64_t want_us, int *ok) {
    *ok = 0;
    int64_t tick = atomic_load(&g_tick_us), p_ns = atomic_load(&g_tick_ns);
    if (p_ns <= 0 || nominal_fps_milli <= 0 || file_now_us() - atomic_load(&g_tick_base_us) > 500000) return 0;
    double p = (double)p_ns / 1000, d = 1e9 / nominal_fps_milli * 1000 / rate;
    double q = d >= p ? d / p : p / d, k = (double)(int64_t)(q + 0.5);
    if (k < 1 || k > 8 || (q > k ? q - k : k - q) > k * 0.0002) return 0;
    double g = d >= p ? p : d, want = want_us >= 0 ? (double)want_us : g / 2;
    double e = (double)(t - tick) - want;
    e -= g * (double)(int64_t)(e / g);             /* into (-g/2, g/2] */
    if (e > g / 2) e -= g;
    if (e <= -g / 2) e += g;
    *ok = 1;
    return (int64_t)e;
}

static int64_t play_clock_locked(mc_input *in, int64_t now) {
    int64_t t = now - in->pause_offset_us;
    if (in->paused_since_us) t -= now - in->paused_since_us;
    return t;
}

static void invalidate_media_clock(mc_input *in) {
    pthread_mutex_lock(&in->audio_lock);
    in->clk_valid = 0;
    pthread_mutex_unlock(&in->audio_lock);
}

static void clear_audio_queue(mc_input *in) {
    pthread_mutex_lock(&in->audio_lock);
    audio_chunk *p = in->audio_head;
    in->audio_head = in->audio_tail = NULL;
    in->audio_queue_frames = 0;
    pthread_mutex_unlock(&in->audio_lock);
    while (p) { audio_chunk *n = p->next; free(p->samples); free(p); p = n; }
}

#define FILE_AUDIO_MAX_QUEUED_S 2
static int no_picture_waits(mc_input *in);
static void queue_file_audio(mc_input *in, const float *samples, int frames, int64_t pos_us) {
    if (frames <= 0 || atomic_load(&in->stop)) return;
    audio_chunk *c = (audio_chunk *)calloc(1, sizeof(*c));
    if (!c) return;
    c->samples = (float *)malloc((size_t)frames * 2 * sizeof(float));
    if (!c->samples) { free(c); return; }
    memcpy(c->samples, samples, (size_t)frames * 2 * sizeof(float));
    c->frames = frames; c->pos_us = pos_us;
    pthread_mutex_lock(&in->audio_lock);
    // 2.9.4: back-pressure. Only video throttled the demux, so a file whose video stops (cover art in an
    // MP3/M4A, a video track that ends early) decoded its audio at disk speed into this queue (~1.4 GB/h).
    // Wait while more than FILE_AUDIO_MAX_QUEUED_S is queued; a stop, seek or restart ends the wait.
    // Not while paused: a paused file reads only until its cue frame (the demux halts after it), and
    // waiting here could keep that first frame from ever arriving (black tile at launch).
    // At 4x it is 8 s: as long as before in time, so that the pictures are read as far ahead.
    // Slower than 0.99x the sound goes away slowly: when no picture is left meanwhile (a file with its sound far ahead of them), up to 8 s too.
    for (;;) {
        int rate = atomic_load(&in->rate_milli);
        int64_t most = (int64_t)MC_AUDIO_RATE * FILE_AUDIO_MAX_QUEUED_S * FFMAX(rate, 1000) / 1000;
        if (in->audio_queue_frames <= most) break;
        if (rate < 990 && in->audio_queue_frames <= 4 * most) {
            pthread_mutex_unlock(&in->audio_lock);
            int none = no_picture_waits(in);
            pthread_mutex_lock(&in->audio_lock);
            if (none) break;
        }
        if (!(!atomic_load(&in->paused) && !atomic_load(&in->stop) && !atomic_load(&in->restart) && atomic_load(&in->seek_req_us) < 0)) break;
        pthread_mutex_unlock(&in->audio_lock);
        mc_sleep_us(5000);
        pthread_mutex_lock(&in->audio_lock);
    }
    c->queued_play_us = play_clock_locked(in, file_now_us());
    if (in->audio_tail) in->audio_tail->next = c; else in->audio_head = c;
    in->audio_tail = c;
    in->audio_queue_frames += frames;
    if (in->audio_queue_frames > in->audio_queue_peak_frames)
        in->audio_queue_peak_frames = in->audio_queue_frames;
    pthread_cond_signal(&in->audio_cond);
    pthread_mutex_unlock(&in->audio_lock);
}

/* Sound is heard at the clip's own speed only (and within 1 %: 59.94 <-> 60). */
static int rate_audible(int rate_milli) { return rate_milli >= 990 && rate_milli <= 1010; }

static void *audio_release_thread(void *opaque) {
    mc_input *in = (mc_input *)opaque;
#ifdef __APPLE__
    // Presentation deadlines are tighter than decode throughput. Avoid App Nap/default worker QoS
    // delaying a ready audio chunk while the UI or a 4K VideoToolbox session is busy.
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
#endif
    int turn_rate = 0;                       // the speed was changed to this one, and the media clock still runs at the old one:
    int64_t turn_play_us = 0, turn_pos_us = 0;      // ... since then, at that place
    int unheard = 0;                         // another speed until now
    for (;;) {
        pthread_mutex_lock(&in->audio_lock);
        while (!in->audio_head && !atomic_load(&in->stop)) pthread_cond_wait(&in->audio_cond, &in->audio_lock);
        audio_chunk *c = in->audio_head;
        if (atomic_load(&in->stop)) { pthread_mutex_unlock(&in->audio_lock); break; }      // (mc_input_close frees what is left)
        if (in->paused_since_us) {
            // Paused: keep queued audio; the play clock is frozen so its deadlines stay valid.
            pthread_mutex_unlock(&in->audio_lock);
            mc_sleep_us(5000);
            continue;
        }
        int64_t released_us = play_clock_locked(in, file_now_us());
        int64_t presentation_us = released_us;
        int r = FFMAX(atomic_load(&in->rate_milli), 50);        // read once: clock and "silent" must judge by the same speed
        if (c->pos_us != AV_NOPTS_VALUE) {
            if (!in->clk_valid) {
                // Wait for the first presented video frame to start the clock. If video never
                // presents (broken stream), let audio start the clock itself after 0.5 s.
                if ((released_us - c->queued_play_us < 500000 && !atomic_load(&in->sound_starts)) || atomic_load(&in->preroll)) {
                    pthread_mutex_unlock(&in->audio_lock);
                    mc_sleep_us(2000);
                    continue;
                }
                in->clk_play_us = released_us + FILE_AUDIO_LEAD_US;
                in->clk_pos_us = c->pos_us;
                in->clk_rate = r;
                in->clk_valid = 1;
            }
            if (r == in->clk_rate || (rate_audible(r) && rate_audible(in->clk_rate))) turn_rate = 0;
            else {
                /* The next picture starts the clock at the new speed (pace). In a long still none comes: then it turns here, from the
                   moment of the change on. Until then nothing is judged by a clock of the wrong speed. */
                if (turn_rate != r) {
                    turn_rate = r;
                    turn_play_us = released_us;
                    turn_pos_us = in->clk_pos_us + (released_us - in->clk_play_us) * in->clk_rate / 1000;
                }
                if (released_us - turn_play_us < 50000) {
                    in->audio_released_us = file_now_us();
                    pthread_mutex_unlock(&in->audio_lock);
                    mc_sleep_us(2000);
                    continue;
                }
                in->clk_play_us = turn_play_us;
                in->clk_pos_us = turn_pos_us;
                in->clk_rate = r;
                turn_rate = 0;
            }
            presentation_us = in->clk_play_us + (c->pos_us - in->clk_pos_us) * 1000 / in->clk_rate;
        }
        // 2.8.10: a negative audio delay (sound earlier than picture) releases audio that much sooner;
        // the due time sent with it stays the true one, so the mixer lines it up sample-exactly.
        int64_t wait = presentation_us - FILE_AUDIO_LEAD_US - (int64_t)atomic_load(&in->audio_extra_lead_us) - released_us;
        /* At other speeds it is not heard, but it stays here until its time has passed: left out when it was decoded, seconds before
           its time, the sound was missing for up to 4 s after going back to normal speed. */
        int silent = !rate_audible(r);
        int64_t ends_us = presentation_us + (int64_t)c->frames * 1000000 / MC_AUDIO_RATE * 1000 / (in->clk_valid ? in->clk_rate : 1000);
        if (silent) {
            wait = c->pos_us == AV_NOPTS_VALUE ? 0 : ends_us - released_us;
            unheard = 1;
            in->audio_released_us = file_now_us();       // (for the watchdog: it goes on)
        }
        else if (unheard) {                               // normal speed again: begin with the block that is on now, not with one that is over
            if (ends_us <= released_us) silent = 1;
            else unheard = 0;
        }
        if (wait > 0) { pthread_mutex_unlock(&in->audio_lock); mc_sleep_us(wait > 10000 ? 10000 : wait); continue; }
        in->audio_head = c->next;
        if (!in->audio_head) in->audio_tail = NULL;
        in->audio_released_us = file_now_us();
        in->audio_queue_frames -= c->frames;
        if (in->audio_queue_frames < 0) in->audio_queue_frames = 0;
        // Measure missed media deadlines, not the intentional 100 ms early-release target.
        int64_t late_us = released_us - presentation_us;
        if (late_us > 0 && !silent) {
            in->audio_late_chunks++;
            if (late_us > in->audio_max_lateness_us) in->audio_max_lateness_us = late_us;
        }
        // 2.8.9 lip sync: when this chunk is due (read under the lock); unknown before the media clock runs
        int64_t due_in_us = (c->pos_us != AV_NOPTS_VALUE && in->clk_valid) ? presentation_us - released_us : INT64_MIN;
        pthread_mutex_unlock(&in->audio_lock);
        // Audio decoded before the frame the clock started on (e.g. while cued) is stale: playing
        // it would put sound behind picture for the rest of the clip.
        if (!silent && late_us <= FILE_AUDIO_DROP_LATE_US &&
            !atomic_load(&in->stop) && !atomic_load(&in->paused) &&
            // a seek or restart was asked for: this is sound of the old place, and the app has cleared its buffer already
            !atomic_load(&in->restart) && atomic_load(&in->seek_req_us) < 0 && in->cb.on_audio)
        {
            if (in->cb.on_audio_due) in->cb.on_audio_due(in->cb.user, due_in_us);
            in->cb.on_audio(in->cb.user, c->samples, c->frames);
        }
        free(c->samples); free(c);
    }
    return NULL;
}

static void srt_quiet(mc_input *in);
static int interrupt_cb(void *opaque) {
    mc_input *in = (mc_input *)opaque;
    if (atomic_load(&in->stop)) return 1;
    long long deadline = atomic_load(&in->io_deadline_us);
    if (deadline && mc_now_us() > deadline) return 1;
    if (in->srt_quiet_us && mc_now_us() > in->srt_quiet_us) srt_quiet(in);
    return 0;
}

static void status(mc_input *in, int state, const char *fmt, ...) {
    if (!in->cb.on_status) return;
    char buf[512];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    in->cb.on_status(in->cb.user, state, buf);
}

/* SRT is connected but the sender sends nothing: "analyzing" stood there for ever. The connection is kept. */
static void srt_quiet(mc_input *in) {
    in->srt_quiet_us = 0;
    status(in, MC_STATE_CONNECTING, "SRT 연결됨 — 아직 영상이 오지 않습니다 (보내는 쪽을 확인하세요)");
}


static enum AVPixelFormat get_hw_format(AVCodecContext *ctx, const enum AVPixelFormat *fmts) {
    (void)ctx;
    for (const enum AVPixelFormat *p = fmts; *p != AV_PIX_FMT_NONE; p++) {
        if (*p == AV_PIX_FMT_VIDEOTOOLBOX) return *p;
    }
    // fall back to the first software format
    for (const enum AVPixelFormat *p = fmts; *p != AV_PIX_FMT_NONE; p++) {
        const AVPixFmtDescriptor *d = av_pix_fmt_desc_get(*p);
        if (d && !(d->flags & AV_PIX_FMT_FLAG_HWACCEL)) return *p;
    }
    return fmts[0];
}

static int detect_is_file(const char *url) {
    if (strncmp(url, "file:", 5) == 0) return 1;
    return strstr(url, "://") == NULL;
}

struct session {
    AVFormatContext *fmt;
    AVCodecContext *vdec, *adec;
    int vidx, aidx;
    AVBufferRef *hw_device;
    struct SwsContext *sws;
    int sws_w, sws_h, sws_fmt, sws_cs, sws_range;
    uint8_t *bgra;
    int bgra_size;
#ifdef __APPLE__
    // Software-decoded YUV is repacked into NV12 IOSurfaces and converted to RGB on the GPU,
    // instead of a full-frame CPU sws_scale to BGRA (≈12 ms/frame for 1080p 4:2:2 10-bit).
    CVPixelBufferPoolRef nv12_pool;
    int nv12_w, nv12_h, nv12_full;
    CVPixelBufferPoolRef bgra_pool;      // 3.0.2: pictures made ready before they are due (ready_picture)
    int bgra_w, bgra_h;
    VTPixelTransferSessionRef transfer;
    VTPixelRotationSessionRef rotation;  // the file's own rotation (upright)
    CVPixelBufferPoolRef shape_pool[2];  // 0 = square pixels, 1 = turned
    int shape_w[2], shape_h[2];
    OSType shape_fmt[2];
#endif
    int turn;                     // quarter turns clockwise the file asks for (0-3)
    int flip_h, flip_v;           // ... and mirrored after that
    int square_w;                 // width of the stored picture with square pixels, 0 = it has them
    int hdr;
    int ts_jumps;                 // time stamps may jump (transport streams, everything live): a long gap is a jump, not a still picture
    SwrContext *swr;
    int swr_rate, swr_fmt;
    int swr_rate_milli;           // playback rate the resampler was built for (rate conform)
    AVChannelLayout swr_layout;
    float *abuf;
    int abuf_frames;
    AVFrame *frame, *swframe;
    AVPacket *pkt;
    mc_srt *srt;                  // direct libsrt transport (srt:// URLs)
    AVIOContext *srt_pb;
    // pacing
    int64_t base_wall_us;
    int aligning;            // files: moving back half way between two Program ticks (pace)
    int64_t base_pts_us;
    // Audio packets are decoded by the demux thread while video is presented on a separate
    // thread. Keep an independent audio clock so audio timing cannot race the video clock.
    int64_t audio_base_wall_us;
    int64_t audio_base_pts_us;
    int audio_cur_rate_milli;
    int64_t last_pts_us;
    int64_t start_us;        // container start time
    int64_t skip_until_us;   // drop frames before this position after a seek
    // Gapless looping: pacing, the media clock and the audio/video queues run on a timeline that keeps
    // counting across loop wraps (timeline = file position + loop_off_us). Before, every wrap threw the
    // decoded tail away, waited for the queues to drain and restarted the clock from the first new
    // frame, so audio had a hole of one frame + seek + keyframe decode (~45 ms) at every loop point.
    int64_t loop_off_us;
    int64_t vend_us, aend_us;    // timeline end of the video / audio decoded in this pass (0 = none)
    int64_t back_us, back0_us, dts_us[2];  // files whose time stamps start again on the way (stamps_go_on): added to them, and before the last jump; last one of picture / sound
    int64_t alast_us;            // timeline end of the last sound queued: before aend_us where the time stamps jumped back
    int cur_rate_milli;
    int64_t slack_min_us;        // live pacing: smallest "early" margin seen in the current window
    int64_t slack_t0_us;
    int64_t shown_us;            // video_lock: files: timeline position of the last picture shown (NOPTS = none since the seek) ...
    unsigned shown_gen;          // ... and its generation: one that was on its way out during a seek does not count after it
    unsigned pacing_gen;         // video thread: generation of the picture it waits with
    atomic_int long_still;       // video thread: the wait is for a picture that stands long
    int64_t drain_us;            // live pacing: latency still to remove, spread over many frames
    int edge_ok, edge_n;         // SRT: caught up with the sender since it connected (srt_catching_up); pictures seen until then
    int64_t edge_t0_us, edge_snd_us, edge_pts_us[32], edge_wall_us[32];
    int drain_backlog;           // the drain was asked for by the SRT receive backlog (not cancelled by a late frame)
    int64_t prev_live_pts_us;
    int64_t live_t0_us;          // when live pacing (re)started
    int64_t late_since_us, late_min_us;   // catch_up: late by more than a picture since then, by at least this much
    int need_frame;          // show one frame after a seek even while paused
    int seek_end;            // the seek went to the end of the file or past it
    AVFrame *held;           // files: the last picture before the seek target; it stands there when the next one comes later
    atomic_int held_ok, held_shown;
    int64_t snd_end_us, quiet_from_us, quiet_to_us;     // files (audio_lock): where the sound read so far ends, its last hole of more than 5 s
    int64_t pacing_off_us;   // video thread: loop_off_us of the picture being paced
    int nominal_fps_milli;
    AVPacket **pre_pkts;
    int pre_count, pre_cap, pre_index;
    // File decoding must never sleep on presentation timestamps. The demux/decode thread fills
    // this bounded queue while a dedicated presentation thread releases frames on the media clock.
    // That lets interleaved audio packets continue to be decoded ahead instead of starving the
    // CoreAudio mixer every time the next video frame is early.
    pthread_t video_thread;
    pthread_mutex_t video_lock;
    pthread_mutex_t deliver_lock;  // deliver_video: the video thread and the paused decode thread share sws/bgra/pool
    pthread_cond_t video_cond;
    video_chunk *video_head, *video_tail;
    int video_count;
    int video_busy;               // video_lock: the video thread holds a picture that is not out yet
    int video_thread_running;
    int video_stop;
    atomic_uint video_generation;
    // Files: demux → compressed packet queue → dedicated video decode thread → frame queue.
    // The demuxer never waits on decoded-frame backpressure, so interleaved audio keeps flowing.
    pthread_t vdec_thread;
    int vdec_running;
    atomic_int vdec_stop;
    atomic_int vflush;            // seek in progress: decode thread discards its output
    pthread_mutex_t vdec_lock;    // held by the decode thread while it uses s->vdec
    pthread_mutex_t vpq_lock;
    pthread_cond_t vpq_cond;
    vpkt *vpq_head, *vpq_tail;
    int vpq_count;
    int vpq_busy;                 // decode thread is working on a popped packet
    int64_t vpq_bytes, vpq_dur_us;
    atomic_int no_more;           // the file has been read and decoded to its end
    int vpq_dry;                  // vpq_lock: packets in a row that gave no picture
    int vout;                     // decode thread: pictures the decoder gave
    struct loop_ahead *ahead;     // loop from a Mark In: the decoder for the next round, on its way there (demux thread)
    int64_t ahead_not_us;         // ... not needed for this Mark In: a keyframe is there
    int64_t ahead_key_pts;        // ... this one (AV_NOPTS_VALUE = not known)
    int64_t fed_pts;              // as fed_dts, for a file whose packets have no DTS after a seek (MKV): up to the one with this PTS
    int64_t fed_max;              // ... the latest PTS it has been given
    int fed_key;                  // ... that one, a keyframe, has not been given to it
    int64_t ts_sp, ts_key, ts_from;       // .ts: what ts_seek found for this Mark In (ts_sp = AV_NOPTS_VALUE: nothing looked for)
    AVFrame *ready[16];            // vdec_lock: pictures it has decoded already, before what s->vdec gives
    int ready_n;
    int64_t fed_dts;              // demux thread: packets up to here have been given to it, AV_NOPTS_VALUE = none
    atomic_int on_hw;             // files: the decoder has chosen: 1 = the Mac's video hardware, 2 = software, 0 = not yet
    int slice_file;               // files: 1 = opened without frame threads for the Mac's video hardware, not decided yet; 2 = it decodes them; -1 = it refused
    int has_still;                // files (read_steps): a picture stands longer than 1 s in it
    int true_stills;              // ... and the time stamps mean it: no gap in them is a recording that broke off
    int slice_only;               // live: opened for the Mac's video hardware, without frame threads
    int sw_reopen;                // live: software decoding on one core is too slow: open again at the next keyframe
    int64_t dec_us, dec_t0_us;    // live: time spent decoding since dec_t0_us
    AVFrame *vframe;              // decode-thread frame (s->frame belongs to the demux thread)
};

static void vpq_clear_locked(session *s) {
    vpkt *p = s->vpq_head;
    s->vpq_head = s->vpq_tail = NULL;
    s->vpq_count = 0;
    s->vpq_bytes = s->vpq_dur_us = 0;
    while (p) { vpkt *n = p->next; av_packet_free(&p->pkt); free(p); p = n; }
    pthread_cond_broadcast(&s->vpq_cond);
}

static void session_sync_init(session *s) {
    pthread_mutex_init(&s->video_lock, NULL);
    pthread_mutex_init(&s->deliver_lock, NULL);
    pthread_cond_init(&s->video_cond, NULL);
    pthread_mutex_init(&s->vdec_lock, NULL);
    pthread_mutex_init(&s->vpq_lock, NULL);
    pthread_cond_init(&s->vpq_cond, NULL);
}

static void session_sync_destroy(session *s) {
    pthread_mutex_destroy(&s->video_lock);
    pthread_mutex_destroy(&s->deliver_lock);
    pthread_cond_destroy(&s->video_cond);
    pthread_mutex_destroy(&s->vdec_lock);
    pthread_mutex_destroy(&s->vpq_lock);
    pthread_cond_destroy(&s->vpq_cond);
}

static void clear_video_queue_locked(session *s) {
    video_chunk *p = s->video_head;
    s->video_head = s->video_tail = NULL;
    s->video_count = 0;
    while (p) {
        video_chunk *n = p->next;
        av_frame_free(&p->frame);
        free(p);
        p = n;
    }
    pthread_cond_broadcast(&s->video_cond);
}

static void clear_video_queue(session *s) {
    pthread_mutex_lock(&s->video_lock);
    clear_video_queue_locked(s);
    pthread_mutex_unlock(&s->video_lock);
}

static void ahead_free(session *s);
static void session_close(session *s) {
    ahead_free(s);
    while (s->ready_n > 0) av_frame_free(&s->ready[--s->ready_n]);
    if (s->vdec) avcodec_free_context(&s->vdec);
    if (s->adec) avcodec_free_context(&s->adec);
    if (s->fmt) avformat_close_input(&s->fmt);
    if (s->srt_pb) {
        av_freep(&s->srt_pb->buffer);
        avio_context_free(&s->srt_pb);
    }
    if (s->hw_device) av_buffer_unref(&s->hw_device);
    if (s->sws) sws_freeContext(s->sws);
#ifdef __APPLE__
    if (s->nv12_pool) { CVPixelBufferPoolRelease(s->nv12_pool); s->nv12_pool = NULL; }
    if (s->bgra_pool) { CVPixelBufferPoolRelease(s->bgra_pool); s->bgra_pool = NULL; }
    for (int k = 0; k < 2; k++) if (s->shape_pool[k]) { CVPixelBufferPoolRelease(s->shape_pool[k]); s->shape_pool[k] = NULL; }
    if (s->rotation) { VTPixelRotationSessionInvalidate(s->rotation); CFRelease(s->rotation); s->rotation = NULL; }
    if (s->transfer) { VTPixelTransferSessionInvalidate(s->transfer); CFRelease(s->transfer); s->transfer = NULL; }
#endif
    if (s->swr) swr_free(&s->swr);
    av_channel_layout_uninit(&s->swr_layout);
    av_frame_free(&s->frame);
    av_frame_free(&s->vframe);
    av_frame_free(&s->swframe);
    av_frame_free(&s->held);
    av_packet_free(&s->pkt);
    for (int i = 0; i < s->pre_count; i++) av_packet_free(&s->pre_pkts[i]);
    free(s->pre_pkts);
    free(s->bgra);
    free(s->abuf);
    clear_video_queue(s);
    pthread_mutex_lock(&s->vpq_lock);
    vpq_clear_locked(s);
    pthread_mutex_unlock(&s->vpq_lock);
    session_sync_destroy(s);
    memset(s, 0, sizeof(*s));
    s->ts_sp = s->fed_dts = s->fed_pts = s->ahead_not_us = s->ahead_key_pts = s->dts_us[0] = s->dts_us[1] = AV_NOPTS_VALUE;
}

/* Close a session and its SRT transport (hidden from the stats reader first). */
static void session_end(mc_input *in, session *s) {
    pthread_mutex_lock(&in->srt_lock);
    in->srt_live = NULL;
    if (in->file_live == s) in->file_live = NULL;
    pthread_mutex_unlock(&in->srt_lock);
    mc_srt *srt = s->srt;
    session_close(s);
    mc_srt_close(srt);
}

/* More pixels a second than 1080p60. */
#ifndef BIG_CLIP
#define BIG_CLIP (1920.0 * 1088 * 60.5)
#endif
static int big_clip(const AVStream *st) {
    double fps = st->r_frame_rate.num > 0 && st->r_frame_rate.den > 0 ? av_q2d(st->r_frame_rate) : 0;
    if (fps <= 0 || fps > 120.5) {        // (no rate, only the steps of the time stamps: 600, 90000. Of a changing rate the mean says little: at least 30)
        fps = st->avg_frame_rate.num > 0 && st->avg_frame_rate.den > 0 ? av_q2d(st->avg_frame_rate) : 0;
        fps = fps < 30 ? 30 : fps > 120 ? 120 : fps;
    }
    return (double)st->codecpar->width * st->codecpar->height * fps > BIG_CLIP;
}

/* What the index of an MP4/MOV says about pictures that stand (it is all there when the file is open; Matroska's has key pictures only,
   a fragmented file's is not complete). Two kinds of file mean their gaps, however long and with or without sound:
   - slides: most steps from one picture to the next are longer than 1.5 s. A recording that broke off has many short ones and a few gaps;
   - what Apple's own writer recorded (screen recordings: no picture while nothing moves, perhaps no sound either). It names its tracks
     "Core Media ...". A copy made by ffmpeg keeps that name, but says so ("Lavf"): there a gap may be anything. So it may in the app's own
     optimized copies, which are ProRes: they play as their original does. */
static void read_steps(session *s, AVStream *vs) {
    if (!s->fmt->iformat || !strstr(s->fmt->iformat->name, "mp4")) return;
    const AVDictionaryEntry *by = av_dict_get(vs->metadata, "handler_name", NULL, 0), *made = av_dict_get(s->fmt->metadata, "encoder", NULL, 0);
    if ((vs->codecpar->codec_id == AV_CODEC_ID_H264 || vs->codecpar->codec_id == AV_CODEC_ID_HEVC) &&
        by && strstr(by->value, "Core Media") && !(made && strstr(made->value, "Lavf"))) s->true_stills = 1;
    int n = vs->nb_frames > 0 ? avformat_index_get_entries_count(vs) : 0, slow = 0;
    int64_t second = av_rescale_q(1000000, (AVRational){1, 1000000}, vs->time_base), was = 0;
    for (int i = 0; i < n; i++) {
        const AVIndexEntry *e = avformat_index_get_entry(vs, i);
        if (!e) return;
        if (i && e->timestamp - was > second) s->has_still = 1;
        if (i && e->timestamp - was > second * 3 / 2) slow++;
        was = e->timestamp;
    }
    if (slow * 2 > n - 1 && slow > 0) s->true_stills = 1;
}

static AVCodecContext *open_decoder(mc_input *in, session *s, AVStream *st, int video, int live_software) {
    const AVCodec *codec = avcodec_find_decoder(st->codecpar->codec_id);
    if (!codec) return NULL;
    AVCodecContext *ctx = avcodec_alloc_context3(codec);
    if (!ctx) return NULL;
    if (avcodec_parameters_to_context(ctx, st->codecpar) < 0) {
        avcodec_free_context(&ctx);
        return NULL;
    }
    ctx->pkt_timebase = st->time_base;
    if (video) {
        ctx->thread_count = 0;  // auto
        /* 3.0.2: live pictures decoded by the Mac's video hardware need no frame threads: with them the decoder hands each picture out
           only after one more per thread has come in (10 pictures here), so the picture ran behind its sound. Files read ahead. */
        if (live_software) {
            /* the hardware refused it and one core is too slow (O37). Every frame thread holds back one picture: 100 ms of them at most */
            int n = 1 + (s->nominal_fps_milli > 0 ? s->nominal_fps_milli : 30000) / 10000;
            ctx->thread_count = n < 2 ? 2 : n > 7 ? 7 : n;
        } else if (!in->is_file && in->cfg.hwaccel && (st->codecpar->codec_id == AV_CODEC_ID_H264 || st->codecpar->codec_id == AV_CODEC_ID_HEVC))
            { ctx->thread_type = FF_THREAD_SLICE; s->slice_only = 1; }
        if (in->is_file) {
            /* Files with stills: every frame thread holds back one picture until one more has come. With 1 picture in 6 s the first one
               came after 8-28 s, and before a long still the last ten never showed. Slices do not hold back. Where the pictures can
               come in fast bursts (variable rate) only if the Mac's video hardware decodes them. */
            double avg = st->avg_frame_rate.num > 0 && st->avg_frame_rate.den > 0 ? av_q2d(st->avg_frame_rate) : 0;
            double rr = st->r_frame_rate.num > 0 && st->r_frame_rate.den > 0 ? av_q2d(st->r_frame_rate) : 0;
            int hw = in->cfg.hwaccel && (st->codecpar->codec_id == AV_CODEC_ID_H264 || st->codecpar->codec_id == AV_CODEC_ID_HEVC) &&
                     (st->codecpar->format == AV_PIX_FMT_YUV420P || st->codecpar->format == AV_PIX_FMT_YUVJ420P);
            if (avg > 0 && avg < 5) ctx->thread_type = FF_THREAD_SLICE;
            /* The mean says nothing about one still among many pictures, and a Matroska file may state an even rate it does not have. Not for
               clips above 1080p60: they need the reserve, and if the hardware refuses them, the threads (decode_packet). */
            else if (avg > 0 && hw && s->slice_file >= 0 &&
                     (avg * 2 < rr || (!big_clip(st) && (s->has_still || (s->fmt && s->fmt->iformat && strstr(s->fmt->iformat->name, "matroska")))))) { ctx->thread_type = FF_THREAD_SLICE; s->slice_file = 1; }
        }
        if (in->cfg.hwaccel && !live_software) {
            if (s->hw_device || av_hwdevice_ctx_create(&s->hw_device, AV_HWDEVICE_TYPE_VIDEOTOOLBOX, NULL, NULL, 0) == 0) {
                ctx->hw_device_ctx = av_buffer_ref(s->hw_device);
                ctx->get_format = get_hw_format;
            }
        }
    }
    if (avcodec_open2(ctx, codec, NULL) < 0) {
        avcodec_free_context(&ctx);
        return NULL;
    }
    return ctx;
}

/* How the file wants its stored picture shown: phones store portrait video lying down with a rotation beside it, and
   anamorphic files (DV, HDV 1440x1080) have pixels that are not square. Only the width is scaled, so fields stay fields. */
static void read_shape(session *s, AVStream *vs) {
    const AVPacketSideData *sd = av_packet_side_data_get(vs->codecpar->coded_side_data, vs->codecpar->nb_coded_side_data, AV_PKT_DATA_DISPLAYMATRIX);
    if (sd && sd->size >= 9 * sizeof(int32_t)) {
        int32_t m[9];
        memcpy(m, sd->data, sizeof(m));
        double a = -av_display_rotation_get(m);        /* clockwise, as in the ffmpeg tool */
        if (!isnan(a)) {
            int q = ((int)lround(a / 90) % 4 + 4) % 4;
            if (fabs(a - 90 * lround(a / 90)) < 1) {
                s->turn = q;
                if (q == 1) s->flip_v = m[3] > 0 ? 1 : 0;
                else if (q == 3) s->flip_v = m[3] < 0 ? 1 : 0;
                else if (q == 2) { s->turn = 0; s->flip_h = m[0] < 0; s->flip_v = m[4] < 0; }
                else s->flip_v = m[4] < 0;
                if (q == 1 && s->flip_v) s->turn = 3;  /* mirrored: the other way round, then upside down */
                else if (q == 3 && s->flip_v) s->turn = 1;
            }
        }
    }
    AVRational sar = av_guess_sample_aspect_ratio(s->fmt, vs, NULL);
    double k = sar.num > 0 && sar.den > 0 ? av_q2d(sar) : 1;
    if (k > 0.25 && k < 4 && fabs(k - 1) > 0.01) {
        int w = (int)lround(vs->codecpar->width * k / 2) * 2;
        if (w >= 2 && w <= 8192) s->square_w = w;
    }
}

static int64_t frame_pts_us(AVFrame *f, AVRational tb);
static int session_open(mc_input *in, session *s, const char *url, int publish) {
    memset(s, 0, sizeof(*s));
    s->ts_sp = s->fed_dts = s->fed_pts = s->ahead_not_us = s->ahead_key_pts = s->dts_us[0] = s->dts_us[1] = AV_NOPTS_VALUE;
    session_sync_init(s);
    atomic_init(&s->video_generation, 1);
    s->vidx = s->aidx = -1;
    s->fmt = avformat_alloc_context();
    if (!s->fmt) return AVERROR(ENOMEM);
    s->fmt->interrupt_callback.callback = interrupt_cb;
    s->fmt->interrupt_callback.opaque = in;

    AVDictionary *opts = NULL;
    if (!in->is_file) {
        if (in->cfg.low_latency) {
            // 1 s of the stream at most (analyzeduration); the size only has to be larger than that. With 1 MB a 48 Mb/s
            // SRT stream was looked at for 0.17 s: no sound in there yet, and it stayed without sound until the next connection.
            av_dict_set(&opts, "probesize", "16000000", 0);
            av_dict_set(&opts, "analyzeduration", "1000000", 0);
        }
    }
    // RTMP server mode: "rtmp://0.0.0.0:1935/live/key?listen=1" -> option listen=1 on the bare URL
    char *open_url = strdup(url);
    // RTSP transport: "rtsp://…#tcp" or "rtsp://…#udp"
    if (open_url && strncmp(open_url, "rtsp", 4) == 0) {
        char *hash = strrchr(open_url, '#');
        if (hash && (strcmp(hash, "#tcp") == 0 || strcmp(hash, "#udp") == 0)) {
            av_dict_set(&opts, "rtsp_transport", hash + 1, 0);
            *hash = 0;
        }
    }
    // Transport stream over UDP: generous FIFO so bursts don't drop
    if (open_url && strncmp(open_url, "udp://", 6) == 0) {
        av_dict_set(&opts, "overrun_nonfatal", "1", 0);
        av_dict_set(&opts, "fifo_size", "1000000", 0);
    }
    if (open_url && strncmp(open_url, "rtmp", 4) == 0) {
        char *q = strstr(open_url, "?listen=1");
        if (!q) q = strstr(open_url, "&listen=1");
        if (q) {
            memmove(q, q + 9, strlen(q + 9) + 1);
            av_dict_set(&opts, "listen", "1", 0);
            av_dict_set(&opts, "timeout", "-1", 0);
        } else {
            av_dict_set(&opts, "rw_timeout", "10000000", 0);
        }
    }
    if (publish) atomic_store(&in->io_deadline_us, 0);  // allow listeners to wait indefinitely
    // 2.9.4: a client-side pull (RTSP, HTTP/HLS, TCP pull) that accepts the connection but never answers
    // hung in avformat_open_input for ever, so the reconnect loop never ran. Give it 15 s like RTMP.
    if (!in->is_file && open_url &&
        (strncmp(open_url, "rtsp", 4) == 0 || strncmp(open_url, "http://", 7) == 0 ||
         strncmp(open_url, "https://", 8) == 0 ||
         (strncmp(open_url, "tcp://", 6) == 0 && !strstr(open_url, "listen=1"))))
        if (publish) atomic_store(&in->io_deadline_us, mc_now_us() + 15000000);
    const AVInputFormat *forced = NULL;
    if (open_url && strncmp(open_url, "srt://", 6) == 0 && mc_srt_supported()) {
        // direct libsrt: same behaviour as FFmpeg's srt:// plus live link statistics
        char err[256] = {0};
        if (strstr(open_url, "mode=listener") || strstr(open_url, "listen=1"))
            if (publish) status(in, MC_STATE_CONNECTING, "SRT 접속 대기 중…");
        mc_srt *srt = mc_srt_open(open_url, 0, interrupt_cb, in, err, sizeof(err));
        if (!srt) {
            if (publish) status(in, MC_STATE_ERROR, "%s", err);
            free(open_url);
            av_dict_free(&opts);
            return AVERROR(EIO);
        }
        uint8_t *iobuf = (uint8_t *)av_malloc(65536);
        s->srt_pb = avio_alloc_context(iobuf, 65536, 0, srt, (int (*)(void *, uint8_t *, int))mc_srt_read, NULL, NULL);
        s->srt = srt;
        s->fmt->pb = s->srt_pb;
        s->fmt->flags |= AVFMT_FLAG_CUSTOM_IO;
        forced = av_find_input_format("mpegts");
        pthread_mutex_lock(&in->srt_lock);
        in->srt_live = srt;
        pthread_mutex_unlock(&in->srt_lock);
        if (publish) {
            status(in, MC_STATE_CONNECTING, "SRT 연결됨 — 스트림 분석 중");
            in->srt_quiet_us = mc_now_us() + 10000000;
        }
    }
    int ret = avformat_open_input(&s->fmt, forced ? NULL : (open_url ? open_url : url), forced, &opts);
    if (publish) in->srt_quiet_us = 0;
    free(open_url);
    av_dict_free(&opts);
    if (ret < 0) {
        s->fmt = NULL;  // freed by avformat_open_input on failure
        return ret;
    }
    if (publish) atomic_store(&in->io_deadline_us, mc_now_us() + 10000000);
    ret = avformat_find_stream_info(s->fmt, NULL);
    if (ret < 0) return ret;

    s->vidx = av_find_best_stream(s->fmt, AVMEDIA_TYPE_VIDEO, -1, -1, NULL, 0);
    // Cover art (MP3/M4A attached picture) is a one-packet "video" stream. Treating it as video leaves
    // the demux unpaced once that single picture is out, so prefer a real video stream; with none, the
    // file is audio-only and the audio back-pressure paces it.
    if (s->vidx >= 0 && (s->fmt->streams[s->vidx]->disposition & AV_DISPOSITION_ATTACHED_PIC)) {
        s->vidx = -1;
        for (unsigned i = 0; i < s->fmt->nb_streams; i++) {
            AVStream *st = s->fmt->streams[i];
            if (st->codecpar->codec_type == AVMEDIA_TYPE_VIDEO && !(st->disposition & AV_DISPOSITION_ATTACHED_PIC)) {
                s->vidx = (int)i;
                break;
            }
        }
    }
    s->aidx = av_find_best_stream(s->fmt, AVMEDIA_TYPE_AUDIO, -1, s->vidx, NULL, 0);
    if (s->vidx >= 0) {
        if (in->is_file) read_steps(s, s->fmt->streams[s->vidx]);
        s->vdec = open_decoder(in, s, s->fmt->streams[s->vidx], 1, 0);
        if (!s->vdec) s->vidx = -1;
    }
    if (s->aidx >= 0) {
        s->adec = open_decoder(in, s, s->fmt->streams[s->aidx], 0, 0);
        if (!s->adec) s->aidx = -1;
    }
    if (publish && in->cb.on_audio_presence)
        in->cb.on_audio_presence(in->cb.user, s->aidx >= 0 ? 1 : 0);
    if (s->vidx < 0 && s->aidx < 0) return AVERROR_STREAM_NOT_FOUND;
    for (unsigned i = 0; i < s->fmt->nb_streams; i++) {
        if ((int)i != s->vidx && (int)i != s->aidx) s->fmt->streams[i]->discard = AVDISCARD_ALL;
    }
    s->frame = av_frame_alloc();
    s->vframe = av_frame_alloc();
    s->swframe = av_frame_alloc();
    s->pkt = av_packet_alloc();
    s->base_wall_us = 0;
    s->base_pts_us = AV_NOPTS_VALUE;
    s->shown_us = AV_NOPTS_VALUE;
    s->ts_jumps = !in->is_file || (s->fmt->iformat && (s->fmt->iformat->flags & AVFMT_TS_DISCONT));
    s->audio_base_wall_us = 0;
    s->audio_base_pts_us = AV_NOPTS_VALUE;
    s->audio_cur_rate_milli = 1000;
    s->start_us = s->fmt->start_time != AV_NOPTS_VALUE ? s->fmt->start_time : 0;
    s->skip_until_us = 0;
    // A cued file still needs one decoded picture for the preview monitor.
    s->need_frame = in->is_file ? 1 : 0;
    s->cur_rate_milli = 1000;
    if (s->vidx >= 0) {
        AVStream *vs = s->fmt->streams[s->vidx];
        // Declared rate for the format label. Phone videos are variable-rate (avg e.g. 31.58), so snap to
        // the broadcast rate they were shot at: avg if standard, else r_frame_rate, else nearest standard.
        static const double std_rates[] = {23.976, 24, 25, 29.97, 30, 48, 50, 59.94, 60, 100, 119.88, 120};
        double avg = vs->avg_frame_rate.num > 0 && vs->avg_frame_rate.den > 0 ? av_q2d(vs->avg_frame_rate) : 0;
        double rr = vs->r_frame_rate.num > 0 && vs->r_frame_rate.den > 0 ? av_q2d(vs->r_frame_rate) : 0;
        double f = avg > 0 ? avg : rr, best = 0, bestd = 1e9;
        for (unsigned k = 0; k < sizeof(std_rates) / sizeof(std_rates[0]); k++) {
            double d = fabs(std_rates[k] - f) / std_rates[k];
            if (d < bestd) { bestd = d; best = std_rates[k]; }
        }
        if (bestd > 0.005) {
            int rr_std = 0;
            for (unsigned k = 0; k < sizeof(std_rates) / sizeof(std_rates[0]); k++)
                if (rr > 0 && fabs(std_rates[k] - rr) / std_rates[k] < 0.005) rr_std = 1;
            if (rr_std && avg > 0 && fabs(rr - avg) / rr < 0.15) f = rr;
            else if (bestd < 0.08) f = best;
        }
        s->nominal_fps_milli = (f >= 1 && f <= 240) ? (int)(f * 1000 + 0.5) : 0;
        if (publish) atomic_store(&in->nominal_fps_milli, s->nominal_fps_milli);
        s->hdr = vs->codecpar->color_trc == AVCOL_TRC_SMPTE2084 || vs->codecpar->color_trc == AVCOL_TRC_ARIB_STD_B67;
        if (in->is_file && in->cfg.upright) read_shape(s, vs);
    }
    if (publish) atomic_store(&in->duration_us, (in->is_file && s->fmt->duration > 0) ? (long long)s->fmt->duration : 0);
    return 0;
}

typedef struct { mc_input *in; char *url; } preload_job;

static void *preload_next(void *opaque) {
    preload_job *job = (preload_job *)opaque;
    session *s = (session *)calloc(1, sizeof(*s));
    int ok = s && session_open(job->in, s, job->url, 0) == 0;
    // Read ahead packets without decoding. Keeping their original interleaving preserves A/V sync,
    // while removing demux/index I/O from the on-air hand-off.
    int64_t audio_us = 0, bytes = 0;      // no sound in the file: 4096 packets of ProRes were gigabytes
    // Cache two seconds of interleaved packets. This does not touch the original file and makes
    // high-bitrate 4K -> 1080p and 44.1 -> 48 kHz list transitions independent of storage latency.
    while (ok && audio_us < 2000000 && s->pre_count < 4096 && bytes < 268435456) {
        AVPacket *p = av_packet_alloc();
        if (!p || av_read_frame(s->fmt, p) < 0) { av_packet_free(&p); break; }
        if (s->pre_count == s->pre_cap) {
            int nc = s->pre_cap ? s->pre_cap * 2 : 64;
            AVPacket **np = (AVPacket **)realloc(s->pre_pkts, (size_t)nc * sizeof(*np));
            if (!np) { av_packet_free(&p); ok = 0; break; }
            s->pre_pkts = np; s->pre_cap = nc;
        }
        s->pre_pkts[s->pre_count++] = p;
        bytes += p->size;
        if (p->stream_index == s->aidx) {
            AVRational tb = s->fmt->streams[s->aidx]->time_base;
            audio_us += p->duration > 0 ? av_rescale_q(p->duration, tb, (AVRational){1, 1000000}) : 20000;
        }
    }
    pthread_mutex_lock(&job->in->next_lock);
    if (ok && job->in->next_url && strcmp(job->in->next_url, job->url) == 0 && !atomic_load(&job->in->stop)) {
        if (job->in->preloaded) { session_end(job->in, job->in->preloaded); free(job->in->preloaded); }
        job->in->preloaded = s;
        free(job->in->preloaded_url);
        job->in->preloaded_url = strdup(job->url);
        s = NULL;
    }
    pthread_mutex_unlock(&job->in->next_lock);
    // finish with `in` before clearing the flag: mc_input_close frees `in` as soon as it reads 0
    if (s) { session_end(job->in, s); free(s); }
    pthread_mutex_lock(&job->in->next_lock);
    job->in->preload_running = 0;
    pthread_mutex_unlock(&job->in->next_lock);
    free(job->url);
    free(job);
    return NULL;
}

static int64_t frame_pts_us(AVFrame *f, AVRational tb) {
    int64_t pts = f->best_effort_timestamp;
    if (pts == AV_NOPTS_VALUE) pts = f->pts;
    if (pts == AV_NOPTS_VALUE) return AV_NOPTS_VALUE;
    return av_rescale_q(pts, tb, (AVRational){1, 1000000});
}

static int wake_requested(mc_input *in) {
    return atomic_load(&in->stop) || atomic_load(&in->restart) || atomic_load(&in->seek_req_us) >= 0;
}

/* pts_us is the media position (start time removed). */
/* Files: play at their own speed. Live streams (SRT/RTMP/UDP…): small jitter buffer — frames are
   released on their timestamps (+80 ms) instead of whenever the network delivered them, so bursts
   don't become uneven motion. Latency stays bounded: falling >300 ms behind or running >600 ms
   ahead re-anchors the clock. */
#define LIVE_JITTER_US 80000
/* catch_up (livePictureClock): the slot shows pictures by their time stamps and holds 120 ms of them, so one late picture is not seen.
   The clock moves only when the stream stays late this long, or is so late that the held pictures run out. */
#define LIVE_LATE_HOLD_US 500000
#define LIVE_LATE_MAX_US 80000
/* 3.0.2: a file with sound only. Its sound is decoded FILE_AUDIO_LEAD_US early, as it is next to a picture. Decoded only when it
   was due, every block came late, and the mixer dropped 12 ms of it over and over (140 times a minute). Runs on the play clock,
   which stands still while paused, so going on after a pause needs no new start. */
/* A picture that stands longer than this is a still in the file (screen recordings, slides), not a pause in decoding. */
#define LONG_STILL_US 100000
/* How far time stamps may go on in one step before it is a jump. In a file that is not a transport stream a picture may stand up to
   its whole length: pace() lets it stand while the sound goes on, and leaps over what has neither (quiet_leap). */
static int64_t jump_us(session *s) {
    int64_t d = s->ts_jumps ? 0 : s->fmt->duration;
    return d > 5000000 ? d : 5000000;
}

/* The clock master (video presentation, or audio pacing for audio-only files) re-anchored:
   media position pos_us is presented at monotonic time wall_us. */
static void publish_media_clock(mc_input *in, session *s, int64_t pos_us, int64_t wall_us, int rate) {
    pthread_mutex_lock(&in->audio_lock);
    /* 3.0.7: a picture from before a seek, on its way here while the seek was done, set the clock to the old place. Where only
       sound is left no new picture puts that right, and the sound stayed silent for as long as the seek had jumped over.
       (Asked under the lock: do_seek counts the generation up first and takes the clock away under this lock afterwards.) */
    if (s->video_thread_running && s->pacing_gen != atomic_load(&s->video_generation)) {
        pthread_mutex_unlock(&in->audio_lock);
        return;
    }
    in->clk_play_us = play_clock_locked(in, wall_us);
    in->clk_pos_us = pos_us;
    in->clk_rate = rate > 0 ? rate : 1000;
    in->clk_valid = 1;
    pthread_mutex_unlock(&in->audio_lock);
}

static void set_shown(session *s, int64_t pos_us, unsigned gen) {
    pthread_mutex_lock(&s->video_lock);
    s->shown_us = pos_us;
    s->shown_gen = gen;
    pthread_mutex_unlock(&s->video_lock);
}

static int64_t shown_pos(session *s, unsigned gen) {
    pthread_mutex_lock(&s->video_lock);
    int64_t p = s->shown_gen == gen ? s->shown_us : AV_NOPTS_VALUE;
    pthread_mutex_unlock(&s->video_lock);
    return p;
}

/* A picture stands until the next one is due, but time in which the file has nothing at all does not pass: a recording after a
   reconnect goes on with time stamps a minute later, in picture and sound. Returns how far to leap from `at` towards `pts`
   (timeline us) when the picture before it came at `from`. Steps up to 5 s are always waited out, as ever. Without any sound
   nobody can say which it is: a slide may stand a minute, more is taken for a jump. Unless the file itself tells (read_steps). */
#define SILENT_STILL_US 60000000
static int64_t quiet_leap(mc_input *in, session *s, int64_t from, int64_t at, int64_t pts) {
    if (from == AV_NOPTS_VALUE || pts - from <= 5000000 || s->true_stills) return 0;
    if (s->aidx < 0) return pts - from > SILENT_STILL_US ? pts - at : 0;
    pthread_mutex_lock(&in->audio_lock);
    int64_t to = s->quiet_to_us, leap = 0;
    if (at >= s->quiet_from_us && at < to) leap = (to < pts ? to : pts) - at;
    else if (pts - from > SILENT_STILL_US && !in->audio_head && !in->paused_since_us && at > s->snd_end_us + 1000000) leap = pts - at;   // the sound has ended
    pthread_mutex_unlock(&in->audio_lock);
    return leap;
}

/* File clock time spent paused so far. */
static int64_t paused_total(mc_input *in) {
    pthread_mutex_lock(&in->audio_lock);
    int64_t t = in->pause_offset_us + (in->paused_since_us ? file_now_us() - in->paused_since_us : 0);
    pthread_mutex_unlock(&in->audio_lock);
    return t;
}

static void pace_sound_file(mc_input *in, session *s, int64_t pts_us) {
    int rate = atomic_load(&in->rate_milli), raw = rate;
    if (rate < 50) rate = 50;
    int turn = rate != s->cur_rate_milli, jump = pts_us < s->last_pts_us - 1000000 || pts_us > s->last_pts_us + 5000000;
    s->cur_rate_milli = rate;
    s->last_pts_us = pts_us;
    for (int first = 1;; first = 0) {
        pthread_mutex_lock(&in->audio_lock);
        int64_t now = play_clock_locked(in, file_now_us());
        if (!in->clk_valid || (first && jump)) {
            in->clk_play_us = now + 30000;      /* two Program ticks, so that the first block is in time too */
            in->clk_pos_us = pts_us;
            in->clk_rate = rate;
            in->clk_valid = 1;
        } else if (first && turn) {              /* another speed: from the place where it is, what is queued stays in time */
            in->clk_pos_us += (now - in->clk_play_us) * in->clk_rate / 1000;
            in->clk_play_us = now;
            in->clk_rate = rate;
        }
        int64_t wait = in->clk_play_us + (pts_us - in->clk_pos_us) * 1000 / in->clk_rate - FILE_AUDIO_LEAD_US
                     - (int64_t)atomic_load(&in->audio_extra_lead_us) - now;
        pthread_mutex_unlock(&in->audio_lock);
        if (wait <= 0 || wake_requested(in) || atomic_load(&in->paused) || atomic_load(&in->rate_milli) != raw) {
            atomic_store(&in->pic_due_us, 0);
            return;
        }
        atomic_store(&in->pic_due_us, file_now_us() + wait);
        mc_sleep_us(wait > 20000 ? 20000 : wait);
    }
}

/* Returns 1 when Mark Out came while a long still stood: the picture after it does not come any more. */
static int pace(mc_input *in, session *s, int64_t pts_us) {
    int live = !in->is_file && in->cfg.realtime < 0;
    int realtime = in->cfg.realtime < 0 ? 1 : in->cfg.realtime;
    if (!realtime || pts_us == AV_NOPTS_VALUE) return 0;
    if (live) {
        int64_t now = mc_now_us();
        if (s->base_pts_us == AV_NOPTS_VALUE || pts_us < s->last_pts_us - 1000000 || pts_us > s->last_pts_us + 5000000) {
            s->base_pts_us = pts_us;
            s->base_wall_us = now + LIVE_JITTER_US;
            s->slack_t0_us = 0;
            s->drain_us = 0;
            s->drain_backlog = 0;
            s->prev_live_pts_us = 0;
            s->live_t0_us = now;
        }
        // nominal frame spacing (clamped) — used to spread latency corrections invisibly
        int64_t fdt = s->prev_live_pts_us ? pts_us - s->prev_live_pts_us : 33333;
        if (fdt < 4000 || fdt > 100000) fdt = 33333;
        s->prev_live_pts_us = pts_us;
        s->last_pts_us = pts_us;
        int64_t target = s->base_wall_us + (pts_us - s->base_pts_us);
        if (now - target <= fdt) s->late_since_us = 0;
        if (now - target > 300000 || target - now > 2000000) {      // long stall / big jump: start over
            s->base_pts_us = pts_us;
            s->base_wall_us = now + LIVE_JITTER_US;
            target = s->base_wall_us;
            s->slack_t0_us = 0;
            s->drain_us = 0;
            s->drain_backlog = 0;
        } else if (now > target) {
            // Frame is late: show it now. Only a lateness of more than a frame (the source really
            // arrived late: network stall, slower sender clock) moves the clock and gives the buffer
            // more room. Smaller lateness is our own decode / wake-up jitter — moving the clock for it
            // made 60 fps SRT play ~2.7 % slow, so libsrt's buffer grew until it overflowed and dropped
            // packets (2.2.0). The jitter margin absorbs it instead.
            int64_t late = now - target;
            target = now;
            int64_t move = late > fdt ? late : 0;
            if (move && in->cfg.catch_up && late <= LIVE_LATE_MAX_US) {
                // One stall of 20 ms moved the clock by 20 ms for good; about 20 s later the next one did, and at 250 ms of backlog
                // it all was taken back at once by playing fast: pictures repeated, then skipped, and a new phase every time.
                if (!s->late_since_us) { s->late_since_us = now; s->late_min_us = late; }
                if (late < s->late_min_us) s->late_min_us = late;
                move = now - s->late_since_us >= LIVE_LATE_HOLD_US ? s->late_min_us : 0;
            }
            if (move) {
                s->late_since_us = 0;
                s->base_wall_us += move;
                // short of buffer, not long: stop a slack drain — but never a drain the SRT backlog
                // asked for (that backlog is real and only grows if we stop)
                if (!s->drain_backlog) s->drain_us = 0;
            }
        }
        // Gradual drain: play slightly fast (4 %, or 8 % while more than 200 ms is pending) until
        // caught up. Every frame still gets its own slot — even motion, no multi-frame bursts.
        if (s->drain_us > 0) {
            // 4 %, 8 % above 200 ms, 12.5 % above 1 s still to remove
            int64_t step = s->drain_us > 1000000 ? fdt / 8 : s->drain_us > 200000 ? fdt / 12 : fdt / 25;
            if (step > s->drain_us) step = s->drain_us;
            s->base_wall_us -= step;
            target -= step;
            s->drain_us -= step;
            if (s->drain_us <= 0) s->drain_backlog = 0;
        }
        // Every second: if every frame in the window was early by more than the jitter margin (or
        // libsrt is holding backlog beyond its latency), schedule a drain of the excess.
        int64_t slack = target - now;
        if (s->slack_t0_us == 0) { s->slack_t0_us = now; s->slack_min_us = slack; }
        if (slack < s->slack_min_us) s->slack_min_us = slack;
        if (now - s->slack_t0_us > 1000000) {
            int backlog = s->srt ? mc_srt_backlog_ms(s->srt) : 0;
            if (s->drain_us == 0 || (backlog > 250 && !s->drain_backlog)) {
                int64_t want = 0;
                // libsrt already de-jitters (TSBPD); our own hold and the demuxer also show up in its
                // buffer (~60–90 ms), so drain only a clear excess, with hysteresis. A backlog drain
                // runs to the end (a late frame can't cancel it); a slack drain stops at a late frame.
                if (backlog > 250) {
                    want = (int64_t)(backlog - 100) * 1000;               // hysteresis: 250 → 100
                    if (want > 3000000) want = 3000000;
                    s->drain_backlog = 1;
                } else if (s->slack_min_us > LIVE_JITTER_US / 2) {
                    want = s->slack_min_us - LIVE_JITTER_US / 4;
                    if (want > 600000) want = 600000;
                    s->drain_backlog = 0;
                }
                if (want > s->drain_us) s->drain_us = want;
            }
            s->slack_t0_us = now;
            s->slack_min_us = target - now;
        }
        if (mc_pic_trace_on()) {        // QC: due by the pacing clock (raw uptime, ns) and how late the picture already is (us)
            int64_t n2 = mc_now_us(), due = s->base_wall_us + (pts_us - s->base_pts_us);
            mc_pic_trace(3, pts_us + s->start_us, (raw_now_us() + due - n2) * 1000, n2 - due);
        }
        while (target > now && !wake_requested(in)) {
            int64_t d = target - now;
            mc_sleep_us(d > 20000 ? 20000 : d);
            now = mc_now_us();
        }
        return 0;
    }
    if (s->vidx < 0) { pace_sound_file(in, s, pts_us); return 0; }
    int rate = atomic_load(&in->rate_milli);
    if (rate < 50) rate = 50;
    int64_t before = s->base_pts_us == AV_NOPTS_VALUE ? AV_NOPTS_VALUE : s->last_pts_us;       // the picture that stands until this one
    if (s->base_pts_us == AV_NOPTS_VALUE || pts_us < s->last_pts_us - 1000000 ||
        pts_us > s->last_pts_us + jump_us(s) || rate != s->cur_rate_milli) {
        // first frame, discontinuity or rate change: re-anchor
        int after_pause = s->base_pts_us == AV_NOPTS_VALUE;      // (or a seek: then no picture is shown yet)
        s->base_pts_us = pts_us;
        s->base_wall_us = file_now_us();
        /* 3.0.2: start half way between two Program ticks (at most one tick later), picture and sound alike. Started
           anywhere, one clip in several sat right at the tick for its whole length. */
        int ok = 0, mode = atomic_load(&g_clip_mode);
        int64_t e = in->is_file && s->vidx >= 0
            ? file_phase_error(s->base_wall_us, s->nominal_fps_milli, rate, mode ? atomic_load(&g_clip_phase_us) : -1, &ok) : 0;
        if (ok) {
            double len = (double)atomic_load(&g_tick_ns) / 1000, d = 1e9 / s->nominal_fps_milli * 1000 / rate;
            s->base_wall_us += e > 0 ? (int64_t)(d < len ? d : len) - e : -e;
        }
        /* after a pause (or a cue on the first picture) the picture on screen may still have long to stand */
        int64_t shown = s->ts_jumps ? AV_NOPTS_VALUE : shown_pos(s, s->pacing_gen);
        int64_t still = shown == AV_NOPTS_VALUE ? 0 : pts_us - shown;
        /* ... or has stood for a part of it already: the sound went on (or waited in the pause) with it, its clock knows */
        int64_t now = file_now_us(), left = INT64_MAX;
        pthread_mutex_lock(&in->audio_lock);
        if (in->clk_valid) left = pts_us - in->clk_pos_us - (play_clock_locked(in, now) - in->clk_play_us) * in->clk_rate / 1000;
        pthread_mutex_unlock(&in->audio_lock);
        if (after_pause && still > 0 && left < -LONG_STILL_US) {
            s->base_wall_us = now + left * 1000 / rate;      // it comes late (a decoder with frame threads kept it back during a still): the sound does not wait for it
        } else if (still > LONG_STILL_US && still <= jump_us(s)) {
            before = shown;
            if (left < still) { still = left > 0 ? left : 0; s->base_wall_us = now; }
            s->base_wall_us += still * 1000 / rate;
        }
        s->cur_rate_milli = rate;
        publish_media_clock(in, s, pts_us, s->base_wall_us, rate);
    }
    s->last_pts_us = pts_us;
    int64_t target = s->base_wall_us + (pts_us - s->base_pts_us) * 1000 / rate;
    if (in->is_file && s->vidx >= 0 && atomic_load(&g_clip_mode) != 1) {
        /* Program's ticks moved (a long stall), or the file loops or is timed a little off its rate: go back half way
           between two ticks, 0.1 ms per picture. The sound's clock moves with it. */
        int ok = 0;
        int64_t e = file_phase_error(target, s->nominal_fps_milli, rate, -1, &ok), a = e < 0 ? -e : e;
        if (!ok || a < 200) s->aligning = 0;
        else if (a > 1500) s->aligning = 1;
        if (s->aligning) {
            int64_t step = e > 0 ? -100 : 100;
            s->base_wall_us += step;
            target += step;
            pthread_mutex_lock(&in->audio_lock);
            if (in->clk_valid) in->clk_play_us += step;
            pthread_mutex_unlock(&in->audio_lock);
        }
    }
    int64_t now = file_now_us();
    int raw_rate = atomic_load(&in->rate_milli);
    int still = in->is_file && !s->ts_jumps && (target - now) * rate / 1000 > LONG_STILL_US;
    int64_t paused0 = still ? paused_total(in) : 0;
    int out = 0;
    if (still) atomic_store(&s->long_still, 1);
    // 3.0.1: a rate change ends the wait (0.1× waits ~0.33 s per frame; 1× must not sit that out)
    while (target > now && !wake_requested(in) && (still || atomic_load(&in->rate_milli) == raw_rate) &&
           (!s->video_thread_running || s->pacing_gen == atomic_load(&s->video_generation))) {
        if (still) {
            /* a picture that stands long goes on standing through a pause, and for what is left of it at a new speed */
            int64_t p = paused_total(in);
            s->base_wall_us += p - paused0;
            target += p - paused0;
            paused0 = p;
            int r = atomic_load(&in->rate_milli);
            if (r != raw_rate) {
                raw_rate = r;
                if (r < 50) r = 50;
                int64_t left = target > now ? (target - now) * rate / 1000 : 0;
                rate = r;
                s->base_pts_us = pts_us - left;
                s->base_wall_us = now;
                s->cur_rate_milli = rate;
                publish_media_clock(in, s, s->base_pts_us, now, rate);
                target = now + left * 1000 / rate;
            }
            int64_t at = pts_us - (target - now) * rate / 1000, leap = quiet_leap(in, s, before, at, pts_us);
            if (leap > 1000) {
                s->base_wall_us -= leap * 1000 / rate;
                target -= leap * 1000 / rate;
                publish_media_clock(in, s, pts_us, target, rate);
                continue;
            }
            long long mo = atomic_load(&in->mark_out_us);
            if (mo > 0 && at - s->pacing_off_us >= mo) { atomic_store(&in->position_us, mo); out = 1; break; }
        }
        if (in->is_file) atomic_store(&in->pic_due_us, target);
        int64_t d = target - now;
        if (d > 0) mc_sleep_us(d > 20000 ? 20000 : d);
        now = file_now_us();
    }
    if (still) atomic_store(&s->long_still, 0);
    if (in->is_file) atomic_store(&in->pic_due_us, 0);
    return out;
}

#ifdef __APPLE__
typedef struct {
    const AVFrame *src;
    uint8_t *y, *uv;
    size_t ys, uvs;
    int w, h, cw, ch;      // luma size, NV12 chroma plane size (in UV pairs / rows)
    int shift;             // 0 = 8-bit source, 2 = 10-bit source
    int vsub;              // source chroma is full height (4:2:2) → average 2 rows
    int planar;            // 1 = separate U/V planes, 0 = already NV12
} nv12_job;

#define NV12_BANDS 8

static void nv12_band(void *ctx, size_t band) {
    const nv12_job *j = (const nv12_job *)ctx;
    const AVFrame *f = j->src;
    int y0 = (int)(band * (size_t)j->h / NV12_BANDS), y1 = (int)((band + 1) * (size_t)j->h / NV12_BANDS);
    for (int y = y0; y < y1; y++) {
        uint8_t *d = j->y + (size_t)y * j->ys;
        if (j->shift == 0) {
            memcpy(d, f->data[0] + (size_t)y * f->linesize[0], (size_t)j->w);
        } else {
            const uint16_t *sl = (const uint16_t *)(f->data[0] + (size_t)y * f->linesize[0]);
            for (int x = 0; x < j->w; x++) d[x] = (uint8_t)((sl[x] >> 2) > 255 ? 255 : (sl[x] >> 2));
        }
    }
    int c0 = (int)(band * (size_t)j->ch / NV12_BANDS), c1 = (int)((band + 1) * (size_t)j->ch / NV12_BANDS);
    for (int cy = c0; cy < c1; cy++) {
        uint8_t *d = j->uv + (size_t)cy * j->uvs;
        if (!j->planar) {
            memcpy(d, f->data[1] + (size_t)cy * f->linesize[1], (size_t)j->cw * 2);
            continue;
        }
        int sy = j->vsub ? cy * 2 : cy;
        int sy2 = j->vsub ? (sy + 1 < j->h ? sy + 1 : sy) : sy;
        if (j->shift == 0) {
            const uint8_t *u = f->data[1] + (size_t)sy * f->linesize[1], *v = f->data[2] + (size_t)sy * f->linesize[2];
            const uint8_t *u2 = f->data[1] + (size_t)sy2 * f->linesize[1], *v2 = f->data[2] + (size_t)sy2 * f->linesize[2];
            for (int x = 0; x < j->cw; x++) {
                d[2 * x] = (uint8_t)((u[x] + u2[x] + 1) >> 1);
                d[2 * x + 1] = (uint8_t)((v[x] + v2[x] + 1) >> 1);
            }
        } else {
            const uint16_t *u = (const uint16_t *)(f->data[1] + (size_t)sy * f->linesize[1]);
            const uint16_t *v = (const uint16_t *)(f->data[2] + (size_t)sy * f->linesize[2]);
            const uint16_t *u2 = (const uint16_t *)(f->data[1] + (size_t)sy2 * f->linesize[1]);
            const uint16_t *v2 = (const uint16_t *)(f->data[2] + (size_t)sy2 * f->linesize[2]);
            for (int x = 0; x < j->cw; x++) {
                int uu = (u[x] + u2[x] + 4) >> 3, vv = (v[x] + v2[x] + 4) >> 3;   // avg of 2, 10 → 8 bit
                d[2 * x] = (uint8_t)(uu > 255 ? 255 : uu);
                d[2 * x + 1] = (uint8_t)(vv > 255 ? 255 : vv);
            }
        }
    }
}

/// The frame as an NV12 IOSurface (GPU does YUV→RGB), to be released by the caller. NULL = not one of these formats.
static CVPixelBufferRef make_nv12(session *s, AVFrame *src, int cs, int range) {
    int shift, vsub, planar;
    switch (src->format) {
    case AV_PIX_FMT_YUV420P: case AV_PIX_FMT_YUVJ420P: shift = 0; vsub = 0; planar = 1; break;
    case AV_PIX_FMT_YUV422P: case AV_PIX_FMT_YUVJ422P: shift = 0; vsub = 1; planar = 1; break;
    case AV_PIX_FMT_YUV420P10LE: shift = 2; vsub = 0; planar = 1; break;
    case AV_PIX_FMT_YUV422P10LE: shift = 2; vsub = 1; planar = 1; break;
    case AV_PIX_FMT_NV12: shift = 0; vsub = 0; planar = 0; break;
    default: return NULL;
    }
    int w = src->width, h = src->height;
    if (w < 2 || h < 2) return NULL;
    if (!s->nv12_pool || s->nv12_w != w || s->nv12_h != h || s->nv12_full != range) {
        if (s->nv12_pool) { CVPixelBufferPoolRelease(s->nv12_pool); s->nv12_pool = NULL; }
        OSType pf = range ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
        CFNumberRef cfw = CFNumberCreate(NULL, kCFNumberIntType, &w);
        CFNumberRef cfh = CFNumberCreate(NULL, kCFNumberIntType, &h);
        CFNumberRef cff = CFNumberCreate(NULL, kCFNumberSInt32Type, &pf);
        CFDictionaryRef ios = CFDictionaryCreate(NULL, NULL, NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        const void *keys[] = {kCVPixelBufferWidthKey, kCVPixelBufferHeightKey, kCVPixelBufferPixelFormatTypeKey,
                              kCVPixelBufferIOSurfacePropertiesKey, kCVPixelBufferMetalCompatibilityKey};
        const void *vals[] = {cfw, cfh, cff, ios, kCFBooleanTrue};
        CFDictionaryRef attrs = CFDictionaryCreate(NULL, keys, vals, 5, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        CVPixelBufferPoolCreate(NULL, NULL, attrs, &s->nv12_pool);
        CFRelease(attrs); CFRelease(ios); CFRelease(cff); CFRelease(cfh); CFRelease(cfw);
        s->nv12_w = w; s->nv12_h = h; s->nv12_full = range;
        if (!s->nv12_pool) return NULL;
    }
    CVPixelBufferRef pb = NULL;
    if (CVPixelBufferPoolCreatePixelBuffer(NULL, s->nv12_pool, &pb) != kCVReturnSuccess || !pb) return NULL;
    CVPixelBufferLockBaseAddress(pb, 0);
    nv12_job j = {
        .src = src,
        .y = (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(pb, 0),
        .uv = (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(pb, 1),
        .ys = CVPixelBufferGetBytesPerRowOfPlane(pb, 0),
        .uvs = CVPixelBufferGetBytesPerRowOfPlane(pb, 1),
        .w = w, .h = h,
        .cw = (int)CVPixelBufferGetWidthOfPlane(pb, 1), .ch = (int)CVPixelBufferGetHeightOfPlane(pb, 1),
        .shift = shift, .vsub = vsub, .planar = planar,
    };
    if (!vsub && planar) j.ch = j.ch < (h + 1) / 2 ? j.ch : (h + 1) / 2;
    dispatch_apply_f(NV12_BANDS, dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), &j, nv12_band);
    CVPixelBufferUnlockBaseAddress(pb, 0);
    CVBufferSetAttachment(pb, kCVImageBufferYCbCrMatrixKey,
                          (cs == AVCOL_SPC_BT709 || cs == AVCOL_SPC_BT2020_NCL || cs == AVCOL_SPC_BT2020_CL)
                              ? kCVImageBufferYCbCrMatrix_ITU_R_709_2 : kCVImageBufferYCbCrMatrix_ITU_R_601_4,
                          kCVAttachmentMode_ShouldPropagate);
    return pb;
}

static int deliver_nv12(mc_input *in, session *s, AVFrame *f, AVFrame *src, int cs, int range) {
    CVPixelBufferRef pb = in->cb.on_pixelbuffer ? make_nv12(s, src, cs, range) : NULL;
    if (!pb) return 0;
    in->cb.on_pixelbuffer(in->cb.user, (void *)pb, frame_pts_us(f, s->fmt->streams[s->vidx]->time_base));
    CVPixelBufferRelease(pb);
    return 1;
}
#endif

/* Colour of a software picture: what the stream says, else by size. */
static void sw_colour(const AVFrame *src, int *cs, int *range) {
    *cs = src->colorspace;
    if (*cs == AVCOL_SPC_UNSPECIFIED) *cs = (src->height >= 720) ? AVCOL_SPC_BT709 : AVCOL_SPC_BT470BG;
    *range = src->color_range == AVCOL_RANGE_JPEG || src->format == AV_PIX_FMT_YUVJ420P || src->format == AV_PIX_FMT_YUVJ422P ||
             src->format == AV_PIX_FMT_YUVJ444P;
}

/* Sets up s->sws for this picture → BGRA. */
static int sws_ready(session *s, AVFrame *src, int cs, int range) {
    int w = src->width, h = src->height;
    if (!s->sws || s->sws_w != w || s->sws_h != h || s->sws_fmt != src->format || s->sws_cs != cs ||
        s->sws_range != range) {
        if (s->sws) sws_freeContext(s->sws);
        s->sws = mc_sws_get(w, h, src->format, w, h, AV_PIX_FMT_BGRA, SWS_BILINEAR);
        if (!s->sws) return 0;
        int sws_cs = SWS_CS_ITU601;
        if (cs == AVCOL_SPC_BT709) sws_cs = SWS_CS_ITU709;
        else if (cs == AVCOL_SPC_BT2020_NCL || cs == AVCOL_SPC_BT2020_CL) sws_cs = SWS_CS_BT2020;
        const int *inv = sws_getCoefficients(sws_cs);
        const int *tbl = sws_getCoefficients(SWS_CS_DEFAULT);
        sws_setColorspaceDetails(s->sws, inv, range, tbl, 1, 0, 1 << 16, 1 << 16);
        s->sws_w = w;
        s->sws_h = h;
        s->sws_fmt = src->format;
        s->sws_cs = cs;
        s->sws_range = range;
    }
    return 1;
}

static void deliver_video_locked(mc_input *in, session *s, AVFrame *f) {
    AVFrame *src = f;
    if (f->format == AV_PIX_FMT_VIDEOTOOLBOX && f->data[3] && in->cb.on_pixelbuffer) {
        atomic_store(&in->video_decode_mode, 1);
        // zero-copy: hand the decoder's IOSurface straight to the app (GPU converts it)
        int64_t pts = frame_pts_us(f, s->fmt->streams[s->vidx]->time_base);
        in->cb.on_pixelbuffer(in->cb.user, (void *)f->data[3], pts);
        return;
    }
    atomic_store(&in->video_decode_mode, 2);
    if (f->format == AV_PIX_FMT_VIDEOTOOLBOX || (f->hw_frames_ctx != NULL)) {
        av_frame_unref(s->swframe);
        if (av_hwframe_transfer_data(s->swframe, f, 0) < 0) return;
        s->swframe->color_range = f->color_range;
        s->swframe->colorspace = f->colorspace;
        src = s->swframe;
    }
    int w = src->width, h = src->height;
    if (w <= 0 || h <= 0) return;
    int cs, range;
    sw_colour(src, &cs, &range);
#ifdef __APPLE__
    if (deliver_nv12(in, s, f, src, cs, range)) return;
#endif
    if (!sws_ready(s, src, cs, range)) return;
    {
        int need = w * h * 4;
        if (need > s->bgra_size) {
            free(s->bgra);
            s->bgra = (uint8_t *)malloc(need);
            s->bgra_size = s->bgra ? need : 0;
        }
    }
    if (!s->bgra) return;
    uint8_t *dst[4] = {s->bgra, NULL, NULL, NULL};
    int dst_stride[4] = {w * 4, 0, 0, 0};
    sws_scale(s->sws, (const uint8_t *const *)src->data, src->linesize, 0, h, dst, dst_stride);
    if (in->cb.on_video) {
        int64_t pts = frame_pts_us(f, s->fmt->streams[s->vidx]->time_base);
        in->cb.on_video(in->cb.user, s->bgra, w, h, w * 4, pts);
    }
}

#ifdef __APPLE__
static CVPixelBufferRef ready_picture(mc_input *in, session *s, AVFrame *f);
static int reshaped(session *s) { return s->turn || s->flip_h || s->flip_v || s->square_w; }
#endif

/// Seek-then-pause on a software-decoded clip: the decode thread delivers the cue frame while the video
/// thread may still deliver a queued one. swscale and the shared buffers are not thread-safe.
static void deliver_video(mc_input *in, session *s, AVFrame *f) {
#ifdef __APPLE__
    CVPixelBufferRef pb = reshaped(s) ? ready_picture(in, s, f) : NULL;
    if (pb) {
        in->cb.on_pixelbuffer(in->cb.user, (void *)pb, frame_pts_us(f, s->fmt->streams[s->vidx]->time_base));
        CVPixelBufferRelease(pb);
        return;
    }
#endif
    pthread_mutex_lock(&s->deliver_lock);
    deliver_video_locked(in, s, f);
    pthread_mutex_unlock(&s->deliver_lock);
}

// Keep a short decoded lead so demux reaches interleaved audio packets without retaining a large
// 4K VideoToolbox surface queue. Twelve frames is about 200 ms at 60 fps.
#define FILE_VIDEO_QUEUE_MAX 12

static int queue_file_video(mc_input *in, session *s, AVFrame *f, int64_t pos_us) {
    video_chunk *c = (video_chunk *)calloc(1, sizeof(*c));
    if (!c) return -1;
    c->frame = av_frame_clone(f);
    if (!c->frame) { free(c); return -1; }
    c->pos_us = pos_us;
    c->loop_off_us = s->loop_off_us;
    c->generation = atomic_load(&s->video_generation);
    pthread_mutex_lock(&s->video_lock);
    while (s->video_count >= FILE_VIDEO_QUEUE_MAX && !s->video_stop && !wake_requested(in) &&
           !atomic_load(&s->vflush) && !atomic_load(&s->vdec_stop)) {
        // Timed polling keeps seek/restart responsive even when the queue is full and no consumer
        // signal is generated for the command itself.
        pthread_mutex_unlock(&s->video_lock);
        mc_sleep_us(2000);
        pthread_mutex_lock(&s->video_lock);
    }
    if (s->video_stop || wake_requested(in) || atomic_load(&s->vflush) || atomic_load(&s->vdec_stop)) {
        pthread_mutex_unlock(&s->video_lock);
        av_frame_free(&c->frame); free(c);
        return -1;
    }
    if (s->video_tail) s->video_tail->next = c; else s->video_head = c;
    s->video_tail = c;
    s->video_count++;
    pthread_cond_broadcast(&s->video_cond);
    pthread_mutex_unlock(&s->video_lock);
    return 0;
}

#ifdef __APPLE__
static CVPixelBufferRef bgra_buffer(session *s, int w, int h) {
    if (!s->bgra_pool || s->bgra_w != w || s->bgra_h != h) {
        if (s->bgra_pool) { CVPixelBufferPoolRelease(s->bgra_pool); s->bgra_pool = NULL; }
        int pf = kCVPixelFormatType_32BGRA, least = 4;
        CFNumberRef n[4] = {CFNumberCreate(NULL, kCFNumberIntType, &w), CFNumberCreate(NULL, kCFNumberIntType, &h),
                            CFNumberCreate(NULL, kCFNumberIntType, &pf), CFNumberCreate(NULL, kCFNumberIntType, &least)};
        CFDictionaryRef ios = CFDictionaryCreate(NULL, NULL, NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        const void *keys[] = {kCVPixelBufferWidthKey, kCVPixelBufferHeightKey, kCVPixelBufferPixelFormatTypeKey,
                              kCVPixelBufferIOSurfacePropertiesKey, kCVPixelBufferMetalCompatibilityKey,
                              kCVPixelBufferCGImageCompatibilityKey, kCVPixelBufferCGBitmapContextCompatibilityKey};
        const void *vals[] = {n[0], n[1], n[2], ios, kCFBooleanTrue, kCFBooleanTrue, kCFBooleanTrue};
        CFDictionaryRef attrs = CFDictionaryCreate(NULL, keys, vals, 7, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        const void *pk[] = {kCVPixelBufferPoolMinimumBufferCountKey}, *pv[] = {n[3]};
        CFDictionaryRef pa = CFDictionaryCreate(NULL, pk, pv, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        CVPixelBufferPoolCreate(NULL, pa, attrs, &s->bgra_pool);
        CFRelease(pa); CFRelease(attrs); CFRelease(ios);
        for (int k = 0; k < 4; k++) CFRelease(n[k]);
        s->bgra_w = w; s->bgra_h = h;
        if (!s->bgra_pool) return NULL;
    }
    CVPixelBufferRef pb = NULL;
    return CVPixelBufferPoolCreatePixelBuffer(NULL, s->bgra_pool, &pb) == kCVReturnSuccess ? pb : NULL;
}

static int app_takes_as_is(CVPixelBufferRef pb) {        // VideoSlot.ingest stores these without touching them
    OSType k = CVPixelBufferGetPixelFormatType(pb);
    return CVPixelBufferGetIOSurface(pb) && (k == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ||
           k == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange || k == kCVPixelFormatType_32BGRA);
}

static CVPixelBufferRef shape_buffer(session *s, int k, int w, int h, OSType fmt) {
    if (!s->shape_pool[k] || s->shape_w[k] != w || s->shape_h[k] != h || s->shape_fmt[k] != fmt) {
        if (s->shape_pool[k]) { CVPixelBufferPoolRelease(s->shape_pool[k]); s->shape_pool[k] = NULL; }
        int pf = (int)fmt, least = 4;
        CFNumberRef n[4] = {CFNumberCreate(NULL, kCFNumberIntType, &w), CFNumberCreate(NULL, kCFNumberIntType, &h),
                            CFNumberCreate(NULL, kCFNumberIntType, &pf), CFNumberCreate(NULL, kCFNumberIntType, &least)};
        CFDictionaryRef ios = CFDictionaryCreate(NULL, NULL, NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        const void *keys[] = {kCVPixelBufferWidthKey, kCVPixelBufferHeightKey, kCVPixelBufferPixelFormatTypeKey,
                              kCVPixelBufferIOSurfacePropertiesKey, kCVPixelBufferMetalCompatibilityKey};
        const void *vals[] = {n[0], n[1], n[2], ios, kCFBooleanTrue};
        CFDictionaryRef attrs = CFDictionaryCreate(NULL, keys, vals, 5, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        const void *pk[] = {kCVPixelBufferPoolMinimumBufferCountKey}, *pv[] = {n[3]};
        CFDictionaryRef pa = CFDictionaryCreate(NULL, pk, pv, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        CVPixelBufferPoolCreate(NULL, pa, attrs, &s->shape_pool[k]);
        CFRelease(pa); CFRelease(attrs); CFRelease(ios);
        for (int i = 0; i < 4; i++) CFRelease(n[i]);
        s->shape_w[k] = w; s->shape_h[k] = h; s->shape_fmt[k] = fmt;
        if (!s->shape_pool[k]) return NULL;
    }
    CVPixelBufferRef pb = NULL;
    return CVPixelBufferPoolCreatePixelBuffer(NULL, s->shape_pool[k], &pb) == kCVReturnSuccess ? pb : NULL;
}

/* The matrix the app would take for a picture without one goes by its height: said before the height changes. */
static void keep_matrix(CVPixelBufferRef from, CVPixelBufferRef to) {
    CFTypeRef m = CVBufferCopyAttachment(from, kCVImageBufferYCbCrMatrixKey, NULL), have = CVBufferCopyAttachment(to, kCVImageBufferYCbCrMatrixKey, NULL);
    if (!have) CVBufferSetAttachment(to, kCVImageBufferYCbCrMatrixKey, m ? m : CVPixelBufferGetHeight(from) >= 720
                                     ? (CFTypeRef)kCVImageBufferYCbCrMatrix_ITU_R_709_2 : (CFTypeRef)kCVImageBufferYCbCrMatrix_ITU_R_601_4, kCVAttachmentMode_ShouldPropagate);
    if (m) CFRelease(m);
    if (have) CFRelease(have);
}

/* The picture as the file wants it shown (read_shape), done by VideoToolbox before the picture is due, so that everything after it
   (tiles, crop, 9:16, snapshots) gets an upright one. Takes over `src`; not possible = `src` as it is. deliver_lock held. */
static CVPixelBufferRef upright(session *s, CVPixelBufferRef src) {
    OSType fmt = CVPixelBufferGetPixelFormatType(src);
    int w = (int)CVPixelBufferGetWidth(src), h = (int)CVPixelBufferGetHeight(src);
    if (s->square_w && s->square_w != w) {
        if (!s->transfer && VTPixelTransferSessionCreate(NULL, &s->transfer) == noErr)
            VTSessionSetProperty(s->transfer, kVTPixelTransferPropertyKey_RealTime, kCFBooleanTrue);
        CVPixelBufferRef d = s->transfer ? shape_buffer(s, 0, s->square_w, h, fmt) : NULL;
        if (d && VTPixelTransferSessionTransferImage(s->transfer, src, d) == noErr) {
            keep_matrix(src, d);
            CVPixelBufferRelease(src);
            src = d; w = s->square_w;
        } else if (d) CVPixelBufferRelease(d);
    }
    if (s->turn || s->flip_h || s->flip_v) {
        if (!s->rotation && VTPixelRotationSessionCreate(NULL, &s->rotation) == noErr) {
            VTSessionSetProperty(s->rotation, kVTPixelRotationPropertyKey_Rotation,
                                 s->turn == 1 ? kVTRotation_CW90 : s->turn == 2 ? kVTRotation_180 : s->turn == 3 ? kVTRotation_CCW90 : kVTRotation_0);
            VTSessionSetProperty(s->rotation, kVTPixelRotationPropertyKey_FlipHorizontalOrientation, s->flip_h ? kCFBooleanTrue : kCFBooleanFalse);
            VTSessionSetProperty(s->rotation, kVTPixelRotationPropertyKey_FlipVerticalOrientation, s->flip_v ? kCFBooleanTrue : kCFBooleanFalse);
        }
        int across = s->turn & 1;
        CVPixelBufferRef d = s->rotation ? shape_buffer(s, 1, across ? h : w, across ? w : h, fmt) : NULL;
        if (d && VTPixelRotationSessionRotateImage(s->rotation, src, d) == noErr) {
            keep_matrix(src, d);
            CVPixelBufferRelease(src);
            src = d;
        } else if (d) CVPixelBufferRelease(d);
    }
    return src;
}

/* 3.0.2: the clip's next picture in a form Program takes as it is, made BEFORE the picture is due: ProRes, 10-bit and software
   clips were converted at the moment they were due, so they came later than the others by the time that took (one repeat and
   one skip now and then). Same conversions as before. NULL = not possible here: converted when due, as before. */
static CVPixelBufferRef ready_picture(mc_input *in, session *s, AVFrame *f) {
    if (!in->cb.on_pixelbuffer) return NULL;
    CVPixelBufferRef out = NULL;
    pthread_mutex_lock(&s->deliver_lock);
    if (f->format == AV_PIX_FMT_VIDEOTOOLBOX && f->data[3]) {
        CVPixelBufferRef src = (CVPixelBufferRef)f->data[3];
        atomic_store(&in->video_decode_mode, 1);
        if (app_takes_as_is(src)) {
            out = CVPixelBufferRetain(src);
        } else {
            int w = (int)CVPixelBufferGetWidth(src), h = (int)CVPixelBufferGetHeight(src);
            if (!s->transfer && VTPixelTransferSessionCreate(NULL, &s->transfer) == noErr)
                VTSessionSetProperty(s->transfer, kVTPixelTransferPropertyKey_RealTime, kCFBooleanTrue);
            CFTypeRef m = CVBufferCopyAttachment(src, kCVImageBufferYCbCrMatrixKey, NULL);
            if (m) CFRelease(m);
            else CVBufferSetAttachment(src, kCVImageBufferYCbCrMatrixKey, h >= 720 ? kCVImageBufferYCbCrMatrix_ITU_R_709_2
                                       : kCVImageBufferYCbCrMatrix_ITU_R_601_4, kCVAttachmentMode_ShouldPropagate);
            out = s->transfer ? bgra_buffer(s, w, h) : NULL;
            if (out && VTPixelTransferSessionTransferImage(s->transfer, src, out) != noErr) { CVPixelBufferRelease(out); out = NULL; }
        }
    } else if (!f->hw_frames_ctx && f->width > 1 && f->height > 1) {
        int cs, range;
        sw_colour(f, &cs, &range);
        atomic_store(&in->video_decode_mode, 2);
        out = make_nv12(s, f, cs, range);
        if (!out && sws_ready(s, f, cs, range) && (out = bgra_buffer(s, f->width, f->height))) {
            CVPixelBufferLockBaseAddress(out, 0);
            uint8_t *dst[4] = {(uint8_t *)CVPixelBufferGetBaseAddress(out), NULL, NULL, NULL};
            int stride[4] = {(int)CVPixelBufferGetBytesPerRow(out), 0, 0, 0};
            sws_scale(s->sws, (const uint8_t *const *)f->data, f->linesize, 0, f->height, dst, stride);
            CVPixelBufferUnlockBaseAddress(out, 0);
        }
    }
    if (out && reshaped(s)) out = upright(s, out);
    pthread_mutex_unlock(&s->deliver_lock);
    return out;
}

/* 3.0.2: pictures are handed over half a tick before Program takes them; an ordinary thread now and then woke later than that
   (8.6-11.7 ms measured: one repeat, one skip). Real-time, as the render thread, but only while waiting for and
   handing over a picture that is ready (a pointer). Converting it, or one that has to be converted when due, runs at ordinary
   priority. */
static void release_realtime(int on) {
    if (on) {
        mach_timebase_info_data_t tb;
        mach_timebase_info(&tb);
        double per_ms = 1e6 * (double)tb.denom / (double)tb.numer;
        thread_time_constraint_policy_data_t rt = {.period = (uint32_t)(16 * per_ms), .computation = (uint32_t)(1 * per_ms),
                                                   .constraint = (uint32_t)(4 * per_ms), .preemptible = 1};
        thread_policy_set(pthread_mach_thread_np(pthread_self()), THREAD_TIME_CONSTRAINT_POLICY, (thread_policy_t)&rt, THREAD_TIME_CONSTRAINT_POLICY_COUNT);
    } else {
        thread_extended_policy_data_t ex = {.timeshare = 1};
        thread_policy_set(pthread_mach_thread_np(pthread_self()), THREAD_EXTENDED_POLICY, (thread_policy_t)&ex, THREAD_EXTENDED_POLICY_COUNT);
    }
}
#endif

// A clip that is late drops pictures until it is in time again. When it decodes hardly faster than it plays that takes
// minutes, a frozen picture (#152): after this long without one it goes on from where it is instead.
#define FILE_MAX_FROZEN_US 1000000
#ifndef FILE_PREROLL_PICTURES
#define FILE_PREROLL_PICTURES 6
#endif
#define FILE_PREROLL_US 200000
#ifdef MC_PACE_GAP      // tests: a pause just before a picture is timed
void MC_PACE_GAP(void);
#else
#define MC_PACE_GAP()
#endif

/* Before the clock of a big clip without frame threads starts (start, seek, next file): a few decoded pictures in reserve; frame threads
   hold some back themselves. The video hardware needs a while to get
   going; without any, a 4K60 clip left out 16 pictures in its first second and stood for 0.3 s. Picture `c` is on screen meanwhile, or
   the cue picture; the sound waits with it. At most FILE_PREROLL_US; a pause, a seek and the end of the file end it. */
static void gather_pictures(mc_input *in, session *s, const video_chunk *c) {
    int64_t t0 = mc_now_us(), want = 100000LL * FFMAX(atomic_load(&in->rate_milli), 50) / 1000;       // slow pictures: 0.1 s of playing is enough
    while (mc_now_us() - t0 < FILE_PREROLL_US && !atomic_load(&in->paused) && !wake_requested(in) && !atomic_load(&s->no_more) &&
           c->generation == atomic_load(&s->video_generation)) {
        pthread_mutex_lock(&s->video_lock);
        int enough = s->video_stop || s->video_count >= FILE_PREROLL_PICTURES ||
                     (s->video_tail && s->video_tail->pos_us != AV_NOPTS_VALUE && s->video_tail->pos_us - c->pos_us >= want);
        pthread_mutex_unlock(&s->video_lock);
        if (enough) break;
        mc_sleep_us(2000);
    }
}
static void *video_release_thread(void *opaque) {
    struct { mc_input *in; session *s; } *ctx = opaque;
    mc_input *in = ctx->in;
    session *s = ctx->s;
    free(ctx);
#ifdef __APPLE__
    // A decoded frame that is already due must outrank background decode/UI work. This mirrors the
    // dedicated high-priority presentation path used by broadcast players.
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
    int realtime = 0;
#endif
    int64_t dropping_since_us = 0;
    for (;;) {
        pthread_mutex_lock(&s->video_lock);
        s->video_busy = 0;
        while (!s->video_head && !s->video_stop)
            pthread_cond_wait(&s->video_cond, &s->video_lock);
        if (s->video_stop && !s->video_head) {
            pthread_mutex_unlock(&s->video_lock);
            break;
        }
        video_chunk *c = s->video_head;
        s->video_head = c->next;
        if (!s->video_head) s->video_tail = NULL;
        s->video_count--;
        s->video_busy = 1;
        pthread_cond_broadcast(&s->video_cond);
        pthread_mutex_unlock(&s->video_lock);

        unsigned generation = atomic_load(&s->video_generation);
        if (c->generation == generation) {
            int waited_for_pause = 0;
            while (atomic_load(&in->paused) && !atomic_load(&in->stop) &&
                   c->generation == atomic_load(&s->video_generation)) {
                waited_for_pause = 1;
                mc_sleep_us(5000);
            }
            if (atomic_load(&in->stop)) {
                av_frame_free(&c->frame); free(c);
                continue;
            }
            /* A picture from before the seek was on its way to pace() while the seek was done, and set the clock to the old place: the
               first new one then stood out the whole way it jumped over, frozen. */
            if (s->pacing_gen != c->generation) s->base_pts_us = AV_NOPTS_VALUE;
            // Pausing changes wall time; force the next frame to establish a fresh anchor.
            if (waited_for_pause) s->base_pts_us = AV_NOPTS_VALUE;
            // Never present a backlog as a burst. If decode fell more than 1.5 frame periods
            // behind, discard this stale frame and let the queue catch up to the current clock.
            // This is the same real-time policy used by live production renderers: current motion
            // is preferable to showing old frames rapidly after a temporary decode stall.
            int rate = atomic_load(&in->rate_milli);
            if (rate < 50) rate = 50;
            int64_t period_us = s->nominal_fps_milli > 0
                ? 1000000000LL / s->nominal_fps_milli
                : 16667;
            // 3.0.1: after a rate change the anchor still belongs to the old rate (0.1× → 1× made every
            // queued frame look seconds late: ~1.75 s of dropped frames, a frozen picture on air). pace()
            // re-anchors on the first frame at the new rate, so judge lateness only at an unchanged rate.
            if (s->base_pts_us != AV_NOPTS_VALUE && c->pos_us != AV_NOPTS_VALUE &&
                c->pos_us >= s->base_pts_us && rate == s->cur_rate_milli) {
                int64_t target_us = s->base_wall_us +
                    (c->pos_us - s->base_pts_us) * 1000 / rate;
                int64_t now_us = file_now_us();
                int late = now_us - target_us > period_us * 3 / 2;
                if (late && c->pos_us - s->last_pts_us > LONG_STILL_US) {      // slides with B-frames come out of the decoder late: still the newest one there is
                    pthread_mutex_lock(&s->video_lock);
                    if (!s->video_head) late = 0;
                    pthread_mutex_unlock(&s->video_lock);
                }
                if (late && !dropping_since_us) dropping_since_us = now_us;
                if (late && now_us - dropping_since_us >= FILE_MAX_FROZEN_US) {
                    s->base_pts_us = AV_NOPTS_VALUE;   // pace() starts the clock again at this picture, its sound with it
                    set_shown(s, AV_NOPTS_VALUE, c->generation);      // (now, not after the pictures that were left out)
                } else if (late) {
                    s->last_pts_us = c->pos_us;
                    set_shown(s, c->pos_us, c->generation);     // its time has passed: the next one does not wait for it
                    if (in->cb.on_video_drop) in->cb.on_video_drop(in->cb.user);
                    av_frame_free(&c->frame);
                    free(c);
                    continue;
                }
            }
#ifdef __APPLE__
            // a picture that takes work gets it now, at ordinary priority; then only its pointer is left to hand over
            int as_is = !reshaped(s) && c->frame->format == AV_PIX_FMT_VIDEOTOOLBOX && c->frame->data[3] && app_takes_as_is((CVPixelBufferRef)c->frame->data[3]);
            if (!as_is && realtime) { release_realtime(0); realtime = 0; }
            CVPixelBufferRef ready = ready_picture(in, s, c->frame);
            if ((ready != NULL) != realtime) { realtime = ready != NULL; release_realtime(realtime); }
#endif
            MC_PACE_GAP();
            s->pacing_gen = c->generation;
            s->pacing_off_us = c->loop_off_us;
            int given = 0;
            if (s->base_pts_us == AV_NOPTS_VALUE && c->pos_us != AV_NOPTS_VALUE && !atomic_load(&in->paused) &&
                c->generation == atomic_load(&s->video_generation) && s->slice_file > 0 && big_clip(s->fmt->streams[s->vidx])) {
                atomic_store(&in->preroll, 1);          // (first: from here on the sound does not start the clock)
                pthread_mutex_lock(&in->audio_lock);
                int runs = in->clk_valid;               // after a pause the sound goes on at once: no wait
                pthread_mutex_unlock(&in->audio_lock);
                if (!runs) {
                    if (shown_pos(s, c->generation) == AV_NOPTS_VALUE) {      // (else the cue picture stands there: this one is the next)
                        atomic_store(&in->position_us, (long long)(c->pos_us - c->loop_off_us));
#ifdef __APPLE__
                        if (ready) in->cb.on_pixelbuffer(in->cb.user, (void *)ready, frame_pts_us(c->frame, s->fmt->streams[s->vidx]->time_base));
                        else
#endif
                        deliver_video(in, s, c->frame);
                        set_shown(s, c->pos_us, c->generation);
                        s->need_frame = 0;
                        given = 1;
                    }
                    gather_pictures(in, s, c);
                }
            }
            int out = pace(in, s, c->pos_us);
            atomic_store(&in->preroll, 0);
            // A seek/restart can happen while pace is sleeping. Never flash a stale pre-seek frame.
            if (given) dropping_since_us = 0;
            else if (!out && c->generation == atomic_load(&s->video_generation) && !atomic_load(&in->stop)) {
                if (c->pos_us != AV_NOPTS_VALUE)
                    atomic_store(&in->position_us, (long long)(c->pos_us - c->loop_off_us));
                int64_t q0 = raw_now_us() * 1000;
#ifdef __APPLE__
                if (ready) in->cb.on_pixelbuffer(in->cb.user, (void *)ready, frame_pts_us(c->frame, s->fmt->streams[s->vidx]->time_base));
                else
#endif
                deliver_video(in, s, c->frame);
                mc_replay_slow_note(13, q0);
                if (s->base_pts_us != AV_NOPTS_VALUE && c->pos_us != AV_NOPTS_VALUE) {    /* QC: due by the clip's clock, shown how much later */
                    int64_t late = file_now_us() - (s->base_wall_us + (c->pos_us - s->base_pts_us) * 1000 / s->cur_rate_milli);
                    mc_replay_slow_note(12, (raw_now_us() - late) * 1000);
                }
                set_shown(s, c->pos_us, c->generation);
                s->need_frame = 0;
                dropping_since_us = 0;
            }
#ifdef __APPLE__
            if (ready) CVPixelBufferRelease(ready);
#endif
        }
        av_frame_free(&c->frame);
        free(c);
    }
    return NULL;
}

static int decode_packet(mc_input *in, session *s, AVCodecContext *dec, AVPacket *pkt, int video, AVFrame *fr);

static int start_video_thread(mc_input *in, session *s) {
    if (!in->is_file || s->vidx < 0) return 0;
    struct { mc_input *in; session *s; } *ctx = malloc(sizeof(*ctx));
    if (!ctx) return -1;
    ctx->in = in; ctx->s = s;
    s->video_stop = 0;
    if (pthread_create(&s->video_thread, NULL, video_release_thread, ctx) != 0) {
        free(ctx);
        return -1;
    }
    s->video_thread_running = 1;
    return 0;
}

static void stop_video_thread(mc_input *in, session *s, int drain) {
    if (!s->video_thread_running) return;
    if (drain) {
        // Polled, not a plain cond wait: paused on the tail, the video thread never empties the queue,
        // and a stop / seek / restart must still get through.
        pthread_mutex_lock(&s->video_lock);
        while ((s->video_count > 0 || s->video_busy) && !wake_requested(in)) {      // (busy: the last one waits in its thread for Play)
            pthread_mutex_unlock(&s->video_lock);
            mc_sleep_us(2000);
            pthread_mutex_lock(&s->video_lock);
        }
        if (s->video_count > 0 || s->video_busy) drain = 0;   // interrupted: the rest of the queue is stale
        pthread_mutex_unlock(&s->video_lock);
    }
    pthread_mutex_lock(&s->video_lock);
    s->video_stop = 1;
    if (!drain) {
        clear_video_queue_locked(s);
        atomic_fetch_add(&s->video_generation, 1);   // the frame held in the pause loop is stale too: let go
    }
    pthread_cond_broadcast(&s->video_cond);
    pthread_mutex_unlock(&s->video_lock);
    pthread_join(s->video_thread, NULL);
    s->video_thread_running = 0;
}

/* The first picture from `t` on (file position) in a file of an even picture rate; else `t` itself. */
static int64_t on_picture(session *s, int64_t t) {
    if (s->vidx < 0 || s->nominal_fps_milli <= 0) return t;
    AVStream *vs = s->fmt->streams[s->vidx];
    double f = s->nominal_fps_milli / 1000.0, r = (double)lround(f * 1.001);
    if (vs->avg_frame_rate.den <= 0 || vs->r_frame_rate.den <= 0 || fabs(av_q2d(vs->avg_frame_rate) / f - 1) > 0.001 || fabs(av_q2d(vs->r_frame_rate) / f - 1) > 0.001) return t;
    if (fabs(f - (double)lround(f)) > 0.005 && fabs(r / 1.001 - f) < 0.002) f = r / 1.001;      // 29.97 is 30/1.001: an hour in, the rounded one is 4 ms off
    int64_t first = vs->start_time != AV_NOPTS_VALUE ? av_rescale_q(vs->start_time, vs->time_base, (AVRational){1, 1000000}) - s->start_us : 0;
    return (int64_t)(ceil((double)(t - 2000 - first) * f / 1e6) * 1e6 / f + 0.5) + first;
}

/* Where the sound ends at Mark Out (file position, 0 = no Mark Out): with the last picture before it, which shows to its own end. */
static int64_t sound_out(mc_input *in, session *s) {
    int64_t mo = atomic_load(&in->mark_out_us);
    return mo > 0 ? on_picture(s, mo) : 0;
}

/* MKV, FLV: the time stamps of the sound are whole milliseconds. */
static int whole_ms(session *s) { return s->aidx >= 0 && av_q2d(s->fmt->streams[s->aidx]->time_base) > 0.0005; }

static void deliver_audio(mc_input *in, session *s, AVFrame *f, int64_t pos_us) {
    if (!in->cb.on_audio) return;
    // Small rate offsets (59.94 ↔ 60 conform, ±1 %) keep audio: the resampler treats the source as
    // slightly slower/faster (0.1 % = 1.7 cents of pitch — inaudible) so audio stays locked to video.
    int arate = in->is_file ? atomic_load(&in->rate_milli) : 1000;
    if (arate < 990 || arate > 1010) arate = 1000;
    if (!s->swr || s->swr_rate != f->sample_rate || s->swr_fmt != f->format || s->swr_rate_milli != arate ||
        av_channel_layout_compare(&s->swr_layout, &f->ch_layout) != 0) {
        swr_free(&s->swr);
        AVChannelLayout out_layout = AV_CHANNEL_LAYOUT_STEREO;
        AVChannelLayout in_layout;
        if (f->ch_layout.order == AV_CHANNEL_ORDER_UNSPEC || f->ch_layout.nb_channels <= 0) {
            av_channel_layout_default(&in_layout, f->ch_layout.nb_channels > 0 ? f->ch_layout.nb_channels : 2);
        } else {
            av_channel_layout_copy(&in_layout, &f->ch_layout);
        }
        // 44.1 kHz x 0.999 is 44055.9: cut to 44055 the sound of a 60.00 file on 59.94 ran 21 ppm slow (77 ms an hour behind
        // its picture). Not a whole number: the same ratio in smaller terms, exact.
        int64_t in_rate = (int64_t)f->sample_rate * arate, out_rate = (int64_t)MC_AUDIO_RATE * 1000;
        int64_t g = in_rate % 1000 ? av_gcd(in_rate, out_rate) : 1000;
        if (swr_alloc_set_opts2(&s->swr, &out_layout, AV_SAMPLE_FMT_FLT, (int)(out_rate / g), &in_layout,
                                (enum AVSampleFormat)f->format, (int)(in_rate / g), 0, NULL) < 0 ||
            swr_init(s->swr) < 0) {
            swr_free(&s->swr);
            av_channel_layout_uninit(&in_layout);
            return;
        }
        av_channel_layout_uninit(&s->swr_layout);
        av_channel_layout_copy(&s->swr_layout, &f->ch_layout);
        av_channel_layout_uninit(&in_layout);
        s->swr_rate = f->sample_rate;
        s->swr_fmt = f->format;
        s->swr_rate_milli = arate;
    }
    int out_max = swr_get_out_samples(s->swr, f->nb_samples);
    if (out_max <= 0) return;
    if (out_max > s->abuf_frames) {
        free(s->abuf);
        s->abuf = (float *)malloc((size_t)out_max * 2 * sizeof(float));
        s->abuf_frames = s->abuf ? out_max : 0;
        if (!s->abuf) return;
    }
    uint8_t *out[1] = {(uint8_t *)s->abuf};
    int n = swr_convert(s->swr, out, out_max, (const uint8_t **)f->extended_data, f->nb_samples);
    float *snd = s->abuf;
    if (n > 0 && in->is_file && pos_us != AV_NOPTS_VALUE) {
        /* MKV and FLV write whole milliseconds: a block begins where the one before it ended, or every round is up to 1 ms short or long. */
        if (whole_ms(s) && s->alast_us > 0 && llabs(pos_us - s->alast_us) < 2000) pos_us = s->alast_us;
        /* Exact to the sample at Mark In / the seek target and at Mark Out: whole blocks (21 ms) made every round of a loop between
           them longer than its pictures, and the sound was put right every few rounds with a skip. */
        int64_t from = s->skip_until_us > 0 ? s->skip_until_us + s->loop_off_us : pos_us, mo = sound_out(in, s);
        int cut = from > pos_us ? (int)((from - pos_us) * MC_AUDIO_RATE / 1000 / arate) : 0;
        if (cut > n) cut = n;
        snd += (size_t)cut * 2; n -= cut;
        if (cut) pos_us = from;
        if (mo > 0) {
            int64_t most = (mo + s->loop_off_us - pos_us) * MC_AUDIO_RATE / 1000 / arate;
            if (most < n) n = most > 0 ? (int)most : 0;
        }
    }
    if (n > 0) {
        if (in->is_file && pos_us != AV_NOPTS_VALUE) {
            int64_t end = pos_us + (int64_t)n * arate * 1000 / MC_AUDIO_RATE;   // media µs of n samples
            if (end > s->aend_us) s->aend_us = end;
            s->alast_us = end;
        }
        if (in->is_file) queue_file_audio(in, snd, n, pos_us);
        else {
            if (in->cb.on_audio_pts && pos_us != AV_NOPTS_VALUE) in->cb.on_audio_pts(in->cb.user, pos_us + s->start_us);     // as frame_pts_us of a picture
            in->cb.on_audio(in->cb.user, s->abuf, n);
        }
    }
}

/* 3.0.2: SRT just connected. What came while the stream was looked at (and what the sender sends ahead) waits already, and shown from
   its first picture on it stayed as delay: it was then played off 4 % fast, so pictures were skipped for about 10 s and the sound was late
   for a minute or more. Leave it out until pictures come at their own pace: 100 ms of them (at least 3) that took 80 ms or longer.
   After 1.5 s it starts anyway. */
static int srt_catching_up(session *s, int64_t pts_us) {
    int64_t now = mc_now_us();
    if (!s->edge_t0_us) s->edge_t0_us = now;
    int n = s->edge_n++;
    s->edge_pts_us[n % 32] = pts_us;
    s->edge_wall_us[n % 32] = now;
    for (int k = 3; k <= n && k < 32; k++) {
        int64_t media = pts_us - s->edge_pts_us[(n - k) % 32];
        if (media < 100000) continue;
        if (now - s->edge_wall_us[(n - k) % 32] >= media * 4 / 5) s->edge_ok = 1;
        break;
    }
    if (now - s->edge_t0_us > 1500000) s->edge_ok = 1;
    return !s->edge_ok;
}

/* Live H.264/HEVC is opened without frame threads (open_decoder), which is right for the Mac's video hardware. When that refuses the
   stream, FFmpeg decodes it on one core: with more than half of the time gone in that, the decoder is opened again with threads. */
static void live_decode_time(session *s, const AVFrame *fr, int ret, int64_t us) {
    int64_t now = mc_now_us();
    s->dec_us += us;
    if (ret >= 0 && (fr->format == AV_PIX_FMT_VIDEOTOOLBOX || fr->hw_frames_ctx)) { s->dec_t0_us = 0; s->dec_us = 0; return; }
    if (!s->dec_t0_us) { s->dec_t0_us = now; s->dec_us = 0; return; }
    if (now - s->dec_t0_us < 2000000) return;
    if (s->dec_us * 2 > now - s->dec_t0_us) s->sw_reopen = 1;
    s->dec_t0_us = now; s->dec_us = 0;
}

static void drop_held(session *s) {
    if (s->held) av_frame_unref(s->held);
    s->held_ok = 0;
    s->held_shown = 0;
}

/* Where the picture track of a file ends (file position); the file's own end when the track does not say. 0 = unknown. */
static int64_t picture_end(session *s) {
    int64_t dur = s->fmt->duration > 0 ? s->fmt->duration : 0;
    if (s->vidx < 0) return dur;
    AVStream *vs = s->fmt->streams[s->vidx];
    if (vs->duration == AV_NOPTS_VALUE || vs->duration <= 0) return dur;
    int64_t e = av_rescale_q((vs->start_time != AV_NOPTS_VALUE ? vs->start_time : 0) + vs->duration, vs->time_base, (AVRational){1, 1000000}) - s->start_us;
    return e > 0 && (!dur || e < dur) ? e : dur;
}

/* The sound's clock: 0 = does not run, 1 = runs, 2 = has gone past the seek target already. */
static int sound_runs(mc_input *in, session *s) {
    pthread_mutex_lock(&in->audio_lock);
    int64_t at = in->clk_pos_us + (play_clock_locked(in, file_now_us()) - in->clk_play_us) * in->clk_rate / 1000;
    int r = !in->clk_valid ? 0 : at > s->skip_until_us + s->loop_off_us + LONG_STILL_US ? 2 : 1;
    pthread_mutex_unlock(&in->audio_lock);
    return r;
}

/* The picture before the seek target goes out as the one at the target; it stands until `end` (file position). `last` = no other
   one follows. Returns 1 when it was handled: the next picture then waits in the queue, also in a pause. */
static int show_held(mc_input *in, session *s, int64_t end, int last) {
    int64_t pos = s->skip_until_us, tl = pos + s->loop_off_us;
    long long mo = atomic_load(&in->mark_out_us);
    if (mo > 0 && pos >= mo) return 0;
    if (mo > 0 && end > mo) end = mo;
    if (end > pos && end + s->loop_off_us > s->vend_us) s->vend_us = end + s->loop_off_us;
    if (!s->video_thread_running) { deliver_video(in, s, s->held); s->need_frame = 0; return 0; }
    int runs = sound_runs(in, s);
    if (atomic_load(&in->paused)) {
        if (s->need_frame) {
            atomic_store(&in->position_us, (long long)pos);
            deliver_video(in, s, s->held);
            set_shown(s, tl, atomic_load(&s->video_generation));
            s->need_frame = 0;
        }
        // nothing follows that could start the clock on Play: this one does, and stands for what is left of it
        if (last && end - pos > LONG_STILL_US) queue_file_video(in, s, s->held, tl);
    } else if (runs == 2 || (runs && !s->loop_off_us)) {
        if (!s->held_shown) deliver_video(in, s, s->held);       // the sound has started without it: it must not start the clock again
        s->held_shown = 1;
        set_shown(s, tl, atomic_load(&s->video_generation));
        s->need_frame = 0;
    } else queue_file_video(in, s, s->held, tl);
    return 1;
}

/* Cued, a big clip without frame threads: a few pictures more are decoded, so that Play moves at once (4K: up to 12 pictures, about 150 MB in 8 bit, 300 MB in 10 bit). */
static int cue_ahead(session *s) {
    return s->slice_file > 0 && big_clip(s->fmt->streams[s->vidx]);
}

static int next_picture(session *s, AVCodecContext *dec, int video, AVFrame *fr) {
    if (!video || !s->ready_n) return avcodec_receive_frame(dec, fr);
    av_frame_move_ref(fr, s->ready[0]);
    av_frame_free(&s->ready[0]);
    for (int i = 1; i < s->ready_n; i++) s->ready[i - 1] = s->ready[i];
    s->ready[--s->ready_n] = NULL;
    return 0;
}

static int decode_packet(mc_input *in, session *s, AVCodecContext *dec, AVPacket *pkt, int video, AVFrame *fr) {
    int timed = video && !in->is_file && s->slice_only && !s->sw_reopen;     // live: does one core keep up? (O37)
    int64_t d0 = timed ? mc_now_us() : 0;
    AVPacket *again = video && pkt && s->slice_file == 1 ? av_packet_clone(pkt) : NULL;
    int ret = avcodec_send_packet(dec, pkt);
    if (again && ret != AVERROR(EAGAIN) && dec->sw_pix_fmt != AV_PIX_FMT_NONE) {       // (set when the decoder chose its format: not by a packet without a picture)
        /* The first picture tells whether the hardware takes the clip. If not, one core decodes it (4K60 at 0.8x): a new decoder with frame
           threads, before any picture has come out of this one, and the same packet again. */
        AVCodecContext *d = NULL;
        s->slice_file = dec->pix_fmt == AV_PIX_FMT_VIDEOTOOLBOX ? 2 : -1;
        /* Up to 1080p60 one core is enough (4K60 is four times that), and it stays: with frame threads the pictures before a long still
           come out only after it, too late. */
        AVStream *st = s->fmt->streams[s->vidx];
        if (s->slice_file < 0 && dec == s->vdec && big_clip(st)) d = open_decoder(in, s, st, 1, 0);
        if (d) {
            avcodec_free_context(&s->vdec);
            s->vdec = dec = d;
            ret = avcodec_send_packet(dec, again);
        }
    }
    av_packet_free(&again);
    if (video && in->is_file && dec->sw_pix_fmt != AV_PIX_FMT_NONE) atomic_store(&s->on_hw, dec->pix_fmt == AV_PIX_FMT_VIDEOTOOLBOX ? 1 : 2);
    if (timed) s->dec_us += mc_now_us() - d0;
    if (ret < 0 && ret != AVERROR(EAGAIN) && ret != AVERROR_EOF) return 0;  // skip corrupt packet
    for (;;) {
        d0 = timed ? mc_now_us() : 0;
        ret = next_picture(s, dec, video, fr);
        if (timed) live_decode_time(s, fr, ret, mc_now_us() - d0);
        if (ret == AVERROR(EAGAIN) || ret == AVERROR_EOF) break;
        if (ret < 0) break;
        if (video) s->vout++;
        AVRational tb = s->fmt->streams[video ? s->vidx : s->aidx]->time_base;
        int64_t pts = frame_pts_us(fr, tb);
        int64_t pos = pts == AV_NOPTS_VALUE ? AV_NOPTS_VALUE : pts - s->start_us;
        int after_held = 0;
        if (video && in->is_file && !s->ts_jumps && pos != AV_NOPTS_VALUE && s->skip_until_us > 0) {
            // The seek may land inside a picture that stands long: that one is shown, not the next one. How long it stands is known
            // when the next one comes (the durations in an MP4 with B-frames belong to other pictures).
            if (pos < s->skip_until_us - 2000) {
                if (!s->held) s->held = av_frame_alloc();
                if (s->held) {
                    av_frame_unref(s->held);
                    av_frame_move_ref(s->held, fr);
                    s->held_ok = 1;
                    s->held_shown = 0;
                }
            } else if (s->held_ok) {
                if (pos > s->skip_until_us + LONG_STILL_US && !atomic_load(&s->vflush)) after_held = show_held(in, s, pos, 0);
                drop_held(s);
            }
        }
        int64_t len = !video && in->is_file && fr->sample_rate > 0 ? (int64_t)fr->nb_samples * 1000000 / fr->sample_rate : 0;      // (deliver_audio cuts it)
        if (pos != AV_NOPTS_VALUE && s->skip_until_us > 0 && pos + len < s->skip_until_us - (len ? 0 : 2000)) {
            av_frame_unref(fr);  // still before the seek target
            continue;
        }
        if (video && atomic_load(&s->vflush)) {
            av_frame_unref(fr);   // a seek is replacing this stream position
            continue;
        }
        if (in->is_file && pos != AV_NOPTS_VALUE) {
            long long mo = video ? atomic_load(&in->mark_out_us) : sound_out(in, s);
            if (mo > 0 && pos >= mo + (!video && whole_ms(s) ? 1000 : 0)) { av_frame_unref(fr); continue; }   // past Mark Out (deliver_audio cuts to the sample)
        }
        if (video && !in->is_file && pts != AV_NOPTS_VALUE) mc_pic_trace(2, pts, 0, 0);
        if (!video && s->srt && s->vidx >= 0 && !s->edge_ok) {       // no picture comes (camera off, a long GOP, damaged): sound does not wait for it
            int64_t now = mc_now_us();
            if (!s->edge_snd_us) s->edge_snd_us = now;
            if (now - s->edge_snd_us > 1500000) s->edge_ok = 1;
        }
        if (s->srt && s->vidx >= 0 && in->cfg.catch_up && !s->edge_ok && pos != AV_NOPTS_VALUE && (!video || srt_catching_up(s, pos))) {
            av_frame_unref(fr);
            if (atomic_load(&in->stop)) return -1;
            continue;
        }
        int drives_clock = video || s->vidx < 0;
        int64_t tl = pos == AV_NOPTS_VALUE ? AV_NOPTS_VALUE : pos + s->loop_off_us;   // timeline position
        if (video && in->is_file && tl != AV_NOPTS_VALUE) {
            AVRational vtb = s->fmt->streams[s->vidx]->time_base;
            int64_t d = fr->duration > 0 ? av_rescale_q(fr->duration, vtb, (AVRational){1, 1000000})
                      : (s->nominal_fps_milli > 0 ? 1000000000LL / s->nominal_fps_milli : 16667);
            if (!s->ts_jumps && s->fmt->duration > pos && pos + d > s->fmt->duration) d = s->fmt->duration - pos;   // (see held: not always its own)
            long long mo = atomic_load(&in->mark_out_us);
            if (mo > 0 && pos + d > mo && (d > LONG_STILL_US || sound_out(in, s) == mo)) d = mo - pos;      // a long still ends at Mark Out too, as its sound
            if (tl + d > s->vend_us) s->vend_us = tl + d;
        }
        if (!video && in->is_file && !s->ts_jumps && tl != AV_NOPTS_VALUE && fr->sample_rate > 0) {      // (see quiet_leap)
            pthread_mutex_lock(&in->audio_lock);
            if (tl > s->snd_end_us + 5000000) { s->quiet_from_us = s->snd_end_us; s->quiet_to_us = tl; }
            s->snd_end_us = tl + (int64_t)fr->nb_samples * 1000000 / fr->sample_rate;
            pthread_mutex_unlock(&in->audio_lock);
        }
        // File audio must also be paced by its own PTS. MP4 commonly stores the final audio chunk
        // before the final video packets; delivering it immediately made the audio ring run dry
        // 200–350 ms before picture EOF, heard as a playlist transition dropout.
        if (drives_clock && !(in->is_file && video && s->video_thread_running)) {
            pace(in, s, tl);
            if (in->is_file && drives_clock && pos != AV_NOPTS_VALUE) atomic_store(&in->position_us, (long long)pos);
        }
        if (video) {
            if (in->is_file && s->video_thread_running && atomic_load(&in->paused) && !after_held) {
                // Keep a still preview while cued, without building a 4K frame queue or starting audio.
                if (s->need_frame) {
                    if (pos != AV_NOPTS_VALUE) atomic_store(&in->position_us, (long long)pos);
                    deliver_video(in, s, fr);
                    set_shown(s, tl, atomic_load(&s->video_generation));
                    s->need_frame = 0;
                    // no sound: only pictures can start the clock on Play, so one that stands long is there for that too, and stands its time
                    if (s->aidx < 0 && !s->seek_end && tl != AV_NOPTS_VALUE && s->vend_us - tl > LONG_STILL_US) queue_file_video(in, s, fr, tl);
                } else if (cue_ahead(s) || (!pkt && !s->seek_end)) queue_file_video(in, s, fr, tl);      // (cued near the end: a decoder with frame threads gives the last ones only now)
            } else if (in->is_file && s->video_thread_running) {
                queue_file_video(in, s, fr, tl);
            }
            else {
                deliver_video(in, s, fr);
                s->need_frame = 0;
            }
        } else if (in->is_file || (!atomic_load(&in->paused) && rate_audible(atomic_load(&in->rate_milli)))) {
            // Files: decoded audio is held on the play clock while paused (e.g. the packets read to
            // show the cue frame), so resuming has no audio hole.
            // The audio thread releases it FILE_AUDIO_LEAD_US ahead of the shared media clock (at another speed: not at all).
            deliver_audio(in, s, fr, tl);
        }
        av_frame_unref(fr);
        if (atomic_load(&in->stop)) return -1;
    }
    if (video && !pkt && s->held_ok) {       // the end of the file, and no picture from the seek target on: the last one stands there
        if (!atomic_load(&s->vflush) && !wake_requested(in)) show_held(in, s, picture_end(s), 1);
        drop_held(s);
    }
    return 0;
}

static void *video_decode_thread(void *opaque) {
    struct { mc_input *in; session *s; } *ctx = opaque;
    mc_input *in = ctx->in;
    session *s = ctx->s;
    free(ctx);
#ifdef __APPLE__
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INITIATED, 0);
#endif
    for (;;) {
        int show = 0;        // the sound plays, and no picture from the seek target on is in sight: it lies in a long still
        pthread_mutex_lock(&s->vpq_lock);
        for (;;) {
            if (atomic_load(&s->vdec_stop)) break;
            // Paused: decode only the cue/seek still, keep the rest queued for resume.
            int hold = (atomic_load(&in->paused) && !s->need_frame) || atomic_load(&s->vflush);
            if (hold && !atomic_load(&s->vflush) && cue_ahead(s)) {
                pthread_mutex_lock(&s->video_lock);
                hold = s->video_count >= FILE_PREROLL_PICTURES || (s->vpq_head && !s->vpq_head->pkt);      // (the end marker is for after the pause)
                pthread_mutex_unlock(&s->video_lock);
            }
            if (s->vpq_head && !hold) break;
            if (!hold && s->held_ok && !s->held_shown && sound_runs(in, s) == 2) { show = 1; break; }
            struct timespec ts;
            clock_gettime(CLOCK_REALTIME, &ts);
            ts.tv_nsec += 10 * 1000000;
            if (ts.tv_nsec >= 1000000000) { ts.tv_sec++; ts.tv_nsec -= 1000000000; }
            pthread_cond_timedwait(&s->vpq_cond, &s->vpq_lock, &ts);
        }
        pthread_mutex_unlock(&s->vpq_lock);
        if (atomic_load(&s->vdec_stop)) break;
        // Lock order: vdec_lock → vpq_lock (do_seek uses the same order).
        pthread_mutex_lock(&s->vdec_lock);
        if (atomic_load(&s->vflush)) {
            // Darwin mutexes are not fair: yield the decoder to a pending seek instead of
            // re-taking the lock and burning through seconds of stale packets.
            pthread_mutex_unlock(&s->vdec_lock);
            mc_sleep_us(1000);
            continue;
        }
        if (show) {
            if (s->held_ok && !s->held_shown && sound_runs(in, s) == 2) show_held(in, s, s->skip_until_us, 0);
        }
        pthread_mutex_lock(&s->vpq_lock);
        vpkt *p = s->vpq_head;
        if (p) {
            s->vpq_head = p->next;
            if (!s->vpq_head) s->vpq_tail = NULL;
            s->vpq_count--;
            s->vpq_bytes -= p->pkt ? p->pkt->size : 0;
            s->vpq_dur_us -= p->dur_us;
            s->vpq_busy = 1;
            pthread_cond_broadcast(&s->vpq_cond);
        }
        pthread_mutex_unlock(&s->vpq_lock);
        if (p) {
            int out0 = s->vout;
            if (p->pkt) {
                decode_packet(in, s, s->vdec, p->pkt, 1, s->vframe);
            } else {
                decode_packet(in, s, s->vdec, NULL, 1, s->vframe);   // drain at end of file
                atomic_store(&s->no_more, 1);
                avcodec_flush_buffers(s->vdec);
            }
            av_packet_free(&p->pkt);
            free(p);
            pthread_mutex_lock(&s->vpq_lock);
            s->vpq_dry = s->vout != out0 ? 0 : s->vpq_dry + 1;
            s->vpq_busy = 0;
            pthread_cond_broadcast(&s->vpq_cond);
            pthread_mutex_unlock(&s->vpq_lock);
        }
        pthread_mutex_unlock(&s->vdec_lock);
    }
    return NULL;
}

static int start_vdec_thread(mc_input *in, session *s) {
    if (!in->is_file || s->vidx < 0 || !s->video_thread_running) return 0;
    struct { mc_input *in; session *s; } *ctx = malloc(sizeof(*ctx));
    if (!ctx) return -1;
    ctx->in = in; ctx->s = s;
    atomic_store(&s->vdec_stop, 0);
    atomic_store(&s->vflush, 0);
    if (pthread_create(&s->vdec_thread, NULL, video_decode_thread, ctx) != 0) { free(ctx); return -1; }
    s->vdec_running = 1;
    return 0;
}

static void stop_vdec_thread(session *s) {
    if (!s->vdec_running) return;
    atomic_store(&s->vdec_stop, 1);
    pthread_mutex_lock(&s->vpq_lock);
    pthread_cond_broadcast(&s->vpq_cond);
    pthread_mutex_unlock(&s->vpq_lock);
    pthread_mutex_lock(&s->video_lock);
    pthread_cond_broadcast(&s->video_cond);
    pthread_mutex_unlock(&s->video_lock);
    pthread_join(s->vdec_thread, NULL);
    s->vdec_running = 0;
    pthread_mutex_lock(&s->vpq_lock);
    vpq_clear_locked(s);
    pthread_mutex_unlock(&s->vpq_lock);
}

static void vpq_timed_wait(session *s, int ms) {
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME, &ts);
    ts.tv_nsec += (long)ms * 1000000;
    if (ts.tv_nsec >= 1000000000) { ts.tv_sec++; ts.tv_nsec -= 1000000000; }
    pthread_cond_timedwait(&s->vpq_cond, &s->vpq_lock, &ts);
}

/* Demux thread: hand a video packet (or NULL = drain marker) to the decode thread.
   Takes ownership of pkt's data. Returns -1 when a command (seek/stop/restart) interrupted the wait. */
static int vpq_push(mc_input *in, session *s, AVPacket *pkt) {
    vpkt *p = (vpkt *)calloc(1, sizeof(*p));
    if (!p) return -1;
    if (pkt) {
        p->pkt = av_packet_alloc();
        if (!p->pkt) { free(p); return -1; }
        av_packet_move_ref(p->pkt, pkt);
        AVRational tb = s->fmt->streams[s->vidx]->time_base;
        p->dur_us = p->pkt->duration > 0 ? av_rescale_q(p->pkt->duration, tb, (AVRational){1, 1000000})
                  : (s->nominal_fps_milli > 0 ? 1000000000LL / s->nominal_fps_milli : 16667);
    }
    if (pkt) atomic_store(&s->no_more, 0);
    pthread_mutex_lock(&s->vpq_lock);
    while (s->vpq_count > 0 && !atomic_load(&s->vdec_stop) && !wake_requested(in) &&
           (s->vpq_dur_us >= VPQ_MAX_US || s->vpq_bytes >= VPQ_MAX_BYTES || s->vpq_count >= VPQ_MAX_COUNT))
        vpq_timed_wait(s, 10);
    if (atomic_load(&s->vdec_stop) || wake_requested(in)) {
        pthread_mutex_unlock(&s->vpq_lock);
        av_packet_free(&p->pkt);
        free(p);
        return -1;
    }
    if (s->vpq_tail) s->vpq_tail->next = p; else s->vpq_head = p;
    s->vpq_tail = p;
    s->vpq_count++;
    s->vpq_bytes += p->pkt ? p->pkt->size : 0;
    s->vpq_dur_us += p->dur_us;
    pthread_cond_broadcast(&s->vpq_cond);
    pthread_mutex_unlock(&s->vpq_lock);
    return 0;
}

static int has_queued_next(mc_input *in) {
    pthread_mutex_lock(&in->next_lock);
    int yes = in->next_url != NULL;
    pthread_mutex_unlock(&in->next_lock);
    return yes;
}

/* Sent to the end in a pause, and the last picture shows: the clip has ended there, whatever sound that picture still has. Play
   starts it over. With Loop on or a file queued it goes on from there instead. */
static int ended_in_pause(mc_input *in, session *s) {
    return s->seek_end && atomic_load(&in->paused) && !(s->need_frame && s->vidx >= 0) && !atomic_load(&in->loop) && !has_queued_next(in);
}

/* Wait until the decode thread consumed every queued packet. 0 if a command interrupted it. */
static void ahead_start(mc_input *in, session *s);
static int vpq_wait_drained(mc_input *in, session *s) {
    pthread_mutex_lock(&s->vpq_lock);
    while ((s->vpq_count > 0 || s->vpq_busy) && !atomic_load(&s->vdec_stop) && !wake_requested(in) && !ended_in_pause(in, s)) {
        pthread_mutex_unlock(&s->vpq_lock);
        ahead_start(in, s);          // everything has been read, the last 3 s run
        pthread_mutex_lock(&s->vpq_lock);
        if (s->vpq_count > 0 || s->vpq_busy) vpq_timed_wait(s, 10);
    }
    int ok = s->vpq_count == 0 && !s->vpq_busy;
    pthread_mutex_unlock(&s->vpq_lock);
    return ok;
}

/* A seek behind the last picture left every picture out: the old one stayed and the position was past the end. It goes to the
   last picture instead. Where only sound is left (a picture track that ends early) it stays: there the last picture stands. */
static int64_t seek_inside(session *s, int64_t t) {
    int64_t dur = s->ts_jumps || s->fmt->duration_estimation_method == AVFMT_DURATION_FROM_BITRATE ? 0 : s->fmt->duration;
    s->seek_end = dur > 0 && t >= dur;
    if (dur <= 0) return t;
    if (s->vidx < 0) return s->seek_end ? dur : t;
    int64_t vend = picture_end(s), one = s->nominal_fps_milli > 0 ? 1000000000LL / s->nominal_fps_milli : 16667;
    if (dur - vend >= 500000) return s->seek_end ? dur - 25000 : t;
    int64_t last = vend - one - (one < 40000 ? one / 2 : 20000);      // a little before the last picture: it is the first one from there on
    if (last < 0) last = 0;
    return t > last ? last : t;
}

static void drop_ready(session *s) {
    while (s->ready_n > 0) av_frame_free(&s->ready[--s->ready_n]);
    s->fed_dts = s->fed_pts = AV_NOPTS_VALUE;
}

/* A loop from a Mark In between two keyframes: everything from the keyframe on has to be decoded before its first picture, 60 pictures and
   more, while only 12 are in reserve: at every round pictures were left out and the last one stood. So a second decoder goes there
   during the last 3 s of the round, without haste, and takes over at the wrap. It holds the pictures its last packet gave, 16 at most
   (and what its frame threads keep). Big clips do so without a Mark In too: starting again takes their decoder longer than the reserve lasts. */
static int64_t start_point(mc_input *in);

static int is_ts(AVFormatContext *f) { return f->iformat && !strncmp(f->iformat->name, "mpegts", 6); }

/* .ts files have no table of keyframes: a seek lands on any picture, and nothing showed until the next keyframe, up to seconds too late. So look
   for the last keyframe before t (time stamp in the file, us) and go there. Its PTS, AV_NOPTS_VALUE = none found (then it is where the seek landed).
   where: from where on it was read. in: a new command ends it (NULL = the second reader, which has its own way to stop). */
static int64_t ts_seek(mc_input *in, AVFormatContext *f, int vidx, int64_t t, int64_t start, int64_t *where) {
    AVPacket *p = av_packet_alloc();
    int64_t key = AV_NOPTS_VALUE, from = t, seen = INT64_MAX;       // seen: from there on it has been looked at
    AVRational us = {1, 1000000};
    for (int64_t back = 1000000; p && back <= 16000000 && key == AV_NOPTS_VALUE; back *= 2) {
        from = t - back > start ? t - back : start;
        if (av_seek_frame(f, -1, from, AVSEEK_FLAG_BACKWARD) < 0) break;
        int64_t first = INT64_MAX;
        while (!(in && wake_requested(in)) && av_read_frame(f, p) >= 0) {
            AVRational tb = f->streams[p->stream_index]->time_base;
            int video = p->stream_index == vidx;
            int64_t dts = p->dts != AV_NOPTS_VALUE ? av_rescale_q(p->dts, tb, us) : AV_NOPTS_VALUE;
            if (video && (p->flags & AV_PKT_FLAG_KEY) && p->pts != AV_NOPTS_VALUE && av_rescale_q(p->pts, tb, us) <= t + 2000) key = p->pts;
            av_packet_unref(p);
            if (dts == AV_NOPTS_VALUE) continue;
            if (video && dts < first) first = dts;
            if (dts > (video ? t : t + 1000000) || (video && dts >= seen)) break;       // (a picture track may end long before the sound)
        }
        if (first < seen) seen = first;
        if (from == start || (in && wake_requested(in))) break;
    }
    av_packet_free(&p);
    *where = key != AV_NOPTS_VALUE ? from : t;
    av_seek_frame(f, -1, *where, AVSEEK_FLAG_BACKWARD);
    return key;
}

struct loop_ahead {
    pthread_t thread;
    atomic_int stop;
    int joined, useless, big;
    int hw;                       // the decoder on air is the Mac's video hardware: this one has to be too
    int64_t sp, start_us, fed_dts, fed_pts, key_pts;
    int64_t fed_max, ts_key, ts_from;     // (ts_from = AV_NOPTS_VALUE: ts_seek has not come to an end)
    int64_t at_pos[2], at_ts[2];  // the keyframe before Mark In and the one before that, from the table of the reader on air (-1 = not there)
    int by_pts, fed;              // no DTS to go by (MKV); the decoder has got something
    int vidx;
    enum AVCodecID codec_id;
    char *url;
    AVFormatContext *fmt;
    AVCodecContext *dec;
    AVFrame *pic[16];
    int n;
};

static int ahead_stopped(void *a) { return atomic_load(&((struct loop_ahead *)a)->stop); }

/* 1 = no use for this Mark In (a keyframe is there, or it cannot be done). */
static int ahead_run(struct loop_ahead *a) {
    for (int i = 0; i < 10 && !atomic_load(&a->stop); i++) mc_sleep_us(10000);       // not at the wrap itself
    a->fmt = avformat_alloc_context();
    if (!a->fmt) return 1;
    a->fmt->interrupt_callback = (AVIOInterruptCB){ahead_stopped, a};
    if (avformat_open_input(&a->fmt, a->url, NULL, NULL) < 0) return 1;
    AVPacket *look = av_packet_alloc();         // FLV: its streams are known when their first packet comes
    for (int i = 0; look && i < 200 && (int)a->fmt->nb_streams <= a->vidx && av_read_frame(a->fmt, look) >= 0; i++) av_packet_unref(look);
    av_packet_free(&look);
    if ((int)a->fmt->nb_streams <= a->vidx || a->fmt->streams[a->vidx]->codecpar->codec_id != a->codec_id) return 1;
    for (unsigned i = 0; i < a->fmt->nb_streams; i++) if ((int)i != a->vidx) a->fmt->streams[i]->discard = AVDISCARD_ALL;
    AVRational tb = a->fmt->streams[a->vidx]->time_base;
    int known = avformat_index_get_entries_count(a->fmt->streams[a->vidx]);
    for (int i = 1; i >= 0 && known < 2; i--) if (a->at_pos[i] >= 0) av_add_index_entry(a->fmt->streams[a->vidx], a->at_pos[i], a->at_ts[i], 0, 0, AVINDEX_KEYFRAME);
    int64_t ts_key = AV_NOPTS_VALUE;
    if (is_ts(a->fmt)) {
        int64_t from;
        ts_key = ts_seek(NULL, a->fmt, a->vidx, a->sp + a->start_us, a->start_us, &from);
        if (atomic_load(&a->stop)) return 1;
        if (ts_key == AV_NOPTS_VALUE) return 1;       // (the main reader looks for itself then)
        a->ts_key = ts_key;
        a->ts_from = from;
    } else if (av_seek_frame(a->fmt, a->vidx, av_rescale_q(a->sp + a->start_us, (AVRational){1, 1000000}, tb), AVSEEK_FLAG_BACKWARD) < 0) return 1;
    AVPacket *pkt = av_packet_alloc();
    AVFrame *f = av_frame_alloc();
    int there = 0, first = 1, again = 0;
    while (pkt && f && !there && !atomic_load(&a->stop) && av_read_frame(a->fmt, pkt) >= 0) {
        if (atomic_load(&a->stop) || (pkt->flags & AV_PKT_FLAG_CORRUPT)) break;      // a read that was cut off gives half a packet: the main reader has the whole one
        if (pkt->stream_index != a->vidx || (ts_key != AV_NOPTS_VALUE && pkt->pts != ts_key)) { av_packet_unref(pkt); continue; }
        ts_key = AV_NOPTS_VALUE;
        if (first) {
            if (pkt->pts == AV_NOPTS_VALUE || !(pkt->flags & AV_PKT_FLAG_KEY)) break;
            if (av_rescale_q(pkt->pts, tb, (AVRational){1, 1000000}) - a->start_us > a->sp + 2000) {       // FLV finds by DTS: this one shows after Mark In
                int64_t t = a->sp + a->start_us - 1000000;
                if (again++ || av_seek_frame(a->fmt, a->vidx, av_rescale_q(t > a->start_us ? t : a->start_us, (AVRational){1, 1000000}, tb), AVSEEK_FLAG_BACKWARD) < 0) break;
                av_packet_unref(pkt);
                continue;
            }
            if (!a->big && av_rescale_q(pkt->pts, tb, (AVRational){1, 1000000}) - a->start_us > a->sp - 100000) { a->key_pts = pkt->pts; break; }       // near enough
            a->by_pts = pkt->dts == AV_NOPTS_VALUE || strstr(a->fmt->iformat->name, "matroska");      // (MKV: made up, and not the same as the main reader's)
        }
        first = 0;
        if ((a->by_pts ? pkt->pts : pkt->dts) == AV_NOPTS_VALUE) break;
        int64_t t0 = mc_now_us();
        int r = avcodec_send_packet(a->dec, pkt);
        if (r == AVERROR(EAGAIN)) break;
        a->fed = 1;
        a->fed_dts = pkt->dts;
        a->fed_pts = pkt->pts;
        if (pkt->pts != AV_NOPTS_VALUE && pkt->pts > a->fed_max) a->fed_max = pkt->pts;
        av_packet_unref(pkt);
        if (a->hw && a->dec->sw_pix_fmt != AV_PIX_FMT_NONE && a->dec->pix_fmt != AV_PIX_FMT_VIDEOTOOLBOX) { a->fed = 0; break; }     // macOS gives no further one
        while (a->n < 16 && avcodec_receive_frame(a->dec, f) >= 0) {
            int64_t pts = frame_pts_us(f, tb), at = pts == AV_NOPTS_VALUE ? a->sp : pts - a->start_us;
            if (at < a->sp - 2000) while (a->n) av_frame_free(&a->pic[--a->n]);       // only the last one before it is needed (it may stand there)
            else there = 1;
            if ((a->pic[a->n] = av_frame_alloc())) av_frame_move_ref(a->pic[a->n++], f);
            else av_frame_unref(f);
        }
        int64_t took = mc_now_us() - t0;
        if (!there) mc_sleep_us(took > 20000 ? 20000 : took);        // half of the time belongs to the picture on air
    }
    av_packet_free(&pkt);
    av_frame_free(&f);
    return !a->fed;
}

static void *ahead_thread(void *arg) {
    struct loop_ahead *a = arg;
#ifdef __APPLE__
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INITIATED, 0);
#endif
    int useless = ahead_run(a);
    a->useless = useless && !atomic_load(&a->stop);       // (stopped on the way there says nothing)
    return NULL;
}

static void ahead_stop(session *s) {
    if (!s->ahead || s->ahead->joined) return;
    atomic_store(&s->ahead->stop, 1);
    pthread_join(s->ahead->thread, NULL);
    s->ahead->joined = 1;
}

static void ahead_free(session *s) {
    struct loop_ahead *a = s->ahead;
    if (!a) return;
    ahead_stop(s);
    while (a->n > 0) av_frame_free(&a->pic[--a->n]);
    avcodec_free_context(&a->dec);
    avformat_close_input(&a->fmt);
    free(a->url);
    free(a);
    s->ahead = NULL;
}

static void ahead_start(mc_input *in, session *s) {
    int64_t sp = start_point(in);
    int big = big_clip(s->fmt->streams[s->vidx]);
    if (sp > 0) sp = on_picture(s, sp);
    int want = atomic_load(&in->loop) && !has_queued_next(in) && s->vdec_running && (!s->ts_jumps || (is_ts(s->fmt) && !s->back_us)) && (big || sp > 100000) && sp != s->ahead_not_us && s->slice_file != 1 && atomic_load(&s->on_hw);
    if (want && s->ahead && s->ahead->sp == sp) return;
    ahead_free(s);
    if (!want) return;
    struct loop_ahead *a = calloc(1, sizeof(*a));
    if (!a) return;
    session *t = calloc(1, sizeof(*t));       // (open_decoder notes things there)
    AVStream *st = s->fmt->streams[s->vidx];
    if (t) {
        t->slice_file = s->slice_file < 0 && big ? -1 : 0;
        t->has_still = s->has_still;
        t->fmt = s->fmt;                      // (only looked at)
        a->dec = open_decoder(in, t, st, 1, 0);
        av_buffer_unref(&t->hw_device);
        free(t);
    }
    a->sp = sp; a->big = big; a->hw = atomic_load(&s->on_hw) == 1; a->start_us = s->start_us; a->vidx = s->vidx; a->codec_id = st->codecpar->codec_id;
    a->key_pts = a->fed_max = a->ts_key = a->ts_from = AV_NOPTS_VALUE;
    int64_t before = av_rescale_q(sp + s->start_us, (AVRational){1, 1000000}, st->time_base);
    for (int i = 0; i < 2; i++) {
        int e = strstr(s->fmt->iformat->name, "mp4") ? -1 : av_index_search_timestamp(st, before, AVSEEK_FLAG_BACKWARD);       // (MP4 has its own table)
        const AVIndexEntry *ie = e >= 0 ? avformat_index_get_entry(st, e) : NULL;
        a->at_pos[i] = ie ? ie->pos : -1;
        a->at_ts[i] = ie ? ie->timestamp : 0;
        if (ie) before = ie->timestamp - 1;
        else { while (++i < 2) a->at_pos[i] = -1; }
    }
    a->url = strdup(in->url);
    s->ahead = a;
    if (!a->dec || !a->url || pthread_create(&a->thread, NULL, ahead_thread, a) != 0) { a->joined = 1; ahead_free(s); s->ahead_not_us = sp; s->ahead_key_pts = AV_NOPTS_VALUE; }
}

/* At the wrap, both decoders idle: the one that is there already takes over, however far it has come. */
static void ahead_take(session *s, int64_t sp) {
    struct loop_ahead *a = s->ahead;
    if (!a) return;
    if (a->sp == sp && a->useless) { s->ahead_not_us = sp; s->ahead_key_pts = a->key_pts; }
    else if (a->sp == sp && a->fed && (!a->hw || a->dec->pix_fmt == AV_PIX_FMT_VIDEOTOOLBOX)) {
        pthread_mutex_lock(&s->vdec_lock);
        drop_ready(s);
        AVCodecContext *old = s->vdec;
        s->vdec = a->dec;
        a->dec = old;
        for (int i = 0; i < a->n; i++) { s->ready[i] = a->pic[i]; a->pic[i] = NULL; }
        s->ready_n = a->n;
        a->n = 0;
        if (a->by_pts) { s->fed_pts = a->fed_pts; s->fed_max = a->fed_max; s->fed_key = 0; }
        else s->fed_dts = a->fed_dts;
        pthread_mutex_unlock(&s->vdec_lock);
    }
    ahead_free(s);
}

static void do_seek(mc_input *in, session *s, int64_t target_us) {
    // Stop the decode thread's output first, then take the decoder from it.
    atomic_store(&s->vflush, 1);
    invalidate_media_clock(in);
    clear_audio_queue(in);
    ahead_free(s);      // (may take 20 ms and more: with the old sound still queued, a piece of it was heard after the seek)
    atomic_fetch_add(&s->video_generation, 1);
    clear_video_queue(s);
    if (s->vdec_running) pthread_mutex_lock(&s->vdec_lock);
    pthread_mutex_lock(&s->vpq_lock);
    vpq_clear_locked(s);
    pthread_mutex_unlock(&s->vpq_lock);
    clear_video_queue(s);
    target_us = target_us < 0 ? 0 : seek_inside(s, target_us);
    int64_t ts_key = AV_NOPTS_VALUE, ts_from;
    if (target_us > 0 && s->vidx >= 0 && is_ts(s->fmt)) ts_key = ts_seek(in, s->fmt, s->vidx, target_us + s->start_us, s->start_us, &ts_from);
    else av_seek_frame(s->fmt, -1, target_us + s->start_us, AVSEEK_FLAG_BACKWARD);
    s->back_us = s->back0_us = 0;
    s->dts_us[0] = s->dts_us[1] = AV_NOPTS_VALUE;
    if (s->vdec) avcodec_flush_buffers(s->vdec);
    if (s->adec) avcodec_flush_buffers(s->adec);
    drop_ready(s);
    drop_held(s);
    s->fed_pts = ts_key;         // (from there on: what lies before it cannot be decoded)
    s->fed_key = 1;
    s->base_pts_us = AV_NOPTS_VALUE;
    s->audio_base_pts_us = AV_NOPTS_VALUE;
    set_shown(s, AV_NOPTS_VALUE, atomic_load(&s->video_generation));
    s->skip_until_us = target_us;
    s->loop_off_us = 0;          // queues and clock were thrown away: the timeline restarts here
    s->vend_us = s->aend_us = s->alast_us = 0;
    pthread_mutex_lock(&in->audio_lock);
    s->snd_end_us = target_us;
    s->quiet_from_us = s->quiet_to_us = 0;
    pthread_mutex_unlock(&in->audio_lock);
    s->need_frame = 1;
    invalidate_media_clock(in);      // (again: that picture may have started it meanwhile)
    atomic_store(&in->position_us, (long long)target_us);
    atomic_store(&in->finished, 0);
    atomic_store(&s->vflush, 0);
    if (s->vdec_running) pthread_mutex_unlock(&s->vdec_lock);
}

static int64_t start_point(mc_input *in) {
    long long m = atomic_load(&in->mark_in_us);
    return m > 0 ? m : 0;
}

/* Gapless loop wrap at end of file. The decoders are already drained and flushed (EOF path) and the
   video decode thread is idle. Unlike do_seek, the decoded tail stays queued and the media clock keeps
   running: the next pass is decoded while the tail is presented, and its timestamps continue where
   this pass ended, so neither the pacer nor the audio release thread sees a discontinuity. */
static void loop_wrap(mc_input *in, session *s) {
    ahead_stop(s);
    int64_t sp = start_point(in);
    int64_t end = s->vend_us > s->aend_us ? s->vend_us : s->aend_us;
    if (end <= 0) { do_seek(in, s, sp); return; }   // nothing decoded this pass: plain seek
    // Audio track shorter than the picture: fill the rest with silence so the mixer doesn't run dry.
    int64_t hole = s->aend_us > 0 ? end - s->aend_us : 0;
    if (hole > 1000 && hole < 1000000 && s->aidx >= 0 && in->cb.on_audio) {
        int frames = (int)(hole * MC_AUDIO_RATE / 1000000);
        float *z = (float *)calloc((size_t)frames * 2, sizeof(float));
        if (z) queue_file_audio(in, z, frames, s->aend_us);
        free(z);
    }
    if (sp > 0) sp = on_picture(s, sp);      // whole pictures: the next round starts exactly one picture after the last one
    /* FLV, MKV…: reading goes on at the picture, and the sound that begins just before it lies before it in the file. MP4 finds both. */
    int64_t early = sp > 0 && s->aidx >= 0 && s->vidx >= 0 && !strstr(s->fmt->iformat->name, "mp4") ? 300000 : 0;       // (FLV finds by DTS, a few pictures before the time they show)
    int64_t ts_key = AV_NOPTS_VALUE, from = sp > early ? sp - early : 0;
    struct loop_ahead *a = s->ahead;
    if (sp > 0 && s->vidx >= 0 && is_ts(s->fmt) && !s->back_us) {      // looked for once for each Mark In, by the second reader if it can: this moment is short
        if (a && a->sp == sp && a->ts_from != AV_NOPTS_VALUE) { s->ts_sp = sp; s->ts_key = a->ts_key; s->ts_from = a->ts_from; }
        if (s->ts_sp == sp) av_seek_frame(s->fmt, -1, s->ts_from, AVSEEK_FLAG_BACKWARD);
        else {
            s->ts_sp = AV_NOPTS_VALUE;
            s->ts_key = ts_seek(in, s->fmt, s->vidx, sp + s->start_us, s->start_us, &s->ts_from);
            if (!wake_requested(in)) s->ts_sp = sp;
        }
        ts_key = s->ts_key;
    } else av_seek_frame(s->fmt, -1, from + s->start_us, AVSEEK_FLAG_BACKWARD);
    s->back_us = s->back0_us = 0;
    s->dts_us[0] = s->dts_us[1] = AV_NOPTS_VALUE;
    if (s->adec) avcodec_flush_buffers(s->adec);
    s->fed_dts = s->fed_pts = AV_NOPTS_VALUE;       // (a short round may have ended before a later packet came)
    ahead_take(s, sp);
    /* MKV, FLV: for the sound the file is read from a little before Mark In, which can be a whole keyframe earlier. Decoding those 60 pictures
       and more took longer than the reserve lasts, and none of them is needed: only from the keyframe at Mark In on. */
    if (early && s->fed_dts == AV_NOPTS_VALUE && s->fed_pts == AV_NOPTS_VALUE && sp == s->ahead_not_us && s->ahead_key_pts != AV_NOPTS_VALUE) { s->fed_pts = s->ahead_key_pts; s->fed_key = 1; }
    if (ts_key != AV_NOPTS_VALUE && s->fed_dts == AV_NOPTS_VALUE && s->fed_pts == AV_NOPTS_VALUE) { s->fed_pts = ts_key; s->fed_key = 1; }
    s->skip_until_us = sp;
    s->loop_off_us = end - sp;
    s->seek_end = 0;
    s->vend_us = s->aend_us = s->alast_us = end;
    pthread_mutex_lock(&in->audio_lock);
    s->snd_end_us = end;
    pthread_mutex_unlock(&in->audio_lock);
    atomic_store(&in->finished, 0);
}

/* How long (us) until everything of this file is out, 0 = now: the queues are empty and the clock has passed the end of the last
   picture and the last sound (plus 50 ms, for what the mixer still holds). -1 = a queue is not empty. Stands still in a pause. */
static int64_t tail_left(mc_input *in, session *s) {
    pthread_mutex_lock(&s->video_lock);
    int busy = s->video_count > 0 || s->video_busy;
    pthread_mutex_unlock(&s->video_lock);
    atomic_store(&in->tail_only, !busy);
    int64_t dur = s->fmt->duration > 0 ? s->fmt->duration : 0, v = s->vend_us;
    long long mo = atomic_load(&in->mark_out_us);
    if (dur && v > s->loop_off_us + dur) v = s->loop_off_us + dur;
    int64_t shown = shown_pos(s, atomic_load(&s->video_generation));
    if ((!dur || s->ts_jumps) && shown != AV_NOPTS_VALUE && v > shown + 1000000) v = shown + 1000000;
    if (mo > 0 && v > s->loop_off_us + mo) v = s->loop_off_us + mo;
    int64_t snd = s->ts_jumps ? s->alast_us : s->aend_us;      // stamps that jumped back: the end of what was queued last, not the latest stamp
    int64_t a = snd > 0 ? snd + (rate_audible(atomic_load(&in->rate_milli)) ? 50000 : 0) : 0, left = 0;
    pthread_mutex_lock(&in->audio_lock);
    // a picture shows and has not started the clock: the cue. None follows
    if (!busy && s->vidx >= 0 && shown != AV_NOPTS_VALUE && !in->clk_valid) atomic_store(&in->sound_starts, 1);
    if (in->audio_head) busy = 1;
    else if (in->clk_valid) {
        int64_t pos = in->clk_pos_us + (play_clock_locked(in, file_now_us()) - in->clk_play_us) * in->clk_rate / 1000;
        left = ((a > v ? a : v) - pos) * 1000 / in->clk_rate;
    }
    pthread_mutex_unlock(&in->audio_lock);
    return busy ? -1 : left > 0 ? left : 0;
}

/* Cued near the end of a clip without sound: everything has been read and decoded, no clock runs, and nothing stands in a sound queue
   that would show that Play is still to come. The clip has not ended, and the next one does not start, before Play. */
static int cued_at_end(mc_input *in, session *s) {
    if (!atomic_load(&in->paused)) return 0;
    if (!has_queued_next(in) && (atomic_load(&in->loop) || s->seek_end)) return 0;       // the next round may be made ready; sent to the end: ended_in_pause
    long long mo = atomic_load(&in->mark_out_us);
    if (mo > 0 && atomic_load(&in->position_us) >= mo) return 0;
    pthread_mutex_lock(&in->audio_lock);
    int silent = !in->audio_head && !in->clk_valid;
    pthread_mutex_unlock(&in->audio_lock);
    return silent;
}

/* End of media (or mark out). Returns 1 to keep reading, 0 to leave the session.
   seamless = called at the demuxer's end of file with the decoders drained (gapless loop possible). */
static int handle_end(mc_input *in, session *s, int seamless) {
    if (seamless && cued_at_end(in, s)) {
        while (!wake_requested(in) && cued_at_end(in, s)) mc_sleep_us(5000);
        if (wake_requested(in)) return !atomic_load(&in->stop);
    }
    // A pre-opened next session (also used for a one-item loop) is warmer and preserves the queued
    // tail than seeking the active VideoToolbox decoder after EOF.
    if (has_queued_next(in)) return 0;
    if (atomic_load(&in->loop)) {
        if (seamless) loop_wrap(in, s);
        else do_seek(in, s, start_point(in));
        return 1;
    }
    // "finished" pauses the clip or starts the next one: only once its last picture and sound are out.
    if (seamless) {
        int next = 0, loop = 0;
        int64_t left;
        while (!wake_requested(in) && !(next = has_queued_next(in)) && !(loop = atomic_load(&in->loop)) && !ended_in_pause(in, s) && (left = tail_left(in, s)) != 0)
        {
            long long mo = atomic_load(&in->mark_out_us);
            if (mo > 0 && atomic_load(&in->position_us) >= mo) break;       // set while the last seconds were read already
            mc_sleep_us(left > 0 && left < 5000 ? left : 5000);
        }
        atomic_store(&in->tail_only, 0);
        atomic_store(&in->sound_starts, 0);
        if (wake_requested(in)) return !atomic_load(&in->stop);
        if (next) return 0;
        if (loop) { loop_wrap(in, s); return 1; }        // switched on during the last moment: that one is still shown to its end
    }
    if (ended_in_pause(in, s)) clear_audio_queue(in);
    s->seek_end = 0;
    atomic_store(&in->finished, 1);
    status(in, MC_STATE_STOPPED, "재생 완료");
    while (!wake_requested(in) && !has_queued_next(in)) mc_sleep_us(20000);
    return !atomic_load(&in->stop) && wake_requested(in);
}

#define HDR_NOTE " · ⚠︎ HDR: 색이 흐리게 보일 수 있습니다 (SDR로 변환해 쓰세요)"

/* Software decoding of a live stream was too slow on one core: a new decoder with threads, from this keyframe on. */
static void reopen_live_decoder(mc_input *in, session *s) {
    s->sw_reopen = 0;
    s->slice_only = 0;
    AVCodecContext *d = open_decoder(in, s, s->fmt->streams[s->vidx], 1, 1);
    if (!d) return;
    decode_packet(in, s, s->vdec, NULL, 1, s->frame);      // the pictures the old one still holds
    avcodec_free_context(&s->vdec);
    s->vdec = d;
}

/* A recording that an encoder started again, or two .ts files put together: the time stamps go back on the way. What came after was
   taken for seconds late and left out. It goes on where the part before it ended; the picture and the sound move by the same time. */
static void stamps_go_on(session *s, AVPacket *p) {
    int k = p->stream_index == s->vidx ? 0 : p->stream_index == s->aidx ? 1 : -1;
    if (!s->ts_jumps || k < 0 || p->dts == AV_NOPTS_VALUE) return;
    AVRational us = {1, 1000000}, tb = s->fmt->streams[p->stream_index]->time_base;
    int64_t dts = av_rescale_q(p->dts, tb, us), last = s->dts_us[k];
    if (last != AV_NOPTS_VALUE && dts + s->back_us < last - 1000000) {
        int64_t len = p->duration > 0 ? av_rescale_q(p->duration, tb, us) : k == 0 && s->nominal_fps_milli > 0 ? 1000000000LL / s->nominal_fps_milli : 20000;
        s->back0_us = s->back_us;
        s->back_us = last + len - dts;
    }
    if (s->back_us) {
        // picture and sound are not cut at the same byte: one of them is still in the part before for a moment
        int rest = last != AV_NOPTS_VALUE && dts + s->back_us > last + 1000000 && dts + s->back0_us > last - 1000 && dts + s->back0_us < last + 1000000;
        int64_t add = av_rescale_q(rest ? s->back0_us : s->back_us, us, tb);
        p->dts += add;
        if (p->pts != AV_NOPTS_VALUE) p->pts += add;
        dts = av_rescale_q(p->dts, tb, us);
    }
    s->dts_us[k] = dts;
}

static void *input_thread(void *arg) {
    mc_input *in = (mc_input *)arg;
    int timeout_ms = in->cfg.timeout_ms > 0 ? in->cfg.timeout_ms : 5000;
    int attempt = 0;
    int64_t resume_us = -1;      // files: a read error: open again and go on from here
    int read_errors = 0;         // ... in a row, without getting on
    int failed = 0;              // files: ended on an error (its text stays on the input)
    int reopen_same = 0;   // a seek / restart in the tail: open this file again, not the preloaded next one
    while (!atomic_load(&in->stop)) {
        session s;
        atomic_store(&in->video_decode_mode, 0);
        status(in, MC_STATE_CONNECTING, in->is_file ? "여는 중" : "연결 대기 중");
        session *ready = NULL;
        pthread_mutex_lock(&in->next_lock);
        if (!reopen_same && in->preloaded && in->preloaded_url && strcmp(in->preloaded_url, in->url) == 0) {
            ready = in->preloaded; in->preloaded = NULL;
        }
        reopen_same = 0;
        pthread_mutex_unlock(&in->next_lock);
        int ret;
        if (ready) {
            s = *ready;
            // pthread synchronization objects cannot be copied. The preloader never starts the
            // presentation thread, so replace the copied pristine objects with local ones.
            session_sync_destroy(ready);
            session_sync_init(&s);
            s.video_head = s.video_tail = NULL;
            s.video_count = s.video_thread_running = s.video_stop = 0;
            atomic_init(&s.video_generation, 1);
            s.vpq_head = s.vpq_tail = NULL;
            s.vpq_count = s.vpq_busy = s.vdec_running = 0;
            s.vpq_bytes = s.vpq_dur_us = 0;
            atomic_init(&s.vdec_stop, 0);
            atomic_init(&s.vflush, 0);
            free(ready);
            atomic_store(&in->duration_us, s.fmt && s.fmt->duration > 0 ? (long long)s.fmt->duration : 0);
            atomic_store(&in->nominal_fps_milli, s.nominal_fps_milli);
            if (in->cb.on_audio_presence)
                in->cb.on_audio_presence(in->cb.user, s.aidx >= 0 ? 1 : 0);
            ret = 0;
        } else {
            ret = session_open(in, &s, in->url, 1);
        }
        if (ret < 0) {
            char err[128];
            av_strerror(ret, err, sizeof(err));
            session_end(in, &s);
            if (atomic_load(&in->stop)) break;
            status(in, MC_STATE_ERROR, "열기 실패: %s", err);
            if (in->is_file && resume_us >= 0 && ++read_errors <= 4) {       // the disk went away while playing: it may come back
                int64_t until = mc_now_us() + 1000000;
                while (!wake_requested(in) && mc_now_us() < until) mc_sleep_us(20000);
                reopen_same = 1;
                continue;
            }
            if (in->is_file) { failed = resume_us >= 0 ? 2 : 1; break; }
            attempt++;
            int64_t wait = attempt < 5 ? 1000000 : 3000000;
            int64_t until = mc_now_us() + wait;
            while (!atomic_load(&in->stop) && mc_now_us() < until) mc_sleep_us(50000);
            continue;
        }
        attempt = 0;
        status(in, MC_STATE_RUNNING, "%s%s%s%s",
               s.vdec ? s.vdec->codec->name : "",
               (s.vdec && s.adec) ? " + " : "",
               s.adec ? s.adec->codec->name : "", s.hdr ? HDR_NOTE : "");
        if (start_video_thread(in, &s) != 0 || start_vdec_thread(in, &s) != 0) {
            status(in, MC_STATE_ERROR, "비디오 출력 스케줄러 시작 실패");
            stop_vdec_thread(&s);
            stop_video_thread(in, &s, 0);
            session_end(in, &s);
            break;
        }
        if (in->is_file) {
            pthread_mutex_lock(&in->srt_lock);
            in->file_live = &s;
            pthread_mutex_unlock(&in->srt_lock);
        }
        int bad_packets = 0, read_failed = 0;
        if (resume_us >= 0) do_seek(in, &s, resume_us);
        else if (in->is_file && atomic_load(&in->mark_in_us) > 0) do_seek(in, &s, start_point(in));
        int reconnect = 0;
        while (!atomic_load(&in->stop)) {
            if (in->is_file) {
                long long req = atomic_exchange(&in->seek_req_us, -1);
                if (req >= 0 || atomic_load(&in->restart)) { resume_us = -1; read_errors = 0; }
                if (atomic_exchange(&in->restart, 0)) {
                    do_seek(in, &s, start_point(in));
                    if (!atomic_load(&in->finished)) status(in, MC_STATE_RUNNING, s.hdr ? "재생" HDR_NOTE : "재생");
                } else if (req >= 0) {
                    do_seek(in, &s, req);
                }
                if (ended_in_pause(in, &s)) {
                    if (!handle_end(in, &s, 0)) break;
                    continue;
                }
                if (atomic_load(&in->paused) && !(s.need_frame && s.vidx >= 0)) {
                    // Hold the current frame. Re-anchor both media clocks on resume:
                    // otherwise queued file audio has deadlines from before the pause
                    // and is released in a burst when playback starts again.
                    // Video re-anchors on resume. File audio runs on the play clock, which stood
                    // still during the pause, so its anchor and queued deadlines remain valid.
                    mc_sleep_us(20000);
                    if (!atomic_load(&s.long_still)) s.base_pts_us = AV_NOPTS_VALUE;   // (that wait keeps its own time)
                    continue;
                }
                long long mo = atomic_load(&in->mark_out_us);
                if (mo > 0 && atomic_load(&in->position_us) >= mo) {
                    if (!handle_end(in, &s, 0)) break;
                    continue;
                }
            }
            atomic_store(&in->io_deadline_us, in->is_file ? 0 : mc_now_us() + (int64_t)timeout_ms * 1000);
            if (s.pre_index < s.pre_count) {
                av_packet_move_ref(s.pkt, s.pre_pkts[s.pre_index]);
                av_packet_free(&s.pre_pkts[s.pre_index]);
                s.pre_index++;
                ret = 0;
            } else {
                if (in->is_file) mc_qc_disk(3);
                ret = av_read_frame(s.fmt, s.pkt);
            }
            if (ret >= 0 && in->is_file) {
                // With seconds of read-ahead, Mark Out is reached by the demuxer long before it is
                // on screen: treat it like end of file (DTS ≤ PTS, so every earlier frame is read).
                long long mo2 = atomic_load(&in->mark_out_us);
                int clock_idx = s.vidx >= 0 ? s.vidx : s.aidx;
                if (mo2 > 0 && s.pkt->stream_index == clock_idx) {
                    int64_t ts = s.pkt->dts != AV_NOPTS_VALUE ? s.pkt->dts : s.pkt->pts;
                    int64_t at = ts == AV_NOPTS_VALUE ? -1 : av_rescale_q(ts, s.fmt->streams[clock_idx]->time_base, (AVRational){1, 1000000}) - s.start_us;
                    if (at >= mo2) {
                        // the sound up to Mark Out may lie behind this picture in the file: only pictures are left out until it has come
                        if (s.vidx >= 0 && s.aidx >= 0 && at < mo2 + 500000 && (s.snd_end_us - s.loop_off_us < sound_out(in, &s) - 1000 ||
                            (whole_ms(&s) && s.aend_us - s.loop_off_us < sound_out(in, &s) - 100))) {
                            av_packet_unref(s.pkt);
                            continue;
                        }
                        av_packet_unref(s.pkt);
                        ret = AVERROR_EOF;
                    }
                }
            }
            if (ret < 0) {
                if (ret == AVERROR_EOF && in->is_file) {
                    if (s.vdec_running) {
                        // Let the decode thread present the tail, then reuse the normal end logic.
                        if (vpq_push(in, &s, NULL) < 0 || !vpq_wait_drained(in, &s)) continue;
                    } else if (s.vdec) {
                        decode_packet(in, &s, s.vdec, NULL, 1, s.frame);
                        avcodec_flush_buffers(s.vdec);
                    }
                    if (s.adec) decode_packet(in, &s, s.adec, NULL, 0, s.frame);
                    if (s.adec) avcodec_flush_buffers(s.adec);
                    // Looping keeps the decoded tail queued (loop_wrap) — no drain-and-wait here.
                    if (!handle_end(in, &s, 1)) break;
                    continue;
                }
                if (atomic_load(&in->stop)) break;
                char err[128];
                av_strerror(ret, err, sizeof(err));
                if (in->is_file && !s.ts_jumps) {
                    // Go on from where reading stopped, not from the beginning: a damaged packet is passed over, a disk that
                    // failed is opened again. Nothing gained in three times: the clip ends here.
                    if (ret == AVERROR_INVALIDDATA && ++bad_packets < 50) continue;
                    if (s.vdec_running && vpq_push(in, &s, NULL) == 0) vpq_wait_drained(in, &s);     // what was read is still played
                    int64_t end = s.vidx >= 0 ? s.vend_us : s.aend_us;
                    int64_t at = end > 0 ? end - s.loop_off_us : resume_us >= 0 ? resume_us : start_point(in);
                    int got_on = resume_us < 0 || at > resume_us + 1000000 || (s.loop_off_us > 0 && at > start_point(in) + 1000000);
                    read_errors = got_on ? 1 : read_errors + 1;
                    resume_us = at;
                    read_failed = 1;
                    if (read_errors > 3) {
                        failed = 2;
                        status(in, MC_STATE_ERROR, "읽기 오류: %s — 여기서 멈췄습니다", err);
                    } else {
                        status(in, MC_STATE_ERROR, "읽기 오류: %s — 이어서 다시 엽니다", err);
                    }
                    break;
                }
                status(in, MC_STATE_ERROR, "신호 끊김: %s — 재연결", err);
                reconnect = 1;
                break;
            }
            bad_packets = 0;
            if (in->is_file) stamps_go_on(&s, s.pkt);
            if (s.sw_reopen && s.pkt->stream_index == s.vidx && (s.pkt->flags & AV_PKT_FLAG_KEY)) reopen_live_decoder(in, &s);
            if (mc_pic_trace_on() && !in->is_file && s.pkt->stream_index == s.vidx && s.pkt->pts != AV_NOPTS_VALUE) {
                int64_t rx = 0, waited = 0;
                mc_srt_trace_take(s.srt, &rx, &waited);
                mc_pic_trace(1, av_rescale_q(s.pkt->pts, s.fmt->streams[s.vidx]->time_base, (AVRational){1, 1000000}), rx, waited);
            }
            if (in->is_file && s.pkt->stream_index == s.vidx && s.fed_dts != AV_NOPTS_VALUE) {
                if (s.pkt->dts != AV_NOPTS_VALUE && s.pkt->dts <= s.fed_dts) { av_packet_unref(s.pkt); continue; }     // its decoder has it already
                s.fed_dts = AV_NOPTS_VALUE;
            }
            if (in->is_file && s.pkt->stream_index == s.vidx && s.fed_pts != AV_NOPTS_VALUE) {
                int it = s.pkt->pts == s.fed_pts, past = (s.pkt->flags & AV_PKT_FLAG_KEY) && s.pkt->pts != AV_NOPTS_VALUE && s.pkt->pts > (s.fed_key ? s.fed_pts : s.fed_max);
                if (it || past) s.fed_pts = AV_NOPTS_VALUE;
                if (!past && !(it && s.fed_key)) { av_packet_unref(s.pkt); continue; }
            }
            if (s.pkt->stream_index == s.vidx) {
                if (s.vdec_running) vpq_push(in, &s, s.pkt);   // never blocks on decoded frames
                else decode_packet(in, &s, s.vdec, s.pkt, 1, s.frame);
            } else if (s.pkt->stream_index == s.aidx) {
                decode_packet(in, &s, s.adec, s.pkt, 0, s.frame);
            }
            av_packet_unref(s.pkt);
        }
        // At a natural file boundary present every queued picture before closing its decoder.
        // Commands and shutdown discard stale queued frames instead.
        int natural_end = !atomic_load(&in->stop) && !atomic_load(&in->restart) &&
                          atomic_load(&in->seek_req_us) < 0;
        stop_vdec_thread(&s);
        stop_video_thread(in, &s, natural_end);
        if (natural_end && in->is_file) {
            // Release the tail of this file's audio on its own clock before the next file
            // (playlist) restarts positions at zero.
            // (up to FILE_AUDIO_MAX_QUEUED_S of it: a file whose sound is longer than its picture)
            // (slower, it takes so much longer, heard or not: the next file does not start early)
            int64_t since = mc_now_us();
            int rate0 = atomic_load(&in->rate_milli);
            int cue = s.vidx >= 0 && shown_pos(&s, atomic_load(&s.video_generation)) != AV_NOPTS_VALUE;
            for (;;) {
                int rate = atomic_load(&in->rate_milli), slow = rate < 990;
                if (rate != rate0) { rate0 = rate; since = mc_now_us(); }
                int64_t until = since + 3000000LL * 1000 / (slow ? FFMAX(rate, 50) : 1000);
                if (atomic_load(&in->paused)) until = (since = mc_now_us()) + 3000000;
                pthread_mutex_lock(&in->audio_lock);
                int empty = in->audio_head == NULL;
                if (cue && !in->clk_valid) atomic_store(&in->sound_starts, 1);      // (see tail_left)
                pthread_mutex_unlock(&in->audio_lock);
                if (empty || (!slow && !rate_audible(rate)) || wake_requested(in) || mc_now_us() > until) break;      // (not heard: no wait)
                mc_sleep_us(2000);
            }
        }
        if (in->is_file) { clear_audio_queue(in); atomic_store(&in->sound_starts, 0); invalidate_media_clock(in); }
        session_end(in, &s);
        // A seek / restart that came in during this file's tail is meant for this file: reopen it
        // instead of moving on (the next item stays queued). Before, the seek landed in the next file.
        if (in->is_file && !atomic_load(&in->stop) &&
            (atomic_load(&in->seek_req_us) >= 0 || atomic_load(&in->restart))) { reopen_same = 1; failed = 0; continue; }
        if (read_failed && !atomic_load(&in->stop)) {
            if (!failed) {
                int64_t until = mc_now_us() + 300000;
                while (!wake_requested(in) && mc_now_us() < until) mc_sleep_us(20000);
                reopen_same = 1;
                continue;
            }
            if (atomic_load(&in->loop) && resume_us > start_point(in) + 1000000) {     // it plays up to there: round again
                resume_us = -1; read_errors = 0; failed = 0; reopen_same = 1;
                continue;
            }
        }
        resume_us = -1; read_errors = 0;
        char *next = NULL;
        for (;;) {
            pthread_mutex_lock(&in->next_lock);
            next = in->next_url;
            in->next_url = NULL;
            pthread_mutex_unlock(&in->next_lock);
            if (next || reconnect || !in->is_file || failed || atomic_load(&in->stop)) break;
            // the next file was taken back (mc_input_cancel_next) while this one ran out: it has simply ended
            atomic_store(&in->finished, 1);
            status(in, MC_STATE_STOPPED, "재생 완료");
            while (!wake_requested(in) && !has_queued_next(in)) mc_sleep_us(20000);
            if (wake_requested(in)) { reopen_same = 1; break; }
        }
        if (reopen_same) continue;
        if (next && !atomic_load(&in->stop)) {
            free(in->url);
            in->url = next;
            in->cfg.url = in->url;
            atomic_store(&in->position_us, 0);
            atomic_store(&in->duration_us, 0);
            atomic_store(&in->finished, 0);
            failed = 0;
            continue;
        }
        free(next);
        if (!reconnect && in->is_file) break;
        if (!atomic_load(&in->stop)) mc_sleep_us(500000);
    }
    if (failed && !atomic_load(&in->stop)) atomic_store(&in->open_failed, failed);     // the reason stays on the input
    else status(in, MC_STATE_STOPPED, "중지됨");
    return NULL;
}

mc_input *mc_input_open(const mc_input_config *cfg, mc_callbacks cb) {
    if (!cfg || !cfg->url) return NULL;
    mc_input *in = (mc_input *)calloc(1, sizeof(mc_input));
    if (in) {
        pthread_mutex_init(&in->srt_lock, NULL); pthread_mutex_init(&in->next_lock, NULL);
        pthread_mutex_init(&in->audio_lock, NULL); pthread_cond_init(&in->audio_cond, NULL);
    }
    if (!in) return NULL;
    in->cfg = *cfg;
    in->url = strdup(cfg->url);
    in->cfg.url = in->url;
    in->cb = cb;
    in->is_file = detect_is_file(cfg->url);
    atomic_init(&in->stop, 0);
    atomic_init(&in->restart, 0);
    atomic_init(&in->paused, 0);
    atomic_init(&in->preroll, 0);
    atomic_init(&in->loop, cfg->loop ? 1 : 0);
    atomic_init(&in->finished, 0);
    atomic_init(&in->rate_milli, 1000);
    atomic_init(&in->audio_extra_lead_us, 0);
    atomic_init(&in->seek_req_us, -1);
    atomic_init(&in->mark_in_us, -1);
    atomic_init(&in->mark_out_us, -1);
    atomic_init(&in->position_us, 0);
    atomic_init(&in->duration_us, 0);
    atomic_init(&in->nominal_fps_milli, 0);
    atomic_init(&in->video_decode_mode, 0);
    avformat_network_init();
    if (pthread_create(&in->audio_thread, NULL, audio_release_thread, in) != 0) {
        pthread_mutex_destroy(&in->audio_lock); pthread_cond_destroy(&in->audio_cond);
        pthread_mutex_destroy(&in->srt_lock); pthread_mutex_destroy(&in->next_lock);
        free(in->url); free(in); return NULL;
    }
    if (pthread_create(&in->thread, NULL, input_thread, in) != 0) {
        atomic_store(&in->stop, 1); pthread_cond_signal(&in->audio_cond); pthread_join(in->audio_thread, NULL);
        pthread_mutex_destroy(&in->audio_lock); pthread_cond_destroy(&in->audio_cond);
        pthread_mutex_destroy(&in->srt_lock); pthread_mutex_destroy(&in->next_lock);
        free(in->url);
        free(in);
        return NULL;
    }
    return in;
}

void mc_input_set_paused(mc_input *in, int paused) {
    if (!in) return;
    pthread_mutex_lock(&in->audio_lock);
    int64_t now = file_now_us();
    if (paused && !in->paused_since_us) in->paused_since_us = now;
    else if (!paused && in->paused_since_us) {
        in->pause_offset_us += now - in->paused_since_us;
        in->paused_since_us = 0;
    }
    atomic_store(&in->paused, paused ? 1 : 0);
    pthread_cond_signal(&in->audio_cond);
    pthread_mutex_unlock(&in->audio_lock);
}

void mc_input_set_loop(mc_input *in, int loop) {
    if (in) atomic_store(&in->loop, loop ? 1 : 0);
}

void mc_input_restart(mc_input *in) {
    if (in) atomic_store(&in->restart, 1);
}

void mc_input_seek(mc_input *in, int64_t position_us) {
    if (in) atomic_store(&in->seek_req_us, (long long)(position_us < 0 ? 0 : position_us));
}

void mc_input_set_marks(mc_input *in, int64_t in_us, int64_t out_us) {
    if (!in) return;
    atomic_store(&in->mark_in_us, (long long)in_us);
    atomic_store(&in->mark_out_us, (long long)out_us);
}

void mc_input_set_rate(mc_input *in, double rate) {
    if (!in) return;
    if (rate < 0.05) rate = 0.05;
    if (rate > 4) rate = 4;
    atomic_store(&in->rate_milli, (int)(rate * 1000 + 0.5));
}

void mc_input_set_audio_lead_us(mc_input *in, int64_t lead_us) {
    if (!in) return;
    if (lead_us < 0) lead_us = 0;
    if (lead_us > 1000000) lead_us = 1000000;
    atomic_store(&in->audio_extra_lead_us, (long long)lead_us);
}

void mc_input_queue_next(mc_input *in, const char *url) {
    if (!in || !url || !url[0]) return;
    char *copy = strdup(url);
    if (!copy) return;
    pthread_mutex_lock(&in->next_lock);
    free(in->next_url);
    in->next_url = copy;
    if (!in->preload_running) {
        preload_job *job = (preload_job *)calloc(1, sizeof(*job));
        if (job) {
            job->in = in;
            job->url = strdup(url);
            if (job->url) {
                in->preload_running = 1;
                if (pthread_create(&in->preload_thread, NULL, preload_next, job) == 0) {
                    pthread_detach(in->preload_thread);
                } else {
                    in->preload_running = 0;
                    free(job->url); free(job);
                }
            } else free(job);
        }
    }
    pthread_mutex_unlock(&in->next_lock);
}

int mc_input_cancel_next(mc_input *in) {
    if (!in) return 0;
    pthread_mutex_lock(&in->next_lock);
    int had = in->next_url != NULL;
    free(in->next_url);
    in->next_url = NULL;
    pthread_mutex_unlock(&in->next_lock);
    return had;      // (what was opened ahead is closed by the next preload or by mc_input_close, not on the caller's thread)
}

int mc_input_open_failed(mc_input *in) { return in ? atomic_load(&in->open_failed) : 0; }

/* Both picture queues are empty (the one on its way to the screen does not count). */
static int no_picture_waits(mc_input *in) {
    int none = 0;
    pthread_mutex_lock(&in->srt_lock);
    session *s = in->file_live;
    if (s && s->vidx >= 0) {
        pthread_mutex_lock(&s->vpq_lock);
        none = s->vpq_count == 0 && !s->vpq_busy;
        pthread_mutex_unlock(&s->vpq_lock);
        pthread_mutex_lock(&s->video_lock);
        if (s->video_count > 0) none = 0;
        pthread_mutex_unlock(&s->video_lock);
    }
    pthread_mutex_unlock(&in->srt_lock);
    return none;
}

int mc_input_holds_picture(mc_input *in) {
    if (!in || !in->is_file) return 0;
    int64_t now = file_now_us(), due = atomic_load(&in->pic_due_us);
    if (due) return now < due + 500000;                  // the next picture is ready and waits for its time
    if (atomic_load(&in->tail_only)) return 1;           // the last one has been shown
    pthread_mutex_lock(&in->audio_lock);
    int sound = in->audio_released_us && now - in->audio_released_us < 500000;
    pthread_mutex_unlock(&in->audio_lock);
    if (!sound) return 0;
    // the sound goes on and there is no picture to show: none in the queues, and the decoder is not swallowing them
    int empty = 0;
    pthread_mutex_lock(&in->srt_lock);
    session *s = in->file_live;
    if (s) {
        pthread_mutex_lock(&s->vpq_lock);
        empty = s->vpq_count == 0 && !s->vpq_busy && s->vpq_dry < 40;
        pthread_mutex_unlock(&s->vpq_lock);
        pthread_mutex_lock(&s->video_lock);
        if (s->video_count > 0 || s->video_busy) empty = 0;
        pthread_mutex_unlock(&s->video_lock);
    }
    pthread_mutex_unlock(&in->srt_lock);
    return empty;
}

double mc_input_nominal_fps(mc_input *in) {
    return in ? atomic_load(&in->nominal_fps_milli) / 1000.0 : 0;
}

void mc_input_get_position(mc_input *in, int64_t *position_us, int64_t *duration_us, int *finished) {
    if (!in) return;
    if (position_us) *position_us = atomic_load(&in->position_us);
    if (duration_us) *duration_us = atomic_load(&in->duration_us);
    if (finished) *finished = atomic_load(&in->finished);
}

void mc_input_close(mc_input *in) {
    if (!in) return;
    atomic_store(&in->stop, 1);
    pthread_mutex_lock(&in->audio_lock); pthread_cond_signal(&in->audio_cond); pthread_mutex_unlock(&in->audio_lock);
    pthread_join(in->thread, NULL);
    pthread_join(in->audio_thread, NULL);
    clear_audio_queue(in);
    for (;;) {
        pthread_mutex_lock(&in->next_lock);
        int running = in->preload_running;
        pthread_mutex_unlock(&in->next_lock);
        if (!running) break;
        mc_sleep_us(1000);
    }
    pthread_mutex_lock(&in->next_lock);
    free(in->next_url);
    in->next_url = NULL;
    session *ready = in->preloaded;
    in->preloaded = NULL;
    pthread_mutex_unlock(&in->next_lock);
    if (ready) { session_end(in, ready); free(ready); }
    pthread_mutex_destroy(&in->srt_lock);
    pthread_mutex_destroy(&in->next_lock);
    pthread_mutex_destroy(&in->audio_lock);
    pthread_cond_destroy(&in->audio_cond);
    free(in->preloaded_url);
    free(in->url);
    free(in);
}

int mc_input_srt_stats(mc_input *in, mc_srt_stats *out) {
    memset(out, 0, sizeof(*out));
    if (!in) return 0;
    pthread_mutex_lock(&in->srt_lock);
    int ok = in->srt_live != NULL;
    if (ok) mc_srt_get_stats(in->srt_live, out);
    pthread_mutex_unlock(&in->srt_lock);
    return ok;
}

int mc_input_video_decode_mode(mc_input *in) {
    return in ? atomic_load(&in->video_decode_mode) : 0;
}

int mc_input_get_audio_queue_stats(mc_input *in, mc_input_audio_queue_stats *out) {
    if (!out) return 0;
    memset(out, 0, sizeof(*out));
    if (!in || !in->is_file) return 0;
    pthread_mutex_lock(&in->audio_lock);
    out->queued_frames = in->audio_queue_frames;
    out->peak_queued_frames = in->audio_queue_peak_frames;
    out->late_chunks = in->audio_late_chunks;
    out->max_lateness_us = in->audio_max_lateness_us;
    pthread_mutex_unlock(&in->audio_lock);
    return 1;
}

void mc_input_reset_audio_queue_stats(mc_input *in) {
    if (!in) return;
    pthread_mutex_lock(&in->audio_lock);
    in->audio_queue_peak_frames = in->audio_queue_frames;
    in->audio_late_chunks = 0;
    in->audio_max_lateness_us = 0;
    pthread_mutex_unlock(&in->audio_lock);
}

const char *mc_core_version(void) {
    static char buf[128];
    // runtime version of the FFmpeg that is actually loaded, and its license (LGPL build has no GPL parts)
    snprintf(buf, sizeof(buf), "FFmpeg %s · %s", av_version_info(), avcodec_license());
    return buf;
}
