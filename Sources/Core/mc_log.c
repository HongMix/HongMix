#include "mc_core.h"
#include <libavutil/log.h>
#include <stdio.h>
#include <string.h>

/* FFmpeg errors to the app log (AppLog.swift). Errors only: warnings come per frame on a bad stream. */
static void (*log_sink)(const char *line);

static void av_cb(void *avcl, int level, const char *fmt, va_list vl) {
    va_list copy;
    va_copy(copy, vl);
    av_log_default_callback(avcl, level, fmt, copy);   /* stderr as before (a run from Terminal) */
    va_end(copy);
    if (level > AV_LOG_ERROR) return;
    char line[1024];
    int prefix = 1;
    av_log_format_line2(avcl, level, fmt, vl, line, (int)sizeof line, &prefix);
    size_t n = strlen(line);
    while (n && (line[n - 1] == '\n' || line[n - 1] == '\r')) line[--n] = 0;
    if (!n) return;
    mc_output_note_av_error(line);   /* 2.9.5: the output thread's own connect errors, for a clear stream message */
    if (log_sink) log_sink(line);
}

void mc_log_set_sink(void (*sink)(const char *line)) {
    log_sink = sink;
    av_log_set_callback(sink ? av_cb : av_log_default_callback);
}
