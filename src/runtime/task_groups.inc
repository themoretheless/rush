// ---------------- Structured Task Groups ----------------

// void _rush_group_init(RushTaskGroup *x0)
.globl _rush_group_init
_rush_group_init:
    stp xzr, xzr, [x0, #0]
    stp xzr, xzr, [x0, #16]
    stp xzr, xzr, [x0, #32]
    dmb ish
    ret

// void _rush_group_begin(RushTaskGroup *x0)
.globl _rush_group_begin
_rush_group_begin:
    add x9, x0, #GRP_ACTIVE_OFF
    mov w10, #1
    ldaddal w10, w11, [x9]
    ret

// void _rush_group_end(RushTaskGroup *x0)
.globl _rush_group_end
_rush_group_end:
    add x9, x0, #GRP_ACTIVE_OFF
    mov w10, #-1
    ldaddal w10, w11, [x9]
    ret

// void _rush_group_cancel(RushTaskGroup *x0)
.globl _rush_group_cancel
_rush_group_cancel:
    add x9, x0, #GRP_CANCEL_OFF
    mov w10, #1
    stlr w10, [x9]
    ret

// void _rush_group_drain(RushTaskGroup *x0)
.globl _rush_group_drain
_rush_group_drain:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0
    mov w20, #0
    str wzr, [sp, #32]
.Lgd_loop:
    add x9, x19, #GRP_ACTIVE_OFF
    ldar w10, [x9]
    cbz w10, .Lgd_done
    yield
    add w20, w20, #1
    tst w20, #63
    b.ne .Lgd_loop
    ldr w0, [sp, #32]
    bl _rush_idle_wait
    str w0, [sp, #32]
    b .Lgd_loop
.Lgd_done:
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// void _rush_group_free_tasks(RushTaskGroup *x0)
.globl _rush_group_free_tasks
_rush_group_free_tasks:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    add x9, x0, #GRP_CLEANUP_HEAD_OFF
    ldar x19, [x9]
    stlr xzr, [x9]
    stp xzr, xzr, [x0, #GRP_SLAB_CUR_OFF]
.Lgft_loop:
    cbz x19, .Lgft_done
    ldr x0, [x19, #0]
    str x0, [sp, #24]
    mov x0, x19
    bl _free
    ldr x19, [sp, #24]
    b .Lgft_loop
.Lgft_done:
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// RushTaskGroup *_rush_scope_enter(RushTaskGroup *x0_prev)
.globl _rush_scope_enter
_rush_scope_enter:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0                 // prev_group
    adrp x0, _g_scope_pool_lock@PAGE
    add x0, x0, _g_scope_pool_lock@PAGEOFF
    bl _os_unfair_lock_lock
    adrp x9, _g_scope_pool_head@PAGE
    add x9, x9, _g_scope_pool_head@PAGEOFF
    ldr x20, [x9]
    cbz x20, .Lse_miss
    ldr x10, [x20, #0]
    str x10, [x9]
    adrp x9, _g_scope_pool_cnt@PAGE
    add x9, x9, _g_scope_pool_cnt@PAGEOFF
    ldr w10, [x9]
    sub w10, w10, #1
    str w10, [x9]
    adrp x0, _g_scope_pool_lock@PAGE
    add x0, x0, _g_scope_pool_lock@PAGEOFF
    bl _os_unfair_lock_unlock
    b .Lse_init
.Lse_miss:
    adrp x0, _g_scope_pool_lock@PAGE
    add x0, x0, _g_scope_pool_lock@PAGEOFF
    bl _os_unfair_lock_unlock
    mov x0, #GRP_SIZE
    bl _malloc
    mov x20, x0
.Lse_init:
    mov x0, x20
    bl _rush_group_init
    str x19, [x20, #GRP_PREV_OFF]
    mov x0, x20
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// RushTaskGroup *_rush_scope_leave(RushTaskGroup *x0_grp)
.globl _rush_scope_leave
_rush_scope_leave:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0                 // grp
    bl _rush_group_drain
    mov x0, x19
    bl _rush_group_free_tasks
    ldr x20, [x19, #GRP_PREV_OFF]
    adrp x0, _g_scope_pool_lock@PAGE
    add x0, x0, _g_scope_pool_lock@PAGEOFF
    bl _os_unfair_lock_lock
    adrp x9, _g_scope_pool_cnt@PAGE
    add x9, x9, _g_scope_pool_cnt@PAGEOFF
    ldr w10, [x9]
    cmp w10, #64
    b.hs .Lsl_free
    add w10, w10, #1
    str w10, [x9]
    adrp x9, _g_scope_pool_head@PAGE
    add x9, x9, _g_scope_pool_head@PAGEOFF
    ldr x10, [x9]
    str x10, [x19, #0]
    str x19, [x9]
    adrp x0, _g_scope_pool_lock@PAGE
    add x0, x0, _g_scope_pool_lock@PAGEOFF
    bl _os_unfair_lock_unlock
    b .Lsl_ret
.Lsl_free:
    adrp x0, _g_scope_pool_lock@PAGE
    add x0, x0, _g_scope_pool_lock@PAGEOFF
    bl _os_unfair_lock_unlock
    mov x0, x19
    bl _free
.Lsl_ret:
    mov x0, x20
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.globl _rush_scope_pool_shutdown
_rush_scope_pool_shutdown:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    adrp x0, _g_scope_pool_lock@PAGE
    add x0, x0, _g_scope_pool_lock@PAGEOFF
    bl _os_unfair_lock_lock
    adrp x9, _g_scope_pool_head@PAGE
    add x9, x9, _g_scope_pool_head@PAGEOFF
    ldr x19, [x9]
    str xzr, [x9]
    adrp x9, _g_scope_pool_cnt@PAGE
    add x9, x9, _g_scope_pool_cnt@PAGEOFF
    str wzr, [x9]
    adrp x0, _g_scope_pool_lock@PAGE
    add x0, x0, _g_scope_pool_lock@PAGEOFF
    bl _os_unfair_lock_unlock
.Lsps_loop:
    cbz x19, .Lsps_done
    ldr x20, [x19, #0]
    mov x0, x19
    bl _free
    mov x19, x20
    b .Lsps_loop
.Lsps_done:
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
