#ifndef MC_ENCTEST_H
#define MC_ENCTEST_H
/* 3.0.2 Encoder Test: how fast this Mac's hardware encoders are, with the settings HongMix records, streams and keeps Replay with
   (try_open_video in mc_output.c: change both together). Made-up pictures; nothing is written. */
typedef struct {
    const char *codec;                  /* h264, hevc, prores_proxy, prores_lt, prores, prores_hq */
    int width, height, fps_num, fps_den;
    int kbps;                           /* below 0: constant quality and every picture on its own, as Replay records HEVC */
    int limit_pct;                      /* most that may be written in a second, in % of kbps; 0 = no limit */
} mc_enctest_job;
typedef struct {
    int error;                          /* 0, or the OSStatus of the encoder that would not open; -1 = stopped by *cancel */
    int hardware;                       /* how many of them are hardware encoders */
    double total, least;                /* pictures a second, all together / the slowest one */
    int behind;                         /* at real speed: most pictures one of them was behind at the end */
    int lost;                           /* at real speed: pictures left out because it was a second behind */
} mc_enctest_result;
/* realtime 0: as fast as it goes; 1: at the frame rate of each job; 2: the same, but total and least leave out the first second
   (how much an overloaded engine goes on doing); 3: at real speed, each one 60 ms after the one before. Blocks; *cancel != 0 ends it within 0.1 s. */
void mc_enctest_run(const mc_enctest_job *jobs, int n, double seconds, int realtime, const int *cancel, mc_enctest_result *r);
/* lets go of the pictures kept between runs */
void mc_enctest_free(void);
#endif
