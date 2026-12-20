/* 3.0.2: the moment a .mov/.mp4 is turned into an ordinary movie (hybrid_fragmented, mc_output.c file_mux_opts): is the recording safe at every point?
 *   cut  <in> <out> <cut>    copy <in> with the app's flags and a fragment a second, but the writes of the closing stop after <cut> bytes (-1 = all; prints how many there are): a kill
 *   full <in> <out> <cut>    the same, but from <cut> bytes of new room on the disk is full (errors, not a stop)
 *   long <in> <out> <hours> <sound tracks> <pad>  fast: the pictures of <in> again and again, each <pad> bytes larger; prints memory while recording and the time to close */
#include <libavformat/avformat.h>
#include <libavutil/opt.h>
#include <libavutil/time.h>
#include <mach/mach.h>
#include <fcntl.h>
#include <unistd.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <errno.h>
#include <malloc/malloc.h>
static int fd, full, closing; static int64_t pos, end_, done, cut = -1, room0;
static int w(void *o, const uint8_t *b, int n) {
    int64_t k = n;
    if (closing && cut >= 0) {
        if (!full) { if (done >= cut) { done += n; pos += n; return n; } if (done + n > cut) k = cut - done; }
        else if (pos + n > room0 + cut) { k = room0 + cut - pos; if (k < 0) k = 0; if (k) pwrite(fd, b, k, pos); pos += k; if (pos > end_) end_ = pos; return AVERROR(ENOSPC); }
    }
    if (pwrite(fd, b, k, pos) != k) return AVERROR(errno);
    if (closing) done += n;
    pos += n; if (pos > end_) end_ = pos; return n;
}
static int64_t sk(void *o, int64_t p, int wh) { if (wh == AVSEEK_SIZE) return end_; if (wh == SEEK_CUR) p += pos; if (wh == SEEK_END) p += end_; return pos = p; }
static double mb(void) { struct task_vm_info i; mach_msg_type_number_t c = TASK_VM_INFO_COUNT; task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&i, &c); return i.phys_footprint / 1e6; }
static double now(void) { return av_gettime_relative() / 1e6; }
/* BOXES=<ms>: the index noted while recording (mc_movie_note_…), as mc_output.c does it; compiled in with -DNOTES and mc_movie.c. The copy
   <file>.copy is made before the finish: reading every header of it has to give the very same file. SPOIL=<byte of the first box>. */
#ifdef NOTES
#include "mc_movie.h"
static int notes; static int64_t box1;
#define BOX_BEFORE if (notes) { uint8_t h[MC_MOVIE_BOX_HEAD]; const uint8_t *b; uint32_t k; int64_t at = avio_tell(out->pb); if (mc_movie_note_due(v[3], at, h, &b, &k)) { if (!box1) box1 = at; avio_write(out->pb, h, sizeof h); avio_write(out->pb, b, (int)k); mc_movie_note_wrote(v[3]); } }
#define BOX_AFTER  if (notes) mc_movie_note_add(v[3], avio_tell(out->pb), 0);
static void boxlog(const char *f, int r, const mc_movie_info *i) { (void)f; printf("finish result %d boxes %d fragments %lld samples %lld scan %.1f ms why \"%s\"\n", r, i->boxes, (long long)i->fragments, (long long)i->samples, i->scan_us / 1e3, i->why); }
#else
#define BOX_BEFORE
#define BOX_AFTER
#endif
int main(int c, char **v) {
    AVFormatContext *in = NULL, *out = NULL; int lng = !strcmp(v[1], "long"), tracks = lng ? atoi(v[5]) : 1, pad = lng ? atoi(v[6]) : 0; double hours = lng ? atof(v[4]) : 0; full = !strcmp(v[1], "full"); if (!lng) cut = atoll(v[4]);
    if (avformat_open_input(&in, v[2], NULL, NULL) < 0 || avformat_find_stream_info(in, NULL) < 0) return 2;
    int vi = av_find_best_stream(in, AVMEDIA_TYPE_VIDEO, -1, -1, NULL, 0), ai = av_find_best_stream(in, AVMEDIA_TYPE_AUDIO, -1, -1, NULL, 0);
    avformat_alloc_output_context2(&out, NULL, NULL, v[3]);
    for (int i = 0; i <= tracks; i++) { AVStream *s = avformat_new_stream(out, NULL), *f = in->streams[i ? ai : vi]; avcodec_parameters_copy(s->codecpar, f->codecpar); s->codecpar->codec_tag = 0; s->time_base = f->time_base; s->avg_frame_rate = f->avg_frame_rate; }
#ifdef NOTES
    if (getenv("BOXES")) { notes = 1; mc_movie_debug_boxes(atoi(getenv("BOXES"))); mc_movie_finish_log(boxlog); }
#endif
    fd = open(v[3], O_RDWR | O_CREAT | O_TRUNC, 0644); out->pb = avio_alloc_context(av_malloc(32768), 32768, 1, NULL, NULL, w, sk);
    const char *fl = getenv("FLAGS"); AVDictionary *d = NULL; av_dict_set(&d, "movflags", fl ? fl : "+frag_custom+empty_moov+delay_moov+default_base_moof+hybrid_fragmented", 0); if (avformat_write_header(out, &d) < 0) return 3;
    AVPacket *p = av_packet_alloc(); int64_t ck = INT64_MIN, span = 0, base = 0, flushed = 0, n = 0, total = 0; double m0 = 0, next = 0, worst = 0; AVRational us = {1, 1000000};
    for (;;) {
        if (av_read_frame(in, p) < 0) { if (!lng || (base += span) >= hours * 3.6e9) break; av_seek_frame(in, -1, in->start_time == AV_NOPTS_VALUE ? 0 : in->start_time, AVSEEK_FLAG_BACKWARD); continue; }
        if (p->stream_index != vi && p->stream_index != ai) { av_packet_unref(p); continue; }
        AVStream *f = in->streams[p->stream_index]; int64_t t = av_rescale_q(p->dts, f->time_base, us); if (t + av_rescale_q(p->duration, f->time_base, us) > span) span = t + av_rescale_q(p->duration, f->time_base, us);
        int isv = p->stream_index == vi; int64_t sh = av_rescale_q(base, us, f->time_base); p->pts += sh; p->dts += sh; p->pos = -1; t += base; total += p->size;
        if (isv && (p->flags & AV_PKT_FLAG_KEY)) {
            if (ck == INT64_MIN) ck = t;
            else if (t - ck >= 1000000) { ck = t; double a = now(); BOX_BEFORE av_interleaved_write_frame(out, NULL); av_write_frame(out, NULL); avio_flush(out->pb); a = now() - a; BOX_AFTER if (a > worst) worst = a; flushed = n; if (lng && t / 3.6e9 >= next) { double m = mb(); if (!m0) m0 = m; printf("at %.2f h: %.0f MB of memory, file %.2f GB\n", t / 3.6e9, m, end_ / 1e9); next += .5; } }
        }
        if (isv && pad) { int o = p->size; av_grow_packet(p, pad); memset(p->data + o, 0, pad); }
        if (isv) n++;
        for (int k = isv ? 1 : tracks; k > 0; k--) { AVPacket *q = av_packet_clone(p); q->stream_index = isv ? 0 : k; av_packet_rescale_ts(q, f->time_base, out->streams[q->stream_index]->time_base); int r = av_interleaved_write_frame(out, q); av_packet_free(&q); if (r < 0) { printf("write %d\n", r); return 4; } }
        av_packet_unref(p);
    }
    /* as the app stops: everything that is left goes into a last fragment first */
    if (getenv("LASTCK")) { av_interleaved_write_frame(out, NULL); av_write_frame(out, NULL); } avio_flush(out->pb); room0 = end_; closing = 1; double a = now(); int r = av_write_trailer(out); avio_flush(out->pb); a = now() - a; fsync(fd); close(fd);
    printf("closing wrote %lld bytes, result %d, pictures %lld (in finished fragments %lld), close %.3f s, slowest checkpoint %.3f s, memory %.0f MB, file %.2f GB\n", (long long)done, r < 0 ? r : out->pb->error, (long long)n, (long long)flushed, a, worst, mb(), end_ / 1e9);
#ifdef NOTES
    if (notes) {
        fd = open(v[3], O_RDWR); char t[2048]; snprintf(t, sizeof t, "%s.copy", v[3]); if (getenv("SPOIL")) { uint8_t x; int64_t at = box1 + atoll(getenv("SPOIL")); if (pread(fd, &x, 1, at) == 1) { x ^= 16; pwrite(fd, &x, 1, at); } }
        FILE *g = fopen(t, "wb"); uint8_t *q = malloc(1 << 20); ssize_t z; for (int64_t o = 0; (z = pread(fd, q, 1 << 20, o)) > 0; o += z) fwrite(q, 1, (size_t)z, g); fclose(g); free(q);
        mc_movie_debug(NULL, getenv("READ_US") ? atoi(getenv("READ_US")) : 0); mc_movie_finish_later(v[3]); mc_movie_finish_wait(3600000);
    }
#endif
    avformat_free_context(out); malloc_zone_pressure_relief(NULL, 0); printf("after the file is closed (as at a split): memory %.0f MB\n", mb());
    return 0;
}
