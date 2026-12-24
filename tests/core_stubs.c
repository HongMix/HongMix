// 3.0.2: the tests that link only some of Sources/Core: the trace hooks that live in mc_input.c / mc_replay.c, switched off.
// Weak: where the real ones are linked too, those are used.
#include <stdint.h>
#include "mc_core.h"
__attribute__((weak)) int mc_pic_trace_flag = 0;
__attribute__((weak)) void mc_pic_trace_write(int kind, int64_t pts_us, int64_t a, int64_t b) { (void)kind; (void)pts_us; (void)a; (void)b; }
__attribute__((weak)) void mc_replay_slow_note(int kind, int64_t t0_ns) { (void)kind; (void)t0_ns; }
