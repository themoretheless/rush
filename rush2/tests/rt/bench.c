// Speed of the runtime next to what C has. Cycles come from the counters of the thread, performance cores only;
// times of several threads from the clock. The machine may be busy with other work, so the smallest value of many short
// runs is what counts, the middle one shows how much was in the way.
#include "rt.h"
#include <dispatch/dispatch.h>
#include <pthread.h>
#include <stdatomic.h>
#include <sys/resource.h>

// Instructions and cycles on performance cores, then on efficiency cores. A run that was moved from one kind to
// the other in between tells nothing
int thread_selfcounts(int level, void *out, size_t bytes);
typedef struct { u64 fast_count, fast, slow_count, slow; } Counts;
static inline Counts counts(void) { Counts c = {0}; thread_selfcounts(2, &c, sizeof c); return c; }
static inline u64 between(Counts a, Counts b) { return a.slow == b.slow && b.fast > a.fast ? b.fast - a.fast : ~0ull; }
static inline u64 now(void) { u64 t; asm volatile("isb\n mrs %0, CNTVCT_EL0" : "=r"(t)); return t; }
static double ns_per_tick;
#define HIDE(x) asm volatile("" ::"r"(x) : "memory")
#define N 1000

// The best of many runs of N rounds, without the cost of the loop itself
#define CYCLES(runs, ...) ({ \
    u64 best_ = ~0ull; \
    for (int run_ = 0; run_ < (runs); run_++) { \
        Counts a_ = counts(); \
        for (int i = 0; i < N; i++) { __VA_ARGS__; } \
        u64 b_ = between(a_, counts()); \
        if (b_ < best_) best_ = b_; \
    } \
    (double)best_ / N - 1; })

static int by_value(const void *a, const void *b) { double x = *(double *)a, y = *(double *)b; return x < y ? -1 : x > y; }

static void line(const char *what, double value, const char *unit) { printf("%-72s %8.1f %s\n", what, value, unit); }
static void times(const char *what, double *t, int n, double each) {
    qsort(t, (size_t)n, sizeof *t, by_value);
    printf("%-72s %8.1f ns  (middle %.1f)\n", what, t[0] / each, t[n / 2] / each);
}

#define TIMES(what, runs, each, before, ...) do { \
    static double t_[runs]; \
    for (int run_ = 0; run_ < (runs); run_++) { \
        before; \
        u64 a_ = now(); \
        __VA_ARGS__; \
        t_[run_] = (double)(now() - a_) * ns_per_tick; \
    } \
    times(what, t_, runs, each); } while (0)

// ---- memory ----------------------------------------------------------------------------------------

// Between two readings of the counters: first many regions take their first chunk, then all are freed
static void halves(void) {
    enum { MANY = 30 };                 // as many small chunks fit into the cache of a thread
    u64 nothing = ~0ull, more = ~0ull, less = ~0ull;
    for (int run = 0; run < 20000; run++) {
        Region r[MANY] = {{0}};
        HIDE(r);
        Counts a = counts(), b = counts();
        for (int i = MANY - 1; i >= 0; i--) HIDE(rt_region_more(&r[i], 64, 16));
        Counts c = counts();
        for (int i = 0; i < MANY; i++) rt_region_free(&r[i]);
        Counts d = counts();
        if (between(a, b) < nothing) nothing = between(a, b);
        if (between(b, c) < more) more = between(b, c);
        if (between(c, d) < less) less = between(c, d);
    }
    line("  rt_region_more with a chunk from the cache of the thread", (double)(more - nothing) / MANY, "cycles");
    line("  rt_region_free of a region with one chunk", (double)(less - nothing) / MANY, "cycles");
}

static u64 same(u64 value) { return value; }

static void memory(void) {
    puts("Memory, one thread");
    line("a region with one chunk begins and ends", CYCLES(400, Region r = {0}; HIDE(&r); HIDE(rt_region_more(&r, 64, 16)); rt_region_free(&r)), "cycles");
    halves();
    line("malloc and free, 64 bytes", CYCLES(400, void *p = malloc(64); HIDE(p); free(p)), "cycles");
    line("malloc and free, 4096 bytes", CYCLES(400, void *p = malloc(4096); HIDE(p); free(p)), "cycles");
    Region r = {0};
    take(&r, 64);
    line("a round of a loop with one object: take, reset", CYCLES(400, HIDE(take(&r, 64)); rt_region_reset(&r)), "cycles");
    rt_region_free(&r);
    line("10 objects of 48 bytes in a region that ends", CYCLES(400, Region q = {0}; for (int k = 0; k < 10; k++) HIDE(take(&q, 48)); rt_region_free(&q)), "cycles");
    line("10 objects of 48 bytes with malloc and free", CYCLES(400, void *p[10]; for (int k = 0; k < 10; k++) { p[k] = malloc(48); HIDE(p[k]); } for (int k = 0; k < 10; k++) free(p[k])), "cycles");
    // Values of random sizes that are replaced in a region that lives long
    enum { LIVE = 1024 };
    static void *at[LIVE];
    static u64 size[LIVE];
    static struct { u32 which, size; } next[N];
    u64 seed = 3;
    for (int i = 0; i < N; i++) { next[i].which = dice(&seed) % LIVE; next[i].size = 16 + dice(&seed) % 500; }
    memset(&r, 0, sizeof r);
    for (int i = 0; i < LIVE; i++) at[i] = take(&r, size[i] = 16 + dice(&seed) % 500);
    line("replace one of 1024 values of 16 to 515 bytes: give, take", CYCLES(2000, u32 k = next[i].which; rt_region_give(&r, at[k], size[k]); at[k] = take(&r, size[k] = next[i].size)), "cycles");
    rt_region_free(&r);
    for (int i = 0; i < LIVE; i++) at[i] = malloc(size[i]);
    line("the same with malloc and free", CYCLES(2000, u32 k = next[i].which; free(at[k]); at[k] = malloc(size[k] = next[i].size)), "cycles");
    for (int i = 0; i < LIVE; i++) free(at[i]);
    // A list that grows by doubling, 8 bytes each time
    enum { LONG = 1000000 };
    TIMES("a list of 1 000 000 numbers grows, rt_region_grow, for each number", 200, LONG, , {
        Region g = {0};
        u64 *p = 0, cap = 0;
        for (u64 n = 0; n < LONG; n++) { if (n == cap) { u64 c = cap ? cap * 2 : 4; p = rt_region_grow(&g, p, cap * 8, c * 8); cap = c; } p[n] = n; }
        HIDE(p);
        rt_region_free(&g);
    });
    TIMES("the same with realloc", 200, LONG, , {
        u64 *p = 0, cap = 0;
        for (u64 n = 0; n < LONG; n++) { if (n == cap) { u64 c = cap ? cap * 2 : 4; p = realloc(p, c * 8); cap = c; } p[n] = n; }
        HIDE(p);
        free(p);
    });
    take(&r, 64);
    line("a resource is opened and closed: rt_region_close, rt_entry_end", CYCLES(400, rt_entry_end(rt_region_close(&r, same, 1))), "cycles");
    rt_region_free(&r);
    static Shared v = {.region = {.total = 1}};
    line("rt_lock and rt_unlock, nobody else", CYCLES(400, rt_lock(&v); rt_unlock(&v)), "cycles");
    pthread_mutex_t m = PTHREAD_MUTEX_INITIALIZER;
    line("pthread_mutex_lock and unlock, nobody else", CYCLES(400, pthread_mutex_lock(&m); pthread_mutex_unlock(&m)), "cycles");
    line("rt_lock_read and rt_unlock_read, nobody else", CYCLES(400, rt_lock_read(&v); rt_unlock_read(&v)), "cycles");
    pthread_rwlock_t w = PTHREAD_RWLOCK_INITIALIZER;
    line("pthread_rwlock_rdlock and unlock, nobody else", CYCLES(400, pthread_rwlock_rdlock(&w); pthread_rwlock_unlock(&w)), "cycles");
}

// ---- tasks ---------------------------------------------------------------------------------------------

static void nothing(void *env) {}
static void *nothing_thread(void *env) { return 0; }
static void empty(void *env, i64 from, i64 to) {}
static void empty_apply(void *env, size_t i) {}
static void mark(void *done) { atomic_store_explicit((atomic_int *)done, 1, memory_order_release); }

// A task for one of the two calls, as compiled code does it: record, arguments and result in the region of the task
typedef struct { i64 n, result; } Fib;
static i64 fib(i64 n) {
    if (n < 2) return n;
    Scope s;
    rt_scope_begin(&s, NEVER);
    extern void fib_task(void *);
    Task *t = rt_task_new();
    Fib *f = take(&t->region, sizeof(Fib));
    f->n = n - 1;
    t->fn = fib_task;
    t->env = f;
    rt_spawn(t);
    i64 b = fib(n - 2);
    rt_join(t);
    i64 a = f->result;
    rt_task_drop(t);
    rt_scope_end(&s);
    return a + b;
}
void fib_task(void *env) { Fib *f = env; f->result = fib(f->n); }

// The threads of the pool get the priority of this one, so that other programs are less in the way
static void urgent(void *env, i64 from, i64 to) {
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
    u64 t = now();
    while ((double)(now() - t) * ns_per_tick < 100000) {}
}

// The workers look for work for 30 microseconds after the last piece
static void awake(void) { for (int i = 0; i < 3; i++) rt_par(empty, 0, 100000, 1); }

static void tasks(void) {
    puts("Tasks");
    Task run = {0};
    line("rt_run of an empty function", CYCLES(300, rt_run(&run, nothing, 0)), "cycles");
    line("a scope without tasks begins and ends", CYCLES(400, Scope s; rt_scope_begin(&s, NEVER); HIDE(&s); rt_scope_end(&s)), "cycles");
    static Task t;
    TIMES("start a task and wait for it, workers awake", 3000, 100, awake(), for (int i = 0; i < 100; i++) { t.fn = nothing; rt_spawn(&t); rt_join(&t); });
    {
        // Until another thread has run it: this one does not wait with rt_join, which would run it here
        static double d[4000];
        static _Alignas(128) atomic_int done;
        for (int k = 0; k < 4000; k++) {
            if (k % 50 == 0) awake();
            atomic_store(&done, 0);
            t.fn = mark;
            t.env = &done;
            u64 a = now();
            rt_spawn(&t);
            while (atomic_load_explicit(&done, memory_order_acquire) == 0) {}
            d[k] = (double)(now() - a) * ns_per_tick;
            rt_join(&t);
        }
        times("start a task until another thread has run it, workers awake", d, 4000, 1);
    }
    TIMES("start 1000 tasks and wait for all, for each", 1000, 1000, awake(), {
        static Task many[1000];
        for (int i = 0; i < 1000; i++) { many[i].fn = nothing; rt_spawn(&many[i]); }
        for (int i = 999; i >= 0; i--) rt_join(&many[i]);
    });
    TIMES("make a task, start it, wait, give it back", 3000, 100, awake(), for (int i = 0; i < 100; i++) { Task *n = rt_task_new(); n->fn = nothing; rt_spawn(n); rt_join(n); rt_task_drop(n); });
    TIMES("start 1000 tasks nobody holds, end of the scope, for each", 1000, 1000, awake(), {
        Scope s;
        rt_scope_begin(&s, NEVER);
        for (int i = 0; i < 1000; i++) { Task *n = rt_task_new(); n->fn = nothing; rt_spawn(n); rt_task_drop(n); }
        rt_scope_end(&s);
    });
    TIMES("fib(20) with a task for every other call, for each of 10945 tasks", 300, 10945, awake(), if (fib(20) != 6765) failures++);
    dispatch_queue_t q = dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0);
    TIMES("GCD: dispatch_group_async_f and wait, one empty task", 2000, 1, , dispatch_group_t g = dispatch_group_create(); dispatch_group_async_f(g, q, 0, nothing); dispatch_group_wait(g, DISPATCH_TIME_FOREVER); dispatch_release(g));
    TIMES("pthread_create and pthread_join", 300, 1, , pthread_t th; pthread_create(&th, 0, nothing_thread, 0); pthread_join(th, 0));
}

// ---- loops ------------------------------------------------------------------------------------------------

typedef struct { double *out; int rounds; } Work;
static void even(void *env, i64 from, i64 to) {
    Work *w = env;
    for (i64 i = from; i < to; i++) {
        double x = (double)i;
        for (int k = 0; k < w->rounds; k++) x = x * 1.0000001 + 0.5;
        w->out[i] = x;
    }
}
static void uneven(void *env, i64 from, i64 to) {
    Work *w = env;
    for (i64 i = from; i < to; i++) {
        double x = (double)i;
        for (i64 k = 0; k < w->rounds * i / 512; k++) x = x * 1.0000001 + 0.5;
        w->out[i] = x;
    }
}
static void even_apply(void *env, size_t i) { even(env, (i64)i * 16, (i64)i * 16 + 16); }
static void uneven_apply(void *env, size_t i) { uneven(env, (i64)i * 16, (i64)i * 16 + 16); }

enum { MOST = 4096 };
static double out[MOST];

// Microseconds, the best of as many runs as fit into the given time. threads = 0: dispatch_apply
static double best_us(void (*fn)(void *, i64, i64), int rounds, i64 threads, double budget_ms) {
    Work w = {out, rounds};
    double best = 1e18;
    u64 begin = now();
    if (threads > 1) awake();
    for (int i = 0; i < 20000 && (i < 5 || (double)(now() - begin) * ns_per_tick < budget_ms * 1e6); i++) {
        u64 a = now();
        if (threads == 1) fn(&w, 0, MOST);
        else if (threads) rt_par_on(fn, &w, MOST, 1, threads);
        else dispatch_apply_f(MOST / 16, dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), &w, fn == even ? even_apply : uneven_apply);
        double t = (double)(now() - a) * ns_per_tick / 1e3;
        if (t < best) best = t;
    }
    return best;
}

static void loops(void) {
    i64 threads = rt_threads();
    printf("Loops, %lld threads\n", threads);
    TIMES("empty loop, 16 rounds for each thread, workers awake", 5000, 1, if (run_ % 100 == 0) awake(), rt_par(empty, 0, 16 * threads, 1));
    TIMES("empty loop, 1 000 000 rounds", 5000, 1, if (run_ % 100 == 0) awake(), rt_par(empty, 0, 1000000, 1));
    TIMES("GCD: dispatch_apply_f, 16 rounds for each thread", 5000, 1, , dispatch_apply_f(16 * (size_t)threads, dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), 0, empty_apply));
    TIMES("empty loop, workers asleep", 200, 1, usleep(2000), rt_par(empty, 0, 64, 1));
    printf("%-34s %10s %10s %8s %10s %8s\n", "4096 rounds, microseconds", "1 thread", "all", "faster", "GCD", "faster");
    for (int k = 0; k < 2; k++) for (int rounds = 1; rounds <= 1000; rounds *= 10) {
        void (*fn)(void *, i64, i64) = k ? uneven : even;
        double one = best_us(fn, rounds, 1, 200), all = best_us(fn, rounds, threads, 1000), gcd = best_us(fn, rounds, 0, 600);
        printf("%-7s %-26d %10.1f %10.1f %8.1f %10.1f %8.1f\n", k ? "uneven" : "even", rounds, one, all, one / all, gcd, one / gcd);
    }
    puts("even, 1000 steps in each round, by number of threads");
    double one = best_us(even, 1000, 1, 300);
    for (i64 n = 2; n <= threads; n += n < 12 ? 2 : 1) {
        double t = best_us(even, 1000, n, 1000);
        printf("%-34lld %10.1f %10.1f %8.1f\n", n, one, t, one / t);
    }
}

static double cpu_seconds(void) {
    struct rusage u;
    getrusage(RUSAGE_SELF, &u);
    return (double)(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + (double)(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6;
}

int main(void) {
    u64 frequency;
    asm volatile("mrs %0, CNTFRQ_EL0" : "=r"(frequency));
    ns_per_tick = 1e9 / (double)frequency;
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
    memory();
    for (int i = 0; i < 20; i++) rt_par(urgent, 0, rt_threads(), 1);
    tasks();
    loops();
    awake();
    usleep(1000);                       // the workers look for work a little longer
    double a = cpu_seconds();
    usleep(500000);
    line("processor time of an idle pool in 0.5 s", (cpu_seconds() - a) * 1e6, "microseconds");
    return 0;
}
