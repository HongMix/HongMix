// Sony Camera Remote SDK bridge (Alpha / Cinema Line over network or USB) for the CCU window.
// Compiled with the SDK only when it is on this Mac (scripts/build-cli.sh: ~/SDKs/CrSDK, never in the repo —
// Sony's licence forbids sharing the SDK). Without it every call answers "not available".
// Blocking calls: run them off the main thread, one at a time (SonyLink.swift uses a serial queue).
#ifndef MC_SONY_H
#define MC_SONY_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

/* What the CCU reads and sets. The bridge maps these to Sony's property codes. */
enum {
    MC_SONY_EXPOSURE_MODE = 0, /* M / P / A / S / Auto (incl. movie variants) */
    MC_SONY_IRIS,              /* f-number × 100 */
    MC_SONY_ISO,               /* bits 0-23 ISO (0xFFFFFF = auto), 24-31 flags */
    MC_SONY_SHUTTER,           /* hi16 numerator, lo16 denominator; 0 = bulb */
    MC_SONY_WB,                /* white balance mode (0 AWB, 0x11 daylight, 0x14 tungsten, 0x100 colour temp …) */
    MC_SONY_KELVIN,            /* colour temperature, K */
    MC_SONY_TINT,              /* signed */
    MC_SONY_RECORDING,         /* 0 not recording, 1 recording, 2 failed */
    MC_SONY_NPARAM
};

#define MC_SONY_MAXVALUES 256

typedef struct {
    int present;     /* the camera reports it */
    int writable;
    int is_signed;
    int64_t current;
    int count;       /* values the camera accepts (ranges expanded), in camera order */
    int64_t values[MC_SONY_MAXVALUES];
} mc_sony_prop;

typedef struct {
    char name[64];
    char model[64];
    char connection[16]; /* "IP" / "USB" */
    char id[64];         /* IP address, or USB serial (hex) */
    int ssh;             /* needs access authentication (password + fingerprint) */
} mc_sony_found;

int mc_sony_available(void);                                  /* SDK compiled in and initialised */
int mc_sony_search(mc_sony_found *out, int max);              /* cameras on the network / USB; blocks ~3 s */
/* SSH cameras: the fingerprint to show the operator before the first connect. 1 = ok. */
int mc_sony_fingerprint(const char *id, char *out, int cap);
/* Connect to a camera from the last search. password / fingerprint: NULL when not SSH. Returns a handle
   >= 0 (connecting continues in the background: see mc_sony_state) or -1. */
int mc_sony_connect(const char *id, const char *password, const char *fingerprint);
int mc_sony_state(int h);           /* 0 connecting, 1 connected, < 0 error (Sony error code, negated) */
void mc_sony_disconnect(int h);
int mc_sony_read(int h, mc_sony_prop out[MC_SONY_NPARAM]);   /* 1 = read */
int mc_sony_set(int h, int param, int64_t value);            /* 1 = sent */
int mc_sony_record_toggle(int h);                             /* press + release the record button */
int mc_sony_awb_push(int h);                                  /* one-push white balance */

#ifdef __cplusplus
}
#endif
#endif
