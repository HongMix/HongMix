/* QC only (3.0.2): what was going on when the program picture came late? Off: one atomic read per call.
 * On: a thread that wakes every millisecond watches the render thread. When one picture takes longer than 12 ms it writes down, every 5 ms,
 * what every thread of the app is doing (its state and its call stack). If that thread itself wakes late, the whole Mac was held up, not the app. */
#ifndef MC_STALL_H
#define MC_STALL_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
void mc_stall_start(void);
int mc_stall_dump(const char *path);          /* stops; 0 = written */
void mc_stall_begin(void);                    /* render thread: a picture begins */
void mc_stall_end(void);                      /* ... is done */
void mc_stall_woke(uint64_t wanted);          /* ... slept until `wanted` (mach time) and is awake now */
void mc_stall_busy(double ms);                /* test: the next picture is held up this long, half waiting, half working */
#ifdef __cplusplus
}
#endif
#endif
