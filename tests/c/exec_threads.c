#include <pthread.h>
#include <sched.h>
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>
#include "rush.h"

// Compile before spawning. Each thread owns its result and alternates a
// shared program with a different one. No program is freed until both exit.
struct input {
    const char *source;
    uint64_t expected;
};

static const struct input inputs[] = {
    {"42", 42},
    {"fn f(a:int)->int{return a*3} f(7)", 21},
    {"mut a=i64_buf(16);a[1]+=31;a[1]", 31},
    {"mut a=i64_buf(17);a[1]+=57;a[1]", 57},
};

enum { programs = sizeof inputs / sizeof inputs[0] };
static RushAsmProg *compiled[programs];
static atomic_int ready;

static void *execute(void *arg) {
    const unsigned client = *(unsigned *)arg;
    atomic_fetch_add(&ready, 1);
    while (atomic_load(&ready) < 2) sched_yield();
    for (unsigned i = 0; i < 4096; ++i) {
        unsigned index = (i + client * ((i >> 2) & 1u)) % programs;
        RushAsmResult result = {0};
        if (rush_asm_exec(compiled[index], &result) || result.ok ||
            result.type != RUSH_TY_INT || result.val_bits != inputs[index].expected) {
            fprintf(stderr, "exec_threads: client %u, index %u, iteration %u\n", client, index, i);
            return arg;
        }
    }
    return NULL;
}

int main(void) {
    int failed = 1;
    for (unsigned i = 0; i < programs; ++i) {
        compiled[i] = rush_asm_compile(inputs[i].source, strlen(inputs[i].source), 0);
        if (!compiled[i]) {
            fprintf(stderr, "exec_threads: compile failed at %u\n", i);
            goto done;
        }
    }
    pthread_t worker;
    unsigned clients[] = {0, 1};
    if (pthread_create(&worker, NULL, execute, &clients[1])) goto done;
    void *first = execute(&clients[0]);
    void *second;
    if (pthread_join(worker, &second)) return 1;
    failed = first != NULL || second != NULL;
done:
    for (unsigned i = 0; i < programs; ++i) {
        if (compiled[i]) rush_asm_free(compiled[i]);
    }
    return failed;
}
