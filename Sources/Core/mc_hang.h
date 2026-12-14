// 2.9.6: main-thread hang watchdog (mc_hang.c).
#pragma once
#include <stdint.h>

/// Watchdog thread → app: a hang began (`stacks`: every thread's stack, main first; valid during the call only)
/// or ended (`stacks` NULL, `ms` = the whole hang). Called on the watchdog thread, never on main.
typedef void (*mc_hang_callback)(int began, uint64_t ms, const char *stacks);

/// Main thread. Pings the main run loop every `interval_ms`; no answer for `threshold_ms` = a hang.
void mc_hang_start(uint32_t interval_ms, uint32_t threshold_ms, mc_hang_callback cb);
void mc_hang_stop(void);

/// Any thread, lock-free (the HTTP queue answers /api/ping-bg with these while main is stuck).
uint64_t mc_hang_count(void);          // hangs seen (the current one included)
uint64_t mc_hang_longest_ms(void);     // longest finished hang
uint64_t mc_hang_current_ms(void);     // > 0: main hasn't answered for this long (a hang once ≥ threshold)
int mc_hang_running(void);
