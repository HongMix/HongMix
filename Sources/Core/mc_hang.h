// 2.9.6: main-thread hang watchdog (mc_hang.c).
#pragma once
#include <stdint.h>

/// Watchdog thread → app (never on main).
/// began = 1: a hang started `ms` ago. `raw_path`: the raw stacks file already on disk (PCs per thread + binary
/// image list, for `atos`; written without dladdr or malloc), or NULL if it couldn't be written. `symbols`: the same
/// stacks symbolicated with dladdr on a helper thread, or NULL if that took over 1 s (the loader lock may be what's
/// stuck); valid during the call only.
/// began = 0: main answered again; `ms` = the whole hang; both strings NULL.
typedef void (*mc_hang_callback)(int began, uint64_t ms, const char *raw_path, const char *symbols);

/// Main thread. Pings the main run loop every `interval_ms`; no answer for `threshold_ms` = a hang.
/// `pending_dir`: folder for the raw stacks file (created when needed; "uiHang-pending-raw.txt" in it).
void mc_hang_start(uint32_t interval_ms, uint32_t threshold_ms, const char *pending_dir, mc_hang_callback cb);
void mc_hang_stop(void);

/// Any thread, lock-free (the HTTP queue answers /api/ping-bg with these while main is stuck).
uint64_t mc_hang_count(void);          // hangs seen (the current one included)
uint64_t mc_hang_longest_ms(void);     // longest finished hang
uint64_t mc_hang_current_ms(void);     // > 0: main hasn't answered for this long (a hang once ≥ threshold)
int mc_hang_running(void);
