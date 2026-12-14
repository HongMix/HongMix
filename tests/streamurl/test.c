#include "mc_stream_url.h"
#include <stdio.h>
static int fails;
#define CHECK(c, what) do { if (!(c)) { printf("FAIL: %s\n", what); fails++; } } while (0)
static int norm(const char *in, char *out) { return mc_stream_url_normalize(in, out, 256); }
int main(void) {
    char o[256]; int f;
    f = norm("  rtmps://live-api-s.facebook.com:443/rtmp/FB-123-0-AbC \n", o);
    CHECK(!strcmp(o, "rtmps://live-api-s.facebook.com:443/rtmp/FB-123-0-AbC") && !(f & MC_SU_WHITESPACE), "outer trim is silent");
    f = norm("rtmps://live-api-s.facebook.com/rtmp/key", o);
    CHECK(!strcmp(o, "rtmps://live-api-s.facebook.com:443/rtmp/key") && (f & MC_SU_PORT_ADDED), "rtmps default port");
    f = norm("rtmps://host", o);
    CHECK(!strcmp(o, "rtmps://host:443") && (f & MC_SU_NO_APP), "rtmps bare host");
    f = norm("RTMPS://u:p@host/app/key", o);
    CHECK(!strcmp(o, "rtmps://u:p@host:443/app/key"), "scheme case + userinfo");
    f = norm("rtmps://u:p@host:1936/app/key", o);
    CHECK(!strcmp(o, "rtmps://u:p@host:1936/app/key") && !(f & MC_SU_PORT_ADDED), "explicit port kept");
    f = norm("rtmps://[::1]/app/key", o);
    CHECK(!strcmp(o, "rtmps://[::1]:443/app/key"), "ipv6 default port");
    f = norm("rtmps://[::1]:1936/app/key", o);
    CHECK(!strcmp(o, "rtmps://[::1]:1936/app/key"), "ipv6 explicit port");
    f = norm("rtmp://a.rtmp.youtube.com/live2/abcd efgh", o);
    CHECK(!strcmp(o, "rtmp://a.rtmp.youtube.com/live2/abcdefgh") && (f & MC_SU_WHITESPACE), "inner space stripped");
    f = norm("rtmp://a.rtmp.youtube.com/live2", o);
    CHECK(!strcmp(o, "rtmp://a.rtmp.youtube.com/live2") && !f, "plain rtmp untouched");
    f = norm("rtmp://live.twitch.tv/", o);
    CHECK(f & MC_SU_NO_APP, "no app");
    f = norm("rtmps://live-api-s.facebook.com:443/rtmp/FB-1234567890-0-AbCdEfGh", o);
    CHECK(f & MC_SU_KEY_IN_URL, "key pasted into server");
    f = norm("rtmp://a.example/live?key=abc", o);
    CHECK(f & MC_SU_KEY_IN_URL, "query key");
    f = norm("rtmps://live-api-s.facebook.com:443/rtmp/", o);
    CHECK(!f, "facebook server url is clean");
    f = norm("srt://h:9000?mode=caller", o);
    CHECK(!f && !strcmp(o, "srt://h:9000?mode=caller"), "srt untouched");
    f = norm("  /tmp/my file.mp4 ", o);
    CHECK(!f && !strcmp(o, "/tmp/my file.mp4"), "file path keeps inner space");
    CHECK(mc_stream_url_normalize("rtmps://host/a/b", o, 8) == -1, "too small");
    CHECK(mc_stream_url_warning_text(MC_SU_NO_APP) && mc_stream_url_warning_text(MC_SU_KEY_IN_URL) && mc_stream_url_warning_text(MC_SU_WHITESPACE), "texts");
    printf(fails ? "streamurl: %d failed\n" : "streamurl: all passed\n", fails);
    return fails != 0;
}
