/* 3.0.2: the room kept on a short disk: what is written a second decides, never less than before.
   cc -I Sources/Core tests/replay_room_test.c … (tests/replay-room.sh) */
#include "../Sources/Core/mc_replay.c"
static int bad;
#define CHECK(c, ...) do { int ok_ = (c); printf("%s ", ok_ ? "PASS" : "FAIL"); printf(__VA_ARGS__); puts(""); bad += !ok_; } while (0)
static void run(const char *name, int64_t mb, int64_t del_mb, int seconds, int64_t room_mb, int64_t last_mb) {
    mc_replay_store st; memset(&st, 0, sizeof st);
    pthread_mutex_init(&st.lock, NULL); pthread_mutex_init(&st.t_lock, NULL);
    st.protect_from = 0; st.last_free = st.free_bytes = -1; st.dir = "/";
    int64_t f = 200000000000LL;
    for (int i = 0; i <= seconds; i++) {
        mc_replay_debug_room(0, f); st.free_ns = 0; ask_free(&st);
        f += (del_mb - mb) * 1000000; st.t_gone += del_mb * 1000000;
    }
    int64_t r = trash_room(&st) / 1000000, l = free_last(&st) / 1000000;
    CHECK(llabs(r - room_mb) <= room_mb / 50 + 1 && llabs(l - last_mb) <= last_mb / 50 + 1, "%s: %lld MB/s written, %lld MB/s deleted: room %lld MB, last %lld MB", name, (long long)mb, (long long)del_mb, (long long)r, (long long)l);
}
int main(void) {
    run("nothing written", 0, 0, 60, 6000, 3000);
    run("4 cameras HEVC, full", 25, 25, 60, 6000, 3000);
    run("4 cameras ProRes LT, full, and recordings", 112, 102, 60, 6000, 3000);
    run("4 cameras ProRes 422", 147, 0, 60, 6000, 3029);
    run("faster", 400, 100, 60, 12800, 4800);
    run("very fast", 1000, 0, 60, 29000, 9000);
    run("10 s in", 400, 0, 10, 2000 + 400 * 27 * 65 / 100, 3834);
    mc_replay_store st; memset(&st, 0, sizeof st);
    CHECK(trash_room(&st) == 6000000000LL && free_last(&st) == 3000000000LL, "not measured yet: 6 GB and 3 GB as before");
    return bad != 0;
}
