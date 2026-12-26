#include "mc_core.h"

#include <math.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

struct mc_audio_ring {
    int capacity;
    float *samples;
    _Atomic uint64_t read_frame;
    _Atomic uint64_t write_frame;
    _Atomic uint64_t short_reads;
    _Atomic uint64_t short_frames;
    _Atomic uint64_t priming_silence_frames;
};

mc_audio_ring *mc_audio_ring_create(int capacity_frames) {
    if (capacity_frames < 2) return NULL;
    mc_audio_ring *ring = calloc(1, sizeof(*ring));
    if (!ring) return NULL;
    ring->samples = calloc((size_t)capacity_frames * 2, sizeof(float));
    if (!ring->samples) { free(ring); return NULL; }
    ring->capacity = capacity_frames;
    atomic_init(&ring->read_frame, 0);
    atomic_init(&ring->write_frame, 0);
    atomic_init(&ring->short_reads, 0);
    atomic_init(&ring->short_frames, 0);
    atomic_init(&ring->priming_silence_frames, 0);
    if (!atomic_is_lock_free(&ring->read_frame) || !atomic_is_lock_free(&ring->write_frame)) {
        free(ring->samples);
        free(ring);
        return NULL;
    }
    return ring;
}

void mc_audio_ring_destroy(mc_audio_ring *ring) {
    if (!ring) return;
    free(ring->samples);
    free(ring);
}

int mc_audio_ring_available(const mc_audio_ring *ring) {
    if (!ring) return 0;
    uint64_t read = atomic_load_explicit(&ring->read_frame, memory_order_acquire);
    uint64_t write = atomic_load_explicit(&ring->write_frame, memory_order_acquire);
    uint64_t queued = write - read;
    return queued > (uint64_t)ring->capacity ? ring->capacity : (int)queued;
}

int mc_audio_ring_write(mc_audio_ring *ring, const float *src, int frames) {
    if (!ring || !src || frames <= 0) return 0;
    uint64_t write = atomic_load_explicit(&ring->write_frame, memory_order_relaxed);
    uint64_t read = atomic_load_explicit(&ring->read_frame, memory_order_acquire);
    uint64_t queued = write - read;
    if (queued > (uint64_t)ring->capacity) return 0;
    int free_frames = ring->capacity - (int)queued;
    int count = frames < free_frames ? frames : free_frames;
    for (int i = 0; i < count; i++) {
        int slot = (int)((write + (uint64_t)i) % (uint64_t)ring->capacity);
        ring->samples[slot * 2] = src[i * 2];
        ring->samples[slot * 2 + 1] = src[i * 2 + 1];
    }
    atomic_store_explicit(&ring->write_frame, write + (uint64_t)count, memory_order_release);
    return count;
}

int mc_audio_ring_read(mc_audio_ring *ring, float *dst, int frames) {
    if (!ring || !dst || frames <= 0) return 0;
    uint64_t read = atomic_load_explicit(&ring->read_frame, memory_order_relaxed);
    uint64_t write = atomic_load_explicit(&ring->write_frame, memory_order_acquire);
    uint64_t queued = write - read;
    int count = queued < (uint64_t)frames ? (int)queued : frames;
    if (count < frames) {
        atomic_fetch_add_explicit(&ring->short_reads, 1, memory_order_relaxed);
        atomic_fetch_add_explicit(&ring->short_frames, (uint64_t)(frames - count), memory_order_relaxed);
    }
    for (int i = 0; i < count; i++) {
        int slot = (int)((read + (uint64_t)i) % (uint64_t)ring->capacity);
        dst[i * 2] = ring->samples[slot * 2];
        dst[i * 2 + 1] = ring->samples[slot * 2 + 1];
    }
    atomic_store_explicit(&ring->read_frame, read + (uint64_t)count, memory_order_release);
    return count;
}

uint64_t mc_audio_ring_short_reads(const mc_audio_ring *ring) {
    return ring ? atomic_load_explicit(&ring->short_reads, memory_order_relaxed) : 0;
}

uint64_t mc_audio_ring_short_frames(const mc_audio_ring *ring) {
    return ring ? atomic_load_explicit(&ring->short_frames, memory_order_relaxed) : 0;
}

uint64_t mc_audio_ring_priming_silence_frames(const mc_audio_ring *ring) {
    return ring ? atomic_load_explicit(&ring->priming_silence_frames, memory_order_relaxed) : 0;
}

void mc_audio_ring_note_priming_silence(mc_audio_ring *ring, uint64_t frames) {
    if (ring && frames) atomic_fetch_add_explicit(&ring->priming_silence_frames, frames, memory_order_relaxed);
}

void mc_audio_ring_reset_diagnostics(mc_audio_ring *ring) {
    if (!ring) return;
    atomic_store_explicit(&ring->short_reads, 0, memory_order_relaxed);
    atomic_store_explicit(&ring->short_frames, 0, memory_order_relaxed);
    atomic_store_explicit(&ring->priming_silence_frames, 0, memory_order_relaxed);
}

int mc_audio_ring_skip(mc_audio_ring *ring, int frames) {
    if (!ring || frames <= 0) return 0;
    uint64_t read = atomic_load_explicit(&ring->read_frame, memory_order_relaxed);
    uint64_t write = atomic_load_explicit(&ring->write_frame, memory_order_acquire);
    uint64_t queued = write - read;
    int count = queued < (uint64_t)frames ? (int)queued : frames;
    atomic_store_explicit(&ring->read_frame, read + (uint64_t)count, memory_order_release);
    return count;
}

void mc_audio_ring_clear(mc_audio_ring *ring) {
    if (!ring) return;
    uint64_t write = atomic_load_explicit(&ring->write_frame, memory_order_acquire);
    atomic_store_explicit(&ring->read_frame, write, memory_order_release);
}

/* ------------------------------------------------------------------ */
/* Adaptive-rate reader for live sources (clock-drift compensation)    */
/* ------------------------------------------------------------------ */

/* A live source (capture card, NDI, SRT, DeckLink, audio device) runs on its own clock, so
   relative to the 48 kHz mixer it delivers e.g. 48 048 or 47 952 frames per second. Reading
   exactly `frames` per tick makes the queue grow or drain without bound. Instead we read at
   ratio = 1 + dev (input frames per output frame) through a windowed sinc (before 3.0.5: 4-point Catmull-Rom) and
   steer dev with a slow PI controller on the smoothed fill level. All constants assume 48 kHz. */

#define DRIFT_RATE       48000.0
#define DRIFT_FILL_TAU   1.0      /* s: EMA on fill level; hides bursty producers (NDI/DeckLink per frame) */
#define DRIFT_KP         0.2      /* ratio deviation per second of fill error */
#define DRIFT_KI         0.01     /* per s^2: ωn = 0.1 rad/s, ζ = 1 → ~10 s settling, inaudible */
#define DRIFT_MAX_DEV    0.005    /* ±0.5 %: ≈ ±8.6 cents worst case, covers any sane clock */
#define DRIFT_SLEW       0.001    /* max ratio change per second → no audible pitch steps */
#define DRIFT_FADE       64       /* frames of fade-in/out around underruns and resets */

/* The one line to put the 4 points back for live inputs (SRT, NDI, capture): 0. */
#ifndef DRIFT_LIVE_SINC
#define DRIFT_LIVE_SINC 1
#endif

/* Audio devices (mc_audio_ring_read_drift) and live inputs (mc_audio_drift_read): windowed sinc, 32 taps, 512 phases with a straight line between two. The 4 points above lose
   0.5 dB at 10 kHz and 5 dB at 18 kHz half way between two samples, coming and going with the drift. */
#define SINC_TAPS   32
#define SINC_PHASES 512
#define SINC_BEFORE (SINC_TAPS / 2 - 1)   /* frames before x[0] */
#define SINC_AFTER  (SINC_TAPS / 2)       /* and after it */
#define SINC_WORK   512                   /* frames made at a time */
typedef float sinc_v __attribute__((ext_vector_type(8)));
static _Alignas(32) float sinc_table[SINC_PHASES + 1][SINC_TAPS];
static pthread_once_t sinc_once = PTHREAD_ONCE_INIT;
static double sinc_i0(double x) { double t = 1, sum = 1; for (int k = 1; k < 40; k++) { t *= (x / 2 / k) * (x / 2 / k); sum += t; } return sum; }
static void sinc_make(void) {
    for (int p = 0; p <= SINC_PHASES; p++) {
        double sum = 0, c[SINC_TAPS];
        for (int k = 0; k < SINC_TAPS; k++) {
            double x = k - (SINC_TAPS / 2 - 1) - (double)p / SINC_PHASES, u = x / (SINC_TAPS / 2);
            double w = fabs(u) < 1 ? sinc_i0(9.0 * sqrt(1 - u * u)) / sinc_i0(9.0) : 0;
            c[k] = fabs(x) < 1e-9 ? 1 : p % SINC_PHASES == 0 ? 0 : sin(M_PI * x) / (M_PI * x) * w;    /* on a sample: that one, bit for bit */
            sum += c[k];
        }
        for (int k = 0; k < SINC_TAPS; k++) sinc_table[p][k] = (float)(c[k] / sum);
    }
}

struct mc_audio_drift {
    double frac;          /* fractional read position after ring frame 0, [0, 1) */
    double ratio;         /* current input frames per output frame */
    double integ;         /* integral term (learned clock offset), survives re-primes */
    double avg_fill;      /* EMA of queued frames after each read */
    int avg_valid;
    int prev_valid;
    int fade_in;          /* frames of fade-in still to apply */
    int steered;          /* the next read: the caller knows the rate (time stamps), not the fill level */
    double steer;
    float prev[2];        /* frame just before the ring read index (x[-1]) */
    float past[2][SINC_BEFORE];                    /* the sinc: the frames before the read index */
    float work[2][SINC_BEFORE + SINC_WORK + SINC_WORK / 64 + SINC_AFTER + 8];
};

mc_audio_drift *mc_audio_drift_create(void) {
    mc_audio_drift *d = NULL;
    pthread_once(&sinc_once, sinc_make);
    if (posix_memalign((void **)&d, 32, sizeof(*d)) != 0) return NULL;
    memset(d, 0, sizeof(*d));
    mc_audio_drift_reset(d, 0);
    return d;
}

void mc_audio_drift_destroy(mc_audio_drift *d) { free(d); }

void mc_audio_drift_reset(mc_audio_drift *d, int keep_rate) {
    if (!d) return;
    d->frac = 0;
    d->avg_fill = 0;
    d->avg_valid = 0;
    d->prev_valid = 0;
    d->fade_in = DRIFT_FADE;
    if (!keep_rate) d->integ = 0;
    /* Restart from the learned clock offset so a re-prime doesn't re-converge from scratch. */
    d->ratio = 1.0 + d->integ;
}

void mc_audio_drift_steer(mc_audio_drift *d, double dev) { if (d) { d->steer = dev; d->steered = 1; } }

double mc_audio_drift_ratio(const mc_audio_drift *d) { return d ? d->ratio : 1.0; }

static inline double drift_clamp(double v, double lim) { return v > lim ? lim : (v < -lim ? -lim : v); }

static int drift_finish(mc_audio_drift *d, float *out, int frames, int produced, int left, int target);

/* One frame at `frac` after l[SINC_BEFORE], r[SINC_BEFORE]. */
static inline void sinc_at(const float *left, const float *right, double frac, float *out) {
    double place = frac * SINC_PHASES;
    int p = (int)place;
    if (p >= SINC_PHASES) p = SINC_PHASES - 1;
    const float f = (float)(place - p);
    const float *a = sinc_table[p], *b = sinc_table[p + 1];
    sinc_v l = 0, r = 0;
    for (int k = 0; k < SINC_TAPS; k += 8) {
        sinc_v ca, cb, x, y;
        memcpy(&ca, a + k, sizeof ca); memcpy(&cb, b + k, sizeof cb);
        memcpy(&x, left + k, sizeof x); memcpy(&y, right + k, sizeof y);
        const sinc_v c = ca + (cb - ca) * f;
        l += c * x; r += c * y;
    }
    const __typeof__(l.lo) l4 = l.lo + l.hi, r4 = r.lo + r.hi;
    out[0] = l4.x + l4.y + l4.z + l4.w;
    out[1] = r4.x + r4.y + r4.z + r4.w;
}

/* Through the sinc: the place in the sound is that of the 4 points, it only looks SINC_AFTER frames ahead instead of 2. */
static int drift_read_sinc(mc_audio_drift *d, const float *ring, int capacity, int read_index, int available,
                           int target, float *out, int frames, int *consumed) {
    const double ratio = d->ratio;
    double frac = d->frac;
    int base = 0, i0 = read_index, produced = 0;
    if (!d->prev_valid && available > 0) {
        for (int c = 0; c < 2; c++) for (int k = 0; k < SINC_BEFORE; k++) d->past[c][k] = ring[i0 * 2 + c];
        d->prev_valid = 1;
    }
    while (produced < frames) {
        const int m = frames - produced < SINC_WORK ? frames - produced : SINC_WORK;
        int have = (int)(frac + m * ratio) + SINC_AFTER + 2;
        if (have > available - base) have = available - base;
        if (have <= SINC_AFTER) break;
        float *l = d->work[0], *r = d->work[1];
        memcpy(l, d->past[0], sizeof d->past[0]); memcpy(r, d->past[1], sizeof d->past[1]);
        for (int k = 0, i = i0; k < have; k++) {
            l[SINC_BEFORE + k] = ring[i * 2]; r[SINC_BEFORE + k] = ring[i * 2 + 1];
            if (++i >= capacity) i = 0;
        }
        int j = 0;
        for (int k = 0; k < m && j + SINC_AFTER < have; k++) {
            sinc_at(l + j, r + j, frac, out + produced * 2);
            produced++;
            frac += ratio;
            while (frac >= 1.0) { frac -= 1.0; j++; }
        }
        memcpy(d->past[0], l + j, sizeof d->past[0]); memcpy(d->past[1], r + j, sizeof d->past[1]);
        base += j;
        i0 = (i0 + j) % capacity;
    }
    d->frac = frac;
    if (consumed) *consumed = base;
    return drift_finish(d, out, frames, produced, available - base, target);
}

static int drift_read_4(mc_audio_drift *d, const float *ring, int capacity, int read_index, int available,
                        int target, float *out, int frames, int *consumed);

int mc_audio_drift_read(mc_audio_drift *d, const float *ring, int capacity, int read_index, int available,
                        int target, float *out, int frames, int *consumed) {
    if (consumed) *consumed = 0;
    if (!d || !ring || !out || capacity <= 0 || frames <= 0) return 0;
    if (available > capacity) available = capacity;
    if (read_index < 0 || read_index >= capacity) read_index = 0;
    return DRIFT_LIVE_SINC ? drift_read_sinc(d, ring, capacity, read_index, available, target, out, frames, consumed)
                           : drift_read_4(d, ring, capacity, read_index, available, target, out, frames, consumed);
}

/* The 4 points (up to 3.0.4). */
static int drift_read_4(mc_audio_drift *d, const float *ring, int capacity, int read_index, int available,
                        int target, float *out, int frames, int *consumed) {
    const double ratio = d->ratio;
    double frac = d->frac;
    int base = 0;                         /* ring frames consumed so far */
    int i0 = read_index;                  /* ring slot of x[0] */
    float pl = d->prev[0], pr = d->prev[1];
    int produced = 0;
    for (; produced < frames; produced++) {
        if (base + 3 > available) break;  /* need x[0], x[1], x[2] */
        int i1 = i0 + 1; if (i1 >= capacity) i1 -= capacity;
        int i2 = i1 + 1; if (i2 >= capacity) i2 -= capacity;
        const float *a = ring + i0 * 2, *b = ring + i1 * 2, *c = ring + i2 * 2;
        if (!d->prev_valid) { pl = a[0]; pr = a[1]; d->prev_valid = 1; }
        float t = (float)frac;
        /* Catmull-Rom; exact pass-through when frac == 0. */
        float c1 = 0.5f * (b[0] - pl);
        float c2 = pl - 2.5f * a[0] + 2.0f * b[0] - 0.5f * c[0];
        float c3 = 0.5f * (c[0] - pl) + 1.5f * (a[0] - b[0]);
        out[produced * 2] = ((c3 * t + c2) * t + c1) * t + a[0];
        c1 = 0.5f * (b[1] - pr);
        c2 = pr - 2.5f * a[1] + 2.0f * b[1] - 0.5f * c[1];
        c3 = 0.5f * (c[1] - pr) + 1.5f * (a[1] - b[1]);
        out[produced * 2 + 1] = ((c3 * t + c2) * t + c1) * t + a[1];
        frac += ratio;
        while (frac >= 1.0) {
            pl = ring[i0 * 2]; pr = ring[i0 * 2 + 1];
            frac -= 1.0;
            base++;
            if (++i0 >= capacity) i0 = 0;
        }
    }
    d->frac = frac;
    d->prev[0] = pl; d->prev[1] = pr;
    if (consumed) *consumed = base;
    return drift_finish(d, out, frames, produced, available - base, target);
}

/* Fades, and the rate of the next read; `left` = frames still queued. */
static int drift_finish(mc_audio_drift *d, float *out, int frames, int produced, int left, int target) {
    const int steered = d->steered;
    d->steered = 0;
    /* Short fades instead of hard steps where the stream starts or breaks. */
    if (d->fade_in > 0 && produced > 0) {
        int done = DRIFT_FADE - d->fade_in;
        int n = d->fade_in < produced ? d->fade_in : produced;
        for (int i = 0; i < n; i++) {
            float g = (float)(done + i + 1) / (float)DRIFT_FADE;
            out[i * 2] *= g; out[i * 2 + 1] *= g;
        }
        d->fade_in -= n;
    }
    if (produced < frames) {
        int n = produced < DRIFT_FADE ? produced : DRIFT_FADE;
        for (int i = 0; i < n; i++) {
            float g = (float)(n - i - 1) / (float)n;
            float *p = out + (produced - n + i) * 2;
            p[0] *= g; p[1] *= g;
        }
        for (int i = produced; i < frames; i++) { out[i * 2] = 0; out[i * 2 + 1] = 0; }
        /* Caller re-primes; the next stream fades in from a fresh phase. */
        d->fade_in = DRIFT_FADE;
        d->prev_valid = 0;
        d->frac = 0;
        d->avg_valid = 0;
        return produced;
    }

    /* PI control on the fill level after this read. */
    double dt = (double)frames / DRIFT_RATE;
    if (steered) {
        d->avg_valid = 0;
        d->ratio += drift_clamp(1.0 + drift_clamp(d->steer, DRIFT_MAX_DEV) - d->ratio, DRIFT_SLEW * dt);
        return produced;
    }
    double fill = (double)left;
    if (!d->avg_valid) { d->avg_fill = fill; d->avg_valid = 1; }
    else {
        double k = dt / DRIFT_FILL_TAU;
        d->avg_fill += (fill - d->avg_fill) * (k < 1 ? k : 1);
    }
    double err = (d->avg_fill - (double)target) / DRIFT_RATE;          /* seconds of excess audio */
    d->integ = drift_clamp(d->integ + DRIFT_KI * err * dt, DRIFT_MAX_DEV); /* anti-windup */
    double want = 1.0 + drift_clamp(DRIFT_KP * err + d->integ, DRIFT_MAX_DEV);
    d->ratio += drift_clamp(want - d->ratio, DRIFT_SLEW * dt);
    return produced;
}

/* Consumer side of the lock-free ring read through the drift reader: an audio device plays on its
   own crystal clock, so a plain read slowly drains or overfills the cushion over a long show. */
int mc_audio_ring_read_drift(mc_audio_ring *ring, mc_audio_drift *d, int target, float *dst, int frames) {
    if (!ring || !d || !dst || frames <= 0) return 0;
    uint64_t read = atomic_load_explicit(&ring->read_frame, memory_order_relaxed);
    uint64_t write = atomic_load_explicit(&ring->write_frame, memory_order_acquire);
    uint64_t queued = write - read;
    int avail = queued > (uint64_t)ring->capacity ? ring->capacity : (int)queued;
    int consumed = 0;
    int got = drift_read_sinc(d, ring->samples, ring->capacity, (int)(read % (uint64_t)ring->capacity),
                                  avail, target, dst, frames, &consumed);
    if (got < frames) {
        atomic_fetch_add_explicit(&ring->short_reads, 1, memory_order_relaxed);
        atomic_fetch_add_explicit(&ring->short_frames, (uint64_t)(frames - got), memory_order_relaxed);
    }
    if (consumed > avail) consumed = avail;
    atomic_store_explicit(&ring->read_frame, read + (uint64_t)consumed, memory_order_release);
    return got;
}
