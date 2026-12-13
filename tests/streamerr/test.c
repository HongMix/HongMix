#include "mc_stream_err.h"
#include <stdio.h>
static int fails;
#define CHECK(c, what) do { if (!(c)) { printf("FAIL: %s\n", what); fails++; } } while (0)
int main(void) {
    const char *fb = "rtmps://live-api-s.facebook.example:443/rtmp/";
    /* #124: TLS + RTMP handshake, connect, publish OK, then the server closes → key refused */
    CHECK(mc_stream_err_class(fb, -EIO, "[tls @ 0x1] IO error: End of file", 0, MC_SE_STAGE_OPEN, 0) == MC_SE_KEY_REJECTED, "fb eof → key");
    CHECK(mc_stream_err_class("rtmp://a.example/live", -EIO, NULL, 0, MC_SE_STAGE_OPEN, 0) == MC_SE_KEY_REJECTED, "rtmp eio → key");
    CHECK(mc_stream_err_class("rtmp://a.example/live", -EIO, "[rtmp @ 0x1] Server error: Publish denied", 0, 0, 0) == MC_SE_KEY_REJECTED, "server error → key");
    CHECK(mc_stream_err_class(fb, -EIO, "[tls @ 0x1] Unable to negotiate TLS/SSL session", 0, 0, 0) == MC_SE_TLS, "tls handshake");
    CHECK(mc_stream_err_class(fb, -EIO, "certificate verify failed", 0, 0, 0) == MC_SE_TLS, "certificate");
    CHECK(mc_stream_err_class(fb, -EIO, "[tcp @ 0x1] Failed to resolve hostname x: nodename nor servname provided", 0, 0, 0) == MC_SE_DNS, "dns");
    CHECK(mc_stream_err_class(fb, -ECONNREFUSED, NULL, 0, 0, 0) == MC_SE_UNREACHABLE, "refused");
    CHECK(mc_stream_err_class(fb, -ETIMEDOUT, NULL, 0, 0, 0) == MC_SE_UNREACHABLE, "timeout");
    CHECK(mc_stream_err_class(fb, MC_SE_AVERROR_EXIT, NULL, 1, 0, 0) == MC_SE_UNREACHABLE, "our deadline");
    CHECK(mc_stream_err_class(fb, MC_SE_AVERROR_EXIT, NULL, 0, 0, 0) == MC_SE_NONE, "user stop is not a failure class");
    CHECK(mc_stream_err_class("srt://a.example:9000", -EIO, NULL, 0, 0, 0) == MC_SE_NONE, "srt eio stays generic");
    CHECK(mc_stream_err_class("/tmp/a.mp4", -EIO, NULL, 0, 0, 0) == MC_SE_NONE, "file stays generic");
    /* write stage: hang-up right after publish vs. a drop mid-show */
    CHECK(mc_stream_err_class(fb, -EIO, NULL, 0, MC_SE_STAGE_WRITE, 2.0) == MC_SE_KEY_REJECTED, "early hang-up → key");
    CHECK(mc_stream_err_class(fb, -EIO, NULL, 0, MC_SE_STAGE_WRITE, 600.0) == MC_SE_NONE, "drop after 10 min is not the key");
    CHECK(mc_stream_err_class(fb, -ETIMEDOUT, NULL, 0, MC_SE_STAGE_WRITE, 2.0) == MC_SE_NONE, "write timeout generic");
    CHECK(mc_stream_err_class("rtmp://a.example/live", -EIO, "[rtmp @ 0x1] Cannot read RTMP handshake response", 0, 0, 0) != MC_SE_TLS, "plain rtmp handshake is not TLS");
    CHECK(mc_stream_err_class(fb, -EIO, NULL, 0, MC_SE_STAGE_WRITE, -1) == MC_SE_NONE, "drop after a reconnect is not the key");
    for (int c = 1; c <= 4; c++) CHECK(mc_stream_err_text(c) != NULL, "text");
    CHECK(mc_stream_err_text(0) == NULL, "none text");
    printf(fails ? "streamerr: %d failed\n" : "streamerr: all passed\n", fails);
    return fails != 0;
}
