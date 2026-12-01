#include "mc_core.h"
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/pixdesc.h>
#include <stdio.h>

/* Opens a media file the way an input would and decodes its first picture. Meant to run in a short-lived
   separate process (HongMix --probe): a file that crashes or hangs the decoder does so there, not in the
   switcher. Writes one JSON line to out. 0 = a picture was decoded, -1 = not usable (reason in the JSON). */
int mc_probe_file(const char *path, char *out, int outlen) {
    AVFormatContext *fmt = NULL;
    AVCodecContext *dec = NULL;
    AVPacket *pkt = NULL;
    AVFrame *frm = NULL;
    int ret = -1, vidx = -1, has_audio = 0;
    const char *why = "cannot open";
    if (avformat_open_input(&fmt, path, NULL, NULL) < 0) goto done;
    why = "no stream info";
    if (avformat_find_stream_info(fmt, NULL) < 0) goto done;
    has_audio = av_find_best_stream(fmt, AVMEDIA_TYPE_AUDIO, -1, -1, NULL, 0) >= 0;
    vidx = av_find_best_stream(fmt, AVMEDIA_TYPE_VIDEO, -1, -1, NULL, 0);
    if (vidx < 0) {
        if (has_audio) { why = NULL; ret = 0; }          /* an audio file is fine */
        else why = "no picture or sound";
        goto done;
    }
    AVStream *st = fmt->streams[vidx];
    const AVCodec *codec = avcodec_find_decoder(st->codecpar->codec_id);
    why = "unknown codec";
    if (!codec) goto done;
    dec = avcodec_alloc_context3(codec);
    if (!dec || avcodec_parameters_to_context(dec, st->codecpar) < 0) goto done;
    why = "decoder will not open";
    if (avcodec_open2(dec, codec, NULL) < 0) goto done;
    pkt = av_packet_alloc(); frm = av_frame_alloc();
    why = "no picture decoded";
    for (int n = 0; n < 2000 && av_read_frame(fmt, pkt) >= 0; n++) {   /* a few seconds of packets at most */
        if (pkt->stream_index == vidx && avcodec_send_packet(dec, pkt) >= 0 && avcodec_receive_frame(dec, frm) >= 0) {
            why = NULL; ret = 0; av_packet_unref(pkt); break;
        }
        av_packet_unref(pkt);
    }
    if (ret != 0) {                                      /* flush: some decoders hold the first frames */
        avcodec_send_packet(dec, NULL);
        if (avcodec_receive_frame(dec, frm) >= 0) { why = NULL; ret = 0; }
    }
done:;
    int w = 0, h = 0; double fps = 0, dur = 0; const char *cname = "", *pix = "";
    if (vidx >= 0 && fmt) {
        AVStream *s = fmt->streams[vidx];
        w = s->codecpar->width; h = s->codecpar->height;
        AVRational r = s->avg_frame_rate.num ? s->avg_frame_rate : s->r_frame_rate;
        fps = r.den ? av_q2d(r) : 0;
        cname = avcodec_get_name(s->codecpar->codec_id);
        const char *p = av_get_pix_fmt_name((enum AVPixelFormat)s->codecpar->format);
        pix = p ? p : "";
    }
    if (fmt && fmt->duration > 0) dur = fmt->duration / (double)AV_TIME_BASE;
    snprintf(out, outlen,
             "{\"ok\":%s,\"reason\":\"%s\",\"width\":%d,\"height\":%d,\"fps\":%.3f,\"duration\":%.3f,\"codec\":\"%s\",\"pixfmt\":\"%s\",\"audio\":%s}",
             ret == 0 ? "true" : "false", why ? why : "", w, h, fps, dur, cname, pix, has_audio ? "true" : "false");
    av_frame_free(&frm); av_packet_free(&pkt);
    if (dec) avcodec_free_context(&dec);
    if (fmt) avformat_close_input(&fmt);
    return ret;
}
