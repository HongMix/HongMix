// The libomt functions mc_omt.c uses, recording instead of sending.
#include "libomt.h"
#include "fake_libomt.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static fake_state g;
fake_state *fake_omt_state(void) { return &g; }

typedef struct { int alive; long long video_ts, audio_ts; } fake_sender;

// receive side: only has to load
char **omt_discovery_getaddresses(int *count) { *count = 0; return NULL; }
omt_receive_t *omt_receive_create(const char *a, OMTFrameType t, OMTPreferredVideoFormat f, OMTReceiveFlags l) {
    (void)a; (void)t; (void)f; (void)l; return NULL;
}
void omt_receive_destroy(omt_receive_t *r) { (void)r; }
OMTMediaFrame *omt_receive(omt_receive_t *r, OMTFrameType t, int ms) { (void)r; (void)t; (void)ms; return NULL; }

omt_send_t *omt_send_create(const char *name, OMTQuality quality) {
    fake_sender *s = calloc(1, sizeof(*s));
    s->alive = 1;
    snprintf(g.name, sizeof(g.name), "%s", name);
    g.quality = quality;
    g.alive++; g.created++;
    return (omt_send_t *)s;
}
void omt_send_destroy(omt_send_t *p) {
    fake_sender *s = (fake_sender *)p;
    if (!s->alive) { g.misuse++; return; }
    s->alive = 0;             // kept allocated, so a later call is seen
    g.alive--; g.destroyed++;
}
int omt_send(omt_send_t *p, OMTMediaFrame *f) {
    fake_sender *s = (fake_sender *)p;
    if (!s->alive) { g.misuse++; return 0; }
    if (f->Type == OMTFrameType_Video) {
        usleep((useconds_t)g.video_ms * 1000);
        g.width = f->Width; g.height = f->Height; g.stride = f->Stride; g.flags = f->Flags;
        g.fps_n = f->FrameRateN; g.fps_d = f->FrameRateD;
        if (f->Codec != OMTCodec_BGRA || !f->Data || f->DataLength != f->Stride * f->Height ||
            f->Timestamp <= s->video_ts) g.misuse++;
        s->video_ts = f->Timestamp;
        g.pictures++;
    } else if (f->Type == OMTFrameType_Audio) {
        const float *d = f->Data;
        int n = f->SamplesPerChannel;
        if (f->Codec != OMTCodec_FPA1 || f->SampleRate != 48000 || f->Channels != 2 || n <= 0 ||
            f->DataLength != n * 8 || d[0] != 0.25f || d[n - 1] != 0.25f || d[n] != -0.5f || d[2 * n - 1] != -0.5f)
            g.bad_sound++;
        if (f->Timestamp <= s->audio_ts) g.misuse++;
        s->audio_ts = f->Timestamp;
        g.samples += n;
        g.blocks++;
    }
    return f->DataLength;
}
int omt_send_connections(omt_send_t *p) { (void)p; return g.connections; }
int omt_send_gettally(omt_send_t *p, int ms, OMTTally *t) { (void)p; (void)ms; t->program = 1; t->preview = 0; return 0; }
void omt_send_getvideostatistics(omt_send_t *p, OMTStatistics *st) { (void)p; st->FramesDropped = atomic_load(&g.net_dropped); }
