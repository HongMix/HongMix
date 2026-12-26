#include "mc_util.h"
/* Replay's disk answers nothing for this long: reads and writes (and, after 3.0.4, opening a file). */
void test_block(int ms) { __atomic_store_n(&mc_qc_block_until[2], mc_now_us() + (int64_t)ms * 1000, __ATOMIC_RELAXED); }
