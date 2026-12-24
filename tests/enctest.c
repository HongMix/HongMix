/* 3.0.2 Encoder Test, the measuring part alone.  enctest speed|real <seconds> <list> [fps_num/fps_den]
   list: hevc:8,h264:2 = 1080p files; hevc4k, h2644k = 2160p files; i_hevc = Replay; s_h264 = a stream; prores_lt, prores (…4k) */
#include "mc_enctest.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
int main(int c, char **v) {
    if (c < 4) return 2;
    int real = !strcmp(v[1], "real"), n = 0, num = 60000, den = 1001; mc_enctest_job j[32]; char list[256]; snprintf(list, sizeof list, "%s", v[3]); if (c > 4) sscanf(v[4], "%d/%d", &num, &den);
    static char name[32][24];
    for (char *t = strtok(list, ","); t; t = strtok(NULL, ",")) {
        char k[24] = ""; int m = 1; sscanf(t, "%23[^:]:%d", k, &m);
        while (m-- > 0 && n < 32) {
            char *p = k; int replay = !strncmp(p, "i_", 2), stream = !strncmp(p, "s_", 2); if (replay || stream) p += 2;
            snprintf(name[n], 24, "%s", p); size_t l = strlen(name[n]); int uhd = l > 2 && !strcmp(name[n] + l - 2, "4k"); if (uhd) name[n][l - 2] = 0;
            j[n] = (mc_enctest_job){name[n], uhd ? 3840 : 1920, uhd ? 2160 : 1080, num, den, replay ? (strcmp(name[n], "h264") ? -65 : 60000) : stream ? (uhd ? 40000 : 6000) : uhd ? 60000 : 20000, stream ? 100 : uhd ? 0 : 150}; n++;
        }
    }
    mc_enctest_result r; mc_enctest_run(j, n, atof(v[2]), real, NULL, &r);
    printf("%s %s: error %d, hardware %d of %d, %.1f pictures/s = %.2f streams, slowest %.1f/s (%.3f of real), behind %d, lost %d\n", v[1], v[3], r.error, r.hardware, n, r.total, r.total * den / num, r.least, r.least * den / num, r.behind, r.lost);
    mc_enctest_free(); return r.error != 0;
}
