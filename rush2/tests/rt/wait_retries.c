// Darwin can return from an unchanged address after a transient kernel
// error. Relink just the wait calls, keeping the production pool and clock.
#include "rt.h"
#include <errno.h>
#include <os/os_sync_wait_on_address.h>
#include <stdatomic.h>

extern const char code_info[];
void code_call(void *);
int rt__sleep(void *, u32, i64);

static u32 left, right, probe;
static void *wait_left[] = {rt_wait, &left, 0, (void *)-1};
static void *wait_right[] = {rt_wait, &right, 0, (void *)-1};
static _Atomic int injected;
static int fault;
static enum { AGAIN, CHANGED, WOKE, LATE, CANCELLED } mode;
static int attempts;
static u64 remaining;

static int intercept(void *addr, u64 delay) {
    if (addr == &right && !atomic_exchange(&injected, 1)) {
        if (write(2, "injected\n", 9) != 9) _exit(91);
        errno = fault;
        return -1;
    }
    if (addr != &probe) return 2;
    remaining = delay;
    if (++attempts > 1) return 0;
    if (mode == CHANGED) probe = 1;
    if (mode == WOKE) return 0;
    if (mode == AGAIN || mode == LATE) usleep(2000);
    errno = fault;
    return -1;
}

int test_wait(void *addr, u64 expected, size_t size, os_sync_wait_on_address_flags_t flags) {
    int ret = intercept(addr, UINT64_MAX);
    if (ret != 2) return ret;
    return os_sync_wait_on_address(addr, expected, size, flags);
}

int test_wait_t(void *addr, u64 expected, size_t size, os_sync_wait_on_address_flags_t flags,
                os_clockid_t clock, u64 delay) {
    int ret = intercept(addr, delay);
    if (ret != 2) return ret;
    return os_sync_wait_on_address_with_timeout(addr, expected, size, flags, clock, delay);
}

static void wait_all(void *env) {
    Task a = {.fn = code_call, .env = wait_left}, b = {.fn = code_call, .env = wait_right};
    rt_spawn(&a);
    rt_spawn(&b);
    code_call(wait_left);
}

static void deadlock(void) {
    Task root = {0};
    alarm(6);
    rt_run(&root, wait_all, 0);
}

static void test_budget(void) {
    mode = AGAIN;
    attempts = 0;
    SAME(rt__sleep(&probe, 0, 1000000000), 0);
    SAME(attempts, 2);
    CHECK(remaining > 0 && remaining <= 999000000);

    mode = LATE;
    attempts = 0;
    SAME(rt__sleep(&probe, 0, 1000000), 1);
    SAME(attempts, 1);

    mode = CHANGED;
    attempts = 0;
    SAME(rt__sleep(&probe, 0, -1), 0);
    SAME(attempts, 1);
    SAME(probe, 1);
    probe = 0;

    mode = WOKE;
    attempts = 0;
    SAME(rt__sleep(&probe, 0, -1), 0);
    SAME(attempts, 1);

    mode = CANCELLED;
    attempts = 0;
    Scope s;
    rt_scope_begin(&s, rt_now() - 1);
    CHECK(rt_cancelled());
    SAME(rt__sleep(&probe, 0, -1), 0);
    SAME(attempts, 1);
    rt_scope_end(&s);
}

int main(void) {
    const int faults[] = {EINTR, EFAULT, ENOMEM};
    Child jobs[3];
    const char expected[] =
        "injected\n"
        "error: every task waits for another one, nobody can go on\n"
        "task 1 waits\n  --> prices.rush:50:9 in call\n"
        "task 2 waits\n  --> prices.rush:50:9 in call\n"
        "task 3 waits\n  --> prices.rush:50:9 in call\n";
    SAME(rt_image_add(code_info), 1);
    rt_threads_set(1);
    for (int i = 0; i < 3; i++) {
        fault = faults[i];
        jobs[i] = child_start(deadlock);
    }
    for (int i = 0; i < 3; i++) {
        char text[2000];
        fault = faults[i];
        SAME(child_end(jobs[i], text, sizeof text), 101);
        if (strcmp(text, expected)) {
            fprintf(stderr, "wait errno %d: %s\n", fault, text);
            failures++;
        }
        test_budget();
    }
    return finish("wait retries");
}
