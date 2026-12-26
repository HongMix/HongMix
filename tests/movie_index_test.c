/* 3.0.2: mc_movie.c, the index made from a closed recording's own fragments.
 *   one <file>                           finish it; one line with the result
 *   cut <file> <bytes> | full <file> <bytes>   the writes stop after <bytes> (a kill) / fail with "disk full"; the 16 bytes at the front go whole or not at all
 *   many <file>...                       all at once in the background, as at a stop of every recording: time, highest memory
 *   quit <ms> <read us> <file>...        the same, then wait <ms> as at a quit, with a disk that takes <read us> for every header
 *   fuzz <file> <rounds> <seed> <tmp>    damage it at random: never a crash, and what is not finished stays exactly as it was
 *   TC=<frame>/<num>/<den> in the environment: with a timecode track (also for cut, full and fuzz) */
#include "mc_movie.h"
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#ifdef __APPLE__
#include <mach/mach.h>
static double mb(int peak) { struct task_vm_info i; mach_msg_type_number_t c = TASK_VM_INFO_COUNT; task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&i, &c); return (peak ? i.ledger_phys_footprint_peak : i.phys_footprint) / 1e6; }
#endif
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec / 1e9; }
static int64_t room, done; static int full;
static int64_t lim(int fd, const void *p, int64_t n, int64_t off) {
    int64_t k = n; if (done + n > room) k = n == 16 && off < 4096 ? 0 : room - done; if (k < 0) k = 0;      /* a kill cannot split 16 bytes inside one disk block */
    if (k && pwrite(fd, p, (size_t)k, off) != k) return -1;
    done += n; if (k == n) return n;
    if (full) { errno = ENOSPC; return -1; }
    _exit(0);
}
static int64_t count(int fd, const void *p, int64_t n, int64_t off) { done += n; return pwrite(fd, p, (size_t)n, off); }
static void show(const char *f, int r, const mc_movie_info *i) {
    printf("result=%d tracks=%d fragments=%lld samples=%lld index=%lld memory=%lld scan_ms=%.1f total_ms=%.1f why=\"%s\" %s\n", r, i->tracks, (long long)i->fragments, (long long)i->samples,
           (long long)i->index_bytes, (long long)i->memory_bytes, i->scan_us / 1e3, i->total_us / 1e3, i->why, f);
}
static uint8_t *load(const char *f, int64_t *n) { FILE *h = fopen(f, "rb"); if (!h) exit(2); fseeko(h, 0, SEEK_END); *n = ftello(h); rewind(h); uint8_t *b = malloc((size_t)*n + 1); if (fread(b, 1, (size_t)*n, h) != (size_t)*n) exit(2); fclose(h); return b; }
static uint64_t seed; static uint64_t rnd(void) { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; return seed; }
static int finish(const char *f, mc_movie_info *i) {
    mc_movie_timecode t = { -1, 0, 0 }; const char *e = getenv("TC"); long long fr;
    if (e && sscanf(e, "%lld/%d/%d", &fr, &t.num, &t.den) == 3) t.frame = fr;
    return mc_movie_finish_tc(f, &t, i);
}
int main(int c, char **v) {
    if (c < 3) return 2;
    mc_movie_info i; const char *m = v[1];
    if (!strcmp(m, "one")) { mc_movie_debug(count, 0); int r = finish(v[2], &i); printf("wrote=%lld ", (long long)done); show(v[2], r, &i); return r < 0; }
    if (!strcmp(m, "cut") || !strcmp(m, "full")) { full = m[0] == 'f'; room = atoll(v[3]); mc_movie_debug(lim, 0); int r = finish(v[2], &i); show(v[2], r, &i); return 0; }
    if (!strcmp(m, "many") || !strcmp(m, "quit")) {
        int q = m[0] == 'q', ms = q ? atoi(v[2]) : 3600000; if (q) mc_movie_debug(NULL, atoi(v[3]));
        mc_movie_finish_log(show); double t = now(), m0 = mb(0); for (int k = q ? 4 : 2; k < c; k++) mc_movie_finish_later(v[k]);
        double asked = now() - t; int left = mc_movie_finish_wait(ms), bad; mc_movie_finish_pending(&bad);
        printf("asked in %.2f ms, waited %.2f s, given up %d, left in fragments %d, memory before %.0f MB, highest %.0f MB, after %.0f MB\n", asked * 1e3, now() - t, left, bad, m0, mb(1), mb(0)); return 0;
    }
    if (!strcmp(m, "fuzz")) {
        int64_t n, n2; uint8_t *a = load(v[2], &n); int rounds = atoi(v[3]), ok = 0, left = 0; seed = strtoull(v[4], NULL, 10) * 2654435761u + 1;
        int64_t heads[4096]; int nh = 0;                             /* where the headers are: damage there finds more than damage in the pictures */
        for (int64_t o = 0; o + 8 <= n && nh < 4096;) { int64_t s = (int64_t)a[o] << 24 | a[o + 1] << 16 | a[o + 2] << 8 | a[o + 3]; if (s < 8) break; if (memcmp(a + o + 4, "mdat", 4)) for (int64_t k = o; k < o + s && nh < 4096; k += 64) heads[nh++] = k; else heads[nh++] = o; o += s; }
        for (int r = 0; r < rounds; r++) {
            uint8_t *b = malloc((size_t)n); memcpy(b, a, (size_t)n); int64_t len = n; int kinds = (int)(rnd() % 4);
            if (kinds == 0 || rnd() % 5 == 0) len = (int64_t)(rnd() % (uint64_t)n);
            if (kinds) for (int k = 1 + (int)(rnd() % 4); k; k--) {
                int64_t at = heads[rnd() % (uint64_t)nh] + (int64_t)(rnd() % 64); if (at + 4 > n) continue;
                switch (rnd() % 4) { case 0: b[at] = (uint8_t)rnd(); break; case 1: memset(b + at, 255, 4); break; case 2: memset(b + at, 0, 4); break; default: b[at] ^= (uint8_t)(1 << rnd() % 8); }
            }
            FILE *h = fopen(v[5], "wb"); fwrite(b, 1, (size_t)len, h); fclose(h);
            if (finish(v[5], &i) == 0) { ok++; if (mc_movie_finish(v[5], NULL) != 1) { printf("FAIL round %d: finished file is not seen as finished\n", r); return 1; } }
            else { uint8_t *g = load(v[5], &n2); if (n2 != len || memcmp(g, b, (size_t)len)) { printf("FAIL round %d: a file that was not finished has changed (%s)\n", r, i.why); return 1; } free(g); left++; }
            free(b);
        }
        printf("fuzz: %d rounds, no crash; finished %d, left exactly as it was %d\n", rounds, ok, left); return 0;
    }
    return 2;
}
