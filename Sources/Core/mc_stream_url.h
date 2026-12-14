/* 3.0.0 (#124): clean up a pasted RTMP/RTMPS address before connecting. Pure, header-only (tests/streamurl).
 * Trims and strips whitespace, lowercases the scheme, makes the rtmps default port explicit (443) and reports
 * what looks wrong (no app path, a stream key pasted into the server address) as MC_SU_* warning flags.
 * Anything that is not rtmp(s):// is only trimmed. */
#ifndef MC_STREAM_URL_H
#define MC_STREAM_URL_H
#include <ctype.h>
#include <stddef.h>
#include <string.h>
#include <strings.h>

enum { MC_SU_WHITESPACE = 1, MC_SU_NO_APP = 2, MC_SU_KEY_IN_URL = 4, MC_SU_PORT_ADDED = 8 };

/* `in` -> `out` (cap `n`). Returns the warning flags, or -1 if `out` is too small. */
static inline int mc_stream_url_normalize(const char *in, char *out, size_t n) {
    if (!in || !out || n < 2) return -1;
    while (*in && isspace((unsigned char)*in)) in++;
    size_t len = strlen(in);
    while (len && isspace((unsigned char)in[len - 1])) len--;
    int rtmps = len >= 8 && strncasecmp(in, "rtmps://", 8) == 0;
    int rtmp = rtmps || (len >= 7 && strncasecmp(in, "rtmp://", 7) == 0);
    int flags = 0;
    size_t o = 0;
    for (size_t i = 0; i < len; i++) {
        if (rtmp && (isspace((unsigned char)in[i]) || (unsigned char)in[i] < 0x20)) { flags |= MC_SU_WHITESPACE; continue; }
        if (o + 1 >= n) return -1;
        out[o++] = in[i];
    }
    out[o] = 0;
    if (!rtmp) return 0;
    size_t sch = rtmps ? 8 : 7;
    for (size_t i = 0; i < sch - 3; i++) out[i] = (char)tolower((unsigned char)out[i]);
    char *auth = out + sch;
    char *slash = strchr(auth, '/');
    size_t alen = slash ? (size_t)(slash - auth) : strlen(auth);
    /* port: the last ':' after any user@ and outside [ipv6] */
    int has_port = 0;
    for (size_t i = alen; i > 0; i--) {
        char c = auth[i - 1];
        if (c == ']' || c == '@') break;
        if (c == ':') { has_port = 1; break; }
    }
    if (rtmps && !has_port && alen > 0) {
        size_t tail = strlen(auth + alen);
        if (o + 4 >= n) return -1;
        memmove(auth + alen + 4, auth + alen, tail + 1);
        memcpy(auth + alen, ":443", 4);
        flags |= MC_SU_PORT_ADDED;
        slash = auth[alen + 4] == '/' ? auth + alen + 4 : NULL;
    }
    /* path: "/app/..." — the app is the first segment; a long token after it, or a query, is a pasted key */
    const char *p = slash ? slash : "";
    while (*p == '/') p++;
    if (!*p) { flags |= MC_SU_NO_APP; return flags; }
    int segs = 0;
    size_t lastlen = 0;
    const char *last = p, *seg = p;
    while (*seg) {
        const char *e = seg;
        while (*e && *e != '/' && *e != '?') e++;
        if (e > seg) { segs++; last = seg; lastlen = (size_t)(e - seg); }
        if (*e == '?') { flags |= MC_SU_KEY_IN_URL; break; }
        seg = *e ? e + 1 : e;
    }
    if (segs >= 2 && (lastlen >= 16 || strncasecmp(last, "FB-", 3) == 0)) flags |= MC_SU_KEY_IN_URL;
    return flags;
}

/* Korean like every core text (the app translates through en.json). */
static inline const char *mc_stream_url_warning_text(int flag) {
    switch (flag) {
    case MC_SU_WHITESPACE: return "주소에 공백이 있어 제거했습니다";
    case MC_SU_NO_APP: return "서버 주소에 경로(예: /rtmp/ 또는 /live2)가 없습니다 — 스트림 키는 별도 칸에 넣으세요";
    case MC_SU_KEY_IN_URL: return "서버 주소에 스트림 키가 들어간 것 같습니다 — 키는 스트림 키 칸에 넣으세요";
    default: return NULL;
    }
}
#endif
