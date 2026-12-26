#include "fake.h"
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
struct mc_input { char url[512], next[512]; double pos, dur; int fin, failed; };
static struct mc_input *now;
static int opens, live, allow, delay_ms;
static double seeked = -1;
int mc_pic_trace_flag = 0;
static int bad(const char *u) { return !allow && strstr(u, "bad") != NULL; }
mc_input *mc_input_open(const mc_input_config *c, mc_callbacks cb) {
    (void)cb;
    if (delay_ms) usleep((useconds_t)delay_ms * 1000);
    mc_input *in = calloc(1, sizeof(*in));
    strlcpy(in->url, c->url, sizeof(in->url));
    in->failed = bad(in->url); in->dur = in->failed ? 0 : 10;
    now = in; opens++; __atomic_fetch_add(&live, 1, __ATOMIC_SEQ_CST);
    return in;
}
void mc_input_close(mc_input *in) { if (now == in) now = NULL; free(in); __atomic_fetch_sub(&live, 1, __ATOMIC_SEQ_CST); }
void mc_input_restart(mc_input *in) { in->pos = 0; in->fin = 0; }
void mc_input_set_paused(mc_input *in, int p) { (void)in; (void)p; }
void mc_input_set_loop(mc_input *in, int l) { (void)in; (void)l; }
void mc_input_seek(mc_input *in, int64_t us) { in->pos = seeked = us / 1e6; in->fin = 0; }
void mc_input_set_marks(mc_input *in, int64_t a, int64_t b) { (void)in; (void)a; (void)b; }
void mc_input_set_rate(mc_input *in, double r) { (void)in; (void)r; }
void mc_input_set_audio_lead_us(mc_input *in, int64_t l) { (void)in; (void)l; }
void mc_input_queue_next(mc_input *in, const char *u) { strlcpy(in->next, u, sizeof(in->next)); }
int mc_input_cancel_next(mc_input *in) { int had = in->next[0] != 0; in->next[0] = 0; return had; }
int mc_input_open_failed(mc_input *in) { return in->failed; }
int mc_input_holds_picture(mc_input *in) { (void)in; return 0; }
double mc_input_nominal_fps(mc_input *in) { (void)in; return 25; }
void mc_input_get_position(mc_input *in, int64_t *p, int64_t *d, int *f) { *p = (int64_t)(in->pos * 1e6); *d = (int64_t)(in->dur * 1e6); *f = in->fin; }
int mc_input_srt_stats(mc_input *in, mc_srt_stats *o) { (void)in; (void)o; return 0; }
int mc_input_video_decode_mode(mc_input *in) { (void)in; return 1; }
int mc_input_get_audio_queue_stats(mc_input *in, mc_input_audio_queue_stats *o) { (void)in; (void)o; return 0; }
void mc_input_reset_audio_queue_stats(mc_input *in) { (void)in; }
void fake_set(double p, double d, int f) { if (now) { now->pos = p; now->dur = d; now->fin = f; } }
void fake_reached_next(void) {
    if (!now || !now->next[0]) return;
    strlcpy(now->url, now->next, sizeof(now->url)); now->next[0] = 0;
    now->pos = 0; now->fin = 0; now->failed = bad(now->url); now->dur = now->failed ? 0 : 10;
}
int fake_open_count(void) { return opens; }
int fake_live(void) { return __atomic_load_n(&live, __ATOMIC_SEQ_CST); }
const char *fake_url(void) { return now ? now->url : ""; }
const char *fake_queued(void) { return now ? now->next : ""; }
void fake_allow_bad(int on) { allow = on; }
void fake_open_delay_ms(int ms) { delay_ms = ms; }
double fake_last_seek(void) { return seeked; }
