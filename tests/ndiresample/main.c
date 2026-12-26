/* Includes the source to reach its static function; nothing of the NDI library is loaded. */
#include "../../Sources/Core/mc_ndi.c"
#include <math.h>

static float g_last, g_step; static long g_out; static int g_have, g_bad;
static void on_audio(void *u, const float *s, int n) {
    (void)u;
    for (int i = 0; i < n; i++) {
        float v = s[i * 2];
        if (g_have && fabsf(v - g_last) > g_step) g_step = fabsf(v - g_last);
        if (fabsf(v + s[i * 2 + 1]) > 1e-4f) g_bad++;          /* right = -left */
        g_last = v; g_have = 1;
    }
    g_out += n;
}

static int run(int rate, int block) {
    struct mc_ndi_recv *r = calloc(1, sizeof *r);
    r->cb.on_audio = (__typeof__(r->cb.on_audio))on_audio;
    g_have = 0; g_step = 0; g_out = 0; g_bad = 0;
    float *buf = malloc(sizeof(float) * block * 2);
    long t = 0, blocks = (long)rate * 10 / block;
    for (long b = 0; b < blocks; b++) {
        for (int i = 0; i < block; i++, t++) { buf[i] = sinf((float)fmod(2 * M_PI * 997.0 * t / rate, 2 * M_PI)); buf[block + i] = -buf[i]; }
        NDIlib_audio_frame_v3_t a; memset(&a, 0, sizeof a);
        a.sample_rate = rate; a.no_channels = 2; a.no_samples = block; a.FourCC = NDIlib_FourCC_audio_type_FLTP;
        a.p_data = (uint8_t *)buf; a.channel_stride_in_bytes = block * (int)sizeof(float);
        deliver_ndi_audio(r, &a);
    }
    double want = (double)blocks * block * 48000 / rate, slope = 2 * M_PI * 997.0 / 48000;
    int ok = fabs(g_out - want) <= 2 && g_step <= slope * 1.02 && !g_bad;
    printf("%s %d Hz, blocks of %d: %ld samples (want %.0f), largest step %.5f (sine: %.5f)\n", ok ? "ok  " : "FAIL", rate, block, g_out, want, g_step, slope);
    free(buf); free(r->abuf); free(r);
    return !ok;
}

int main(void) {
    int f = run(44100, 1024) + run(44100, 441) + run(44100, 735) + run(96000, 1601) + run(32000, 533) + run(48000, 800);
    printf(f ? "ndiresample: %d FAILED\n" : "ndiresample: all passed\n", f);
    return f != 0;
}
