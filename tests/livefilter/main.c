#include "../../Sources/Core/mc_audio_ring.c"
#include <stdio.h>
#include <time.h>

typedef int (*reader)(mc_audio_drift *, const float *, int, int, int, int, float *, int, int *);
enum { CAP = 96000, TARGET = 5760, RUNG = 480 };
static float ring[CAP * 2];
static int failures;
static void check(int ok, const char *what) { printf("%s %s\n", ok ? "ok  " : "FAIL", what); if (!ok) failures++; }
static int by(const void *a, const void *b) { double x = *(const double *)a, y = *(const double *)b; return x < y ? -1 : x > y; }
static double now_us(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000.0; }

typedef struct { double low, high, noise, most; int shorts; } result;
/* A tone from a source `ppm` off, `to` ppm from half the time on, through the reader; blocks of 800/801 frames as at 59.94. */
static result tone(reader rd, double hz, double ppm, double to, double seconds) {
    mc_audio_drift *d = mc_audio_drift_create();
    result o = { 99, -99, 0, 0, 0 };
    double w = 2 * M_PI * hz / 48000, phase = 0, made = 0, last = 0, before = 0, power = 0, noise = 0, owed = 0;
    int read = 0, count = 0, n480 = 0, started = 0; long total = 0, k = 0;
    static float out[2000];
    for (double t = 0; t < seconds; ) {
        owed += 800.8; int n = (int)owed; owed -= n; t += n / 48000.0;
        double p = t < seconds / 2 ? ppm : to;
        made += n * (1 + p / 1e6);
        if (!started) { made += TARGET; started = 1; }
        for (; made >= 512; made -= 512)
            for (int i = 0; i < 512; i++) {      /* the source samples the same tone by its own clock */
                int at = (read + count) % CAP;
                ring[at * 2] = ring[at * 2 + 1] = (float)(0.5 * sin(phase)); phase = fmod(phase + w, 2 * M_PI); count++;
            }
        int used = 0, got = rd(d, ring, CAP, read, count, TARGET, out, n, &used);
        read = (read + used) % CAP; count -= used;
        if (got < n) o.shorts++;
        double dev = fabs(d->ratio - 1) * 1e6; if (t > 60 && dev > o.most) o.most = dev;
        for (int i = 0; i < got; i++, k++) {
            double v = out[i * 2], r = v - 2 * cos(w * d->ratio) * last + before;
            before = last; last = v;
            if (t < (ppm == to ? 60 : 20)) continue;     /* settled */
            noise += r * r; total++; power += v * v;
            if (++n480 == RUNG) { double l = 10 * log10(power / RUNG / 0.125); if (l < o.low) o.low = l; if (l > o.high) o.high = l; power = 0; n480 = 0; }
        }
    }
    o.noise = 10 * log10(noise / total / 0.125 + 1e-20);
    mc_audio_drift_destroy(d);
    return o;
}

int main(void) {
    char s[300];
    const double hz[] = { 1000, 5000, 10000, 15000, 18000 }, ppm[][2] = { {0, 0}, {7, 7}, {30, 30}, {-30, -30}, {100, 100}, {-100, -100}, {0, 4800}, {0, -4800} };
    for (int f = 0; f < 5; f++) for (int p = 0; p < 8; p++) {
        result a = tone(drift_read_sinc, hz[f], ppm[p][0], ppm[p][1], 240), b = tone(drift_read_4, hz[f], ppm[p][0], ppm[p][1], 240);
        snprintf(s, sizeof s, "%5.0f Hz, %+.0f%s ppm (rate at most %.0f off): level %+.3f...%+.3f dB, noise %.0f dB | 4 points %+.2f...%+.2f dB, %.0f dB",
                 hz[f], ppm[p][0], ppm[p][1] != ppm[p][0] ? (ppm[p][1] > 0 ? " then +4800" : " then -4800") : "", a.most, a.low, a.high, a.noise, b.low, b.high, b.noise);
        check(a.shorts == 0 && a.low > -0.05 && a.high < 0.05 && a.noise < -60 && (ppm[p][0] != ppm[p][1] ? a.most > 4500 : 1), s);
    }

    /* 1:1 and in step: bit for bit; the place in the sound is that of the 4 points at every fraction */
    mc_audio_drift *d = mc_audio_drift_create(), *e = mc_audio_drift_create();
    static float out[1600], old[1600], blk[1600];
    unsigned rng = 1;
    for (int i = 0; i < CAP; i++) { rng = rng * 1103515245u + 12345u; ring[i * 2] = ((int)(rng >> 8) - 8388608) / 8388608.0f; ring[i * 2 + 1] = -ring[i * 2] * 0.3f; }
    int same = 1, used = 0;
    for (int at = CAP - 5000, k = 0; k < 20; k++) {       /* over the end of the ring too */
        d->ratio = 1; d->fade_in = 0;
        drift_read_sinc(d, ring, CAP, at, 4000, 4000 - 800, out, 800, &used);
        for (int i = 0; i < 1600; i++) if (out[i] != ring[(at * 2 + i) % (CAP * 2)]) same = 0;
        if (used != 800) same = 0;
        at = (at + used) % CAP;
    }
    check(same, "1:1 and in step: noise comes out bit for bit, also over the end of the ring");
    for (int i = 0; i < CAP; i++) ring[i * 2] = ring[i * 2 + 1] = (float)(0.5 * sin(2 * M_PI * 250 * i / 48000));
    double worst = 0;
    mc_audio_drift_reset(d, 0); mc_audio_drift_reset(e, 0);
    for (int a = 0, b = 0, k = 0; k < 100; k++) {
        int ua, ub; d->ratio = e->ratio = 1.0037;
        drift_read_sinc(d, ring, CAP, a, 9000, 0, out, 800, &ua); drift_read_4(e, ring, CAP, b, 9000, 0, old, 800, &ub);
        if (k) for (int i = 0; i < 1600; i++) worst = fmax(worst, fabs(out[i] - old[i]));
        a = (a + ua) % CAP; b = (b + ub) % CAP; if (a != b) worst = 9;
    }
    snprintf(s, sizeof s, "same place in the sound as the 4 points: largest difference %.6f (one sample later would be 0.0164)", worst);
    check(worst < 0.0003, s);

    /* any amount queued, any block: never more taken than there is, short exactly when the frames ahead are missing */
    int ok = 1;
    for (int k = 0; k < 200000; k++) {
        rng = rng * 1103515245u + 12345u; int n = 1 + (rng >> 8) % 800, av = (rng >> 18) % 1700;
        if (k % 50 == 0) mc_audio_drift_reset(d, 0);
        d->ratio = 1 + ((int)(rng >> 12) % 1000 - 500) / 1e5;
        double r = d->ratio, f = d->frac; blk[0] = 0;
        int got = drift_read_sinc(d, ring, CAP, (int)(rng % CAP), av, 0, blk, n, &used);
        int fits = av <= SINC_AFTER ? 0 : (int)ceil((av - SINC_AFTER - f) / r); if (fits > n) fits = n;
        if (used < 0 || used > av || abs(got - fits) > 1 || (got < n && got > fits + 1)) ok = 0;
    }
    check(ok, "any amount queued and any block size: takes no more than there is, gives all it can");

    /* cost */
    double us[2], top[2] = { 0, 0 }, mid[2]; static double all[3000];
    reader rd[2] = { drift_read_sinc, drift_read_4 };
    for (int f = 0; f < 2; f++) {
        double sum = 0;
        for (int k = 0; k < 3000; k++) {
            double t = now_us();
            for (int i = 0; i < 64; i++) { d->ratio = 1.0001; rd[f](d, ring, CAP, (k * 97 + i * 1000) % CAP, 8000, 7200, out, 800, &used); }
            t = now_us() - t; sum += t; all[k] = t / 64; if (k > 20 && t / 64 > top[f]) top[f] = t / 64;
        }
        us[f] = sum / 3000; qsort(all, 3000, sizeof(double), by); mid[f] = all[1500];
    }
    snprintf(s, sizeof s, "one block of 800 frames (16683 us): 16 stereo inputs %.0f us (4 points %.0f), 64 channel pairs %.0f us (%.0f); one input, held under its ring's lock: median %.1f us (%.1f), worst %.1f (%.1f)",
             us[0] / 4, us[1] / 4, us[0], us[1], mid[0], mid[1], top[0], top[1]);
    check(us[0] / 4 < 834, s);
    printf(failures ? "livefilter: %d check(s) failed\n" : "livefilter: all checks passed\n", failures);
    return failures != 0;
}
