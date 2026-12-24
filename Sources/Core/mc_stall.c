#include "mc_stall.h"
#include <dlfcn.h>
#include <fcntl.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <mach/thread_policy.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#define BUF (24 << 20)
#define DEPTH 48
static _Atomic int g_on, g_stopped;
static _Atomic uint64_t g_began;              /* mach time, 0 = between two pictures */
static _Atomic double g_busy;
static char *g_buf; static size_t g_len; static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;
static uint64_t g_cpu0; static mach_port_t g_render;

static double tick_ms(void) { static double k; if (!k) { mach_timebase_info_data_t b; mach_timebase_info(&b); k = (double)b.numer / b.denom / 1e6; } return k; }
static double ms(uint64_t t) { return (double)t * tick_ms(); }
static void say(const char *f, ...) {
    pthread_mutex_lock(&g_lock);
    if (g_buf && g_len < BUF - 4096) { va_list a; va_start(a, f); int n = vsnprintf(g_buf + g_len, 4096, f, a); va_end(a); if (n > 0) g_len += (size_t)(n < 4096 ? n : 4095); }
    pthread_mutex_unlock(&g_lock);
}
static void pages(const char *when) {
    task_events_info_data_t e; mach_msg_type_number_t c = TASK_EVENTS_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_EVENTS_INFO, (task_info_t)&e, &c) == KERN_SUCCESS) say("pages %s faults=%d pageins=%d switches=%d\n", when, e.faults, e.pageins, e.csw);
}
static void stack(thread_t t) {
#if defined(__arm64__)
    arm_thread_state64_t s; mach_msg_type_number_t c = ARM_THREAD_STATE64_COUNT;
    if (thread_get_state(t, ARM_THREAD_STATE64, (thread_state_t)&s, &c) != KERN_SUCCESS) return;
    uint64_t pc = arm_thread_state64_get_pc(s), lr = arm_thread_state64_get_lr(s), fp = arm_thread_state64_get_fp(s); const uint64_t mask = 0x7fffffffffffULL;
    say("  %llx %llx", pc & mask, lr & mask);
    for (int i = 0; i < DEPTH && fp && !(fp & 7); i++) {              /* read through the kernel: a stack that changes meanwhile cannot crash us */
        uint64_t two[2]; vm_size_t n = 0;
        if (vm_read_overwrite(mach_task_self(), (vm_address_t)(fp & mask), 16, (vm_address_t)two, &n) != KERN_SUCCESS || n != 16) break;
        if (!two[1]) break;
        say(" %llx", two[1] & mask);
        if ((two[0] & mask) <= (fp & mask)) break;
        fp = two[0];
    }
    say("\n");
#endif
}
static void threads(int all) {
    thread_act_array_t l; mach_msg_type_number_t n = 0; thread_t me = pthread_mach_thread_np(pthread_self());
    if (task_threads(mach_task_self(), &l, &n) != KERN_SUCCESS) return;
    for (mach_msg_type_number_t i = 0; i < n; i++) {
        if (l[i] != me && (all || l[i] == g_render)) {
            thread_extended_info_data_t x; mach_msg_type_number_t c = THREAD_EXTENDED_INFO_COUNT; static const char *st[] = { "?", "running", "stopped", "waiting", "uninterruptible", "halted" };
            if (thread_info(l[i], THREAD_EXTENDED_INFO, (thread_info_t)&x, &c) == KERN_SUCCESS)
                say(" thread %u%s \"%.63s\" %s priority %d cpu %.1f ms\n", l[i], l[i] == g_render ? " RENDER" : "", x.pth_name, x.pth_run_state >= 1 && x.pth_run_state <= 5 ? st[x.pth_run_state] : "?", x.pth_curpri, (x.pth_user_time + x.pth_system_time) / 1e6);
            stack(l[i]);
        }
        mach_port_deallocate(mach_task_self(), l[i]);
    }
    vm_deallocate(mach_task_self(), (vm_address_t)l, n * sizeof *l);
}
static void *watch(void *u) {
    (void)u; pthread_setname_np("QC stall watch"); const uint64_t step = (uint64_t)(1 / tick_ms());
    thread_time_constraint_policy_data_t p = { (uint32_t)step, (uint32_t)(step / 5), (uint32_t)(step / 2), 1 };
    thread_policy_set(pthread_mach_thread_np(pthread_self()), THREAD_TIME_CONSTRAINT_POLICY, (thread_policy_t)&p, THREAD_TIME_CONSTRAINT_POLICY_COUNT);
    uint64_t next = mach_absolute_time(), seen = 0, last = 0; int n = 0;
    while (atomic_load(&g_on)) {
        next += step; mach_wait_until(next); uint64_t now = mach_absolute_time();
        if (now > next && ms(now - next) > 4) { say("WATCHER-LATE at %.3f by %.1f ms\n", ms(now) / 1e3, ms(now - next)); }
        if (now > next) next = now;
        uint64_t b = atomic_load(&g_began);
        if (!b || now < b || ms(now - b) < 12) continue;
        if (b != seen) { seen = b; n = 0; last = 0; }
        if (n >= 12 || (last && ms(now - last) < 5)) continue;
        last = now; say("SAMPLE at %.3f, %.1f ms into the picture\n", ms(now) / 1e3, ms(now - b)); if (!n) pages("first sample"); threads(n % 4 == 0); n++;
        next = mach_absolute_time();
    }
    atomic_store(&g_stopped, 1);
    return NULL;
}
void mc_stall_start(void) {
    if (atomic_load(&g_on)) return;
    pthread_mutex_lock(&g_lock); if (!g_buf) g_buf = (char *)malloc(BUF); g_len = 0; pthread_mutex_unlock(&g_lock);
    if (!g_buf) return;
    memset(g_buf, 0, BUF);                    /* its pages now, not during a stall */
    atomic_store(&g_stopped, 0); atomic_store(&g_on, 1); say("start at %.3f\n", ms(mach_absolute_time()) / 1e3); pages("start");
    pthread_t t; if (pthread_create(&t, NULL, watch, NULL)) atomic_store(&g_on, 0); else pthread_detach(t);
}
void mc_stall_begin(void) {
    if (!atomic_load_explicit(&g_on, memory_order_relaxed)) return;
    if (!g_render) g_render = pthread_mach_thread_np(pthread_self());
    g_cpu0 = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID); atomic_store(&g_began, mach_absolute_time());
    double b = atomic_exchange(&g_busy, 0);
    if (b > 0) { usleep((useconds_t)(b * 500)); uint64_t e = mach_absolute_time(); while (ms(mach_absolute_time() - e) < b / 2) {} }
}
void mc_stall_end(void) {
    uint64_t b = atomic_exchange(&g_began, 0);
    if (!b) return;
    double d = ms(mach_absolute_time() - b);
    if (d > 12 && atomic_load(&g_on)) { say("SLOW-PICTURE ended at %.3f, took %.1f ms, of it working %.1f ms\n", ms(mach_absolute_time()) / 1e3, d, (clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - g_cpu0) / 1e6); pages("end"); }
}
void mc_stall_woke(uint64_t wanted) {
    if (!atomic_load_explicit(&g_on, memory_order_relaxed)) return;
    uint64_t now = mach_absolute_time();
    if (now > wanted && ms(now - wanted) > 4) say("RENDER-WOKE-LATE at %.3f by %.1f ms\n", ms(now) / 1e3, ms(now - wanted));
}
void mc_stall_busy(double v) { atomic_store(&g_busy, v); }
int mc_stall_dump(const char *path) {
    if (!atomic_load(&g_on)) return -1;
    atomic_store(&g_on, 0); for (int i = 0; i < 200 && !atomic_load(&g_stopped); i++) usleep(5000);
    FILE *f = fopen(path, "w"); if (!f) return -1;
    pthread_mutex_lock(&g_lock);
    for (char *l = g_buf, *e; l && *l && l < g_buf + g_len; l = e + 1) {      /* addresses become names here, not during a stall */
        if (!(e = strchr(l, '\n'))) break;
        *e = 0;
        if (strncmp(l, "  ", 2)) { fprintf(f, "%s\n", l); continue; }
        for (char *q = l, *r;;) {
            uint64_t a = strtoull(q, &r, 16); Dl_info d;
            if (r == q) break;
            q = r; if (!a) continue;
            if (dladdr((void *)(uintptr_t)a, &d) && d.dli_fname) { const char *s = strrchr(d.dli_fname, '/'); fprintf(f, "    %s +0x%llx %s\n", s ? s + 1 : d.dli_fname, a - (uint64_t)(uintptr_t)d.dli_fbase, d.dli_sname ? d.dli_sname : ""); }
            else fprintf(f, "    0x%llx\n", a);
        }
    }
    g_len = 0; pthread_mutex_unlock(&g_lock); fclose(f);
    return 0;
}
