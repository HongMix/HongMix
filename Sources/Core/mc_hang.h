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

/// 3.0.1: the program output's own heartbeat, so a hang record can say whether the outputs kept going while main
/// was stuck. Render thread, once per tick (two relaxed stores, no lock): `dropped` = the program's drop total.
void mc_hang_note_render(uint64_t dropped);
/// Any thread, lock-free.
uint64_t mc_hang_render_frames(void);   // ticks rendered since launch
uint64_t mc_hang_render_dropped(void);  // last drop total the render thread reported
uint64_t mc_hang_render_age_ms(void);   // ms since the last tick (UINT64_MAX = never ticked)
/// The program frame rate, for "frames expected" in a hang record (set when the render thread starts).
void mc_hang_set_render_fps(double fps);
double mc_hang_render_fps(void);
