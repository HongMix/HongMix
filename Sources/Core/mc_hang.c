/* 2.9.6: main-thread hang watchdog.
 *
 * A background thread signals a run-loop source on the main thread every interval; the main thread answers by
 * clearing the "ping sent" time. No answer for `threshold` = a hang: every thread's stack is taken in-process
 * (mach thread_get_state + frame-pointer walk, one thread suspended at a time, symbols via dladdr after all are
 * running again) and handed to the app, which writes a "UI hang" incident. When main answers, the app gets the
 * total length. Healthy cost: one wake-up per interval, one run-loop source fire on main, no allocation.
 * Counters are C11 atomics so the HTTP queue can read them while main is stuck (/api/ping-bg).
 */
#include "mc_hang.h"
#include <CoreFoundation/CoreFoundation.h>
#include <mach/mach.h>
#include <pthread.h>
#include <dlfcn.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#if __has_include(<ptrauth.h>)
#include <ptrauth.h>
#endif

static _Atomic uint64_t ping_sent;      /* uptime ns of the unanswered ping, 0 = answered */
static _Atomic uint64_t answer_lag;     /* how long main took for the last answered ping (ns) */
static _Atomic uint64_t hang_count, hang_longest_ms;
static _Atomic int running, stop_flag;
static CFRunLoopSourceRef source;
static CFRunLoopRef main_loop;
static thread_act_t main_port;
static mc_hang_callback callback;
static uint32_t interval_ms_, threshold_ms_;

static inline uint64_t now_ns(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }   /* stops while asleep */

static void pong(void *info) {
    (void)info;
    uint64_t s = atomic_exchange(&ping_sent, 0);
    if (s) atomic_store(&answer_lag, now_ns() - s);
}

/* ---------------------------------------------------------------- stacks */

#define MAX_THREADS 512
#define MAX_FRAMES 64
static uintptr_t frames[MAX_THREADS][MAX_FRAMES];
static int nframes[MAX_THREADS];

static inline uintptr_t strip(uintptr_t p) {
#if __has_feature(ptrauth_calls)
    return (uintptr_t)ptrauth_strip((void *)p, ptrauth_key_return_address);
#else
    return p;
#endif
}

/* The thread is suspended: no malloc, no locks here (it may hold them). Memory is read with vm_read_overwrite,
 * which fails instead of crashing on a bad frame pointer. */
static int walk(thread_act_t t, uintptr_t *out, int max) {
    uintptr_t pc, fp, lr = 0;
#if defined(__arm64__)
    arm_thread_state64_t st;
    mach_msg_type_number_t c = ARM_THREAD_STATE64_COUNT;
    if (thread_get_state(t, ARM_THREAD_STATE64, (thread_state_t)&st, &c) != KERN_SUCCESS) return 0;
    pc = strip((uintptr_t)arm_thread_state64_get_pc(st));
    fp = (uintptr_t)arm_thread_state64_get_fp(st);
    lr = strip((uintptr_t)arm_thread_state64_get_lr(st));
#elif defined(__x86_64__)
    x86_thread_state64_t st;
    mach_msg_type_number_t c = x86_THREAD_STATE64_COUNT;
    if (thread_get_state(t, x86_THREAD_STATE64, (thread_state_t)&st, &c) != KERN_SUCCESS) return 0;
    pc = (uintptr_t)st.__rip;
    fp = (uintptr_t)st.__rbp;
#else
    return 0;
#endif
    int n = 0;
    out[n++] = pc;
    int lr_pending = lr != 0;   /* a leaf (e.g. a mach trap) hasn't pushed a frame: its caller is only in lr */
    while (n < max && fp && (fp & 0xF) == 0) {
        uintptr_t pair[2];
        vm_size_t got = 0;
        if (vm_read_overwrite(mach_task_self(), (vm_address_t)fp, sizeof pair, (vm_address_t)pair, &got) != KERN_SUCCESS
            || got != sizeof pair) break;
        uintptr_t ret = strip(pair[1]);
        if (lr_pending) {
            lr_pending = 0;
            if (lr != ret && n < max) out[n++] = lr;
            if (n >= max) break;
        }
        if (!ret) break;
        out[n++] = ret;
        if (pair[0] <= fp) break;   /* the stack grows down: callers live higher */
        fp = pair[0];
    }
    if (lr_pending && n < max) out[n++] = lr;
    return n;
}

typedef struct { char *p; size_t len, cap; } buf_t;

static void put(buf_t *b, const char *fmt, ...) __attribute__((format(printf, 2, 3)));
static void put(buf_t *b, const char *fmt, ...) {
    va_list ap;
    for (;;) {
        size_t room = b->cap - b->len;
        va_start(ap, fmt);
        int w = vsnprintf(b->p ? b->p + b->len : NULL, b->p ? room : 0, fmt, ap);
        va_end(ap);
        if (w < 0) return;
        if (b->p && (size_t)w < room) { b->len += (size_t)w; return; }
        size_t cap = b->cap ? b->cap * 2 : 65536;
        while (cap - b->len <= (size_t)w) cap *= 2;
        char *np = realloc(b->p, cap);
        if (!np) return;
        b->p = np; b->cap = cap;
    }
}

/* Every thread's stack as text, main first. Caller frees. */
static char *capture(void) {
    thread_act_array_t list = NULL;
    mach_msg_type_number_t count = 0;
    if (task_threads(mach_task_self(), &list, &count) != KERN_SUCCESS) return NULL;
    thread_act_t self = mach_thread_self();
    int order[MAX_THREADS], n = 0;
    for (mach_msg_type_number_t i = 0; i < count && n < MAX_THREADS; i++)   /* main first */
        if (list[i] == main_port) order[n++] = (int)i;
    for (mach_msg_type_number_t i = 0; i < count && n < MAX_THREADS; i++)
        if (list[i] != main_port && list[i] != self) order[n++] = (int)i;
    for (int k = 0; k < n; k++) {
        thread_act_t t = list[order[k]];
        nframes[k] = 0;
        if (thread_suspend(t) != KERN_SUCCESS) continue;
        nframes[k] = walk(t, frames[k], MAX_FRAMES);
        thread_resume(t);
    }
    /* everything runs again: now allocate, take the loader lock (dladdr), read names */
    buf_t b = {0};
    put(&b, "Threads: %u (shown: %d)\n\n", count, n);
    for (int k = 0; k < n; k++) {
        thread_act_t t = list[order[k]];
        char name[96] = "";
        pthread_t pt = pthread_from_mach_thread_np(t);
        if (pt) pthread_getname_np(pt, name, sizeof name);
        thread_basic_info_data_t bi;
        mach_msg_type_number_t bc = THREAD_BASIC_INFO_COUNT;
        int cpu = -1, state = 0;
        if (thread_info(t, THREAD_BASIC_INFO, (thread_info_t)&bi, &bc) == KERN_SUCCESS) {
            cpu = bi.cpu_usage * 100 / TH_USAGE_SCALE;
            state = bi.run_state;
        }
        const char *st = state == TH_STATE_RUNNING ? "running" : state == TH_STATE_WAITING ? "waiting"
                       : state == TH_STATE_STOPPED ? "stopped" : state == TH_STATE_UNINTERRUPTIBLE ? "uninterruptible"
                       : state == TH_STATE_HALTED ? "halted" : "?";
        put(&b, "Thread %d%s%s%s  [%s, cpu %d%%]\n", k, t == main_port ? " (main)" : "",
            name[0] ? "  " : "", name, st, cpu);
        for (int f = 0; f < nframes[k]; f++) {
            uintptr_t a = frames[k][f];
            Dl_info di;
            /* a return address points after the call: look up a - 1 so the caller's own symbol is found */
            if (dladdr((const void *)(f == 0 ? a : a - 1), &di) && di.dli_fname) {
                const char *img = strrchr(di.dli_fname, '/');
                img = img ? img + 1 : di.dli_fname;
                if (di.dli_sname)
                    put(&b, "  %2d  %-32s 0x%016lx %s + %lu\n", f, img, (unsigned long)a, di.dli_sname,
                        (unsigned long)(a - (uintptr_t)di.dli_saddr));
                else
                    put(&b, "  %2d  %-32s 0x%016lx (%s + %lu)\n", f, img, (unsigned long)a, img,
                        (unsigned long)(a - (uintptr_t)di.dli_fbase));
            } else {
                put(&b, "  %2d  %-32s 0x%016lx\n", f, "???", (unsigned long)a);
            }
        }
        put(&b, "\n");
    }
    for (mach_msg_type_number_t i = 0; i < count; i++) mach_port_deallocate(mach_task_self(), list[i]);
    vm_deallocate(mach_task_self(), (vm_address_t)list, count * sizeof(thread_act_t));
    mach_port_deallocate(mach_task_self(), self);
    return b.p;
}

/* ---------------------------------------------------------------- watchdog thread */

static void *watch(void *arg) {
    (void)arg;
    pthread_setname_np("HongMix.hangWatchdog");
    const uint64_t thr = (uint64_t)threshold_ms_ * 1000000ull;
    const struct timespec tick = { interval_ms_ / 1000, (long)(interval_ms_ % 1000) * 1000000l };
    int in_hang = 0;
    while (!atomic_load(&stop_flag)) {
        uint64_t now = now_ns();
        uint64_t sent = atomic_load(&ping_sent);
        if (in_hang && sent == 0) {                          /* main answered: the hang is over */
            in_hang = 0;
            uint64_t ms = atomic_load(&answer_lag) / 1000000ull;
            uint64_t old = atomic_load(&hang_longest_ms);
            while (ms > old && !atomic_compare_exchange_weak(&hang_longest_ms, &old, ms)) {}
            if (callback) callback(0, ms, NULL);
        }
        if (sent == 0) {
            atomic_store(&ping_sent, now);
            CFRunLoopSourceSignal(source);
            CFRunLoopWakeUp(main_loop);
        } else if (!in_hang && now - sent >= thr) {
            in_hang = 1;
            atomic_fetch_add(&hang_count, 1);
            char *stacks = capture();
            if (callback) callback(1, (now_ns() - sent) / 1000000ull, stacks ? stacks : "(no stacks)\n");
            free(stacks);
        }
        nanosleep(&tick, NULL);
    }
    atomic_store(&running, 0);
    return NULL;
}

void mc_hang_start(uint32_t interval_ms, uint32_t threshold_ms, mc_hang_callback cb) {
    if (atomic_load(&running) || !pthread_main_np()) return;
    interval_ms_ = interval_ms ? interval_ms : 500;
    threshold_ms_ = threshold_ms ? threshold_ms : 2000;
    callback = cb;
    main_port = pthread_mach_thread_np(pthread_self());
    main_loop = CFRunLoopGetMain();
    if (!source) {
        CFRunLoopSourceContext ctx = {0};
        ctx.perform = pong;
        source = CFRunLoopSourceCreate(kCFAllocatorDefault, 0, &ctx);
        CFRunLoopAddSource(main_loop, source, kCFRunLoopCommonModes);   /* the modes the main queue runs in */
    }
    atomic_store(&ping_sent, 0);
    atomic_store(&stop_flag, 0);
    atomic_store(&running, 1);
    pthread_attr_t a;
    pthread_attr_init(&a);
    pthread_attr_setdetachstate(&a, PTHREAD_CREATE_DETACHED);
    pthread_attr_set_qos_class_np(&a, QOS_CLASS_USER_INITIATED, 0);
    pthread_t th;
    if (pthread_create(&th, &a, watch, NULL) != 0) atomic_store(&running, 0);
    pthread_attr_destroy(&a);
}

void mc_hang_stop(void) { atomic_store(&stop_flag, 1); }

uint64_t mc_hang_count(void) { return atomic_load(&hang_count); }
uint64_t mc_hang_longest_ms(void) { return atomic_load(&hang_longest_ms); }
uint64_t mc_hang_current_ms(void) {
    uint64_t s = atomic_load(&ping_sent);
    if (!s) return 0;
    uint64_t n = now_ns();
    return n > s ? (n - s) / 1000000ull : 0;
}
int mc_hang_running(void) { return atomic_load(&running) && !atomic_load(&stop_flag); }
