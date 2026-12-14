/* 2.9.5 (#124): a stream that fails to connect says why, in words an operator can act on.
 * Pure and header-only (tests/streamerr). The raw FFmpeg text is kept on the line below the message.
 * FFmpeg reports most network failures as "Input/output error"; the class comes from the error code,
 * the FFmpeg error lines logged while connecting, and when it happened. */
#ifndef MC_STREAM_ERR_H
#define MC_STREAM_ERR_H
#include <errno.h>
#include <string.h>
#include <strings.h>

enum { MC_SE_NONE = 0, MC_SE_KEY_REJECTED, MC_SE_TLS, MC_SE_DNS, MC_SE_UNREACHABLE };
enum { MC_SE_STAGE_OPEN = 0, MC_SE_STAGE_WRITE = 1 };

#define MC_SE_TAG(a, b, c, d) (-(int)((unsigned)(a) | ((unsigned)(b) << 8) | ((unsigned)(c) << 16) | ((unsigned)(d) << 24)))
#define MC_SE_AVERROR_EOF  MC_SE_TAG('E', 'O', 'F', ' ')
#define MC_SE_AVERROR_EXIT MC_SE_TAG('E', 'X', 'I', 'T')

static inline int mc_se_has(const char *s, const char *needle) {
    if (!s || !needle) return 0;
    size_t n = strlen(needle);
    for (; *s; s++) if (strncasecmp(s, needle, n) == 0) return 1;
    return 0;
}

/* url: the output URL; averr: the FFmpeg error code; avlog: FFmpeg error lines since the connect began (may be
 * NULL); deadline_hit: our connect deadline stopped it; stage: open (connect/handshake/header) or write;
 * secs: seconds since the connection opened (write stage; negative = not the first connection of this start,
 * where a drop is the network, not the key). */
static inline int mc_stream_err_class(const char *url, int averr, const char *avlog, int deadline_hit, int stage, double secs) {
    if (!url) return MC_SE_NONE;
    int rtmps = strncasecmp(url, "rtmps://", 8) == 0;
    int rtmp = strncasecmp(url, "rtmp://", 7) == 0 || rtmps;
    int eio_like = averr == -EIO || averr == MC_SE_AVERROR_EOF || averr == -EPIPE || averr == -ECONNRESET;
    if (stage == MC_SE_STAGE_WRITE) {
        /* a server that takes publish and then hangs up within seconds is refusing the key */
        if (rtmp && secs >= 0 && secs < 15 && (eio_like || mc_se_has(avlog, "End of file"))) return MC_SE_KEY_REJECTED;
        return MC_SE_NONE;
    }
    if (mc_se_has(avlog, "resolve hostname") || mc_se_has(avlog, "nodename nor servname") || averr == -EADDRNOTAVAIL)
        return MC_SE_DNS;
    if (averr == -ECONNREFUSED || averr == -ETIMEDOUT || averr == -EHOSTUNREACH || averr == -ENETUNREACH ||
        averr == -ENETDOWN || (deadline_hit && averr == MC_SE_AVERROR_EXIT) || mc_se_has(avlog, "Connection refused"))
        return MC_SE_UNREACHABLE;
    int hangup = mc_se_has(avlog, "End of file") || mc_se_has(avlog, "Server error") || mc_se_has(avlog, "NetStream.Publish") ||
                  mc_se_has(avlog, "reset by peer") || mc_se_has(avlog, "Broken pipe");
    /* "handshake" alone is also plain RTMP's own handshake: TLS only on rtmps:// or with TLS words in the log */
    if (!hangup && (mc_se_has(avlog, "certificate") || mc_se_has(avlog, "SSL") || mc_se_has(avlog, "TLS/") ||
                    (rtmps && (mc_se_has(avlog, "handshake") || mc_se_has(avlog, "negotiat")))))
        return MC_SE_TLS;
    if (rtmp && (hangup || eio_like)) return MC_SE_KEY_REJECTED;
    return MC_SE_NONE;
}

/* Korean, like every core status (the app translates through en.json). */
static inline const char *mc_stream_err_text(int c) {
    switch (c) {
    case MC_SE_KEY_REJECTED: return "서버가 스트림 키를 거부했습니다 — 키(만료·1회용)와 라이브 준비(Facebook Live Producer 등)를 확인하세요";
    case MC_SE_TLS: return "보안 연결(RTMPS) 실패 — 서버 인증서를 확인할 수 없음. 마지막 수단으로 출력 설정의 \"TLS 인증서 확인\"을 끌 수 있습니다";
    case MC_SE_DNS: return "서버 주소를 찾을 수 없음";
    case MC_SE_UNREACHABLE: return "서버에 연결할 수 없음 (포트/방화벽)";
    default: return NULL;
    }
}
#endif
