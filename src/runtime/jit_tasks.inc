// ---------------- Async JIT Task Spawn / Await / Combinators ----------------

// static void jit_task_run_body(RushJitTask *x0)
.globl _rush_jit_task_run_body
_rush_jit_task_run_body:
.Ljit_task_run_body:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    mov x20, x0                 // task ptr
    ldr x19, [x20, #TASK_GROUP_OFF] // keep x19 = group!

    // Check task or group cancel
    add x9, x20, #TASK_CANCEL_OFF
    ldar w10, [x9]
    cbnz w10, .Ljtrb_done
    add x9, x19, #GRP_CANCEL_OFF
    ldar w10, [x9]
    cbnz w10, .Ljtrb_done

    ldr x9, [x20, #TASK_FN_OFF]
    ldr x0, [x20, #TASK_ARG0_OFF]
    ldr x1, [x20, #TASK_ARG1_OFF]
    ldr x2, [x20, #TASK_ARG2_OFF]
    ldr x3, [x20, #TASK_ARG3_OFF]
    blr x9
    str x0, [x20, #TASK_RESULT_OFF]

.Ljtrb_done:
    add x9, x20, #TASK_DONE_OFF
    mov w10, #1
    stlr w10, [x9]

    add x9, x20, #TASK_WAITERS_OFF
    mov x10, #1
    swpal x10, x21, [x9]
.Ljtrb_wake:
    cbz x21, .Ljtrb_ret
    cmp x21, #1
    b.eq .Ljtrb_ret
    ldr x22, [x21, #FIBER_WAIT_NEXT_OFF]
    adrp x0, _rush_fiber_resume_job@PAGE
    add x0, x0, _rush_fiber_resume_job@PAGEOFF
    mov x1, x21
    bl _rush_pool_submit
    mov x21, x22
    b .Ljtrb_wake

.Ljtrb_ret:
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// static void jit_task_worker(RushJitTask *x0)
.Ljit_task_worker:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x20, x0                 // task ptr
    ldr x19, [x20, #TASK_GROUP_OFF]

    add x9, x20, #TASK_CLAIMED_OFF
    mov w10, #1
    swpal w10, w11, [x9]
    cbnz w11, .Ljtw_end
    mov x0, x20
    bl _rush_fiber_start_task
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.Ljtw_end:
    mov x0, x19
    bl _rush_group_end

    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// RushJitTask *_rush_jit_spawn(group x0, fn_ptr x1, a0 x2, a1 x3, a2 x4, a3 x5)
.globl _rush_jit_spawn
_rush_jit_spawn:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    str x25, [sp, #64]
    mov x19, x0                 // group
    mov x20, x1                 // fn_ptr
    mov x21, x2
    mov x22, x3
    mov x23, x4
    mov x24, x5

    // Bump-allocate 128B task slot from group-owned 8 KiB slab (63 slots/slab).
    add x0, x19, #GRP_SLAB_LOCK_OFF
    bl _os_unfair_lock_lock
    ldp x9, x10, [x19, #GRP_SLAB_CUR_OFF]
    cmp x9, x10
    b.lo .Ljs_slot
    mov x0, #64
    mov x1, #TASK_SLAB_BYTES
    bl _aligned_alloc
    cbz x0, .Ljs_oom
    ldr x10, [x19, #GRP_CLEANUP_HEAD_OFF]
    str x10, [x0, #0]
    str x0, [x19, #GRP_CLEANUP_HEAD_OFF]
    add x25, x0, #TASK_SLAB_FIRST_OFF
    add x11, x25, #TASK_SIZE
    mov x12, #TASK_SLAB_END_OFF
    add x12, x0, x12
    stp x11, x12, [x19, #GRP_SLAB_CUR_OFF]
    b .Ljs_unlock
.Ljs_slot:
    mov x25, x9
    add x11, x9, #TASK_SIZE
    str x11, [x19, #GRP_SLAB_CUR_OFF]
.Ljs_unlock:
    add x0, x19, #GRP_SLAB_LOCK_OFF
    bl _os_unfair_lock_unlock

    stp xzr, xzr, [x25, #0]
    stp x19, x20, [x25, #16]    // [16]=group, [24]=fn_ptr
    stp x21, x22, [x25, #32]    // arg0, arg1
    stp x23, x24, [x25, #48]    // arg2, arg3
    stp xzr, xzr, [x25, #64]
    stp xzr, xzr, [x25, #80]    // TASK_WAITERS_OFF = 0

    mov x0, x19
    bl _rush_group_begin

    adrp x0, .Ljit_task_worker@PAGE
    add x0, x0, .Ljit_task_worker@PAGEOFF
    mov x1, x25
    bl _rush_pool_submit

    mov x0, x25
    b .Ljs_ret
.Ljs_oom:
    add x0, x19, #GRP_SLAB_LOCK_OFF
    bl _os_unfair_lock_unlock
    mov x0, #0
.Ljs_ret:
    ldr x25, [sp, #64]
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #80
    ret

// uint32_t _rush_idle_wait(uint32_t w0_rounds) -> w0 = rounds + 1
// One step of waiting for another task, called when spinning did not help.
// The first rounds only give the core away. After that the waiter sleeps:
// what it waits for may take seconds and must not cost a core meanwhile. A
// fiber also gives its worker to other tasks now and then, because the task
// it waits for may need this very worker.
#define IDLE_YIELD_ROUNDS 2000
#define IDLE_SHORT_ROUNDS 2032
.globl _rush_idle_wait
_rush_idle_wait:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    str x19, [sp, #16]
    mov w19, w0
    bl _rush_fiber_current
    cbz x0, .Liwt_thread
    cmp w19, #IDLE_YIELD_ROUNDS
    b.hs 1f
    mvn w9, w19
    tst w9, #15                 // requeueing a fiber costs far more than
    b.ne .Liwt_yield            // sched_yield: do it every 16th round
    bl _rush_fiber_yield
    b .Liwt_done
1:
    mov x0, #1
    bl _rush_io_sleep
    b .Liwt_done
.Liwt_thread:
    cmp w19, #IDLE_YIELD_ROUNDS
    b.hs 1f
.Liwt_yield:
    bl _sched_yield
    b .Liwt_done
1:
    movz x9, #0xC350            // 50 us
    movz x10, #0xA120           // 500 us
    movk x10, #0x7, lsl #16
    cmp w19, #IDLE_SHORT_ROUNDS
    csel x9, x9, x10, lo
    stp xzr, x9, [sp, #32]
    add x0, sp, #32
    mov x1, #0
    bl _nanosleep               // a signal only makes this step shorter
.Liwt_done:
    adds w0, w19, #1
    csinv w0, w0, wzr, ne       // stay at the last round instead of wrapping
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// int64_t _rush_jit_await(RushJitTask *x0)
.globl _rush_jit_await
_rush_jit_await:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0
    mov w20, #0
    str wzr, [sp, #32]
.Lja_loop:
    add x9, x19, #TASK_DONE_OFF
    ldar w10, [x9]
    cbnz w10, .Lja_done
    add x9, x19, #TASK_CLAIMED_OFF
    mov w10, #1
    swpal w10, w11, [x9]
    cbnz w11, .Lja_spin
    mov x0, x19
    bl .Ljit_task_run_body
    b .Lja_done
.Lja_spin:
    bl _rush_fiber_current
    cbz x0, .Lja_os_spin
    mov x1, x19
    bl _rush_fiber_await_task
    b .Lja_loop
.Lja_os_spin:
    yield
    add w20, w20, #1
    tst w20, #63
    b.ne .Lja_loop
    ldr w0, [sp, #32]
    bl _rush_idle_wait
    str w0, [sp, #32]
    b .Lja_loop
.Lja_done:
    ldr x0, [x19, #TASK_RESULT_OFF]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// void _rush_task_all(RushJitTask **x0_tasks, size_t x1_count, int64_t *x2_out)
.globl _rush_task_all
_rush_task_all:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    mov x19, x0
    mov x20, x1
    mov x21, x2
    mov x22, #0
.Lta_loop:
    cmp x22, x20
    b.hs .Lta_done
    ldr x0, [x19, x22, lsl #3]
    bl _rush_jit_await
    cbz x21, 1f
    str x0, [x21, x22, lsl #3]
1:
    add x22, x22, #1
    b .Lta_loop
.Lta_done:
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// int64_t _rush_task_race(RushJitTask **x0_tasks, size_t x1_count)
.globl _rush_task_race
_rush_task_race:
    cbz x1, .Ltr_empty
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    mov x19, x0
    mov x20, x1
    mov w21, #0                 // scans
    mov w22, #0                 // waiting rounds
.Ltr_poll:
    mov x9, #0
.Ltr_scan:
    cmp x9, x20
    b.hs .Ltr_help
    ldr x10, [x19, x9, lsl #3]
    add x11, x10, #TASK_DONE_OFF
    ldar w12, [x11]
    cbnz w12, .Ltr_won
    add x9, x9, #1
    b .Ltr_scan
.Ltr_help:
    yield
    add w21, w21, #1
    tst w21, #63
    b.ne .Ltr_poll
    mov w0, w22
    bl _rush_idle_wait
    mov w22, w0
    b .Ltr_poll
.Ltr_won:
    mov x21, x9                 // winner idx
    ldr x22, [x10, #TASK_RESULT_OFF]
    mov x9, #0
    mov w12, #1
.Ltr_cancel_sib:
    cmp x9, x20
    b.hs .Ltr_ret
    cmp x9, x21
    b.eq .Ltr_skip
    ldr x10, [x19, x9, lsl #3]
    add x11, x10, #TASK_CANCEL_OFF
    stlr w12, [x11]
.Ltr_skip:
    add x9, x9, #1
    b .Ltr_cancel_sib
.Ltr_ret:
    mov x0, x22
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
.Ltr_empty:
    mov x0, #0
    ret
