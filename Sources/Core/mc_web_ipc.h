// 2.9.6 (experimental, option `chromiumOutOfProcess`, default off): Chromium in its own process.
//
// Why: loading the Chromium Embedded Framework installs Chromium's PartitionAlloc as the malloc of the WHOLE
// process (a constructor in the framework swaps the default malloc zone; CEF issues #3061 / #4260; no runtime
// opt-out in the binary distribution). From then on NDI's, FFmpeg's and every other library's allocations go
// through it, and an allocation PartitionAlloc can't serve stops the app with a trap instead of returning NULL.
// With this option HongMix never loads the framework: a small helper ("HongMix Web Host", Contents/Helpers) does,
// and talks to HongMix over Mach messages. Frames come back as IOSurfaces (GPU memory, no CPU copy), page audio
// as float packets, status as text; mouse / keyboard / IME / navigation go to the host. If the host dies, HongMix
// starts it again and reopens every browser input (1 / 2 / 4 s; more than 3 in a minute → gives up).
//
// The wire format is private to one HongMix build (app and host ship together): no versioning beyond kMagic.
#ifndef MC_WEB_IPC_H
#define MC_WEB_IPC_H
#include <stdint.h>
#include <mach/mach.h>
#include "mc_web.h"

#ifdef __cplusplus
extern "C" {
#endif

enum {
    MCW_MAGIC = 0x4D435731,        // 'MCW1'
    MCW_MAX_DATA = 1 << 20,        // variable part (URL, JS, text, audio) inline, at most 1 MiB
    MCW_FRAME_SLOTS = 3,           // host-side frame surfaces per browser (each waits for the app's ack)

    // app → host
    MCW_OPEN = 1, MCW_CLOSE, MCW_NAVIGATE, MCW_RELOAD, MCW_BACK, MCW_FORWARD, MCW_SET_FPS, MCW_EVAL_JS,
    MCW_MOUSE_MOVE = 10, MCW_MOUSE_BUTTON, MCW_MOUSE_WHEEL, MCW_KEY, MCW_FOCUS, MCW_IME_SET, MCW_IME_COMMIT,
    MCW_IME_CANCEL, MCW_EDIT, MCW_FRAME_ACK,
    MCW_SHUTDOWN = 30,

    // host → app
    MCW_HELLO = 100,               // port = the host's receive port (send right)
    MCW_FRAME,                     // port = IOSurface mach port; a[0] slot, a[1] w, a[2] h
    MCW_AUDIO,                     // a[0] channels, a[1] frames, a[2] rate; data = planar float
    MCW_STATUS,                    // a[0] state; data = message (NUL-terminated)
    MCW_CLOSED,                    // the browser is fully closed (or failed to open): no more messages for it
};

/* One message: a complex Mach message with exactly one port descriptor (MACH_PORT_NULL when unused), a fixed
   header and `len` bytes of data. */
typedef struct {
    mach_msg_header_t header;
    mach_msg_body_t body;
    mach_msg_port_descriptor_t port;
    uint32_t magic;
    int32_t pid;          // sender's process id (the app ignores messages of a host that was replaced)
    uint32_t id;          // browser id (0 = none)
    int32_t a[8];         // per-message integers
    uint32_t len;         // bytes in data
    uint8_t data[];       // len bytes
} mcw_msg;

/* Receive buffer: one message at most this big (+ trailer). */
#define MCW_RCV_SIZE (sizeof(mcw_msg) + MCW_MAX_DATA + 64)

/* Sends without blocking (timeout 0): a full queue drops the message (returns the kern_return). `port` is moved
   when `disposition` is MACH_MSG_TYPE_MOVE_SEND, copied for MACH_MSG_TYPE_COPY_SEND / MAKE_SEND. */
kern_return_t mcw_send(mach_port_t to, uint32_t msgid, uint32_t id, const int32_t *a, int na, const void *data,
                       uint32_t len, mach_port_t port, mach_msg_type_name_t disposition, mach_msg_timeout_t timeout);

/* Host only: the HongMix.app bundle whose Chromium framework and helpers to use (the host's own bundle is
   Contents/Helpers/HongMix Web Host.app). Call before mc_web_preload(). */
void mc_web_set_app_bundle(const char *path);

/* Host only: runs the host (never returns). argv carries --hongmix-web-host=<bootstrap name> and
   --hongmix-app-bundle=<path>. */
int mc_web_host_main(int argc, char **argv);

/* App side of the out-of-process mode (mc_web_remote.mm); mc_web.mm forwards to these when it is on. */
int mcr_init(void);
void mcr_shutdown(void);
mc_web *mcr_open(const char *url, int width, int height, int fps, int transparent, int popups, mc_web_callbacks cb);
void mcr_close(mc_web *w);
void mcr_simple(mc_web *w, uint32_t msgid, const int32_t *a, int na, const char *text);

#ifdef __cplusplus
}
#endif
#endif
