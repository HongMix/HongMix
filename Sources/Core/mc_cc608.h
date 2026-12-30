/* 3.0.2 (#143, basvcds): CEA-608 closed captions for H.264 outputs.
   One single-producer / single-consumer ring of 608 byte pairs per output (preallocated, lock-free):
   the main thread pushes finished lines (already encoded, parity set), the output thread takes at most one
   pair per frame at the 608 field-1 rate (about 30 pairs a second) and turns it into an A/53 cc_data triple. */
#ifndef MC_CC608_H
#define MC_CC608_H
#include <stdint.h>

#define MC_CC608_CAP 4096          /* pairs (power of two): about 2 minutes of 608 data */

typedef struct mc_cc608 mc_cc608;

mc_cc608 *mc_cc608_new(int fps_num, int fps_den);
void mc_cc608_free(mc_cc608 *c);
/* Producer (one thread). All or nothing: returns n, or 0 when the ring has no room for all n (then counted as dropped). */
int mc_cc608_push(mc_cc608 *c, const uint16_t *pairs, int n);
/* Pairs waiting (any thread). */
int mc_cc608_pending(mc_cc608 *c);
/* Lines refused because the ring was full (any thread). */
int mc_cc608_dropped(mc_cc608 *c);
/* Consumer (the output thread), once per encoded frame: writes one cc_data triple (cc_valid/cc_type, b1, b2).
   Returns 1 when a caption pair went out, 0 for padding. */
int mc_cc608_next(mc_cc608 *c, uint8_t out[3]);

/* A pause of a recording. mark (producer): what waits now belongs before it. skip (the output thread, at the first picture after it):
   what is still left of that is dropped, and the line that was on screen is taken off it. */
void mc_cc608_mark(mc_cc608 *c);
void mc_cc608_skip(mc_cc608 *c);

#endif
