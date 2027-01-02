// Tasks and parallel loops. ROUNDS shortens or lengthens the random part: tests/rt/run.sh runs this file also with
// a runtime that yields at random at the places where the order of steps matters.
#include "rt.h"
// runtime/system.inc defines a stable error ABI even on Linux.
enum { RUSH_ECANCELED = 89 };
#include <pthread.h>
#include <stdatomic.h>

extern const char code_info[];
void code_start_down(void *), code_loop(void *), code_main(void *), code_call(void *);

static int scale = 10;                  // of the random part, 10 = usual

// Threads of the pool give back what they keep before they sleep, and the sum is not exact while they do so
static void nothing_left(const char *where) {
    u64 left = 1;
    for (int i = 0; i < 2000 && (left = rt_memory(2)) != 0; i++) usleep(100);
    if (left) { failures++; fprintf(stderr, "%s: %llu bytes are still in use\n", where, left); }
}

// ---- loops -------------------------------------------------------------------------------------------

typedef struct { atomic_uchar *seen; i64 n, grain; int uneven; atomic_int wrong; atomic_llong rounds; } Cover;

static void cover(void *env, i64 from, i64 to) {
    Cover *c = env;
    if (from < 0 || from >= to || to > c->n || from % (c->grain < 1 ? 1 : c->grain)) atomic_fetch_add(&c->wrong, 1);
    if (to != c->n && c->grain > 1 && to % c->grain) atomic_fetch_add(&c->wrong, 1);
    i64 worker = rt_worker();
    if (worker < 0 || worker >= rt_threads()) atomic_fetch_add(&c->wrong, 1);
    for (i64 i = from; i < to; i++) {
        if (atomic_fetch_add_explicit(&c->seen[i], 1, memory_order_relaxed)) atomic_fetch_add(&c->wrong, 1);
        if (c->uneven) spin((u64)(i * 2654435761u >> 7) % (u64)c->uneven);
    }
    atomic_fetch_add(&c->rounds, to - from);
}

static void cover_once(i64 n, i64 grain, int uneven, i64 threads) {
    Cover c = {.seen = calloc((size_t)n + 1, 1), .n = n, .grain = grain, .uneven = uneven};
    if (threads < 0) rt_par(cover, &c, n, grain); else rt_par_on(cover, &c, n, grain, threads);
    SAME(c.wrong, 0);
    SAME(c.rounds, n < 0 ? 0 : n);
    free(c.seen);
}

static void test_cover(void) {
    static const i64 sizes[] = {0, 1, 2, 3, 7, 16, 63, 64, 65, 100, 1000, 4097, 100000};
    static const i64 grains[] = {-5, 0, 1, 2, 3, 16, 64, 1000, 16384, INT64_MAX};
    for (size_t i = 0; i < sizeof sizes / sizeof *sizes; i++)
        for (size_t k = 0; k < sizeof grains / sizeof *grains; k++) cover_once(sizes[i], grains[k], 0, -1);
    u64 seed = 5;
    for (int i = 0; i < 60 * scale; i++) {
        i64 n = 1 + dice(&seed) % 3000, grain = 1 + dice(&seed) % 9;
        cover_once(n, grain, (int)(dice(&seed) % 60), dice(&seed) % 3 ? -1 : dice(&seed) % 20);
    }
    SAME(rt_worker(), 0);
}

// Counts without touching memory for each round: huge numbers of rounds
static void count_rounds(void *env, i64 from, i64 to) { atomic_fetch_add((atomic_llong *)env, to - from); }

static void test_huge(void) {
    static const i64 n[] = {1ll << 31, (1ll << 40) + 12345, INT64_MAX};
    for (int i = 0; i < 3; i++) for (i64 grain = 1; grain < 1ll << 62; grain *= 1009) {
        atomic_llong sum = 0;
        rt_par(count_rounds, &sum, n[i], grain);
        SAME(sum, n[i]);
        if (grain > 1ll << 50) break;
    }
}

// Loops inside of loops, and several threads that use the pool at the same time
static void nested_inner(void *env, i64 from, i64 to) { atomic_fetch_add((atomic_llong *)env, to - from); }
static void nested(void *env, i64 from, i64 to) { for (i64 i = from; i < to; i++) rt_par(nested_inner, env, 100, 7); }

static void *loops_thread(void *seed_) {
    u64 seed = (u64)seed_ * 77 + 1;
    for (int i = 0; i < 12 * scale; i++) {
        cover_once(1 + dice(&seed) % 2000, 1 + dice(&seed) % 5, (int)(dice(&seed) % 40), -1);
        atomic_llong sum = 0;
        i64 n = 1 + dice(&seed) % 60;
        rt_par(nested, &sum, n, 1);
        SAME(sum, n * 100);
    }
    return 0;
}

static void test_nested(void) {
    enum { N = 12 };                    // more than there are places for loops
    pthread_t th[N];
    for (u64 i = 0; i < N; i++) pthread_create(&th[i], 0, loops_thread, (void *)i);
    for (int i = 0; i < N; i++) pthread_join(th[i], 0);
}

// ---- failures in loops -------------------------------------------------------------------------------------

static void test_loop_fails(void) {
    char text[1000];
    u64 seed = 9;
    for (int i = 0; i < 100 * scale; i++) {
        // Every round from the limit on fails, so several pieces fail at once. The first one of them is reported
        i64 env[3] = {dice(&seed) % 1000, 1000, 1 + dice(&seed) % 9};
        Task t = {0};
        SAME(rt_run(&t, code_loop, env), 1);
        CHECK(t.trap.kind == 1 && t.trap.left == env[0] && t.trap.right == env[0]);
        text[rt_trap_text(&t.trap, text, sizeof text - 1)] = 0;
        char want[400];
        snprintf(want, sizeof want, "error: index %lld is outside 0..%lld\n  --> prices.rush:71:17 in piece\n   |  total += prices[i]\n   = i = %lld, prices.len = %lld\n"
                 "  called from loop at prices.rush:70:5\n", t.trap.left, env[0], t.trap.left, env[0]);
        if (strcmp(text, want)) { CHECK(!"text"); fputs(text, stderr); }
        // The pool goes on
        cover_once(500, 1, 0, -1);
    }
    i64 env[3] = {1000, 1000, 1};
    Task t = {0};
    SAME(rt_run(&t, code_loop, env), 0);
}

// Single rounds fail, others take long: whatever is slow, all rounds below the reported one have been done
typedef struct { atomic_uchar seen[600]; unsigned char fails[600]; int most; } Holes;

static void holes_piece(void *env, i64 from, i64 to) {
    Holes *h = env;
    for (i64 i = from; i < to; i++) {
        spin((u64)(i * 2654435761u >> 9) % (u64)h->most);
        if (h->fails[i]) rt_panic((char *)&i, 8);
        atomic_store(&h->seen[i], 1);
    }
}
static void holes_loop(void *env) { rt_par(holes_piece, env, 600, 1); }

static void test_first_failure(void) {
    static Holes h;
    u64 seed = 77;
    for (int i = 0; i < 150 * scale; i++) {
        memset(&h, 0, sizeof h);
        h.most = 1 + dice(&seed) % 300;
        i64 first = 600, got = 600;
        for (int k = dice(&seed) % 6; k >= 0; k--) { i64 at = dice(&seed) % 600; h.fails[at] = 1; if (at < first) first = at; }
        Task t = {0};
        SAME(rt_run(&t, holes_loop, &h), 1);
        memcpy(&got, t.trap.text, 8);
        SAME(got, first);
        for (i64 k = 0; k < first; k++) if (!h.seen[k]) { CHECK(!"a round below the failure is missing"); break; }
    }
}

static void down_piece(void *env, i64 from, i64 to) {
    Region r = {0};
    take(&r, 5000);
    if (from <= 50 && 50 < to) code_start_down(0);
    rt_region_free(&r);
}
static void down_loop(void *env) { rt_par(down_piece, 0, 100, 1); }

static void test_loop_overflow(void) {
    for (int i = 0; i < 5 * scale; i++) {
        Task t = {0};
        SAME(rt_run(&t, down_loop, 0), 1);
        SAME(t.trap.kind, 14);
    }
    nothing_left("overflow in a loop");
}

// ---- what the threads of a loop take over ----------------------------------------------------------------------

static u64 float_mode(void) { u64 x; asm volatile("mrs %0, FPCR" : "=r"(x)); return x; }
static float half_smallest(void) { volatile float x = 0x1p-126f; return x * 0.5f; }

static void flushed(void *env, i64 from, i64 to) {
    spin(200);
    if (half_smallest() != 0) atomic_fetch_add((atomic_int *)env, 1);
}
static void not_flushed(void *env, i64 from, i64 to) {
    spin(200);
    if (half_smallest() == 0) atomic_fetch_add((atomic_int *)env, 1);
}
static void flushed_outside(void *env, i64 from, i64 to) {
    rt_par(flushed, env, 10, 1 | FLUSH);
    not_flushed(env, from, to);
}
static void fails_flushed(void *env, i64 from, i64 to) { flushed(env, from, to); if (from <= 5 && 5 < to) rt_panic("x", 1); }
static void loop_fails_flushed(void *env) { rt_par(fails_flushed, env, 100, 1 | FLUSH); }
static void alone_fails_flushed(void *env) { rt_par(fails_flushed, env, 100, 100 | FLUSH); rt_panic("y", 1); }

static void test_float_mode(void) {
    atomic_int wrong = 0;
    for (int i = 0; i < 10 * scale; i++) {
        rt_par(flushed, &wrong, 100, 1 | FLUSH);
        rt_par(not_flushed, &wrong, 100, 1);
        rt_par(flushed, &wrong, 100, 100 | FLUSH);
        rt_par_on(flushed, &wrong, 100, 1 | FLUSH, 1);
        rt_par(flushed_outside, &wrong, 40, 1);
        Task t = {0};
        SAME(rt_run(&t, loop_fails_flushed, &wrong), 1);
        SAME(float_mode(), 0);
        SAME(rt_run(&t, alone_fails_flushed, &wrong), 1);
        SAME(float_mode(), 0);
    }
    SAME(wrong, 0);
}

// Bounds of rights: a record of the function outside holds for loops and tasks it starts
typedef struct { void *next; i64 count; } Uses;
typedef struct { void *want; atomic_int wrong; } Wants;

static void has_uses(void *env) {
    Wants *w = env;
    if (rt_uses() != w->want) atomic_fetch_add(&w->wrong, 1);
    Uses own = {0};
    rt_uses_begin(&own);
    spin(50);
    if (rt_uses() != &own || own.next != w->want) atomic_fetch_add(&w->wrong, 1);
    rt_uses_end(&own);
}
static void has_uses_piece(void *env, i64 from, i64 to) { has_uses(env); }
static void fails_with_uses(void *env) {
    Uses own = {0};
    rt_uses_begin(&own);
    rt_panic("x", 1);
}

static void test_uses(void) {
    Uses outer = {0}, inner = {0};
    Wants none = {0}, some = {&outer, 0};
    CHECK(rt_uses() == 0);
    for (int i = 0; i < 20 * scale; i++) {
        Task a = {.fn = has_uses, .env = &none}, b = {.fn = has_uses, .env = &some}, c = b, d = {0};
        rt_spawn(&a);
        rt_uses_begin(&outer);
        rt_spawn(&b);
        rt_spawn(&c);
        rt_uses_begin(&inner);
        CHECK(inner.next == &outer);
        SAME(rt_join(&c), 0);
        CHECK(rt_uses() == &inner);
        rt_uses_end(&inner);
        rt_par(has_uses_piece, &some, 50, 1);
        SAME(rt_run(&d, fails_with_uses, 0), 1);
        CHECK(rt_uses() == &outer);
        SAME(rt_join(&b), 0);
        SAME(rt_join(&a), 0);
        rt_uses_end(&outer);
        CHECK(rt_uses() == 0);
    }
    SAME(none.wrong, 0);
    SAME(some.wrong, 0);
}

// ---- start and wait ------------------------------------------------------------------------------------------

static void nothing(void *env) {}
static void adds(void *env) { atomic_fetch_add((atomic_llong *)env, 1); }

static void pairs(void *env) {
    atomic_llong sum = 0;
    Task t;
    memset(&t, 0, sizeof t);
    i64 n = *(i64 *)env;
    for (i64 i = 0; i < n; i++) {
        t.fn = adds;
        t.env = &sum;
        rt_spawn(&t);
        if (rt_join(&t) != 0) { CHECK(!"join"); break; }
    }
    SAME(sum, n);
}

typedef struct { int n; i64 result; } Fib;
static void fib(void *env) {
    Fib *f = env;
    if (f->n < 2) { f->result = f->n; return; }
    Fib a = {f->n - 1, 0}, b = {f->n - 2, 0};
    Task t = {.fn = fib, .env = &a};
    rt_spawn(&t);
    fib(&b);
    SAME(rt_join(&t), 0);
    f->result = a.result + b.result;
}

// A tree of tasks that hand their results over in their regions
typedef struct Node { struct Node *left, *right; i64 value; } Node;
typedef struct { int depth; Region *own; Node *result; } Build;

static void build(void *env) {
    Build *b = env;
    Node *n = take(b->own, sizeof(Node));
    *n = (Node){0, 0, 1};
    if (b->depth > 0) {
        Task t[2] = {{.fn = build}, {.fn = build}};
        Build c[2] = {{b->depth - 1, &t[0].region, 0}, {b->depth - 1, &t[1].region, 0}};
        t[0].env = &c[0]; t[1].env = &c[1];
        rt_spawn(&t[0]); rt_spawn(&t[1]);
        for (int i = 1; i >= 0; i--) {
            SAME(rt_join(&t[i]), 0);
            rt_region_join(b->own, &t[i].region);
        }
        n->left = c[0].result; n->right = c[1].result;
        n->value += n->left->value + n->right->value;
    }
    b->result = n;
}

static i64 count_nodes(const Node *n) { return n ? 1 + count_nodes(n->left) + count_nodes(n->right) : 0; }

static void test_tasks(void) {
    Task t = {0};
    i64 n = (scale > 5 ? 100000 : 20000) * scale;
    SAME(rt_run(&t, pairs, &n), 0);
    Fib f = {scale > 5 ? 24 : 20, 0};
    fib(&f);
    SAME(f.result, scale > 5 ? 46368 : 6765);
    for (int i = 0; i < 3 * scale; i++) {
        Region r = {0};
        Build b = {8, &r, 0};
        build(&b);
        SAME(count_nodes(b.result), 511);
        SAME(b.result->value, 511);
        rt_region_free(&r);
    }
    nothing_left("tasks");
}

static void *many_thread(void *env) {
    for (int i = 0; i < 2 * scale; i++) {
        Fib f = {15, 0};
        fib(&f);
        SAME(f.result, 610);
        Region r = {0};
        Build b = {5, &r, 0};
        build(&b);
        SAME(b.result->value, 63);
        rt_region_free(&r);
        cover_once(300, 1, 20, -1);
    }
    return 0;
}

static void test_many(void) {
    enum { N = 10 };
    pthread_t th[N];
    for (int i = 0; i < N; i++) pthread_create(&th[i], 0, many_thread, 0);
    for (int i = 0; i < N; i++) pthread_join(th[i], 0);
    nothing_left("many");
}

// ---- failures of tasks ------------------------------------------------------------------------------------------

static atomic_int closed_count;
static u64 closes(u64 value) { atomic_fetch_add(&closed_count, (int)value); return 0; }

static void failing(void *env) {
    i64 args[2] = {5, 5};
    Region r = {0};
    take(&r, 100000);
    rt_region_close(&r, closes, 1);
    code_main(args);
}

static void waits_for_cancel(void *env) {
    Region r = {0};
    take(&r, 100);
    rt_region_close(&r, closes, 1);
    u32 word = 0;
    while (!rt_cancelled()) rt_wait(&word, 0, -1);
    rt_region_free(&r);
}

static void busy_until_cancel(void *env) { while (!rt_cancelled()) spin(100); }

// Fails while children run, wait and have not begun
static void parent_fails(void *env) {
    Task t[20] = {{{0}}};
    for (int i = 0; i < 20; i++) {
        t[i].fn = i % 4 == 0 ? waits_for_cancel : i % 4 == 1 ? busy_until_cancel : i % 4 == 2 ? failing : nothing;
        rt_spawn(&t[i]);
    }
    if (env) spin(2000);
    rt_panic("parent", 6);
}

// Returns without waiting: that is done for it
static void parent_forgets(void *env) {
    static _Thread_local Task t[6];
    memset(t, 0, sizeof t);
    for (int i = 0; i < 6; i++) { t[i].fn = adds; t[i].env = env; rt_spawn(&t[i]); }
}

static void test_task_fails(void) {
    for (int i = 0; i < 20 * scale; i++) {
        Task t = {.fn = failing};
        rt_spawn(&t);
        SAME(rt_join(&t), 1);
        SAME(t.trap.kind, 1);
        SAME(t.trap.depth, 2);
        SAME(t.region.chunk, 0);
    }
    SAME(closed_count, 20 * scale);
    nothing_left("failing task");
    for (int i = 0; i < 30 * scale; i++) {
        Task t = {0};
        SAME(rt_run(&t, parent_fails, (void *)(u64)(i & 1)), 1);
        CHECK(t.trap.kind == 16 && t.trap.text_bytes == 6);
        atomic_llong sum = 0;
        SAME(rt_run(&t, parent_forgets, &sum), 0);
        SAME(sum, 6);
    }
    nothing_left("failing parent");
}

// What works for a task on another device ends after the tasks it has started and before its resources and memory go
static atomic_int hook_began, hook_ended, hook_calls, hook_early, hook_closed;
static u64 hook_closes(u64 value) { atomic_store(&hook_closed, 1); return 0; }
static void hook(void) {
    atomic_fetch_add(&hook_calls, 1);
    if (atomic_load(&hook_began) != atomic_load(&hook_ended) || atomic_load(&hook_closed)) atomic_fetch_add(&hook_early, 1);
}
static void hook_child(void *env) { atomic_store(&hook_began, 1); while (!rt_cancelled()) spin(100); spin(3000); atomic_store(&hook_ended, 1); }
static void hook_parent(void *env) {
    Region r = {0};
    rt_region_close(&r, hook_closes, 0);
    Task t = {.fn = hook_child};
    rt_spawn(&t);
    for (u64 k = 0; rt_threads() > 1 && k < 100000 && !atomic_load(&hook_began); k++) spin(100);
    rt_panic("hook", 4);
}

static void test_hook(void) {
    rt_fail_hook(hook);
    for (int i = 0; i < 30 * scale; i++) {
        hook_began = hook_ended = hook_closed = 0;
        Task t = {0};
        SAME(rt_run(&t, hook_parent, 0), 1);
        SAME(hook_closed, 1);
        SAME(hook_calls, i + 1);
        SAME(rt_run(&t, nothing, 0), 0);
    }
    rt_fail_hook(0);
    SAME(hook_calls, 30 * scale);
    SAME(hook_early, 0);
    nothing_left("hook");
}

// ---- scopes, tasks nobody holds --------------------------------------------------------------------------------------

// The record of a task made by rt_task_new lies in the region of the task: everything goes at once
typedef struct { atomic_llong *sum; i64 n; } Job;

static Task *job(void (*fn)(void *), atomic_llong *sum, i64 n) {
    Task *t = rt_task_new();
    Job *j = take(&t->region, sizeof(Job));
    *j = (Job){sum, n};
    t->fn = fn;
    t->env = j;
    return t;
}

static void job_adds(void *env) { Job *j = env; atomic_fetch_add(j->sum, j->n); }

// Leaves a result with memory and a resource in its region
static u64 closes_sum(u64 sum) { atomic_fetch_sub((atomic_llong *)sum, 1); return 0; }
static void job_result(void *env) {
    Job *j = env;
    Task *me = (Task *)((char *)j - sizeof(Task));
    memset(take(&me->region, 20000), 1, 20000);
    atomic_fetch_add(j->sum, 1);
    rt_region_close(&me->region, closes_sum, (u64)j->sum);
}
static u64 close_fails(u64 value) { rt_panic("close", 5); }
static void job_bad_result(void *env) { rt_region_close(&((Task *)((char *)env - sizeof(Task)))->region, close_fails, 0); }
static void job_fails(void *env) { Job *j = env; spin((u64)j->n); rt_panic((char *)&j->n, 8); }
static void job_waits(void *env) {
    Job *j = env;
    u32 word = 0;
    while (rt_wait(&word, 0, -1) != 2) {}
    CHECK(rt_cancelled());
    atomic_fetch_add(j->sum, 1);
}

static void drops(void *env) {
    i64 n = *(i64 *)env;
    atomic_llong sum = 0, open = 0;
    Scope s;
    rt_scope_begin(&s, NEVER);
    for (i64 i = 1; i <= n; i++) {
        Task *t = job(i & 1 ? job_adds : job_result, i & 1 ? &sum : &open, i);
        SAME((u64)t & 15, 0);
        rt_spawn(t);
        if (i % 7 == 0) spin(50);                   // now and then it has ended before
        rt_task_drop(t);
    }
    rt_scope_end(&s);
    SAME(sum, (n + 1) / 2 * ((n + 1) / 2));
    SAME(open, 0);
}

static void test_drop(void) {
    Task t = {0};
    i64 n = (scale > 5 ? 20000 : 4000) * scale;
    SAME(rt_run(&t, drops, &n), 0);
    nothing_left("dropped tasks");
    // Not started, joined, or ended with the scope it was started in: the holder gives it back
    atomic_llong sum = 0;
    Scope s;
    rt_scope_begin(&s, NEVER);
    rt_task_drop(job(job_adds, &sum, 1));
    Task *a = job(job_result, &sum, 0), *b = job(job_adds, &sum, 100), *c = job(job_adds, &sum, 1);
    rt_spawn(a);
    SAME(rt_join(a), 0);
    SAME(sum, 1);
    rt_task_drop(a);
    SAME(sum, 0);
    rt_spawn(b);
    rt_scope_end(&s);
    SAME(sum, 100);
    SAME(b->state, FINISHED);
    SAME(rt_join(b), 0);
    rt_task_drop(b);
    rt_task_drop(c);
    // A result handed over before the record goes
    Region r = {0};
    a = job(job_result, &sum, 0);
    rt_spawn(a);
    SAME(rt_join(a), 0);
    rt_region_join(&r, &a->region);
    SAME(a->state, FINISHED);
    SAME(sum, 101);
    rt_region_free(&r);
    SAME(sum, 100);
    nothing_left("held tasks");
}

// Tasks whose number goes to another task: that one joins or drops it, early or late, or hands it on once more, while the
// thread that has started it ends its scope
typedef struct { Task *t; int how; atomic_llong *joined; } Held;
static void holds(void *env);
static Task *holder(Task *t, int how, atomic_llong *joined) {
    Task *h = rt_task_new();
    Held *e = take(&h->region, sizeof(Held));
    *e = (Held){t, how, joined};
    h->fn = holds;
    h->env = e;
    return h;
}
static void holds(void *env) {
    Held *e = env;
    int how = e->how & 7;
    if (e->how & 8) spin(300);
    if (how == 1) { rt_task_drop(e->t); return; }
    if (how == 2) { rt_task_hand(e->t); Task *h = holder(e->t, e->how - 2, e->joined); rt_spawn(h); if (e->how & 16) rt_join(h); rt_task_drop(h); return; }
    int failed = rt_join(e->t);
    atomic_fetch_add(e->joined, failed ? 1000000 : 1);
    if (how == 3) { Region r = {0}; rt_region_join(&r, &e->t->region); rt_region_free(&r); return; }
    rt_task_drop(e->t);
}
static void hands_on(void *env) {
    i64 n = *(i64 *)env;
    atomic_llong sum = 0, open = 0, joined = 0;
    i64 want = 0, joins = 0;
    Scope s;
    rt_scope_begin(&s, NEVER);
    for (i64 i = 0; i < n; i++) {
        int how = (int)(i % 4), late = (int)(i / 4 % 4) * 8;
        Task *t = job(i % 3 ? job_result : job_adds, i % 3 ? &open : &sum, i);
        if (i % 3 == 0) want += i;
        if (how != 1) joins++;
        rt_spawn(t);
        if (i % 5 == 0) spin(200);
        rt_task_hand(t);
        Task *h = holder(t, how + late, &joined);
        rt_spawn(h);
        if (i % 11 == 0) rt_join(h);
        rt_task_drop(h);
        if (i % 50 == 49) { rt_scope_end(&s); rt_scope_begin(&s, NEVER); }
    }
    rt_scope_end(&s);
    SAME(sum, want);
    SAME(open, 0);
    SAME(joined, joins);
}
// It fails: whoever joins it hears of it, and when it is dropped the one who drops it fails
static void hands_on_failing(void *env) {
    i64 i = *(i64 *)env;
    atomic_llong joined = 0;
    Scope s;
    rt_scope_begin(&s, NEVER);
    Task *t = job(job_fails, &joined, i % 3 * 100);
    rt_spawn(t);
    if (i % 2) spin(100);
    rt_task_hand(t);
    Task *h = holder(t, (int)(i % 4 + i / 4 % 2 * 8), &joined);
    rt_spawn(h);
    rt_task_drop(h);
    rt_scope_end(&s);
    SAME(joined, 1000000);
}
static void test_hand(void) {
    Task t = {0};
    i64 n = (scale > 5 ? 20000 : 4000) * scale;
    SAME(rt_run(&t, hands_on, &n), 0);
    // Also when its scope has waited for it already
    for (int i = 0; i < 200 * scale; i++) {
        atomic_llong open = 0, joined = 0;
        Scope s;
        rt_scope_begin(&s, NEVER);
        Task *a = job(job_result, &open, 0);
        rt_spawn(a);
        rt_scope_end(&s);
        rt_task_hand(a);
        rt_scope_begin(&s, NEVER);
        Task *h = holder(a, i % 4 + i / 4 % 2 * 8, &joined);
        rt_spawn(h);
        rt_task_drop(h);
        rt_scope_end(&s);
        SAME(open, 0);
        SAME(joined, i % 4 != 1);
    }
    nothing_left("tasks handed on");
    for (i64 i = 0; i < 400 * scale; i++) {
        t = (Task){0};
        SAME(rt_run(&t, hands_on_failing, &i), i % 4 == 1);
        nothing_left("failing tasks handed on");
    }
}

// The ring of channels: several tasks put in and take out, the ring is never above its capacity, every value arrives once, those of one sender in
// their order, and after the end nothing is lost
typedef struct { i64 *ring; i64 n, most; int id; atomic_llong *left, *sum, *count; u32 *came, *room; } Side;
static void ring_signal(u32 *word, int all) { atomic_fetch_add((_Atomic u32 *)word, 1); rt_wake(word, all); }
static void ring_new(i64 *ring, i64 places, i64 most) {
    memset(ring, 0, (48 + 2 * places) * 8);
#if defined(__aarch64__)
    if (most > 1 && most < 256) places = most;
    const int first = places < 32 ? places : places < 256 ? (places / 2) & -16 : 128;
    const int last = places == first ? places : places - first;
    ring[37] = first - 1;
    if (last > 8 && places < 256) ring[38] = (last < 16 ? 1 - last : (last & 15) <= 8 ? -2 * last : -last) & 15;
#endif
    ring[32] = places - 1;
    ring[33] = most;
    for (i64 i = 0; i < places; i++) {
        i64 inside = i & ring[37];
        if (ring[37] && places < 256) inside = i <= ring[37] ? i : i - ring[37] - 1;
        i64 pad = (ring[37] == places - 1 || i > ring[37]) ? ring[38] : 0;
        ring[48 + pad + 2 * i - inside] = i;
    }
}
// The way of send and recv in std/core/task.rush
static int ring_send(i64 *ring, i64 v, u32 *came, u32 *room) {
    for (int tries = 0;; tries++) {
        u32 seen = atomic_load((_Atomic u32 *)room);
        u64 r = rt_ring_put(ring, v, tries < 3 ? 0 : tries == 3 ? 1 : 2);
        if (r == 3) return 0;
        if (!(r & 2) && r & 1) ring_signal(came, 0);
        if (!(r & 2) && r & 4) ring_signal(room, 0);
        if (!(r & 2)) return 1;
        if (tries < 3) rt_ring_look(ring, 1); else rt_wait(room, seen, r == 10 ? 100000 : -1);
    }
}
static int ring_recv(i64 *ring, i64 *v, u32 *came, u32 *room) {
    for (int tries = 0;; tries++) {
        u32 seen = atomic_load((_Atomic u32 *)came);
        u64 r = rt_ring_take(ring, v, tries < 3 ? 0 : tries == 3 ? 1 : 2);
        if (r == 3) return 0;
        if (!(r & 2) && r & 1) ring_signal(room, 0);
        if (!(r & 2) && r & 4) ring_signal(came, 0);
        if (!(r & 2)) return 1;
        if (tries < 3) rt_ring_look(ring, 0); else rt_wait(came, seen, r == 10 ? 100000 : -1);
    }
}
static void ring_sends(void *env) {
    Side *s = env;
    for (i64 i = 1; i <= s->n; i++) {
        CHECK(ring_send(s->ring, (i64)s->id << 40 | i, s->came, s->room));
        i64 len = rt_ring_len(s->ring);
        CHECK(len >= 0 && len <= s->most);
    }
    if (atomic_fetch_sub(s->left, 1) == 1) {
        rt_ring_close(s->ring);
        ring_signal(s->came, 1);
        ring_signal(s->room, 1);
        SAME(rt_ring_put(s->ring, 1, 0), 3);
    }
}
static void ring_takes(void *env) {
    Side *s = env;
    i64 last[128] = {0}, v, sum = 0, count = 0;
    while (ring_recv(s->ring, &v, s->came, s->room)) {
        i64 from = v >> 40, k = v & 0xFFFFFFFFFF;
        CHECK(from < 128 && k > last[from]);
        last[from] = k;
        sum += k;
        count++;
    }
    atomic_fetch_add(s->sum, sum);
    atomic_fetch_add(s->count, count);
}
static void *ring_sends_thread(void *env) { ring_sends(env); return 0; }
static void *ring_takes_thread(void *env) { ring_takes(env); return 0; }
// threads: threads of our own, all of them there from the beginning, however few cores are free
static void ring_round_mode(int senders, int takers, i64 places, i64 most, i64 n, int threads, int one_way) {
    static _Alignas(128) i64 ring[48 + 2048];
    ring_new(ring, places, most);
    if (one_way) {
        CHECK(senders == 1 && takers == 1 && most == 1);
        ring[2] = 1;
    }
    atomic_llong left = senders, sum = 0, count = 0;
    u32 came = 0, room = 0;
    Side a[128];
    Task t[16];
    pthread_t p[128];
    memset(t, 0, sizeof t);
    Scope s;
    if (!threads) rt_scope_begin(&s, NEVER);
    for (int i = 0; i < senders + takers; i++) {
        a[i] = (Side){ring, n, most, i, &left, &sum, &count, &came, &room};
        if (threads) { SAME(pthread_create(&p[i], 0, i < senders ? ring_sends_thread : ring_takes_thread, &a[i]), 0); continue; }
        t[i].fn = i < senders ? ring_sends : ring_takes;
        t[i].env = &a[i];
        rt_spawn(&t[i]);
    }
    if (threads) for (int i = 0; i < senders + takers; i++) pthread_join(p[i], 0); else rt_scope_end(&s);
    SAME(count, senders * n);
    SAME(sum, senders * (n * (n + 1) / 2));
    SAME(rt_ring_len(ring), 0);
    // Nobody waits any more
    SAME(ring[34], 0);
    SAME(ring[35], 0);
}
static void ring_round(int senders, int takers, i64 places, i64 most, i64 n, int threads) {
    ring_round_mode(senders, takers, places, most, n, threads, 0);
}
// A task loses its core between the counter and the turn of its place: here nobody runs it before we say so. It holds up nobody but those who
// need that place, and they sleep
typedef struct { i64 *ring; u32 *came, *room; i64 got[4]; atomic_int done; } Held_up;
static void *ring_waits(void *env) {
    Held_up *h = env;
    i64 v;
    CHECK(ring_recv(h->ring, &v, h->came, h->room));
    h->got[atomic_fetch_add(&h->done, 1)] = v;
    return 0;
}
static void test_ring_held(i64 places) {
    static _Alignas(128) i64 ring[48 + 2048];
    ring_new(ring, places, places);
    u32 came = 0, room = 0;
    i64 v;
    // The sender of value 0 stands behind its claim
    ring[0]++;
    u64 begin = rt_now();
    for (i64 i = 1; i < places; i++) SAME(rt_ring_put(ring, i * 10, 0), 0);
    SAME(rt_ring_put(ring, 1, 0), 2);
    SAME(rt_ring_take(ring, &v, 0), 2);
    // Two receivers fall asleep, although a value lies behind the place that is not ready
    Held_up h = {ring, &came, &room, {0}, 0};
    pthread_t t[2];
    for (int i = 0; i < 2; i++) SAME(pthread_create(&t[i], 0, ring_waits, &h), 0);
    while ((u32)atomic_load((_Atomic i64 *)&ring[34]) != 2) usleep(100);
    usleep(2000);
    SAME(h.done, 0);
    // A wake for the value behind it finds nothing. The sender has claimed before anybody waited, so he wakes nobody: they must look themselves
    ring_signal(&came, 0);
    usleep(2000);
    ring[49 + ring[37]] = 5;
    atomic_store((_Atomic i64 *)&ring[48], 1);
    for (int i = 0; i < 2; i++) pthread_join(t[i], 0);
    SAME(h.got[0] + h.got[1], 5 + (places > 1 ? 10 : 0));
    // A receiver stands behind its claim of value 2: the others go on, the senders find that place taken
    ring[16]++;
    for (i64 i = 3; i < places; i++) { SAME(rt_ring_take(ring, &v, 0), 0); SAME(v, i * 10); }
    SAME(rt_ring_take(ring, &v, 0), 2);
    // The first may be told to wake somebody who has gone on by himself
    if (places == 4) { SAME(rt_ring_put(ring, 7, 0) & ~1, 0); SAME(rt_ring_put(ring, 8, 0), 0); SAME(rt_ring_put(ring, 9, 0), 2); }
    CHECK(rt_now() - begin < 20000000000ull);
}
// All 64 bits belong to the value. Closing while it is present leaves
// exactly that value to be taken. Check the wait and leave protocol too.
static void test_ring_word_mode(int one_way) {
    _Alignas(128) i64 ring[48 + 4];
    i64 v, values[] = {0, 1, -1, 0x7fffffffffffffffLL, -0x7fffffffffffffffLL - 1, 0x6000000000000000LL};
    for (unsigned i = 0; i < sizeof values / sizeof *values; i++) {
        ring_new(ring, 2, 1);
        ring[2] = one_way;
        SAME(rt_ring_len(ring), 0);
        SAME(rt_ring_take(ring, &v, 0), 2);
        SAME(rt_ring_put(ring, values[i], 0), 0);
        SAME(rt_ring_len(ring), 1);
        SAME(rt_ring_put(ring, values[i] ^ 3, 0), 2);
        rt_ring_close(ring);
        rt_ring_close(ring);
        if (one_way) SAME(ring[2], (1LL << 62) | 1);
        SAME(rt_ring_len(ring), 1);
        SAME(rt_ring_put(ring, 47, 0), 3);
        SAME(rt_ring_take(ring, &v, 0), 0);
        SAME(v, values[i]);
        SAME(rt_ring_len(ring), 0);
        SAME(rt_ring_take(ring, &v, 0), 3);
        SAME(rt_ring_put(ring, 0, 0), 3);
    }
    ring_new(ring, 2, 1);
    ring[2] = one_way;
    SAME(rt_ring_take(ring, &v, 1), 2);
    SAME(rt_ring_take(ring, &v, 2), 2);
    SAME(ring[34], 1);
    SAME(rt_ring_put(ring, -1, 0), 1);
    SAME(rt_ring_take(ring, &v, 2), 0);
    SAME(v, -1);
    SAME(ring[34], 0);
    SAME(rt_ring_put(ring, 13, 0), 0);
    SAME(rt_ring_put(ring, 17, 1), 2);
    SAME(rt_ring_put(ring, 17, 2), 2);
    SAME(ring[35], 1);
    SAME(rt_ring_take(ring, &v, 0), 1);
    SAME(v, 13);
    SAME(rt_ring_put(ring, 17, 2), 0);
    SAME(ring[35], 0);
    SAME(rt_ring_put(ring, 83, 1), 2);
    rt_ring_leave(ring, 1);
    SAME(ring[35], 0);
    SAME(rt_ring_take(ring, &v, 0) & ~1, 0);
    SAME(v, 17);
    SAME(rt_ring_take(ring, &v, 1), 2);
    rt_ring_leave(ring, 0);
    SAME(ring[34], 0);
#if defined(__aarch64__)
    // First poll of a blocking receive. Even on a larger ring this hint
    // must never register a waiter or consume somebody else's count.
    for (i64 capacity = 1; capacity <= 2; capacity++) {
        ring_new(ring, 2, capacity);
        if (capacity == 1) ring[2] = one_way;
        SAME(rt_ring_take(ring, &v, 3), 2);
        SAME(ring[34], 0);
        SAME(rt_ring_take(ring, &v, 1), 2);
        SAME(rt_ring_take(ring, &v, 3), 2);
        SAME(ring[34], 1);
        SAME(rt_ring_put(ring, -1, 0), 1);
        rt_ring_close(ring);
        SAME(rt_ring_take(ring, &v, 3), 0);
        SAME(v, -1);
        SAME(rt_ring_take(ring, &v, 3), 3);
        SAME(ring[34], 1);
        SAME(rt_ring_take(ring, &v, 2), 3);
        SAME(ring[34], 0);

        // The first blocking put must not register itself or consume a
        // previous sender's registration, on full, free or closed rings.
        ring_new(ring, 2, capacity);
        if (capacity == 1) ring[2] = one_way;
        for (i64 i = 0; i < capacity; i++) SAME(rt_ring_put(ring, i, 3), 0);
        SAME(ring[35], 0);
        SAME(rt_ring_put(ring, 7, 3), 2);
        SAME(ring[35], 0);
        SAME(rt_ring_put(ring, 8, 1), 2);
        SAME(rt_ring_put(ring, 9, 3), 2);
        SAME(ring[35], 1);
        SAME(rt_ring_take(ring, &v, 0), 1);
        SAME(v, 0);
        SAME(rt_ring_put(ring, 11, 3), 0);
        SAME(ring[35], 1);
        rt_ring_close(ring);
        SAME(rt_ring_put(ring, 13, 3), 3);
        SAME(ring[35], 1);
        rt_ring_leave(ring, 1);
        SAME(ring[35], 0);
    }
#endif
}
static void test_ring_word(void) {
    test_ring_word_mode(0);
#if defined(__aarch64__)
    test_ring_word_mode(1);
    // Looking must finish even when the peer is not running. Neither
    // waiting nor closing a reserved slot may consume the final value.
    _Alignas(128) i64 slot[48 + 4] = {0};
    i64 value = -1;
    ring_new(slot, 2, 1);
    slot[2] = 1;
    SAME(rt_ring_look(slot, 0), 0);
    SAME(rt_ring_put(slot, 72, 0), 0);
    SAME(rt_ring_look(slot, 1), 0);
    SAME(rt_ring_look(slot, 0), 1);
    rt_ring_close(slot);
    SAME(rt_ring_look(slot, 1), 1);
    SAME(rt_ring_take(slot, &value, 0), 0);
    SAME(value, 72);
    SAME(rt_ring_look(slot, 0), 1);
    SAME(rt_ring_take(slot, &value, 0), 3);
    SAME(slot[34], 0);
    SAME(slot[35], 0);
    ring_round_mode(1, 1, 2, 1, 5003, 0, 1);
    ring_round_mode(1, 1, 2, 1, 10007, 1, 1);
#endif
}

#if defined(__aarch64__)
// Old IR uses interleaved turns and words. Its optional group call
// assumes a 16-byte stride. Falling back must preserve all its places.
static void test_ring_interleaved(int places, int cap) {
    _Alignas(128) i64 ring[48 + 2048] = {0};
    i64 mark = 123, value = 0;
    ring[32] = places - 1;
    ring[33] = cap;
    for (int i = 0; i < places; i++) ring[48 + 2 * i] = i;
    for (int turns = 0; turns < 3; turns++) {
        SAME(rt_ring_read128(ring, &mark) == NULL, 1);
        SAME(rt_ring_write128(ring, &mark) == NULL, 1);
        SAME(mark, 123);
        for (int i = 0; i < cap; i++) {
            if (rt_ring_put(ring, i + 123, 0) != 0) { CHECK(0 && "put into the old layout"); return; }
            SAME(ring[49 + 2 * ((turns * cap + i) & (places - 1))], i + 123);
        }
        SAME(rt_ring_len(ring), cap);
        SAME(rt_ring_put(ring, 10, 0), 2);
        SAME(rt_ring_look(ring, 0), 1);
        for (int i = 0; i < cap; i++) {
            if (rt_ring_take(ring, &value, 0) != 0) { CHECK(0 && "take from the old layout"); return; }
            SAME(value, i + 123);
        }
        SAME(rt_ring_len(ring), 0);
        SAME(rt_ring_look(ring, 1), 1);
    }
}
enum { GROUP_WORDS = 128 };
// An exact request is the interval [n,n]. A failed claim must not
// change either output word, even for malformed intervals.
static i64 *claim_exact(i64 *ring, i64 *turn, i64 n, int take) {
    i64 pair[2] = {23, 71};
    i64 *p = take ? rt_ring_read_span(ring, pair, n, n) : rt_ring_write_span(ring, pair, n, n);
    if (!p) {
        SAME(pair[0], 23);
        SAME(pair[1], 71);
    } else {
        SAME(pair[1], n);
        *turn = pair[0];
    }
    return p;
}
static i64 *rt_ring_write_block(i64 *ring, i64 *turn, i64 n) {
    return claim_exact(ring, turn, n, 0);
}
static i64 *rt_ring_read_block(i64 *ring, i64 *turn, i64 n) {
    return claim_exact(ring, turn, n, 1);
}
// Packed and ordinary blocks can alternate around a ring. Read the
// narrow values by group and one at a time, keeping bit 31 intact.
static void ring_narrow_after(i64 since) {
    const i64 narrow = 1LL << 62;
    _Alignas(128) i64 ring[48 + 2 * 256 + 16];
    for (int cap = 2; cap <= 256; cap++) {
        ring_new(ring, 256, cap);
        ring[36] = 3;
        // Whole laps at the start, after 32 bits and near the highest
        // counter bit. No values are pending when the test starts.
        if (since) {
            const i64 begin = since / cap * cap;
            const int first = ring[37] + 1;
            ring[0] = ring[16] = begin;
            for (int i = 0; i < cap; i++) {
                int pad = first == cap || i >= first ? ring[38] : 0;
                ring[48 + pad + i + (i >= first ? first : 0)] += begin;
            }
        }
        for (int step = 0; step < 8; step++) {
            const int first = ring[37] + 1;
            const int n = first == cap || !(step & 1) ? first : cap - first;
            // Each width occurs on both sides of the physical wrap.
            const int small = ((step + step / 2) & 1) == 0;
            i64 pair[2] = {23, 71};
            CHECK(!rt_ring_write_span(ring, pair, narrow, n - 1));
            SAME(pair[0], 23); SAME(pair[1], 71);
            i64 *out = rt_ring_write_span(ring, pair, small ? narrow : 1, n);
            CHECK(out != NULL);
            if (!out) return;
            SAME(pair[1], n);
            i64 base = (small ? 0xffffffffLL : INT64_MAX) - 256 * step;
            for (int i = 0; i < n; i++) {
                if (small) {
                    u32 value = (u32)(base - i);
                    memcpy((char *)out + 4 * (n + i), &value, 4);
                } else out[i] = base - i;
            }
            __atomic_store_n(out - 1, pair[0] | (small ? narrow : 0), __ATOMIC_RELEASE);
            SAME(rt_ring_len(ring), n);
            if (small) {
                pair[0] = 23; pair[1] = 71;
                CHECK(!rt_ring_read_span(ring, pair, 1, n));
                CHECK(!rt_ring_read_span(ring, pair, narrow, n - 1));
                SAME(pair[0], 23); SAME(pair[1], 71);
            }
            if (step < 4) {
                i64 *in = rt_ring_read_span(ring, pair, narrow, n);
                CHECK(in != NULL);
                if (!in) return;
                SAME(pair[1], n | (small ? narrow : 0));
                for (int i = 0; i < n; i++) {
                    if (small) {
                        u32 value;
                        memcpy(&value, (char *)in + 4 * (n + i), 4);
                        SAME(value, base - i);
                    } else SAME(in[i], base - i);
                }
                __atomic_store_n(in - 1, pair[0], __ATOMIC_RELEASE);
            } else {
                for (int i = 0; i < n; i++) {
                    i64 value = 0;
                    SAME(rt_ring_take(ring, &value, 0), 0);
                    SAME(value, base - i);
                }
            }
            SAME(rt_ring_len(ring), 0);
        }
        rt_ring_close(ring);
    }
}

static void test_ring_narrow(void) {
    ring_narrow_after(0);
    ring_narrow_after(1LL << 32);
    ring_narrow_after((1LL << 61) - 4096);
}

static void test_ring_span(void) {
    _Alignas(128) i64 ring[48 + 256] = {0};
    i64 pair[2] = {31, 47};
    ring[32] = 64;
    ring[33] = 65;
    ring[36] = 3;
    ring[37] = 31;
    for (int i = 0; i < 65; i++) ring[48 + i + 32 * (i >= 32)] = i;
    for (int p = 0; p < 16; p++) {
        const i64 n = p % 2 == 0 ? 32 : 33;
        SAME(rt_ring_write_span(ring, pair, 1, n - 1) == NULL, 1);
        SAME(rt_ring_write_span(ring, pair, n + 1, 128) == NULL, 1);
        SAME(rt_ring_write_span(ring, pair, 1, -1) == NULL, 1);
        SAME(pair[0], 31);
        SAME(pair[1], 47);
        i64 *out = rt_ring_write_span(ring, pair, 1, 128);
        SAME(pair[1], n);
        CHECK(out != NULL);
        if (!out) return;
        for (int i = 0; i < n; i++) out[i] = p * 65 + i;
        __atomic_store_n(out - 1, pair[0], __ATOMIC_RELEASE);
        SAME(rt_ring_read_span(ring, pair, n + 1, 128) == NULL, 1);
        i64 *in = rt_ring_read_span(ring, pair, n - 1, n + 1);
        SAME(pair[1], n);
        CHECK(in != NULL);
        if (!in) return;
        for (int i = 0; i < n; i++) SAME(in[i], p * 65 + i);
        __atomic_store_n(in - 1, pair[0], __ATOMIC_RELEASE);
        pair[0] = 31; pair[1] = 47;
    }
    rt_ring_close(ring);
}

// The same accesses the compiler emits between a claim and the
// release store. The last turn precedes the first value.
// No other thread can use those cells until release.
static int put_block(i64 *ring, const i64 *values, int n) {
    i64 turn;
    i64 *p = rt_ring_write_block(ring, &turn, n);
    if (!p) return 0;
    for (int i = 0; i < n; i++) p[i] = values[i];
    if ((((u64)turn / n) & 7) == 0) rt_yield();
    __atomic_store_n(p - 1, turn, __ATOMIC_RELEASE);
    return 1;
}
static int take_block(i64 *ring, i64 *values, int n) {
    i64 turn;
    i64 *p = rt_ring_read_block(ring, &turn, n);
    if (!p) return 0;
    for (int i = 0; i < n; i++) values[i] = p[i];
    if ((((u64)turn / n) & 7) == 0) rt_yield();
    __atomic_store_n(p - 1, turn, __ATOMIC_RELEASE);
    return 1;
}

static int put_batch(i64 *ring, const i64 *values) { return put_block(ring, values, GROUP_WORDS); }
static int take_batch(i64 *ring, i64 *values) { return take_block(ring, values, GROUP_WORDS); }

// A failed claim on an absent page leaves the queue untouched.
// A retry registering its own wait must never be counted twice.
static void test_ring_pages(void) {
    enum { PAGE_LEN = 8192 };
    _Alignas(128) static i64 page[2][2 * PAGE_LEN];
    _Alignas(128) i64 ring[48 + 2] = {0};
    i64 v = 41;
    ring[32] = 2 * PAGE_LEN - 1;
    ring[33] = PAGE_LEN;
    ring[36] = 3;
    ring[37] = 256 + GROUP_WORDS - 1;
    SAME(rt_ring_take(ring, &v, 0), 2);
    SAME(rt_ring_take(ring, &v, 1), 2);
    SAME(v, 41);
    SAME(rt_ring_write_block(ring, &v, GROUP_WORDS) == NULL, 1);
    SAME(rt_ring_read_block(ring, &v, GROUP_WORDS) == NULL, 1);
    SAME(v, 41);
    SAME(rt_ring_put(ring, 7, 0), -1);
    SAME(rt_ring_put(ring, 7, 1), -1);
    SAME(rt_ring_len(ring), 0);
    SAME(ring[35], 0);
    SAME(ring[34], 1);
    SAME(rt_ring_look(ring, 0), 0);
    SAME(rt_ring_look(ring, 1), 0);
    for (int j = 0; j < 2; j++) {
        for (int i = 0; i < PAGE_LEN; i++) page[j][i + (i & -GROUP_WORDS)] = PAGE_LEN * j + i;
    }
    rt_ring_page(&ring[48], (i64)page[0]);
    SAME(rt_ring_put(ring, 0, 1), 1);
    SAME(rt_ring_take(ring, &v, 2), 0);
    SAME(v, 0);
    SAME(ring[34], 0);
    SAME(ring[35], 0);
    // At the next page, a scan of 64 cannot cover even one
    // unallocated cell. Stop the logical queue at that boundary.
    for (int i = 1; i < PAGE_LEN; i++) SAME(rt_ring_put(ring, i, 0), 0);
    SAME(rt_ring_put(ring, -1, 0), -2);
    SAME(rt_ring_len(ring), PAGE_LEN - 1);
    rt_ring_page(&ring[49], (i64)page[1]);
    SAME(rt_ring_put(ring, PAGE_LEN, 0), 0);
    SAME(rt_ring_put(ring, -1, 1), 2);
    SAME(rt_ring_len(ring), PAGE_LEN);
    SAME(rt_ring_take(ring, &v, 0), 1);
    SAME(v, 1);
    SAME(rt_ring_put(ring, PAGE_LEN + 1, 2), 0);
    for (int i = 2; i < PAGE_LEN + 2; i++) {
        SAME(rt_ring_take(ring, &v, 0), 0);
        SAME(v, i);
    }
    SAME(ring[35], 0);
    rt_ring_close(ring);
    SAME(rt_ring_put(ring, -1, 1), 3);
    SAME(rt_ring_take(ring, &v, 1), 3);
    SAME(ring[35], 0);
    SAME(ring[34], 0);
}

// Claims do not release memory. Even when the last value has
// been taken, a caller can still be reading the first group.
static void test_ring_reuse(void) {
    enum { PAGE_LEN = 8192 };
    _Alignas(128) static i64 page[2 * PAGE_LEN];
    _Alignas(128) i64 ring[48 + 2] = {0};
    i64 v[GROUP_WORDS], w[GROUP_WORDS], release;
    ring[32] = 2 * PAGE_LEN - 1;
    ring[33] = PAGE_LEN + 1;
    ring[36] = 3;
    ring[37] = 256 + GROUP_WORDS - 1;
    for (int j = 0; j < GROUP_WORDS; j++) v[j] = j;
    for (int p = 0; p < 6; p++) {
        const int first = PAGE_LEN * p;
        SAME(rt_ring_put(ring, 4, 1), ~p);
        SAME(ring[35], 0);
        SAME(ring[39], first);
        if (p == 0) {
            for (int i = 0; i < PAGE_LEN; i++) page[i + (i & -GROUP_WORDS)] = first + i;
        }
        rt_ring_page(&ring[48 + p % 2], (i64)page);
        for (int i = 0; i < PAGE_LEN; i += GROUP_WORDS) SAME(put_batch(ring, v), 1);
        i64 *got = rt_ring_read_block(ring, &release, GROUP_WORDS);
        CHECK(got != NULL);
        if (!got) return;
        for (int i = GROUP_WORDS; i < PAGE_LEN; i += GROUP_WORDS) {
            if (i == GROUP_WORDS) {
                for (int j = 0; j < GROUP_WORDS; j++) {
                    SAME(rt_ring_take(ring, &w[j], 0), 0);
                    SAME(w[j], j);
                }
            } else {
                SAME(take_batch(ring, w), 1);
            }
        }
        SAME(rt_ring_len(ring), 0);
        SAME(rt_ring_reuse(ring, first + PAGE_LEN), 0);
        SAME(ring[48 + p % 2], (i64)page);
        for (int j = 0; j < GROUP_WORDS; j++) SAME(got[j], j);
        __atomic_store_n(got - 1, release, __ATOMIC_RELEASE);
        SAME(rt_ring_reuse(ring, first + PAGE_LEN), (i64)page);
        SAME(ring[48 + p % 2], 0);
    }
    rt_ring_close(ring);
    SAME(rt_ring_take(ring, w, 1), 3);
    SAME(rt_ring_put(ring, 9, 1), 3);
}

// A delayed reader still owns its claim after the counter moves.
// Give the allocator a turn too. Only then let a whole group move the page.
static void test_ring_move(void) {
    enum { PAGE_LEN = 8192 };
    _Alignas(128) static i64 page[2 * PAGE_LEN];
    _Alignas(128) i64 ring[48 + 4] = {0};
    i64 v[GROUP_WORDS], w[GROUP_WORDS], release;
    ring[32] = 4 * PAGE_LEN - 1;
    ring[33] = 2 * PAGE_LEN + 1;
    ring[36] = 3;
    ring[37] = 256 + GROUP_WORDS - 1;
    for (int j = 0; j < GROUP_WORDS; j++) v[j] = j;
    rt_ring_guard(ring, 1);
    for (int i = 0; i < PAGE_LEN; i++) page[i + (i & -GROUP_WORDS)] = i;
    rt_ring_page(&ring[48], (i64)page);
    rt_ring_guard(ring, 0);
    for (int p = 0; p < 12; p++) {
        for (int i = 0; i < PAGE_LEN; i += GROUP_WORDS) {
            const int sent = put_batch(ring, v);
            SAME(sent, 1);
            if (!sent) return;
        }
        SAME(ring[48 + p % 4], (i64)page);
        SAME(ring[39], PAGE_LEN * p);
        i64 *got = rt_ring_read_block(ring, &release, GROUP_WORDS);
        CHECK(got != NULL);
        if (!got) return;
        for (int i = GROUP_WORDS; i < PAGE_LEN; i += GROUP_WORDS) {
            if (i == GROUP_WORDS && p % 2 == 0) {
                for (int j = 0; j < GROUP_WORDS; j++) {
                    SAME(rt_ring_take(ring, &w[j], 0), 0);
                    SAME(w[j], j);
                }
            } else {
                SAME(take_batch(ring, w), 1);
                for (int j = 0; j < GROUP_WORDS; j++) SAME(w[j], j);
            }
        }
        SAME(rt_ring_len(ring), 0);
        SAME(put_batch(ring, v), 0);
        for (int j = 0; j < GROUP_WORDS; j++) SAME(got[j], j);
        __atomic_store_n(got - 1, release, __ATOMIC_RELEASE);
        rt_ring_guard(ring, 1);
        SAME(put_batch(ring, v), 0);
        SAME(ring[48 + p % 4], (i64)page);
        rt_ring_guard(ring, 0);
    }
    rt_ring_close(ring);
    SAME(put_batch(ring, v), 0);
    SAME(rt_ring_take(ring, w, 1), 3);
}

// These optional entry points belonged to IR using a 16-byte
// stride. An old call must never acquire a block of contiguous words.
static void test_old_claim(void) {
    _Alignas(128) i64 ring[48 + 4 * GROUP_WORDS];
    ring_new(ring, 2 * GROUP_WORDS, 2 * GROUP_WORDS);
    i64 mark = 1234;
    SAME(rt_ring_read128(ring, &mark) == NULL, 1);
    SAME(rt_ring_write128(ring, &mark) == NULL, 1);
    SAME(mark, 1234);
    SAME(rt_ring_len(ring), 0);
    ring_new(ring, 2 * GROUP_WORDS, 2 * GROUP_WORDS);
    for (int i = 0; i < GROUP_WORDS; i++) SAME(rt_ring_put(ring, -i, 0), 0);
    mark = 5678;
    SAME(rt_ring_read_block(ring, &mark, 1) == NULL, 1);
    SAME(rt_ring_write_block(ring, &mark, GROUP_WORDS - 1) == NULL, 1);
    SAME(rt_ring_write128(ring, &mark) == NULL, 1);
    SAME(rt_ring_read128(ring, &mark) == NULL, 1);
    SAME(mark, 5678);
    SAME(rt_ring_len(ring), GROUP_WORDS);
}

// Keep every block claimed before publishing any of them. A claim
// for the wrong length must leave both the position and output intact.
static void test_entire_layout(int n, int single) {
    _Alignas(128) i64 ring[48 + 512];
    int places = 2;
    while (places < n) places *= 2;
    ring_new(ring, places, n);
    if (single) {
        ring[37] = n - 1;
        ring[38] = 0;
        for (int i = 0; i < n; i++) ring[48 + i] = i;
    }
    const int first = ring[37] + 1;
    const int blocks = first == n ? 1 : 2;
    const int width[2] = {first, n - first};
    i64 mark = 123;
    SAME(rt_ring_read_block(ring, &mark, first) == NULL, 1);
    SAME(rt_ring_write_block(ring, &mark, first - 1) == NULL, 1);
    SAME(rt_ring_read_block(ring, &mark, first + 1) == NULL, 1);
    SAME(rt_ring_write_block(ring, &mark, first + 1) == NULL, 1);
    if (blocks == 2) SAME(rt_ring_write_block(ring, &mark, n) == NULL, 1);
    SAME(mark, 123);
    SAME(rt_ring_len(ring), 0);
    for (int rep = 0; rep < 11; rep++) {
        i64 *p[2], release[2], val;
        for (int k = 0; k < blocks; k++) {
            p[k] = rt_ring_write_block(ring, &release[k], width[k]);
            if (!p[k]) { CHECK(0 && "empty ring must fit all blocks"); return; }
            const int pad = k + 1 == blocks ? ring[38] : 0;
            SAME(p[k] == ring + 48 + 2 * k * first + pad + width[k], 1);
            for (int i = 0; i < width[k]; i++) p[k][i] = k * first + i + rep;
        }
        SAME(rt_ring_len(ring), n);
        SAME(rt_ring_put(ring, -1, 0), 2);
        SAME(rt_ring_take(ring, &val, 0), 2);
        SAME(rt_ring_read_block(ring, &val, first) == NULL, 1);
        for (int k = blocks - 1; k >= 0; k--) {
            SAME(rt_ring_take(ring, &val, 0), 2);
            __atomic_store_n(p[k] - 1, release[k], __ATOMIC_RELEASE);
        }
        if (rep & 1) {
            for (int i = 0; i < n; i++) {
                SAME(rt_ring_take(ring, &val, 0), 0);
                SAME(val, i + rep);
                SAME(rt_ring_len(ring), n - 1 - i);
            }
            for (int i = 0; i < n; i++) SAME(rt_ring_put(ring, i + rep, 0), 0);
        }
        for (int k = 0; k < blocks; k++) {
            p[k] = rt_ring_read_block(ring, &release[k], width[k]);
            if (!p[k]) { CHECK(0 && "full ring must yield all blocks"); return; }
            for (int i = 0; i < width[k]; i++) SAME(p[k][i], k * first + i + rep);
        }
        SAME(rt_ring_len(ring), 0);
        SAME(rt_ring_put(ring, -1, 0), 2);
        SAME(rt_ring_write_block(ring, &val, first) == NULL, 1);
        for (int k = blocks - 1; k >= 0; k--) {
            SAME(rt_ring_put(ring, -1, 0), 2);
            __atomic_store_n(p[k] - 1, release[k], __ATOMIC_RELEASE);
        }
        if (rep & 2) {
            for (int i = 0; i < n; i++) SAME(rt_ring_put(ring, i, 0), 0);
            for (int i = 0; i < n; i++) {
                SAME(rt_ring_take(ring, &val, 0), 0);
                SAME(val, i);
            }
        }
        SAME(rt_ring_len(ring), 0);
    }
    rt_ring_close(ring);
    SAME(rt_ring_write_block(ring, &mark, first) == NULL, 1);
    SAME(rt_ring_take(ring, &mark, 0), 3);
}
static void test_entire_ring(int n) {
    test_entire_layout(n, 0);
    test_entire_layout(n, 1);
}
// The logical end may fall inside a group. Physical turns on their
// own cannot prove room in a ring rounded up to a power of two.
static void test_ring_odd(int cap) {
    _Alignas(128) i64 ring[48 + 2048];
    i64 a[GROUP_WORDS], b[GROUP_WORDS];
    int places = cap <= 512 ? 512 : 1024;
    int whole = (cap / GROUP_WORDS) * GROUP_WORDS;
    ring_new(ring, places, cap);
    SAME(take_batch(ring, b), 0);
    for (int n = 0; n < whole; n += GROUP_WORDS) {
        for (int j = 0; j < GROUP_WORDS; j++) a[j] = n + j;
        if (!put_batch(ring, a)) { CHECK(0 && "an initial whole group must fit"); return; }
    }
    SAME(put_batch(ring, a), 0);
    SAME(rt_ring_len(ring), whole);

    // A receiver has claimed the prefix but has yet to release it.
    // The writer must observe its turn before using any of that room.
    i64 mark;
    i64 *p = rt_ring_read_block(ring, &mark, GROUP_WORDS);
    if (!p) { CHECK(0 && "a complete group must be available"); return; }
    SAME(put_batch(ring, a), 0);
    for (int i = 0; i < GROUP_WORDS; i++) SAME(p[i], i);
    __atomic_store_n(p - 1, mark, __ATOMIC_RELEASE);
    for (int j = 0; j < GROUP_WORDS; j++) a[j] = whole + j;
    SAME(put_batch(ring, a), 1);
    SAME(put_batch(ring, a), 0);

    // A single consumer (or a group that fell back) may free
    // all the turns separately. Batched sends can resume after it.
    for (int j = 0; j < GROUP_WORDS; j++) {
        i64 one;
        SAME(rt_ring_take(ring, &one, 0), 0);
        SAME(one, GROUP_WORDS + j);
    }
    for (int j = 0; j < GROUP_WORDS; j++) a[j] += GROUP_WORDS;
    SAME(put_batch(ring, a), 1);
    SAME(put_batch(ring, a), 0);

    // Keep wrapping the physical ring, then fill up to the exact
    // requested limit with single sends after each group read.
    int first = 2 * GROUP_WORDS, next = whole + 2 * GROUP_WORDS;
    for (int round = 0; round < 17; round++) {
        if (!take_batch(ring, b)) { CHECK(0 && "group read"); return; }
        for (int i = 0; i < GROUP_WORDS; i++) {
            SAME(b[i], first + i);
            a[i] = next + i;
        }
        first += GROUP_WORDS;
        if (!put_batch(ring, a)) { CHECK(0 && "group write"); return; }
        next += GROUP_WORDS;
        SAME(put_batch(ring, a), 0);
        SAME(rt_ring_len(ring), whole);
    }
    for (int round = 0; round < 11; round++) {
        while (next - first < cap) {
            SAME(rt_ring_put(ring, next, 0), 0);
            next++;
        }
        SAME(rt_ring_len(ring), cap);
        SAME(rt_ring_put(ring, -1, 0), 2);
        if (!take_batch(ring, b)) { CHECK(0 && "mixed group read"); return; }
        for (int i = 0; i < GROUP_WORDS; i++) SAME(b[i], first + i);
        first += GROUP_WORDS;
    }
    rt_ring_close(ring);
    i64 v;
    while (first < next) {
        SAME(rt_ring_take(ring, &v, 0), 0);
        SAME(v, first);
        first++;
    }
    SAME(rt_ring_take(ring, &v, 0), 3);
    SAME(rt_ring_len(ring), 0);
}

// A failed attempt leaves the sequence and the destination unchanged.
// In particular an individual release of the last cell does not
// prove that earlier turns are ready.
// The waiter and close tests exercise a full 128-word claim.
// Keep that configuration as well as the split ring in test_entire_ring.
static void one_full_block(i64 *ring) {
    ring_new(ring, GROUP_WORDS, GROUP_WORDS);
    ring[37] = GROUP_WORDS - 1;
    for (int i = 0; i < GROUP_WORDS; i++) ring[48 + i] = i;
}
static void test_ring_batch(void) {
    _Alignas(128) i64 ring[48 + 4 * GROUP_WORDS];
    i64 a[GROUP_WORDS], b[GROUP_WORDS];
    for (int i = 0; i < GROUP_WORDS; i++) { a[i] = i & 1 ? i : -i; b[i] = 77; }
    a[0] = INT64_MIN;
    a[9] = INT64_MAX;
    for (int i = 0; i < 4; i++) {
        const int cap[4] = {1, 16, GROUP_WORDS - 1, 2 * GROUP_WORDS - 1};
        ring_new(ring, 2 * GROUP_WORDS, cap[i]);
        SAME(take_batch(ring, b), 0);
        SAME(put_batch(ring, a), 0);
        SAME(rt_ring_len(ring), 0);
    }
    ring_new(ring, 2 * GROUP_WORDS, 2 * GROUP_WORDS);
    SAME(take_batch(ring, b), 0);
    ring[48 + 17] = 16;
    SAME(put_batch(ring, a), 0);
    SAME(rt_ring_len(ring), 0);
    ring[48 + 17] = 17;
    SAME(put_batch(ring, a), 1);
    // Standalone completions in arbitrary order, with a claim still in flight.
    for (int i = 0; i < GROUP_WORDS; i++) ring[48 + i] = i + 1;
    ring[48 + 17] = 17;
    SAME(take_batch(ring, b), 0);
    SAME(rt_ring_len(ring), GROUP_WORDS);
    for (int i = 0; i < GROUP_WORDS; i++) SAME(b[i], 77);
    ring[48 + 17] = 18;
    SAME(put_batch(ring, a), 1);
    SAME(put_batch(ring, a), 0);
    SAME(rt_ring_len(ring), 2 * GROUP_WORDS);
    SAME(take_batch(ring, b), 1);
    for (int i = 0; i < GROUP_WORDS; i++) SAME(b[i], a[i]);
    for (int i = 0; i < GROUP_WORDS; i++) { i64 v; SAME(rt_ring_take(ring, &v, 0), 0); SAME(v, a[i]); }
    for (int i = 0; i < GROUP_WORDS; i++) SAME(rt_ring_put(ring, a[i], 0), 0);
    rt_ring_close(ring);
    SAME(put_batch(ring, a), 0);
    SAME(take_batch(ring, b), 1);
    for (int i = 0; i < GROUP_WORDS; i++) SAME(b[i], a[i]);
    SAME(take_batch(ring, b), 0);
    SAME(rt_ring_len(ring), 0);

    // Registration of an opposite waiter forces the single-word path.
    one_full_block(ring);
    SAME(take_batch(ring, b), 0);
    i64 v;
    SAME(rt_ring_take(ring, &v, 1), 2);
    SAME(put_batch(ring, a), 0);
    SAME(rt_ring_put(ring, 5, 0), 1);
    SAME(rt_ring_take(ring, &v, 2), 0);
    SAME(v, 5);
    SAME(put_batch(ring, a), 0);   // would cross the end
    for (int i = 0; i < GROUP_WORDS - 1; i++) {
        SAME(rt_ring_put(ring, i, 0), 0);
        SAME(rt_ring_take(ring, &v, 0), 0);
        SAME(v, i);
    }
    SAME(put_batch(ring, a), 1);
    SAME(rt_ring_put(ring, 37, 1), 2);
    SAME(take_batch(ring, b), 0);
    SAME(rt_ring_take(ring, &v, 0), 1);
    SAME(v, a[0]);
    SAME(rt_ring_put(ring, 37, 2), 0);
    SAME(rt_ring_len(ring), GROUP_WORDS);
    SAME(ring[34], 0);
    SAME(ring[35], 0);

    // A group claimed just before close still belongs to the queue.
    // The waiter that arrived after the claim must get a bounded retry.
    one_full_block(ring);
    ring[0] = GROUP_WORDS;
    rt_ring_close(ring);
    SAME(rt_ring_take(ring, &v, 0), 2);
    SAME(rt_ring_take(ring, &v, 1), 10);
    for (int i = 0; i < GROUP_WORDS; i++) ring[48 + GROUP_WORDS + i] = a[i];
    ring[48 + GROUP_WORDS - 1] = INT64_MIN + GROUP_WORDS;
    SAME(rt_ring_take(ring, &v, 2), 0);
    SAME(v, a[0]);
    for (int i = 1; i < GROUP_WORDS; i++) {
        SAME(rt_ring_take(ring, &v, 0), 0);
        SAME(v, a[i]);
    }
    SAME(rt_ring_take(ring, &v, 0), 3);
    SAME(ring[34], 0);
    SAME(rt_ring_len(ring), 0);

    // Full groups and individual claims can alternate. Drain a prefix
    // of a published group, wrap, and fill the vacated places again.
    // The remaining suffix must still be readable after each wrap.
    for (int n = 1; n <= GROUP_WORDS; n++) {
        ring_new(ring, 2 * GROUP_WORDS, 2 * GROUP_WORDS);
        SAME(put_batch(ring, a), 0);
        SAME(rt_ring_len(ring), 0);
        SAME(take_batch(ring, b), 0);
        SAME(put_batch(ring, a), 1);
        SAME(put_batch(ring, a), 1);
        for (int i = 0; i < n; i++) {
            SAME(rt_ring_take(ring, &v, 0), 0);
            SAME(v, a[i]);
            SAME(rt_ring_put(ring, ~v, 0), 0);
        }
        for (int i = n; i < GROUP_WORDS; i++) {
            SAME(rt_ring_take(ring, &v, 0), 0);
            SAME(v, a[i]);
        }
        SAME(take_batch(ring, b), 1);
        for (int i = 0; i < GROUP_WORDS; i++) SAME(b[i], a[i]);
        for (int i = n; i < GROUP_WORDS; i++) SAME(rt_ring_put(ring, ~a[i], 0), 0);
        SAME(take_batch(ring, b), 1);
        for (int i = 0; i < GROUP_WORDS; i++) SAME(b[i], ~a[i]);
        for (int i = 0; i < GROUP_WORDS; i++) {
            SAME(rt_ring_put(ring, a[i], 0), 0);
            SAME(rt_ring_take(ring, &v, 0), 0);
            SAME(v, a[i]);
        }
        SAME(put_batch(ring, a), 1);
        SAME(take_batch(ring, b), 1);
        for (int i = 0; i < GROUP_WORDS; i++) SAME(b[i], a[i]);
        SAME(rt_ring_len(ring), 0);
    }
}

// Mix single operations, failed claims and full groups. Each value
// identifies its sender and sequence. A receiver must see each sender
// in increasing order and together they must see each value once.
typedef struct {
    i64 *ring;
    int senders, n;
    u32 came, room;
    atomic_int left, wrong;
    atomic_uchar *seen;
} Traffic;
typedef struct { Traffic *q; int id; } Stream;

static int block_size(i64 *ring, int take) {
    const int cap = ring[33];
    if (cap >= 256) return GROUP_WORDS;
    const int first = ring[37] + 1;
    u64 pos = __atomic_load_n(ring + (take ? 16 : 0), __ATOMIC_RELAXED);
    return pos % cap == first ? cap - first : first;
}
static void *ring_group_thread(void *env) {
    Stream *s = env;
    Traffic *q = s->q;
    i64 batch[256];
    if (s->id < q->senders) {
        for (int i = 0; i < q->n;) {
            int width = block_size(q->ring, 0);
            i64 x = (i64)s->id * q->n + i;
            if (i + width <= q->n && (i + s->id) % 7 != 5) {
                for (int j = 0; j < width; j++) batch[j] = x + j;
                if (put_block(q->ring, batch, width)) { i += width; continue; }
            }
            if (!ring_send(q->ring, x, &q->came, &q->room)) { atomic_fetch_add(&q->wrong, 1); break; }
            i++;
        }
        if (atomic_fetch_sub(&q->left, 1) == 1) {
            rt_ring_close(q->ring);
            ring_signal(&q->came, 1);
            ring_signal(&q->room, 1);
        }
    } else {
        int last[16] = {0};
        for (int i = 0;; i++) {
            int width = block_size(q->ring, 1);
            int k = width;
            if ((i + s->id) % 11 == 0 || !take_block(q->ring, batch, width)) {
                if (!ring_recv(q->ring, batch, &q->came, &q->room)) break;
                k = 1;
            }
            for (int j = 0; j < k; j++) {
                i64 x = batch[j];
                if (x < 0 || x >= q->senders * q->n) { atomic_fetch_add(&q->wrong, 1); continue; }
                int sender = (int)(x / q->n);
                int number = (int)(x % q->n) + 1;
                if (atomic_exchange(q->seen + x, 1) || number <= last[sender]) atomic_fetch_add(&q->wrong, 1);
                last[sender] = number;
            }
        }
    }
    return NULL;
}
static void ring_mix(int senders, int takers, int places, int cap, int n) {
    _Alignas(128) i64 ring[48 + 2048];
    ring_new(ring, places, cap);
    Traffic q = {.ring = ring, .senders = senders, .n = n, .left = senders, .seen = calloc(senders * n, sizeof(atomic_uchar))};
    pthread_t threads[32];
    Stream s[32];
    for (int i = 0; i < senders + takers; i++) {
        s[i] = (Stream){&q, i};
        SAME(pthread_create(&threads[i], NULL, ring_group_thread, &s[i]), 0);
    }
    for (int i = 0; i < senders + takers; i++) pthread_join(threads[i], NULL);
    SAME(q.wrong, 0);
    int missing = 0;
    for (int i = 0; i < senders * n; i++) if (!atomic_load(q.seen + i)) missing++;
    SAME(missing, 0);
    free(q.seen);
    SAME(rt_ring_len(ring), 0);
    SAME(ring[34], 0);
    SAME(ring[35], 0);
}
#endif

static void test_ring(void) {
    test_ring_word();
#if defined(__aarch64__)
    test_ring_batch();
    test_old_claim();
    test_ring_pages();
    test_ring_reuse();
    test_ring_move();
    test_ring_span();
    test_ring_narrow();
    test_ring_interleaved(4, 3);
    test_ring_interleaved(32, 32);
    test_ring_interleaved(256, 256);
    test_ring_interleaved(512, 257);
    for (int n = 2; n < 256; n++) test_entire_ring(n);
    ring_mix(3, 5, 2, 2, 503);
    ring_mix(1, 1, 4, 3, 1024);
    ring_mix(3, 5, 32, 31, 997);
    ring_mix(1, 1, 64, 63, 2047);
    ring_mix(5, 3, 128, 127, 997);
    ring_mix(3, 2, 256, 255, 2047);
    test_ring_odd(257);
    test_ring_odd(511);
    test_ring_odd(513);
    test_ring_odd(1000);
    test_ring_odd(1023);
    ring_mix(1, 1, GROUP_WORDS, GROUP_WORDS, 4097);
    ring_mix(3, 5, 2 * GROUP_WORDS, 2 * GROUP_WORDS, 8191);
    ring_mix(7, 3, 1024, 1024, 4099);
    ring_mix(3, 5, 512, 257, 4099);
    ring_mix(3, 2, 1024, 1000, 4097);
#endif
    i64 n = 3000 * scale;
    int sides[][2] = {{1, 1}, {1, 4}, {4, 1}, {3, 3}, {6, 6}};
    i64 rings[][2] = {{2, 1}, {2, 2}, {4, 3}, {64, 40}, {1024, 1024}};
    for (int i = 0; i < 5; i++) for (int k = 0; k < 5; k++) ring_round(sides[i][0], sides[i][1], rings[k][0], rings[k][1], rings[k][0] < 8 ? n / 3 : n, 0);
    test_ring_held(4);
    test_ring_held(64);
    // Many more threads than cores, in both directions and with little room
    ring_round(80, 20, 64, 64, 60 * scale, 1);
    ring_round(20, 80, 64, 64, 240 * scale, 1);
    ring_round(50, 50, 64, 40, 100 * scale, 1);
    ring_round(60, 40, 2, 1, 5 * scale, 1);
    nothing_left("ring");
}

// How a scope ends when one of its tasks fails: at the next start, the next wait or the end, whoever holds the task
typedef struct { int how, held; atomic_llong sum; } Fails;

static void scope_fails(void *env) {
    Fails *f = env;
    Scope outer, s;
    rt_scope_begin(&outer, NEVER);
    Task *w = job(job_waits, &f->sum, 0);
    rt_spawn(w);
    rt_scope_begin(&s, NEVER);
    for (int i = 0; i < 3; i++) { Task *t = job(job_waits, &f->sum, 0); rt_spawn(t); if (i & 1) rt_task_drop(t); }
    Task *t = job(f->held & 4 ? job_bad_result : job_fails, 0, 4711), *other = job(job_adds, &f->sum, 0);
    rt_spawn(t);
    if (f->held & 1) spin(300);
    if (!(f->held & 2)) rt_task_drop(t);
    if (f->how == 0) for (;;) { rt_spawn(job(job_adds, &f->sum, 0)); rt_yield(); }
    if (f->how == 1) { rt_spawn(other); for (;;) { rt_join(other); rt_yield(); } }
    if (f->how == 2) rt_scope_end(&s);
    // What it does because it was asked to end is not the reason
    if (f->how == 3) { u32 word = 0; while (rt_wait(&word, 0, -1) != 2) {} rt_panic("late", 4); }
    CHECK(!"it goes on");
}

static void base_fails(void *env) {                 // no scope but that of the task, and everything is forgotten
    Fails *f = env;
    Task *t = job(job_waits, &f->sum, 0);
    rt_spawn(t);
    rt_task_drop(t);
    rt_spawn(job(job_waits, &f->sum, 0));
    rt_spawn(job(job_waits, &f->sum, 0));
    rt_spawn(job(job_fails, 0, 4711));
    job(job_adds, &f->sum, 1000);                   // never started
}

// The other way round: the code of the scope fails first, its tasks because of that
static void job_late(void *env) { u32 word = 0; while (rt_wait(&word, 0, -1) != 2) {} rt_panic("late", 4); }
static void code_fails(void *env) {
    Scope s;
    rt_scope_begin(&s, NEVER);
    for (int i = 0; i < 6; i++) { Task *t = job(job_late, env, 0); rt_spawn(t); if (i & 1) rt_task_drop(t); }
    spin(200);
    rt_panic("early", 5);
}

// A task that never begins because of a failure fails with the same record
static atomic_int never_began;
static void joins_later(void *env) {
    Scope s;
    Task *before = job(job_adds, env, 1), *bad = job(job_fails, 0, 4711), *behind = job(job_adds, env, 1);
    rt_spawn(before);
    rt_spawn(bad);
    rt_spawn(behind);
    rt_task_drop(bad);
    while (!rt_cancelled()) rt_yield();
    rt_scope_begin(&s, NEVER);
    for (int i = 0; i < 2; i++) {
        Task *t = i ? behind : before;
        if (rt_join(t)) {
            i64 got;
            memcpy(&got, t->trap.text, 8);
            SAME(got, 4711);
            atomic_fetch_add(&never_began, 1);
        }
        rt_task_drop(t);
    }
    rt_scope_end(&s);
}

static void test_scope_fails(void) {
    for (int i = 0; i < 40 * scale; i++) {
        Fails f = {i % 4, i / 4 % 6, 0};
        if (f.how != 2) f.held &= ~2;               // only the end of the scope asks for tasks that somebody holds
        i64 got = 0;
        Task t = {0};
        SAME(rt_run(&t, scope_fails, &f), 1);
        if (f.held & 4) CHECK(t.trap.text_bytes == 5 && !memcmp(t.trap.text, "close", 5));
        else { memcpy(&got, t.trap.text, 8); SAME(got, 4711); }
        CHECK(f.sum <= 4);                          // those that had begun were asked to end, the others never began
        f.sum = 0;
        SAME(rt_run(&t, base_fails, &f), 1);
        memcpy(&got, t.trap.text, 8);
        SAME(got, 4711);
        CHECK(f.sum <= 3);
        SAME(rt_run(&t, code_fails, &f.sum), 1);
        CHECK(t.trap.text_bytes == 5 && !memcmp(t.trap.text, "early", 5));
        SAME(rt_run(&t, joins_later, &f.sum), 1);
        memcpy(&got, t.trap.text, 8);
        SAME(got, 4711);
    }
    CHECK(never_began > 0 || rt_threads() > 1);
    nothing_left("scope with a failing task");
}

// Trees of scopes with everything at random. Each task adds one when it begins and takes it back when it ends, so
// behind the end of a scope the count is what it was before
typedef struct { atomic_llong *live; u64 seed; int depth; } Tree;

static void tree(void *env) {
    Tree *me = env;
    atomic_llong live = 0;
    u64 seed = me->seed | 1;
    atomic_fetch_add(me->live, 1);
    Task *held[4] = {0};
    Region r = {0};
    int scopes = 1 + dice(&seed) % 2;
    for (int k = 0; k < scopes; k++) {
        Scope s;
        rt_scope_begin(&s, NEVER);
        int n = me->depth ? dice(&seed) % 6 : 0, h = 0;
        for (int i = 0; i < n; i++) {
            Task *t = rt_task_new();
            Tree *sub = take(&t->region, sizeof(Tree));
            *sub = (Tree){&live, (u64)dice(&seed) << 20 | dice(&seed), me->depth - 1};
            t->fn = tree;
            t->env = sub;
            if (dice(&seed) % 20 == 0) { rt_task_drop(t); continue; }
            rt_spawn(t);
            switch (dice(&seed) % 4) {
            case 0: if (rt_join(t)) rt_trap_pass(&t->trap); rt_task_drop(t); break;
            case 1: if (h < 4) { held[h++] = t; break; } // else as in the next case
            case 2: rt_task_drop(t); break;
            case 3: if (rt_join(t)) rt_trap_pass(&t->trap); rt_region_join(&r, &t->region); break;
            }
            if (dice(&seed) % 300 == 0) rt_panic("tree", 4);
        }
        rt_scope_end(&s);
        SAME(live, 0);
        while (h > 0) { SAME(held[--h]->state, FINISHED); rt_task_drop(held[h]); }
    }
    rt_region_free(&r);
    atomic_fetch_sub(me->live, 1);
}

static void test_trees(void) {
    int failed = 0;
    for (u64 i = 1; i <= 20 * (u64)scale; i++) {
        atomic_llong live = 0;
        Tree root = {&live, i * 0x9E3779B97F4A7C15, 4};
        Task t = {0};
        if (rt_run(&t, tree, &root)) { failed++; CHECK(t.trap.text_bytes == 4); } else SAME(live, 0);
    }
    CHECK(failed > 0 || scale < 5);
    nothing_left("trees");
}

// A time limit reaches everything that runs in the scope, however deep
static void limited(void *env) {
    Job *j = env;
    u32 word = 0;
    Scope s;
    rt_scope_begin(&s, NEVER);                      // not later than the one around
    CHECK(rt_deadline(NEVER) < NEVER);
    if (j->n) { Task *t = job(limited, j->sum, j->n - 1); rt_spawn(t); rt_task_drop(t); }
    while (rt_wait(&word, 0, 5000000000) != 2) {}
    atomic_fetch_add(j->sum, 1);
    rt_scope_end(&s);
}

// The same for a thread that sleeps because of a descriptor
static void waits_for_byte(void *env) {
    Job *j = env;
    SAME(rt_fd_ready(j->n, 1, NEVER), -RUSH_ECANCELED);
    atomic_fetch_add(j->sum, 1);
}

static void test_descriptor(void) {
    int fd[2];
    SAME(pipe(fd), 0);
    for (int i = 0; i < 2 * scale; i++) {
        atomic_llong sum = 0;
        Scope s;
        i64 t0 = rt_now();
        rt_scope_begin(&s, i & 1 ? NEVER : t0 + 3000000);
        Task *t = job(waits_for_byte, &sum, fd[0]);
        rt_spawn(t);
        if (i & 1) {
            if (i & 2) usleep(500);
            rt_cancel(t);
            atomic_fetch_add(&sum, 1);
        } else waits_for_byte(&(Job){&sum, fd[0]});
        SAME(rt_join(t), 0);
        rt_task_drop(t);
        rt_scope_end(&s);
        SAME(sum, 2);
        CHECK(rt_now() - t0 < 2000000000 && ((i & 1) || rt_now() - t0 >= 3000000));
    }
    close(fd[0]);
    close(fd[1]);
}

static void test_deadline(void) {
    for (int i = 0; i < scale; i++) {
        atomic_llong sum = 0;
        i64 t0 = rt_now(), end = t0 + 1000000 * (1 + i % 5);
        Scope s, late;
        rt_scope_begin(&s, end);
        SAME(rt_deadline(end - 1), end - 1);
        SAME(rt_deadline(end + 1), end);
        rt_scope_begin(&late, end + 1000000000);
        SAME(late.deadline, end);
        CHECK(!rt_cancelled() || rt_now() >= end);
        Task *t = job(limited, &sum, 5);
        rt_spawn(t);
        rt_task_drop(job(limited, &sum, 100));      // was not started
        u32 word = 0;
        while (rt_wait(&word, 0, -1) != 2) {}
        CHECK(rt_now() >= end);
        CHECK(rt_cancelled());
        rt_scope_end(&late);
        rt_scope_end(&s);
        rt_task_drop(t);
        SAME(sum, 6);
        CHECK(rt_now() < end + 2000000000);
        SAME(rt_cancelled(), 0);
        SAME(rt_wait(&word, 0, 1000), 1);
    }
}

// Tasks that wait for each other work with every number of threads: when the only one waits, another one runs
typedef struct { atomic_uint full, empty; i64 sum; } Slot;
static void slot_wait(atomic_uint *word, u32 value) { u32 now; while ((now = atomic_load(word)) != value) rt_wait(word, now, -1); }
static void consumer(void *env) {
    Slot *s = *(Slot **)env;
    for (int i = 0; i < 100; i++) { slot_wait(&s->full, 1); s->sum += i; atomic_store(&s->full, 0); rt_wake(&s->full, 1); }
}
static void test_one_thread(void) {
    i64 usual = rt_threads();
    for (int threads = 1; threads <= 3; threads++) {
        rt_threads_set(threads);
        Slot slot = {0};
        Scope s;
        rt_scope_begin(&s, NEVER);
        Task *t = rt_task_new();
        Slot **own = take(&t->region, sizeof(Slot *));
        *own = &slot;
        t->fn = consumer; t->env = own;
        rt_spawn(t);
        rt_task_drop(t);
        for (int i = 0; i < 100; i++) { slot_wait(&slot.full, 0); atomic_store(&slot.full, 1); rt_wake(&slot.full, 1); }
        rt_scope_end(&s);
        SAME(slot.sum, 4950);
        // The same with a loop that only looks
        atomic_llong sum = 0;
        t = job(job_adds, &sum, 1);
        rt_spawn(t);
        while (__atomic_load_n(&t->state, __ATOMIC_ACQUIRE) < FINISHED) rt_yield();
        SAME(rt_join(t), 0);
        rt_task_drop(t);
    }
    rt_threads_set(usual);
    nothing_left("one thread");
}

// Numbers of the threads in a loop: below the limit, each for one thread at a time, and the limit is used
typedef struct { atomic_int busy[64], seen[64], wrong; i64 limit; } Numbers;
static void takes_number(void *env, i64 from, i64 to) {
    Numbers *n = env;
    i64 me = rt_worker();
    if (me < 0 || me >= n->limit || me >= rt_threads()) { atomic_fetch_add(&n->wrong, 1); return; }
    if (atomic_exchange(&n->busy[me], 1)) atomic_fetch_add(&n->wrong, 1);
    usleep(300);
    atomic_store(&n->seen[me], 1);
    atomic_store(&n->busy[me], 0);
}

static void test_numbers(void) {
    for (i64 limit = 1; limit <= 6; limit++) {
        i64 most = 0, want = limit < rt_threads() ? limit : rt_threads();
        for (int i = 0; i < 20 && most < want; i++) {
            Numbers n = {.limit = limit};
            rt_par_on(takes_number, &n, 40, 1, limit);
            SAME(n.wrong, 0);
            i64 used = 0;
            for (int k = 0; k < 64; k++) used += n.seen[k];
            if (used > most) most = used;
        }
        SAME(most, want);
    }
    SAME(rt_worker(), 0);
}

// Tasks of a round belong to the piece that started them
static void piece_spawns(void *env, i64 from, i64 to) {
    for (i64 i = from; i < to; i++) { Task *t = job(job_adds, env, i); rt_spawn(t); if (i & 1) rt_task_drop(t); else { rt_join(t); rt_task_drop(t); } }
}
static void test_loop_spawns(void) {
    for (int i = 0; i < 5 * scale; i++) {
        atomic_llong sum = 0;
        rt_par(piece_spawns, &sum, 300, 1);
        SAME(sum, 44850);
    }
    nothing_left("tasks of loops");
}

static void test_cancel(void) {
    for (int i = 0; i < 30 * scale; i++) {
        Task t[8] = {{{0}}};
        for (int k = 0; k < 8; k++) { t[k].fn = k & 1 ? waits_for_cancel : busy_until_cancel; rt_spawn(&t[k]); }
        spin((u64)(i % 50) * 50);
        for (int k = 0; k < 8; k++) rt_cancel(&t[k]);
        for (int k = 0; k < 8; k++) SAME(rt_join(&t[k]), 0);
    }
    nothing_left("cancel");
}

// ---- waiting ----------------------------------------------------------------------------------------------------------

typedef struct { _Alignas(128) atomic_uint ball; _Alignas(128) atomic_int rounds; } Game;

static void player(void *env) {
    Game *g = env;
    u32 me = (u32)atomic_fetch_add(&g->rounds, 1);
    for (int i = 0; i < 1000 * scale; i++) {
        u32 now;
        while (((now = atomic_load_explicit(&g->ball, memory_order_acquire)) & 1) != me) rt_wait(&g->ball, now, -1);
        atomic_store_explicit(&g->ball, now + 1, memory_order_release);
        rt_wake(&g->ball, 0);
        if (i % 100 == 0) usleep(20);
    }
}

// All threads of the pool sleep in tasks that wait for one that has not begun: extra threads have to come
static atomic_uint gate;
static void at_gate(void *env) { u32 v; while ((v = atomic_load(&gate)) == 0) rt_wait(&gate, v, -1); }
static void opens_gate(void *env) { atomic_store(&gate, 1); rt_wake(&gate, 1); }

static void test_wait(void) {
    u32 word = 5;
    SAME(rt_wait(&word, 4, -1), 0);
    SAME(rt_wait(&word, 5, 0), 1);
    i64 t0 = rt_now();
    SAME(rt_wait(&word, 5, 3000000), 1);
    CHECK(rt_now() - t0 >= 3000000 && rt_now() - t0 < 2000000000);
    for (int i = 0; i < 3; i++) {
        Game g = {0};
        Task a = {.fn = player, .env = &g}, b = {.fn = player, .env = &g};
        rt_spawn(&a); rt_spawn(&b);
        SAME(rt_join(&a), 0); SAME(rt_join(&b), 0);
        SAME(g.ball, 2000 * scale);
    }
    for (int i = 0; i < 2 * scale; i++) {
        enum { N = 40 };
        Task t[N] = {{{0}}}, open = {.fn = opens_gate};
        atomic_store(&gate, 0);
        for (int k = 0; k < N; k++) { t[k].fn = at_gate; rt_spawn(&t[k]); }
        rt_spawn(&open);
        // Not rt_join: this thread would run the task itself
        while (atomic_load(&gate) == 0) rt_wait(&gate, 0, -1);
        for (int k = N - 1; k >= 0; k--) SAME(rt_join(&t[k]), 0);
        SAME(rt_join(&open), 0);
    }
    nothing_left("wait");
}

// ---- when nobody can go on ----------------------------------------------------------------------------------------------

// Each case runs in a process of its own, all at the same time. The waiting calls stand in hand-written compiled code,
// so that the message has places
static u32 word_1, word_2;
static void *wait_1[4] = {rt_wait, &word_1, 0, (void *)-1}, *wait_2[4] = {rt_wait, &word_2, 0, (void *)-1};

static void stall_join_root(void *env) {
    Task t = {.fn = code_call, .env = wait_1};
    rt_spawn(&t);
    while (__atomic_load_n(&t.state, __ATOMIC_ACQUIRE) == 0) rt_yield();      // until another thread has it
    void *join[4] = {rt_join, &t, 0, 0};
    code_call(join);
}
static void stall_join(void) { Task t = {0}; rt_run(&t, stall_join_root, 0); }

static void stall_ring_root(void *env) {
    Task a = {.fn = code_call, .env = wait_1}, b = {.fn = code_call, .env = wait_2};
    rt_spawn(&a);
    rt_spawn(&b);
    code_call(wait_1);
}
static void stall_ring(void) { Task t = {0}; rt_run(&t, stall_ring_root, 0); }

static void stall_scope_root(void *env) {
    Scope s;
    rt_scope_begin(&s, NEVER);
    Task *t = rt_task_new();
    t->fn = code_call; t->env = wait_1;
    rt_spawn(t);
    while (__atomic_load_n(&t->state, __ATOMIC_ACQUIRE) == 0) rt_yield();
    void *end[4] = {rt_scope_end, &s, 0, 0};
    code_call(end);
}
static void stall_scope(void) { Task t = {0}; rt_run(&t, stall_scope_root, 0); }

// Each holds what the other one wants. The language refuses this for Mutex, but a Once may call another one
static Shared first_value, second_value;
static atomic_int both_inside;
static void takes_both(void *env) {
    Shared *own = env ? &first_value : &second_value;
    void *lock[4] = {env ? rt_lock : rt_lock_read, env ? &second_value : &first_value, 0, 0};
    rt_lock(own);
    atomic_fetch_add(&both_inside, 1);
    while (atomic_load(&both_inside) < 2) rt_yield();
    code_call(lock);
}
static void stall_locks_root(void *env) {
    Task t = {.fn = takes_both, .env = &t};
    rt_spawn(&t);
    takes_both(0);
}
static void stall_locks(void) { Task t = {0}; rt_run(&t, stall_locks_root, 0); }

static void stall_piece(void *env, i64 from, i64 to) { if (from <= 300 && 300 < to) code_call(wait_1); else spin(100); }
static void stall_loop(void) { rt_par(stall_piece, 0, 1000, 1); }

// The last one that runs has nothing to do with it
static void works_a_while(void *env) { usleep(300000); }
static void stall_later_root(void *env) {
    Task a = {.fn = works_a_while};
    rt_spawn(&a);
    code_call(wait_1);
}
static void stall_later(void) { Task t = {0}; rt_run(&t, stall_later_root, 0); }

static void wake_1(void) { atomic_store((atomic_uint *)&word_1, 1); rt_wake(&word_1, 1); }
static void wait_for_1(void) { while (atomic_load((atomic_uint *)&word_1) == 0) rt_wait(&word_1, 0, -1); }

static void *late_thread(void *env) { usleep(2300000); wake_1(); return 0; }
static void quiet_other_thread(void) {
    pthread_t th;
    pthread_create(&th, 0, late_thread, 0);
    wait_for_1();
}

static void late_wait(void *env) { SAME(rt_wait(&word_2, 0, 2300000000), 1); wake_1(); }
static void quiet_limit(void) { Task a = {.fn = late_wait}; rt_spawn(&a); wait_for_1(); rt_join(&a); }

static void late_call(void *env) { rt_block_begin(); usleep(2300000); rt_block_end(); wake_1(); }
static void quiet_call(void) { Task a = {.fn = late_call}; rt_spawn(&a); wait_for_1(); rt_join(&a); }

static void quiet_wish(void) { alarm(3); rt_stalls(0); wait_for_1(); }

static void test_stalls(void) {
    static void (*const fn[])(void) = {stall_join, stall_ring, stall_loop, stall_later, stall_scope, stall_locks, quiet_other_thread, quiet_limit, quiet_call, quiet_wish};
    enum { N = sizeof fn / sizeof *fn };
#define HEAD "error: every task waits for another one, nobody can go on\n"
#define PLACE "  --> prices.rush:50:9 in call\n"
    static const char *const want[N] = {
        HEAD "task 1 waits for task 2\n" PLACE "task 2 waits\n" PLACE,
        HEAD "task 1 waits\n" PLACE "task 2 waits\n" PLACE "task 3 waits\n" PLACE,
        0, HEAD "task 1 waits\n" PLACE, HEAD "task 1 waits for the tasks it has started\n" PLACE "task 2 waits\n" PLACE,
        HEAD "task 1 waits\n" PLACE "task 2 waits\n" PLACE, "", "", "", ""};
    static const int status[N] = {101, 101, 101, 101, 101, 101, 0, 0, 0, 1014};
    Child c[N];
    for (int i = 0; i < N; i++) c[i] = child_start(fn[i]);
    for (int i = 0; i < N; i++) {
        char text[2000];
        SAME(child_end(c[i], text, sizeof text), status[i]);
        if (want[i] ? strcmp(text, want[i]) : strncmp(text, HEAD, strlen(HEAD))) { failures++; fprintf(stderr, "stall %d: wrote\n%s\n", i, text); }
    }
}

// ---- the pool as a whole --------------------------------------------------------------------------------------------------

static void test_threads(void) {
    i64 usual = rt_threads();
    for (i64 n = 1; n <= 20; n += 3) {
        rt_threads_set(n);
        SAME(rt_threads(), n);
        cover_once(1000, 1, 20, -1);
        Fib f = {12, 0};
        fib(&f);
        SAME(f.result, 144);
    }
    rt_threads_set(1000);
    SAME(rt_threads(), 64);
    cover_once(10000, 1, 20, -1);
    rt_threads_set(usual);
    for (int i = 0; i < 3 * scale; i++) {
        cover_once(200, 1, 20, -1);
        rt_threads_stop();
        nothing_left("stopped");
    }
}

#if defined(__APPLE__) && defined(__aarch64__)
enum { SEED_COUNT = 67, SEED_THREADS = 8 };
typedef struct { unsigned char bytes[16]; } MapSeed;
static void *collect_seeds(void *data) {
    MapSeed *out = data;
    Scope s;
    rt_scope_begin(&s, NEVER);
    for (int i = 0; i < SEED_COUNT; ++i) {
        unsigned char buf[18] = {23, [17] = 45};
        rt_map_seed(buf + 1);
        CHECK(buf[0] == 23 && buf[17] == 45);
        memcpy(out[i].bytes, buf + 1, sizeof(MapSeed));
    }
    rt_scope_end(&s);
    return 0;
}

// A child cannot use the unconsumed portion of its parent's buffer.
static void test_map_seeds(void) {
    MapSeed seeds[SEED_COUNT * SEED_THREADS], child[2], mine[2];
    pthread_t workers[SEED_THREADS];
    int made = 0;
    for (; made < SEED_THREADS; ++made) {
        if (pthread_create(&workers[made], 0, collect_seeds, seeds + made * SEED_COUNT)) break;
    }
    for (int i = 0; i < made; ++i) SAME(pthread_join(workers[i], 0), 0);
    SAME(made, SEED_THREADS);
    if (made != SEED_THREADS) return;
    for (int i = 0; i < SEED_THREADS * SEED_COUNT; ++i) {
        for (int j = 0; j < i; ++j) CHECK(memcmp(&seeds[i], &seeds[j], sizeof(MapSeed)) != 0);
    }
    int fds[2];
    if (pipe(fds)) { CHECK(0); return; }
    rt_map_seed(&mine[0]);
    pid_t pid = fork();
    if (pid == 0) {
        close(fds[0]);
        rt_map_seed(&child[0]);
        rt_map_seed(&child[1]);
        _exit(write(fds[1], child, sizeof child) == sizeof child ? 0 : 1);
    }
    close(fds[1]);
    if (pid < 0) { CHECK(0); close(fds[0]); return; }
    rt_map_seed(&mine[0]);
    rt_map_seed(&mine[1]);
    ssize_t n = read(fds[0], child, sizeof child);
    close(fds[0]);
    int status = -1;
    SAME(waitpid(pid, &status, 0), pid);
    SAME(status, 0);
    SAME(n, sizeof child);
    if (n == sizeof child) {
        for (int i = 0; i < 2; ++i) CHECK(memcmp(&mine[i], &child[i], sizeof(MapSeed)) != 0);
    }
}
#endif

static void in_fork(void) {
    cover_once(1000, 1, 20, -1);
    Fib f = {12, 0};
    fib(&f);
    SAME(f.result, 144);
    rt_after_fork();
    rt_threads_stop();
    rt_memory_limit(1ull << 40);
    SAME(rt_memory(2), 0);
}

// Tasks that have not begun: the child runs those of the thread that has called fork, the others belong to the parent
static atomic_llong mine, others;
static atomic_int others_wait;
static void *others_spawn(void *env) {
    Scope s;
    rt_scope_begin(&s, NEVER);
    for (int i = 0; i < 20; i++) { Task *t = job(job_adds, &others, 1); rt_spawn(t); rt_task_drop(t); }
    atomic_store(&others_wait, 1);
    while (atomic_load(&others_wait) == 1) usleep(100);
    rt_scope_end(&s);
    return 0;
}

static void test_fork_tasks(void) {
    i64 usual = rt_threads();
    rt_threads_set(1);                              // so nobody begins them
    pthread_t th;
    pthread_create(&th, 0, others_spawn, 0);
    while (!atomic_load(&others_wait)) usleep(100);
    Scope s;
    rt_scope_begin(&s, NEVER);
    for (int i = 0; i < 20; i++) { Task *t = job(job_adds, &mine, 1); rt_spawn(t); rt_task_drop(t); }
    pid_t pid = fork();
    if (pid == 0) alarm(20);
    rt_scope_end(&s);
    if (pid == 0) _exit(mine == 20 && others == 0 ? 0 : 1);
    int status = -1;
    waitpid(pid, &status, 0);
    SAME(status, 0);
    SAME(mine, 20);
    atomic_store(&others_wait, 2);
    pthread_join(th, 0);
    SAME(others, 20);
    rt_threads_set(usual);
    nothing_left("fork with tasks");
}

static atomic_int fork_stop;
static void *fork_noise(void *env) { while (!atomic_load(&fork_stop)) many_thread(0); return 0; }

static void test_fork(void) {
    char out[1000];
    cover_once(1000, 1, 20, -1);
    SAME(in_child(in_fork, out, sizeof out), 0);
    CHECK(out[0] == 0);
    // In the middle of the work of others: their regions are lost, everything else has to work
    pthread_t th;
    pthread_create(&th, 0, fork_noise, 0);
    for (int i = 0; i < 2 * scale; i++) {
        pid_t pid = fork();
        if (pid == 0) {
            alarm(20);
            failures = 0;
            for (int k = 0; k < 20; k++) cover_once(300, 1, 20, -1);
            Fib f = {8, 0};
            fib(&f);
            _exit(f.result == 21 && !failures ? 0 : 1);
        }
        int status = -1;
        waitpid(pid, &status, 0);
        SAME(status, 0);
    }
    atomic_store(&fork_stop, 1);
    pthread_join(th, 0);
    nothing_left("fork");
}

// ---- regions of pieces ---------------------------------------------------------------------------------------------------

// What compiled code does with a parallel loop whose rounds make memory for a list outside: every piece fills a region of its
// own, which belongs to no task (bit 0 of total), and the one that waits joins them in the order of the rounds, whatever happened
#define OWN_ROUNDS 3000
#define OWN_GRAIN 16
#define OWN_PIECES ((OWN_ROUNDS + OWN_GRAIN - 1) / OWN_GRAIN)
typedef struct { Region own[OWN_PIECES]; u64 *made[OWN_ROUNDS]; i64 fails; atomic_int wrong; } Own;

static void own_piece(void *env, i64 from, i64 to) {
    Own *o = env;
    for (i64 i = from; i < to; i++) {
        Region *mine = &o->own[i / OWN_GRAIN];
        Region *before = i % OWN_GRAIN == 0 || i == from ? rt_region_use(mine) : 0;
        if (before) atomic_fetch_add(&o->wrong, 1);
        if (rt_region_own() != mine) atomic_fetch_add(&o->wrong, 1);
        if (i == o->fails) rt_panic("round fails", 11);
        u64 words = 2 + (u64)i * 7 % 50;
        u64 *p = take(rt_region_own(), 8 * words);
        for (u64 k = 0; k < words; k++) p[k] = (u64)i * 1000 + k;
        o->made[i] = p;
        if (i % OWN_GRAIN == OWN_GRAIN - 1 || i == to - 1) rt_region_use(0);
    }
}
static void own_loop(void *env) { rt_par(own_piece, env, OWN_ROUNDS, OWN_GRAIN); }
// The same through rt_par_regions, which frees the regions itself when a round fails
static u64 own_closes(u64 v) { atomic_fetch_add((atomic_int *)v, 1); return 0; }
typedef struct { Own o; atomic_int opened, closed; int status; } Around;
static void around_piece(void *env, i64 from, i64 to) {
    Around *a = env;
    Region *mine = &a->o.own[from / OWN_GRAIN];
    mine->total = 1;
    Region *before = rt_region_use(mine);
    if (before) atomic_fetch_add(&a->o.wrong, 1);
    for (i64 i = from; i < to; i++) {
        if (i == a->o.fails) { atomic_fetch_add(&a->opened, 1); rt_region_close(mine, own_closes, (u64)&a->closed); rt_panic("round fails", 11); }
        u64 *p = take(rt_region_own(), 16 + (u64)i % 700);
        p[0] = (u64)i; p[1] = ~(u64)i;
        a->o.made[i] = p;
        if (i % 97 == 0) { atomic_fetch_add(&a->opened, 1); rt_region_close(mine, own_closes, (u64)&a->closed); }
    }
    rt_region_use(before);
}
static void around_loop(void *env) {
    Around *a = env;
    rt_par_regions(around_piece, a, OWN_ROUNDS, OWN_GRAIN, 0, a->o.own, OWN_PIECES);
    if (a->o.fails >= 0) atomic_fetch_add(&a->o.wrong, 1);
    for (int i = 0; i < OWN_PIECES; i++) if (a->o.own[i].total) rt_region_join(rt_region_own(), &a->o.own[i]);
    for (i64 i = 0; i < OWN_ROUNDS; i++) if (a->o.made[i][0] != (u64)i || a->o.made[i][1] != ~(u64)i) atomic_fetch_add(&a->o.wrong, 1);
}
static void test_around(void) {
    static Around a;
    static Task t;
    for (int turn = 0; turn < 30 * scale; turn++) {
        memset(&a, 0, sizeof a);
        memset(&t, 0, sizeof t);
        a.o.fails = turn % 2 ? turn * 37 % OWN_ROUNDS : -1;
        int status = rt_run(&t, around_loop, &a);
        SAME(status, a.o.fails >= 0);
        if (status) CHECK(t.trap.text_bytes == 11 && !memcmp(t.trap.text, "round fails", 11));
        rt_region_free(&t.region);
        SAME(atomic_load(&a.o.wrong), 0);
        SAME(atomic_load(&a.closed), atomic_load(&a.opened));
    }
    nothing_left("regions of a loop");
}
static void own_nested(void *env) { CHECK(rt_region_own() == &((Task *)env)->region); }
static void own_fails(void *env) { own_nested(env); rt_panic("own", 3); }
static void own_all(void *env) {
    Own *o = env;
    Region *task = rt_region_own();
    static Task inner;
    memset(&inner, 0, sizeof inner);
    int status = rt_run(&inner, own_loop, o);
    SAME(status, o->fails >= 0);
    if (status) CHECK(inner.trap.text_bytes == 11 && !memcmp(inner.trap.text, "round fails", 11));
    CHECK(rt_region_own() == task);
    // The region in use before a run is in use behind it, whether its code returned or failed
    static Region mine;
    memset(&mine, 0, sizeof mine);
    CHECK(rt_region_use(&mine) == 0);
    memset(&inner, 0, sizeof inner);
    SAME(rt_run(&inner, own_nested, &inner), 0);
    CHECK(rt_region_own() == &mine);
    memset(&inner, 0, sizeof inner);
    SAME(rt_run(&inner, own_fails, &inner), 1);
    CHECK(rt_region_own() == &mine);
    CHECK(rt_region_use(0) == &mine);
    for (int i = 0; i < OWN_PIECES; i++) rt_region_join(task, &o->own[i]);
    for (i64 i = 0; i < OWN_ROUNDS; i++) if (o->made[i]) {
        u64 words = 2 + (u64)i * 7 % 50;
        for (u64 k = 0; k < words; k++) if (o->made[i][k] != (u64)i * 1000 + k) { atomic_fetch_add(&o->wrong, 1); break; }
    } else if (i < o->fails || o->fails < 0) atomic_fetch_add(&o->wrong, 1);
}
static void test_own(void) {
    static Own o;
    static Task t;
    CHECK(rt_region_own() == 0);
    for (int turn = 0; turn < 30 * scale; turn++) {
        memset(&o, 0, sizeof o);
        memset(&t, 0, sizeof t);
        for (int i = 0; i < OWN_PIECES; i++) o.own[i].total = 1;
        o.fails = turn % 3 == 0 ? turn * 37 % OWN_ROUNDS : -1;
        SAME(rt_run(&t, own_all, &o), 0);
        rt_region_free(&t.region);
        SAME(atomic_load(&o.wrong), 0);
        CHECK(rt_region_own() == 0);
    }
    nothing_left("own regions");
}

int main(int argc, char **argv) {
    if (argc > 1) scale = atoi(argv[1]);
    CHECK(rt_image_add(code_info) == 1);
    alarm(50);
    test_cover();
    test_huge();
    test_nested();
    test_loop_fails();
    test_first_failure();
    test_float_mode();
    test_own();
    test_around();
    test_uses();
    test_loop_overflow();
    test_tasks();
    test_many();
    test_task_fails();
    test_hook();
    test_cancel();
    test_drop();
    test_hand();
    test_ring();
    test_scope_fails();
    test_trees();
    test_deadline();
    test_descriptor();
    test_one_thread();
    test_loop_spawns();
    test_numbers();
    test_wait();
    test_stalls();
    test_threads();
#if defined(__APPLE__) && defined(__aarch64__)
    test_map_seeds();
#endif
    test_fork_tasks();
    test_fork();
    rt_threads_stop();
    rt_memory_keep(0);
    rt_memory_limit(0);
    SAME(rt_memory(0), 0);
    return finish("pool");
}
