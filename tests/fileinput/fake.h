// A decoder that only remembers what it was told (tests/fileinput). Files with "bad" in their name cannot be opened.
#include "mc_core.h"
void fake_set(double position, double duration, int finished);   // the open decoder reports this
void fake_reached_next(void);                                     // it goes on to the queued file
int fake_open_count(void);
int fake_live(void);                                              // decoders open now
const char *fake_url(void);                                       // file of the newest decoder
const char *fake_queued(void);
void fake_allow_bad(int on);                                      // the disk is back
void fake_open_delay_ms(int ms);
double fake_last_seek(void);
