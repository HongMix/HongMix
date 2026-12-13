/* 2.9.5: the software encoder reads cfg.width × cfg.height BGRA rows straight from the pixel buffer. A frame of
 * another size or format (a format change racing the output, a scaler that fell back) would be read past its end.
 * Pure (tests/framefit). */
#ifndef MC_FRAME_FIT_H
#define MC_FRAME_FIT_H
#include <stddef.h>

/* 1 when a w×h buffer with `stride` bytes per row and BGRA (`is_bgra`) can be read as cw×ch BGRA. */
static inline int mc_frame_fits(int w, int h, size_t stride, int is_bgra, int cw, int ch) {
    if (!is_bgra || cw <= 0 || ch <= 0) return 0;
    if (w != cw || h != ch) return 0;
    return stride >= (size_t)cw * 4;
}
#endif
