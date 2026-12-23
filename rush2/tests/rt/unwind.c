// The records of tasks that have ended, while other tasks work and take memory. Four ways on which a record was given back too early or
// touched too late; each of them ended with memory that had two owners.
//   unwind [ROUNDS [PART]]      PART 1 to 4 alone
#include "rt.h"
#include <stdatomic.h>

static _Atomic int left, go, wrong;
static void nothing(void *env) { (void)env; atomic_fetch_sub(&left, 1); }

// Texts at the beginning of fresh chunks, as a function makes them that puts numbers together. Nobody else may write there
static const char text[64] = "103.0.1.2.3.4.5.6.7.8.9.10.11.12";
static void busy(void *env) {
    (void)env;
    while (!atomic_load(&go)) usleep(10);
    for (int i = 0; i < 400; i++) {
        Region r[12] = {{0}};
        char *p[12];
        for (int k = 0; k < 12; k++) memcpy(p[k] = take(&r[k], 64), text, 64);
        for (int turn = 0; turn < 3; turn++) for (int k = 0; k < 12; k++) if (memcmp(p[k], text, 64)) atomic_fetch_add(&wrong, 1);
        for (int k = 12; k-- > 0;) rt_region_free(&r[k]);
    }
}

enum { QUICK = 300, BUSY = 6 };
static Entry *held[QUICK];
static void start(Region *own, void (*fn)(void *), int n, int keep) {
    for (int i = 0; i < n; i++) {
        Task *t = rt_task_new();
        t->fn = fn; t->env = 0;
        Entry *e = rt_region_close(own, (void *)rt_task_drop, (u64)t);
        if (keep) held[i] = e;
        rt_spawn(t);
    }
}

// 1: the code fails, its finished tasks have entries, the others go on working
static void fails(void *env) {
    (void)env;
    Region own = {0};
    atomic_store(&left, QUICK); atomic_store(&go, 0);
    start(&own, busy, BUSY, 0);
    start(&own, nothing, QUICK, 1);
    while (atomic_load(&left) > 0) usleep(10);
    atomic_store(&go, 1);
    rt_panic("on purpose", 10);
}
// 2: the scope of the finished tasks has ended before, and the entries belong to the region of the task that fails
static void fails_later(void *env) {
    (void)env;
    atomic_store(&left, QUICK); atomic_store(&go, 0);
    Region own = {0};
    start(&own, busy, BUSY, 0);
    Scope s;
    rt_scope_begin(&s, INT64_MAX);
    start(rt_region_own(), nothing, QUICK, 1);
    rt_scope_end(&s);
    atomic_store(&go, 1);
    rt_panic("on purpose", 10);
}
// 3: nothing fails: each task is waited for and let go, while others take the chunks that come back
static void goes_well(void *env) {
    (void)env;
    Region *own = rt_region_own();                  // no region in this frame: that of a task is the innermost one then, the short way
    atomic_store(&left, QUICK); atomic_store(&go, 0);
    start(own, busy, BUSY, 0);
    start(own, nothing, QUICK, 1);
    while (atomic_load(&left) > 0) usleep(10);
    atomic_store(&go, 1);
    for (int i = 0; i < QUICK; i++) { Task *t = (Task *)held[i]->value; CHECK(rt_join(t) == 0); rt_entry_end(held[i]); }
}

// 4: the same without a failure: the task ends while entries of its region still name tasks it has started; the region ends later
static void leaves_them(void *env) {
    (void)env;
    Region *own = rt_region_own();
    atomic_store(&left, QUICK); atomic_store(&go, 0);
    start(own, busy, BUSY, 0);
    start(own, nothing, QUICK, 1);
    while (atomic_load(&left) > 0) usleep(10);
    atomic_store(&go, 1);
}

int main(int argc, char **argv) {
    int rounds = argc > 1 ? atoi(argv[1]) : 100, part = argc > 2 ? atoi(argv[2]) : 0;
    static Task t;
    void (*const parts[])(void *) = {fails, fails_later, goes_well, leaves_them};
    for (int k = 0; k < 4; k++) {
        if (part && part != k + 1) continue;
        for (int i = 0; i < rounds; i++) { memset(&t, 0, sizeof t); CHECK(rt_run(&t, parts[k], 0) == (k < 2)); rt_region_free(&t.region); }
        if (wrong) { failures++; fprintf(stderr, "part %d: %d times somebody else wrote into memory of a task\n", k + 1, (int)wrong); }
        wrong = 0;
        u64 in_use = rt_memory(2);
        for (int i = 0; i < 100000 && in_use; i++) { usleep(100); in_use = rt_memory(2); }
        if (in_use) { failures++; fprintf(stderr, "part %d: %llu bytes are still in use\n", k + 1, in_use); }
    }
    printf("unwind                       %s\n", failures ? "FAILED" : "passed");
    return failures != 0;
}
