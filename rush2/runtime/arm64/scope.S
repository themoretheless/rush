// Tasks that other threads may run, and the scopes they are started in.
//
// The code that starts a task holds it until rt_join, or lets it go with rt_task_drop: then its memory goes when it
// ends. Either way it ends before its scope does, so it may use everything that lives as long as the scope. A scope
// is a record in the frame of a function (rt_scope_begin); each run frame has one as well.
//
//   scope.CHILDREN   tasks somebody holds. Only the thread that runs the code of the scope touches the list
//   scope.RUNNING    how many others have not ended. Whoever ends one of them counts it down
//   scope.FAILED     the first of those that failed. Everything in the scope is asked to end then, and the code of the
//                    scope fails with its record when it starts the next task, waits for one, or comes to the end
//
// At the end of a scope every task it still has in the list is counted as well, and the thread waits for one number.
//
// Who does what is left to do for a task that ends is decided by one word, which holds the state and the flags of
// those who are interested. The thread that ends the task exchanges it; the thread that lets it go adds its flag.
// Exactly one of the two comes second and sees both, and does the rest (Ltask_settle). The other one never touches
// the record again.
//
// Outwards from any code leads one list: its scope, the scopes around it, the task they belong to (TASK_NODE), the
// scope in which that task was started, and so on. A flag or a time limit anywhere on this way ends what blocks
// (rt_cancelled). Everything on it lives at least as long as the code, because scopes wait for their tasks.
#include "rt.inc"

#define JOIN_SPIN_NS 20000              // a thread that waits for a task looks so long before it sleeps

TEXTS
Lorder_text:
    .asciz "fatal: a scope ended that is not the innermost one\n"

// ---- scopes ---------------------------------------------------------------------------------------------

// rt_scope_begin(scope, deadline): tasks that are started from now on belong to it. What runs in it is asked to end
// at the deadline, a time of rt_now; the largest number = never. The record lies in the frame of the caller
FUNC rt_scope_begin
    THREAD x9, x10, 2f
1:  ldr x10, [x9, #THREAD_SCOPE]
    ldr x11, [x10, #SCOPE_DEADLINE]
    cmp x1, x11
    csel x11, x1, x11, lt               // it cannot be later than that of the scope around
    stp x10, x11, [x0]
    stp xzr, xzr, [x0, #SCOPE_CANCEL]   // also SCOPE_RUNNING and SCOPE_CHILDREN
    str xzr, [x0, #SCOPE_FAILED]
    str x0, [x9, #THREAD_SCOPE]
    ret
2:  stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x0, x1, [sp, #16]
    bl _rt__thread
    mov x9, x0
    ldp x0, x1, [sp, #16]
    ldp x29, x30, [sp], #32
    b 1b

// rt_scope_end(scope): waits for all tasks that were started in it. When one failed that nobody has waited for, that
// is a failure of the task that calls. Records of tasks somebody still holds stay
FUNC rt_scope_end
    PROBE
    ENTER_6
    mov x19, x0
    bl _rt__thread
    mov x20, x0
    ldr x9, [x20, #THREAD_SCOPE]
    cmp x9, x19
    b.ne 1f
    mov x0, x19
    mov w1, #WAITER_COUNTED
    bl _rt__scope_finish
    ldr x9, [x19, #SCOPE_OUTER]
    str x9, [x20, #THREAD_SCOPE]
    LEAVE_6
    ret
1:  ADDRESS x0, Lorder_text
    b _rt__fatal

// x0 = scope whose code has come to its end, w1 = WAITER_COUNTED, or WAITER_DROPPED: the run frame ends, and only entries in the
// region of its task can still name a task. Those records stay until the entry lets them go, on whatever thread. Returns when all its tasks have ended; a failure of one of them is one of this task
INNER rt__scope_finish
    add x9, x0, #SCOPE_RUNNING
    ldar w9, [x9]                       // what the ended tasks have written can be read from here on, SCOPE_FAILED too
    ldr x10, [x0, #SCOPE_CHILDREN]
    ldr x11, [x0, #SCOPE_FAILED]
    orr x9, x9, x10
    orr x9, x9, x11
    cbnz x9, 1f
    ret
1:  PROBE
    ENTER_6
    mov x21, x0
    mov w22, w1
    ADDRESS x19, _rt__crew
    bl _rt__thread
    mov x20, x0
    mov w24, w22
    bl Lchildren_count
    mov w22, #1
    bl Lscope_wait
    ldr x0, [x21, #SCOPE_FAILED]
    cbnz x0, Lscope_raise
    // Those who hold a task find its memory with this one. Only here the list is emptied: the clean-up after a
    // failure needs it
2:  ldr x23, [x21, #SCOPE_CHILDREN]
    cbz x23, 3f
    ldr x9, [x23, #TASK_SIBLING]
    str x9, [x21, #SCOPE_CHILDREN]
    cmp w24, #WAITER_DROPPED
    b.eq 2b
    mov x0, x23
    bl _rt__region_adopt
    b 2b
3:  LEAVE_6
    ret

// x0 = SCOPE_FAILED: the code that has started this task fails like it
LOCAL Lscope_raise
    and x0, x0, #-2
    add x0, x0, #TASK_TRAP
    b _rt_trap_pass

// x0 = record of this thread: the code under the innermost run frame has failed. The tasks of its scopes are asked to end,
// those that have not begun never will. Returns when all have ended.
//
// Entries of the regions that go next still name tasks of these scopes, and closing one looks at the record. So the records stay
// until rt__graves_end: meanwhile other tasks work and would get their memory. x0 = the records, linked by TASK_SIBLING
//
// When a task had failed before, everything in its scope was asked to end, and most likely the code has failed
// because of that. So the failure of the task is the one that is reported. Of several the outermost one counts:
// it may be the reason for those further in, but not the other way round
INNER rt__scopes_fail
    ENTER_6
    mov x20, x0
    ADDRESS x19, _rt__crew
    ldr x23, [x20, #THREAD_RUN]
    add x23, x23, #RUN_SCOPE            // the outermost one
    ldr x21, [x20, #THREAD_SCOPE]
    mov x22, #0                         // the task that had failed
    mov x24, #0                         // not 0: there are tasks
1:  add x9, x21, #SCOPE_RUNNING
    ldar w9, [x9]
    add x11, x21, #SCOPE_FAILED
    ldar x11, [x11]                     // before CANCEL: failures that come from it do not count
    ldr x10, [x21, #SCOPE_CHILDREN]
    orr x24, x24, x9
    orr x24, x24, x10
    orr x24, x24, x11
    cmp x11, #0
    csel x22, x11, x22, ne
    mov w9, #1
    str w9, [x21, #SCOPE_CANCEL]
    cmp x21, x23
    ldr x21, [x21, #SCOPE_OUTER]
    b.ne 1b
    cbz x24, 6f
    bl _rt__waiting_wake
    cbz x22, 7f
    TRAP_RECORD x0, x20
    and x1, x22, #-2
    add x1, x1, #TASK_TRAP
    mov x2, #TRAP_BYTES
    bl _memmove                         // it may be there already: rt_join, rt_spawn and the end of a scope pass it on
7:  mov x24, #0                         // the records
    ldr x21, [x20, #THREAD_SCOPE]
2:  mov w22, #WAITER_COUNTED
    bl Lchildren_count
    mov w22, #0
    bl Lscope_wait
3:  ldr x0, [x21, #SCOPE_CHILDREN]
    cbz x0, 4f
    ldr x9, [x0, #TASK_SIBLING]
    str x9, [x21, #SCOPE_CHILDREN]
    mov x1, x24
    bl _rt__grave_add
    mov x24, x0
    b 3b
4:  ldr x0, [x21, #SCOPE_FAILED]
    str xzr, [x21, #SCOPE_FAILED]
    cbz x0, 5f
    tbnz x0, #0, 5f                     // it was in the list
    bl _rt_region_free
5:  cmp x21, x23
    ldr x21, [x21, #SCOPE_OUTER]
    b.ne 2b
6:  str x23, [x20, #THREAD_SCOPE]
    str wzr, [x23, #SCOPE_CANCEL]       // nobody is left whom it could mean but the clean-up
    mov x0, x24
    LEAVE_6
    ret

// x0 = region record of a task that has ended and is in no list of a thread, x1 = records so far -> x0 = records with it. A record in
// memory of its own region (rt_task_new) waits; one in a frame has no entry, and its region goes at once
INNER rt__grave_add
    ldr x9, [x0, #REGION_CHUNK]
    cbz x9, 2f
1:  mov x10, x9
    ldr x9, [x10, #CHUNK_OLDER]
    cbnz x9, 1b
    add x10, x10, #CHUNK_HEAD
    cmp x10, x0
    b.ne 2f
    str x1, [x0, #TASK_SIBLING]
    mov x9, #OWNER_FAILED
    str x9, [x0, #TASK_OWNER]
    ret
2:  stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x1, [sp, #16]
    bl _rt__region_end
    ldr x0, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// x0 = the records: all regions of the code that failed have ended. First all their resources, because these may be tasks of the list
// as well. A record that somebody still holds stays with him: rt_task_drop gives it back
INNER rt__graves_end
    cbnz x0, 1f
    ret
1:  ENTER_6
    mov x21, x0
    mov x22, x0
2:  mov x0, x22
    mov x1, #0
    bl _rt__resources_end
    ldr x22, [x22, #TASK_SIBLING]
    cbnz x22, 2b
3:  mov x0, x21
    ldr x21, [x21, #TASK_SIBLING]
    ldr x9, [x0, #TASK_OWNER]
    str xzr, [x0, #TASK_OWNER]
    ldr w10, [x0, #TASK_HELD]
    cmp x9, #OWNER_GONE
    ccmp w10, #0, #4, ne
    b.ne 4f
    bl _rt_region_free
4:  cbnz x21, 3b
    LEAVE_6
    ret

// x21 = scope, x20 = record of the thread, w22 = WAITER_DROPPED or WAITER_COUNTED: from now on the tasks in its list
// are counted. With WAITER_DROPPED those that no entry names leave the list, and whoever ends them gives them back
LOCAL Lchildren_count
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x23, x24, [sp, #16]
    str x22, [sp, #32]
    ldr x23, [x21, #SCOPE_CHILDREN]
1:  cbz x23, 5f
    ldr x24, [x23, #TASK_SIBLING]       // the record may be gone afterwards
    ldr x9, [x23, #TASK_OWNER]
    cbz x9, 4f                          // it is counted already
    ldr w22, [sp, #32]
    ldr w9, [x23, #TASK_HELD]
    mov w10, #WAITER_COUNTED
    cmp w9, #0
    csel w22, w22, w10, eq
    cmp w22, #WAITER_DROPPED
    b.ne 2f
    bl Lchild_remove
2:  str xzr, [x23, #TASK_OWNER]
    bl Lchild_started
    b.eq 3f
    bl Ltask_count
    b 4f
3:  cmp w22, #WAITER_DROPPED
    b.ne 4f
    mov x0, x23
    bl _rt__region_end
4:  mov x23, x24
    b 1b
5:  ldr x22, [sp, #32]
    ldp x23, x24, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// x23 = task this thread knows -> eq: rt_spawn was not called for it
LOCAL Lchild_started
    add x9, x23, #TASK_QUEUE
    ldar x9, [x9]                       // before the state, see rt__queue_remove
    ldr w10, [x23, #TASK_STATE]         // STATE_NEW is 0
    orr x9, x9, x10
    cmp x9, #0
    ret

// x23 = task that was started, x21 = its scope, w22 = WAITER_DROPPED or WAITER_COUNTED: the scope waits for it by number
LOCAL Ltask_count
    mov w9, #1
    add x10, x21, #SCOPE_RUNNING
    ldaddal w9, w9, [x10]               // before the flag: whoever sees that counts down
#ifdef RT_STRESS
    stp x29, x30, [sp, #-16]!
    YIELD_POINT
    ldp x29, x30, [sp], #16
#endif
    lsl x9, x22, #32
    add x10, x23, #TASK_STATE
    ldsetal x9, x2, [x10]
    cmp w2, #STATE_FINISHED
    b.hs 1f
    ret                                 // the thread that ends it does the rest
1:  mov x0, x23
    mov w1, w22
    mov x3, x21
    b Ltask_settle

// x0 = task that has ended, w1 = WAITER_DROPPED, WAITER_COUNTED, WAITER_HANDED, w2 = its state, x3 = the scope around it, x20 = record of
// the thread. When it was handed on and not dropped, its record may be gone already:
// what nobody holds is given back, and the scope hears of the end
LOCAL Ltask_settle
    ENTER_6
    mov x21, x0
    mov x22, x3
    mov w23, #0                         // 1: it was the first one that failed
    cmp w1, #WAITER_HANDED
    b.eq 4f
    tbz w1, #1, 1f                      // WAITER_DROPPED
    cmp w2, #STATE_FAILED
    b.eq 2f
    // Nobody will use the result. If a resource in it cannot be closed, that is a failure of the task
    mov x0, x21
    add x1, x21, #TASK_TRAP
    bl _rt__resources_end
    cbnz w0, 2f
    b 3f
1:  cmp w2, #STATE_FAILED
    b.ne 4f
    orr x21, x21, #1                    // somebody holds it
2:  mov x9, #0
    add x10, x22, #SCOPE_FAILED
    casal x9, x21, [x10]
    cbz x9, 6f
    tbnz x21, #0, 4f
3:  mov x0, x21
    bl _rt_region_free                  // and the record with it, if it lies there
4:  YIELD_POINT
    mov w9, #-1
    add x0, x22, #SCOPE_RUNNING
    ldaddal w9, w9, [x0]                // the last access: from here on the scope may be gone
    tbz w9, #31, 5f                     // SCOPE_SLEEPS
    and w9, w9, #~SCOPE_SLEEPS
    cmp w9, #1
    ccmp w23, #0, #0, ne                // the code of the scope waits for the last one or for a failure
    b.eq 5f
    mov x1, #4
    mov w2, #0
    bl _os_sync_wake_by_address_all     // the address is only a name for the system
5:  LEAVE_6
    ret
    // The first failure stays until the code of the scope looks at it. That code may wait for others, or run one of
    // them itself, and these for the one that failed: so all are asked to end now
6:  mov w23, #1
    add x10, x22, #SCOPE_CANCEL
    stlr w23, [x10]
    bl _rt__waiting_wake
    b 4b

// x21 = scope, x19 = crew, x20 = record of the thread: returns when no counted task runs any more, with w22 = 1 also
// when one has failed. Meanwhile the thread runs tasks of the scope that nobody has begun
LOCAL Lscope_wait
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x23, x24, [sp, #16]
    add x23, x21, #SCOPE_RUNNING
1:  bl Lscope_done
    b.eq 9f
    bl Lscope_help
    cbnz x0, 1b
    // The last ones run on other threads, and often they end soon
    mov x0, #JOIN_SPIN_NS
    bl _rt__ticks
    mrs x24, CNTVCT_EL0
    add x24, x24, x0
    ldr w11, [x23]
2:  ldaxr w10, [x23]
    cmp w10, w11
    b.ne 1b
    cbz w10, 1b
    wfe
    mrs x10, CNTVCT_EL0
    cmp x10, x24
    b.lt 2b
    clrex
    bl _rt_block_begin
3:  bl Lscope_done                      // w9 = the word
    b.eq 5f
    orr w10, w9, #SCOPE_SLEEPS          // whoever counts down from here on sees that somebody sleeps
    mov w11, w9
    casal w11, w10, [x23]
    cmp w11, w9
    b.ne 3b
    YIELD_POINT
    mov x0, x23
    mov w1, w10
    mov x2, #WAITS_TASKS
    bl _rt__sleep_long
    mov w9, #SCOPE_SLEEPS
    ldclral w9, w9, [x23]
5:  bl _rt_block_end
    b 1b                                // it may have started tasks before it ended
9:  ldp x23, x24, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// x21, w22 as above -> eq: there is nothing to wait for. w9 = SCOPE_RUNNING as it was read, changes x10
LOCAL Lscope_done
    add x9, x21, #SCOPE_RUNNING
    ldar w9, [x9]                       // pairs with the count down in Ltask_settle: SCOPE_FAILED is read after it
    tst w9, #~SCOPE_SLEEPS
    b.eq 1f
    ldr x10, [x21, #SCOPE_FAILED]
    cmp x10, #0
    ccmp w22, #1, #0, ne                // eq: one has failed and that is enough
1:  ret

// x21 = scope, x19 = crew, x20 = record of the thread: runs a task that belongs to the scope and waits in a queue
// -> x0 = 1: did so
LOCAL Lscope_help
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x23, x24, [sp, #16]
    // In the own queue the newest tasks were started by the code of the scope
    mov x0, x21
    ldr x1, [x20, #THREAD_QUEUE]
    mov x2, #TASK_PREV
    bl Lhelp
    cbnz x0, 3f
    // Those that others have started for it wait where they were started
    ADDRESS x23, _rt__queues
    ldr w24, [x19, #CREW_STARTED]
    add w24, w24, #1
1:  ldr w9, [x23, #QUEUE_COUNT]
    cbz w9, 2f
    mov x0, x21
    mov x1, x23
    mov x2, #TASK_NEXT
    bl Lhelp
    cbnz x0, 3f
2:  add x23, x23, #QUEUE_BYTES
    subs w24, w24, #1
    b.ne 1b
    mov x0, #0
3:  ldp x23, x24, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// x0 = scope, or TASK_NODE of a task, x1 = queue, x2 = TASK_NEXT: beginning with the oldest task in it, TASK_PREV: with
// the newest; x20 = record of the thread: runs a task that belongs to the first one -> x0 = 1: did so
LOCAL Lhelp
    ldr w9, [x1, #QUEUE_COUNT]
    cbnz w9, 1f
    mov x0, #0
    ret
1:  ENTER_6
    mov x21, x0
    mov x22, x1
    mov x24, x2
    mov x0, x22
    bl _os_unfair_lock_lock
    mov w10, #HELP_TRIES
    ldp x23, x9, [x22, #QUEUE_OLDEST]   // and QUEUE_NEWEST
    cmp x24, #TASK_PREV
    csel x23, x9, x23, eq
2:  cbz x23, 5f
    // A task in a queue has not ended, so everything it belongs to is still there
    ldr x9, [x23, #TASK_NODE + SCOPE_OUTER]
3:  cmp x9, x21
    b.eq 4f
    ldr x9, [x9, #SCOPE_OUTER]
    cbnz x9, 3b
    ldr x23, [x23, x24]
    subs w10, w10, #1
    b.ne 2b
    mov x23, #0
    b 5f
4:  mov x0, x23
    mov x1, x22
    ldr x2, [x20, #THREAD_QUEUE]
    bl _rt__queue_remove
5:  mov x0, x22
    bl _os_unfair_lock_unlock
    cbz x23, 6f
    mov x0, x23
    bl _rt__task_run
    mov x23, #1
6:  mov x0, x23
    LEAVE_6
    ret

// ---- records of tasks -------------------------------------------------------------------------------------------

// rt_scope_back(scope): the code runs in this scope again, see rt_bell_scope
FUNC rt_scope_back
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x0, [sp, #16]
    bl _rt__thread
    ldr x9, [sp, #16]
    str x9, [x0, #THREAD_SCOPE]
    mov x0, #0
    ldp x29, x30, [sp], #32
    ret

// rt_task_new() -> record of a task that lies in the first chunk of its own region, so it goes together with that.
// The caller copies there what the task needs, sets fn and env and calls rt_spawn. In a chunk of 4 KiB almost 3 KiB
// are left for the task
FUNC rt_task_new
    PROBE
    ENTER_6
    sub sp, sp, #REGION_BYTES
    stp xzr, xzr, [sp]
    stp xzr, xzr, [sp, #REGION_CHUNK]
    mov x9, #1                          // as if it belonged to a shared value: no list of the thread gets it
    stp x9, xzr, [sp, #REGION_TOTAL]
    mov x0, sp
    mov x1, #TASK_BYTES
    mov x2, #16
    bl _rt_region_more
    mov x23, x0
    ldp x9, x10, [sp]
    ldp x11, x12, [sp, #REGION_CHUNK]
    ldr x13, [sp, #REGION_TOTAL]
    sub x13, x13, #1
    stp x9, x10, [x23, #TASK_REGION]
    stp x11, x12, [x23, #TASK_REGION + REGION_CHUNK]
    stp x13, xzr, [x23, #TASK_REGION + REGION_TOTAL]
    add sp, sp, #REGION_BYTES
    bl _rt__thread
    mov x20, x0
    bl Lchild_add
    mov x0, x23
    LEAVE_6
    ret

// x23 = task, x20 = record of the thread: this thread holds the task, and it belongs to the scope that runs
LOCAL Lchild_add
    ldr x9, [x20, #THREAD_SCOPE]
    ldr x10, [x9, #SCOPE_DEADLINE]
    str x9, [x23, #TASK_NODE + SCOPE_OUTER]
    str x10, [x23, #TASK_NODE + SCOPE_DEADLINE]
    str xzr, [x23, #TASK_NODE + SCOPE_CANCEL]   // and TASK_HELD
    str xzr, [x23, #TASK_STATE]         // and no waiters
    str xzr, [x23, #TASK_QUEUE]
    str x20, [x23, #TASK_OWNER]
    ldr x10, [x9, #SCOPE_CHILDREN]
    str x10, [x23, #TASK_SIBLING]
    str xzr, [x23, #TASK_SIBLING_BACK]
    cbz x10, 1f
    str x23, [x10, #TASK_SIBLING_BACK]
1:  str x23, [x9, #SCOPE_CHILDREN]
    ret

// x23 = task in the list of its scope x21: leaves it
LOCAL Lchild_remove
    ldr x9, [x23, #TASK_SIBLING]
    ldr x10, [x23, #TASK_SIBLING_BACK]
    cbz x9, 1f
    str x10, [x9, #TASK_SIBLING_BACK]
1:  cbz x10, 2f
    str x9, [x10, #TASK_SIBLING]
    b 3f
2:  str x9, [x21, #SCOPE_CHILDREN]
3:  str xzr, [x23, #TASK_OWNER]
    ret

// ---- start, wait, let go --------------------------------------------------------------------------------------

// rt_spawn(task): a thread of the pool will call task.fn(task.env). The record comes from rt_task_new, or it is
// memory of the caller that was zero before its first use and stays until the end of the scope. The region of the
// task may hold what it gets along
FUNC rt_spawn
    PROBE
    ENTER_6
    mov x23, x0
    bl _rt__thread
    mov x20, x0
    ldr x9, [x23, #TASK_OWNER]
    cbnz x9, 1f                         // rt_task_new has done this
    bl Lchild_add
1:  bl Lscope_look
    ldr x9, [x20, #THREAD_USES]
    str x9, [x23, #TASK_USES]
    ldr x9, [x23, #TASK_REGION + REGION_CHUNK]
    cbz x9, 2f
    ldr x10, [x9, #CHUNK_LINK]
    cmp x10, #NOT_LINKED
    b.eq 2f
    mov x0, x23                         // it was filled as a region of this thread, from now on it is none
    bl _rt__region_release
2:  ldr x22, [x20, #THREAD_QUEUE]
    mov x0, x22
    bl _os_unfair_lock_lock
    ldr x9, [x22, #QUEUE_NEWEST]
    str x9, [x23, #TASK_PREV]
    str xzr, [x23, #TASK_NEXT]
    str x22, [x23, #TASK_QUEUE]
    cbz x9, 3f
    str x23, [x9, #TASK_NEXT]
    b 4f
3:  str x23, [x22, #QUEUE_OLDEST]
4:  str x23, [x22, #QUEUE_NEWEST]
    ldr w24, [x22, #QUEUE_COUNT]
    add w24, w24, #1
    str w24, [x22, #QUEUE_COUNT]
    mov x0, x22
    bl _os_unfair_lock_unlock
    dmb ish                             // the task is in the queue before IDLE is read: see pool.S
    YIELD_POINT
    ADDRESS x19, _rt__crew
    ldr w9, [x19, #CREW_LIMIT]
    cmp w9, #1
    b.eq 6f                             // only when this thread waits for something another one may work
    // One worker that looks is enough for one task; more tasks are worth more workers
    ldr w9, [x19, #CREW_IDLE]
    mov w10, #AWAKE_ZERO
    sub w9, w9, w10
    cmp w9, #0
    b.le 5f
    cmp w24, w9
    b.ls 6f
    bl _rt__worker_wake
    b 6f
5:  bl _rt__somebody_wake
6:  LEAVE_6
    ret

// x20 = record of the thread: fails when a task of the current scope has failed that nobody holds
LOCAL Lscope_look
    ldr x9, [x20, #THREAD_SCOPE]
    ldr x0, [x9, #SCOPE_FAILED]         // its record is read through this address, that is order enough
    cbnz x0, Lscope_raise
    ret

// rt_join(task) -> 0 it has finished, 1 it failed. For the code that started the task: what the region of the task
// owns belongs to that code now, and rt_region_free or rt_task_drop gives it back. Others may wait for the task as
// long as that code holds it, and learn only how it ended
FUNC rt_join
    PROBE
    ENTER_6
    mov x23, x0
    bl _rt__thread
    mov x20, x0
    bl Lscope_look
    ADDRESS x19, _rt__crew
    mov x0, x23
    bl Ltask_await
    ldr x9, [x23, #TASK_OWNER]
    cmp x9, #OWNER_HANDED
    b.eq 2f
    cmp x9, x20
    b.ne 1f
    ldr x21, [x23, #TASK_NODE + SCOPE_OUTER]
    bl Lchild_remove
2:  str xzr, [x23, #TASK_OWNER]         // from here on it is like one that this thread has started
    mov x0, x23
    bl _rt__region_adopt
    bl Lscope_look
1:  ldr w9, [x23, #TASK_STATE]
    cmp w9, #STATE_FAILED
    cset w0, eq
    LEAVE_6
    ret

// rt_is_finished(task) -> 1: it has ended, with a result or a failure, else 0
FUNC rt_is_finished
    add x9, x0, #TASK_STATE
    ldar w9, [x9]                       // whoever sees 1 also sees what the task has written
    cmp w9, #STATE_FINISHED
    cset x0, hs
    ret

// rt_task_drop(task): nobody holds the task any more. Its memory is given back, now if it has ended or was not started,
// otherwise when it ends; if it fails, its scope does. Nothing happens when another thread has started it
FUNC rt_task_drop
    PROBE
    ENTER_6
    mov x23, x0
    bl _rt__thread
    mov x20, x0
    ldr x9, [x23, #TASK_OWNER]
    cbz x9, 1f                          // rt_join or the end of its scope has waited for it
    cmp x9, #OWNER_HANDED
    b.eq 3f
    cmp x9, #OWNER_FAILED
    b.eq 5f
    cmp x9, x20
    b.ne 2f
    ldr x21, [x23, #TASK_NODE + SCOPE_OUTER]
    bl Lchild_remove
    bl Lchild_started
    b.eq 1f
    mov w22, #WAITER_DROPPED
    bl Ltask_count
2:  LEAVE_6
    ret
1:  mov x0, x23
    LEAVE_6
    b _rt_region_free
5:  mov x9, #OWNER_GONE                 // rt__graves_end does the rest
    str x9, [x23, #TASK_OWNER]
    b 2b
    // Its scope has counted it already. When it still runs, the thread that ends it gives its memory back
3:  mov x9, #WAITER_DROPPED << 32
    add x10, x23, #TASK_STATE
    ldsetal x9, x9, [x10]
    cmp w9, #STATE_FINISHED
    b.lo 2b
    b.ne 4f
    mov x0, x23
    add x1, x23, #TASK_TRAP
    bl _rt__resources_end
    cbz w0, 1b
    // It has failed and nobody has asked: this counts for the code that drops it, unless that is ending anyway
4:  ldr x21, [x20, #THREAD_SCOPE]
    ldr w9, [x21, #SCOPE_CANCEL]
    cbnz w9, 1b
    mov x9, #0
    add x10, x21, #SCOPE_FAILED
    casal x9, x23, [x10]
    cbnz x9, 1b
    b 2b                                // the scope has the record now

// rt_task_hand(task): the task that runs gives the number of a task it has started to another one, which may join or drop it on any
// thread. The scope that has started it goes on waiting for its end, but neither looks at its result nor gives its memory back
FUNC rt_task_hand
    PROBE
    ENTER_6
    mov x23, x0
    bl _rt__thread
    mov x20, x0
    ldr x9, [x23, #TASK_OWNER]
    cbz x9, 2f
    cmp x9, x20
    b.ne 1f                             // it was handed on before
    ldr x21, [x23, #TASK_NODE + SCOPE_OUTER]
    bl Lchild_remove
    mov x9, #OWNER_HANDED
    str x9, [x23, #TASK_OWNER]
    mov w22, #WAITER_HANDED
    bl Ltask_count
1:  LEAVE_6
    ret
    // The scope it was started in has ended and waited for it: its memory is with this thread
2:  mov x9, #OWNER_HANDED
    str x9, [x23, #TASK_OWNER]
    ldr x9, [x23, #REGION_CHUNK]
    cbz x9, 1b
    mov x0, x23
    LEAVE_6
    b _rt__region_release

// x0 = task that was started, x19 = crew, x20 = record of the thread: returns when it has ended
LOCAL Ltask_await
    ENTER_6
    mov x21, x0
    add x9, x21, #TASK_QUEUE
    ldar x22, [x9]                      // pairs with stlr in rt__queue_remove
    add x9, x21, #TASK_STATE
    ldar w10, [x9]
    cmp w10, #STATE_FINISHED
    b.hs 9f
    cbz x22, 2f
    mov x0, x22
    bl _os_unfair_lock_lock
    ldr x23, [x21, #TASK_QUEUE]
    cbz x23, 1f
    mov x0, x21
    mov x1, x22
    ldr x2, [x20, #THREAD_QUEUE]
    bl _rt__queue_remove
1:  mov x0, x22
    bl _os_unfair_lock_unlock
    cbz x23, 2f
    mov x0, x21
    bl _rt__task_run
    b 9f
    // It runs on another thread. Often it ends soon, or it has started tasks we can run
2:  mov x0, #JOIN_SPIN_NS
    bl _rt__ticks
    mrs x23, CNTVCT_EL0
    add x23, x23, x0
3:  add x0, x21, #TASK_NODE
    ldr x1, [x21, #TASK_RUNNER]
    mov x2, #TASK_NEXT
    bl Lhelp
    cbnz x0, 2b
    add x9, x21, #TASK_STATE
    ldaxr w10, [x9]
    cmp w10, #STATE_FINISHED
    b.hs 9f
    wfe
    mrs x10, CNTVCT_EL0
    cmp x10, x23
    b.lt 3b
    clrex
    bl _rt_block_begin
4:  add x0, x21, #TASK_STATE
    ldar x9, [x0]
    cmp w9, #STATE_FINISHED
    b.hs 5f
    orr x10, x9, #WAITER_SLEEPS << 32   // the one who ends the task sees that somebody sleeps
    casal x9, x10, [x0]
    YIELD_POINT
    mov x1, #STATE_RUNNING
    mov x2, x21
    bl _rt__sleep_long
    b 4b
5:  bl _rt_block_end
9:  LEAVE_6
    ret

// x0 = task that was taken from a queue, x20 = record of the thread: runs it to its end
INNER rt__task_run
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x21, [sp, #16]
    mov x19, x0
    ldr x9, [x19, #TASK_NODE + SCOPE_OUTER]
    add x10, x9, #SCOPE_CANCEL
    ldar w10, [x10]                     // before SCOPE_FAILED, pairs with stlr in Ltask_settle
    cbnz w10, 4f
    ldr x21, [x20, #THREAD_USES]
    ldr x9, [x19, #TASK_USES]
    str x9, [x20, #THREAD_USES]
    ldp x0, x1, [x19, #TASK_FN]
    mov x2, #0
    mov x3, #0
    add x4, x19, #TASK_TRAP
    mov x5, x19
    mov x6, x19
    add x7, x19, #TASK_NODE
    bl _rt__guard
    str x21, [x20, #THREAD_USES]
1:  add x9, x0, #STATE_FINISHED         // and no waiters
    mov w21, w9
    ldr x3, [x19, #TASK_NODE + SCOPE_OUTER]     // afterwards the record of a task that was handed on may be gone
    add x0, x19, #TASK_STATE
    swpal x9, x10, [x0]                 // without a flag of others the last access: the record may be gone now
    lsr x10, x10, #32
    cbz x10, 3f
    stp x10, x3, [sp, #-16]!
    tbz w10, #0, 2f                     // WAITER_SLEEPS
    mov x1, #4
    mov w2, #0
    bl _os_sync_wake_by_address_all     // the address is only a name for the system
2:  ldp x1, x3, [sp], #16
    and w1, w1, #~WAITER_SLEEPS
    cmp w1, #0
    b.eq 3f
    mov x0, x19
    mov w2, w21
    bl Ltask_settle
3:  ldp x19, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
    // The scope has failed before the task began: only what it got along has to be closed. Whoever waits for the task
    // learns of the failure that was the reason. That record stays until all tasks of the scope have ended
4:  ldr x1, [x9, #SCOPE_FAILED]
    cbz x1, 5f                          // the code of the scope itself has failed, and it does not look here
    and x1, x1, #-2
    add x1, x1, #TASK_TRAP
    add x0, x19, #TASK_TRAP
    mov x2, #TRAP_BYTES
    bl _memcpy
5:  mov x0, x19
    bl _rt__region_fail
    mov w0, #1
    b 1b

// ---- asking to end ------------------------------------------------------------------------------------------------

// rt_cancel(task): asks the task, and those it has started, to end. Its calls of rt_wait return at once
FUNC rt_cancel
    PROBE
    add x9, x0, #TASK_NODE + SCOPE_CANCEL
    mov w10, #1
    stlr w10, [x9]
    b _rt__waiting_wake

// rt_cancelled() -> 1 the code that runs was asked to end: a task or a scope around it, or the deadline has passed
FUNC rt_cancelled
    THREAD x9, x10, 2f
    ldr x9, [x9, #THREAD_SCOPE]
    ldr x11, [x9, #SCOPE_DEADLINE]      // those further out are not earlier
1:  ldr w0, [x9, #SCOPE_CANCEL]
    cbnz w0, 3f
    ldr x9, [x9, #SCOPE_OUTER]
    cbnz x9, 1b
    mov x10, #FOREVER
    cmp x11, x10
    b.ne 4f
2:  mov x0, #0
3:  ret
4:  stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x11, [sp, #16]
    bl _rt_now
    ldr x11, [sp, #16]
    cmp x0, x11
    cset x0, ge
    ldp x29, x30, [sp], #32
    ret

// rt_deadline(time) -> the time or the deadline of the scope the code runs in, whatever is earlier: a call that waits
// uses it as its own limit, and asks rt_cancelled when it is reached
FUNC rt_deadline
    THREAD x9, x10, 1f
    ldr x9, [x9, #THREAD_SCOPE]
    ldr x9, [x9, #SCOPE_DEADLINE]
    cmp x0, x9
    csel x0, x0, x9, lt
1:  ret
