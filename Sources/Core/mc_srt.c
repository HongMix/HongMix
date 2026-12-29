#define MC_SRT_INTERNAL 1
#include "mc_srt.h"
#include "mc_util.h"
#include "mc_core.h"
#include <time.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <pthread.h>
#include <libavutil/error.h>

#if __has_include(<srt/srt.h>)
#include <srt/srt.h>
#include <netdb.h>
#include <arpa/inet.h>

struct mc_srt {
    SRTSOCKET sock;
    SRTSOCKET listen_sock;
    int is_sender;
    int latency_ms;
    char mode[16];
    char peer[64];
    int (*interrupt)(void *);
    void *opaque;
    pthread_mutex_t lock;
    int closed;
    // One shared 1-second window for interval figures. Several readers (status board, statistics, API)
    // used to clear libsrt's interval counters for each other, so rate / loss read as 0 or random.
    int64_t win_t0_us;
    int64_t win_pkts0, win_loss0;
    double win_loss_pct;
    uint8_t pend[1500];          // remainder of a message when the caller asked for less than 1316 bytes
    int pend_off, pend_len;
    int64_t given;               // sender, its own thread only: bytes handed to libsrt
    int limited;
    int64_t maxbw;               // before mc_srt_limit
    int64_t tr_rx_ns, tr_wait_us;   // QC picture trace (input thread only)
    int port_held;               // listener: its port in g_ports, else 0
    char port_host[64];
};

/* The ports this app listens on, from the start of the wait until the link is closed. libsrt itself refuses a second listener
 * only while the first still waits; later both would share the port, and a receiver that comes back could land on the wrong output. */
#define MAX_PORTS 128
static struct { int port; char host[64]; } g_ports[MAX_PORTS];
static pthread_mutex_t g_ports_lock = PTHREAD_MUTEX_INITIALIZER;

static int any_host(const char *h) { return !*h || !strcmp(h, "0.0.0.0") || !strcmp(h, "::"); }

static int port_claim(mc_srt *s, const char *host, int port) {
    char h[64];
    snprintf(h, sizeof(h), "%s", any_host(host) ? "" : host);
    int slot = -1, busy = 0;
    pthread_mutex_lock(&g_ports_lock);
    for (int i = 0; i < MAX_PORTS && !busy; i++) {
        if (!g_ports[i].port) { if (slot < 0) slot = i; continue; }
        busy = g_ports[i].port == port && (!*h || !*g_ports[i].host || !strcmp(h, g_ports[i].host));
    }
    if (!busy && slot >= 0) {
        g_ports[slot].port = s->port_held = port;
        memcpy(g_ports[slot].host, h, sizeof(h));
        memcpy(s->port_host, h, sizeof(h));
    }
    pthread_mutex_unlock(&g_ports_lock);
    return !busy;
}

static void port_release(mc_srt *s) {
    if (!s->port_held) return;
    pthread_mutex_lock(&g_ports_lock);
    for (int i = 0; i < MAX_PORTS; i++)
        if (g_ports[i].port == s->port_held && !strcmp(g_ports[i].host, s->port_host)) { g_ports[i].port = 0; break; }
    pthread_mutex_unlock(&g_ports_lock);
    s->port_held = 0;
}

static pthread_once_t g_srt_once = PTHREAD_ONCE_INIT;
static void srt_init_once(void) { srt_startup(); srt_setloglevel(3 /* LOG_ERR */); }

int mc_srt_supported(void) { return 1; }

/* "srt://host:port?mode=caller&latency=200000&passphrase=x&streamid=y&pbkeylen=16" (latency in µs, like FFmpeg) */
static void url_param(const char *q, const char *key, char *out, size_t n) {
    out[0] = 0;
    if (!q) return;
    size_t kl = strlen(key);
    const char *p = q;
    while (p && *p) {
        if (strncmp(p, key, kl) == 0 && p[kl] == '=') {
            p += kl + 1;
            size_t i = 0;
            while (*p && *p != '&' && i + 1 < n) {
                if (*p == '%' && p[1] && p[2]) {
                    char hx[3] = {p[1], p[2], 0};
                    out[i++] = (char)strtol(hx, NULL, 16);
                    p += 3;
                } else {
                    out[i++] = *p == '+' ? ' ' : *p;
                    p++;
                }
            }
            out[i] = 0;
            return;
        }
        p = strchr(p, '&');
        if (p) p++;
    }
}

static int resolve(const char *host, int port, struct sockaddr_storage *ss, int *len) {
    struct addrinfo hints, *res = NULL;
    memset(&hints, 0, sizeof(hints));
    hints.ai_family = AF_INET;
    hints.ai_socktype = SOCK_DGRAM;
    char ps[16];
    snprintf(ps, sizeof(ps), "%d", port);
    if (getaddrinfo(host && *host ? host : "0.0.0.0", ps, &hints, &res) != 0 || !res) return -1;
    memcpy(ss, res->ai_addr, res->ai_addrlen);
    *len = (int)res->ai_addrlen;
    freeaddrinfo(res);
    return 0;
}

/* -1 = the library does not take the passphrase (it must have 10-79 characters): without it, everything would go out unencrypted. */
static int set_opts(SRTSOCKET s, const char *q, int is_sender, int *latency_ms_out) {
    char v[512];
    int yes = 1, no = 0, ok = 0;
    SRT_TRANSTYPE tt = SRTT_LIVE;
    srt_setsockflag(s, SRTO_TRANSTYPE, &tt, sizeof(tt));
    srt_setsockflag(s, SRTO_SENDER, is_sender ? &yes : &no, sizeof(int));
    int latency = 200;
    url_param(q, "latency", v, sizeof(v));
    if (*v) {
        long l = atol(v);
        latency = l > 10000 ? (int)(l / 1000) : (int)l;     // FFmpeg-style µs, or plain ms
    }
    srt_setsockflag(s, SRTO_LATENCY, &latency, sizeof(int));
    *latency_ms_out = latency;
    url_param(q, "passphrase", v, sizeof(v));
    size_t pl = strlen(v);      // checked here too: some libsrt versions take 80, others do not
    if (pl && (srt_setsockflag(s, SRTO_PASSPHRASE, v, (int)pl) == SRT_ERROR || pl < 10 || pl > 79)) ok = -1;
    url_param(q, "pbkeylen", v, sizeof(v));
    if (*v) { int k = atoi(v); srt_setsockflag(s, SRTO_PBKEYLEN, &k, sizeof(int)); }
    url_param(q, "streamid", v, sizeof(v));
    if (*v) srt_setsockflag(s, SRTO_STREAMID, v, (int)strlen(v));
    url_param(q, "maxbw", v, sizeof(v));
    if (*v) { int64_t bw = atoll(v); srt_setsockflag(s, SRTO_MAXBW, &bw, sizeof(bw)); }
    /* 3.0.6: more of libsrt's own settings, by its names, for those who know them (as OBS and ffmpeg take them). Left out = its defaults.
       inputbw in bytes a second as there. A value libsrt refuses is left out and noted. */
    static const struct { const char *name; SRT_SOCKOPT opt; int wide; } more[] = {
        { "inputbw", SRTO_INPUTBW, 1 }, { "mininputbw", SRTO_MININPUTBW, 1 }, { "oheadbw", SRTO_OHEADBW, 0 }, { "snddropdelay", SRTO_SNDDROPDELAY, 0 },
        { "rcvlatency", SRTO_RCVLATENCY, 0 }, { "peerlatency", SRTO_PEERLATENCY, 0 }, { "lossmaxttl", SRTO_LOSSMAXTTL, 0 }, { "fc", SRTO_FC, 0 },
        { "sndbuf", SRTO_SNDBUF, 0 }, { "rcvbuf", SRTO_RCVBUF, 0 }, { "iptos", SRTO_IPTOS, 0 }, { "ipttl", SRTO_IPTTL, 0 } };
    for (size_t i = 0; i < sizeof(more) / sizeof(more[0]); i++) {
        url_param(q, more[i].name, v, sizeof(v));
        if (!*v) continue;
        int64_t w = atoll(v); if (w > 10000 && (strstr(more[i].name, "latency") || strstr(more[i].name, "delay"))) w /= 1000;      /* FFmpeg-style µs, as latency above */
        int n = (int)w;
        if (srt_setsockflag(s, more[i].opt, more[i].wide ? (void *)&w : (void *)&n, more[i].wide ? (int)sizeof(w) : (int)sizeof(n)) == SRT_ERROR)
            fprintf(stderr, "mc_srt: %s=%s was not taken: %s\n", more[i].name, v, srt_getlasterror_str());
    }
    int conntimeo = 4000;
    srt_setsockflag(s, SRTO_CONNTIMEO, &conntimeo, sizeof(int));
    int to = 200;
    srt_setsockflag(s, SRTO_RCVTIMEO, &to, sizeof(int));
    srt_setsockflag(s, SRTO_SNDTIMEO, &to, sizeof(int));
    return ok;
}

/* A sender must not go on without its passphrase. (An input that received so far still does: nothing of ours leaves the Mac.) */
static mc_srt *refused(mc_srt *s, SRTSOCKET sock, char *err, int errlen) {
    snprintf(err, errlen, "SRT 암호는 10–79자여야 합니다");
    srt_close(sock);
    mc_srt_close(s);
    return NULL;
}

static void peer_name(SRTSOCKET s, char *out, size_t n) {
    struct sockaddr_storage ss;
    int len = sizeof(ss);
    out[0] = 0;
    if (srt_getpeername(s, (struct sockaddr *)&ss, &len) == 0 && ss.ss_family == AF_INET) {
        struct sockaddr_in *a = (struct sockaddr_in *)&ss;
        char ip[INET_ADDRSTRLEN];
        inet_ntop(AF_INET, &a->sin_addr, ip, sizeof(ip));
        snprintf(out, n, "%s:%d", ip, ntohs(a->sin_port));
    }
}

mc_srt *mc_srt_open(const char *url, int is_sender, int (*interrupt)(void *), void *opaque, char *err, int errlen) {
    pthread_once(&g_srt_once, srt_init_once);
    if (!url || strncmp(url, "srt://", 6) != 0) {
        snprintf(err, errlen, "SRT URL 아님");
        return NULL;
    }
    char host[256] = {0};
    int port = 0;
    const char *hp = url + 6;
    const char *q = strchr(hp, '?');
    const char *colon = NULL;
    for (const char *c = hp; *c && c != q; c++) if (*c == ':') colon = c;
    if (!colon) { snprintf(err, errlen, "SRT 포트 없음"); return NULL; }
    size_t hl = (size_t)(colon - hp);
    if (hl >= sizeof(host)) hl = sizeof(host) - 1;
    memcpy(host, hp, hl);
    port = atoi(colon + 1);
    if (q) q++;

    char mode[16];
    url_param(q, "mode", mode, sizeof(mode));
    if (!*mode) {
        char listen[8];
        url_param(q, "listen", listen, sizeof(listen));
        strcpy(mode, (*listen == '1' || hl == 0) ? "listener" : "caller");
    }

    mc_srt *s = (mc_srt *)calloc(1, sizeof(*s));
    s->sock = SRT_INVALID_SOCK;
    s->listen_sock = SRT_INVALID_SOCK;
    s->is_sender = is_sender;
    s->interrupt = interrupt;
    s->opaque = opaque;
    snprintf(s->mode, sizeof(s->mode), "%s", mode);
    pthread_mutex_init(&s->lock, NULL);

    struct sockaddr_storage addr;
    int alen = 0;
    if (strcmp(mode, "listener") == 0) {
        if (!port_claim(s, host, port)) {
            snprintf(err, errlen, "SRT 포트 %d번은 다른 입력이나 출력이 이미 쓰고 있습니다", port);
            mc_srt_close(s);
            return NULL;
        }
        SRTSOCKET ls = srt_create_socket();
        if (set_opts(ls, q, is_sender, &s->latency_ms) < 0 && is_sender) return refused(s, ls, err, errlen);
        if (resolve(hl ? host : "0.0.0.0", port, &addr, &alen) < 0 || srt_bind(ls, (struct sockaddr *)&addr, alen) < 0 ||
            srt_listen(ls, 1) < 0) {
            snprintf(err, errlen, "SRT 리스너 열기 실패 (포트 %d): %s", port, srt_getlasterror_str());
            srt_close(ls);
            mc_srt_close(s);
            return NULL;
        }
        s->listen_sock = ls;
        int eid = srt_epoll_create();
        int ev = SRT_EPOLL_IN | SRT_EPOLL_ERR;
        srt_epoll_add_usock(eid, ls, &ev);
        for (;;) {
            if (interrupt && interrupt(opaque)) {
                srt_epoll_release(eid);
                snprintf(err, errlen, "중단됨");
                mc_srt_close(s);
                return NULL;
            }
            SRTSOCKET rd[1];
            int rn = 1;
            if (srt_epoll_wait(eid, rd, &rn, NULL, NULL, 200, NULL, NULL, NULL, NULL) > 0) {
                struct sockaddr_storage pa;
                int pl = sizeof(pa);
                SRTSOCKET a = srt_accept(ls, (struct sockaddr *)&pa, &pl);
                if (a != SRT_INVALID_SOCK) {
                    s->sock = a;
                    // one link per port: left open, a second sender would get "connected" and be ignored; now it is refused
                    srt_close(ls);
                    s->listen_sock = SRT_INVALID_SOCK;
                    break;
                }
            }
        }
        srt_epoll_release(eid);
    } else {
        SRTSOCKET cs = srt_create_socket();
        if (set_opts(cs, q, is_sender, &s->latency_ms) < 0 && is_sender) return refused(s, cs, err, errlen);
        if (strcmp(mode, "rendezvous") == 0) {
            int yes = 1;
            srt_setsockflag(cs, SRTO_RENDEZVOUS, &yes, sizeof(int));
            struct sockaddr_storage la;
            int ll = 0;
            char lp[16];
            url_param(q, "localport", lp, sizeof(lp));
            resolve("0.0.0.0", *lp ? atoi(lp) : port, &la, &ll);
            srt_bind(cs, (struct sockaddr *)&la, ll);
        }
        if (resolve(host, port, &addr, &alen) < 0) {
            snprintf(err, errlen, "호스트를 찾을 수 없음: %s", host);
            srt_close(cs);
            mc_srt_close(s);
            return NULL;
        }
        if (srt_connect(cs, (struct sockaddr *)&addr, alen) < 0) {
            int rej = srt_getrejectreason(cs);
            snprintf(err, errlen, "SRT 연결 실패: %s%s%s", srt_getlasterror_str(),
                     rej ? " · " : "", rej ? srt_rejectreason_str(rej) : "");
            srt_close(cs);
            mc_srt_close(s);
            return NULL;
        }
        s->sock = cs;
    }
    int lat = 0, ll = sizeof(int);
    if (srt_getsockflag(s->sock, is_sender ? SRTO_PEERLATENCY : SRTO_RCVLATENCY, &lat, &ll) == 0) s->latency_ms = lat;
    peer_name(s->sock, s->peer, sizeof(s->peer));
    return s;
}

int mc_srt_read(mc_srt *s, uint8_t *buf, int size) {
    if (s->pend_len > 0) {
        int n = size < s->pend_len ? size : s->pend_len;
        memcpy(buf, s->pend + s->pend_off, n);
        s->pend_off += n;
        s->pend_len -= n;
        return n;
    }
    for (;;) {
        if (s->interrupt && s->interrupt(s->opaque)) return AVERROR_EXIT;
        int direct = size >= 1500;
        int64_t q0 = mc_pic_trace_on() ? mc_now_us() : 0;
        int n = srt_recvmsg(s->sock, direct ? (char *)buf : (char *)s->pend, direct ? size : (int)sizeof(s->pend));
        if (q0) {
            s->tr_wait_us += mc_now_us() - q0;
            if (n > 0) s->tr_rx_ns = (int64_t)clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        }
        if (n > 0 && !direct) {
            int c = size < n ? size : n;
            memcpy(buf, s->pend, c);
            s->pend_off = c;
            s->pend_len = n - c;
            return c;
        }
        if (n > 0) return n;
        if (n == 0) return AVERROR_EOF;
        int e = srt_getlasterror(NULL);
        if (e == SRT_EASYNCRCV || e == SRT_ETIMEOUT) continue;     // timeout: check interrupt and wait again
        return AVERROR(EIO);
    }
}

void mc_srt_limit(mc_srt *s, int kbps) {
    if (!s || s->sock == SRT_INVALID_SOCK || (kbps <= 0 && !s->limited)) return;
    int len = sizeof(s->maxbw);
    if (!s->limited && srt_getsockflag(s->sock, SRTO_MAXBW, &s->maxbw, &len) != 0) return;
    int64_t bw = kbps > 0 ? kbps * 125LL : s->maxbw;
    if (kbps > 0 && s->maxbw > 0 && s->maxbw < bw) bw = s->maxbw;
    if (srt_setsockflag(s->sock, SRTO_MAXBW, &bw, sizeof(bw)) == 0) s->limited = kbps > 0;
}

int mc_srt_write(mc_srt *s, const uint8_t *buf, int size) {
    int done = 0;
    while (done < size) {
        if (s->interrupt && s->interrupt(s->opaque)) return AVERROR_EXIT;
        int chunk = size - done > 1316 ? 1316 : size - done;
        int n = srt_sendmsg2(s->sock, (const char *)buf + done, chunk, NULL);
        if (n < 0) {
            int e = srt_getlasterror(NULL);
            if (e == SRT_EASYNCSND || e == SRT_ETIMEOUT) continue;
            return AVERROR(EIO);
        }
        done += chunk;
        s->given += chunk;
    }
    return size;
}

void mc_srt_get_stats(mc_srt *s, mc_srt_stats *o) {
    memset(o, 0, sizeof(*o));
    if (!s) return;
    pthread_mutex_lock(&s->lock);
    if (s->closed || s->sock == SRT_INVALID_SOCK) {
        pthread_mutex_unlock(&s->lock);
        return;
    }
    SRT_TRACEBSTATS st;
    // never clear libsrt's counters here (clear = 0); instantaneous = 1 → current rate and buffer
    if (srt_bistats(s->sock, &st, 0, 1) == 0) {
        o->connected = srt_getsockstate(s->sock) == SRTS_CONNECTED;
        o->is_sender = s->is_sender;
        o->rtt_ms = st.msRTT;
        o->bandwidth_mbps = st.mbpsBandwidth;
        o->latency_ms = s->latency_ms;
        int64_t pkts, loss;
        if (s->is_sender) {
            o->rate_mbps = st.mbpsSendRate;
            o->pkts = pkts = st.pktSentTotal;
            /* libsrt counts 44 bytes of headers with each packet that waits or was thrown away */
            o->given = s->given;
            o->taken = s->given - ((int64_t)st.byteSndBuf - 44LL * st.pktSndBuf) - ((int64_t)st.byteSndDropTotal - 44LL * st.pktSndDropTotal);
            o->lost = loss = st.pktSndLossTotal;
            o->retransmitted = st.pktRetransTotal;
            o->dropped = st.pktSndDropTotal;
            o->buffer_ms = st.msSndBuf;
        } else {
            o->rate_mbps = st.mbpsRecvRate;
            o->pkts = pkts = st.pktRecvTotal;
            o->lost = loss = st.pktRcvLossTotal;
            o->retransmitted = st.pktRcvRetrans;          // never cleared (clear = 0): a running total
            o->dropped = st.pktRcvDropTotal;
            o->buffer_ms = st.msRcvBuf;
        }
        // loss % over a shared window of ≥ 1 s (the same for every reader)
        int64_t now = mc_now_us();
        if (s->win_t0_us == 0) {
            s->win_t0_us = now; s->win_pkts0 = pkts; s->win_loss0 = loss;
        } else if (now - s->win_t0_us >= 1000000) {
            int64_t dp = pkts - s->win_pkts0, dl = loss - s->win_loss0;
            s->win_loss_pct = (dp + dl) > 0 ? 100.0 * (double)dl / (double)(dp + dl) : 0;
            s->win_t0_us = now; s->win_pkts0 = pkts; s->win_loss0 = loss;
        }
        o->loss_percent = s->win_loss_pct;
    }
    snprintf(o->peer, sizeof(o->peer), "%s", s->peer);
    snprintf(o->mode, sizeof(o->mode), "%s", s->mode);
    pthread_mutex_unlock(&s->lock);
}

/* Milliseconds of data waiting in the receive buffer beyond the SRT latency (= backlog we hold). */
int mc_srt_backlog_ms(mc_srt *s) {
    if (!s || s->sock == SRT_INVALID_SOCK) return 0;
    SRT_TRACEBSTATS st;
    if (srt_bistats(s->sock, &st, 0, 1) != 0) return 0;
    int b = st.msRcvBuf - s->latency_ms;
    return b > 0 ? b : 0;
}

void mc_srt_trace_take(mc_srt *s, int64_t *rx_ns, int64_t *wait_us) {
    *rx_ns = s ? s->tr_rx_ns : 0;
    *wait_us = s ? s->tr_wait_us : 0;
    if (s) s->tr_wait_us = 0;
}

void mc_srt_close(mc_srt *s) {
    if (!s) return;
    pthread_mutex_lock(&s->lock);
    s->closed = 1;
    if (s->sock != SRT_INVALID_SOCK) srt_close(s->sock);
    if (s->listen_sock != SRT_INVALID_SOCK) srt_close(s->listen_sock);
    s->sock = s->listen_sock = SRT_INVALID_SOCK;
    port_release(s);
    pthread_mutex_unlock(&s->lock);
    pthread_mutex_destroy(&s->lock);
    free(s);
}

#else  /* no libsrt headers: FFmpeg's srt:// protocol is used instead */
struct mc_srt { int unused; };
int mc_srt_supported(void) { return 0; }
mc_srt *mc_srt_open(const char *u, int s, int (*i)(void *), void *o, char *e, int el) {
    (void)u; (void)s; (void)i; (void)o;
    snprintf(e, el, "libsrt 없음");
    return NULL;
}
int mc_srt_read(mc_srt *s, uint8_t *b, int n) { (void)s; (void)b; (void)n; return AVERROR(ENOSYS); }
int mc_srt_write(mc_srt *s, const uint8_t *b, int n) { (void)s; (void)b; (void)n; return AVERROR(ENOSYS); }
void mc_srt_limit(mc_srt *s, int kbps) { (void)s; (void)kbps; }
void mc_srt_get_stats(mc_srt *s, mc_srt_stats *o) { (void)s; memset(o, 0, sizeof(*o)); }
void mc_srt_close(mc_srt *s) { (void)s; }
int mc_srt_backlog_ms(mc_srt *s) { (void)s; return 0; }
void mc_srt_trace_take(mc_srt *s, int64_t *rx_ns, int64_t *wait_us) { (void)s; *rx_ns = *wait_us = 0; }
#endif
