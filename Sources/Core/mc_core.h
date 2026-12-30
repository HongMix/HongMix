// HongMix media core — public C API consumed by the Swift engine.
// All audio crossing this API is 48 kHz, 2-channel, interleaved float32.
// All video crossing this API is 8-bit BGRA (premultiplied alpha is NOT assumed).
#ifndef MC_CORE_H
#define MC_CORE_H

#include <stdint.h>
#include <stddef.h>
#include "mc_srt.h"
#include "mc_stream_url.h"   /* 3.0.0 (#124): RTMP(S) address clean-up */

#ifdef __cplusplus
extern "C" {
#endif

#define MC_AUDIO_RATE 48000
#define MC_AUDIO_CHANNELS 2

enum {
    MC_STATE_IDLE = 0,
    MC_STATE_CONNECTING = 1,
    MC_STATE_RUNNING = 2,
    MC_STATE_ERROR = 3,
    MC_STATE_STOPPED = 4
};

typedef void (*mc_video_cb)(void *user, const uint8_t *bgra, int width, int height, int stride, int64_t pts_us);
typedef void (*mc_audio_cb)(void *user, const float *stereo, int frames);
typedef void (*mc_status_cb)(void *user, int state, const char *message);
/* Reports whether the opened FFmpeg session has a usable audio decoder. This is metadata,
   delivered before playback so the mixer can allocate its strip without waiting for PCM. */
typedef void (*mc_audio_presence_cb)(void *user, int present);
/* Hardware-decoded frame (macOS: CVPixelBufferRef, usually NV12 IOSurface). Only valid during the call;
   retain it to keep it. When set, VideoToolbox frames skip the CPU download + BGRA conversion. */
typedef void (*mc_pixelbuffer_cb)(void *user, void *pixel_buffer, int64_t pts_us);
typedef void (*mc_video_drop_cb)(void *user);
/* File audio (2.8.9 lip sync): the next on_audio chunk is due this many microseconds from now (INT64_MIN: not
   known yet). Optional. */
typedef void (*mc_audio_due_cb)(void *user, int64_t due_in_us);
/* 2.9.6 NDI receive as UYVY (Settings › Engine, off by default): packed 4:2:2 video range (U Y0 V Y1).
   When set, the NDI receiver asks for UYVY (BGRA only for senders with alpha, which still go to on_video). */
typedef void (*mc_video_uyvy_cb)(void *user, const uint8_t *uyvy, int width, int height, int stride, int64_t pts_us);

/* Live streams: the source time stamp of the next on_audio chunk's first frame, on the same time line as the pictures' pts_us.
   Optional. */
typedef void (*mc_audio_pts_cb)(void *user, int64_t pts_us);

typedef struct {
    mc_video_cb on_video;
    mc_audio_cb on_audio;
    mc_status_cb on_status;
    void *user;
    mc_pixelbuffer_cb on_pixelbuffer;
    mc_video_drop_cb on_video_drop;
    mc_audio_presence_cb on_audio_presence;
    mc_audio_due_cb on_audio_due;
    mc_video_uyvy_cb on_video_uyvy;
    mc_audio_pts_cb on_audio_pts;
} mc_callbacks;

/* ------------------------------------------------------------------ */
/* FFmpeg input: files, SRT (caller/listener), RTMP pull, HLS, UDP ... */
/* ------------------------------------------------------------------ */
typedef struct mc_input mc_input;

typedef struct {
    int64_t queued_frames;       // decoded file audio waiting for its PTS deadline
    int64_t peak_queued_frames;  // high-water mark since reset (48 kHz stereo frames)
    uint64_t late_chunks;        // chunks released after their scheduled wall-clock deadline
    int64_t max_lateness_us;     // worst observed release lateness since reset
} mc_input_audio_queue_stats;

typedef struct {
    const char *url;      // file path or URL (srt://, rtmp://, udp://, http(s)://)
    int loop;             // loop files at EOF
    int realtime;         // -1 = auto (files paced, live not), 0 = off, 1 = on
    int low_latency;      // nobuffer / small probe for live
    int hwaccel;          // try VideoToolbox decode
    int timeout_ms;       // no-data timeout before reconnect (live), 0 = 5000
    int catch_up;         // live: 1 = a late picture does not move the clock unless the stream stays late (livePictureClock)
    int upright;          // files: 1 = turned and with square pixels as the file says (phone video, anamorphic), 0 = as stored
} mc_input_config;

mc_input *mc_input_open(const mc_input_config *cfg, mc_callbacks cb);
void mc_input_close(mc_input *in);
void mc_input_restart(mc_input *in);       // seek to start (files)
/* 3.0.2: Program's tick, for file playback to stay half way between two of them (render thread, every tick). */
void mc_input_note_program_tick(int64_t due_ns, int64_t frame_ns);
/* QC: mode 0 normal, 1 never align (start at phase_us after a tick), 2 start there, then align; drift_ppm = file clock error. */
void mc_input_test_clip_clock(int mode, int phase_us, int drift_ppm);
/* QC: the way of every live picture, from the socket to the render tick that used it. Only with HONGMIX_PIC_TRACE=<file.csv> in the
   environment; without it one int is read per call and nothing is written. Kinds: 1 demuxed, 2 decoded, 3 due, 4 stored, 5 picked, 6 tick. */
extern int mc_pic_trace_flag;
void mc_pic_trace_write(int kind, int64_t pts_us, int64_t a, int64_t b);
static inline int mc_pic_trace_on(void) { return mc_pic_trace_flag; }
static inline void mc_pic_trace(int kind, int64_t pts_us, int64_t a, int64_t b) {
    if (mc_pic_trace_flag) mc_pic_trace_write(kind, pts_us, a, b);
}
void mc_input_set_paused(mc_input *in, int paused);  // files: pause/resume playback
void mc_input_set_loop(mc_input *in, int loop);
void mc_input_seek(mc_input *in, int64_t position_us);              // files
void mc_input_set_marks(mc_input *in, int64_t in_us, int64_t out_us); // -1 = no mark
void mc_input_set_rate(mc_input *in, double rate);                  // files: 0.05 ... 4.0 (audio muted when != 1)
/* Files: release decoded audio up to 1 s earlier than usual (negative per-input audio delay). 0 = normal. */
void mc_input_set_audio_lead_us(mc_input *in, int64_t lead_us);
/* Queue the next file on the existing decoder thread. It opens immediately at EOF, avoiding the
   close/join/new-thread gap used by UI-level playlists. */
void mc_input_queue_next(mc_input *in, const char *url);
/* Takes the queued file back. 1 = done, 0 = there was none (or it plays already). */
int mc_input_cancel_next(mc_input *in);
/* Files: the input has ended on an error: 1 = could not be opened, 2 = could not be read on. Close it and open a new one to try again. */
int mc_input_open_failed(mc_input *in);
/* Files: 1 = the picture stands because the file has no other one now (a long still, a picture shorter than its sound, the last
   moment), 0 = it should be moving. For the freeze watchdog. */
int mc_input_holds_picture(mc_input *in);
double mc_input_nominal_fps(mc_input *in);                          // declared stream rate, 0 = unknown
void mc_input_get_position(mc_input *in, int64_t *position_us, int64_t *duration_us, int *finished);
/* SRT link statistics (1 = this input is a connected SRT session). Any thread. */
int mc_input_srt_stats(mc_input *in, mc_srt_stats *out);
/* Video decoder selected for delivered frames: 0 = no frame yet, 1 = VideoToolbox, 2 = software. */
int mc_input_video_decode_mode(mc_input *in);
int mc_input_get_audio_queue_stats(mc_input *in, mc_input_audio_queue_stats *out);
void mc_input_reset_audio_queue_stats(mc_input *in);

/* Single-producer/single-consumer float stereo queue for CoreAudio render callbacks.
   Reads are lock-free and never allocate; when full, new frames are dropped. */
typedef struct mc_audio_ring mc_audio_ring;
mc_audio_ring *mc_audio_ring_create(int capacity_frames);
void mc_audio_ring_destroy(mc_audio_ring *ring);
int mc_audio_ring_available(const mc_audio_ring *ring);
int mc_audio_ring_write(mc_audio_ring *ring, const float *stereo, int frames);
int mc_audio_ring_read(mc_audio_ring *ring, float *stereo, int frames);
int mc_audio_ring_skip(mc_audio_ring *ring, int frames);
void mc_audio_ring_clear(mc_audio_ring *ring); /* call only while producer/consumer are stopped */
uint64_t mc_audio_ring_short_reads(const mc_audio_ring *ring);
uint64_t mc_audio_ring_short_frames(const mc_audio_ring *ring);
uint64_t mc_audio_ring_priming_silence_frames(const mc_audio_ring *ring);
void mc_audio_ring_note_priming_silence(mc_audio_ring *ring, uint64_t frames);
void mc_audio_ring_reset_diagnostics(mc_audio_ring *ring);

/* Opens a media file and decodes its first picture (run in a separate process: HongMix --probe). One JSON
   line in out. 0 = usable, -1 = not (reason in the JSON). */
int mc_probe_file(const char *path, char *out, int outlen);
/* 2.9.5: FFmpeg error line logged on the calling thread (mc_log.c → mc_output.c, per output thread). */
void mc_output_note_av_error(const char *line);
/* FFmpeg errors (av_log level <= AV_LOG_ERROR) to `sink`, from any thread; NULL restores the default. */
void mc_log_set_sink(void (*sink)(const char *line));

/* Clock-drift compensating reader for live inputs (one per input, mixer thread only).
   Reads `frames` frames from a circular stereo buffer (`available` queued at `read_index`) at a
   slowly adapted ratio that keeps the queue near `target` frames. Returns frames produced
   (< frames = underrun: the tail is faded and zero-filled; caller should re-prime);
   *consumed = ring frames to advance. No allocation, no locks. */
typedef struct mc_audio_drift mc_audio_drift;
mc_audio_drift *mc_audio_drift_create(void);
void mc_audio_drift_destroy(mc_audio_drift *d);
void mc_audio_drift_reset(mc_audio_drift *d, int keep_rate); /* keep_rate: keep the learned clock offset */
double mc_audio_drift_ratio(const mc_audio_drift *d);
/* The next read's rate (input frames per output frame - 1) from a caller that knows the time stamps; the fill level is not used then. */
void mc_audio_drift_steer(mc_audio_drift *d, double dev);
int mc_audio_drift_read(mc_audio_drift *d, const float *ring, int capacity, int read_index, int available,
                        int target, float *out, int frames, int *consumed);
/* Lock-free ring (consumer thread) read through a drift reader; keeps the queue near `target` frames. */
int mc_audio_ring_read_drift(mc_audio_ring *ring, mc_audio_drift *d, int target, float *dst, int frames);

/* ------------------------------------------------------------------ */
/* FFmpeg output: RTMP/RTMPS, SRT, UDP streaming and file recording    */
/* ------------------------------------------------------------------ */
typedef struct mc_output mc_output;

typedef struct {
    const char *url;          // rtmp://..., srt://..., /path/file.mov
    const char *format;       // optional muxer override ("flv", "mpegts", "mov", "mp4")
    int width, height;
    int fps_num, fps_den;
    int video_kbps;           // ignored for ProRes
    int audio_kbps;
    const char *video_codec;  // "h264", "hevc", "prores"
    int keyint_frames;        // GOP length; 0 = 2 seconds
    int reconnect;            // auto reconnect on network failure
    int hardware;             // prefer VideoToolbox encoders
    int pixelbuffer_input;    // frames arrive via mc_output_push_pixelbuffer (zero-copy to VideoToolbox)
    int delay_ms;             // broadcast delay: encoded packets are held this long before going out (0 = live)
    const char *delay_dir;    // optional: hold the delay on disk in this folder (1-minute segment files,
                              // deleted as they air); NULL = RAM. Falls back to RAM if the disk fails/fills.
    int extra_audio_tracks;   // multitrack recording: extra stereo audio tracks (0…MC_MAX_XTRACKS), fed by
                              // mc_output_push_audio_tracks (track 1 = the normal audio)
    /* Packet sink (instant replay): when set, encoded video packets go here instead of a file/stream
       (use url "replay:" with format "null"). `frame` = the tick passed to push_video/pixelbuffer. */
    void (*packet_cb)(void *user, const uint8_t *data, int size, int64_t frame, int key);
    void *packet_user;
    /* Recording safety (file outputs only; ignored for streams and the packet sink). */
    const char *mirror_dir;       // backup recording: the SAME encoded packets also go to a file of the same
                                  // name in this folder (no second encode; splits with the main file). A
                                  // failure of either file keeps the other one recording. NULL/"" = off.
                                  // Skipped when the folder is on the volume being recorded to.
    int tls_insecure;             // 3.0.0: 1 = rtmps/https do NOT verify the server certificate (0 = verify, default)
    const char *spill_dir;        // continue recording in this folder when the main disk fails or fills
                                  // (no lost frames). NULL/"" = off.
    int64_t spill_reserve_bytes;  // with spill_dir: switch over (seamless split) as soon as the main volume
                                  // has less than this free; 0 = only when a write actually fails
    int cbr;                      // streams: constant bitrate (VideoToolbox constant_bit_rate / x264 nal-hrd cbr;
                                  // MPEG-TS/SRT also padded to a fixed muxrate). 0 = capped VBR (default).
                                  // Falls back to capped VBR with a warning when the encoder can't do CBR.
    int cc608;                    // 3.0.2 (#143): CEA-608 closed captions in H.264 (A/53 SEI), fed by mc_output_push_cc.
                                  // 0 = off (default): the output is exactly as before.
    int priority;                 // 3.0.2: who keeps every picture when the encoder cannot keep up: 3 = the Program
                                  // recording, 2 = streams and Simple Delay's cameras, 1 = Replay, 0 = everything else (gives way first),
                                  // -1 = offline render (never gives way, never makes others)
    int clock_step;               // files: a picture comes every n ticks of mc_output_clock (1 = every tick): a finished .mov/.mp4
                                  // gets the time of day of its beginning as timecode. 0 = no timecode
    const char *share_key;        // shared encode: outputs with the same key show the same picture (source, crop, turn) and may use one
                                  // encoder if all their encoder settings are the same as well (checked). NULL/"" = an encoder of its own
} mc_output_config;

#define MC_MAX_XTRACKS 8

typedef struct {
    int state;
    int64_t frames_encoded;
    int64_t frames_dropped;
    int64_t bytes_written;
    double kbps;              // measured over the last ~second
    int queue_depth;
    int queue_size;           // 3.0.2: pictures the queue holds
    char encoder[48];
    int delay_buffered_ms;    // broadcast delay: how much is currently held back
    int delay_on_disk;        // 1 = the delay is being held on disk
    int64_t delay_disk_bytes; // bytes of delay currently on disk
    int mirror_state;         // backup recording: 0 off, 1 writing, 2 failed/stopped (main continues)
    int main_failed;          // the main file failed; recording continues in the backup file
    int spills;               // times the recording continued in spill_dir
    int warning_seq;          // +1 for every recording-safety warning (text: mc_output_last_warning)
    /* 3.0.2: what is missing in the file or stream, whoever lost it: counted from the pictures that come out, not where
       one was thrown away (the encoder itself, a wrong size, a held packet that cannot be read back …). */
    int64_t frames_lost;      // pictures handed over that did not get out (>= frames_dropped)
    int64_t frames_unpushed;  // ticks no picture was handed over for (the render thread skipped them)
    int64_t frames_offline;   // streams: pictures made while the connection was down
    int64_t lost_encode, lost_write;  // of frames_dropped: the encoder was busy / a file was being written (the rest: not known)
    int64_t write_waiting_bytes;      // files: encoded and waiting for the disk
    int write_behind_ms, write_behind_most_ms;        // how long the oldest of it has waited (now / most)
    int64_t end_lost;         // files: pictures of the end left out after the stop (the disk took nothing for 60 s, or failed)
    int close_errors;         // finished files (also parts of a split recording, backups) whose end could not be written
    int64_t audio_lost;       // sound (frames of 48 kHz) thrown away because the encoder or the disk was behind
    int shared_with;          // shared encode: outputs on the same encoder, this one included; 0 = it has its own
    int rate_kbps;            // a stream whose line is too slow: what its encoder makes now instead of the set rate, 0 = the set rate
    int line_slow;            // 1 = a stream whose line takes less than its rate, or whose rate is still lowered for that
    int share_left;           // 1 = it had a shared encoder and went on with one of its own
    int paused;               // 1 = mc_output_pause: nothing is recorded now
    int no_picture;           // paused before its first picture and ended like that: its empty file was removed
    int64_t frames_in;        // files: pictures the recording is long, all its files together, pauses left out
} mc_output_stats;

/* The program's tick `tick` is now; num/den ticks a second. Every recording's timecode counts from here, so files that began at
   different moments line up. Said once when the ticks begin, and after the Mac has slept. */
void mc_output_clock(int64_t tick, int num, int den);
mc_output *mc_output_open(const mc_output_config *cfg, mc_status_cb status, void *user);
void mc_output_push_video(mc_output *out, const uint8_t *bgra, int stride, int64_t tick);
/* macOS: BGRA IOSurface CVPixelBufferRef from the mixer. Retained until encoded — no CPU copy or
   colour conversion when the encoder is VideoToolbox (the hardware converts BGRA→YUV). */
void mc_output_push_pixelbuffer(mc_output *out, void *pixel_buffer, int64_t tick);
/* The same; `id` says which picture it is where outputs with the same share_key reshape it each into a buffer of their own (the address
   of the one it is made from). For the same tick another id = another picture: that output gets its own encoder. */
void mc_output_push_pixelbuffer_id(mc_output *out, void *pixel_buffer, int64_t tick, uint64_t id);
void mc_output_skipped(mc_output *out);      // a picture given up before it was handed over (reshaping too slow or failed): counts as lost
void mc_output_push_audio(mc_output *out, const float *stereo, int frames);
/* Multitrack: main stereo + cfg.extra_audio_tracks extra stereo buffers, pushed together (sample-aligned). */
void mc_output_push_audio_tracks(mc_output *out, const float *stereo, const float *const *extra, int nextra, int frames);
/* One line of timing counters (QC): where frames waited and where lost ones were held up. */
int mc_output_timing_text(mc_output *o, char *buf, int n);
void mc_output_get_stats(mc_output *out, mc_output_stats *stats);
int mc_output_srt_stats(mc_output *out, mc_srt_stats *stats);   /* 1 = connected SRT session */
void mc_output_close(mc_output *out);
/* Broadcast delay "dump": throw away everything held back (from the newest keyframe on, the output
   goes out live) and stop delaying until the output restarts. */
void mc_output_dump_delay(mc_output *out);
/* 3.0.7: pauses a recording (on = 1) and goes on in the same file (on = 0). Pictures and sound of the pause are not in it and leave no
   hole; go on handing both over meanwhile. It goes on with a keyframe: the next picture, or with a shared encoder a few later; no
   encoder is closed or opened, and other outputs on the same one lose nothing. Files only: -1 for a stream. */
int mc_output_pause(mc_output *out, int on);
/* 3.0.2 (#143): CEA-608 byte pairs (odd parity set) for an output opened with cc608 = 1. All or nothing:
   returns n, or 0 (no room / captions off). One producer thread. */
int mc_output_push_cc(mc_output *out, const uint16_t *pairs, int n);
/* Pairs still waiting to go out; -1 = captions off for this output. */
int mc_output_cc_pending(mc_output *out);
/* "New file every N min" without a gap: at the next video frame (forced keyframe) the recording
   continues in new_path with the same video encoder — no frame or sample lost; each file's timestamps
   start at 0 and its audio is cut on the same instant. With a broadcast delay the old file still gets
   its held packets and is finished after the last of them. Files only: -1 for a stream, or when not
   running; the recording that runs is never touched by that. */
int mc_output_split(mc_output *out, const char *new_path);
/* Path of the file currently being written (changes after a split). Returns its length. */
int mc_output_current_file(mc_output *out, char *buf, int len);
/* Path of the backup (mirror) file being written now, "" when none. Returns its length. */
int mc_output_backup_file(mc_output *out, char *buf, int len);
/* Last recording-safety warning (backup failed, continued on the backup / spill disk, …). Returns its length. */
int mc_output_last_warning(mc_output *out, char *buf, int len);

/* ------------------------------------------------------------------ */
/* Instant replay store: per-stream (camera / audio) frame-indexed packets on disk                    */
/* ------------------------------------------------------------------ */
typedef struct mc_replay_store mc_replay_store;
/* streams: number of streams (cameras + audio). seg_frames: frames per segment file (e.g. 60 s). */
/* Disk I/O runs on the store's own writer thread; writes are copied into a preallocated queue of
   queue_bytes (0 = 64 MB). Queue full: block_when_full = 0 drops the packet (counted in stats; for
   real-time callers), 1 waits for room (offline renders). */
mc_replay_store *mc_replay_store_open2(const char *dir, int streams, int seg_frames, int64_t queue_bytes,
                                       int block_when_full);
/* Producers must have stopped. delete_files = 0 writes everything still queued first. */
void mc_replay_store_close(mc_replay_store *st, int delete_files);
/* Thread-safe, real-time safe (memcpy into the queue; never waits for the disk unless block_when_full).
   Frames must increase per stream (others are not stored: refused_packets). 0 = queued, -1 = dropped (queue full) or invalid. Readers see a
   packet immediately (served from the queue until it is on disk). */
int mc_replay_store_write(mc_replay_store *st, int stream, int64_t frame, const uint8_t *data, int size);
/* Waits until everything queued so far is on disk (or failed). */
void mc_replay_store_flush(mc_replay_store *st);
/* Read-only from now on: writes what is queued, stops the writer and frees the write queue (a finished
   clip keeps its index and files, not the queue's memory or write fds). Later writes are refused (-1); reads,
   flush, clear and close keep working. Call it at most once at a time and not concurrently with close. */
void mc_replay_store_seal(mc_replay_store *st);
typedef struct {
    int queued_packets;
    int64_t queued_bytes, max_queued_bytes, queue_capacity;
    int64_t dropped_packets, dropped_bytes;   // queue full (disk too slow)
    int64_t write_errors;                     // disk write failed even after recycling the oldest segment
    int64_t written_bytes;                    // everything ever put on disk (also what the limit deleted since)
    int64_t delete_bytes, delete_bytes_most;  // their size: how far the buffer is over its set size (now / most)
    int delete_waiting, delete_most;          // dropped files not deleted yet (now / most): the disk deletes slowly
    int64_t refused_packets;                  // frame number not above the stream's newest: not stored
} mc_replay_store_stats;
void mc_replay_store_get_stats(mc_replay_store *st, mc_replay_store_stats *stats);
/* Oldest / newest frame held for a stream (-1 = none). */
int64_t mc_replay_store_first(mc_replay_store *st, int stream);
int64_t mc_replay_store_last(mc_replay_store *st, int stream);
int64_t mc_replay_store_newest(mc_replay_store *st, int stream);
/* QC: frame numbers missing between the first and last stored frame of a stream (reads the whole index: not while on air). */
/* QC: every Replay step that took over 6 ms (when, what, us), kept while on. kind: see mc_replay.c. */
void mc_replay_slow_on(int on);
void mc_replay_slow_note(int kind, int64_t t0_ns);
int mc_replay_slow_dump(const char *path);
/* 3.0.2: `deck` (0/1) plays `stream` forward from `frame` on: keep its next packets in memory. frame -1 = no longer. */
void mc_replay_store_ahead(mc_replay_store *st, int deck, int stream, int64_t frame);
/* The same with everything: lane 0 = pictures, 1 = sound (`other`: the stream read where `stream` has no such frame, -1 = none).
   how: 0 = plays forward, -1 = backwards, 1 = a running Delay (the whole reserve at once). 0 = nothing reads ahead (no thread). */
int mc_replay_store_ahead_lane(mc_replay_store *st, int deck, int lane, int stream, int other, int64_t frame, int how);
/* What the read-ahead has of `frame`; never touches the disk. Size (*got_frame may be older: that frame was not recorded;
   caller frees *data), 0 = there is nothing, -1 = not read yet. */
int mc_replay_store_ready(mc_replay_store *st, int deck, int lane, int stream, int64_t frame, uint8_t **data, int64_t *got_frame);
int64_t mc_replay_store_ahead_bytes(mc_replay_store *st);
/* QC: recordings: each file's write once a second / each delay segment deleted or split file completed takes this much longer;
   inline_clean 1 = clean up on the output thread, as before 3.0.2 */
/* As mc_output_close; `last` (may be NULL) gets the counters after the encoder is empty and the file is complete. */
void mc_output_finish(mc_output *o, mc_output_stats *last);
/* Recordings that are being completed after their stop (mc_output_finish still runs): bytes still to be written, -1 = none.
   `which`: only this one (never dereferenced; NULL = all together). *stalled_ms: how long none of them has written anything. */
int64_t mc_output_finishing(const mc_output *which, int *stalled_ms);
void mc_output_set_priority(mc_output *o, int priority);
void mc_output_hold(mc_output *o, int on);   // 3.0.2, Replay: 1 = keep the encoder open when others open (else it makes way for them)
/* 1 = the app shares the hardware encoders out over two engines itself; 0 = macOS does */
int mc_output_places_encoders(void);
/* by the chip's name; 0 = not known */
int mc_output_video_engines(void);
/* an iPad as a screen (Sidecar): its pixels, 0 = none */
void mc_output_side_screen(int64_t px);
void mc_output_side_free(void);      /* before the Encoder Test, not on the main thread */
/* from the Encoder Test: 1 = the engines are shared out as the app expects, -1 = they are not, 0 = not tested. Only while nothing is encoded. */
void mc_output_engines_checked(int found);
void mc_output_debug_slow_disk(int write_ms, int clean_ms, int inline_clean);
void mc_output_follow_line(int on);           /* a stream whose line is too slow makes less until it catches up (default 1) */
void mc_output_debug_index(int in_memory);   /* QC: 1 = recordings keep their index in memory (ffmpeg's way), 0 = mc_movie.c makes it */
void mc_output_debug_block(int ms, int mask);      /* QC: nothing reads or writes for this long: 1 recordings, 2 stream delay, 4 Replay, 8 clips */
void mc_output_debug_stop_wait(int ms);            /* QC: instead of the 60 s a stopped recording waits for a disk that takes nothing */
/* QC: the shared encoder fails with its next n pictures / cannot be opened again n times / the next picture takes this long */
void mc_output_debug_share(int fail, int refuse, int hang_ms);
/* Any thread: a running output shows another source than share_key said. It shares with nobody from now on, until it is opened again. */
void mc_output_share_moved(mc_output *o);
/* Phone intercom: a copy of every H.264 picture packet (Annex B) right before it goes out or into the delay. `extra` = SPS/PPS when the
   packets do not carry them. Called on the output thread, must return at once. NULL = off; when this returns, no call is running. */
typedef void (*mc_packet_tap)(void *user, const uint8_t *data, int size, int key, int64_t ms, const uint8_t *extra, int extra_size);
void mc_output_tap(mc_output *o, mc_packet_tap cb, void *user);
void mc_output_debug_slow_every(int n);      /* only every n-th of these writes is slow */
void mc_replay_debug_slow_deletes(int ms);               /* QC: every file takes this much longer to delete */
void mc_replay_debug_slow_reads(int ms, int every);      /* QC: simulates a disk that answers late */
void mc_replay_debug_slow_opens(int ms);                 /* QC: every file opened for reading takes this much longer */
int64_t mc_replay_store_holes(mc_replay_store *st, int stream, int64_t *stored);
/* Reads the packet for the newest frame <= `frame` into `*data` (malloc'd, caller frees). Returns size or -1. */
int mc_replay_store_read(mc_replay_store *st, int stream, int64_t frame, uint8_t **data, int64_t *got_frame);
/* Ring buffer: keep total bytes <= max_bytes by deleting the oldest segments (all streams together). 0 = no limit. */
void mc_replay_store_set_limit(mc_replay_store *st, int64_t max_bytes);
/* 3.0.2 (Replay Simple Delay): never delete a segment holding frames >= frame — neither for the limit (the store
   stays over it) nor on a full disk (the new write fails, counted in write_errors). -1 = protect nothing (Replay). */
void mc_replay_store_protect_from(mc_replay_store *st, int64_t frame);
/* 3.0.2: the same for what a playing deck or one on air still needs, as long as there is room. Pressure: 0 = room; 1 = 12 GB
   over the limit, together with files not deleted yet (nothing changes); 2 = the volume has under 6 GB, it has to close up; 3 = under 3 GB, nothing is protected (the recordings come first). */
void mc_replay_store_protect_deck(mc_replay_store *st, int64_t frame);
int mc_replay_store_pressure(mc_replay_store *st);
void mc_replay_debug_room(int64_t most, int64_t free_bytes);     /* test: another cap than 12 GB, another free space (0, -1 = real) */
int64_t mc_replay_store_bytes(mc_replay_store *st);
/* Deletes everything (keeps the store open). */
void mc_replay_store_clear(mc_replay_store *st);

/* Packet-sink adapter: user pointer for mc_output_config.packet_cb that writes into one store stream. */
typedef struct mc_replay_sink mc_replay_sink;
mc_replay_sink *mc_replay_sink_new(mc_replay_store *st, int stream);
void mc_replay_sink_free(mc_replay_sink *s);
void mc_replay_sink_cb(void *user, const uint8_t *data, int size, int64_t frame, int key);

/* Decoder for stored (intra) video packets → BGRA. */
typedef struct mc_replay_dec mc_replay_dec;
mc_replay_dec *mc_replay_dec_open_codec(int codec_kind);   /* 0 = H.264 intra, 1 = ProRes, 2 = HEVC intra */
mc_replay_dec *mc_replay_dec_open_hw(int codec_kind);      /* VideoToolbox hardware decode (decode_pb) */
/* Decodes one intra frame into a +1 retained CVPixelBuffer (*out_pb): the hardware NV12 surface, or a
   BGRA w×h buffer when decoded in software. Release with CVPixelBufferRelease / takeRetainedValue. */
int mc_replay_dec_decode_pb(mc_replay_dec *d, const uint8_t *data, int size, int w, int h, void **out_pb);
/* 0 = ok: frame decoded and scaled into bgra (w × h, stride). */
int mc_replay_dec_decode(mc_replay_dec *d, const uint8_t *data, int size, uint8_t *bgra, int stride, int w, int h);
void mc_replay_dec_close(mc_replay_dec *d);

/* ------------------------------------------------------------------ */
/* NDI (runtime-loaded libndi)                                          */
/* ------------------------------------------------------------------ */
int mc_ndi_available(void);                         // 1 if libndi could be loaded
const char *mc_ndi_version(void);
// Fills buf with newline-separated source names; returns the count.
int mc_ndi_list_sources(char *buf, int bufsize, int wait_ms);
// Comma-separated extra IPs for discovery across subnets (e.g. "10.0.0.5,192.168.1.20").
void mc_ndi_set_extra_ips(const char *ips);

typedef struct mc_ndi_recv mc_ndi_recv;
mc_ndi_recv *mc_ndi_recv_open(const char *source_name, int low_bandwidth, mc_callbacks cb);
void mc_ndi_recv_set_tally(mc_ndi_recv *r, int program, int preview);
void mc_ndi_recv_close(mc_ndi_recv *r);
/* 1 = connected to the sender (frames may still be sparse: screen-capture senders send on change only). */
int mc_ndi_recv_link(mc_ndi_recv *r);
/* Ask the receive thread to drop its receiver and make a fresh one now (sender address looked up again),
 * skipping the 10/20/40 s backoff. Only sets an atomic flag: safe from any thread, never blocks. */
void mc_ndi_recv_reconnect(mc_ndi_recv *r);
/* Receive health (read-only; the receive thread refreshes the SDK counters at 2 Hz, so this is cheap to poll).
 * Counters restart at 0 when the receiver is re-created after a reconnect. */
typedef struct {
    int active;                       /* 1 = a receiver instance exists */
    int connections;                  /* NDIlib_recv_get_no_connections */
    int width, height;                /* last video frame as received (0 = none yet) */
    int fps_num, fps_den;
    long long video_frames, video_dropped;   /* NDIlib_recv_get_performance: total / dropped */
    long long audio_frames, audio_dropped;
    int queue_video, queue_audio;     /* NDIlib_recv_get_queue */
    long long frame_age_ms;           /* ms since the last video frame, -1 = none yet */
    long long drop_age_ms;            /* ms since the dropped count last rose, -1 = never */
} mc_ndi_recv_stats;
void mc_ndi_recv_get_stats(mc_ndi_recv *r, mc_ndi_recv_stats *out);
/* Diagnostics: longest video callback and longest gap between audio frames (ms) since the last call. */
void mc_ndi_recv_diag(mc_ndi_recv *r, double *video_cb_ms, double *audio_gap_ms);
/* NDI PTZ (receiver side). cmd = MC_NDI_PTZ_*; a/b as in the NDI SDK (speeds -1…1, positions, preset 0…99).
 * Returns 1 = sent, 0 = the sender has no PTZ control / call failed, -1 = no live receiver connection. */
#define MC_NDI_PTZ_SUPPORTED       0   /* query only */
#define MC_NDI_PTZ_PAN_TILT_SPEED  1   /* a = pan (-1 right … +1 left), b = tilt (-1 down … +1 up) */
#define MC_NDI_PTZ_PAN_TILT        2   /* absolute: a = pan -1…1, b = tilt -1…1 */
#define MC_NDI_PTZ_ZOOM_SPEED      3   /* a = -1 (out) … +1 (in) */
#define MC_NDI_PTZ_ZOOM            4   /* absolute: a = 0 (in) … 1 (out) */
#define MC_NDI_PTZ_FOCUS_AUTO      5
#define MC_NDI_PTZ_FOCUS_SPEED     6   /* a = -1 (far) … +1 (near); puts the camera in manual focus */
#define MC_NDI_PTZ_FOCUS           7   /* absolute: a = 0 (infinity) … 1 (closest) */
#define MC_NDI_PTZ_STORE_PRESET    8   /* a = preset 0…99 */
#define MC_NDI_PTZ_RECALL_PRESET   9   /* a = preset 0…99, b = speed 0…1 */
int mc_ndi_recv_ptz(mc_ndi_recv *r, int cmd, float a, float b);
/* Same, on the first open receiver of that NDI source name (lets the PTZ engine find an input's receiver). */
int mc_ndi_ptz_source(const char *source_name, int cmd, float a, float b);

typedef struct mc_ndi_send mc_ndi_send;
mc_ndi_send *mc_ndi_send_open(const char *name, int fps_num, int fps_den);
/* 2.8.9: frames sent are interleaved fields (fps = frame rate) instead of progressive. */
void mc_ndi_send_set_interlaced(mc_ndi_send *s, int interlaced);
void mc_ndi_send_video(mc_ndi_send *s, const uint8_t *bgra, int width, int height, int stride);
/* 2.9.4: hand over a BGRA CVPixelBufferRef (retained here); the send thread copies it, not the caller. */
void mc_ndi_send_pixelbuffer(mc_ndi_send *s, void *pixel_buffer);
void mc_ndi_send_audio(mc_ndi_send *s, const float *stereo, int frames);
int mc_ndi_send_connections(mc_ndi_send *s);
void mc_ndi_send_close(mc_ndi_send *s);

/* ------------------------------------------------------------------ */
/* OMT — Open Media Transport (runtime-loaded libomt, MIT)              */
/* ------------------------------------------------------------------ */
int mc_omt_available(void);                         // 1 if libomt could be loaded
// Fills buf with newline-separated source names ("HOST (Source)"); returns the count.
int mc_omt_list_sources(char *buf, int bufsize);
typedef struct mc_omt_recv mc_omt_recv;
mc_omt_recv *mc_omt_recv_open(const char *address, mc_callbacks cb);   // a discovered name or omt://host:port
void mc_omt_recv_set_tally(mc_omt_recv *r, int program, int preview);
int mc_omt_recv_link(mc_omt_recv *r);               // 1 = frames arrived in the last 1.5 s
void mc_omt_recv_close(mc_omt_recv *r);
/* Sender: pictures and sound go out on their own threads; these calls never wait for libomt. */
int mc_omt_send_available(void);                    // 1 if the loaded libomt can send
typedef struct mc_omt_send mc_omt_send;
// quality: 1 low, 50 medium, 100 high. alpha: 0 none, 1 premultiplied, 2 straight.
mc_omt_send *mc_omt_send_open(const char *name, int quality, int fps_num, int fps_den, int alpha);
void mc_omt_send_pixelbuffer(mc_omt_send *s, void *pixel_buffer, int64_t index);   // BGRA CVPixelBufferRef, retained here; index = its number at the output's rate
void mc_omt_send_audio(mc_omt_send *s, const float *stereo, int frames);
int mc_omt_send_connections(mc_omt_send *s);        // connected receivers (counted by the send thread)
typedef struct { int receivers, tally_program, tally_preview; int64_t sent, dropped, net_dropped; } mc_omt_send_stats;   // dropped: this Mac was too slow; net_dropped: the network was
void mc_omt_send_get_stats(mc_omt_send *s, mc_omt_send_stats *out);
void mc_omt_send_close(mc_omt_send *s);

/* ------------------------------------------------------------------ */
/* Blackmagic DeckLink                                                  */
/* ------------------------------------------------------------------ */
int mc_decklink_available(void);                    // 1 if built with SDK and driver present
// Fills buf with newline-separated device names (index order); returns count.
int mc_decklink_list(char *buf, int bufsize);
/* 2.8.9: output modes of a device: lines "width height rate_num rate_den interlaced" (field rate when interlaced). */
int mc_decklink_out_modes(int device_index, char *buf, int bufsize);

typedef struct mc_dl_in mc_dl_in;
mc_dl_in *mc_decklink_in_open(int device_index, mc_callbacks cb, char *err, int errlen);
void mc_decklink_in_close(mc_dl_in *in);

typedef struct mc_dl_out mc_dl_out;
/* external_key: Fill & Key through the card's external keyer — fill on one SDI, key (alpha) on the paired
   SDI. Frames are then sent as BGRA with alpha (straight or premultiplied as the output bus delivers them). */
mc_dl_out *mc_decklink_out_open(int device_index, int width, int height, int fps_num, int fps_den, int external_key, int interlaced,
                                char *err, int errlen);
/* flags for mc_decklink_out_open2 */
#define MC_DL_OUT_SCHEDULED 1   /* opt-in: ScheduleVideoFrame clocked by the card (3-frame preroll, last frame repeats
                                   on underrun) instead of DisplayVideoFrameSync. Falls back to sync if refused. */
mc_dl_out *mc_decklink_out_open2(int device_index, int width, int height, int fps_num, int fps_den, int external_key,
                                 int interlaced, int flags, char *err, int errlen);
void mc_decklink_out_video(mc_dl_out *o, const uint8_t *bgra, int stride);
/* Takes a retained BGRA CVPixelBufferRef (output size); the output thread converts out of it, then releases it.
   Replaces a pending one not yet taken. Non-BGRA or wrong-size buffers are skipped (use mc_decklink_out_video). */
void mc_decklink_out_pixelbuffer(mc_dl_out *o, void *pixel_buffer);
void mc_decklink_out_audio(mc_dl_out *o, const float *stereo, int frames);
/* Audio clock lock (card SDI clock vs render clock), for diagnostics. */
typedef struct {
    int buffered_audio;         // sample frames buffered on the card at the last write
    int target_audio;           // level the drift control steers to (~3 video frames)
    int64_t samples_dropped;    // single samples removed (card clock slower than render)
    int64_t samples_inserted;   // single samples repeated (card clock faster)
    int64_t resyncs;            // large jumps: silence padded (start/underrun) or backlog skipped
    int64_t short_writes;       // card took fewer samples than offered (remainder kept for the next write)
    // scheduled playback only (MC_DL_OUT_SCHEDULED); all 0 in sync mode
    int scheduled;              // 1 = the card clocks the output
    int64_t frames_late;        // completed late (card reported DisplayedLate)
    int64_t frames_dropped;     // card dropped a scheduled frame
    int64_t frames_repeated;    // no new picture in time: the last one went out again
    int64_t frames_skipped;     // a new picture found no free card frame (all queued)
    int64_t schedule_resyncs;   // the card ran past the schedule; moved ahead
} mc_dl_out_stats;
void mc_decklink_out_stats(mc_dl_out *o, mc_dl_out_stats *stats);
void mc_decklink_out_close(mc_dl_out *o);

/* DeckLink hotplug (opt-in, decklinkHotplugRecover): arrival/removal of devices. `name` is the display name as
   mc_decklink_list shows it after "N: ". Called on a DeckLink thread; installing reports every present device
   as arrived once. start returns 1 when installed (0 without SDK/driver); stop blocks until no callback runs. */
typedef void (*mc_decklink_hotplug_cb)(void *user, int arrived, const char *name);
int mc_decklink_hotplug_start(mc_decklink_hotplug_cb cb, void *user);
void mc_decklink_hotplug_stop(void);
/* Where a saved device is now: `name` and `id` as they were read when it was opened, `index` its place then. An empty name (projects
   from before 3.0.5) = the device at `index`. Fills in what that device is called and its id (0 = it has none). -1 = not there. */
int mc_decklink_locate(const char *name, int64_t id, int index, char *found, int found_len, int64_t *found_id);

/* ------------------------------------------------------------------ */
/* Pixel / sample helpers (exposed for tests)                           */
/* ------------------------------------------------------------------ */
void mc_uyvy_to_bgra(const uint8_t *src, int src_stride, uint8_t *dst, int dst_stride, int width, int height);
void mc_bgra_to_uyvy(const uint8_t *src, int src_stride, uint8_t *dst, int dst_stride, int width, int height);
/* 2.9.6: UYVY → bi-planar 4:2:2 ('422v': Y plane + interleaved CbCr plane, half width, full height). A plain
   byte shuffle, no colour math: the shaders convert with the buffer's matrix tag. */
void mc_uyvy_to_422bi(const uint8_t *src, int src_stride, uint8_t *y, int y_stride, uint8_t *c, int c_stride,
                      int width, int height);
void mc_s32_to_float(const int32_t *src, float *dst, int samples);
void mc_float_to_s32(const float *src, int32_t *dst, int samples);

const char *mc_core_version(void);

#ifdef __cplusplus
}
#endif
#endif
