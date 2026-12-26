/* One listener per port, also after its link is up; a second caller is refused; the port is free again after closing. */
#define MC_SRT_INTERNAL 1
#include "mc_srt.h"
#include <pthread.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <time.h>
static int bad;
static void check(const char *n, int ok) { printf("%s %s\n", ok ? "PASS" : "FAIL", n); bad += !ok; }
static volatile int stop_flag;
static int stop_cb(void *o) { (void)o; return stop_flag; }
static char lerr[256];
static void *listen_thread(void *o) { return mc_srt_open((const char *)o, 1, stop_cb, NULL, lerr, sizeof lerr); }
static mc_srt *call(const char *u, char *e) { return mc_srt_open(u, 0, NULL, NULL, e, 256); }
int main(void) {
    const char *L = "srt://127.0.0.1:19771?mode=listener", *C = "srt://127.0.0.1:19771?mode=caller&connect_timeout=1500";
    char e[256] = "";
    pthread_t t; mc_srt *a = NULL;
    for (int round = 0; round < 3; round++) {
        pthread_create(&t, NULL, listen_thread, (void *)L);
        usleep(300000);
        mc_srt *w = mc_srt_open(L, 1, stop_cb, NULL, e, sizeof e);
        check("second listener while the first waits: refused, with the port in the text", !w && strstr(e, "19771"));
        mc_srt *c = call(C, e);
        pthread_join(t, (void **)&a);
        check("a caller gets in", c && a);
        w = mc_srt_open(L, 1, stop_cb, NULL, e, sizeof e);
        check("second listener while the link is up: refused", !w && strstr(e, "19771"));
        w = mc_srt_open("srt://:19771?mode=listener", 1, stop_cb, NULL, e, sizeof e);
        check("the same port on every address: refused", !w && strstr(e, "19771"));
        mc_srt *c2 = call(C, e);
        check("second caller: refused, not connected to nobody", !c2);
        if (c2) mc_srt_close(c2);
        if (c) mc_srt_close(c);
        if (a) mc_srt_close(a);
        a = NULL;                       /* next round: the same port again at once */
    }
    return bad != 0;
}
