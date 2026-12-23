// Running code so that it can fail: run frames, the way back from a failure, tasks on the calling thread.
//
// rt__guard calls a function. When a check fails under it, the frames in between are dropped:
// their regions and tasks are found through the record of the thread, are ended, and rt__guard
// returns 1. Everything needed for that stands in its frame, the run frame (rt.inc).
#include "rt.inc"

#define RESCUE_BYTES (THREAD_BYTES - THREAD_RESCUE_LOW)

TEXTS
Llocked_text:
    .asciz "fatal: a function returned and kept the lock of a shared value\n"
Lscope_text:
    .asciz "fatal: a function returned and did not end its scope\n"
Lregion_text:
    .asciz "fatal: a function returned and did not free its region, or that of a task it had waited for\n"

ZEROS Lfail_hook, 8, 3

// x0 = function, x1..x3 = its arguments, x4 = record for a failure, x5 = the task that runs from
// now on, x6 = region of that task that ends when the function fails, 0 = none, x7 = the scope around
// what the function starts, 0 = that of the caller
// -> 0 the function returned and all tasks it has started have ended, 1 a check failed
INNER rt__guard
    sub sp, sp, #RUN_BYTES
    stp x29, x30, [sp, #RUN_X29]
    mov x29, sp
    stp x19, x20, [sp, #RUN_X19]
    stp x21, x22, [sp, #RUN_X19 + 16]
    stp x23, x24, [sp, #RUN_X19 + 32]
    stp x25, x26, [sp, #RUN_X19 + 48]
    stp x27, x28, [sp, #RUN_X19 + 64]
    stp d8, d9, [sp, #RUN_D8]
    stp d10, d11, [sp, #RUN_D8 + 16]
    stp d12, d13, [sp, #RUN_D8 + 32]
    stp d14, d15, [sp, #RUN_D8 + 48]
    mov x20, x0
    mov x21, x1
    mov x22, x2
    mov x23, x3
    stp x5, x4, [sp, #-32]!
    stp x6, x7, [sp, #16]
    bl _rt__thread
    mov x19, x0
    ldp x6, x7, [sp, #16]
    ldp x5, x4, [sp], #32
    ldp x9, x10, [x19, #THREAD_CHAIN]
    stp x9, x10, [sp, #RUN_LINK]
    add x9, sp, #RUN_REGION
    mov x11, sp
    stp x9, x11, [x19, #THREAD_CHAIN]
    add x10, sp, #RUN_CHUNK
    ldr x11, [x19, #THREAD_SECRET]
    eor x11, x11, x10
    eor x11, x11, #RANK_RUN
    stp x10, x11, [sp, #RUN_CHUNK]
    ldr x9, [x19, #THREAD_RUN]
    stp x9, x4, [sp, #RUN_PREV]
    ldp x9, x10, [x19, #THREAD_TASK]
    stp x9, x10, [sp, #RUN_TASK]
    ldr x9, [x19, #THREAD_IN_PIECE]     // and THREAD_BLOCKS
    stp x9, x6, [sp, #RUN_IN_PIECE]
    ldp x9, x10, [x19, #THREAD_HELD]    // and THREAD_USES
    stp x9, x10, [sp, #RUN_HELD]
    str xzr, [x19, #THREAD_HELD]
    ldrb w9, [x19, #THREAD_READS]
    mrs x10, FPCR
    stp x10, x9, [sp, #RUN_FPCR]        // and RUN_READS
    ldr x9, [x19, #THREAD_OWN]
    str x9, [sp, #RUN_OWN]
    str xzr, [x19, #THREAD_OWN]
    mov x9, sp
    str x9, [x19, #THREAD_RUN]
    ldr x9, [x19, #THREAD_SCOPE]
    cmp x7, #0
    csel x7, x7, x9, ne
    ldr x9, [x7, #SCOPE_DEADLINE]
    add x10, sp, #RUN_SCOPE
    stp x7, x9, [x10]
    stp xzr, xzr, [x10, #SCOPE_CANCEL]  // also SCOPE_RUNNING and SCOPE_CHILDREN
    str xzr, [x10, #SCOPE_FAILED]
    stp x5, x10, [x19, #THREAD_TASK]
    mov x0, x21
    mov x1, x22
    mov x2, x23
    blr x20
    ldr x9, [x19, #THREAD_SCOPE]
    add x0, sp, #RUN_SCOPE
    cmp x9, x0
    b.ne 2f
    mov w1, #WAITER_DROPPED
    bl _rt__scope_finish                // a task must not outlive the one that started it
    ldr x9, [x19, #THREAD_CHAIN]
    add x10, sp, #RUN_REGION
    cmp x9, x10
    b.ne 4f
    ldr x9, [x19, #THREAD_HELD]
    cbnz x9, 3f
    ldrb w9, [x19, #THREAD_READS]
    ldr w10, [sp, #RUN_READS]
    cmp w9, w10
    b.ne 3f
    mov x0, #0
    b Lguard_end
2:  ADDRESS x0, Lscope_text
    b _rt__fatal
3:  ADDRESS x0, Llocked_text
    b _rt__fatal
4:  ADDRESS x0, Lregion_text
    b _rt__fatal

// x0 = status, x19 = record of the thread, sp = x29 = run frame
LOCAL Lguard_end
    ldp x9, x10, [sp, #RUN_LINK]
    stp x9, x10, [x19, #THREAD_CHAIN]
    ldr x9, [sp, #RUN_PREV]
    str x9, [x19, #THREAD_RUN]
    ldp x9, x10, [sp, #RUN_TASK]
    stp x9, x10, [x19, #THREAD_TASK]
    ldr x9, [sp, #RUN_IN_PIECE]
    str x9, [x19, #THREAD_IN_PIECE]
    ldp x9, x10, [sp, #RUN_HELD]
    stp x9, x10, [x19, #THREAD_HELD]
    ldr x9, [sp, #RUN_OWN]
    str x9, [x19, #THREAD_OWN]
    ldr x9, [sp, #RUN_FPCR]
    mrs x10, FPCR
    cmp x9, x10
    b.ne 2f                             // writing it takes 35 cycles, reading it one
1:  ldp d8, d9, [sp, #RUN_D8]
    ldp d10, d11, [sp, #RUN_D8 + 16]
    ldp d12, d13, [sp, #RUN_D8 + 32]
    ldp d14, d15, [sp, #RUN_D8 + 48]
    ldp x19, x20, [sp, #RUN_X19]
    ldp x21, x22, [sp, #RUN_X19 + 16]
    ldp x23, x24, [sp, #RUN_X19 + 32]
    ldp x25, x26, [sp, #RUN_X19 + 48]
    ldp x27, x28, [sp, #RUN_X19 + 64]
    ldp x29, x30, [sp, #RUN_X29]
    add sp, sp, #RUN_BYTES
    ret
2:  msr FPCR, x9
    b 1b

// A check has failed and its record is complete. x0 = record of the thread, sp = below everything
// that is still needed; the frames above it are dead up to the run frame. Does not return
INNER rt__unwind
    mov x19, x0
    ldr x20, [x19, #THREAD_RUN]
    cbz x20, 5f
    // The clean-up goes on below the frames, so that the regions in them stay readable. When there
    // is little left (or nothing: stack overflow) it uses the stack for such cases
    mov x9, sp
    sub x10, x9, x19
    cmp x10, #THREAD_BYTES
    b.lo 1f                             // already there
    ldr x10, [x19, #THREAD_STACK_LOW]
    sub x10, x9, x10
    cmp x10, #RESCUE_BYTES
    b.ge 1f                             // signed: sp may be below the end
    add x9, x19, #THREAD_BYTES
1:  and x9, x9, #-16
    mov sp, x9
    stp x20, xzr, [sp, #-16]!           // a frame record: the callers end at the run frame
    mov x29, sp
    mov x0, x19
    bl _rt__locks_fail                  // first, because others may wait for them
    mov x0, x19
    bl _rt__scopes_fail                 // before the regions: the tasks use memory of them
    mov x21, x0                         // records of tasks, which stay until all entries are closed
    ADDRESS x9, Lfail_hook
    ldar x9, [x9]
    cbz x9, 2f
    blr x9                              // and so may work on another device
2:  ldr x0, [x19, #THREAD_CHAIN]
    add x9, x20, #RUN_REGION
    cmp x0, x9
    b.eq 3f
    cbz x0, 99f
    // The region of a task this code has waited for: its record may stand in entries further out
    ldr x9, [x0, #REGION_CHUNK]
7:  mov x10, x9
    ldr x9, [x10, #CHUNK_OLDER]
    cbnz x9, 7b
    add x10, x10, #CHUNK_HEAD
    cmp x10, x0
    b.ne 8f
    mov x22, x0
    bl _rt__region_release
    mov x0, x22
    mov x1, x21
    bl _rt__grave_add
    mov x21, x0
    b 2b
8:  bl _rt__region_end
    b 2b
3:  ldr x0, [x20, #RUN_OWNED]
    cbz x0, 9f
    bl _rt__region_fail
9:  mov x0, x21
    bl _rt__graves_end
4:  bl _rt_flush
    ldr w0, [x19, #THREAD_BLOCKS]
    ldr w1, [x20, #RUN_BLOCKS]
    subs w0, w0, w1
    b.ls 6f
    bl _rt_block_end                    // it failed between rt_block_begin and rt_block_end
    b 4b
6:  mov sp, x20
    mov x29, x20
    mov x0, #1
    b Lguard_end
    // Code that was not started by rt_run: nobody can go on
5:  add x0, x19, #THREAD_TRAP
    b _rt__trap_exit
    DAMAGED

// rt_fail_hook(fn): fn() is called on the thread of every task that fails, before its regions and frames go. What
// still uses their memory without being a task has to end there: launches on the GPU
FUNC rt_fail_hook
    ADDRESS x9, Lfail_hook
    stlr x0, [x9]
    ret

// x0 = region of code that failed: its resources are closed, its memory is given back. A failure while
// a resource is closed ends only that; the first failure is the one that is reported
INNER rt__region_end
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x0, [sp, #16]
    mov x1, #0
    bl _rt__resources_end
    ldr x0, [sp, #16]
    ldp x29, x30, [sp], #32
    b _rt_region_free

// x0 = region of a task that failed: the same, but the record of the task stays when it lies in the region
INNER rt__region_fail
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x0, [sp, #16]
    mov x1, #0
    bl _rt__resources_end
    ldr x0, [sp, #16]
    ldp x29, x30, [sp], #32
    b _rt__region_strip

// x0 = region, x1 = record for the first failure, 0 = nobody asks: closes all resources, whatever happens
// -> w0 = 1: one could not be closed
INNER rt__resources_end
    ldr x9, [x0, #REGION_FINS]
    cbnz x9, 1f
    mov w0, #0
    ret
1:  ENTER_6
    mov x19, x0
    mov x21, x1
    mov w22, #0
    bl _rt__thread
    mov x20, x0
2:  ADDRESS x0, _rt_entry_end
    ldr x1, [x19, #REGION_FINS]
    cbz x1, 3f
    add x4, x20, #THREAD_TRAP
    cmp x21, #0
    csel x4, x4, x21, eq
    ldr x5, [x20, #THREAD_TASK]
    mov x6, #0
    mov x7, #0
    bl _rt__guard
    cbz w0, 2b
    mov w22, #1
    mov x21, #0
    b 2b
3:  mov w0, w22
    LEAVE_6
    ret

// ---- tasks on the calling thread --------------------------------------------------------------

// rt_run(task, fn, env) -> 0 fn(env) returned, 1 a check failed: the record is in the task, its
// region is empty
FUNC rt_run
    ENTER_6
    mov x19, x0
    stp x1, x2, [x19, #TASK_FN]
    mov w9, #STATE_RUNNING
    str w9, [x19, #TASK_STATE]
    str xzr, [x19, #TASK_OWNER]
    bl _rt__thread
    ldr x9, [x0, #THREAD_SCOPE]
    ldr x10, [x9, #SCOPE_DEADLINE]
    add x7, x19, #TASK_NODE
    stp x9, x10, [x7]
    str wzr, [x7, #SCOPE_CANCEL]
    ldp x0, x1, [x19, #TASK_FN]
    add x4, x19, #TASK_TRAP
    mov x5, x19
    mov x6, x19
    bl _rt__guard
    add w9, w0, #STATE_FINISHED
    add x10, x19, #TASK_STATE
    stlr w9, [x10]
    LEAVE_6
    ret

// rt_region_own() -> the region where the running code may take memory that lives as long as its task: that of the task
// record, or the one rt_region_use has named. Never 0 in code that a task runs.
// Changes only x0 to x2
FUNC rt_region_own
    mov x0, #0
    THREAD x1, x2, 1f
    ldr x0, [x1, #THREAD_OWN]
    cbnz x0, 1f
    ldr x0, [x1, #THREAD_TASK]          // its region is the first field
1:  ret

// rt_region_use(region) -> what it was before: until it is called again, rt_region_own gives this region, 0 = that of the
// task. A piece of a parallel loop runs for the task that waits for it, often on another thread, so it has a region of
// its own meanwhile. A run frame begins without one and puts back the one from before, also when its code fails
FUNC rt_region_use
    THREAD x9, x10, 1f
    ldr x10, [x9, #THREAD_OWN]
    str x0, [x9, #THREAD_OWN]
    mov x0, x10
    ret
1:  mov x0, #0
    ret

// ---- bounds of what code may open: docs/system.md, section 3 ------------------------------------

// rt_uses_begin(record): the function that begins may open only what the rights in the record cover, and so may
// everything it calls or starts. The record lies in its frame; word 0 is for the record around it, the rest is read by
// the library. A failure takes the records of the frames it drops off the list
FUNC rt_uses_begin
    THREAD x9, x10, 2f
1:  ldr x10, [x9, #THREAD_USES]
    str x10, [x0]
    str x0, [x9, #THREAD_USES]
    ret
2:  stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x0, [sp, #16]
    bl _rt__thread
    mov x9, x0
    ldr x0, [sp, #16]
    ldp x29, x30, [sp], #32
    b 1b

// rt_uses_end(record): the function returns
FUNC rt_uses_end
    THREAD x9, x10, 1f
    ldr x10, [x0]
    str x10, [x9, #THREAD_USES]
1:  ret

// rt_uses() -> newest record that holds for the code that runs, 0 = none
FUNC rt_uses
    THREAD x9, x10, 1f
    ldr x0, [x9, #THREAD_USES]
    ret
1:  mov x0, #0
    ret
