// Embedded Chromium (CEF) web engine for Web Browser inputs — off-screen rendering like vMix:
// GPU frames (IOSurface) at the program rate, page audio straight to the mixer, mouse/keyboard/IME input.
// All functions must be called on the main thread except where noted.
#ifndef MC_WEB_H
#define MC_WEB_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef struct mc_web mc_web;

/* iosurface: IOSurfaceRef, valid only during the call (copy it). Main thread. */
typedef void (*mc_web_frame_cb)(void *user, void *iosurface, int width, int height);
/* CPU fallback frame (BGRA, top-left origin). Main thread. */
typedef void (*mc_web_cpu_frame_cb)(void *user, const uint8_t *bgra, int width, int height, int stride);
/* Planar float audio. Audio thread. */
typedef void (*mc_web_audio_cb)(void *user, const float *const *planes, int channels, int frames, int sample_rate);
/* 0 loading, 1 loaded, 2 error, 3 title changed; message = URL / error text / title.
   6 (3.0.2): the page's history changed; message = two digits, can go back / can go forward ("10"). Main thread. */
typedef void (*mc_web_status_cb)(void *user, int state, const char *message);
/* Called exactly once per mc_web_open() call, after the last callback with `user` can run (the browser
   is fully closed, or opening failed) — release `user` here. Any thread. */
typedef void (*mc_web_closed_cb)(void *user);

typedef struct {
    mc_web_frame_cb on_frame;
    mc_web_cpu_frame_cb on_cpu_frame;
    mc_web_audio_cb on_audio;
    mc_web_status_cb on_status;
    void *user;
    mc_web_closed_cb on_closed;
} mc_web_callbacks;

int mc_web_available(void);            /* engine compiled in and framework present in the app */
const char *mc_web_version(void);
int mc_web_preload(void);              /* load the framework only (at launch, before engine threads) */
int mc_web_loaded(void);               /* 2.9.5: the framework was loaded (at launch); 0 = never this session */
int mc_web_init(void);                 /* lazy, idempotent; 1 = ready */
void mc_web_shutdown(void);
/* 2.9.6 (experimental, option chromiumOutOfProcess): run Chromium in the "HongMix Web Host" helper process
   instead of loading it here (mc_web_ipc.h). Call once at launch, before mc_web_preload(); ignored once Chromium
   is loaded in-process or when the helper is missing. Then mc_web_loaded() is 1 without loading anything, and
   the whole API below talks to the helper. */
void mc_web_set_out_of_process(int on);
int mc_web_out_of_process(void);

/* What window.open / target=_blank do. */
enum {
    MC_WEB_POPUPS_SAME_INPUT = 0,   /* load the popup's URL in this input (default, like vMix) */
    MC_WEB_POPUPS_BLOCK = 1         /* ignore it: the page stays */
};
mc_web *mc_web_open(const char *url, int width, int height, int fps, int transparent, int popups,
                    mc_web_callbacks cb);
void mc_web_close(mc_web *w);
void mc_web_navigate(mc_web *w, const char *url);
void mc_web_reload(mc_web *w);
void mc_web_back(mc_web *w);
void mc_web_forward(mc_web *w);
void mc_web_set_fps(mc_web *w, int fps);
void mc_web_eval_js(mc_web *w, const char *js);

/* Input. x/y in page pixels (top-left). modifiers = NSEvent.modifierFlags raw value. */
void mc_web_mouse_move(mc_web *w, int x, int y, int modifiers, int leave);
void mc_web_mouse_button(mc_web *w, int x, int y, int button /*0 L,1 M,2 R*/, int up, int clicks, int modifiers);
void mc_web_mouse_wheel(mc_web *w, int x, int y, int dx, int dy, int modifiers);
/* type: 0 raw key down, 1 key up, 2 char */
void mc_web_key(mc_web *w, int type, int mac_key_code, int windows_key_code, uint16_t character,
                uint16_t unmodified_character, int modifiers);
void mc_web_focus(mc_web *w, int focus);
void mc_web_ime_set_composition(mc_web *w, const char *utf8, int sel_start, int sel_end);
void mc_web_ime_commit(mc_web *w, const char *utf8);
void mc_web_ime_cancel(mc_web *w);
/* edit commands: 0 copy, 1 cut, 2 paste, 3 select all, 4 undo, 5 redo */
void mc_web_edit(mc_web *w, int command);

#ifdef __cplusplus
}
#endif
#endif
