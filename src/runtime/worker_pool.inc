// static void *worker_main(void *x0_id_plus_1)
.Lworker_main:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    mov x19, x0                 // (id + 1)
    sub x20, x19, #1            // self_id = 0..nw-1

    // Enable concurrent MAP_JIT execution on Apple Silicon worker thread
    mov w0, #1
    bl _pthread_jit_write_protect_np

    adrp x9, _g_worker_key@PAGE
    ldr x0, [x9, _g_worker_key@PAGEOFF]
    mov x1, x19
    bl _pthread_setspecific

.Lw_loop:
    adrp x9, _g_stop_flag@PAGE
    add x9, x9, _g_stop_flag@PAGEOFF
    ldar w10, [x9]
    cbnz w10, .Lw_exit

    mov x0, x20
    add x1, sp, #48             // 16B RushJob {fn, arg}
    bl .Lpool_fetch
    cbz x0, .Lw_spin
    ldp x9, x0, [sp, #48]
    blr x9
    b .Lw_loop

.Lw_spin:
    mov w21, #64
.Lw_spin_loop:
    yield
    adrp x9, _g_stop_flag@PAGE
    add x9, x9, _g_stop_flag@PAGEOFF
    ldar w10, [x9]
    cbnz w10, .Lw_exit
    mov x0, x20
    add x1, sp, #48
    bl .Lpool_fetch
    cbz x0, .Lw_spin_next
    ldp x9, x0, [sp, #48]
    blr x9
    b .Lw_loop
.Lw_spin_next:
    subs w21, w21, #1
    b.gt .Lw_spin_loop

    // Dekker handshake before parking on wake_cv
    adrp x0, _g_global_mu@PAGE
    add x0, x0, _g_global_mu@PAGEOFF
    bl _pthread_mutex_lock

    adrp x9, _g_sleeping@PAGE
    add x9, x9, _g_sleeping@PAGEOFF
    mov w10, #1
    ldaddal w10, w11, [x9]
    dmb ish

.Lw_wait_loop:
    adrp x9, _g_stop_flag@PAGE
    add x9, x9, _g_stop_flag@PAGEOFF
    ldar w10, [x9]
    cbnz w10, .Lw_wait_done
    bl .Lany_work_hint
    cbnz x0, .Lw_wait_done

    adrp x0, _g_wake_cv@PAGE
    add x0, x0, _g_wake_cv@PAGEOFF
    adrp x1, _g_global_mu@PAGE
    add x1, x1, _g_global_mu@PAGEOFF
    bl _pthread_cond_wait
    b .Lw_wait_loop

.Lw_wait_done:
    adrp x9, _g_sleeping@PAGE
    add x9, x9, _g_sleeping@PAGEOFF
    mov w10, #-1
    ldaddal w10, w11, [x9]

    adrp x0, _g_global_mu@PAGE
    add x0, x0, _g_global_mu@PAGEOFF
    bl _pthread_mutex_unlock
    b .Lw_loop

.Lw_exit:
    mov x0, #0
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// static uint32_t detect_worker_count(void)
.Ldetect_workers:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    adrp x9, _g_cfg_threads@PAGE
    ldr w0, [x9, _g_cfg_threads@PAGEOFF]
    cbnz w0, .Ldw_clamp
    adrp x0, .Lstr_rush_threads@PAGE
    add x0, x0, .Lstr_rush_threads@PAGEOFF
    bl _getenv
    cbz x0, .Ldw_sysconf
    ldrb w9, [x0]
    cbz w9, .Ldw_sysconf
    mov x1, #0
    mov w2, #10
    bl _strtol
    cmp x0, #0
    b.gt .Ldw_clamp
.Ldw_sysconf:
    mov w0, #SYS_SC_NPROCESSORS_ONLN
    bl _sysconf
    cmp x0, #4
    b.ge .Ldw_clamp
    mov w0, #4
.Ldw_clamp:
    cmp w0, #2
    b.ge .Ldw_hi
    mov w0, #2
.Ldw_hi:
    cmp w0, #RUSH_MAX_WORKERS
    b.le .Ldw_ret
    mov w0, #RUSH_MAX_WORKERS
.Ldw_ret:
    ldp x29, x30, [sp], #16
    ret

// static void ensure_pool(void) using ARMv8.1 LSE casal spin-once
.Lensure_pool:
    adrp x9, _g_pool_state@PAGE
    add x9, x9, _g_pool_state@PAGEOFF
    ldar x10, [x9]
    cmp x10, #2
    b.ne .Lep_slow
    ret
.Lep_slow:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
.Lep_retry:
    adrp x19, _g_pool_state@PAGE
    add x19, x19, _g_pool_state@PAGEOFF
    ldar x10, [x19]
    cmp x10, #2
    b.eq .Lep_done
    cmp x10, #1
    b.ne .Lep_try_claim
    yield
    b .Lep_retry
.Lep_try_claim:
    mov x11, #0
    mov x12, #1
    casal x11, x12, [x19]
    cbnz x11, .Lep_retry

    // We won initialization!
    adrp x0, _g_global_mu@PAGE
    add x0, x0, _g_global_mu@PAGEOFF
    mov x1, #0
    bl _pthread_mutex_init

    adrp x0, _g_wake_cv@PAGE
    add x0, x0, _g_wake_cv@PAGEOFF
    mov x1, #0
    bl _pthread_cond_init

    mov x0, #(RUSH_GLOBAL_CAP * 16)
    bl _malloc
    adrp x9, _g_global_buf@PAGE
    str x0, [x9, _g_global_buf@PAGEOFF]
    // The ring starts empty at its initial size on every pool start.
    mov x10, #RUSH_GLOBAL_CAP
    adrp x9, _g_global_cap@PAGE
    str x10, [x9, _g_global_cap@PAGEOFF]
    adrp x9, _g_global_head@PAGE
    str xzr, [x9, _g_global_head@PAGEOFF]
    adrp x9, _g_global_tail@PAGE
    str xzr, [x9, _g_global_tail@PAGEOFF]
    adrp x9, _g_global_len@PAGE
    str xzr, [x9, _g_global_len@PAGEOFF]
    adrp x9, _g_global_approx@PAGE
    add x9, x9, _g_global_approx@PAGEOFF
    stlr xzr, [x9]

    adrp x0, _g_worker_key@PAGE
    add x0, x0, _g_worker_key@PAGEOFF
    mov x1, #0
    bl _pthread_key_create

    bl _rush_fiber_init

    bl .Ldetect_workers
    mov w20, w0                 // nw
    adrp x9, _g_num_workers@PAGE
    str w20, [x9, _g_num_workers@PAGEOFF]

    // Allocate nw * DQ_SIZE (64-byte aligned, rounded to multiple of 64)
    movz x10, #(DQ_SIZE & 0xFFFF)
    movk x10, #(DQ_SIZE >> 16), lsl #16
    mul x21, x20, x10
    add x21, x21, #63
    and x21, x21, #-64
    mov x0, #64
    mov x1, x21
    bl _aligned_alloc
    mov x22, x0
    adrp x9, _g_deques_ptr@PAGE
    str x22, [x9, _g_deques_ptr@PAGEOFF]
    mov x0, x22
    mov w1, #0
    mov x2, x21
    bl _memset

    mov w21, #0                 // i
.Lep_spawn:
    cmp w21, w20
    b.hs .Lep_atexit
    adrp x9, _g_worker_threads@PAGE
    add x9, x9, _g_worker_threads@PAGEOFF
    add x0, x9, x21, lsl #3
    mov x1, #0
    adrp x2, .Lworker_main@PAGE
    add x2, x2, .Lworker_main@PAGEOFF
    add x3, x21, #1             // pass id + 1
    bl _pthread_create
    add w21, w21, #1
    b .Lep_spawn

.Lep_atexit:
    adrp x0, _rush_pool_shutdown@PAGE
    add x0, x0, _rush_pool_shutdown@PAGEOFF
    bl _atexit

    mov x10, #2
    stlr x10, [x19]
.Lep_done:
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// void _rush_set_threads(uint32_t n)
.globl _rush_set_threads
_rush_set_threads:
    cmp w0, #1
    b.ge .Lst_hi
    mov w0, #1
.Lst_hi:
    cmp w0, #RUSH_MAX_WORKERS
    b.le .Lst_store
    mov w0, #RUSH_MAX_WORKERS
.Lst_store:
    adrp x9, _g_cfg_threads@PAGE
    add x9, x9, _g_cfg_threads@PAGEOFF
    stlr w0, [x9]
    ret

// uint32_t _rush_num_threads(void)
.globl _rush_num_threads
_rush_num_threads:
    b .Ldetect_workers

// int64_t _rush_worker_id(void) -> 0..RUSH_MAX_WORKERS-1 on pool worker, -1 otherwise
.globl _rush_worker_id
_rush_worker_id:
    adrp x9, _g_pool_state@PAGE
    add x9, x9, _g_pool_state@PAGEOFF
    ldar x10, [x9]
    cmp x10, #2
    b.ne 1f
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    adrp x9, _g_worker_key@PAGE
    ldr x0, [x9, _g_worker_key@PAGEOFF]
    bl _pthread_getspecific
    ldp x29, x30, [sp], #16
    cbz x0, 1f
    sub x0, x0, #1
    cmp x0, #RUSH_MAX_WORKERS
    b.hs 1f
    ret
1:
    mov x0, #-1
    ret

// void _rush_pool_shutdown(void)
.globl _rush_pool_shutdown
_rush_pool_shutdown:
    adrp x9, _g_pool_state@PAGE
    add x9, x9, _g_pool_state@PAGEOFF
    ldar x10, [x9]
    cmp x10, #2
    b.eq .Lps_do
    ret
.Lps_do:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]

    adrp x9, _g_stop_flag@PAGE
    add x9, x9, _g_stop_flag@PAGEOFF
    mov w10, #1
    swpal w10, w11, [x9]
    cbnz w11, .Lps_ret          // already shut down

    bl _rush_reactor_shutdown

    adrp x0, _g_global_mu@PAGE
    add x0, x0, _g_global_mu@PAGEOFF
    bl _pthread_mutex_lock
    adrp x0, _g_wake_cv@PAGE
    add x0, x0, _g_wake_cv@PAGEOFF
    bl _pthread_cond_broadcast
    adrp x0, _g_global_mu@PAGE
    add x0, x0, _g_global_mu@PAGEOFF
    bl _pthread_mutex_unlock

    adrp x9, _g_num_workers@PAGE
    ldr w19, [x9, _g_num_workers@PAGEOFF]
    mov w20, #0
.Lps_join:
    cmp w20, w19
    b.hs .Lps_free
    adrp x9, _g_worker_threads@PAGE
    add x9, x9, _g_worker_threads@PAGEOFF
    ldr x0, [x9, x20, lsl #3]
    mov x1, #0
    bl _pthread_join
    add w20, w20, #1
    b .Lps_join

.Lps_free:
    bl _rush_fiber_pool_shutdown
    bl _rush_arena_ovf_shutdown
    bl _rush_scope_pool_shutdown
    adrp x9, _g_worker_key@PAGE
    add x9, x9, _g_worker_key@PAGEOFF
    ldr x0, [x9]
    str xzr, [x9]               // the next pool start makes a key of its own
    bl _pthread_key_delete
    adrp x9, _g_deques_ptr@PAGE
    ldr x0, [x9, _g_deques_ptr@PAGEOFF]
    bl _free
    adrp x9, _g_global_buf@PAGE
    ldr x0, [x9, _g_global_buf@PAGEOFF]
    bl _free
    adrp x0, _g_wake_cv@PAGE
    add x0, x0, _g_wake_cv@PAGEOFF
    bl _pthread_cond_destroy
    adrp x0, _g_global_mu@PAGE
    add x0, x0, _g_global_mu@PAGEOFF
    bl _pthread_mutex_destroy

    adrp x9, _g_pool_state@PAGE
    add x9, x9, _g_pool_state@PAGEOFF
    stlr xzr, [x9]
.Lps_ret:
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// void _rush_pool_submit(RushJobFn x0_fn, void *x1_arg)
.globl _rush_pool_submit
_rush_pool_submit:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0
    mov x20, x1

    bl .Lensure_pool

    adrp x9, _g_worker_key@PAGE
    ldr x0, [x9, _g_worker_key@PAGEOFF]
    bl _pthread_getspecific
    cbz x0, .Lsub_global
    sub x9, x0, #1              // wid
    adrp x10, _g_deques_ptr@PAGE
    ldr x10, [x10, _g_deques_ptr@PAGEOFF]
    movz x11, #(DQ_SIZE & 0xFFFF)
    movk x11, #(DQ_SIZE >> 16), lsl #16
    madd x0, x9, x11, x10
    mov x1, x19
    mov x2, x20
    bl _rush_deque_push
    cbz x0, .Lsub_global

    // Fast wakeup only if a worker is parked
    dmb ish
    adrp x9, _g_sleeping@PAGE
    add x9, x9, _g_sleeping@PAGEOFF
    ldar w10, [x9]
    cbz w10, .Lsub_ret

    adrp x0, _g_global_mu@PAGE
    add x0, x0, _g_global_mu@PAGEOFF
    bl _pthread_mutex_lock
    adrp x0, _g_wake_cv@PAGE
    add x0, x0, _g_wake_cv@PAGEOFF
    bl _pthread_cond_signal
    adrp x0, _g_global_mu@PAGE
    add x0, x0, _g_global_mu@PAGEOFF
    bl _pthread_mutex_unlock
    b .Lsub_ret

.Lsub_global:
    mov x0, x19
    mov x1, x20
    bl .Lglobal_push
.Lsub_ret:
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// bool _rush_pool_help_one(void)
.globl _rush_pool_help_one
_rush_pool_help_one:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    bl .Lensure_pool
    adrp x9, _g_worker_key@PAGE
    ldr x0, [x9, _g_worker_key@PAGEOFF]
    bl _pthread_getspecific
    sub x0, x0, #1              // 0 -> -1 (external), id+1 -> id
    cmp x0, #0
    b.lt .Lho_none              // External/main thread yields instead of trapping actor tasks
    add x1, sp, #16
    bl .Lpool_fetch
    cbz x0, .Lho_none
    ldp x9, x0, [sp, #16]
    blr x9
    mov x0, #1
    ldp x29, x30, [sp], #32
    ret
.Lho_none:
    mov x0, #0
    ldp x29, x30, [sp], #32
    ret
