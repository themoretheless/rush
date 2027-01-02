// The runtime as C sees it, and the little that all tests need.
#pragma once
#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

// The signal of a program that touches memory it has no right for, as its status: 1000 + number
#ifdef __linux__
#define NO_RIGHT 1011
#else
#define NO_RIGHT 1010
#endif

typedef int64_t i64;
typedef uint64_t u64;
typedef uint32_t u32;

typedef struct Entry { u64 value; u64 (*fn)(u64); struct Entry *next, **back; u64 stamp, spare; } Entry;
typedef struct { u64 cur, end, chunk; Entry *fins; u64 total, first; } __attribute__((aligned(16))) Region;
typedef struct {
    u32 kind, forms;
    u64 site;
    i64 left, right;
    u64 pc;
    u32 depth, unused;
    u64 callers[32];
    u32 text_bytes;
    char text[540];
} Trap;
typedef struct Task {
    Region region;
    u32 state, waiters;
    void (*fn)(void *);
    void *env;
    u64 next;
    Trap trap;
    u64 links[10];
} __attribute__((aligned(16))) Task;
_Static_assert(sizeof(Region) == 48, "region record");
_Static_assert(sizeof(Trap) == 848, "record of a failure");
_Static_assert(offsetof(Task, trap) == 80 && sizeof(Task) == 1008, "task record");

enum { NEW, RUNNING, FINISHED, FAILED };

void *rt_region_more(Region *r, u64 size, u64 align);
void rt_region_free(Region *r);
void rt_region_reset(Region *r);
void rt_region_join(Region *parent, Region *child);
Entry *rt_region_close(Region *r, u64 (*fn)(u64), u64 value);
void rt_region_hand(Region *to, Region *from);
u64 rt_entry_close(Entry *entry);
void rt_entry_end(Entry *entry);
void rt_entry_move(Entry *entry, Region *r);
void rt_entry_hand(Entry *entry, Region *r);
void rt_region_give(Region *r, void *address, u64 size);
void *rt_region_grow(Region *r, void *address, u64 old, u64 new);
void rt_memory_limit(u64 bytes);
void rt_memory_keep(u64 bytes);
u64 rt_memory(u64 what);
u64 rt_debug(u64 flags);
void rt_region_deal(Region *parent, Region *first, i64 count, i64 step);
Region *rt_region_own(void);
Region *rt_region_use(Region *r);
int rt_block_of(const void *address, u64 out[3]);
void rt_block_hook(void (*fn)(u64 word, void *block, u64 bytes));

// What stands in front of the contents of a Mutex, Channel, Once or static
typedef struct Shared {
    u32 lock, notify;
    void *holder;
    struct Shared *next;
    u32 count, phase;
    Region region;
} __attribute__((aligned(16))) Shared;
_Static_assert(sizeof(Shared) == 80 && offsetof(Shared, region) == 32, "shared value");
void rt_lock(Shared *v);
void rt_lock_reset(Shared *v);
void rt_unlock(Shared *v);
void rt_lock_read(Shared *v);
void rt_unlock_read(Shared *v);
#define MARKED 0x10000000               // state of the lock: free, and a task has failed while it held it

int rt_run(Task *t, void (*fn)(void *), void *env);
i64 rt_trap_text(const Trap *t, char *buffer, i64 capacity);
i64 rt_trap_message(const Trap *t, char *buffer, i64 capacity);
i64 rt_trap_place(const Trap *t, char *buffer, i64 capacity);
void rt_trap_pass(const Trap *t) __attribute__((noreturn));
void rt_panic(const char *text, i64 bytes) __attribute__((noreturn));
void rt_fail(const void *site, i64 left, i64 right) __attribute__((noreturn));
void rt_fail_hook(void (*fn)(void));
int rt_image_add(const void *block);
void rt_image_remove(const void *block);
void *rt_symbol(const char *name, i64 length);

i64 rt_threads(void);
void rt_threads_set(i64 n);
void rt_threads_stop(void);
void rt_par(void (*fn)(void *env, i64 from, i64 to), void *env, i64 n, i64 grain);
void rt_par_regions(void (*fn)(void *env, i64 from, i64 to), void *env, i64 n, i64 grain, i64 threads, Region *own, i64 count);
void rt_par_on(void (*fn)(void *env, i64 from, i64 to), void *env, i64 n, i64 grain, i64 threads);
typedef struct Scope { struct Scope *outer; i64 deadline; u32 cancel, running; Task *children, *failed; u64 spare; } __attribute__((aligned(16))) Scope;
_Static_assert(sizeof(Scope) == 48, "scope record");
#define NEVER INT64_MAX
Task *rt_task_new(void);
void rt_task_drop(Task *t);
void rt_task_hand(Task *t);
u64 rt_ring_put(i64 *ring, i64 v, u64 wait);
u64 rt_ring_take(i64 *ring, i64 *v, u64 wait);
#if defined(__aarch64__)
void rt_ring_page(i64 *entry, i64 page);
i64 rt_ring_reuse(i64 *ring, i64 first);
void rt_ring_guard(i64 *ring, i64 enter);
i64 *rt_ring_write_span(i64 *ring, i64 *out, i64 least, i64 most);
i64 *rt_ring_read_span(i64 *ring, i64 *out, i64 least, i64 most);
i64 *rt_ring_write128(i64 *ring, i64 *turn);
i64 *rt_ring_read128(i64 *ring, i64 *turn);
#endif
u64 rt_ring_look(i64 *ring, u64 room);
void rt_ring_close(i64 *ring);
void rt_ring_leave(i64 *ring, u64 room);
i64 rt_ring_len(i64 *ring);
void rt_scope_begin(Scope *s, i64 deadline);
void rt_scope_end(Scope *s);
i64 rt_deadline(i64 time);
void rt_proc_exit(i64 status);
i64 rt_fd_ready(i64 fd, i64 what, i64 deadline);
void rt_yield(void);
void rt_spawn(Task *t);
int rt_join(Task *t);
void rt_cancel(Task *t);
int rt_cancelled(void);
int rt_wait(void *address, u32 expected, i64 ns);
void rt_wake(void *address, int all);
void rt_block_begin(void);
void rt_block_end(void);
i64 rt_worker(void);
void rt_uses_begin(void *record);
void rt_uses_end(void *record);
void *rt_uses(void);
#define FLUSH (1ll << 62)               // of the grain: subnormal floats count as zero
void rt_after_fork(void);
void rt_stalls(i64 on);

void rt_out(const void *address, i64 n);
i64 rt_flush(void);
void rt_err(const void *address, i64 n);
i64 rt_in(void *address, i64 n);
void rt_args(i64 count, char **list);
i64 rt_argc(void);
char *rt_argv(i64 i);
char *rt_env(const char *name);
i64 rt_now(void);
i64 rt_wall(void);
i64 rt_cycles(void);
void rt_random(void *address, i64 n);
#if defined(__APPLE__) && defined(__aarch64__)
void rt_map_seed(void *to);
#endif
void rt_test_print(i64 x);
void rt_test_print_f64(double x);
void *rt_test_alloc(i64 bytes);
void rt_proc_exit(i64 status) __attribute__((noreturn));
void rt_signals_block(u64 *save);
void rt_signals_restore(u64 *save);

// regs.S
i64 regs_check(void *fn, u64 args[4], int all);
void regs_spoil(void *env);
void regs_c_fault(void);

// What compiled code does itself
static inline void *take(Region *r, u64 size) {
    size = (size + 15) & ~15ull;
    u64 p = r->cur, q = p + size;
    if (__builtin_expect(q <= r->end, 1)) { r->cur = q; return (void *)p; }
    return rt_region_more(r, size, 16);
}

static void spin(u64 n) { for (u64 i = 0; i < n; i++) asm volatile("isb"); }
static inline u32 dice(u64 *seed) {
    *seed ^= *seed << 13; *seed ^= *seed >> 7; *seed ^= *seed << 17;
    return (u32)(*seed >> 16);
}

static int failures;
#define CHECK(c) do { if (!(c)) { failures++; fprintf(stderr, "%s:%d: not true: %s\n", __FILE__, __LINE__, #c); } } while (0)
#define SAME(a, b) do { i64 a_ = (i64)(a), b_ = (i64)(b); if (a_ != b_) { failures++; fprintf(stderr, "%s:%d: %s is %lld, not %lld\n", __FILE__, __LINE__, #a, (long long)a_, (long long)b_); } } while (0)

// Runs fn in a child process. in_child gives what it wrote to standard output and error, and its status: the exit
// code, or 1000 + the signal that ended it. In two steps several children can run at the same time
#include <sys/wait.h>
typedef struct { pid_t pid; int fd; } Child;

static inline Child child_start(void (*fn)(void)) {
    int fd[2];
    if (pipe(fd)) { perror("pipe"); exit(2); }
    fflush(stdout); fflush(stderr);
    pid_t pid = fork();
    if (pid == 0) {
        dup2(fd[1], 1); dup2(fd[1], 2); close(fd[0]); close(fd[1]);
        failures = 0;
        fn();
        rt_flush();
        fflush(stdout);
        _exit(failures ? 99 : 0);
    }
    close(fd[1]);
    return (Child){pid, fd[0]};
}

static inline int child_end(Child c, char *text, size_t room) {
    size_t n = 0;
    for (;;) {
        char spare[512];
        ssize_t k = n + 1 < room ? read(c.fd, text + n, room - 1 - n) : read(c.fd, spare, sizeof spare);
        if (k <= 0) break;
        if (n + 1 < room) n += (size_t)k;
    }
    if (room) text[n] = 0;
    close(c.fd);
    int status = 0;
    waitpid(c.pid, &status, 0);
    return WIFEXITED(status) ? WEXITSTATUS(status) : 1000 + WTERMSIG(status);
}

static inline int in_child(void (*fn)(void), char *text, size_t room) { return child_end(child_start(fn), text, room); }

static inline int finish(const char *name) {
    printf("%-28s %s\n", name, failures ? "FAILED" : "passed");
    return failures != 0;
}
