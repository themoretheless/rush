// bool _rush_deque_push(RushWorkDeque *x0, RushJobFn x1, void *x2)
.globl _rush_deque_push
_rush_deque_push:
    ldr x9, [x0, #DQ_BOT_OFF]
    add x10, x0, #DQ_TOP_OFF
    ldar x11, [x10]
    sub x12, x9, x11
    cmp x12, #RUSH_DEQUE_CAP
    b.hs .Ldq_push_full
    and x13, x9, #RUSH_DEQUE_MASK
    add x14, x0, #DQ_BUF_OFF
    add x14, x14, x13, lsl #4
    stp x1, x2, [x14]
    add x9, x9, #1
    add x15, x0, #DQ_BOT_OFF
    stlr x9, [x15]
    mov x0, #1
    ret
.Ldq_push_full:
    mov x0, #0
    ret

// bool _rush_deque_pop(RushWorkDeque *x0, RushJob *x1_out_16b)
.globl _rush_deque_pop
_rush_deque_pop:
    add x9, x0, #DQ_BOT_OFF
    ldr x10, [x9]
    sub x10, x10, #1            // b = bottom - 1
    str x10, [x9]
    dmb ish
    add x11, x0, #DQ_TOP_OFF
    ldar x12, [x11]             // t = top
    cmp x12, x10
    b.gt .Ldq_pop_empty
    and x13, x10, #RUSH_DEQUE_MASK
    add x14, x0, #DQ_BUF_OFF
    add x14, x14, x13, lsl #4
    ldp x15, x16, [x14]
    b.lt .Ldq_pop_ok
    // t == b: resolve race via ARMv8.1 LSE casal
    mov x17, x12
    add x8, x12, #1
    casal x17, x8, [x11]
    str x8, [x9]                // restore bottom = t + 1
    cmp x17, x12
    b.ne .Ldq_pop_fail
.Ldq_pop_ok:
    stp x15, x16, [x1]
    mov x0, #1
    ret
.Ldq_pop_empty:
    add x10, x10, #1
    str x10, [x9]
.Ldq_pop_fail:
    mov x0, #0
    ret

// bool _rush_deque_steal(RushWorkDeque *x0, RushJob *x1_out_16b)
.globl _rush_deque_steal
_rush_deque_steal:
    add x9, x0, #DQ_TOP_OFF
    ldar x10, [x9]              // t = top
    dmb ish
    add x11, x0, #DQ_BOT_OFF
    ldar x12, [x11]             // b = bottom
    cmp x10, x12
    b.ge .Ldq_steal_fail
    and x13, x10, #RUSH_DEQUE_MASK
    add x14, x0, #DQ_BUF_OFF
    add x14, x14, x13, lsl #4
    ldp x15, x16, [x14]
    mov x17, x10
    add x8, x10, #1
    casal x17, x8, [x9]
    cmp x17, x10
    b.ne .Ldq_steal_fail
    stp x15, x16, [x1]
    mov x0, #1
    ret
.Ldq_steal_fail:
    mov x0, #0
    ret

// static void global_push(fn x0, arg x1)
.Lglobal_push:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0
    mov x20, x1

    adrp x0, _g_global_mu@PAGE
    add x0, x0, _g_global_mu@PAGEOFF
    bl _pthread_mutex_lock

    adrp x9, _g_global_len@PAGE
    ldr x10, [x9, _g_global_len@PAGEOFF]
    adrp x11, _g_global_cap@PAGE
    ldr x11, [x11, _g_global_cap@PAGEOFF]
    cmp x10, x11
    b.lo 1f
    // A job that is not queued never runs: its task group never drains
    // and a parked fiber is never resumed. The ring grows instead.
    bl .Lglobal_grow
1:
    adrp x9, _g_global_len@PAGE
    ldr x10, [x9, _g_global_len@PAGEOFF]
    adrp x15, _g_global_cap@PAGE
    ldr x15, [x15, _g_global_cap@PAGEOFF]
    sub x15, x15, #1            // index mask
    adrp x11, _g_global_tail@PAGE
    ldr x12, [x11, _g_global_tail@PAGEOFF]
    adrp x13, _g_global_buf@PAGE
    ldr x13, [x13, _g_global_buf@PAGEOFF]
    add x14, x13, x12, lsl #4
    stp x19, x20, [x14]

    add x12, x12, #1
    and x12, x12, x15
    str x12, [x11, _g_global_tail@PAGEOFF]

    add x10, x10, #1
    str x10, [x9, _g_global_len@PAGEOFF]
    adrp x11, _g_global_approx@PAGE
    add x11, x11, _g_global_approx@PAGEOFF
    stlr x10, [x11]

    adrp x9, _g_sleeping@PAGE
    add x9, x9, _g_sleeping@PAGEOFF
    ldar w10, [x9]
    cbz w10, 2f
    adrp x0, _g_wake_cv@PAGE
    add x0, x0, _g_wake_cv@PAGEOFF
    bl _pthread_cond_signal
2:

    adrp x0, _g_global_mu@PAGE
    add x0, x0, _g_global_mu@PAGEOFF
    bl _pthread_mutex_unlock

    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Double the global ring, keeping queue order. Caller holds _g_global_mu.
// Without memory for the ring the scheduler cannot keep its promise to run
// what was submitted, so that ends the process rather than losing a job.
.Lglobal_grow:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    str x21, [sp, #32]
    adrp x9, _g_global_cap@PAGE
    ldr x19, [x9, _g_global_cap@PAGEOFF]
    lsl x0, x19, #5             // 2 * capacity * sizeof(RushJob)
    bl _malloc
    cbz x0, .Lgg_oom
    mov x20, x0
    adrp x9, _g_global_buf@PAGE
    ldr x21, [x9, _g_global_buf@PAGEOFF]
    adrp x9, _g_global_head@PAGE
    ldr x10, [x9, _g_global_head@PAGEOFF]
    adrp x9, _g_global_len@PAGE
    ldr x11, [x9, _g_global_len@PAGEOFF]
    sub x12, x19, #1
    mov x13, #0
1:
    cmp x13, x11
    b.hs 2f
    add x14, x21, x10, lsl #4
    ldp x15, x16, [x14]
    add x14, x20, x13, lsl #4
    stp x15, x16, [x14]
    add x10, x10, #1
    and x10, x10, x12
    add x13, x13, #1
    b 1b
2:
    adrp x9, _g_global_buf@PAGE
    str x20, [x9, _g_global_buf@PAGEOFF]
    adrp x9, _g_global_head@PAGE
    str xzr, [x9, _g_global_head@PAGEOFF]
    adrp x9, _g_global_tail@PAGE
    str x11, [x9, _g_global_tail@PAGEOFF]
    lsl x19, x19, #1
    adrp x9, _g_global_cap@PAGE
    str x19, [x9, _g_global_cap@PAGEOFF]
    mov x0, x21
    bl _free
    ldr x21, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
.Lgg_oom:
    bl _abort

// static bool global_pop(RushJob *x0_out)
.Lglobal_pop:
    adrp x9, _g_global_approx@PAGE
    add x9, x9, _g_global_approx@PAGEOFF
    ldar x10, [x9]
    cbnz x10, .Lgpop_lock
    mov x0, #0
    ret
.Lgpop_lock:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0

    adrp x0, _g_global_mu@PAGE
    add x0, x0, _g_global_mu@PAGEOFF
    bl _pthread_mutex_lock

    adrp x9, _g_global_len@PAGE
    ldr x10, [x9, _g_global_len@PAGEOFF]
    cbnz x10, .Lgpop_take
    adrp x0, _g_global_mu@PAGE
    add x0, x0, _g_global_mu@PAGEOFF
    bl _pthread_mutex_unlock
    mov x0, #0
    b .Lgpop_ret

.Lgpop_take:
    adrp x11, _g_global_head@PAGE
    ldr x12, [x11, _g_global_head@PAGEOFF]
    adrp x13, _g_global_buf@PAGE
    ldr x13, [x13, _g_global_buf@PAGEOFF]
    add x14, x13, x12, lsl #4
    ldp x15, x16, [x14]
    stp x15, x16, [x19]

    add x12, x12, #1
    adrp x15, _g_global_cap@PAGE
    ldr x15, [x15, _g_global_cap@PAGEOFF]
    sub x15, x15, #1
    and x12, x12, x15
    str x12, [x11, _g_global_head@PAGEOFF]

    sub x10, x10, #1
    str x10, [x9, _g_global_len@PAGEOFF]
    adrp x11, _g_global_approx@PAGE
    add x11, x11, _g_global_approx@PAGEOFF
    stlr x10, [x11]

    adrp x0, _g_global_mu@PAGE
    add x0, x0, _g_global_mu@PAGEOFF
    bl _pthread_mutex_unlock
    mov x0, #1
.Lgpop_ret:
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// static bool pool_any_work_hint(void)
.Lany_work_hint:
    adrp x9, _g_global_approx@PAGE
    add x9, x9, _g_global_approx@PAGEOFF
    ldar x10, [x9]
    cbnz x10, .Lawh_yes

    adrp x9, _g_num_workers@PAGE
    ldr w10, [x9, _g_num_workers@PAGEOFF]
    adrp x11, _g_deques_ptr@PAGE
    ldr x11, [x11, _g_deques_ptr@PAGEOFF]
    mov w12, #0
    movz x15, #(DQ_SIZE & 0xFFFF)
    movk x15, #(DQ_SIZE >> 16), lsl #16
.Lawh_loop:
    cmp w12, w10
    b.hs .Lawh_no
    ldar x13, [x11, #DQ_TOP_OFF]
    add x14, x11, #DQ_BOT_OFF
    ldar x14, [x14]
    cmp x14, x13
    b.gt .Lawh_yes
    add x11, x11, x15
    add w12, w12, #1
    b .Lawh_loop
.Lawh_yes:
    mov x0, #1
    ret
.Lawh_no:
    mov x0, #0
    ret

// static bool pool_fetch_job(int64_t self_id, RushJob *out)
.Lpool_fetch:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    mov x19, x0                 // self_id (-1 or 0..nw-1)
    mov x20, x1                 // out_job

    cmp x19, #0
    b.lt .Lpf_global
    adrp x9, _g_deques_ptr@PAGE
    ldr x9, [x9, _g_deques_ptr@PAGEOFF]
    movz x10, #(DQ_SIZE & 0xFFFF)
    movk x10, #(DQ_SIZE >> 16), lsl #16
    madd x0, x19, x10, x9
    mov x1, x20
    bl _rush_deque_pop
    cbnz x0, .Lpf_yes

.Lpf_global:
    mov x0, x20
    bl .Lglobal_pop
    cbnz x0, .Lpf_yes

    adrp x9, _g_num_workers@PAGE
    ldr w21, [x9, _g_num_workers@PAGEOFF]
    add x22, x19, #1            // start = self_id + 1 (0 if self_id == -1)
    mov x23, #0                 // off
.Lpf_steal_loop:
    cmp x23, x21
    b.hs .Lpf_no
    add x10, x22, x23
    udiv x11, x10, x21
    msub x10, x11, x21, x10     // idx = (start + off) % nw
    cmp x10, x19
    b.eq .Lpf_steal_next
    adrp x11, _g_deques_ptr@PAGE
    ldr x11, [x11, _g_deques_ptr@PAGEOFF]
    movz x12, #(DQ_SIZE & 0xFFFF)
    movk x12, #(DQ_SIZE >> 16), lsl #16
    madd x0, x10, x12, x11
    mov x1, x20
    bl _rush_deque_steal
    cbnz x0, .Lpf_yes
.Lpf_steal_next:
    add x23, x23, #1
    b .Lpf_steal_loop
.Lpf_yes:
    mov x0, #1
    b .Lpf_ret
.Lpf_no:
    mov x0, #0
.Lpf_ret:
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
