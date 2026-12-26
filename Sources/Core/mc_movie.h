/* 3.0.2: a recording is written in one-second fragments (nothing is lost when it is cut off). After it is closed, this turns it,
 * in place, into an ordinary movie with one index at the end: Apple's players then read every sound sample and its exact start.
 * The index is built from the fragments' own headers, so none of it is held in memory while recording.
 * The only change to what is already in the file is ONE 16-byte write at the front, made after the index is safely on the disk;
 * until then, and after any failure, the file is the same fragmented recording as before. */
#ifndef MC_MOVIE_H
#define MC_MOVIE_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    int tracks;
    int64_t fragments, samples, index_bytes, memory_bytes, scan_us, total_us;
    char why[96];                    /* when it was left as it is */
} mc_movie_info;

/* 0 = now an ordinary movie, 1 = nothing to do (it already is one), < 0 = left as it was (info->why). `info` may be NULL. */
int mc_movie_finish(const char *path, mc_movie_info *info);

/* Time of day for the finished file: `frame` = which frame of the day the movie begins with (< 0 = none), counted at num/den
 * pictures a second. Written as a QuickTime timecode track (tmcd) beside the picture. Anything unusual about the file or the
 * numbers = no timecode, and the index is made exactly as without one. */
typedef struct { int64_t frame; int num, den; } mc_movie_timecode;
int mc_movie_finish_tc(const char *path, const mc_movie_timecode *tc, mc_movie_info *info);
void mc_movie_finish_later_tc(const char *path, const mc_movie_timecode *tc);
/* Timecode numbers in a day at this rate, 0 = no timecode possible. *drop = drop-frame (29.97, 59.94, 119.88). */
int64_t mc_movie_timecode_day(int num, int den, int *drop);

/* The same on a thread of its own, at most two files at a time; returns at once. The file may be renamed meanwhile. */
void mc_movie_finish_later(const char *path);
/* Waits up to `ms`, then gives up the rest (those files stay fragmented). Returns how many were given up. For quitting. */
int mc_movie_finish_wait(int ms);
/* Files waiting or being finished; `failed` (may be NULL) = left fragmented since the app started. */
int mc_movie_finish_pending(int *failed);
/* Called on the finishing thread with every result. */
void mc_movie_finish_log(void (*log)(const char *path, int result, const mc_movie_info *info));

/* QC: `write_` stands in for pwrite (NULL = pwrite); every read of a fragment's header takes `read_us` longer. */
void mc_movie_debug(int64_t (*write_)(int fd, const void *p, int64_t n, int64_t off), int read_us);
#ifdef __cplusplus
}
#endif
#endif
