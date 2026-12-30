// OMT sender test; run.sh builds it with mc_omt.c and the fake libomt.
#include "mc_core.h"
#include "mc_util.h"
#include "fake_libomt.h"
#include <CoreVideo/CoreVideo.h>
#include <dlfcn.h>
#include <stdio.h>

static int fails = 0;
static void check(int ok, const char *what) { printf("%s %s\n", ok ? "PASS" : "FAIL", what); if (!ok) fails++; }

static CVPixelBufferRef picture(int w, int h) {
    CVPixelBufferRef pb = NULL;
    CVPixelBufferCreate(NULL, (size_t)w, (size_t)h, kCVPixelFormatType_32BGRA, NULL, &pb);
    return pb;
}

static int64_t tick;
int main(int argc, char **argv) {
    setvbuf(stdout, NULL, _IONBF, 0);
    if (argc < 2) return 2;
    check(mc_omt_send_available(), "library loads");
    void *h = dlopen(argv[1], RTLD_LAZY | RTLD_NOLOAD);
    check(h != NULL, "the fake library is the one loaded (not an installed libomt)");
    if (!h) return 1;
    fake_state *(*state)(void) = (fake_state *(*)(void))dlsym(h, "fake_omt_state");
    fake_state *f = state();

    static float sound[800 * 2];
    for (int i = 0; i < 800; i++) { sound[i * 2] = 0.25f; sound[i * 2 + 1] = -0.5f; }
    CVPixelBufferRef pb = picture(1280, 720);
    mc_omt_send_stats st;

    // no receiver: nothing is compressed or queued
    mc_omt_send *s = mc_omt_send_open("HongMix Test", 50, 60000, 1001, 0);
    check(s != NULL, "sender opens");
    if (!s) return 1;
    for (int i = 0; i < 10; i++) { mc_omt_send_pixelbuffer(s, pb, tick++); mc_omt_send_audio(s, sound, 800); mc_sleep_us(16000); }
    mc_sleep_us(200000);
    check(f->pictures == 0 && f->samples == 0, "no receiver: nothing sent");

    // a receiver (two connections: video + audio)
    f->connections = 2;
    mc_sleep_us(300000);
    check(mc_omt_send_connections(s) == 1, "two connections count as one receiver");
    for (int i = 0; i < 30; i++) { mc_omt_send_pixelbuffer(s, pb, tick++); mc_omt_send_audio(s, sound, 800); mc_sleep_us(16000); }
    mc_sleep_us(300000);
    mc_omt_send_get_stats(s, &st);
    printf("     pictures %d, samples %lld in %d frames, dropped %lld\n", (int)f->pictures, (long long)f->samples, (int)f->blocks, (long long)st.dropped);
    check(f->pictures >= 25 && f->pictures + st.dropped == 30, "every picture is sent or counted as dropped");
    check(f->width == 1280 && f->height == 720 && f->stride >= 1280 * 4, "picture size");
    check(f->fps_n == 60000 && f->fps_d == 1001 && f->flags == 0 && f->quality == 50, "rate, no alpha flag, quality");
    check(f->samples == 30 * 800 && f->bad_sound == 0, "sound: every sample, 48 kHz planar L / R");
    check(st.receivers == 1 && st.tally_program == 1 && st.tally_preview == 0, "receiver count and tally");

    // one slow picture now and then (4K): the next ones wait their turn
    long long had = f->pictures, before = st.dropped;
    for (int i = 0; i < 90; i++) { f->video_ms = i % 30 == 10 ? 45 : 0; mc_omt_send_pixelbuffer(s, pb, tick++); mc_sleep_us(16000); }
    f->video_ms = 0;
    mc_sleep_us(300000);
    mc_omt_send_get_stats(s, &st);
    printf("     pictures %lld, dropped %lld\n", (long long)f->pictures - had, (long long)st.dropped - before);
    check(f->pictures - had == 90 && st.dropped == before, "one slow compression loses no picture");

    // lost on the network: the number stays when the receiver leaves
    f->net_dropped = 7; mc_sleep_us(1300000); f->net_dropped = 0; mc_sleep_us(1300000); f->net_dropped = 2; mc_sleep_us(1300000);
    mc_omt_send_get_stats(s, &st);
    check(st.net_dropped == 9, "pictures lost on the network are a sum over all receivers");

    // a slow library (200 ms a picture): the caller never waits, pictures are dropped, sound goes on
    f->video_ms = 200;
    long long samples = f->samples, dropped = st.dropped;
    int64_t worst = 0;
    for (int i = 0; i < 120; i++) {
        int64_t t = mc_now_us();
        mc_omt_send_pixelbuffer(s, pb, tick++);
        mc_omt_send_audio(s, sound, 800);
        mc_omt_send_connections(s);
        mc_omt_send_get_stats(s, &st);
        int64_t d = mc_now_us() - t;
        if (d > worst) worst = d;
        mc_sleep_us(16000);
    }
    mc_omt_send_get_stats(s, &st);
    printf("     worst call %lld us, dropped %lld\n", (long long)worst, (long long)(st.dropped - dropped));
    check(worst < 20000, "slow library: the caller is not blocked");
    check(st.dropped - dropped > 60, "slow library: dropped pictures are counted");
    check(f->samples - samples == 120 * 800, "slow pictures do not hold back the sound");
    mc_omt_send_close(s);
    f->video_ms = 0;
    CVPixelBufferRelease(pb);

    // start / stop 20 times with pictures and sound on the way; sizes and alpha
    pb = picture(640, 360);
    for (int i = 0; i < 20; i++) {
        s = mc_omt_send_open("HongMix Test", 100, 50, 1, 1);
        if (!s) { check(0, "reopen"); break; }
        mc_sleep_us(20000);
        for (int k = 0; k < 3; k++) { mc_omt_send_pixelbuffer(s, pb, tick++); mc_omt_send_audio(s, sound, 800); mc_sleep_us(5000); }
        mc_omt_send_close(s);
    }
    check(f->created == 21 && f->destroyed == 21 && f->alive == 0, "20 restarts: every sender destroyed");
    check(f->width == 640 && f->height == 360 && f->flags == (2 | 4), "new size, premultiplied alpha flags");
    check(CFGetRetainCount(pb) == 1, "no picture kept after close");
    check(f->misuse == 0, "no call after destroy, timestamps go forward, frames well formed");
    CVPixelBufferRelease(pb);

    printf(fails ? "FAILED %d\n" : "OK\n", fails);
    return fails != 0;
}
