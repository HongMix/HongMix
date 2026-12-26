// A passphrase libsrt does not take (not 10-79 characters): a sender must not open without it. Loopback only.   tests/srt_pass_test.sh
#define MC_SRT_INTERNAL 1
#include "mc_srt.h"
#include "mc_util.h"
#include <stdio.h>
#include <string.h>
static int64_t until;
static int stop(void *u) { (void)u; return mc_now_us() > until; }
int main(void) {
    static const struct { const char *pass; int sender, refused; } t[] = {
        { "short", 1, 1 }, { "123456789", 1, 1 }, { "1234567890", 1, 0 }, { "", 1, 0 }, { "short", 0, 0 },
        { "12345678901234567890123456789012345678901234567890123456789012345678901234567890", 1, 1 },      // 80
    };
    int fail = 0;
    for (size_t i = 0; i < sizeof t / sizeof t[0]; i++) {
        char url[300], err[256] = "";
        snprintf(url, sizeof url, "srt://127.0.0.1:%d?mode=listener&passphrase=%s", 39710 + (int)i, t[i].pass);
        until = mc_now_us() + 700000;                       // a listener that did open waits until then
        mc_srt *s = mc_srt_open(url, t[i].sender, stop, NULL, err, sizeof err);
        int refused = !s && strstr(err, "10–79") != NULL, ok = !s && refused == t[i].refused;
        printf("%s %s, %d characters: %s\n", ok ? "PASS" : "FAIL", t[i].sender ? "sender" : "receiver", (int)strlen(t[i].pass), err);
        fail += !ok;
        if (s) mc_srt_close(s);
    }
    printf("%s\n", fail ? "FAIL" : "PASS");
    return fail > 0;
}
