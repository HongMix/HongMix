// What the fake libomt (fake_libomt.c) was sent; main.c reads and steers it through fake_omt_state().
#include <stdatomic.h>
typedef struct {
    atomic_int connections;        // what omt_send_connections answers
    atomic_int video_ms;           // how long sending one picture takes
    atomic_int alive, created, destroyed, misuse;   // misuse: a call on a destroyed sender
    atomic_int pictures, width, height, stride, flags, fps_n, fps_d, quality;
    atomic_int blocks, bad_sound;  // audio frames, frames that are not 48 kHz planar L = 0.25 / R = -0.5
    atomic_llong samples, net_dropped;   // net_dropped: what the library says it lost for the receivers there now
    char name[256];
} fake_state;
