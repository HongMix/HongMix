// Files as inputs, against the real decoder thread: the end of a clip, a picture that stands, files that cannot be opened or
// read, the queued List file taken back, rotation and pixel shape. One scenario per run (tests/input_files_test.sh).
// mc_input.c is compiled with av_read_frame renamed to test_read_frame, so that a disk error can be made here.
#include "mc_core.h"
#include "mc_util.h"
#include <CoreVideo/CoreVideo.h>
#include <libavformat/avformat.h>
#include <libavutil/hwcontext.h>
#include <mach/mach.h>
#include <math.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#undef av_read_frame
int av_read_frame(AVFormatContext *s, AVPacket *pkt);
static atomic_int fail_reads;            // so many reads fail (-1 = all from now on)
int test_read_frame(AVFormatContext *s, AVPacket *pkt) {
    int n = atomic_load(&fail_reads);
    if (n) { if (n > 0) atomic_fetch_sub(&fail_reads, 1); return AVERROR(EIO); }
    static int slow = -1;                // CUTREAD=ms: the loop's second reader takes so long for a packet, and one that is told to stop gives half of it, as a slow disk does
    if (slow < 0) slow = getenv("CUTREAD") ? atoi(getenv("CUTREAD")) : 0;
    int second = 0;
    for (unsigned i = 0; slow && i < s->nb_streams; i++) second |= s->streams[i]->codecpar->codec_type == AVMEDIA_TYPE_AUDIO && s->streams[i]->discard == AVDISCARD_ALL;
    int r = av_read_frame(s, pkt);
    if (r >= 0 && second && s->interrupt_callback.callback) {
        for (int i = 0; i < slow && !s->interrupt_callback.callback(s->interrupt_callback.opaque); i++) mc_sleep_us(1000);
        if (s->interrupt_callback.callback(s->interrupt_callback.opaque)) { av_shrink_packet(pkt, pkt->size / 2); pkt->flags |= AV_PKT_FLAG_CORRUPT; }
    }
    return r;
}

/* NOVT=1: the Mac's video hardware is not there, as when it refuses a clip */
#undef av_hwdevice_ctx_create
int av_hwdevice_ctx_create(AVBufferRef **ctx, enum AVHWDeviceType type, const char *device, AVDictionary *opts, int flags);
static _Atomic int gap_ms;       // the next picture stops this long just before it is timed
void test_pace_gap(void);
void test_pace_gap(void) {
    int g = atomic_load(&gap_ms);
    if (!g) return;
    mc_sleep_us(g * 1000);
    atomic_store(&gap_ms, 0);
}
int test_hwdevice(AVBufferRef **ctx, enum AVHWDeviceType type, const char *device, AVDictionary *opts, int flags) {
    static atomic_int calls;            // VTMOST=n: only so many, as when macOS gives no further hardware session
    if (getenv("VTMOST") && atomic_fetch_add(&calls, 1) >= atoi(getenv("VTMOST"))) return AVERROR(ENOSYS);
    return getenv("NOVT") ? AVERROR(ENOSYS) : av_hwdevice_ctx_create(ctx, type, device, opts, flags);
}

static atomic_int frames, last_state, block_ms;
static atomic_llong nth_pts[1024], nth_at[1024];      // every picture as it came: what is read later may be a newer one
static atomic_llong sound, max_gap_us, last_at, last_pts, back_us, wrap_gap_us;
static atomic_llong gap_from;       // max_gap_us counts from here on (what stood before is not asked)
static atomic_int drops;
static atomic_llong rate_at, after_rate_us;      // the speed changed in the middle of left out pictures; the next picture came so much later
static mc_input *_Atomic playing;
static int width, height, luma_ok;
static uint8_t *luma;
static char last_text[512];
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;

static void picture(int64_t pts) {
    int64_t now = mc_now_us(), was = atomic_exchange(&last_at, now), p = atomic_exchange(&last_pts, pts);
    if (was && was < atomic_load(&gap_from)) was = atomic_load(&gap_from);
    if (was && now - was > atomic_load(&max_gap_us)) atomic_store(&max_gap_us, now - was);
    if (atomic_load(&frames) && p - pts > 2500000) atomic_store(&wrap_gap_us, now - was);      // round again
    if (atomic_load(&rate_at) && !atomic_load(&after_rate_us)) atomic_store(&after_rate_us, now - atomic_load(&rate_at));
    if (atomic_load(&frames) && p - pts > atomic_load(&back_us)) atomic_store(&back_us, p - pts);
    int k = atomic_load(&frames) & 1023;
    atomic_store(&nth_pts[k], pts); atomic_store(&nth_at[k], now);
    atomic_fetch_add(&frames, 1);
    int ms = atomic_exchange(&block_ms, 0);
    if (ms) mc_sleep_us(ms * 1000LL);
}
/* Is a picture the same every time it comes? */
static atomic_int sums_on, sums_same, sums_other;
static uint64_t sums[20000];              // by its place in ms
static void sum_picture(const uint8_t *d, size_t stride, size_t row, int h, int64_t pts) {
    int64_t ms = pts / 1000;
    if (!atomic_load(&sums_on) || !d || ms < 0 || ms >= 20000) return;
    uint64_t x = 1469598103934665603ULL;
    for (int y = 0; y < h; y += 8) for (size_t i = 0; i + 8 <= row; i += 8) { uint64_t v; memcpy(&v, d + (size_t)y * stride + i, 8); x = (x ^ v) * 1099511628211ULL; }
    if (atomic_load(&sums_on) == 1) sums[ms] = x;
    else if (sums[ms]) atomic_fetch_add(sums[ms] == x ? &sums_same : &sums_other, 1);
}
static void on_video(void *u, const uint8_t *d, int w, int h, int stride, int64_t pts) {
    (void)u; width = w; height = h; sum_picture(d, stride, (size_t)w * 4, h, pts); picture(pts);
}
static void on_pixelbuffer(void *u, void *p, int64_t pts) {
    (void)u;
    CVPixelBufferRef pb = (CVPixelBufferRef)p;
    pthread_mutex_lock(&lock);
    width = (int)CVPixelBufferGetWidth(pb); height = (int)CVPixelBufferGetHeight(pb);
    if (!luma && CVPixelBufferIsPlanar(pb) && CVPixelBufferLockBaseAddress(pb, kCVPixelBufferLock_ReadOnly) == 0) {
        luma = malloc((size_t)width * height);
        for (int y = 0; y < height; y++)
            memcpy(luma + (size_t)y * width, (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(pb, 0) + (size_t)y * CVPixelBufferGetBytesPerRowOfPlane(pb, 0), width);
        CVPixelBufferUnlockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
        luma_ok = 1;
    }
    pthread_mutex_unlock(&lock);
    if (atomic_load(&sums_on) && CVPixelBufferLockBaseAddress(pb, kCVPixelBufferLock_ReadOnly) == 0) {
        int planar = CVPixelBufferIsPlanar(pb);
        sum_picture(planar ? CVPixelBufferGetBaseAddressOfPlane(pb, 0) : CVPixelBufferGetBaseAddress(pb), planar ? CVPixelBufferGetBytesPerRowOfPlane(pb, 0) : CVPixelBufferGetBytesPerRow(pb), width, height, pts);
        CVPixelBufferUnlockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
    }
    picture(pts);
}
static void on_video_drop(void *u) {
    (void)u;
    if (atomic_fetch_add(&drops, 1) != 5 || !atomic_load(&playing)) return;
    mc_input_set_rate(atomic_load(&playing), 1.2);
    atomic_store(&rate_at, mc_now_us());
}
static atomic_llong snd_at, snd_gap_us;             // longest time without a block of sound since snd_at was set to 0
/* Clips whose sound says where it is: sample = seconds / 40 (the resampler lets it pass). */
static pthread_mutex_t heard_lock = PTHREAD_MUTEX_INITIALIZER;
static int64_t next_due;                                       // of the block that comes now, 0 = not known
static int64_t heard_from, heard_first, heard_due, heard_last;     // since `heard_from`: when the first sound came that was still to be heard
static double heard_err, heard_back, heard_pos;                // worst place against the picture's, worst step back, place of the last block (s)
static double heard_loop;                                      // length of the loop: the sound of the next round comes 0.1 s before its picture
static double heard_last_err;                                  // ... and of the last block
static int heard_blocks, heard_old;                            // ... blocks that lie before the picture on air by more than 60 ms
static void heard(const float *s, int n) {
    int64_t now = mc_now_us(), at = atomic_load(&last_at), pts = atomic_load(&last_pts);
    double pos = s[0] * 40;
    pthread_mutex_lock(&heard_lock);
    int64_t due = next_due ? next_due : now;
    next_due = 0;
    if (heard_from && now >= heard_from) {
        if (!heard_first && due + n * 1000000LL / 48000 > now) { heard_first = now; heard_due = due; }
        if (heard_blocks && pos < heard_pos - heard_back) heard_back = heard_pos - pos;
        if (at) {
            double e = pos - (pts / 1e6 + (due - at) / 1e6);
            if (heard_loop) e -= heard_loop * round(e / heard_loop);
            heard_last_err = e;
            if (heard_loop ? e < -0.06 : pos < pts / 1e6 - 0.06) heard_old++;
            if (now - at < 100000 && fabs(e) > fabs(heard_err)) heard_err = e;       // (not in a still: there the picture's place is not the clip's)
        }
        heard_blocks++;
        heard_pos = pos; heard_last = due;
    }
    pthread_mutex_unlock(&heard_lock);
}
static void listen_from(int64_t t) {
    pthread_mutex_lock(&heard_lock);
    heard_from = t; heard_first = heard_due = heard_last = 0; heard_err = heard_back = heard_pos = 0; heard_blocks = heard_old = 0;
    pthread_mutex_unlock(&heard_lock);
}

static void on_audio(void *u, const float *s, int n) {
    (void)u;
    if (n > 0) heard(s, n);
    int64_t now = mc_now_us(), was = atomic_exchange(&snd_at, now);
    if (was && now - was > atomic_load(&snd_gap_us)) atomic_store(&snd_gap_us, now - was);
    atomic_fetch_add(&sound, n);
}
static double due_first, due_off;                   // blocks laid end to end from the first one: how far the last one was due from there (s)
static long long due_n;
static void on_audio_due(void *u, int64_t in_us) {
    (void)u;
    pthread_mutex_lock(&heard_lock);
    next_due = in_us == INT64_MIN ? 0 : mc_now_us() + in_us;
    pthread_mutex_unlock(&heard_lock);
    if (in_us == INT64_MIN) return;
    double due = (mc_now_us() + in_us) / 1e6;
    long long n = atomic_load(&sound);
    if (!due_first) { due_first = due; due_n = n; }
    due_off = due - due_first - (n - due_n) / 48000.0;
}
/* Waits for a picture of `lo`-`hi` ms; seconds from `t0`, -1 = not within `limit` s. */
static double until_picture(int64_t t0, int lo, int hi, double limit) {
    while (mc_now_us() - t0 < limit * 1e6) {
        int64_t p = atomic_load(&last_pts);
        if (atomic_load(&frames) && p >= lo * 1000LL && p <= hi * 1000LL) return (mc_now_us() - t0) / 1e6;
        mc_sleep_us(1000);
    }
    return -1;
}
static void on_status(void *u, int state, const char *m) {
    (void)u;
    pthread_mutex_lock(&lock);
    atomic_store(&last_state, state); snprintf(last_text, sizeof(last_text), "%s", m ? m : "");
    pthread_mutex_unlock(&lock);
}

static int failures;
static void check(int ok, const char *what) { printf("%s %s\n", ok ? "PASS" : "FAIL", what); if (!ok) failures++; }

static mc_input *open_file(const char *path, int upright) {
    mc_input_config ic = {.url = path, .loop = 0, .realtime = -1, .hwaccel = getenv("HW") != NULL, .upright = upright};
    mc_callbacks cb = {0};
    cb.on_video = on_video; cb.on_pixelbuffer = on_pixelbuffer; cb.on_audio = on_audio; cb.on_audio_due = on_audio_due; cb.on_status = on_status; cb.on_video_drop = on_video_drop;
    mc_input *in = mc_input_open(&ic, cb);
    if (!in) { fprintf(stderr, "open failed\n"); exit(2); }
    return in;
}
/* seconds until the clip says it has finished, -1 = not within `limit` */
static double until_end(mc_input *in, double limit) {
    int64_t t0 = mc_now_us(), pos, dur; int fin = 0;
    while (mc_now_us() - t0 < limit * 1e6) {
        mc_input_get_position(in, &pos, &dur, &fin);
        if (fin) return (mc_now_us() - t0) / 1e6;
        mc_sleep_us(2000);
    }
    return -1;
}

int main(int argc, char **argv) {
    if (argc < 3) return 2;
    const char *what = argv[1], *file = argv[2];
    int64_t pos = 0, dur = 0; int fin = 0;
    if (!strcmp(what, "tail") || !strcmp(what, "slowtail")) {      // 2 s, 25 fps: everything is out when it says "finished"
        double rate = what[0] == 's' ? 0.25 : 1;
        mc_input *in = open_file(file, 0);
        mc_input_set_rate(in, rate);
        double t = until_end(in, 14);
        int n = atomic_load(&frames); long long a = atomic_load(&sound);
        printf("finished after %.2f s: %d pictures, %.2f s of sound\n", t, n, a / 48000.0);
        check(t > 0 && n == 50, "all 50 pictures are out at the end");
        if (rate == 1) check(a > 48000 * 1.9, "all the sound is out at the end");
        check(t < 2 / rate + 1.0, "no long wait after the last picture");
        mc_input_close(in);
    } else if (!strcmp(what, "markout")) {
        mc_input *in = open_file(file, 0);
        mc_input_set_marks(in, -1, 1000000);
        double t = until_end(in, 5);
        printf("Mark Out 1.0 s: finished after %.2f s\n", t);
        check(t > 0.9 && t < 1.45, "a clip with Mark Out ends there");
        mc_input_close(in);
    } else if (!strcmp(what, "shortpic")) {        // picture 1 s, sound 6 s
        mc_input *in = open_file(file, 0);
        mc_sleep_us(3500000);
        mc_input_get_position(in, &pos, &dur, &fin);
        check(!fin, "still playing: the sound goes on");
        check(mc_input_holds_picture(in) == 1, "the picture stands because there is no other one");
        double t = until_end(in, 5);
        check(t > 1.5 && atomic_load(&sound) > 48000 * 5.8, "the end comes after the last sound");
        mc_input_close(in);
    } else if (!strcmp(what, "freeze")) {          // a real freeze: the picture's way out is stuck
        mc_input *in = open_file(file, 0);
        mc_sleep_us(500000);
        atomic_store(&block_ms, 2500);
        mc_sleep_us(1600000);
        check(mc_input_holds_picture(in) == 0, "a stuck picture is not taken for a still");
        mc_input_close(in);
    } else if (!strcmp(what, "vfr")) {             // pictures 0-1 s, then one at 9 s; sound all the way
        mc_input *in = open_file(file, 0);
        mc_sleep_us(5000000);
        check(mc_input_holds_picture(in) == 1, "the watchdog leaves a long still alone");
        until_end(in, 9);
        printf("longest still %.2f s, %.2f s of sound\n", atomic_load(&max_gap_us) / 1e6, atomic_load(&sound) / 48000.0);
        check(atomic_load(&max_gap_us) > 7500000, "a picture that stands 8 s in the file stands 8 s");
        check(atomic_load(&sound) > 48000 * 9.5, "no sound is lost meanwhile");
        mc_input_close(in);
    } else if (!strcmp(what, "missing")) {
        mc_input *in = open_file(file, 0);
        mc_sleep_us(700000);
        check(mc_input_open_failed(in) == 1, "a missing file is reported");
        check(atomic_load(&last_state) == MC_STATE_ERROR && strstr(last_text, "열기 실패"), "the reason stays on the input");
        mc_input_close(in);
    } else if (!strcmp(what, "cancel")) {          // a List file that was deleted before its turn
        mc_input *in = open_file(file, 0);
        mc_input_queue_next(in, argv[3]);
        mc_sleep_us(800000);
        check(mc_input_cancel_next(in) == 1, "the queued file is taken back");
        double t = until_end(in, 5);
        mc_input_get_position(in, &pos, &dur, &fin);
        check(t > 0 && dur < 3000000, "the clip ends and the other one does not play");
        check(mc_input_cancel_next(in) == 0, "nothing left to take back");
        mc_input_queue_next(in, argv[3]);
        mc_sleep_us(1000000);
        mc_input_get_position(in, &pos, &dur, &fin);
        check(!fin && dur > 5000000, "a file queued after the end plays");
        mc_input_close(in);
    } else if (!strcmp(what, "seekrace")) {        // the picture before the seek is still on its way out when the seek is done
        mc_input *in = open_file(file, 0);
        while (atomic_load(&frames) < 15) mc_sleep_us(2000);
        atomic_store(&block_ms, 500);
        while (atomic_load(&block_ms)) mc_sleep_us(1000);
        int64_t t0 = mc_now_us();
        mc_input_seek(in, 4000000);
        while (atomic_load(&last_pts) < 3900000 && mc_now_us() - t0 < 6000000) mc_sleep_us(2000);
        mc_sleep_us(200000);
        double first = (mc_now_us() - t0) / 1e6 - 0.2;
        int n = atomic_load(&frames);
        mc_sleep_us(500000);
        printf("picture %.2f s after the seek, then %d in 0.5 s\n", first, atomic_load(&frames) - n);
        check(first < 1.5 && atomic_load(&frames) - n >= 9, "a seek does not wait for the way it jumped over");
        mc_input_close(in);
    } else if (!strcmp(what, "soundrace")) {       // picture 1 s, sound 6 s: a picture is about to set the clock while the seek is done; only sound is left there
        for (int k = 0; k < 6; k++) {
            mc_input *in = open_file(file, 0);
            mc_sleep_us(200000 + k * 60000);
            atomic_store(&gap_ms, 80);
            mc_sleep_us(45000);
            mc_input_seek(in, 3000000);
            mc_sleep_us(80000);
            long long a = atomic_load(&sound);
            int64_t t0 = mc_now_us();
            while (atomic_load(&sound) - a < 9600 && mc_now_us() - t0 < 5000000) mc_sleep_us(1000);
            double t = (mc_now_us() - t0) / 1e6;
            printf("0.2 s of sound %.2f s after the seek\n", t + 0.08);
            check(t < 0.8, "the sound does not wait for the way the seek jumped over");
            mc_input_close(in);
        }
    } else if (!strcmp(what, "droprate")) {        // pictures left out after a stall, and the speed changes just then
        mc_input *in = open_file(file, 0);
        while (atomic_load(&frames) < 20) mc_sleep_us(2000);
        atomic_store(&playing, in);
        atomic_store(&block_ms, 800);
        mc_sleep_us(2500000);
        printf("%d pictures left out, the next one %.0f ms after the speed change\n", atomic_load(&drops), atomic_load(&after_rate_us) / 1e3);
        check(atomic_load(&rate_at) != 0, "the stall left pictures out (else this run says nothing)");
        check(atomic_load(&after_rate_us) > 0 && atomic_load(&after_rate_us) < 150000, "left out pictures are not waited for");
        mc_input_close(in);
    } else if (!strcmp(what, "seekstill")) {       // vfr clip in a loop, a seek into its long still
        mc_input *in = open_file(file, 0);
        mc_input_set_loop(in, 1);
        mc_sleep_us(500000);
        mc_input_seek(in, 7000000);
        for (int i = 0; i < 8000 && !atomic_load(&wrap_gap_us); i++) mc_sleep_us(1000);
        printf("from the last picture to the first one of the next round: %.2f s\n", atomic_load(&wrap_gap_us) / 1e6);
        check(atomic_load(&wrap_gap_us) > 0 && atomic_load(&wrap_gap_us) < 400000, "the loop goes round at the end of the file");
        mc_input_close(in);
    } else if (!strcmp(what, "seekend")) {         // paused; seeks to and past the end; argv[3], argv[4] = where the last picture is, the length (ms)
        mc_input *in = open_file(file, 0);
        while (atomic_load(&frames) < 5) mc_sleep_us(2000);
        mc_input_set_paused(in, 1);
        int64_t last = atoll(argv[3]) * 1000, len = atoll(argv[4]) * 1000, to[] = {len - 5000, 999999000000LL, len};
        for (int i = 0; i < 3; i++) {
            mc_input_seek(in, 0);
            mc_sleep_us(700000);
            mc_input_get_position(in, &pos, &dur, &fin);
            check(!fin && pos < 100000, "back at the start, not at the end any more");
            int n = atomic_load(&frames);
            mc_input_seek(in, to[i]);
            mc_sleep_us(1000000);
            mc_input_get_position(in, &pos, &dur, &fin);
            printf("seek to %.3f s: position %.3f s, picture %.3f s, %d new, finished %d\n", to[i] / 1e6, pos / 1e6, atomic_load(&last_pts) / 1e6, atomic_load(&frames) - n, fin);
            check(atomic_load(&frames) == n + 1 && llabs(atomic_load(&last_pts) - last) < 3000, "the last picture shows, once");
            check(pos <= len && pos > last - 60000, "the position is inside the clip, at its end");
            if (i) check(fin, "sent to the end in a pause it has ended (Play starts it over)");
        }
        mc_input_set_loop(in, 1);                  // paused with Loop on: the last picture stays until Play, then round again
        mc_input_seek(in, 0); mc_sleep_us(700000);
        mc_input_seek(in, len); mc_sleep_us(700000);
        check(llabs(atomic_load(&last_pts) - last) < 3000, "Loop, paused: the last picture stays");
        atomic_store(&wrap_gap_us, 0);
        int n = atomic_load(&frames);
        mc_input_set_paused(in, 0); mc_sleep_us(1200000);
        printf("Play: %d pictures in 1.2 s, now at %.2f s\n", atomic_load(&frames) - n, atomic_load(&last_pts) / 1e6);
        check(atomic_load(&frames) - n > 5 && atomic_load(&last_pts) < last, "Play then goes round");
        mc_input_close(in);
    } else if (!strcmp(what, "seekendplay")) {     // on air: sent past the end while it plays; argv[3] = last picture (ms), argv[4] = a file to queue
        int64_t last = atoll(argv[3]) * 1000;
        double rates[] = {1, 0.25, 4};
        for (int i = 0; i < 3; i++) {
            mc_input *in = open_file(file, 0);
            mc_input_set_rate(in, rates[i]);
            mc_sleep_us(500000);
            long long a = atomic_load(&sound);
            mc_input_seek(in, 999999000000LL); mc_sleep_us(30000);
            double e = until_end(in, 4);
            printf("speed %.2f: ended after %.2f s at picture %.3f s, %.2f s of sound\n", rates[i], e, atomic_load(&last_pts) / 1e6, (atomic_load(&sound) - a) / 48000.0);
            check(e >= 0 && e < 1.2 && llabs(atomic_load(&last_pts) - last) < 3000, "it shows the last picture and ends");
            mc_input_close(in);
        }
        for (int m = 0; m < 2; m++) {              // Loop, without and with Mark Out
            mc_input *in = open_file(file, 0);
            mc_input_set_loop(in, 1);
            if (m) mc_input_set_marks(in, -1, 1000000);
            mc_sleep_us(500000);
            mc_input_seek(in, 999999000000LL); mc_sleep_us(1000000);
            int n = atomic_load(&frames);
            mc_sleep_us(2000000);
            mc_input_get_position(in, &pos, &dur, &fin);
            printf("Loop%s: %d pictures in 2 s\n", m ? " and Mark Out" : "", atomic_load(&frames) - n);
            check(!fin && atomic_load(&frames) - n > 40, m ? "Loop with Mark Out goes on" : "Loop goes on");
            mc_input_close(in);
        }
        mc_input *in = open_file(file, 0);
        mc_input_set_marks(in, -1, 1000000); mc_sleep_us(500000);
        mc_input_seek(in, 999999000000LL); mc_sleep_us(30000);
        double e = until_end(in, 4);
        check(e >= 0 && e < 1.2, "Mark Out: ends");
        mc_input_close(in);
        in = open_file(file, 0);
        mc_input_queue_next(in, argv[4]); mc_sleep_us(500000);
        mc_input_seek(in, 999999000000LL); mc_sleep_us(1300000);
        int n1 = atomic_load(&frames);
        mc_sleep_us(1000000);
        mc_input_get_position(in, &pos, &dur, &fin);
        printf("queued file: %d pictures in 1 s, length %.2f s\n", atomic_load(&frames) - n1, dur / 1e6);
        check(!fin && dur > 5000000 && atomic_load(&frames) - n1 > 20, "the queued file plays");
        mc_input_close(in);
    } else if (!strcmp(what, "seeksound")) {       // sound only
        mc_input *in = open_file(file, 0);
        mc_sleep_us(500000);
        mc_input_seek(in, 999999000000LL); mc_sleep_us(30000);
        check(until_end(in, 2) >= 0, "playing: ends");
        mc_input_set_paused(in, 1);
        mc_input_seek(in, 500000); mc_sleep_us(300000);
        mc_input_seek(in, 999999000000LL); mc_sleep_us(300000);
        mc_input_get_position(in, &pos, &dur, &fin);
        check(fin && pos == dur, "paused: at the end, not past it");
        mc_input_restart(in); mc_input_set_paused(in, 0);
        long long a = atomic_load(&sound);
        mc_sleep_us(1000000);
        check(atomic_load(&sound) - a > 40000, "Restart plays");
        mc_input_close(in);
    } else if (!strcmp(what, "seekshort")) {       // picture 1 s, sound 6 s: seeks to where only sound is left
        mc_input *in = open_file(file, 0);
        mc_sleep_us(400000);
        long long a = atomic_load(&sound);
        mc_input_seek(in, 3000000); mc_sleep_us(30000);
        double e = until_end(in, 6);
        printf("from 3 s: ended after %.2f s, %.2f s of sound, picture %.2f s\n", e, (atomic_load(&sound) - a) / 48000.0, atomic_load(&last_pts) / 1e6);
        check(e > 2.8 && e < 4 && atomic_load(&sound) - a > 48000 * 2.8, "the sound plays from there to its end");
        check(llabs(atomic_load(&last_pts) - 960000) < 3000, "the last picture stands there");
        mc_input_seek(in, 0); mc_sleep_us(400000);
        a = atomic_load(&sound);
        mc_input_seek(in, 999999000000LL); mc_sleep_us(30000);
        e = until_end(in, 3);
        check(e >= 0 && e < 1.2 && atomic_load(&sound) - a < 48000, "past the end: ends, the sound does not start again");
        mc_input_set_paused(in, 1);
        mc_input_seek(in, 0); mc_sleep_us(500000);
        mc_input_seek(in, 3000000); mc_sleep_us(700000);
        mc_input_get_position(in, &pos, &dur, &fin);
        check(!fin && pos == 3000000 && llabs(atomic_load(&last_pts) - 960000) < 3000, "paused at 3 s: the last picture, at 3 s");
        a = atomic_load(&sound);
        mc_input_set_paused(in, 0);
        e = until_end(in, 6);
        check(e > 2.8 && e < 4 && atomic_load(&sound) - a > 48000 * 2.8, "Play goes on from there");
        mc_input_close(in);
    } else if (!strcmp(what, "seekvfr")) {         // pictures 0-1 s, then 9-10 s: into the still, and just after its end
        mc_input *in = open_file(file, 0);
        mc_sleep_us(300000);
        mc_input_set_paused(in, 1);
        mc_input_seek(in, 9500000); mc_sleep_us(700000);
        printf("9.5 s: picture %.2f s\n", atomic_load(&last_pts) / 1e6);
        check(llabs(atomic_load(&last_pts) - 9500000) < 41000, "9.5 s shows the picture of 9.5 s");
        mc_input_seek(in, 7500000); mc_sleep_us(700000);
        mc_input_get_position(in, &pos, &dur, &fin);
        printf("7.5 s: picture %.2f s, position %.2f s\n", atomic_load(&last_pts) / 1e6, pos / 1e6);
        // An MP4 with B-frames finds its place by decoding order, and the picture after the still is decoded before 7.5 s: the seek
        // starts there and shows that one, as 3.0.4 did (argv[3] = "b").
        int late = argc > 3;
        if (late) check(llabs(atomic_load(&last_pts) - 9000000) < 3000 && llabs(pos - 9000000) < 3000, "7.5 s goes to the picture after the still, the position too");
        else check(llabs(atomic_load(&last_pts) - 960000) < 3000 && pos == 7500000, "7.5 s shows the picture that stands there");
        int n = atomic_load(&frames); int64_t t0 = mc_now_us();
        mc_input_set_paused(in, 0);
        while (atomic_load(&frames) == n && mc_now_us() - t0 < 4000000) mc_sleep_us(1000);
        double w = (atomic_load(&nth_at[n & 1023]) - t0) / 1e6; long long q = atomic_load(&nth_pts[n & 1023]);
        printf("Play: the next picture (%.2f s) after %.2f s; looked %.2f s later\n", q / 1e6, w, (mc_now_us() - t0) / 1e6 - w);
        if (late) check(w < 0.2 && llabs(q - 9040000) < 3000, "Play goes on with the very next picture");
        else check(w > 1.35 && w < 1.65 && llabs(q - 9000000) < 3000, "it stands for what is left of it, then the very next picture");
        mc_input_close(in);
        atomic_store(&last_pts, 0); atomic_store(&last_at, 0); atomic_store(&wrap_gap_us, 0);
        in = open_file(file, 0);                   // a plain loop, no seek
        mc_input_set_loop(in, 1);
        for (int i = 0; i < 12500 && !atomic_load(&wrap_gap_us); i++) mc_sleep_us(1000);
        printf("plain loop: %.2f s from the last picture to the first one\n", atomic_load(&wrap_gap_us) / 1e6);
        check(atomic_load(&wrap_gap_us) > 0 && atomic_load(&wrap_gap_us) < 400000, "it loops at its end");
        mc_input_close(in);
    } else if (!strcmp(what, "seekslow")) {        // 1 picture a second, 4 s: into the last one
        mc_input *in = open_file(file, 0);
        mc_sleep_us(300000);
        mc_input_set_paused(in, 1);
        mc_input_seek(in, 3500000); mc_sleep_us(700000);
        check(llabs(atomic_load(&last_pts) - 3000000) < 3000, "3.5 s shows the last picture");
        mc_input_seek(in, 0); mc_sleep_us(300000);
        mc_input_seek(in, 2500000); mc_sleep_us(700000);
        printf("2.5 s: picture %.2f s\n", atomic_load(&last_pts) / 1e6);
        check(llabs(atomic_load(&last_pts) - 2000000) < 3000, "2.5 s shows the picture of 2 s");
        mc_input_set_paused(in, 0);
        double e = until_end(in, 4);
        printf("Play from 2.5 s: ended after %.2f s\n", e);
        check(e > 1.3 && e < 1.8 && llabs(atomic_load(&last_pts) - 3000000) < 3000, "Play from there shows the last one and ends in time");
        mc_input_close(in);
    } else if (!strcmp(what, "lateloop")) {        // 1 picture a second, 4 s: Loop switched on while the last one stands
        mc_input *in = open_file(file, 0);
        while (atomic_load(&frames) < 4) mc_sleep_us(2000);
        mc_sleep_us(300000);
        mc_input_get_position(in, &pos, &dur, &fin);
        check(!fin, "the last picture still has its time");
        mc_input_set_loop(in, 1);
        for (int i = 0; i < 3000 && !atomic_load(&wrap_gap_us); i++) mc_sleep_us(1000);
        printf("the last picture stood %.2f s\n", atomic_load(&wrap_gap_us) / 1e6);
        check(atomic_load(&wrap_gap_us) > 850000 && atomic_load(&wrap_gap_us) < 1300000, "it stands to its end, then round again");
        mc_input_close(in);
    } else if (!strcmp(what, "readerror")) {       // 6 s clip, one read error in the middle
        mc_input *in = open_file(file, 0);
        while (atomic_load(&frames) < 20) mc_sleep_us(2000);
        atomic_store(&fail_reads, 1);
        double t = until_end(in, 12);
        printf("finished after %.2f s, went back %.2f s, %d pictures\n", t, atomic_load(&back_us) / 1e6, atomic_load(&frames));
        check(t > 0 && atomic_load(&back_us) < 500000, "goes on from where reading stopped, not from the beginning");
        check(atomic_load(&frames) >= 140 && atomic_load(&frames) <= 160, "nothing is played twice or left out");
        mc_input_close(in);
    } else if (!strcmp(what, "deaddisk")) {        // reading never works again
        mc_input *in = open_file(file, 0);
        while (atomic_load(&frames) < 20) mc_sleep_us(2000);
        atomic_store(&fail_reads, -1);
        int64_t t0 = mc_now_us();
        while (!mc_input_open_failed(in) && mc_now_us() - t0 < 20000000) mc_sleep_us(5000);
        printf("gave up after %.1f s\n", (mc_now_us() - t0) / 1e6);
        check(mc_input_open_failed(in) == 2, "ends on the error instead of trying for ever");
        check(atomic_load(&last_state) == MC_STATE_ERROR, "the reason stays on the input");
        mc_input_close(in);
    } else if (!strcmp(what, "seekjump")) {        // sent into the 56 s that are not there
        mc_input *in = open_file(file, 0);
        mc_sleep_us(500000);
        int64_t t0 = mc_now_us();
        mc_input_seek(in, 30000000);
        double next = until_picture(t0, 60000, 60200, 5), e = until_end(in, 6);
        printf("the next picture there is after %.2f s, end %.2f s later\n", next, e);
        check(next > 0 && next < 1.5 && e > 3.5 && e < 5, "goes on where there is something");
        mc_input_close(in);
    } else if (!strcmp(what, "jump")) {            // 4 s, then time stamps 60 s (or argv[3] s) later, 4 s; argv[4] = no sound (after the jump)
        int far = argc > 3 ? atoi(argv[3]) : 60, silent = argc > 4;
        int64_t t0 = mc_now_us();
        mc_input *in = open_file(file, 0);
        double t = until_end(in, 14);
        printf("%d s: longest stand %.2f s, %d pictures, %d left out, %.2f s of sound, longest silence %.2f s, ended after %.2f s\n", far, atomic_load(&max_gap_us) / 1e6,
               atomic_load(&frames), atomic_load(&drops), atomic_load(&sound) / 48000.0, atomic_load(&snd_gap_us) / 1e6, (mc_now_us() - t0) / 1e6);
        check(atomic_load(&frames) == 200 && !atomic_load(&drops), "every picture before and after the jump shows");
        check(t > 7.5 && t < 10 && atomic_load(&max_gap_us) < (silent ? 1300000 : 300000), "it goes on at once, not when the time stamps say");
        if (!silent) check(atomic_load(&sound) > 48000 * 7.9 && atomic_load(&snd_gap_us) < 300000, "its sound too");
        mc_input_close(in);
    } else if (!strcmp(what, "meant")) {           // argv[3] = longest still (s), argv[4] = pictures, argv[5] = speed, argv[6] = s of sound (0 = not asked): the still stands its time
        double stand = atof(argv[3]), rate = atof(argv[5]), snd = atof(argv[6]);
        mc_input *in = open_file(file, 0);
        if (rate != 1) mc_input_set_rate(in, rate);
        double t = until_end(in, stand / rate + 14);
        printf("%.0f s at %.0fx: longest stand %.2f s, %d pictures, %d left out, %.2f s of sound, ended after %.2f s\n", stand, rate, atomic_load(&max_gap_us) / 1e6,
               atomic_load(&frames), atomic_load(&drops), atomic_load(&sound) / 48000.0, t);
        check(t > 0 && fabs(atomic_load(&max_gap_us) / 1e6 - stand / rate) < 0.3, "the still stands as long as the file says");
        check(atomic_load(&frames) == atoi(argv[4]) && !atomic_load(&drops), "every picture shows");
        if (snd > 0) check(atomic_load(&sound) > 48000 * (snd - 0.15), "its sound too");
        mc_input_close(in);
    } else if (!strcmp(what, "beforestill")) {     // argv[3] = pictures before the still, argv[4] = ms a picture: they come in time, not after it
        int n = atoi(argv[3]); double one = atof(argv[4]) / 1e3;
        mc_input *in = open_file(file, 0);
        while (!atomic_load(&frames) && !mc_input_open_failed(in)) mc_sleep_us(500);
        int64_t t0 = mc_now_us();
        while (atomic_load(&frames) < n && mc_now_us() - t0 < (n * one + 1) * 1e6) mc_sleep_us(500);
        double t = (mc_now_us() - t0) / 1e6;
        printf("picture %d of %d before the still after %.2f s (due %.2f s), %d left out, decoded by %s\n", atomic_load(&frames), n, t, (n - 1) * one, atomic_load(&drops),
               mc_input_video_decode_mode(in) == 1 ? "the hardware" : "software");
        check(atomic_load(&frames) == n && t < (n - 1) * one + 0.15 && !atomic_load(&drops), "the pictures before a long still come in time");
        mc_input_close(in);
    } else if (!strcmp(what, "playstill")) {       // pictures 0-1 s, then 9-10 s, sound all the way: sent to 3 s while it plays
        mc_input *in = open_file(file, 0);
        mc_sleep_us(500000);
        long long a = atomic_load(&sound);
        int64_t t0 = mc_now_us();
        mc_input_seek(in, 3000000);
        mc_sleep_us(200000);
        atomic_store(&snd_at, 0); atomic_store(&snd_gap_us, 0);
        double held = until_picture(t0, 940, 980, 3), next = until_picture(t0, 9000, 9100, 9), e = until_end(in, 4);
        double all = (mc_now_us() - t0) / 1e6;
        printf("the picture that stands there after %.2f s, the next one after %.2f s, end after %.2f s (%.2f s), %.2f s of sound, longest silence %.2f s\n",
               held, next, all, e, (atomic_load(&sound) - a) / 48000.0, atomic_load(&snd_gap_us) / 1e6);
        check(atomic_load(&snd_gap_us) < 200000 && atomic_load(&sound) - a > 48000 * 6.9, "no hole in the sound, none lost");
        check(held > 0 && held < 1.2, "the picture that stands there shows soon");
        check(next > 5.9 && next < 6.9 && all > 6.9 && all < 7.9, "the next one and the end come in time");
        mc_input_close(in);
    } else if (!strcmp(what, "pausestill")) {      // the same clip, a pause of 1.5 s before the still, inside it, and near its end
        int at[] = {500, 3000, 7800};
        for (int i = 0; i < 3; i++) {
            atomic_store(&frames, 0); atomic_store(&last_pts, 0); atomic_store(&last_at, 0); atomic_store(&sound, 0);
            mc_input *in = open_file(file, 0);
            while (!atomic_load(&frames)) mc_sleep_us(1000);
            int64_t t0 = mc_now_us();
            mc_sleep_us(at[i] * 1000LL);
            mc_input_set_paused(in, 1); mc_sleep_us(1500000); mc_input_set_paused(in, 0);
            atomic_store(&snd_at, 0); atomic_store(&snd_gap_us, 0);
            double next = until_picture(t0, 9000, 9100, 22), e = until_end(in, 4);
            printf("pause at %.1f s: the next picture after %.2f s, end %.2f s later, %.2f s of sound, longest silence %.2f s\n",
                   at[i] / 1e3, next, e, atomic_load(&sound) / 48000.0, atomic_load(&snd_gap_us) / 1e6);
            check(next > 10.3 && next < 10.8 && e > 0.7 && e < 1.4, "the still stands its time and no longer");
            check(atomic_load(&snd_gap_us) < 200000 && atomic_load(&sound) > 48000 * 9.8, "no hole in the sound, none lost");
            mc_input_close(in);
        }
    } else if (!strcmp(what, "slides")) {          // argv[3] pictures, one every argv[4] s, with sound
        int n = atoi(argv[3]), each = atoi(argv[4]);
        int64_t t0 = mc_now_us();
        mc_input *in = open_file(file, 0);
        double first = until_picture(t0, 0, 100, 40), worst = 0;
        t0 = mc_now_us();
        for (int i = 1; i < n; i++) {
            double w = until_picture(t0, i * each * 1000 - 20, i * each * 1000 + 100, n * each + 5.0) - i * each;
            if (fabs(w) > fabs(worst)) worst = w;
        }
        double e = until_end(in, each + 2);
        printf("first picture after %.2f s, worst one %.2f s off, end %.2f s after the last, %.2f s of sound, longest silence %.2f s\n", first, worst, e,
               atomic_load(&sound) / 48000.0, atomic_load(&snd_gap_us) / 1e6);
        check(first >= 0 && first < 1, "the first picture shows at once");
        check(fabs(worst) < 0.15 && e > each - 0.5 && e < each + 0.6, "every picture comes in time");
        check(atomic_load(&snd_gap_us) < 200000 && atomic_load(&sound) > 48000 * (n * each - 0.2), "no hole in the sound, none lost");
        mc_input_close(in);
    } else if (!strcmp(what, "loopmarks")) {       // Loop between Mark In argv[3] and Mark Out argv[4] (ms), argv[5] = its pictures, argv[6] = pictures a second * 1000, argv[7] = ms the sound may be off
        double want = atof(argv[5]) * 1000 / atof(argv[6]);
        mc_input *in = open_file(file, 0);
        mc_input_set_loop(in, 1);
        mc_input_set_marks(in, atoll(argv[3]) * 1000, atoll(argv[4]) * 1000);
        mc_input_seek(in, atoll(argv[3]) * 1000);
        double t0 = 0, t1 = 0; int rounds = -1; int64_t was = 0, end = mc_now_us() + (int64_t)(want * 8.5e6);
        while (mc_now_us() < end && rounds < 6) {
            int64_t p = atomic_load(&last_pts);
            if (p < was - 300000 && ++rounds >= 0) { t1 = atomic_load(&last_at) / 1e6; if (!rounds) { t0 = t1; due_first = 0; } }
            was = p;
            mc_sleep_us(500);
        }
        double each = rounds > 0 ? (t1 - t0) / rounds : -1;
        printf("%d rounds of %.4f s (%.4f in pictures), the sound %.2f ms off its place after them\n", rounds, each, want, due_off * 1000);
        check(rounds >= 6 && fabs(each - want) < 0.001, "a round is as long as its pictures");
        check(fabs(due_off) < (argc > 7 ? atof(argv[7]) : 1) / 1000, "the sound of the rounds follows without a gap or an overlap");
        mc_input_close(in);
    } else if (!strcmp(what, "outstill")) {        // the still clip: Mark Out set to 4 s while the picture after the still waits already (from 7 s on)
        int64_t t0 = mc_now_us();
        mc_input *in = open_file(file, 0);
        mc_sleep_us(7600000);
        mc_input_set_marks(in, -1, 8300000);
        double e = until_end(in, 10);
        e = e < 0 ? e : (mc_now_us() - t0) / 1e6;
        printf("ended after %.2f s at picture %.2f s\n", e, atomic_load(&last_pts) / 1e6);
        check(e > 8.2 && e < 8.9 && atomic_load(&last_pts) < 1000000, "ends at Mark Out, the picture after it does not show");
        mc_input_close(in);
    } else if (!strcmp(what, "speedback")) {       // argv[3] = what is done, "speed:seconds,…" (0 = a pause), then normal speed; argv[4] = options
        // m = a loop between 1 and 3 s, n<file> = a List's next file, s = the change comes in a long still, a = sound only
        const char *o = argc > 4 ? argv[4] : "";
        int still = o[0] == 's', only = o[0] == 'a', wraps = o[0] == 'm';
        mc_input *in = open_file(file, 0);
        if (wraps) { mc_input_set_loop(in, 1); mc_input_set_marks(in, 1000000, 3000000); }
        if (o[0] == 'n') mc_input_queue_next(in, o + 1);
        mc_sleep_us(1200000);
        mc_input_reset_audio_queue_stats(in);
        double fastest = 1;         // slower than normal with no picture in the queues (here: a long still) up to 8 s wait, as at 4x: see queue_file_audio
        long long muted = 0;
        for (const char *p = argv[3]; p && *p; p = strchr(p, ',') ? strchr(p, ',') + 1 : NULL) {
            double r = atof(p), hold = atof(strchr(p, ':') + 1);
            if (r > 0) { mc_input_set_paused(in, 0); mc_input_set_rate(in, r); if (r > fastest) fastest = r; if (r < 0.99 && still) fastest = 4; }
            else mc_input_set_paused(in, 1);
            mc_sleep_us(150000 < hold * 1e6 ? 150000 : (int64_t)(hold * 1e6));      // what was on its way
            long long a = atomic_load(&sound);
            if (hold > 0.15) mc_sleep_us((int64_t)(hold * 1e6) - 150000);
            if (r != 1) muted += atomic_load(&sound) - a;
        }
        mc_input_get_position(in, &pos, &dur, &fin);
        atomic_store(&max_gap_us, 0); atomic_store(&back_us, 0); atomic_store(&drops, 0);
        int n = atomic_load(&frames);
        int64_t t0 = mc_now_us(), p0 = pos;
        heard_loop = wraps ? 2 : 0;
        listen_from(t0);
        atomic_store(&gap_from, t0);                // (at 0.05x and in a pause the picture has stood for a while)
        mc_input_set_paused(in, 0);
        mc_input_set_rate(in, 1);
        mc_sleep_us(wraps ? 1800000 : 1000000);
        mc_input_audio_queue_stats q;
        mc_input_get_audio_queue_stats(in, &q);
        pthread_mutex_lock(&heard_lock);
        double first = heard_first ? (FFMAX(heard_first, heard_due) - t0) / 1e6 : -1, err = heard_err, back = heard_back, at = heard_pos - (heard_last - t0) / 1e6;
        int old = heard_old;
        pthread_mutex_unlock(&heard_lock);
        printf("%s %s: sound after %.3f s, worst %.0f ms from the picture, %d old blocks, %lld samples at other speeds, longest stand %.0f ms, %d pictures (%d left out), at most %.1f s of sound waiting\n",
               argv[3], o[0] ? (o[0] == 'n' ? "next file" : o) : "", first, err * 1000, old, muted, atomic_load(&max_gap_us) / 1e3, atomic_load(&frames) - n, atomic_load(&drops), q.peak_queued_frames / 48000.0);
        check(first >= 0 && first < 0.12, "the sound is back within 0.12 s");
        if (only) {
            printf("sound at %.3f s of the clip when it went back, position then %.3f s\n", at, p0 / 1e6);
            check(fabs(at - p0 / 1e6) < 0.45, "it goes on from the place where the clip was");      // (the position is where reading is: up to 0.1 s early, at 4x 0.4 s)
        } else if (still) check(fabs(at - atof(o + 1)) < 0.12, "it goes on from the place where the clip was");
        else {
            check(fabs(err) < 0.03 && !old, "in time with the picture, nothing old");
            check(atomic_load(&max_gap_us) < 90000 && !atomic_load(&drops) && atomic_load(&frames) - n > (wraps ? 80 : 44), "no hitch in the pictures");
        }
        if (!wraps && o[0] != 'n') check(back < 0.001, "the sound does not go back");
        check(!muted, "not heard at other speeds");
        check(q.peak_queued_frames <= 48000 * 2 * fastest + 5000, fastest == 4 ? "no more than 8 s of it waits" : "no more of it waits than 2 s of playing");
        mc_input_close(in);
    } else if (!strcmp(what, "begin")) {           // argv[3] = start, cue, seek, loop (between 1 and 3 s) or next; argv[4] = at most so many pictures left out (-1 = only print), argv[5] = next file
        /* A clip begins while Program shows it: pictures left out, longest stand, sound against picture. Sound as in "speedback". */
        const char *how = argv[3];
        int most = argc > 4 ? atoi(argv[4]) : -1, next = !strcmp(how, "next"), whole = !strcmp(how, "loopall"), wraps = whole || !strcmp(how, "loop");      // loopall: without marks
        double window = 2.5;
        int64_t t0 = mc_now_us();
        mc_input *in = NULL;
        if (!strcmp(how, "cue")) {
            mc_input_config ic = {.url = file, .realtime = -1, .hwaccel = getenv("HW") != NULL};
            mc_callbacks cb = {0};
            cb.on_video = on_video; cb.on_pixelbuffer = on_pixelbuffer; cb.on_audio = on_audio; cb.on_audio_due = on_audio_due; cb.on_status = on_status; cb.on_video_drop = on_video_drop;
            in = mc_input_open(&ic, cb);
            if (!in) return 2;
            mc_input_set_paused(in, 1);
            mc_sleep_us(1500000);
        } else {
            in = open_file(file, 0);
            if (wraps) { mc_input_set_loop(in, 1); if (!whole) mc_input_set_marks(in, 1000000, 3000000); }
            if (next) mc_input_queue_next(in, argv[5]);
            if (strcmp(how, "start")) mc_sleep_us(wraps ? 2500000 : 2000000);
        }
        int64_t was = atomic_load(&last_pts);
        if (next || wraps) {                       // from the last pictures before the change on
            mc_input_get_position(in, &pos, &dur, &fin);
            if ((next || whole) && dur > pos) mc_sleep_us(dur - pos - 400000);
            was = atomic_load(&last_pts);
        }
        if (strcmp(how, "start")) t0 = mc_now_us();
        due_first = 0;
        int n0 = atomic_load(&frames), d0 = atomic_load(&drops);
        atomic_store(&max_gap_us, 0); atomic_store(&snd_gap_us, 0);
        if (strcmp(how, "start")) atomic_store(&gap_from, t0);
        heard_loop = whole ? dur / 1e6 : wraps ? 2 : 0;
        int hits = 0;
        if (!strcmp(how, "cue")) mc_input_set_paused(in, 0);
        if (!strcmp(how, "seek")) { mc_input_seek(in, 500000); while (atomic_load(&frames) && atomic_load(&last_pts) >= was && mc_now_us() - t0 < 2000000) mc_sleep_us(200); due_first = 0; }
        /* when the first two new pictures come */
        double first = -1, second = -1;
        int64_t before = was;              // (the round may have begun at Mark In already: the step back counts)
        int64_t seen = !strcmp(how, "seek") ? 0 : atomic_load(&last_at), end = t0 + (int64_t)(window * 1e6);
        if (!strcmp(how, "start")) seen = 0;
        while (mc_now_us() < end) {
            int64_t at = atomic_load(&last_at);
            int64_t p = atomic_load(&last_pts);
            if (hits < 2 && ((next || wraps) && !hits ? p < before - 500000 : at != seen)) { at = atomic_load(&last_at); if (hits++) second = (at - t0) / 1e6; else first = (at - t0) / 1e6; }
            seen = at;
            before = p;
            if (mc_now_us() > end - 1000000 && !heard_from) listen_from(mc_now_us());
            mc_sleep_us(200);
        }
        double begins = due_first ? due_first - t0 / 1e6 : -1;
        pthread_mutex_lock(&heard_lock);
        double err = heard_err;
        int blocks = heard_blocks;
        pthread_mutex_unlock(&heard_lock);
        printf("begin %s: %d pictures, %d left out, longest stand %.0f ms, first picture %.0f ms, second %.0f ms, sound due %.0f ms, longest without sound %.0f ms, sound to picture %.0f ms, %s\n", how,
               atomic_load(&frames) - n0, atomic_load(&drops) - d0, atomic_load(&max_gap_us) / 1e3, first * 1e3, second * 1e3, begins * 1e3, atomic_load(&snd_gap_us) / 1e3, err * 1e3,
               mc_input_video_decode_mode(in) == 1 ? "hardware" : "software");
        if (getenv("VTMOST")) check(mc_input_video_decode_mode(in) == 1 && atomic_load(&frames) > n0 + 60, "no further hardware session: the one on air stays");
        if (most >= 0) {
            check(atomic_load(&drops) - d0 <= most, "no picture left out at the beginning");
            if (getenv("STAND")) check(atomic_load(&max_gap_us) < atoi(getenv("STAND")) * 1000, "no picture stands longer than it should");
            check(first >= 0 && second - first < 0.3, "it moves within 0.3 s of its first picture");
            if (!getenv("NOSYNC")) check(blocks > 10 && fabs(err) < 0.03, "in time with the picture");
            if (!strcmp(how, "start")) check(fabs(begins - second) < 0.06, "sound and picture start together");
        }
        mc_input_close(in);
    } else if (!strcmp(what, "loopstress")) {      // Mark In, loop, seek, pause, next file and close at any moment; argv[3] = seconds
        srand(7);
        int64_t end = mc_now_us() + (int64_t)(atof(argv[3]) * 1e6);
        int rounds = 0;
        while (mc_now_us() < end) {
            mc_input *in = open_file(file, 0);
            mc_input_set_loop(in, 1);
            mc_input_set_marks(in, 700000 + rand() % 800000, 2200000 + rand() % 800000);
            for (int k = 0; k < 6; k++) {
                mc_sleep_us(100000 + rand() % 900000);
                switch (rand() % 6) {
                    case 0: mc_input_seek(in, rand() % 3000000); break;
                    case 1: mc_input_set_paused(in, 1); mc_sleep_us(rand() % 200000); mc_input_set_paused(in, 0); break;
                    case 2: mc_input_set_marks(in, 500000 + rand() % 900000, 2500000); break;
                    case 3: mc_input_set_loop(in, 0); mc_sleep_us(50000); mc_input_set_loop(in, 1); break;
                    case 4: mc_input_restart(in); break;
                    default: mc_input_set_rate(in, 0.5 + rand() % 3); break;
                }
            }
            mc_input_set_paused(in, 0); mc_input_set_rate(in, 1); mc_input_set_loop(in, 1); mc_input_set_marks(in, 1000000, 2000000);
            mc_sleep_us(1500000);
            int n = atomic_load(&frames);
            mc_sleep_us(1000000);
            if (atomic_load(&frames) - n < 15) { printf("round %d: %d pictures in 1 s\n", rounds, atomic_load(&frames) - n); check(0, "it goes on after all that"); }
            mc_input_close(in);
            rounds++;
        }
        printf("%d rounds\n", rounds);
        check(rounds > 0, "loop, marks, seek, pause, close at any moment");
    } else if (!strcmp(what, "shortloop")) {       // 0.12 s of a clip from between two keyframes, 50 rounds; Mark Out is moved nearer first
        mc_input *in = open_file(file, 0);
        mc_input_set_loop(in, 1);
        mc_input_set_marks(in, 1480000, 2480000);
        mc_sleep_us(4000000);
        mc_input_set_marks(in, 1480000, 1600000);
        mc_sleep_us(1500000);
        atomic_store(&max_gap_us, 0);
        int n = atomic_load(&frames), d = atomic_load(&drops);
        mc_sleep_us(6000000);                      // 50 rounds
        double per = (atomic_load(&frames) - n) / 50.0;
        printf("%.1f pictures a round (25 fps: 3, 60 fps: 7), %d left out, longest stand %.0f ms\n", per, atomic_load(&drops) - d, atomic_load(&max_gap_us) / 1e3);
        check(per > 2.8 && atomic_load(&max_gap_us) < 200000, "every round has its pictures");
        mc_input_close(in);
    } else if (!strcmp(what, "cuedend")) {         // no sound, cued on one of the last pictures: not finished before Play; argv[4] = us a picture: the rest comes, then
        int64_t one = argc > 4 ? atoll(argv[4]) : 0;
        for (int k = 0; k < (argc > 3 ? atoi(argv[3]) : 4); k++) {
            mc_input *in = open_file(file, 0);
            mc_input_set_paused(in, 1);
            mc_sleep_us(800000);
            mc_input_get_position(in, &pos, &dur, &fin);
            mc_input_seek(in, dur - 20000 - k * 40000);
            mc_sleep_us(1200000);
            mc_input_get_position(in, &pos, &dur, &fin);
            int early = fin, n = atomic_load(&frames);
            int64_t cue = atomic_load(&last_pts);
            mc_input_set_paused(in, 0);
            double e = until_end(in, 2);
            int got = atomic_load(&frames) - n;
            int64_t last = atomic_load(&last_pts);
            printf("cued at %.3f of %.3f s: finished %d; Play: %d pictures, ends after %.2f s\n", pos / 1e6, dur / 1e6, early, got, e);
            check(!early && e >= 0 && e < 0.6, "cued at the end: finished only after Play");
            if (one) {
                check(dur - last < one * 3 / 2 && got == (int)((last - cue + one / 2) / one), "Play shows every picture that was left");
                mc_sleep_us(300000);
                mc_input_get_position(in, &pos, &dur, &fin);
                check(fin && atomic_load(&frames) == n + got, "... and it stays finished, nothing more comes");
            }
            mc_input_close(in);
        }
    } else if (!strcmp(what, "cuedstill")) {       // no sound, pictures that stand long: argv[3] = place of the cue (s, 0 = opened paused), argv[4] = s a picture
        double at = atof(argv[3]), one = atof(argv[4]);
        mc_input *in = open_file(file, 0);
        mc_input_set_paused(in, 1);
        mc_sleep_us(800000);
        if (at > 0) { mc_input_seek(in, (int64_t)(at * 1e6)); mc_sleep_us(800000); }
        mc_input_get_position(in, &pos, &dur, &fin);
        int early = fin, wrong = 0;
        int64_t t0 = mc_now_us(), was = atomic_load(&last_pts), changed = t0;
        double worst = 0, e = -1, want = dur / 1e6 - at;
        check(llabs(was - (int64_t)(at * 1e6)) < 20000, "the picture of the cue stands there");
        mc_input_set_paused(in, 0);
        while (e < 0 && mc_now_us() - t0 < (int64_t)((want + 2) * 1e6)) {
            int64_t p = atomic_load(&last_pts), now = mc_now_us();
            if (p != was) {
                if (p < was || fabs((p - was) / 1e6 - one) > 0.02) wrong = 1;
                double off = fabs((now - changed) / 1e6 - one);
                if (off > worst) worst = off;
                was = p; changed = now;
            }
            mc_input_get_position(in, &pos, &dur, &fin);
            if (fin) e = (now - t0) / 1e6;
            mc_sleep_us(2000);
        }
        printf("cued at %.1f s: finished %d; Play: ends after %.2f s (%.2f s are left), a picture stands up to %.0f ms too long or short, out of order %d\n", at, early, e, want, worst * 1e3, wrong);
        check(!early && fabs(e - want) < 0.25, "every picture stands its time, then it ends");
        check(!wrong && worst < 0.1, "in order");
        mc_input_close(in);
    } else if (!strcmp(what, "cuedsound")) {       // with sound, cued on one of the last pictures: Play shows the rest with its sound, at once; argv[3] = us a picture, argv[4] = 1: the sound says where it is
        int64_t one = atoll(argv[3]);
        for (int k = 0; k < 4; k++) {
            mc_input *in = open_file(file, 0);
            mc_input_set_paused(in, 1);
            mc_sleep_us(800000);
            mc_input_get_position(in, &pos, &dur, &fin);
            mc_input_seek(in, dur - one / 2 - k * one);
            mc_sleep_us(1200000);
            mc_input_get_position(in, &pos, &dur, &fin);
            int early = fin, n = atomic_load(&frames);
            int64_t cue = atomic_load(&last_pts);
            long long snd = atomic_load(&sound);
            int64_t t0 = mc_now_us();
            listen_from(t0);
            mc_input_set_paused(in, 0);
            double e = until_end(in, 2);
            int got = atomic_load(&frames) - n;
            int64_t last = atomic_load(&last_pts);
            pthread_mutex_lock(&heard_lock);
            double first = heard_first ? (heard_first - t0) / 1e6 : -1, err = heard_err;
            pthread_mutex_unlock(&heard_lock);
            printf("cued at %.3f of %.3f s: finished %d; Play: %d pictures, %.0f ms of sound, the first after %.0f ms", pos / 1e6, dur / 1e6, early, got, (atomic_load(&sound) - snd) / 48.0, first * 1e3);
            if (argc > 4) printf(", sound to picture %.0f ms", err * 1e3);
            printf("; ends after %.2f s\n", e);
            check(!early && e >= 0 && e < 0.6, "with sound: finished only after Play, and without a wait");
            check(dur - last < one * 3 / 2 && got == (int)((last - cue + one / 2) / one), "Play shows every picture that was left");
            check(first >= 0 && first < 0.2 && (argc < 5 || fabs(err) < 0.03), "the sound comes at once and in time");
            mc_sleep_us(300000);
            mc_input_get_position(in, &pos, &dur, &fin);
            check(fin && atomic_load(&frames) == n + got, "... and it stays finished, nothing more comes");
            mc_input_close(in);
        }
    } else if (!strcmp(what, "cuedgo")) {          // cued on one of the last pictures with another file queued (argv[3]) or, "loop", with Loop on: nothing moves before Play
        int loop = !strcmp(argv[3], "loop");
        for (int k = 0; k < 4; k++) {
            mc_input *in = open_file(file, 0);
            mc_input_set_paused(in, 1);
            if (loop) mc_input_set_loop(in, 1);
            mc_sleep_us(800000);
            mc_input_get_position(in, &pos, &dur, &fin);
            int64_t len = dur, at = len - 20000 - k * 40000;       // (dur is the next file's after Play)
            mc_input_seek(in, at);
            mc_sleep_us(500000);
            if (!loop) mc_input_queue_next(in, argv[3]);
            int n = atomic_load(&frames), early = 0;
            int64_t cue = atomic_load(&last_pts);
            for (int i = 0; i < 100; i++) { mc_input_get_position(in, &pos, &dur, &fin); early |= fin || llabs(pos - at) > 100000; mc_sleep_us(10000); }
            int moved = atomic_load(&frames) - n;
            atomic_store(&back_us, 0);
            mc_input_set_paused(in, 0);
            int ended = 0;
            for (int i = 0; i < 100; i++) { mc_input_get_position(in, &pos, &dur, &fin); ended |= fin; mc_sleep_us(10000); }
            printf("cued at %.3f s: %d new pictures, ended or moved %d; Play: %d pictures in 1 s, back by %.2f s, finished %d\n", cue / 1e6, moved, early, atomic_load(&frames) - n, atomic_load(&back_us) / 1e6, ended);
            check(!moved && !early, "cued: it stays there");
            check(!ended && atomic_load(&frames) - n > 10 && atomic_load(&back_us) >= len - 60000, loop ? "Play: to the last picture, then round again" : "Play: to the last picture, then the next file");
            if (!loop) {       // taken back while cued: it simply ends after Play
                mc_input_close(in);
                in = open_file(file, 0);
                mc_input_set_paused(in, 1);
                mc_sleep_us(800000);
                mc_input_seek(in, at);
                mc_sleep_us(500000);
                mc_input_queue_next(in, argv[3]);
                mc_sleep_us(300000);
                int back = mc_input_cancel_next(in);
                mc_sleep_us(300000);
                mc_input_get_position(in, &pos, &dur, &fin);
                early = fin;
                mc_input_set_paused(in, 0);
                double e = until_end(in, 2);
                check(back == 1 && !early && e >= 0 && e < 0.6, "the next file taken back while cued: finished only after Play");
            }
            mc_input_close(in);
        }
    } else if (!strcmp(what, "stampsback")) {      // argv[3] s in all; the time stamps start again at 0 on the way: it ends when all of it was shown
        mc_input *in = open_file(file, 0);
        double want = atof(argv[3]), e = until_end(in, want + 12);
        int n = atomic_load(&frames); double snd = atomic_load(&sound) / 48000.0;
        printf("ends after %.2f s (all of it: %.1f s), %d pictures, %.2f s of sound, longest gap %.0f ms\n", e, want, n, snd, atomic_load(&max_gap_us) / 1e3);
        check(n >= want * 25 - 3 && snd > want - 0.2, "the part after it is shown and heard too");
        check(atomic_load(&max_gap_us) < 200000, "without a halt");
        check(e > want - 1 && e < want + 1.6, "it ends when all of it was shown, without standing on the last picture");
        mc_input_close(in);
    } else if (!strcmp(what, "pausedseek")) {      // paused on one of the last pictures with another file queued (argv[3]): seeking and Restart still work
        for (int k = 0; k < 4; k++) {
            mc_input *in = open_file(file, 0);
            mc_sleep_us(300000);
            mc_input_set_paused(in, 1);
            mc_sleep_us(500000);
            mc_input_get_position(in, &pos, &dur, &fin);
            int64_t len = dur;
            mc_input_queue_next(in, argv[3]);
            mc_input_seek(in, len - 20000 - k * 40000);
            mc_sleep_us(700000);
            int ok = 1;
            for (int i = 0; i < 3; i++) {
                int64_t to = i == 1 ? len - 60000 : 500000 + i * 200000;
                int n = atomic_load(&frames);
                mc_input_seek(in, to);
                mc_sleep_us(700000);
                int64_t at = atomic_load(&last_pts);
                if (atomic_load(&frames) == n || llabs(at - to) > 60000) { ok = 0; printf("seek to %.2f s: %d new pictures, stands at %.2f s\n", to / 1e6, atomic_load(&frames) - n, at / 1e6); }
            }
            check(ok, "paused near the end with the next file queued: every seek shows its picture");
            mc_input_close(in);
        }
    } else if (!strcmp(what, "cutread")) {         // the wrap comes while the second decoder still reads: the same pictures as when played through
        atomic_store(&sums_on, 1);
        mc_input *in = open_file(file, 0);
        mc_sleep_us(5200000);
        mc_input_close(in);
        atomic_store(&sums_on, 2);
        in = open_file(file, 0);
        mc_input_set_loop(in, 1);
        mc_input_set_marks(in, 1900000, 5000000);
        mc_sleep_us(17000000);
        mc_input_close(in);
        printf("%d pictures the same, %d not, %d left out\n", atomic_load(&sums_same), atomic_load(&sums_other), atomic_load(&drops));
        check(atomic_load(&sums_same) > 200 && !atomic_load(&sums_other), "a loop shows the pictures of the clip");
    } else if (!strcmp(what, "many")) {            // argv[3] loops of one clip at once, argv[4] = with marks: pictures left out, memory
        int k = atoi(argv[3]);
        mc_input *in[32];
        for (int i = 0; i < k; i++) { in[i] = open_file(file, 0); mc_input_set_loop(in[i], 1); if (argc > 4) mc_input_set_marks(in[i], 1000000, 4000000); mc_sleep_us(170000); }
        mc_sleep_us(4000000);
        int n = atomic_load(&frames), d = atomic_load(&drops);
        double most = 0;
        for (int i = 0; i < 150; i++) {
            task_vm_info_data_t v; mach_msg_type_number_t c = TASK_VM_INFO_COUNT;
            if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&v, &c) == KERN_SUCCESS && v.phys_footprint / 1e6 > most) most = v.phys_footprint / 1e6;
            mc_sleep_us(100000);
        }
        printf("many %d%s: %d pictures, %d left out in 15 s, at most %.0f MB\n", k, argc > 4 ? " with marks" : "", atomic_load(&frames) - n, atomic_load(&drops) - d, most);
        for (int i = 0; i < k; i++) mc_input_close(in[i]);
    } else if (!strcmp(what, "slownext")) {        // 0.5x, sound 1 s longer than the picture (2 s in all), then argv[3]
        mc_input *in = open_file(file, 0);
        mc_input_set_rate(in, 0.5);
        mc_input_queue_next(in, argv[3]);
        int64_t t0 = mc_now_us();
        do { mc_sleep_us(5000); mc_input_get_position(in, &pos, &dur, &fin); } while (dur < 3000000 && mc_now_us() - t0 < 8000000);
        double at = (mc_now_us() - t0) / 1e6;
        printf("next file after %.2f s, wanted 4 s\n", at);
        check(at > 3.7 && at < 4.5, "0.5x: the next file waits for the end of the sound");
        mc_input_close(in);
    } else if (!strcmp(what, "slowahead")) {       // a file with its sound seconds ahead of the pictures; argv[3] = speed (0.25), argv[4] = only print
        double r = argc > 3 ? atof(argv[3]) : 0.25;
        int only = argc > 4;
        mc_input *in = open_file(file, 0);
        mc_sleep_us(300000);
        mc_input_set_rate(in, r);
        mc_sleep_us(300000);
        atomic_store(&max_gap_us, 0); atomic_store(&gap_from, mc_now_us());
        int64_t t0 = mc_now_us();
        int n = atomic_load(&frames), d = atomic_load(&drops);
        mc_sleep_us(6000000);
        double stand = (mc_now_us() - FFMAX(atomic_load(&last_at), t0)) / 1e6, gap = atomic_load(&max_gap_us) / 1e6;
        mc_input_audio_queue_stats q;
        mc_input_get_audio_queue_stats(in, &q);
        printf("%.2fx: %d pictures, %d left out, longest stand %.2f s, at most %.1f s of sound waiting\n", r, atomic_load(&frames) - n, atomic_load(&drops) - d, FFMAX(stand, gap), q.peak_queued_frames / 48000.0);
        if (!only) check(FFMAX(stand, gap) < 0.3, "the pictures go on");
        check(q.peak_queued_frames < 48000 * 8.2, "no more than 8 s of sound waits");
        mc_input_set_rate(in, 1);
        t0 = mc_now_us();
        do { mc_sleep_us(20000); mc_input_get_audio_queue_stats(in, &q); } while (q.queued_frames > 48000 * 2.05 && mc_now_us() - t0 < 12000000);
        printf("normal speed again: 2 s of sound or less waiting after %.2f s\n", (mc_now_us() - t0) / 1e6);
        check(mc_now_us() - t0 < 7000000, "back to 2 s of sound within 7 s");
        mc_input_close(in);
    } else if (!strcmp(what, "speedend")) {        // 6 s clip at 2x with Mark Out at 4 s, then at 4x to its end, then 2x with a file queued (argv[3])
        double want[] = {2.0, 1.5};
        for (int i = 0; i < 2; i++) {
            mc_input *in = open_file(file, 0);
            mc_input_set_rate(in, i ? 4 : 2);
            if (!i) mc_input_set_marks(in, -1, 4000000);
            double e = until_end(in, 6);
            printf("ended after %.2f s, wanted %.2f s\n", e, want[i]);
            check(e > want[i] - 0.1 && e < want[i] + 0.35 && !atomic_load(&sound), i ? "4x: ends in time, silent" : "2x: ends at Mark Out, silent");
            mc_input_close(in);
        }
        mc_input *in = open_file(file, 0);
        mc_input_set_rate(in, 2);
        mc_input_queue_next(in, argv[3]);
        mc_sleep_us(1500000);
        atomic_store(&max_gap_us, 0);
        mc_sleep_us(2200000);
        mc_input_get_position(in, &pos, &dur, &fin);
        printf("the next file: %.2f s long, longest stand at the change %.0f ms\n", dur / 1e6, atomic_load(&max_gap_us) / 1e3);
        check(!fin && dur < 5500000 && atomic_load(&max_gap_us) < 250000, "2x: the next file follows at once");
        mc_input_close(in);
        in = open_file(file, 0);                   // closed while seconds of silent sound wait
        mc_input_set_rate(in, 0.05); mc_sleep_us(800000);
        int64_t t0 = mc_now_us();
        mc_input_close(in);
        printf("closed in %.2f s\n", (mc_now_us() - t0) / 1e6);
        check(mc_now_us() - t0 < 500000, "0.05x: closes at once");
    } else if (!strcmp(what, "refused")) {         // argv[3] pictures; NOVT=1: opened for the video hardware, which refuses
        mc_input *in = open_file(file, 0);
        double e = until_end(in, 14);
        int n = atomic_load(&frames), d = atomic_load(&drops), want = atoi(argv[3]), late = argc > 4;     // late: so big that frame threads decode it; they hand the pictures before the still out too late
        printf("%d pictures, %d left out, went back %.3f s, decoded by %s, ended after %.2f s\n", n, d, atomic_load(&back_us) / 1e6,
               mc_input_video_decode_mode(in) == 1 ? "the hardware" : "software", e);
        check(mc_input_video_decode_mode(in) == (getenv("NOVT") ? 2 : 1), "decoded where this run says");
        check(n + d == want && (late || !d) && !atomic_load(&back_us) && e > 0, late ? "none lost at the change of decoder, none twice" : "every picture shown once, in order");
        mc_input_close(in);
    } else if (!strcmp(what, "shape")) {           // shape file expected.gray w h upright
        int w = atoi(argv[4]), h = atoi(argv[5]), up = atoi(argv[6]);
        mc_input *in = open_file(file, up);
        for (int i = 0; i < 400 && !atomic_load(&frames); i++) mc_sleep_us(5000);
        mc_input_close(in);
        printf("picture %dx%d, wanted %dx%d\n", width, height, w, h);
        check(width == w && height == h, "size");
        if (up && luma_ok && width == w && height == h) {
            uint8_t *want = malloc((size_t)w * h);
            FILE *f = fopen(argv[3], "rb");
            int got = f && fread(want, 1, (size_t)w * h, f) == (size_t)w * h;
            double d = 0;
            for (int i = 0; got && i < w * h; i++) d += abs(want[i] - luma[i]);
            if (f) fclose(f);
            printf("mean difference from ffmpeg's own upright picture: %.2f\n", got ? d / (w * h) : -1.0);
            check(got && d / (w * h) < 8, "the same way up as ffmpeg shows it");
        } else if (up) check(0, "the picture could be read");
    } else return 2;
    return failures ? 1 : 0;
}
