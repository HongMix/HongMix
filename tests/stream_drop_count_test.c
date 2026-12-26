// A stream whose connection breaks while pictures wait: "lost" must count the ones cleared from the queue and the encoder too.
// A receiver on this Mac (TCP) reads, stands still until the queue is full, hangs up, and then takes the stream again.
//   tests/stream_drop_count_test.sh
#include "mc_core.h"
#include "mc_util.h"
#include <arpa/inet.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

static atomic_int up, hold, hang;
static int lfd;
static void on_status(void *u, int state, const char *msg) {
    (void)u;
    printf("  state %d %s\n", state, msg ? msg : "");
    if (state == MC_STATE_RUNNING) atomic_fetch_add(&up, 1);
}
static void *receiver(void *u) {
    (void)u;
    static char buf[65536];
    for (;;) {
        int c = accept(lfd, NULL, NULL);
        if (c < 0) return NULL;
        for (;;) {
            if (atomic_exchange(&hang, 0)) break;                 // unread data: the sender gets a reset
            if (atomic_load(&hold)) { usleep(10000); continue; }
            if (recv(c, buf, sizeof buf, 0) <= 0) break;
        }
        close(c);
    }
}
int main(void) {
    signal(SIGPIPE, SIG_IGN);
    struct sockaddr_in a = { .sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK) };
    socklen_t al = sizeof a;
    int small = 16384;
    lfd = socket(AF_INET, SOCK_STREAM, 0);
    setsockopt(lfd, SOL_SOCKET, SO_RCVBUF, &small, sizeof small);
    if (bind(lfd, (struct sockaddr *)&a, sizeof a) || listen(lfd, 4) || getsockname(lfd, (struct sockaddr *)&a, &al)) return 2;
    pthread_t t; pthread_create(&t, NULL, receiver, NULL);
    char url[64]; snprintf(url, sizeof url, "tcp://127.0.0.1:%d", ntohs(a.sin_port));
    enum { W = 640, H = 360 };
    mc_output_config oc = { .url = url, .format = "mpegts", .width = W, .height = H, .fps_num = 30, .fps_den = 1, .video_kbps = 20000,
                            .audio_kbps = 128, .video_codec = "h264", .hardware = 1, .reconnect = 1 };
    mc_output *o = mc_output_open(&oc, on_status, NULL);
    if (!o) return 2;
    for (int i = 0; i < 1000 && !atomic_load(&up); i++) usleep(10000);
    uint8_t *f = malloc(W * H * 4);
    static float quiet[1600 * 2];
    mc_output_stats st = { 0 }, at = { 0 };
    int64_t t0 = mc_now_us(), pushed = 0;
    for (int64_t k = 0; k < 30 * 24; k++) {
        if (k == 60) atomic_store(&hold, 1);
        if (k == 60 + 30 * 12) { mc_output_get_stats(o, &at); atomic_store(&hold, 0); atomic_store(&hang, 1); }
        arc4random_buf(f, W * H * 4);                                       // noise: fills the connection quickly
        mc_output_push_video(o, f, W * 4, k); pushed++;
        mc_output_push_audio(o, quiet, 1600);
        int64_t due = t0 + (k + 1) * 1000000 / 30, now = mc_now_us();
        if (due > now) usleep((useconds_t)(due - now));
    }
    for (int i = 0; i < 300; i++) { mc_output_get_stats(o, &st); if (!st.queue_depth) break; usleep(10000); }
    usleep(200000);
    mc_output_get_stats(o, &st);
    int64_t gone = pushed - st.frames_offline - st.frames_encoded;          // never reached the encoder
    printf("pushed %lld encoded %lld offline %lld dropped %lld lost %lld; waiting when it broke %d of %d; connections %d\n", (long long)pushed,
           (long long)st.frames_encoded, (long long)st.frames_offline, (long long)st.frames_dropped, (long long)st.frames_lost, at.queue_depth, at.queue_size, atomic_load(&up));
    int real = atomic_load(&up) >= 2 && at.queue_depth > 0 && gone > st.frames_dropped;
    if (!real) printf("FAIL the test did not break a connection with pictures waiting\n");
    int ok = st.frames_lost >= gone && st.frames_lost <= gone + 30;         // + what was inside the encoder
    printf("%s lost %lld, never encoded %lld\n", ok ? "PASS" : "FAIL", (long long)st.frames_lost, (long long)gone);
    mc_output_close(o);
    return !(ok && real);
}
