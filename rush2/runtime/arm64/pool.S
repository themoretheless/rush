// Threads of the pool, the queues of tasks they take from, waiting.
//
// One line of 128 bytes for each thing that several threads change:
//
//   IDLE    how many workers look for work (AWAKE) and how many sleep in the kernel (SLEEP)
//   TOKENS  what sleeping workers wait for: one token lets one of them go on
//   JOBS    open parallel loops, one bit each (par.S); idle workers watch this word with wfe
//   EXTRA   threads beyond the usual number, for those that are blocked
//   queues  tasks nobody runs yet, one queue for each worker, the first one for all other threads
//
// Nothing is lost between a thread that publishes work and one that goes to sleep, because each of them
// first writes its own word and then, after a full barrier, reads the word of the other:
//
//   publish: put the task into a queue;  dmb ish;  read IDLE      -> nobody awake: wake one
//   sleep:   AWAKE-1, SLEEP+1 in IDLE;   dmb ish;  read all queues -> not empty: do not sleep
//
// At least one of the two reads sees the write of the other side. A worker that takes a task leaves AWAKE
// by the same rule: it writes IDLE and then looks at the queues once more, and wakes another worker if
// something is left and nobody else is looking. So "AWAKE > 0" is a promise that queues will be read later.
//
// A task waits in a queue until somebody takes it, under the lock of the queue. Whoever waits for a task that is
// still in a queue takes it out and runs it: a pair of start and wait costs little when all other threads are busy,
// and it works without any other thread. While a thread waits for something that runs elsewhere it runs only tasks
// that belong to that (scope.S). Any other task could wait for something this thread holds further out on its stack,
// and then both would wait for ever.
#include "rt.inc"

#define EXTRA_ACTIVE 0                  // 32 bits each: extra threads that work, that sleep
#define EXTRA_ASLEEP 4
#define EXTRA_MAX 1024

#define SPIN_NS 30000                   // a worker without work watches so long before it sleeps
#define WAIT_SPIN_NS 2000               // rt_wait: long enough for an answer from another core
#define EXTRA_STAY_NS 1000000000        // an extra thread ends when nobody needed it so long

#define STACK_BYTES 0x800000
#define STACK_GUARD 0x100000
#define ATTR_BYTES 64                   // pthread_attr_t

SHARED_ZEROS _rt__crew, CREW_BYTES, 7
SHARED_ZEROS _rt__queues, QUEUE_BYTES * WORKERS_MAX, 7

TEXTS
Lthreads_name:
    .asciz "RUSH_THREADS"

// Once in a process, before the first record of a thread is made
INNER rt__pool_setup
    ENTER_6
    ADDRESS x19, _rt__crew
    mov x9, #AWAKE_ZERO
    str x9, [x19, #CREW_IDLE]
    mrs x9, CNTFRQ_EL0
    str x9, [x19, #CREW_FREQUENCY]
    ADDRESS x20, _rt__machine
    ldp w21, w22, [x20, #MACHINE_FAST]
    add w0, w21, w22
    bl Llimit_set
    bl _rt__core_known                  // the hint which core we are on
    cmp w0, #0
    csel w22, w22, wzr, ne
    str w22, [x19, #CREW_SLOW]
    ADDRESS x0, Lthreads_name
    bl _getenv
    cbz x0, 1f
    bl _atoi
    cmp w0, #1
    b.lt 1f
    bl Llimit_set
1:  LEAVE_6
    ret

// w0 = threads that work at the same time, x19 = crew
LOCAL Llimit_set
    cmp w0, #1
    csinc w0, w0, wzr, ge
    mov w9, #WORKERS_MAX
    cmp w0, w9
    csel w0, w0, w9, ls
    str w0, [x19, #CREW_LIMIT]
    ret

// x0 = nanoseconds -> x0 = ticks of the counter
INNER rt__ticks
    ADDRESS x9, _rt__crew
    ldr x9, [x9, #CREW_FREQUENCY]
    movz x10, #0xCA00
    movk x10, #0x3B9A, lsl #16          // 1e9
    cmp x9, x10
    b.eq 1f
    umulh x11, x0, x9
    mul x0, x0, x9
    cbnz x11, 2f                        // centuries
    udiv x0, x0, x10
1:  ret
2:  mov x0, #-1
    lsr x0, x0, #1
    ret

// ---- starting threads -----------------------------------------------------------------------------

// x0 = number of the thread -> x0 = 0: it runs
LOCAL Lthread_start
    ENTER_6
    sub sp, sp, #ATTR_BYTES + 32
    mov x19, x0
    mov w20, #1
    mov x0, sp
    bl _pthread_attr_init
    cbnz w0, 9f
    mov x0, sp
    mov x1, #STACK_BYTES
    bl _pthread_attr_setstacksize
    cbnz w0, 8f
    mov x0, sp
    mov x1, #STACK_GUARD
    bl _pthread_attr_setguardsize
    cbnz w0, 8f
    mov x0, sp
    mov w1, #DETACHED
    bl _pthread_attr_setdetachstate
    cbnz w0, 8f
    mov x0, sp
    bl _rt__attr_eager
    cbnz w0, 8f
    // The new thread inherits the mask of signals: nothing from outside ever reaches it
    add x0, sp, #ATTR_BYTES + 16
    bl _rt_signals_block
    add x0, sp, #ATTR_BYTES
    mov x1, sp
    ADDRESS x2, Lworker
    mov x3, x19
    bl _pthread_create
    mov w20, w0
    add x0, sp, #ATTR_BYTES + 16
    bl _rt_signals_restore
8:  mov x0, sp
    bl _pthread_attr_destroy
9:  mov w0, w20
    add sp, sp, #ATTR_BYTES + 32
    LEAVE_6
    ret

// x19 = crew: starts the next worker, if not all are there -> x0 = 1: done
LOCAL Lworker_start
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    add x9, x19, #CREW_STARTED
    ldr w10, [x9]
1:  ldr w11, [x19, #CREW_LIMIT]
    sub w11, w11, #1
    cmp w10, w11
    b.ge 8f
    ldr w12, [x19, #CREW_STOP]
    cbnz w12, 8f
    add w12, w10, #1
    mov w13, w10
    casal w13, w12, [x9]
    cmp w13, w10
    mov w10, w13
    b.ne 1b
    mov w20, w12
    mov w9, #1
    add x10, x19, #CREW_LIVE
    ldaddal w9, w9, [x10]
    mov x9, #AWAKE_ONE                  // counted for it, so that nobody starts a second one meanwhile
    add x10, x19, #CREW_IDLE
    ldaddal x9, x9, [x10]
    mov w0, w20
    bl Lthread_start
    cbz w0, 7f
    // The system has no more threads. The number stays taken: what it would do is done by others
    mov x9, #-AWAKE_ONE
    add x10, x19, #CREW_IDLE
    ldaddal x9, x9, [x10]
    mov w9, #-1
    add x10, x19, #CREW_LIVE
    ldaddal w9, w9, [x10]
    b 8f
7:  mov x0, #1
    b 9f
8:  mov x0, #0
9:  ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// ---- waking -------------------------------------------------------------------------------------------

// x0 = word with tokens: one more, and somebody who sleeps there wakes up
LOCAL Ltoken_give
    mov w9, #1
    ldaddal w9, w9, [x0]                // everything written before belongs to the one who takes it
    mov x1, #4
    mov w2, #0
    b _os_sync_wake_by_address_any      // an error only says that nobody sleeps yet

// x19 = crew: wakes a sleeping worker or starts the next one -> x0 = 1: done
INNER rt__worker_wake
    add x9, x19, #CREW_IDLE
    ldr x10, [x9]
1:  lsr x11, x10, #32
    cbz x11, 2f
    mov x12, #0xFFFFFFFF
    sub x12, x10, x12                   // SLEEP-1, AWAKE+1
    mov x13, x10
    casal x13, x12, [x9]
    cmp x13, x10
    mov x10, x13
    b.ne 1b
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    add x0, x19, #CREW_TOKENS
    bl Ltoken_give
    mov x0, #1
    ldp x29, x30, [sp], #16
    ret
2:  b Lworker_start

// x19 = crew: there are tasks in the queues and perhaps nobody who looks at them
INNER rt__somebody_wake
    ldr w9, [x19, #CREW_IDLE]
    mov w10, #AWAKE_ZERO
    cmp w9, w10
    b.gt 9f                             // that worker will read the queues
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    bl _rt__worker_wake
    cbnz x0, 8f
    // All workers are busy. For each one that is blocked there may be an extra thread
    add x9, x19, #CREW_EXTRA
    ldr x10, [x9]
1:  ldr w11, [x19, #CREW_BLOCKED]
    cmp w10, w11
    b.hs 8f
    lsr x12, x10, #32
    cbz x12, 2f
    mov x13, #0xFFFFFFFF
    sub x13, x10, x13                   // one less asleep, one more active
    mov x14, x10
    casal x14, x13, [x9]
    cmp x14, x10
    mov x10, x14
    b.ne 1b
    add x0, x19, #CREW_EXTRA_TOKENS
    bl Ltoken_give
    b 8f
2:  cmp w10, #EXTRA_MAX
    b.hs 8f
    ldr w12, [x19, #CREW_STOP]
    cbnz w12, 8f
    add x13, x10, #1
    mov x14, x10
    casal x14, x13, [x9]
    cmp x14, x10
    mov x10, x14
    b.ne 1b
    mov w9, #1
    add x10, x19, #CREW_LIVE
    ldaddal w9, w9, [x10]
    mov x0, #WORKERS_MAX                // the number of all extra threads: they have no queue of their own
    bl Lthread_start
    cbz w0, 8f
    mov w9, #-1
    add x10, x19, #CREW_LIVE
    ldaddal w9, w9, [x10]
    mov w9, #-1
    add x10, x19, #CREW_EXTRA
    ldaddal w9, w9, [x10]
8:  ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
9:  ret

// ---- queues ------------------------------------------------------------------------------------------------

// x0 = task, x1 = the queue it is in, whose lock is held, x2 = queue of the thread that runs it from now on.
// Changes x9..x12
INNER rt__queue_remove
    ldr x9, [x0, #TASK_NEXT]
    ldr x10, [x0, #TASK_PREV]
    add x11, x1, #QUEUE_NEWEST
    add x12, x9, #TASK_PREV
    cmp x9, #0
    csel x12, x11, x12, eq
    str x10, [x12]                      // the newer neighbour, or the end of the queue
    add x11, x1, #QUEUE_OLDEST
    add x12, x10, #TASK_NEXT
    cmp x10, #0
    csel x12, x11, x12, eq
    str x9, [x12]
    ldr w9, [x1, #QUEUE_COUNT]
    sub w9, w9, #1
    str w9, [x1, #QUEUE_COUNT]
    str x2, [x0, #TASK_RUNNER]
    mov w9, #STATE_RUNNING
    str w9, [x0, #TASK_STATE]
    add x9, x0, #TASK_QUEUE
    stlr xzr, [x9]                      // rt_join reads the queue first and then the state
    ret

// x19 = crew -> x0 = 0: all queues are empty
LOCAL Lqueues_look
    ADDRESS x9, _rt__queues
    ldr w10, [x19, #CREW_STARTED]
    add w10, w10, #1
    mov w0, #0
1:  ldr w11, [x9, #QUEUE_COUNT]
    orr w0, w0, w11
    add x9, x9, #QUEUE_BYTES
    subs w10, w10, #1
    b.ne 1b
    ret

// x19 = crew, x20 = record of this thread -> x0 = a task that is now ours, 0 = there is none.
// The own queue gives the newest, its data is still in the caches; others give the oldest, which is
// usually the largest piece of work
// Extra threads have no private queue. Queue zero is borrowed for
// publishing, so steal oldest first even there. Otherwise a producer
// that repeatedly spawns and yields can starve the head indefinitely.
LOCAL Ltask_steal
    ENTER_6
    b Lsteal_scan

LOCAL Ltask_take
    ENTER_6
    ldr x21, [x20, #THREAD_QUEUE]
    ldr w9, [x21, #QUEUE_COUNT]
    cbz w9, 2f
    mov x0, x21
    bl _os_unfair_lock_lock
    ldr x22, [x21, #QUEUE_NEWEST]
    cbz x22, 1f
    mov x0, x22
    mov x1, x21
    mov x2, x21
    bl _rt__queue_remove
1:  mov x0, x21
    bl _os_unfair_lock_unlock
    cbnz x22, 8f
2:
LOCAL Lsteal_scan
    ldr w23, [x19, #CREW_STARTED]
    add w23, w23, #1
    ldr w24, [x20, #THREAD_INDEX]
    mov w22, w23
3:  add w24, w24, #1
    cmp w24, w23
    csel w24, w24, wzr, lo
    ADDRESS x9, _rt__queues
    add x9, x9, x24, lsl #QUEUE_SHIFT
    ldr w10, [x9, #QUEUE_COUNT]
    cbnz w10, 4f
    subs w22, w22, #1
    b.ne 3b
    mov x0, #0
    LEAVE_6
    ret
4:  ldr x21, [x20, #THREAD_QUEUE]
    mov x20, x9
    mov x0, x20
    bl _os_unfair_lock_lock
    ldr x22, [x20, #QUEUE_OLDEST]
    cbz x22, 5f
    mov x0, x22
    mov x1, x20
    mov x2, x21
    bl _rt__queue_remove
5:  mov x0, x20
    bl _os_unfair_lock_unlock
    cbnz x22, 8f
    ldr x20, [sp, #24]                  // somebody was faster: once more from the start
    b 2b
8:  mov x0, x22
    LEAVE_6
    ret

// ---- life of a worker --------------------------------------------------------------------------------------------

// x0 = its number
LOCAL Lworker
    ENTER_10
    sub sp, sp, #SEEN_BYTES
    mov x21, x0
    ADDRESS x19, _rt__crew
    stp xzr, xzr, [sp]                  // generations of the loops it has helped with, by place
    stp xzr, xzr, [sp, #16]
    stp xzr, xzr, [sp, #32]
    stp xzr, xzr, [sp, #48]
    bl _rt__thread
    mov x20, x0
    mov w9, #1
    str w9, [x20, #THREAD_POOL]
    cmp w21, #WORKERS_MAX
    b.eq Lextra
    str w21, [x20, #THREAD_INDEX]
    ADDRESS x9, _rt__queues
    add x9, x9, x21, lsl #QUEUE_SHIFT
    str x9, [x20, #THREAD_QUEUE]
    mov x0, #SPIN_NS
    bl _rt__ticks
    mov x25, x0
    mov w24, #1                         // 1 = just woken: brings others along if there is much to do
1:  mrs x22, CNTVCT_EL0
2:  add x9, x19, #CREW_JOBS
    ldar w23, [x9]
    cbz w23, 3f
    mov w0, w23
    mov w1, w21
    mov x2, sp
    mov w3, w24
    bl _rt__jobs_help
    cbz x0, 3f
    mov w24, #0
    b 1b
3:  mov w24, #0
    bl Ltask_take
    cbz x0, 4f
    bl Lwork_begin
    mrs x22, CNTVCT_EL0
    bl _rt__task_run
    bl Lwork_end
    // A worker finishing a long task can check for new work as usual
    // but spend less time polling an empty queue. Keep the whole spin
    // window for bursts of short tasks and helpers of parallel loops.
    mrs x9, CNTVCT_EL0
    sub x10, x9, x22
    cmp x10, x25, lsl #1
    sub x11, x9, x25
    add x11, x11, x25, lsr #4
    csel x22, x9, x11, lo
    b 2b
4:  mrs x9, CNTVCT_EL0
    sub x9, x9, x22
    cmp x9, x25
    b.hs 5f
    add x9, x19, #CREW_JOBS
    ldaxr w10, [x9]
    cmp w10, w23
    b.ne 2b
    WATCH
    b 2b
    // Nothing for a while. Memory it does not need goes back to all
5:  mov x0, x20
    bl _rt__cache_flush
    mov x9, #0xFFFFFFFF                 // SLEEP+1, AWAKE-1
    add x10, x19, #CREW_IDLE
    ldaddal x9, x9, [x10]
    dmb ish
    YIELD_POINT
    bl Lqueues_look
    cbnz w0, 6f
    add x9, x19, #CREW_JOBS
    ldar w9, [x9]
    cmp w9, w23
    b.ne 6f
    ldr w9, [x19, #CREW_STOP]
    cbz w9, 8f
    // There is something. Back to AWAKE, unless somebody has just done that for us: then the token is ours
6:  add x9, x19, #CREW_IDLE
    ldr x10, [x9]
7:  lsr x11, x10, #32
    cbz x11, 8f
    mov x12, #0xFFFFFFFF
    sub x12, x10, x12
    mov x13, x10
    casal x13, x12, [x9]
    cmp x13, x10
    mov x10, x13
    b.ne 7b
    b 9f
8:  add x0, x19, #CREW_TOKENS
    mov x1, #-1
    bl Ltoken_take
    mov w24, #1
9:  ldr w9, [x19, #CREW_STOP]
    cbz w9, 1b
    mov x9, #-AWAKE_ONE
    add x10, x19, #CREW_IDLE
    ldaddal x9, x9, [x10]
    b Lworker_end

// An extra thread: runs tasks while there are fewer such threads than blocked ones
LOCAL Lextra
1:  ldr w9, [x19, #CREW_EXTRA + EXTRA_ACTIVE]
    ldr w10, [x19, #CREW_BLOCKED]
    cmp w9, w10
    b.hi 2f
    bl Ltask_steal
    cbz x0, 2f
    bl _rt__task_run
    b 1b
2:  mov x0, x20
    bl _rt__cache_flush
    mov x9, #0xFFFFFFFF                 // one more asleep, one less active
    add x10, x19, #CREW_EXTRA
    ldaddal x9, x9, [x10]
    dmb ish
    YIELD_POINT
    bl Lqueues_look
    cbz w0, 3f
    bl _rt__somebody_wake                   // perhaps us
3:  add x0, x19, #CREW_EXTRA_TOKENS
    mov x1, #EXTRA_STAY_NS & 0xFFFF
    movk x1, #EXTRA_STAY_NS >> 16, lsl #16
    bl Ltoken_take
    cbnz x0, 7f
    ldr w9, [x19, #CREW_STOP]
    cbz w9, 1b
    mov w9, #-1
    add x10, x19, #CREW_EXTRA
    ldaddal w9, w9, [x10]
    b Lworker_end
    // Nobody needed it. If somebody just counted on it, the token is on its way
7:  bl _rt__stall_look
    add x9, x19, #CREW_EXTRA
    ldr x10, [x9]
5:  lsr x11, x10, #32
    cbz x11, 3b
    mov x12, #1 << 32
    sub x12, x10, x12
    mov x13, x10
    casal x13, x12, [x9]
    cmp x13, x10
    mov x10, x13
    b.ne 5b
    // continues

// The rest is done when the record of the thread goes: rt__worker_gone
LOCAL Lworker_end
    add sp, sp, #SEEN_BYTES
    LEAVE_10
    mov x0, #0
    ret

// A thread of the pool has given back everything it had
INNER rt__worker_gone
    ADDRESS x0, _rt__crew
    add x0, x0, #CREW_LIVE
    mov w9, #-1
    ldaddal w9, w9, [x0]
    mov x1, #4
    mov w2, #0
    b _os_sync_wake_by_address_all

// x0 = word with tokens, x1 = nanoseconds, negative = no limit -> x0 = 0: got one, 1: time is over
LOCAL Ltoken_take
    ENTER_6
    mov x19, x0
    mov x20, x1
1:  ldar w9, [x19]
2:  cbz w9, 3f
    sub w10, w9, #1
    mov w11, w9
    casal w11, w10, [x19]
    cmp w11, w9
    mov w9, w11
    b.ne 2b
    mov x0, #0
    b 9f
3:  mov x0, x19
    mov x1, #0
    tbnz x20, #63, 4f
    mov x2, x20
    bl _rt__sleep
    cmp x0, #1
    b.ne 1b
9:  LEAVE_6
    ret
4:  bl _rt__sleep_watching
    b 1b

// A worker has found a task: nobody may rely on it any longer. Keeps x0. x19 = crew
LOCAL Lwork_begin
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x0, [sp, #16]
    mov x9, #-AWAKE_ONE
    add x10, x19, #CREW_IDLE
    ldaddal x9, x10, [x10]
    dmb ish
    YIELD_POINT
    sub w10, w10, #1
    mov w9, #AWAKE_ZERO
    cmp w10, w9
    b.gt 1f
    bl Lqueues_look
    cbz w0, 1f
    bl _rt__somebody_wake
1:  ldr x0, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

LOCAL Lwork_end
    mov x9, #AWAKE_ONE
    add x10, x19, #CREW_IDLE
    ldaddal x9, x9, [x10]
    ret

// ---- waiting ----------------------------------------------------------------------------------------------------------------

// Some tasks have been asked to end: threads that sleep in rt_wait look whether they are meant. They sleep on words
// of the program that do not change now, so one wake could come just before a thread begins to sleep:
// repeated until the thread was seen awake once
INNER rt__waiting_wake
    ENTER_6
    dmb ish                             // the flags before THREAD_WAITING: see rt_wait
    LOCK_THREADS
    ldr x21, [x20, #THREADS_ALL]
1:  cbz x21, 4f
    ldr w22, [x21, #THREAD_WAKES]
2:  add x9, x21, #THREAD_WAITING
    ldar x0, [x9]
    cbz x0, 3f
    ldr w9, [x21, #THREAD_WAKES]
    cmp w9, w22
    b.ne 3f
    mov x1, #4
    mov w2, #0
    bl _os_sync_wake_by_address_all
    bl _sched_yield
    b 2b
3:  ldr x21, [x21, #THREAD_NEXT]
    b 1b
4:  UNLOCK_THREADS
    LEAVE_6
    b _rt__waiters_wake                 // and those that sleep for a descriptor: sysnet.S

// rt_wait(address, expected, nanoseconds) -> 0 the 32 bits at the address are different, or somebody called rt_wake,
// or nothing happened at all: the caller has to look again; 1 time is over; 2 the task was asked to end.
// Negative nanoseconds: no limit
FUNC rt_wait
    PROBE
    ENTER_6
    mov x21, x0
    mov w22, w1
    mov x23, x2
    bl _rt__thread
    mov x20, x0
    ADDRESS x19, _rt__crew
    // A short look, in case the answer is already on its way
    mov x0, #WAIT_SPIN_NS
    cmp x23, x0
    csel x0, x23, x0, lo
    bl _rt__ticks
    mrs x24, CNTVCT_EL0
    add x24, x24, x0
1:  ldaxr w9, [x21]
    cmp w9, w22
    b.ne 7f
    mrs x10, CNTVCT_EL0
    cmp x10, x24
    b.ge 2f
    WATCH
    b 1b
2:  clrex
    cbz x23, 8f
    bl Lwait_limit
    bl _rt_block_begin
    str x21, [x20, #THREAD_WAITING]
    dmb ish                             // pairs with the barrier in rt__waiting_wake: either we see the flag or they see us
    YIELD_POINT
    bl _rt_cancelled
    cbnz w0, 3f
    mov x0, x21
    mov w1, w22
    mov x2, x23
    tbnz x23, #63, 4f
    bl _rt__sleep
3:  mov x24, x0
    ldr w9, [x20, #THREAD_WAKES]
    add w9, w9, #1
    add x10, x20, #THREAD_WAKES
    stlr w9, [x10]
    str xzr, [x20, #THREAD_WAITING]
    bl _rt_block_end
    bl _rt_cancelled
    cbnz w0, 9f
    mov x0, x24
    LEAVE_6
    ret
4:  mov x2, #0                          // nobody knows who will change the word
    bl _rt__sleep_long
    mov x0, #0
    b 3b
7:  mov x0, #0
    LEAVE_6
    ret
8:  mov x0, #1
    LEAVE_6
    ret
9:  mov x0, #2
    LEAVE_6
    ret

// x20 = record of the thread, x23 = nanoseconds, negative = no limit: not longer than until the deadline of the scope
LOCAL Lwait_limit
    ldr x9, [x20, #THREAD_SCOPE]
    ldr x9, [x9, #SCOPE_DEADLINE]
    mov x10, #FOREVER
    cmp x9, x10
    b.ne 1f
    ret
1:  stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x9, [sp, #16]
    bl _rt_now
    ldr x9, [sp, #16]
    subs x9, x9, x0
    csel x9, x9, xzr, gt
    cmp x23, x9
    csel x23, x23, x9, lo               // unsigned: no limit is the largest number
    ldp x29, x30, [sp], #32
    ret

// rt_yield(): other work goes first: tasks that wait in queues get a thread, other threads of the machine the core
FUNC rt_yield
    PROBE
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _rt_block_begin
    bl _sched_yield
    ldp x29, x30, [sp], #16
    b _rt_block_end

// rt_spin(): one round of a loop that waits for a word to change, short enough to miss nothing
FUNC rt_spin
    isb
    ret

// rt_wake(address, all): wakes one thread that sleeps in rt_wait on this address, or all of them
FUNC rt_wake
    cmp x1, #0
    mov x1, #4
    mov w2, #0
    b.ne 1f
    b _os_sync_wake_by_address_any
1:  b _os_sync_wake_by_address_all

// rt_block_begin(): what follows may sleep, the pool may use the core for something else
FUNC rt_block_begin
    PROBE
    ENTER_6
    bl _rt__thread
    ldr w9, [x0, #THREAD_BLOCKS]
    add w10, w9, #1
    str w10, [x0, #THREAD_BLOCKS]
    cbnz w9, 1f
    ADDRESS x19, _rt__crew
    mov w9, #1
    add x10, x19, #CREW_BLOCKED
    ldaddal w9, w9, [x10]
    dmb ish                             // as in "publish": first our word, then the queues
    YIELD_POINT
    bl Lqueues_look
    cbz w0, 1f
    bl _rt__somebody_wake
1:  LEAVE_6
    ret

// rt_block_end(): the counterpart
FUNC rt_block_end
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _rt__thread
    ldr w9, [x0, #THREAD_BLOCKS]
    sub w9, w9, #1
    str w9, [x0, #THREAD_BLOCKS]
    cbnz w9, 1f
    ADDRESS x10, _rt__crew
    add x10, x10, #CREW_BLOCKED
    mov w9, #-1
    ldaddal w9, w9, [x10]
1:  ldp x29, x30, [sp], #16
    ret

// ---- the pool as a whole -----------------------------------------------------------------------------------------------

// rt_threads() -> threads that work at the same time, the caller included
FUNC rt_threads
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _rt__thread
    ADDRESS x9, _rt__crew
    ldr w0, [x9, #CREW_LIMIT]
    ldp x29, x30, [sp], #16
    ret

// rt_threads_set(n): 1 = loops stay on the calling thread, and tasks run when it waits for them or sleeps. Only while
// no other thread uses the pool
FUNC rt_threads_set
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x20, x0
    bl _rt_threads_stop
    ADDRESS x19, _rt__crew
    mov w0, w20
    bl Llimit_set
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// rt_threads_stop(): ends the threads of the pool and waits until everything they had is given back. The
// next parallel work starts new ones. Not for threads of the pool
FUNC rt_threads_stop
    PROBE
    ENTER_6
    bl _rt__thread
    ldr w9, [x0, #THREAD_POOL]
    cbnz w9, 9f
    ADDRESS x19, _rt__crew
    mov w9, #1
    add x10, x19, #CREW_STOP
    swpal w9, w9, [x10]
    dmb ish                             // the flag before the counts of sleepers: see Lworker
1:  add x9, x19, #CREW_IDLE
    ldar x9, [x9]
    lsr x9, x9, #32
    cbz x9, 2f
    bl _rt__worker_wake
    b 1b
2:  add x9, x19, #CREW_EXTRA
    ldr x10, [x9]
3:  lsr x11, x10, #32
    cbz x11, 4f
    mov x12, #0xFFFFFFFF
    sub x12, x10, x12
    mov x13, x10
    casal x13, x12, [x9]
    cmp x13, x10
    mov x10, x13
    b.ne 3b
    add x0, x19, #CREW_EXTRA_TOKENS
    bl Ltoken_give
    b 2b
4:  add x20, x19, #CREW_LIVE
    ldar w1, [x20]
    cbz w1, 5f
    mov x0, x20
    mov x2, #1000                       // those that were awake may go to sleep only now
    lsl x2, x2, #10
    bl _rt__sleep
    b 1b
5:  str wzr, [x19, #CREW_STARTED]
    add x9, x19, #CREW_STOP
    stlr wzr, [x9]
9:  LEAVE_6
    ret

// rt_worker() -> number of this thread in the parallel loop that runs, 0 = the thread that called rt_par, or
// no loop runs. Each number belongs to one thread at a time
FUNC rt_worker
    THREAD x9, x10, 1f
    ldr w0, [x9, #THREAD_SLOT]
    ret
1:  mov x0, #0
    ret

// After fork: x19 = record of the only thread, 0 = it has none. The threads of the pool have never existed here
INNER rt__pool_forget
    ADDRESS x9, _rt__crew
    mov x10, #AWAKE_ZERO
    str x10, [x9, #CREW_IDLE]
    str wzr, [x9, #CREW_TOKENS]
    str wzr, [x9, #CREW_JOBS]
    str wzr, [x9, #CREW_SLOTS]
    str xzr, [x9, #CREW_EXTRA]
    str wzr, [x9, #CREW_EXTRA_TOKENS]
    str wzr, [x9, #CREW_LIVE]
    str wzr, [x9, #CREW_STARTED]
    str wzr, [x9, #CREW_STOP]
    str wzr, [x9, #CREW_BLOCKED]
    str wzr, [x9, #CREW_WAITING]
    cbz x19, 1f
    ldr w10, [x19, #THREAD_BLOCKS]
    cmp w10, #0
    cset w10, ne
    str w10, [x9, #CREW_BLOCKED]
    str wzr, [x19, #THREAD_POOL]
    stp wzr, wzr, [x19, #THREAD_INDEX]  // and THREAD_SLOT
    ADDRESS x9, _rt__queues
    str x9, [x19, #THREAD_QUEUE]
    // Of the tasks nobody has begun only those stay that this thread has started: the others are run by the parent
1:  ADDRESS x9, _rt__queues
    mov w10, #WORKERS_MAX
2:  ldr x11, [x9, #QUEUE_OLDEST]
    str wzr, [x9, #QUEUE_COUNT]
    stp xzr, xzr, [x9, #QUEUE_OLDEST]   // and QUEUE_NEWEST
3:  cbz x11, 7f
    ldr x12, [x11, #TASK_NEXT]
    cbz x19, 6f
    ldr x13, [x11, #TASK_NODE + SCOPE_OUTER]
    ldr x14, [x19, #THREAD_SCOPE]
4:  cmp x13, x14
    b.eq 5f
    ldr x14, [x14, #SCOPE_OUTER]
    cbnz x14, 4b
    b 6f
5:  ldr x13, [x9, #QUEUE_NEWEST]
    str x13, [x11, #TASK_PREV]
    str xzr, [x11, #TASK_NEXT]
    add x14, x13, #TASK_NEXT
    add x15, x9, #QUEUE_OLDEST
    cmp x13, #0
    csel x14, x15, x14, eq
    str x11, [x14]
    str x11, [x9, #QUEUE_NEWEST]
    ldr w13, [x9, #QUEUE_COUNT]
    add w13, w13, #1
    str w13, [x9, #QUEUE_COUNT]
6:  mov x11, x12
    b 3b
7:  add x9, x9, #QUEUE_BYTES
    subs w10, w10, #1
    b.ne 2b
    b _rt__jobs_forget
