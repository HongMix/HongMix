/* 2.9.6: main-thread hang watchdog.
 *
 * A background thread signals a run-loop source on the main thread every interval; the main thread answers by
 * clearing the "ping sent" time. No answer for `threshold` = a hang. Then, in two stages:
 *  1. raw: every thread's PCs (mach thread_get_state + frame-pointer walk, one thread suspended at a time) and the
 *     binary image list (load address, UUID, path; kept up to date from _dyld_register_func_for_add_image) are
 *     written with write(2) and flushed. No dladdr, no malloc: a hang inside the loader (dlopen holding its lock)
 *     still leaves a file `atos` can read.
 *  2. symbols: dladdr on a helper thread. Over 1 s = abandoned (the raw file stays); the helper frees its own work
 *     if it ever finishes, and no new helper starts while one is stuck.
 * When main answers, the app gets the total length. Healthy cost: one wake-up per interval, one run-loop source fire
 * on main, no allocation. Counters are C11 atomics so the HTTP queue can read them while main is stuck.
 */
#include "mc_hang.h"
#include <CoreFoundation/CoreFoundation.h>
#include <mach/mach.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <pthread.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#if __has_include(<ptrauth.h>)
#include <ptrauth.h>
#endif

static _Atomic uint64_t ping_sent;      /* uptime ns of the unanswered ping, 0 = answered */
static _Atomic uint64_t answer_lag;     /* how long main took for the last answered ping (ns) */
static _Atomic uint64_t hang_count, hang_longest_ms;
static _Atomic int running, stop_flag;
static _Atomic int helpers_stuck;       /* abandoned symbol helpers still running */
static CFRunLoopSourceRef source;
static CFRunLoopRef main_loop;
static thread_act_t main_port;
static mc_hang_callback callback;
static uint32_t interval_ms_, threshold_ms_;
static char pending_dir_[1024], raw_path_[1100];

static inline uint64_t now_ns(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }   /* stops while asleep */

static void pong(void *info) {
    (void)info;
    uint64_t s = atomic_exchange(&ping_sent, 0);
    if (s) atomic_store(&answer_lag, now_ns() - s);
}

/* ---------------------------------------------------------------- binary images */

#define MAX_IMAGES 4096
typedef struct { uintptr_t load; uint8_t uuid[16]; const char *path; } image_t;
static image_t images[MAX_IMAGES];
static _Atomic int image_count;     /* published entries (load + uuid) */
static int image_named;             /* watchdog thread: entries whose path is filled in */

/* dyld calls this for every image already loaded (at registration) and every later one, serialized. Only reads the
 * header: no dladdr here (we're inside the loader). */
static void on_add_image(const struct mach_header *mh, intptr_t slide) {
    (void)slide;
    int n = atomic_load_explicit(&image_count, memory_order_relaxed);
    if (n >= MAX_IMAGES) return;
    image_t *im = &images[n];
    im->load = (uintptr_t)mh;
    im->path = NULL;
    memset(im->uuid, 0, sizeof im->uuid);
    if (mh->magic == MH_MAGIC_64) {
        const uint8_t *p = (const uint8_t *)mh + sizeof(struct mach_header_64);
        for (uint32_t i = 0; i < mh->ncmds; i++) {
            const struct load_command *lc = (const struct load_command *)p;
            if (lc->cmd == LC_UUID) { memcpy(im->uuid, ((const struct uuid_command *)lc)->uuid, 16); break; }
            if (lc->cmdsize == 0) break;
            p += lc->cmdsize;
        }
    }
    atomic_store_explicit(&image_count, n + 1, memory_order_release);
}

/* Watchdog thread while main is healthy (not during a hang): paths of new images. One atomic load when none. */
static void name_new_images(void) {
    int n = atomic_load_explicit(&image_count, memory_order_acquire);
    for (; image_named < n; image_named++) {
        Dl_info di;
        const char *p = dladdr((const void *)images[image_named].load, &di) && di.dli_fname ? strdup(di.dli_fname) : NULL;
        images[image_named].path = p ? p : "?";
    }
}

/* ---------------------------------------------------------------- stacks */

#define MAX_THREADS 512
#define MAX_FRAMES 64
static uintptr_t frames[MAX_THREADS][MAX_FRAMES];
static int nframes[MAX_THREADS];
typedef struct { char name[64]; int cpu; int state; int is_main; } tmeta_t;
static tmeta_t meta[MAX_THREADS];
static int nthreads, nthreads_all;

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

static const char *state_name(int s) {
    return s == TH_STATE_RUNNING ? "running" : s == TH_STATE_WAITING ? "waiting" : s == TH_STATE_STOPPED ? "stopped"
         : s == TH_STATE_UNINTERRUPTIBLE ? "uninterruptible" : s == TH_STATE_HALTED ? "halted" : "?";
}

/* Stage 1 (watchdog thread): PCs + thread names/states into the static arrays. No malloc, no dladdr. */
static void capture_raw(void) {
    nthreads = nthreads_all = 0;
    thread_act_array_t list = NULL;
    mach_msg_type_number_t count = 0;
    if (task_threads(mach_task_self(), &list, &count) != KERN_SUCCESS) return;   /* the kernel allocates the list */
    thread_act_t self = mach_thread_self();
    thread_act_t order[MAX_THREADS];
    int n = 0;
    for (mach_msg_type_number_t i = 0; i < count && n < MAX_THREADS; i++)   /* main first */
        if (list[i] == main_port) order[n++] = list[i];
    for (mach_msg_type_number_t i = 0; i < count && n < MAX_THREADS; i++)
        if (list[i] != main_port && list[i] != self) order[n++] = list[i];
    for (int k = 0; k < n; k++) {
        nframes[k] = 0;
        if (thread_suspend(order[k]) != KERN_SUCCESS) continue;
        nframes[k] = walk(order[k], frames[k], MAX_FRAMES);
        thread_resume(order[k]);
    }
    for (int k = 0; k < n; k++) {      /* all running again */
        tmeta_t *m = &meta[k];
        m->name[0] = 0;
        m->is_main = order[k] == main_port;
        pthread_t pt = pthread_from_mach_thread_np(order[k]);
        if (pt) pthread_getname_np(pt, m->name, sizeof m->name);
        thread_basic_info_data_t bi;
        mach_msg_type_number_t bc = THREAD_BASIC_INFO_COUNT;
        m->cpu = -1; m->state = 0;
        if (thread_info(order[k], THREAD_BASIC_INFO, (thread_info_t)&bi, &bc) == KERN_SUCCESS) {
            m->cpu = bi.cpu_usage * 100 / TH_USAGE_SCALE;
            m->state = bi.run_state;
        }
    }
    nthreads = n;
    nthreads_all = (int)count;
    for (mach_msg_type_number_t i = 0; i < count; i++) mach_port_deallocate(mach_task_self(), list[i]);
    vm_deallocate(mach_task_self(), (vm_address_t)list, count * sizeof(thread_act_t));
    mach_port_deallocate(mach_task_self(), self);
}

static void fdput(int fd, const char *fmt, ...) __attribute__((format(printf, 2, 3)));
static void fdput(int fd, const char *fmt, ...) {
    char line[1400];
    va_list ap;
    va_start(ap, fmt);
    int w = vsnprintf(line, sizeof line, fmt, ap);
    va_end(ap);
    if (w <= 0) return;
    size_t len = (size_t)w < sizeof line ? (size_t)w : sizeof line - 1;
    for (size_t off = 0; off < len;) {
        ssize_t r = write(fd, line + off, len - off);
        if (r < 0) { if (errno == EINTR) continue; return; }
        off += (size_t)r;
    }
}

static void mkdirs(const char *dir) {
    char p[1024];
    size_t n = strlen(dir);
    if (n >= sizeof p) return;
    memcpy(p, dir, n + 1);
    for (size_t i = 1; i <= n; i++)
        if (p[i] == '/' || p[i] == 0) { char c = p[i]; p[i] = 0; mkdir(p, 0755); p[i] = c; }
}

/* Stage 1b: the raw file, flushed to disk. Returns 1 when written. */
static int write_raw(uint64_t ms) {
    if (!raw_path_[0]) return 0;
    mkdirs(pending_dir_);
    int fd = open(raw_path_, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
    if (fd < 0) return 0;
    fdput(fd, "HongMix UI hang: the main thread hasn't answered for %llu ms. Raw stacks (no symbols).\n"
              "Symbolicate a frame: atos -o <image path> -l <load address> <address>\n\n", (unsigned long long)ms);
    fdput(fd, "Threads: %d (shown: %d)\n\n", nthreads_all, nthreads);
    for (int k = 0; k < nthreads; k++) {
        const tmeta_t *m = &meta[k];
        fdput(fd, "Thread %d%s%s%s  [%s, cpu %d%%]\n", k, m->is_main ? " (main)" : "", m->name[0] ? "  " : "", m->name,
              state_name(m->state), m->cpu);
        for (int f = 0; f < nframes[k]; f++) fdput(fd, "  %2d  0x%016lx\n", f, (unsigned long)frames[k][f]);
        fdput(fd, "\n");
    }
    int ni = atomic_load_explicit(&image_count, memory_order_acquire);
    fdput(fd, "Binary images: %d\n", ni);
    for (int i = 0; i < ni; i++) {
        const uint8_t *u = images[i].uuid;
        /* a path not looked up yet (loaded during the hang) stays "?": the UUID still identifies it */
        const char *path = i < image_named && images[i].path ? images[i].path : "?";
        fdput(fd, "0x%016lx <%02X%02X%02X%02X-%02X%02X-%02X%02X-%02X%02X-%02X%02X%02X%02X%02X%02X> %s\n",
              (unsigned long)images[i].load, u[0], u[1], u[2], u[3], u[4], u[5], u[6], u[7], u[8], u[9], u[10], u[11],
              u[12], u[13], u[14], u[15], path);
    }
    fsync(fd);
    close(fd);
    return 1;
}

/* ---------------------------------------------------------------- stage 2: symbols on a helper thread */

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

typedef struct {
    _Atomic int state;                  /* 0 working, 1 done, 2 abandoned by the watchdog */
    int n, all;
    uintptr_t frames[MAX_THREADS][MAX_FRAMES];
    int nframes[MAX_THREADS];
    tmeta_t meta[MAX_THREADS];
    char *out;
} job_t;

static void *symbolicate(void *arg) {
    job_t *j = arg;
    pthread_setname_np("HongMix.hangSymbols");
    buf_t b = {0};
    put(&b, "Threads: %d (shown: %d)\n\n", j->all, j->n);
    for (int k = 0; k < j->n; k++) {
        const tmeta_t *m = &j->meta[k];
        put(&b, "Thread %d%s%s%s  [%s, cpu %d%%]\n", k, m->is_main ? " (main)" : "", m->name[0] ? "  " : "", m->name,
            state_name(m->state), m->cpu);
        for (int f = 0; f < j->nframes[k]; f++) {
            uintptr_t a = j->frames[k][f];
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
    j->out = b.p;
    int expect = 0;
    if (!atomic_compare_exchange_strong(&j->state, &expect, 1)) {   /* abandoned: nobody waits, clean up */
        free(j->out);
        free(j);
        atomic_fetch_sub(&helpers_stuck, 1);
    }
    return NULL;
}

/* Up to 1 s for symbols. Returns malloc'd text or NULL. */
static char *symbols_within_1s(void) {
    if (atomic_load(&helpers_stuck) > 0) return NULL;   /* the last one never came back: the loader is still stuck */
    job_t *j = malloc(sizeof *j);
    if (!j) return NULL;
    atomic_init(&j->state, 0);
    j->n = nthreads; j->all = nthreads_all; j->out = NULL;
    memcpy(j->frames, frames, sizeof(uintptr_t) * MAX_FRAMES * (size_t)nthreads);
    memcpy(j->nframes, nframes, sizeof(int) * (size_t)nthreads);
    memcpy(j->meta, meta, sizeof(tmeta_t) * (size_t)nthreads);
    pthread_attr_t a;
    pthread_attr_init(&a);
    pthread_attr_setdetachstate(&a, PTHREAD_CREATE_DETACHED);
    pthread_t th;
    int ok = pthread_create(&th, &a, symbolicate, j) == 0;
    pthread_attr_destroy(&a);
    if (!ok) { free(j); return NULL; }
    const struct timespec step = { 0, 10 * 1000000l };
    for (int i = 0; i < 100; i++) {
        if (atomic_load(&j->state) == 1) { char *out = j->out; free(j); return out; }
        nanosleep(&step, NULL);
    }
    int expect = 0;
    if (atomic_compare_exchange_strong(&j->state, &expect, 2)) { atomic_fetch_add(&helpers_stuck, 1); return NULL; }
    char *out = j->out;                  /* finished just now */
    free(j);
    return out;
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
            if (callback) callback(0, ms, NULL, NULL);
        }
        if (sent == 0) {
            if (!in_hang) name_new_images();                 /* healthy: dladdr is safe here */
            atomic_store(&ping_sent, now);
            CFRunLoopSourceSignal(source);
            CFRunLoopWakeUp(main_loop);
        } else if (!in_hang && now - sent >= thr) {
            in_hang = 1;
            atomic_fetch_add(&hang_count, 1);
            uint64_t ms = (now_ns() - sent) / 1000000ull;
            capture_raw();
            int raw = write_raw(ms);
            char *sym = symbols_within_1s();
            if (callback) callback(1, ms, raw ? raw_path_ : NULL, sym);
            free(sym);
        }
        nanosleep(&tick, NULL);
    }
    atomic_store(&running, 0);
    return NULL;
}

void mc_hang_start(uint32_t interval_ms, uint32_t threshold_ms, const char *pending_dir, mc_hang_callback cb) {
    if (atomic_load(&running) || !pthread_main_np()) return;
    interval_ms_ = interval_ms ? interval_ms : 500;
    threshold_ms_ = threshold_ms ? threshold_ms : 2000;
    callback = cb;
    pending_dir_[0] = raw_path_[0] = 0;
    if (pending_dir && strlen(pending_dir) < sizeof pending_dir_ - 1) {
        strlcpy(pending_dir_, pending_dir, sizeof pending_dir_);
        snprintf(raw_path_, sizeof raw_path_, "%s/uiHang-pending-raw.txt", pending_dir_);
    }
    main_port = pthread_mach_thread_np(pthread_self());
    main_loop = CFRunLoopGetMain();
    static int registered;
    if (!registered) { registered = 1; _dyld_register_func_for_add_image(on_add_image); }   /* also lists the loaded ones */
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

/* 3.0.1: output heartbeat (render thread writes, anyone reads; no lock so a stuck main can't block either side). */
static _Atomic uint64_t render_frames, render_dropped, render_last_ns;
void mc_hang_note_render(uint64_t dropped) {
    atomic_fetch_add_explicit(&render_frames, 1, memory_order_relaxed);
    atomic_store_explicit(&render_dropped, dropped, memory_order_relaxed);
    atomic_store_explicit(&render_last_ns, now_ns(), memory_order_relaxed);
}
uint64_t mc_hang_render_frames(void) { return atomic_load_explicit(&render_frames, memory_order_relaxed); }
uint64_t mc_hang_render_dropped(void) { return atomic_load_explicit(&render_dropped, memory_order_relaxed); }
uint64_t mc_hang_render_age_ms(void) {
    uint64_t t = atomic_load_explicit(&render_last_ns, memory_order_relaxed);
    if (!t) return UINT64_MAX;
    uint64_t n = now_ns();
    return n > t ? (n - t) / 1000000 : 0;
}
static _Atomic uint64_t render_fps_milli;
void mc_hang_set_render_fps(double fps) { atomic_store_explicit(&render_fps_milli, (uint64_t)(fps > 0 ? fps * 1000.0 : 0), memory_order_relaxed); }
double mc_hang_render_fps(void) { return (double)atomic_load_explicit(&render_fps_milli, memory_order_relaxed) / 1000.0; }
