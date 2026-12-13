#include "mc_frame_fit.h"
#include <stdio.h>
static int fails;
#define CHECK(c, w) do { if (!(c)) { printf("FAIL: %s\n", w); fails++; } } while (0)
int main(void) {
    CHECK(mc_frame_fits(1920, 1080, 7680, 1, 1920, 1080), "exact");
    CHECK(mc_frame_fits(1920, 1080, 7744, 1, 1920, 1080), "padded rows");
    CHECK(!mc_frame_fits(1280, 720, 5120, 1, 1920, 1080), "smaller frame skipped");
    CHECK(!mc_frame_fits(1920, 720, 7680, 1, 1920, 1080), "fewer rows skipped");
    CHECK(!mc_frame_fits(1920, 1080, 7680, 0, 1920, 1080), "not BGRA skipped");
    CHECK(!mc_frame_fits(1920, 1080, 3840, 1, 1920, 1080), "short stride skipped");
    CHECK(!mc_frame_fits(1920, 1080, 7680, 1, 0, 0), "no size");
    printf(fails ? "framefit: %d failed\n" : "framefit: all passed\n", fails);
    return fails != 0;
}
