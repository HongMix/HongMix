/* 3.0.2 (#143): mc_cc608 ring + slot rate.  cc -fsanitize=address,undefined Sources/Core/mc_cc608.c tests/cc608_test.c */
#include "mc_cc608.h"
#include <stdio.h>
#include <pthread.h>
static int fails;
#define CHECK(c, m) do { if (!(c)) { fails++; printf("FAIL: %s\n", m); } } while (0)

static int slots(int num, int den, int frames) {
    mc_cc608 *c = mc_cc608_new(num, den); uint8_t t[3]; int n = 0;
    for (int i = 0; i < frames; i++) { mc_cc608_next(c, t); if (t[0] == 0xFC) n++; }
    mc_cc608_free(c); return n;
}

static mc_cc608 *shared; static int got;
static void *consumer(void *a) {
    (void)a; uint8_t t[3]; uint16_t expect = 0;
    for (long i = 0; i < 4000000 && got < 60000; i++) {
        if (mc_cc608_next(shared, t)) { uint16_t v = (uint16_t)(t[1] << 8 | t[2]); if (v != expect) { fails++; break; } expect++; got++; }
    }
    return NULL;
}

int main(void) {
    CHECK(mc_cc608_new(0, 1) == NULL, "bad fps");
    /* rate: 1 s of frames → slots */
    CHECK(slots(30000, 1001, 30) == 30, "29.97: every frame");
    CHECK(slots(25, 1, 25) == 25, "25: every frame");
    int s50 = slots(50, 1, 500), s60 = slots(60000, 1001, 600);
    CHECK(s50 >= 298 && s50 <= 301, "50p ~30/s"); CHECK(s60 >= 298 && s60 <= 301, "59.94p ~30/s");
    printf("slots 50p/10s=%d 59.94p/10s=%d\n", s50, s60);
    /* order, padding, all-or-nothing push */
    mc_cc608 *c = mc_cc608_new(25, 1); uint8_t t[3];
    uint16_t a[3] = {0x9425, 0x9425, 0xC1C2};
    CHECK(mc_cc608_push(c, a, 3) == 3 && mc_cc608_pending(c) == 3, "push");
    for (int i = 0; i < 3; i++) { CHECK(mc_cc608_next(c, t) == 1 && t[0] == 0xFC && (t[1] << 8 | t[2]) == a[i], "order"); }
    CHECK(mc_cc608_next(c, t) == 0 && t[0] == 0xFC && t[1] == 0x80 && t[2] == 0x80, "padding");
    static uint16_t big[MC_CC608_CAP + 1];
    CHECK(mc_cc608_push(c, big, MC_CC608_CAP + 1) == 0 && mc_cc608_dropped(c) == 1, "too big refused");
    CHECK(mc_cc608_push(c, big, MC_CC608_CAP) == MC_CC608_CAP, "fills exactly");
    CHECK(mc_cc608_push(c, big, 1) == 0 && mc_cc608_dropped(c) == 2, "full refused");
    mc_cc608_free(c);
    /* a pause (3.0.7): what waited before it is gone, the line on screen is erased, what came after it goes out */
    c = mc_cc608_new(25, 1);
    mc_cc608_push(c, a, 3); mc_cc608_mark(c); mc_cc608_push(c, a + 2, 1);
    mc_cc608_skip(c);
    static const uint16_t want[5] = {0x942C, 0x942C, 0x94AE, 0x94AE, 0xC1C2};
    for (int i = 0; i < 5; i++) CHECK(mc_cc608_next(c, t) == 1 && (t[1] << 8 | t[2]) == want[i], "pause: erase, then the new line");
    CHECK(mc_cc608_next(c, t) == 0 && mc_cc608_pending(c) == 0, "pause: nothing old left");
    mc_cc608_free(c);
    /* two threads: producer pushes 0..99999 in lines of 7, consumer sees them in order */
    shared = mc_cc608_new(1, 600000);        /* tiny fps: every call is a slot */
    pthread_t th; pthread_create(&th, NULL, consumer, NULL);
    uint16_t v = 0;
    while (v < 60000 - 7) { uint16_t l[7]; for (int i = 0; i < 7; i++) l[i] = (uint16_t)(v + i); if (mc_cc608_push(shared, l, 7)) v += 7; }
    while (v < 60000) { if (mc_cc608_push(shared, &v, 1)) v++; }
    pthread_join(th, NULL);
    CHECK(got == 60000, "threads in order");
    mc_cc608_free(shared);
    printf(fails ? "cc608: %d failed\n" : "cc608: OK\n", fails);
    return fails != 0;
}
