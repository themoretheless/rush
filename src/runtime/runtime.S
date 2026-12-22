#include "defs.inc"

// The loader maps zero-filled pages on demand and reclaims them at dlclose.
// Only the prefix actually touched by an execution needs to be cleared.
#define ARENA_SLAB_BYTES (32 * 1024 * 1024)
// A thread of an execution with a task group bumps a chunk of its own and
// meets the other threads only when the chunk runs out. The record lives
// behind a thread key and outlives executions; the epoch tells it that its
// chunk went with the previous one.
#define TLAB_CUR                0
#define TLAB_END                8
#define TLAB_EPOCH              16
#define TLAB_NEXT               24      // size of the next chunk
#define TLAB_SIZE               32
#define TLAB_FIRST_CHUNK        4096    // doubles up to TLAB_LAST_CHUNK
#define TLAB_LAST_CHUNK         (256 * 1024)
#define TLAB_MAX_REQUEST        2048    // larger requests go to the shared arena
.zerofill __DATA,__bss,_g_arena_primary,ARENA_SLAB_BYTES,6

.section __DATA,__data
.p2align 6
_g_pool_state:      .quad 0     // 0=uninit, 1=initing, 2=ready
_g_stop_flag:       .long 0
_g_num_workers:     .long 0
_g_cfg_threads:     .long 0
_g_sleeping:        .long 0
.p2align 3
_g_worker_key:      .quad 0
_g_deques_ptr:      .quad 0
_g_global_buf:      .quad 0
_g_global_head:     .quad 0
_g_global_tail:     .quad 0
_g_global_len:      .quad 0
_g_global_cap:      .quad 0     // ring capacity in jobs, a power of two
_g_global_approx:   .quad 0
_g_atexit_done:     .long 0
.p2align 2
_g_exec_lock:       .long 0
_g_arena_lock:      .long 0
.p2align 3
_g_arena_head:      .quad 0
_g_arena_epoch:     .quad 1     // executions the arena has served, plus one
_g_tlab_key1:       .quad 0     // thread key of the chunk records plus one, 0 until made
// Overflow (base, used, capacity) must remain adjacent for the serial path.
_g_arena_prim_dirty: .quad 0    // monotonic high-water mark of bytes ever used in primary slab
_g_arena_prim_used:  .quad 0
_g_arena_ovf_base:   .quad 0
_g_arena_ovf_used:   .quad 0
_g_arena_ovf_cap:    .quad 0
_g_arena_ovf_dirty:  .quad 0
_g_arena_ovf_list:   .quad 0
_g_arena_ovf_pool:   .quad 0
_g_arena_ovf_pool_n: .quad 0
.p2align 3
_g_scope_pool_head:  .quad 0
_g_scope_pool_cnt:   .long 0
_g_scope_pool_lock:  .long 0
.p2align 4
_g_empty_buf_zero:  .quad 0, 0
_g_empty_buf:       .quad _g_empty_buf_zero, 0, 0, 0
_g_empty_str:       .quad 0, 0
_g_empty_range:     .quad 0, 0, 1, 0

.p2align 4
_g_worker_threads:  .space (RUSH_MAX_WORKERS * 8)
_g_global_mu:       .space 64
_g_wake_cv:         .space 64

.section __TEXT,__text,regular,pure_instructions
.p2align 2

// Helper macro equivalent note: keep x18 untouched, sp 16-byte aligned.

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

// ---------------- Lock-Free Bounded MPMC Channel (Vyukov LSE) ----------------

// RushChannel *_rush_chan_create(size_t x0_cap)
.globl _rush_chan_create
_rush_chan_create:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    cmp x0, #2
    b.hs .Lcc_pow2_init
    mov x0, #2
.Lcc_pow2_init:
    mov x19, #2
.Lcc_pow2:
    cmp x19, x0
    b.hs .Lcc_pow2_ok
    cmp x19, #65536
    b.hs .Lcc_pow2_ok
    lsl x19, x19, #1
    b .Lcc_pow2
.Lcc_pow2_ok:
    mov x0, #128
    mov x1, #CH_SIZE
    bl _aligned_alloc
    mov x20, x0
    mov x1, #0
    mov x2, #CH_SIZE
    bl _memset

    str x19, [x20, #CH_CAP_OFF]
    str x19, [x20, #CH_LIMIT_OFF]
    sub x9, x19, #1
    str x9, [x20, #CH_MASK_OFF]
    // Short queues depend on prompt handoff to the opposite side.
    // Larger rings allow a longer run of operations between retries.
    cmp x19, #64
    mov w9, #64
    mov w10, #1
    csel w9, w9, w10, hs
    mov w11, #2048
    mov w10, #64
    csel w11, w11, w10, hs
    str w9, [x20, #CH_PAUSE_OFF]
    str w11, [x20, #CH_YIELD_OFF]

    lsl x9, x19, #4             // cap * CH_SLOT_SIZE
    add x9, x9, #63
    and x9, x9, #-64
    mov x0, #64
    mov x1, x9
    bl _aligned_alloc
    str x0, [x20, #CH_SLOTS_OFF]

    // Initialize slot[i].seq = i
    mov x9, #0
.Lcc_init_slots:
    cmp x9, x19
    b.hs .Lcc_done
    add x10, x0, x9, lsl #4
    str x9, [x10, #CH_SLOT_SEQ_OFF]
    str xzr, [x10, #CH_SLOT_VAL_OFF]
    add x9, x9, #1
    b .Lcc_init_slots
.Lcc_done:
    dmb ish
    mov x0, x20
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Space out retries after lost races. The slot sequence is the acquire/release
// handoff for val. The position CAS only reserves a ticket. Save arguments
// on the stack only when a prolonged wait requires calling the scheduler.
.macro channel_pause
    mov w4, w3
1:
    isb
    subs w4, w4, #1
    b.ne 1b
    cmp w3, #2048
    b.hs 2f
    lsl w3, w3, #1
2:
.endm

// int64_t _rush_chan_send(RushChannel *x0, int64_t x1_val) -> 0=ok, -1=closed
.globl _rush_chan_send
_rush_chan_send:
    ldr w3, [x0, #CH_PAUSE_OFF]
    mov w2, #0                  // waiting rounds
    add x9, x0, #CH_CLOSED_OFF
    ldp x11, x12, [x0, #CH_MASK_OFF]
.Lcs_loop:
    ldar w10, [x9]
    cbnz w10, .Lcs_closed
    ldr x10, [x0, #CH_ENQ_OFF]
    add x15, x0, #CH_LIMIT_OFF
    ldar x15, [x15]
    cmp x15, x11
    b.hi 1f                     // limit == cap: ring slot seq enforces capacity without touching CH_DEQ_OFF
    add x16, x0, #CH_DEQ_OFF
    ldar x16, [x16]
    subs x16, x10, x16
    b.mi 1f
    cmp x16, x15
    b.ge .Lcs_full
1:
    and x13, x10, x11
    add x13, x12, x13, lsl #4
    ldar x14, [x13]
    cmp x14, x10
    b.lt .Lcs_full
    b.gt .Lcs_contend
    mov x16, x10
    add x17, x10, #1
    casal x16, x17, [x0]
    cmp x16, x10
    b.ne .Lcs_contend
    str x1, [x13, #CH_SLOT_VAL_OFF]
    stlr x17, [x13]
    mov x0, #0
    ret
.Lcs_full:
    ldr w5, [x0, #CH_YIELD_OFF]
    cmp w3, w5
    b.lo .Lcs_contend
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x0, x1, [sp, #16]
    mov w0, w2
    bl _rush_idle_wait
    mov w2, w0
    ldp x0, x1, [sp, #16]
    ldp x29, x30, [sp], #32
    add x9, x0, #CH_CLOSED_OFF
    ldp x11, x12, [x0, #CH_MASK_OFF]
    ldr w3, [x0, #CH_YIELD_OFF]
    b .Lcs_loop
.Lcs_contend:
    channel_pause
    b .Lcs_loop
.Lcs_closed:
    mov x0, #-1
    ret

// x9 = dequeue cursor address, x11 = mask, x12 = slot base.
// Arguments: optional output pointer, empty label, contention label.
// After winning CAS, always release the slot before leaving this macro.
.macro channel_try_dequeue
    ldr x10, [x9]
    and x13, x10, x11
    add x13, x12, x13, lsl #4
    ldar x14, [x13]
    add x15, x10, #1
    cmp x14, x15
    b.lt $1
    b.gt $2
    mov x17, x10
    casal x17, x15, [x9]
    cmp x17, x10
    b.ne $2
    ldr x14, [x13, #CH_SLOT_VAL_OFF]
    cbz $0, 1f
    str x14, [$0]
1:
    add x15, x15, x11           // pos + 1 + mask == pos + capacity
    stlr x15, [x13]
.endm

// int64_t _rush_chan_recv(RushChannel *x0, int64_t *x1_out, int64_t x2_block) -> 1=ok, 0=closed/empty
.globl _rush_chan_recv
_rush_chan_recv:
    ldr w3, [x0, #CH_PAUSE_OFF]
    add x9, x0, #CH_DEQ_OFF
    ldp x11, x12, [x0, #CH_MASK_OFF]
.Lcr_loop:
    channel_try_dequeue x1, .Lcr_empty, .Lcr_contend
    mov x0, #1
    ret
.Lcr_empty:
    add x14, x0, #CH_CLOSED_OFF
    ldar w14, [x14]
    cbz w14, .Lcr_not_closed
    ldar x14, [x0]
    cmp x14, x10
    b.ls .Lcr_none
    b .Lcr_contend
.Lcr_not_closed:
    cbz x2, .Lcr_none
    ldr w5, [x0, #CH_YIELD_OFF]
    cmp w3, w5
    b.lo .Lcr_contend
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x0, x1, [sp, #16]
    mov w0, w2                  // a blocking call starts with 1 here
    bl _rush_idle_wait
    mov w2, w0                  // never zero, so it still means "block"
    ldp x0, x1, [sp, #16]
    ldp x29, x30, [sp], #32
    add x9, x0, #CH_DEQ_OFF
    ldp x11, x12, [x0, #CH_MASK_OFF]
    ldr w3, [x0, #CH_YIELD_OFF]
    b .Lcr_loop
.Lcr_contend:
    channel_pause
    b .Lcr_loop
.Lcr_none:
    mov x0, #0
    ret

// void _rush_chan_close(RushChannel *x0)
.globl _rush_chan_close
_rush_chan_close:
    add x9, x0, #CH_CLOSED_OFF
    mov w10, #1
    stlr w10, [x9]
    ret

.globl _rush_chan_cap
_rush_chan_cap:
    cbz x0, 1f
    ldr x0, [x0, #CH_CAP_OFF]
    ret
1:
    mov x0, #-1
    ret

.globl _rush_chan_len
_rush_chan_len:
    cbz x0, 1f
    ldar x9, [x0]
    add x10, x0, #CH_DEQ_OFF
    ldar x10, [x10]
    subs x0, x9, x10
    csel x0, x0, xzr, gt
    ret
1:
    mov x0, #-1
    ret

.globl _rush_chan_limit
_rush_chan_limit:
    cbz x0, 1f
    add x9, x0, #CH_LIMIT_OFF
    ldar x0, [x9]
    ret
1:
    mov x0, #-1
    ret

.globl _rush_chan_set_limit
_rush_chan_set_limit:
    cbz x0, 1f
    cmp x1, #1
    b.lt 1f
    ldr x9, [x0, #CH_CAP_OFF]
    cmp x1, x9
    b.gt 1f
    add x9, x0, #CH_LIMIT_OFF
    stlr x1, [x9]
    mov x0, #1
    ret
1:
    mov x0, #0
    ret

// uint64_t _rush_clock_ns(void) -> monotonic nanoseconds
.globl _rush_clock_ns
_rush_clock_ns:
    mov w0, #6
    b _clock_gettime_nsec_np

// int64_t _rush_ct_is_cancelled(CancelToken *x0) -> 1=cancelled/over-budget/expired, 0=ok
.globl _rush_ct_is_cancelled
_rush_ct_is_cancelled:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    str x21, [sp, #32]
    mov x19, x0
    mov x20, #32
    mov x21, #0                 // cached monotonic clock_ns (0 = not fetched yet)
.Lct_hop:
    cbz x19, .Lct_no
    ldar x10, [x19]
    cbnz x10, .Lct_yes
    ldp x10, x11, [x19, #8]
    cmp x10, #0
    b.le 1f
    cmp x11, x10
    b.gt .Lct_yes
1:
    ldr x10, [x19, #40]
    cmp x10, #0
    b.le 2f
    cbnz x21, 4f
    mov w0, #6
    bl _clock_gettime_nsec_np
    mov x21, x0
    ldr x10, [x19, #40]
4:
    cmp x21, x10
    b.lt 2f
    mov x10, #1
    stlr x10, [x19]
    b .Lct_yes
2:
    ldr x12, [x19, #32]
    cbz x12, .Lct_no
    ldr x19, [x19, #24]
    subs x20, x20, #1
    b.ne .Lct_hop
.Lct_yes:
    mov x0, #1
    b 3f
.Lct_no:
    mov x0, #0
3:
    ldr x21, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// int64_t _rush_chan_send_ct(RushChannel *x0, int64_t x1_val, CancelToken *x2_ct) -> 0=ok, -1=closed, -2=cancelled
.globl _rush_chan_send_ct
_rush_chan_send_ct:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    str wzr, [sp, #48]          // waiting rounds
    mov x19, x0
    mov x20, x1
    mov x21, x2
    ldr w22, [x19, #CH_PAUSE_OFF]
.Lcs_ct_loop:
    mov x0, x21
    bl _rush_ct_is_cancelled
    cbnz x0, .Lcs_ct_cancelled
    add x9, x19, #CH_CLOSED_OFF
    ldar w10, [x9]
    cbnz w10, .Lcs_ct_closed
    ldp x11, x12, [x19, #CH_MASK_OFF]
    ldr x10, [x19, #CH_ENQ_OFF]
    add x15, x19, #CH_LIMIT_OFF
    ldar x15, [x15]
    cmp x15, x11
    b.hi .Lcs_ct_slot           // limit == cap: ring slot seq enforces capacity without touching CH_DEQ_OFF
    add x16, x19, #CH_DEQ_OFF
    ldar x16, [x16]
    subs x16, x10, x16
    b.mi .Lcs_ct_slot
    cmp x16, x15
    b.ge .Lcs_ct_full
.Lcs_ct_slot:
    and x13, x10, x11
    add x13, x12, x13, lsl #4
    ldar x14, [x13]
    cmp x14, x10
    b.lt .Lcs_ct_full
    b.gt .Lcs_ct_contend
    mov x16, x10
    add x17, x10, #1
    casal x16, x17, [x19]
    cmp x16, x10
    b.ne .Lcs_ct_contend
    str x20, [x13, #CH_SLOT_VAL_OFF]
    stlr x17, [x13]
    mov x0, #0
    b .Lcs_ct_ret
.Lcs_ct_full:
    ldr w5, [x19, #CH_YIELD_OFF]
    cmp w22, w5
    b.lo .Lcs_ct_contend
    ldr w0, [sp, #48]
    bl _rush_idle_wait
    str w0, [sp, #48]
    b .Lcs_ct_loop
.Lcs_ct_contend:
    mov w3, w22
    channel_pause
    mov w22, w3
    b .Lcs_ct_loop
.Lcs_ct_closed:
    mov x0, #-1
    b .Lcs_ct_ret
.Lcs_ct_cancelled:
    mov x0, #-2
.Lcs_ct_ret:
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// int64_t _rush_chan_recv_ct(RushChannel *x0, int64_t *x1_out, CancelToken *x2_ct) -> 1=ok, 0=closed/empty, -2=cancelled
.globl _rush_chan_recv_ct
_rush_chan_recv_ct:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    str wzr, [sp, #48]          // waiting rounds
    mov x19, x0
    mov x20, x1
    mov x21, x2
    ldr w22, [x19, #CH_PAUSE_OFF]
.Lcr_ct_loop:
    mov x0, x21
    bl _rush_ct_is_cancelled
    cbnz x0, .Lcr_ct_cancelled
    add x9, x19, #CH_DEQ_OFF
    ldp x11, x12, [x19, #CH_MASK_OFF]
    channel_try_dequeue x20, .Lcr_ct_empty, .Lcr_ct_contend
    mov x0, #1
    b .Lcr_ct_ret
.Lcr_ct_empty:
    add x14, x19, #CH_CLOSED_OFF
    ldar w14, [x14]
    cbz w14, .Lcr_ct_not_closed
    ldar x14, [x19]
    cmp x14, x10
    b.ls .Lcr_ct_none
    b .Lcr_ct_contend
.Lcr_ct_not_closed:
    ldr w5, [x19, #CH_YIELD_OFF]
    cmp w22, w5
    b.lo .Lcr_ct_contend
    ldr w0, [sp, #48]
    bl _rush_idle_wait
    str w0, [sp, #48]
    b .Lcr_ct_loop
.Lcr_ct_contend:
    mov w3, w22
    channel_pause
    mov w22, w3
    b .Lcr_ct_loop
.Lcr_ct_none:
    mov x0, #0
    b .Lcr_ct_ret
.Lcr_ct_cancelled:
    mov x0, #-2
.Lcr_ct_ret:
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// void _rush_chan_free(RushChannel *x0)
.globl _rush_chan_free
_rush_chan_free:
    cbz x0, .Lcf_ret
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x0
    ldr x0, [x19, #CH_SLOTS_OFF]
    bl _free
    mov x0, x19
    bl _free
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
.Lcf_ret:
    ret

// ---------------- Multi-Core Parallel Range Dispatcher ----------------

// ParJob layout (64 bytes): [0]=chunk_fn, [8]=env_ptr, [16]=c_start, [24]=c_end, [32]=result, [40]=group, [48]=&done, [56]=claimed
.Lpar_range_worker:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x20, x0                 // job ptr
    ldr x19, [x20, #40]         // x19 = group (live in chunk_fn!)
    add x9, x20, #56
    mov w10, #1
    swpal w10, w11, [x9]
    cbnz w11, .Lprw_done_only
    ldr x9, [x20, #0]           // chunk_fn
    ldr x0, [x20, #8]           // env_ptr
    ldr x1, [x20, #16]          // c_start
    ldr x2, [x20, #24]          // c_end
    blr x9
    str x0, [x20, #32]          // store partial result
.Lprw_done_only:
    mov x0, x19
    bl _rush_group_end
    ldr x9, [x20, #48]
    mov w10, #1
    ldaddal w10, w11, [x9]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// int64_t _rush_par_range_exec(group x0, chunk_fn x1, env x2, start x3, end x4, kind x5)
.globl _rush_par_range_exec
_rush_par_range_exec:
    mov x6, #0
    mov x7, #0
// int64_t _rush_par_range_exec_cfg(group x0, chunk_fn x1, env x2, start x3, end x4, kind x5, threads x6, chunk x7)
.globl _rush_par_range_exec_cfg
_rush_par_range_exec_cfg:
    subs x9, x4, x3
    b.gt .Lpre_nonempty
    mov x0, #0
    ret
.Lpre_nonempty:
    stp x29, x30, [sp, #-96]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    stp x25, x26, [sp, #64]
    stp x27, x28, [sp, #80]
    mov x19, x0                 // group
    mov x20, x1                 // chunk_fn
    mov x21, x2                 // env_ptr
    mov x22, x3                 // start
    mov x23, x4                 // end
    mov x24, x5                 // kind
    mov x25, x9                 // total = end - start
    mov x27, x6                 // req_threads
    mov x28, x7                 // req_chunk

    cmp x27, #1
    b.eq .Lpre_inline
    cmp x28, #0
    b.gt 1f
    cmp x25, #256
    b.lo .Lpre_inline
1:
    bl .Ldetect_workers
    cmp x27, #0
    b.le 2f
    cmp x0, x27
    csel x0, x0, x27, ls        // nw = min(detected, req_threads)
2:
    cmp w0, #1
    b.ls .Lpre_inline
    b .Lpre_parallel

.Lpre_inline:
    mov x0, x21
    mov x1, x22
    mov x2, x23
    blr x20
    cmp x24, #PAR_KIND_FOR
    b.ne .Lpre_ret
    mov x0, #0
    b .Lpre_ret

.Lpre_parallel:
    lsl w26, w0, #2             // max_chunks = nw * 4 (dynamic load balancing across P/E cores)
    cmp x26, #64
    b.ls 3f
    mov x26, #64
3:
    cmp x28, #0
    b.le .Lpre_cap_total
    sub x9, x25, #1
    udiv x9, x9, x28
    add x9, x9, #1
    cmp x9, #1
    b.ls .Lpre_inline
    cmp x9, x26
    csel x26, x9, x26, ls       // n_chunks = min(ceil(total/req_chunk), max_chunks)
.Lpre_cap_total:
    cmp x26, x25
    b.ls .Lpre_alloc_jobs
    mov x26, x25
    cmp x26, #1
    b.ls .Lpre_inline

.Lpre_alloc_jobs:
    // Reserve 4096 bytes for 64 jobs + 16 bytes for _Atomic uint32_t done on stack
    sub sp, sp, #1, lsl #12
    sub sp, sp, #16
    str wzr, [sp, #4096]        // done = 0
    add x9, sp, #4096           // &done

    udiv x10, x25, x26          // base_sz = total / n_chunks
    msub x11, x10, x26, x25     // rem = total % n_chunks
    mov x12, x22                // cur = start
    mov x13, #0                 // c = 0
    mov x14, sp                 // job ptr
.Lpre_fill:
    cmp x13, x26
    b.hs .Lpre_wait
    add x15, x10, #0
    cmp x13, x11
    b.hs .Lpre_no_rem
    add x15, x15, #1
.Lpre_no_rem:
    add x16, x12, x15           // c_end
    stp x20, x21, [x14, #0]     // chunk_fn, env_ptr
    stp x12, x16, [x14, #16]    // c_start, c_end
    str xzr, [x14, #32]
    str x19, [x14, #40]         // group
    stp x9, xzr, [x14, #48]     // [48]=&done, [56]=claimed=0
    mov x12, x16
    add x14, x14, #64
    add x13, x13, #1
    b .Lpre_fill

.Lpre_wait:
    // Submit remote chunks 1..n_chunks-1; execute chunk 0 inline to avoid pool-steal stack inversion
    mov x20, #1                 // submit idx
    mov x21, sp                 // jobs base
.Lpre_sub_loop:
    cmp x20, x26
    b.hs .Lpre_run_inline0
    mov x0, x19
    bl _rush_group_begin
    adrp x0, .Lpar_range_worker@PAGE
    add x0, x0, .Lpar_range_worker@PAGEOFF
    add x1, x21, x20, lsl #6
    bl _rush_pool_submit
    add x20, x20, #1
    b .Lpre_sub_loop

.Lpre_run_inline0:
    ldr x9, [x21, #0]
    ldr x0, [x21, #8]
    ldr x1, [x21, #16]
    ldr x2, [x21, #24]
    blr x9
    str x0, [x21, #32]

    // Tail-steal unclaimed remote chunks while workers execute from the front.
    // Submitted workers still own _rush_group_end and the done increment.
    sub x23, x26, #1            // help_idx = n_chunks - 1
.Lpre_help_scan:
    cbz x23, .Lpre_help_wait_init
    add x25, x21, x23, lsl #6
    sub x23, x23, #1
    add x9, x25, #56
    mov w10, #1
    swpal w10, w11, [x9]
    cbnz w11, .Lpre_help_scan
    ldr x9, [x25, #0]
    ldr x0, [x25, #8]
    ldr x1, [x25, #16]
    ldr x2, [x25, #24]
    blr x9
    str x0, [x25, #32]
    b .Lpre_help_scan

.Lpre_help_wait_init:
    sub x22, x26, #1            // remote chunks count = n_chunks - 1
    mov w20, #0                 // spin counter
.Lpre_help_wait:
    add x9, sp, #4096
    ldar w10, [x9]
    cmp w10, w22
    b.hs .Lpre_reduce
    yield
    add w20, w20, #1
    tst w20, #63
    b.ne .Lpre_help_wait
    bl _sched_yield
    b .Lpre_help_wait

.Lpre_reduce:
    cmp x24, #PAR_KIND_FOR
    b.eq .Lpre_zero
    cmp x24, #PAR_KIND_SUM_F64
    b.eq .Lpre_red_f64

    mov x0, #0
    mov x9, #0
    mov x10, sp
.Lpre_ri_loop:
    cmp x9, x26
    b.hs .Lpre_free_jobs
    ldr x11, [x10, #32]
    add x0, x0, x11
    add x10, x10, #64
    add x9, x9, #1
    b .Lpre_ri_loop

.Lpre_red_f64:
    movi d0, #0
    mov x9, #0
    mov x10, sp
.Lpre_rf_loop:
    cmp x9, x26
    b.hs .Lpre_rf_done
    ldr d1, [x10, #32]
    fadd d0, d0, d1
    add x10, x10, #64
    add x9, x9, #1
    b .Lpre_rf_loop
.Lpre_rf_done:
    fmov x0, d0
    b .Lpre_free_jobs

.Lpre_zero:
    mov x0, #0
.Lpre_free_jobs:
    add sp, sp, #16
    add sp, sp, #1, lsl #12
.Lpre_ret:
    ldp x27, x28, [sp, #80]
    ldp x25, x26, [sp, #64]
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #96
    ret

// void _rush_par_try_exec(x0_group, x1_chunk_fn, x2_env, x3_start, x4_end, x5_chunk)
.globl _rush_par_try_exec
_rush_par_try_exec:
    subs x9, x4, x3
    b.le .Lpte_ret
    cbz x0, .Lpte_inline
    adrp x9, _g_pool_state@PAGE
    ldr x9, [x9, _g_pool_state@PAGEOFF]
    cmp x9, #2
    b.ne .Lpte_inline
    adrp x9, _g_num_workers@PAGE
    ldr w9, [x9, _g_num_workers@PAGEOFF]
    cmp w9, #1
    b.ls .Lpte_inline
    mov x7, x5
    mov x6, #0
    mov x5, #PAR_KIND_FOR
    b _rush_par_range_exec_cfg
.Lpte_inline:
    mov x9, x1
    mov x0, x2
    mov x1, x3
    mov x2, x4
    br x9
.Lpte_ret:
    ret

// Trampoline for par_chunks_mut: int64_t tramp(void *x0_env, int64_t x1_cstart, int64_t x2_cend)
// tramp_env layout (32B): [0]=buf, [8]=chunk_size, [16]=user_env, [24]=user_fn
.Lpar_chunks_trampoline:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    stp x25, x26, [sp, #64]

    mov x19, x1                 // c_start
    mov x20, x2                 // c_end
    ldr x9, [x0, #0]            // orig RushBuf*
    ldr x21, [x0, #8]           // chunk_size
    ldr x22, [x0, #16]          // user_env
    ldr x23, [x0, #24]          // user_fn
    ldr x24, [x9, #BUF_DATA_OFF]
    ldr x25, [x9, #BUF_LEN_OFF]
    ldr x26, [x9, #BUF_ES_OFF]

    sub sp, sp, #32             // RushBuf sub on stack (24B)
1:
    cmp x19, x20
    b.hs 2f
    mul x9, x19, x21            // elem_off = k * chunk_size
    sub x10, x25, x9            // rem = orig_len - elem_off
    cmp x10, x21
    csel x10, x10, x21, ls      // sub_len = min(rem, chunk_size)
    mul x11, x9, x26
    add x11, x24, x11           // sub_data = orig_data + elem_off * elem_size
    stp x11, x10, [sp, #0]
    str x26, [sp, #16]
    mov x0, x22
    mov x1, sp
    blr x23
    add x19, x19, #1
    b 1b
2:
    add sp, sp, #32
    mov x0, #0
    ldp x25, x26, [sp, #64]
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #80
    ret

// int64_t _rush_par_chunks_mut(RushTaskGroup *x0_group, void *x1_fn, void *x2_env, RushBuf *x3_buf, int64_t x4_chunk_size)
.globl _rush_par_chunks_mut
_rush_par_chunks_mut:
    cbz x3, .Lpcm_zero
    cmp x4, #0
    b.le .Lpcm_zero
    ldr x9, [x3, #BUF_LEN_OFF]
    cmp x9, #0
    b.le .Lpcm_zero
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    sub sp, sp, #32             // tramp_env[32]
    stp x3, x4, [sp, #0]        // [0]=buf, [8]=chunk_size
    stp x2, x1, [sp, #16]       // [16]=user_env, [24]=user_fn

    sub x9, x9, #1
    sdiv x9, x9, x4
    add x4, x9, #1              // nchunks = ceil(len / chunk_size)
    adrp x1, .Lpar_chunks_trampoline@PAGE
    add x1, x1, .Lpar_chunks_trampoline@PAGEOFF
    mov x2, sp
    mov x3, #0
    mov x5, #PAR_KIND_FOR
    bl _rush_par_range_exec
    add sp, sp, #32
    mov x0, #0
    ldp x29, x30, [sp], #48
    ret
.Lpcm_zero:
    mov x0, #0
    ret

// ---------------- RushMutex: [0..63]=pthread_mutex_t, [64]=uint64_t val ----------------

// void *_rush_mutex_alloc(uint64_t x0_val)
.globl _rush_mutex_alloc
_rush_mutex_alloc:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0                 // initial val
    mov x0, #80
    bl _malloc
    mov x20, x0
    cbz x20, 1f
    str x19, [x20, #64]
    mov x0, x20
    mov x1, #0
    bl _pthread_mutex_init
1:
    mov x0, x20
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// uint64_t _rush_mutex_lock(void *x0_mutex)
.globl _rush_mutex_lock
_rush_mutex_lock:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x0
    bl _pthread_mutex_lock
    ldr x0, [x19, #64]
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// void _rush_mutex_unlock(void *x0_mutex, uint64_t x1_val)
.globl _rush_mutex_unlock
_rush_mutex_unlock:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x1, [x0, #64]
    bl _pthread_mutex_unlock
    ldp x29, x30, [sp], #32
    ret

.section __TEXT,__const
.Lstr_rush_threads:
    .asciz "RUSH_THREADS"

.section __TEXT,__text,regular,pure_instructions
.p2align 2

.globl _rush_asm_exec_lock
_rush_asm_exec_lock:
    adrp x0, _g_exec_lock@PAGE
    add x0, x0, _g_exec_lock@PAGEOFF
    b _os_unfair_lock_lock

.globl _rush_asm_exec_unlock
_rush_asm_exec_unlock:
    adrp x0, _g_exec_lock@PAGE
    add x0, x0, _g_exec_lock@PAGEOFF
    b _os_unfair_lock_unlock

// Zero [x0, x0 + min(end, dirty) - start) in 64B + 16B steps; preserves x0.
// Clobbers x15, x16. Caller guarantees start, end, dirty are 16B-aligned.
.macro ARENA_ZERO_PREFIX start, end, dirty
    cmp \start, \dirty
    b.hs .Lazp_done_\@
    cmp \end, \dirty
    csel x15, \end, \dirty, lo
    sub x15, x15, \start
    mov x16, x0
.Lazp_loop_\@:
    cmp x15, #64
    b.lo .Lazp_tail_\@
    stp xzr, xzr, [x16]
    stp xzr, xzr, [x16, #16]
    stp xzr, xzr, [x16, #32]
    stp xzr, xzr, [x16, #48]
    add x16, x16, #64
    sub x15, x15, #64
    b .Lazp_loop_\@
.Lazp_tail_\@:
    cbz x15, .Lazp_done_\@
    stp xzr, xzr, [x16], #16
    sub x15, x15, #16
    b .Lazp_tail_\@
.Lazp_done_\@:
.endm

// void *_rush_asm_arena_alloc(size_t x0_bytes)
// Lock-free bump-pointer fast path in reusable 32 MiB primary slab, falling back
// to 32 MiB overflow slabs / large blocks freed on _rush_asm_arena_reset.
// Include the list header within the slab to stay in the same allocation class.
.globl _rush_asm_arena_alloc
_rush_asm_arena_alloc:
    movz x9, #0x4000, lsl #16   // 1 GiB sanity cap
    cmp x0, x9
    b.hi .Laa_oob
    cbnz x0, 1f
    mov x0, #16
    b 2f
1:
    add x0, x0, #15
    and x0, x0, #-16
2:
    movz x12, #0x4, lsl #16     // 256 KiB inline slab cutoff
    cmp x0, x12
    b.hi .Laa_slow
    adrp x10, _g_arena_prim_used@PAGE
    add x10, x10, _g_arena_prim_used@PAGEOFF
    ldr x11, [x10]
    mov x12, #ARENA_SLAB_BYTES
.Laa_prim_cas:
    add x13, x11, x0
    cmp x13, x12
    b.hi .Laa_slow
    mov x14, x11
    casal x14, x13, [x10]
    cmp x14, x11
    b.eq .Laa_prim_ok
    mov x11, x14
    b .Laa_prim_cas
.Laa_prim_ok:
    adrp x9, _g_arena_primary@PAGE
    add x9, x9, _g_arena_primary@PAGEOFF
    add x0, x9, x11
    adrp x14, _g_arena_prim_dirty@PAGE
    ldr x14, [x14, _g_arena_prim_dirty@PAGEOFF]
    ARENA_ZERO_PREFIX x11, x13, x14
    ret
.Laa_oob:
    mov x0, #0
    ret

.Laa_slow:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    mov x19, x0                 // aligned size

    adrp x0, _g_arena_lock@PAGE
    add x0, x0, _g_arena_lock@PAGEOFF
    bl _os_unfair_lock_lock

    movz x12, #0x4, lsl #16
    cmp x19, x12
    b.hi .Laa_large

    // Try current overflow slab
    adrp x20, _g_arena_ovf_base@PAGE
    add x20, x20, _g_arena_ovf_base@PAGEOFF
    ldr x9, [x20]
    cbz x9, .Laa_new_ovf
    adrp x21, _g_arena_ovf_used@PAGE
    add x21, x21, _g_arena_ovf_used@PAGEOFF
    ldr x10, [x21]
    adrp x22, _g_arena_ovf_cap@PAGE
    add x22, x22, _g_arena_ovf_cap@PAGEOFF
    ldr x11, [x22]
    add x12, x10, x19
    cmp x12, x11
    b.hi .Laa_new_ovf
    str x12, [x21]
    add x0, x9, x10
    ldr x14, [x20, #24]         // _g_arena_ovf_dirty
    ARENA_ZERO_PREFIX x10, x12, x14
    mov x20, x0
    b .Laa_unlock_ret

.Laa_new_ovf:
    // Flush dirty high-water mark of outgoing active overflow slab (if any).
    cbz x9, 1f
    sub x10, x9, #16
    ldr x11, [x20, #8]          // used
    ldr x12, [x10, #8]          // slab.dirty
    cmp x11, x12
    csel x12, x11, x12, hi
    str x12, [x10, #8]
1:
    // Reuse a cached 32 MiB overflow slab if available, else calloc a fresh one.
    adrp x21, _g_arena_ovf_pool@PAGE
    add x21, x21, _g_arena_ovf_pool@PAGEOFF
    ldr x0, [x21]
    cbz x0, 2f
    ldr x10, [x0]
    str x10, [x21]
    adrp x22, _g_arena_ovf_pool_n@PAGE
    add x22, x22, _g_arena_ovf_pool_n@PAGEOFF
    ldr x10, [x22]
    sub x10, x10, #1
    str x10, [x22]
    ldr x14, [x0, #8]           // cached slab.dirty
    b 3f
2:
    mov x0, #1
    mov x1, #ARENA_SLAB_BYTES
    bl _calloc
    cbz x0, .Laa_fail_unlock
    str xzr, [x0, #8]           // fresh slab.dirty = 0
    mov x14, #0
3:
    adrp x9, _g_arena_ovf_list@PAGE
    add x9, x9, _g_arena_ovf_list@PAGEOFF
    ldr x10, [x9]
    str x10, [x0]
    str x0, [x9]
    add x0, x0, #16             // usable base
    mov x11, #ARENA_SLAB_BYTES
    sub x11, x11, #16
    stp x0, x19, [x20]          // base, used
    stp x11, x14, [x20, #16]    // cap, dirty
    mov x10, #0
    ARENA_ZERO_PREFIX x10, x19, x14
    mov x20, x0
    b .Laa_unlock_ret

.Laa_large:
    mov x0, #1
    add x1, x19, #16
    bl _calloc
    cbz x0, .Laa_fail_unlock
    adrp x9, _g_arena_head@PAGE
    add x9, x9, _g_arena_head@PAGEOFF
    ldr x10, [x9]
    str x10, [x0]
    str x0, [x9]
    add x20, x0, #16
    b .Laa_unlock_ret

.Laa_fail_unlock:
    mov x20, #0
.Laa_unlock_ret:
    adrp x0, _g_arena_lock@PAGE
    add x0, x0, _g_arena_lock@PAGEOFF
    bl _os_unfair_lock_unlock
    mov x0, x20
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// void *.Ltlab_alloc(size_t x0_bytes): _rush_asm_arena_alloc for a thread of
// an execution with a task group. No atomics on the way: the chunk is this
// thread's alone, cut from the shared arena, so its bytes start at zero too.
.Ltlab_alloc:
    sub x9, x0, #1
    cmp x9, #TLAB_MAX_REQUEST
    b.hs _rush_asm_arena_alloc  // zero or large
    add x0, x0, #15
    and x0, x0, #-16
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0
    adrp x9, _g_tlab_key1@PAGE
    ldr x0, [x9, _g_tlab_key1@PAGEOFF]
    cbz x0, .Ltlab_first
    sub x0, x0, #1
    bl _pthread_getspecific
    mov x20, x0
    cbz x0, .Ltlab_first
.Ltlab_bump:
    ldp x10, x11, [x20, #TLAB_CUR]
    ldr x12, [x20, #TLAB_EPOCH]
    adrp x9, _g_arena_epoch@PAGE
    ldr x9, [x9, _g_arena_epoch@PAGEOFF]
    cmp x12, x9
    b.ne .Ltlab_stale
    add x13, x10, x19
    cmp x13, x11
    b.hi .Ltlab_refill
    str x13, [x20, #TLAB_CUR]
    mov x0, x10
.Ltlab_ret:
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
.Ltlab_stale:
    mov x10, #TLAB_FIRST_CHUNK
    stp x9, x10, [x20, #TLAB_EPOCH]
.Ltlab_refill:
    ldr x0, [x20, #TLAB_NEXT]
    lsl x9, x0, #1
    mov x10, #TLAB_LAST_CHUNK
    cmp x9, x10
    csel x9, x9, x10, ls
    str x9, [x20, #TLAB_NEXT]
    stp xzr, x0, [x20, #TLAB_CUR] // the end slot keeps the size over the call
    bl _rush_asm_arena_alloc
    ldr x10, [x20, #TLAB_END]
    cbz x0, .Ltlab_empty
    add x11, x0, x10
    add x12, x0, x19
    stp x12, x11, [x20, #TLAB_CUR]
    b .Ltlab_ret
.Ltlab_empty:
    str xzr, [x20, #TLAB_END]   // out of memory: nothing to bump
    b .Ltlab_ret
// This thread has no record yet, or the process has no key yet. Without
// either the shared arena serves the request.
.Ltlab_first:
    bl .Ltlab_thread_init
    mov x20, x0
    cbnz x0, .Ltlab_bump
    mov x0, x19
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    b _rush_asm_arena_alloc

// -> x0 = this thread's zeroed record, or 0
.Ltlab_thread_init:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    adrp x0, _g_arena_lock@PAGE
    add x0, x0, _g_arena_lock@PAGEOFF
    bl _os_unfair_lock_lock
    adrp x9, _g_tlab_key1@PAGE
    ldr x19, [x9, _g_tlab_key1@PAGEOFF]
    cbnz x19, 1f
    add x0, sp, #24             // pthread_key_t
    adrp x1, _free@GOTPAGE
    ldr x1, [x1, _free@GOTPAGEOFF] // the record goes with its thread
    bl _pthread_key_create
    cbnz w0, 1f
    ldr x19, [sp, #24]
    add x19, x19, #1
    adrp x9, _g_tlab_key1@PAGE
    add x9, x9, _g_tlab_key1@PAGEOFF
    stlr x19, [x9]
1:
    adrp x0, _g_arena_lock@PAGE
    add x0, x0, _g_arena_lock@PAGEOFF
    bl _os_unfair_lock_unlock
    mov x0, #0
    cbz x19, 3f
    mov x0, #1
    mov x1, #TLAB_SIZE
    bl _calloc
    cbz x0, 3f
    str x0, [sp, #24]
    mov x1, x0
    sub x0, x19, #1
    bl _pthread_setspecific
    mov w9, w0
    ldr x0, [sp, #24]
    cbz w9, 3f
    bl _free                    // the key did not take it
    mov x0, #0
3:
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// void _rush_asm_arena_reset(void)
.globl _rush_asm_arena_reset
_rush_asm_arena_reset:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]

    adrp x0, _g_arena_lock@PAGE
    add x0, x0, _g_arena_lock@PAGEOFF
    bl _os_unfair_lock_lock

    // Track high-water dirty mark; bytes below it are zeroed on next allocation.
    adrp x19, _g_arena_prim_used@PAGE
    add x19, x19, _g_arena_prim_used@PAGEOFF
    ldr x9, [x19]
    cbz x9, .Lar_free_ovf
    adrp x10, _g_arena_prim_dirty@PAGE
    add x10, x10, _g_arena_prim_dirty@PAGEOFF
    ldr x11, [x10]
    cmp x9, x11
    csel x11, x9, x11, hi
    str x11, [x10]
    str xzr, [x19]

.Lar_free_ovf:
    adrp x9, _g_arena_epoch@PAGE
    ldr x10, [x9, _g_arena_epoch@PAGEOFF]
    add x10, x10, #1            // every thread's chunk is gone
    str x10, [x9, _g_arena_epoch@PAGEOFF]
    adrp x9, _g_arena_ovf_base@PAGE
    add x9, x9, _g_arena_ovf_base@PAGEOFF
    ldr x10, [x9]
    cbz x10, 1f
    sub x11, x10, #16
    ldr x12, [x9, #8]           // active used
    ldr x13, [x11, #8]          // slab.dirty
    cmp x12, x13
    csel x13, x12, x13, hi
    str x13, [x11, #8]
1:
    stp xzr, xzr, [x9]          // base, used
    stp xzr, xzr, [x9, #16]     // cap, dirty

    // Cache up to 2 overflow slabs; free any extras.
    adrp x9, _g_arena_ovf_list@PAGE
    add x9, x9, _g_arena_ovf_list@PAGEOFF
    ldr x19, [x9]
    str xzr, [x9]
.Lar_ovf_loop:
    cbz x19, .Lar_ovf_done
    ldr x20, [x19]
    adrp x9, _g_arena_ovf_pool_n@PAGE
    add x9, x9, _g_arena_ovf_pool_n@PAGEOFF
    ldr x10, [x9]
    cmp x10, #2
    b.hs .Lar_ovf_free
    add x10, x10, #1
    str x10, [x9]
    adrp x9, _g_arena_ovf_pool@PAGE
    add x9, x9, _g_arena_ovf_pool@PAGEOFF
    ldr x11, [x9]
    str x11, [x19]
    str x19, [x9]
    mov x19, x20
    b .Lar_ovf_loop
.Lar_ovf_free:
    mov x0, x19
    bl _free
    mov x19, x20
    b .Lar_ovf_loop
.Lar_ovf_done:

    adrp x9, _g_arena_head@PAGE
    add x9, x9, _g_arena_head@PAGEOFF
    ldr x19, [x9]
    str xzr, [x9]
.Lar_loop:
    cbz x19, .Lar_done
    ldr x20, [x19]
    mov x0, x19
    bl _free
    mov x19, x20
    b .Lar_loop
.Lar_done:
    adrp x0, _g_arena_lock@PAGE
    add x0, x0, _g_arena_lock@PAGEOFF
    bl _os_unfair_lock_unlock
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Free cached overflow slabs (called from _rush_pool_shutdown and __mod_term_func).
.globl _rush_arena_ovf_shutdown
_rush_arena_ovf_shutdown:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    adrp x0, _g_arena_lock@PAGE
    add x0, x0, _g_arena_lock@PAGEOFF
    bl _os_unfair_lock_lock
    adrp x9, _g_arena_ovf_pool@PAGE
    add x9, x9, _g_arena_ovf_pool@PAGEOFF
    ldr x19, [x9]
    str xzr, [x9]
    adrp x9, _g_arena_ovf_pool_n@PAGE
    add x9, x9, _g_arena_ovf_pool_n@PAGEOFF
    str xzr, [x9]
1:
    cbz x19, 2f
    ldr x20, [x19]
    mov x0, x19
    bl _free
    mov x19, x20
    b 1b
2:
    adrp x0, _g_arena_lock@PAGE
    add x0, x0, _g_arena_lock@PAGEOFF
    bl _os_unfair_lock_unlock
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// JIT programs use x19 as the task group pointer. Only an execution
// proven synchronous can pass zero. No other group shares the arena
// until this execution releases the lock. Ordinary calls retain CAS.
.globl _rush_jit_buf_alloc
_rush_jit_buf_alloc:
    adrp x9, _g_scoped_region_active@PAGE
    ldr x9, [x9, _g_scoped_region_active@PAGEOFF]
    cbz x9, 1f
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x0, x1, [sp, #16]
    bl .Lscoped_region_current
    mov x2, x0
    ldp x0, x1, [sp, #16]
    ldp x29, x30, [sp], #32
    cbz x2, 1f
    adr x16, .Lregion_alloc
    b .Lba_region
1:
    adr x16, .Ltlab_alloc
    cbnz x19, .Lba_region
    adr x16, .Lreg_dispatch
    b .Lba_region

.globl _rush_jit_struct_alloc
_rush_jit_struct_alloc:
    adrp x9, _g_scoped_region_active@PAGE
    ldr x9, [x9, _g_scoped_region_active@PAGEOFF]
    cbz x9, 1f
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x0, [sp, #16]
    bl .Lscoped_region_current
    mov x2, x0
    ldr x0, [sp, #16]
    ldp x29, x30, [sp], #32
    cbz x2, 1f
    lsl x0, x0, #3
    b .Lregion_alloc
1:
    lsl x0, x0, #3
    cbnz x19, .Ltlab_alloc
    b .Lreg_dispatch

// int64_t *_rush_jit_atomic_alloc(int64_t x0_init)
// Allocates a 16-byte aligned atomic i64 cell initialized to x0_init.
.globl _rush_jit_atomic_alloc
_rush_jit_atomic_alloc:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x0, [sp, #16]
    mov x0, #2
    bl _rush_jit_struct_alloc
    ldr x1, [sp, #16]
    stlr x1, [x0]
    ldp x29, x30, [sp], #32
    ret

// RushAsmBuf *_rush_jit_buf_slice(const RushAsmBuf *x0_src, int64_t x1_start, int64_t x2_end)
.globl _rush_jit_buf_slice
_rush_jit_buf_slice:
    cbz x0, 9f
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    str x24, [sp, #48]
    ldr x20, [x0, #BUF_DATA_OFF]
    ldr x21, [x0, #BUF_LEN_OFF]
    ldr x22, [x0, #BUF_ES_OFF]
    cmp x1, #0
    csel x23, xzr, x1, lt
    cmp x23, x21
    csel x23, x21, x23, gt
    cmp x2, x23
    csel x24, x23, x2, lt
    cmp x24, x21
    csel x24, x21, x24, gt
    sub x24, x24, x23
    madd x20, x23, x22, x20
    mov x0, #4
    bl _rush_jit_struct_alloc
    cbz x0, 8f
    str x20, [x0, #BUF_DATA_OFF]
    str x24, [x0, #BUF_LEN_OFF]
    str x22, [x0, #BUF_ES_OFF]
    b 7f
8:
    adrp x0, _g_empty_buf@PAGE
    add x0, x0, _g_empty_buf@PAGEOFF
7:
    ldr x24, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
9:
    adrp x0, _g_empty_buf@PAGE
    add x0, x0, _g_empty_buf@PAGEOFF
    ret

// Zero-copy byte-range typed view helpers:
// RushAsmBuf *_rush_asm_u8_as_{f32,f64,i64}(const RushAsmBuf *x0_src, i64 x1_byte_off, i64 x2_count)
.globl _rush_asm_u8_as_f32
_rush_asm_u8_as_f32:
    mov x3, #4
    b .Lu8_as_typed

.globl _rush_asm_u8_as_f64
_rush_asm_u8_as_f64:
    mov x3, #8
    b .Lu8_as_typed

.globl _rush_asm_u8_as_i64
_rush_asm_u8_as_i64:
    mov x3, #8

.Lu8_as_typed:
    cbz x0, .Luat_bad
    ldr x9, [x0, #BUF_ES_OFF]
    cmp x9, #1
    b.ne .Luat_bad
    tbnz x1, #63, .Luat_bad
    tbnz x2, #63, .Luat_bad
    mov x9, #1
    lsl x9, x9, #30
    cmp x2, x9
    b.hi .Luat_bad
    ldp x10, x11, [x0, #BUF_DATA_OFF]
    cbz x10, .Luat_bad
    mul x12, x2, x3
    adds x13, x1, x12
    b.vs .Luat_bad
    cmp x13, x11
    b.hi .Luat_bad
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    str x22, [sp, #32]
    add x20, x10, x1
    mov x21, x2
    mov x22, x3
    mov x0, #4
    bl _rush_jit_struct_alloc
    cbz x0, 1f
    str x20, [x0, #BUF_DATA_OFF]
    str x21, [x0, #BUF_LEN_OFF]
    str x22, [x0, #BUF_ES_OFF]
    b 2f
1:
    adrp x0, _g_empty_buf@PAGE
    add x0, x0, _g_empty_buf@PAGEOFF
2:
    ldr x22, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
.Luat_bad:
    adrp x0, _g_empty_buf@PAGE
    add x0, x0, _g_empty_buf@PAGEOFF
    ret

// RushAsmStr *_rush_jit_str_cat(const RushAsmStr *x0_a, const RushAsmStr *x1_b)
.globl _rush_jit_str_cat
_rush_jit_str_cat:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    mov x20, x0
    mov x21, x1
    mov x22, #0
    cbz x20, 1f
    ldr x22, [x20, #STR_LEN_OFF]
1:
    mov x23, #0
    cbz x21, 2f
    ldr x23, [x21, #STR_LEN_OFF]
2:
    cbz x20, 3f
    cbnz x22, 3f
    cbz x21, 3f
    mov x0, x21
    b 9f
3:
    cbz x21, 4f
    cbnz x23, 4f
    cbz x20, 4f
    mov x0, x20
    b 9f
4:
    add x24, x22, x23
    add x0, x24, #16
    lsr x0, x0, #3
    bl _rush_jit_struct_alloc
    cbz x0, 8f
    mov x25, x0
    str x24, [x25, #STR_LEN_OFF]
    cbz x22, 5f
    add x0, x25, #STR_DATA_OFF
    add x1, x20, #STR_DATA_OFF
    mov x2, x22
    bl _memcpy
5:
    cbz x23, 6f
    add x0, x25, #STR_DATA_OFF
    add x0, x0, x22
    add x1, x21, #STR_DATA_OFF
    mov x2, x23
    bl _memcpy
6:
    add x9, x25, x24
    strb wzr, [x9, #STR_DATA_OFF]
    mov x0, x25
    b 9f
8:
    adrp x0, _g_empty_str@PAGE
    add x0, x0, _g_empty_str@PAGEOFF
9:
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// RushAsmRange *_rush_jit_range_new(int64_t x0_start, int64_t x1_end, int64_t x2_step, int64_t x3_flags)
.globl _rush_jit_range_new
_rush_jit_range_new:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov x20, x0
    mov x21, x1
    mov x22, x2
    mov x23, x3
    mov x0, #4
    bl _rush_jit_struct_alloc
    cbz x0, 1f
    stp x20, x21, [x0, #RNG_START_OFF]
    stp x22, x23, [x0, #RNG_STEP_OFF]
    b 2f
1:
    adrp x0, _g_empty_range@PAGE
    add x0, x0, _g_empty_range@PAGEOFF
2:
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// int64_t _rush_jit_range_len(const RushAsmRange *x0_r)
.globl _rush_jit_range_len
_rush_jit_range_len:
    cbz x0, .Lrl_zero
    ldp x1, x2, [x0, #RNG_START_OFF]
    ldp x3, x4, [x0, #RNG_STEP_OFF]
    cbz x3, .Lrl_zero
    tst x4, #0x1E               // RNG_OPEN_START | RNG_OPEN_END | RNG_FROM_END_START | RNG_FROM_END_END
    b.ne .Lrl_zero
    tbnz x3, #63, .Lrl_neg
    tbnz x4, #0, 1f             // RNG_INCL_BIT
    cmp x1, x2
    b.ge .Lrl_zero
    sub x5, x2, x1
    sub x5, x5, #1
    udiv x0, x5, x3
    add x0, x0, #1
    ret
1:
    cmp x1, x2
    b.gt .Lrl_zero
    sub x5, x2, x1
    udiv x0, x5, x3
    add x0, x0, #1
    ret
.Lrl_neg:
    neg x3, x3                  // (u64)(-step)
    tbnz x4, #0, 2f
    cmp x1, x2
    b.le .Lrl_zero
    sub x5, x1, x2
    sub x5, x5, #1
    udiv x0, x5, x3
    add x0, x0, #1
    ret
2:
    cmp x1, x2
    b.lt .Lrl_zero
    sub x5, x1, x2
    udiv x0, x5, x3
    add x0, x0, #1
    ret
.Lrl_zero:
    mov x0, #0
    ret

// int64_t _rush_jit_range_contains(const RushAsmRange *x0_r, int64_t x1_val)
.globl _rush_jit_range_contains
_rush_jit_range_contains:
    cbz x0, .Lrc_false
    ldp x2, x3, [x0, #RNG_START_OFF]
    ldp x4, x5, [x0, #RNG_STEP_OFF]
    tst x5, #6                  // RNG_FROM_END_START | RNG_FROM_END_END
    b.ne .Lrc_false
    tbz x5, #3, .Lrc_chk_open_end
    // Open start: .. or ..end or ..=end
    tbnz x5, #4, .Lrc_true
    tbnz x5, #0, 1f
    cmp x1, x3
    cset x0, lt
    ret
1:
    cmp x1, x3
    cset x0, le
    ret
.Lrc_chk_open_end:
    tbz x5, #4, .Lrc_closed
    // start.. (with step x4)
    cbz x4, .Lrc_false
    tbnz x4, #63, 2f
    cmp x1, x2
    b.lt .Lrc_false
    sub x6, x1, x2
    b .Lrc_mod_check
2:
    cmp x1, x2
    b.gt .Lrc_false
    neg x4, x4
    sub x6, x2, x1
    b .Lrc_mod_check
.Lrc_closed:
    cbz x4, .Lrc_false
    tbnz x4, #63, 3f
    cmp x1, x2
    b.lt .Lrc_false
    tbnz x5, #0, 31f
    cmp x1, x3
    b.ge .Lrc_false
    b 32f
31:
    cmp x1, x3
    b.gt .Lrc_false
32:
    sub x6, x1, x2
    b .Lrc_mod_check
3:
    cmp x1, x2
    b.gt .Lrc_false
    tbnz x5, #0, 33f
    cmp x1, x3
    b.le .Lrc_false
    b 34f
33:
    cmp x1, x3
    b.lt .Lrc_false
34:
    neg x4, x4
    sub x6, x2, x1
.Lrc_mod_check:
    cmp x4, #1
    b.eq .Lrc_true
    udiv x7, x6, x4
    msub x7, x7, x4, x6
    cmp x7, #0
    cset x0, eq
    ret
.Lrc_true:
    mov x0, #1
    ret
.Lrc_false:
    mov x0, #0
    ret

// RushAsmRange *_rush_jit_range_step(const RushAsmRange *x0_r, int64_t x1_k)
.globl _rush_jit_range_step
_rush_jit_range_step:
    cbz x0, .Lrs_empty
    cmp x1, #0
    b.le .Lrs_empty
    ldp x9, x10, [x0, #RNG_START_OFF]
    ldp x11, x12, [x0, #RNG_STEP_OFF]
    tst x12, #0x1E
    b.eq 1f
    tbz x12, #5, 1f             // RNG_REV_BIT on open/from-end range
    bic x12, x12, #RNG_REV_BIT
    tbnz x11, #63, 2f
    neg x2, x1
    b 3f
1:
    tbnz x11, #63, 4f
2:
    mov x2, x1
    b 3f
4:
    neg x2, x1
3:
    mov x0, x9
    mov x1, x10
    mov x3, x12
    b _rush_jit_range_new
.Lrs_empty:
    mov x0, #0
    mov x1, #0
    mov x2, #1
    mov x3, #0
    b _rush_jit_range_new

// RushAsmRange *_rush_jit_range_rev(const RushAsmRange *x0_r)
.globl _rush_jit_range_rev
_rush_jit_range_rev:
    cbz x0, .Lrs_empty
    ldp x9, x10, [x0, #RNG_START_OFF]
    ldp x11, x12, [x0, #RNG_STEP_OFF]
    tst x12, #0x1E
    b.eq .Lrr_closed
    // Unbound / open / from-end range
    tbnz x12, #5, 1f
    cmp x11, #1
    b.ne 2f
    mov x0, x9
    mov x1, x10
    mov x2, #-1
    mov x3, x12
    b _rush_jit_range_new
2:
    cmp x11, #-1
    b.ne 1f
    mov x0, x9
    mov x1, x10
    mov x2, #1
    mov x3, x12
    b _rush_jit_range_new
1:
    eor x3, x12, #RNG_REV_BIT
    mov x0, x9
    mov x1, x10
    mov x2, x11
    b _rush_jit_range_new
.Lrr_closed:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    str x22, [sp, #32]
    mov x20, x9                 // start
    mov x21, x11                // step
    bl _rush_jit_range_len
    cbz x0, 3f
    sub x9, x0, #1
    madd x22, x9, x21, x20      // last = start + (count - 1) * step
    mov x0, x22                 // new start = last
    mov x1, x20                 // new end = old start
    neg x2, x21                 // new step = -step
    mov x3, #RNG_INCL_BIT
    bl _rush_jit_range_new
    b 4f
3:
    bl .Lrs_empty
4:
    ldr x22, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Local helper: (x0_first, x1_step, x2_count) _rush_range_resolve(const RushAsmRange *x0_r, int64_t x1_len)
// Guarantees every index first + i*step for 0 <= i < count is strictly within [0, len).
.Lrange_resolve:
    cbz x0, .Lrz_empty
    cmp x1, #0
    b.le .Lrz_empty
    ldp x9, x10, [x0, #RNG_START_OFF]
    ldp x11, x12, [x0, #RNG_STEP_OFF]
    cbz x11, .Lrz_empty
    tst x12, #0x1E
    b.eq .Lrz_closed
    // Branch A: unbound / open / from-end range against container len x1
    tbz x12, #3, 1f             // RNG_OPEN_START
    mov x13, #0                 // s = 0
    b 2f
1:
    tbz x12, #1, 11f            // RNG_FROM_END_START
    sub x13, x1, x9             // s = len - start
    b 2f
11:
    mov x13, x9                 // s = start
2:
    tbz x12, #4, 3f             // RNG_OPEN_END
    mov x14, x1                 // e = len
    b 4f
3:
    tbz x12, #2, 31f            // RNG_FROM_END_END
    sub x14, x1, x10            // e = len - end
    b 32f
31:
    mov x14, x10                // e = end
32:
    tbz x12, #0, 4f             // RNG_INCL_BIT
    add x14, x14, #1            // e += 1
4:
    cmp x13, #0
    csel x13, xzr, x13, lt      // clamp s >= 0
    cmp x13, x1
    csel x13, x1, x13, gt       // clamp s <= len
    cmp x14, x13
    csel x14, x13, x14, lt      // clamp e >= s
    cmp x14, x1
    csel x14, x1, x14, gt       // clamp e <= len
    sub x15, x14, x13           // n = e - s
    cmp x15, #0
    b.le .Lrz_empty
    tbnz x11, #63, 5f
    // step > 0
    sub x16, x15, #1
    udiv x2, x16, x11
    add x2, x2, #1              // count = (n - 1) / step + 1
    tbnz x12, #5, 41f           // RNG_REV_BIT
    mov x0, x13                 // first = s
    mov x1, x11                 // step
    ret
41:
    sub x16, x2, #1
    madd x0, x16, x11, x13      // last = s + (count - 1) * step
    neg x1, x11                 // -step
    ret
5:
    // step < 0 (ast = -step)
    neg x16, x11
    sub x17, x15, #1
    udiv x2, x17, x16
    add x2, x2, #1              // count = (n - 1) / ast + 1
    sub x14, x14, #1            // e - 1
    tbnz x12, #5, 51f           // RNG_REV_BIT
    mov x0, x14                 // first = e - 1
    mov x1, x11                 // step (< 0)
    ret
51:
    sub x17, x2, #1
    msub x0, x17, x16, x14      // first = (e - 1) - (count - 1) * ast
    mov x1, x16                 // ast (> 0)
    ret
.Lrz_closed:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov x20, x9                 // first = start
    mov x21, x11                // step
    mov x22, x1                 // len
    bl _rush_jit_range_len
    mov x23, x0                 // count
    cbz x23, 9f
    sub x9, x23, #1
    madd x10, x9, x21, x20      // last = first + (count - 1) * step
    tbnz x21, #63, 7f
    // step > 0
    tbnz x10, #63, 9f           // last < 0
    cmp x20, x22
    b.ge 9f                     // first >= len
    tbz x20, #63, 6f
    // first < 0: k = (-first - 1) / step + 1
    neg x11, x20
    sub x11, x11, #1
    udiv x11, x11, x21
    add x11, x11, #1
    madd x20, x11, x21, x20
    sub x23, x23, x11
6:
    cmp x10, x22
    b.lt 8f
    // last >= len: k = (last - len) / step + 1
    sub x11, x10, x22
    udiv x11, x11, x21
    add x11, x11, #1
    sub x23, x23, x11
    b 8f
7:
    // step < 0 (ast = -step)
    tbnz x20, #63, 9f           // first < 0
    cmp x10, x22
    b.ge 9f                     // last >= len
    neg x12, x21                // ast
    cmp x20, x22
    b.lt 71f
    // first >= len: k = (first - len) / ast + 1
    sub x11, x20, x22
    udiv x11, x11, x12
    add x11, x11, #1
    msub x20, x11, x12, x20
    sub x23, x23, x11
71:
    tbz x10, #63, 8f
    // last < 0: k = (-last - 1) / ast + 1
    neg x11, x10
    sub x11, x11, #1
    udiv x11, x11, x12
    add x11, x11, #1
    sub x23, x23, x11
8:
    cmp x23, #0
    b.le 9f
    mov x0, x20
    mov x1, x21
    mov x2, x23
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
9:
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
.Lrz_empty:
    mov x0, #0
    mov x1, #1
    mov x2, #0
    ret

// RushAsmBuf *_rush_jit_buf_slice_range(const RushAsmBuf *x0_src, const RushAsmRange *x1_r)
.globl _rush_jit_buf_slice_range
_rush_jit_buf_slice_range:
    cbz x0, .Lbsr_empty
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    mov x20, x0                 // src
    ldr x21, [x20, #BUF_DATA_OFF]
    ldr x22, [x20, #BUF_ES_OFF]
    mov x0, x1                  // r
    ldr x1, [x20, #BUF_LEN_OFF]
    bl .Lrange_resolve          // x0=first, x1=step, x2=count
    mov x23, x0                 // first
    mov x24, x1                 // step
    mov x25, x2                 // count
    cbz x25, 1f
    cmp x24, #1
    b.ne 2f
1:
    // Zero-copy slice
    madd x21, x23, x22, x21     // src.data + first * es
    mov x0, #4
    bl _rush_jit_struct_alloc
    cbz x0, .Lbsr_oom
    str x21, [x0, #BUF_DATA_OFF]
    str x25, [x0, #BUF_LEN_OFF]
    str x22, [x0, #BUF_ES_OFF]
    b .Lbsr_ret
2:
    // Allocating stepped / reversed slice
    mov x0, x25
    mov x1, x22
    bl _rush_jit_buf_alloc
    cbz x0, .Lbsr_oom
    ldr x9, [x0, #BUF_LEN_OFF]
    cbz x9, .Lbsr_oom
    ldr x10, [x0, #BUF_DATA_OFF] // dst data
    mov x11, #0                 // i = 0
    cmp x22, #1
    b.eq 3f
    cmp x22, #4
    b.eq 4f
    // es == 8
    madd x12, x23, x22, x21     // cur_src = src + first * 8
    lsl x13, x24, #3            // byte_step = step * 8
8:
    ldr x14, [x12]
    str x14, [x10], #8
    add x12, x12, x13
    add x11, x11, #1
    cmp x11, x25
    b.lt 8b
    b .Lbsr_ret
3:
    // es == 1
    add x12, x21, x23
    mov x13, x24
30:
    ldrb w14, [x12]
    strb w14, [x10], #1
    add x12, x12, x13
    add x11, x11, #1
    cmp x11, x25
    b.lt 30b
    b .Lbsr_ret
4:
    // es == 4
    add x12, x21, x23, lsl #2
    lsl x13, x24, #2
40:
    ldr w14, [x12]
    str w14, [x10], #4
    add x12, x12, x13
    add x11, x11, #1
    cmp x11, x25
    b.lt 40b
    b .Lbsr_ret
.Lbsr_oom:
    adrp x0, _g_empty_buf@PAGE
    add x0, x0, _g_empty_buf@PAGEOFF
.Lbsr_ret:
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
.Lbsr_empty:
    adrp x0, _g_empty_buf@PAGE
    add x0, x0, _g_empty_buf@PAGEOFF
    ret

// RushAsmStr *_rush_jit_str_slice_range(const RushAsmStr *x0_src, const RushAsmRange *x1_r)
.globl _rush_jit_str_slice_range
_rush_jit_str_slice_range:
    cbz x0, .Lssr_empty
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    str x24, [sp, #48]
    mov x20, x0                 // src
    mov x0, x1                  // r
    ldr x1, [x20, #STR_LEN_OFF]
    bl .Lrange_resolve          // x0=first, x1=step, x2=count
    cbz x2, .Lssr_oom
    mov x21, x0                 // first
    mov x22, x1                 // step
    mov x23, x2                 // count
    add x0, x23, #16
    lsr x0, x0, #3
    bl _rush_jit_struct_alloc
    cbz x0, .Lssr_oom
    mov x24, x0
    str x23, [x24, #STR_LEN_OFF]
    cmp x22, #1
    b.ne 1f
    add x0, x24, #STR_DATA_OFF
    add x1, x20, #STR_DATA_OFF
    add x1, x1, x21
    mov x2, x23
    bl _memcpy
    b 2f
1:
    add x9, x20, #STR_DATA_OFF
    add x9, x9, x21
    add x10, x24, #STR_DATA_OFF
    mov x11, #0
3:
    ldrb w12, [x9]
    strb w12, [x10], #1
    add x9, x9, x22
    add x11, x11, #1
    cmp x11, x23
    b.lt 3b
2:
    add x9, x24, x23
    strb wzr, [x9, #STR_DATA_OFF]
    mov x0, x24
    b .Lssr_ret
.Lssr_oom:
    adrp x0, _g_empty_str@PAGE
    add x0, x0, _g_empty_str@PAGEOFF
.Lssr_ret:
    ldr x24, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
.Lssr_empty:
    adrp x0, _g_empty_str@PAGE
    add x0, x0, _g_empty_str@PAGEOFF
    ret

// RushAsmBuf *_rush_jit_arr_slice_range(const RushAsmBuf *x0_src, const RushAsmRange *x1_r)
.globl _rush_jit_arr_slice_range
_rush_jit_arr_slice_range:
    cbz x0, .Lasr_empty
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    str x24, [sp, #48]
    mov x20, x0                 // src
    mov x0, x1                  // r
    ldr x1, [x20, #BUF_LEN_OFF]
    bl .Lrange_resolve          // x0=first, x1=step, x2=count
    mov x21, x0                 // first
    mov x22, x1                 // step
    mov x23, x2                 // count
    mov x0, x23
    mov x1, #8
    bl _rush_jit_buf_alloc
    ldr x9, [x0, #BUF_ES_OFF]
    cbz x9, .Lasr_ret
    ldr x9, [x20, #24]
    str x9, [x0, #24]           // preserve default sentinel at [data, #-8]
    mov x9, #16
    str x9, [x0, #BUF_ES_OFF]   // array element tag
    cbz x23, .Lasr_ret
    ldr x9, [x20, #BUF_DATA_OFF]
    add x9, x9, x21, lsl #3
    ldr x10, [x0, #BUF_DATA_OFF]
    lsl x11, x22, #3
    mov x12, #0
1:
    ldr x13, [x9]
    str x13, [x10], #8
    add x9, x9, x11
    add x12, x12, #1
    cmp x12, x23
    b.lt 1b
.Lasr_ret:
    ldr x24, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
.Lasr_empty:
    adrp x0, _g_empty_buf@PAGE
    add x0, x0, _g_empty_buf@PAGEOFF
    ret

.Laa_serial:
    cbz x0, _rush_asm_arena_alloc
    cmp x0, #0x40000
    b.hi _rush_asm_arena_alloc
    add x0, x0, #15
    and x0, x0, #-16
    adrp x9, _g_arena_prim_used@PAGE
    ldr x11, [x9, _g_arena_prim_used@PAGEOFF]
    add x12, x11, x0
    mov x13, #ARENA_SLAB_BYTES
    cmp x12, x13
    b.hi 1f
    str x12, [x9, _g_arena_prim_used@PAGEOFF]
    adrp x10, _g_arena_primary@PAGE
    add x10, x10, _g_arena_primary@PAGEOFF
    add x0, x10, x11
    adrp x14, _g_arena_prim_dirty@PAGE
    ldr x14, [x14, _g_arena_prim_dirty@PAGEOFF]
    ARENA_ZERO_PREFIX x11, x12, x14
    ret
1:
    adrp x9, _g_arena_ovf_base@PAGE
    add x9, x9, _g_arena_ovf_base@PAGEOFF
    ldp x10, x11, [x9]
    ldr x13, [x9, #16]
    add x12, x11, x0
    cmp x12, x13
    b.hi .Laa_slow
    str x12, [x9, #8]
    add x0, x10, x11
    ldr x14, [x9, #24]          // _g_arena_ovf_dirty
    ARENA_ZERO_PREFIX x11, x12, x14
    ret

#include "region.inc"
#include "scoped_region.inc"
#include "symtab.inc"
#include "io_regions.inc"
#include "array_runtime.inc"

// RushAsmBuf *_rush_asm_buf_alloc(int64_t x0_len, int64_t x1_elem_size)
.globl _rush_asm_buf_alloc
_rush_asm_buf_alloc:
    adr x16, _rush_asm_arena_alloc
.Lba_region:
    tbnz x0, #63, .Lba_bad
    movz x9, #0x4000, lsl #16
    cmp x0, x9
    b.hi .Lba_bad
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0                 // len
    mov x20, x1                 // es
    mul x9, x19, x20
    cmp x9, #8
    mov x10, #8
    csel x9, x10, x9, lo
    add x0, x9, #32
    blr x16                     // allocator selected before entering .Lba_region
    cbz x0, .Lba_oom
    add x9, x0, #32
    str x9, [x0, #BUF_DATA_OFF]
    str x19, [x0, #BUF_LEN_OFF]
    str x20, [x0, #BUF_ES_OFF]
.Lba_done:
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
.Lba_oom:
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
.Lba_bad:
    adrp x0, _g_empty_buf@PAGE
    add x0, x0, _g_empty_buf@PAGEOFF
    ret

// void *_rush_asm_struct_alloc(int64_t x0_nfields)
.globl _rush_asm_struct_alloc
_rush_asm_struct_alloc:
    lsl x0, x0, #3
    b _rush_asm_arena_alloc

// int64_t _rush_asm_buf_fill_i64(RushAsmBuf *x0_b, int64_t x1_val)
.globl _rush_asm_buf_fill_i64
_rush_asm_buf_fill_i64:
    cbz x0, 5f
    mov x4, x1
    ldr x1, [x0, #BUF_DATA_OFF]
    ldr x2, [x0, #BUF_LEN_OFF]
    mov x0, x2

// Internal tail call for buffers and integer program outputs. x1 = dst,
// x2 = word count, x4 = bits. Leave the caller's return value in x0.
.private_extern _rush_fill_i64_words
_rush_fill_i64_words:
    dup v0.2d, x4
    subs x2, x2, #16
    b.lo 2f
1:
    stp q0, q0, [x1]
    stp q0, q0, [x1, #32]
    stp q0, q0, [x1, #64]
    stp q0, q0, [x1, #96]
    add x1, x1, #128
    subs x2, x2, #16
    b.hs 1b
2:
    // The failed subtraction preserves the remainder modulo 16.
    ands x2, x2, #15
    b.eq 5f
    tbz x2, #3, 3f
    stp q0, q0, [x1], #32
    stp q0, q0, [x1], #32
3:
    tbz x2, #2, 4f
    stp q0, q0, [x1], #32
4:
    tbz x2, #1, 6f
    str q0, [x1], #16
6:
    tbz x2, #0, 5f
    str x4, [x1]
5:
    ret

// int64_t _rush_asm_buf_fill_f64(RushAsmBuf *x0_b, double d0_val)
.globl _rush_asm_buf_fill_f64
_rush_asm_buf_fill_f64:
    fmov x1, d0
    b _rush_asm_buf_fill_i64

// int64_t _rush_asm_buf_fill_f32(RushAsmBuf *x0_b, double d0_val)
.globl _rush_asm_buf_fill_f32
_rush_asm_buf_fill_f32:
    cbz x0, 4f
    ldr x9, [x0, #BUF_ES_OFF]
    cmp x9, #4
    b.ne 4f
    fcvt s0, d0
    dup v0.4s, v0.s[0]
    ldp x1, x2, [x0, #BUF_DATA_OFF]
    cbz x1, 4f
    mov x0, x2
1:
    cmp x2, #4
    b.lo 2f
    str q0, [x1], #16
    sub x2, x2, #4
    b 1b
2:
    cbz x2, 3f
    str s0, [x1], #4
    sub x2, x2, #1
    b 2b
3:
    ret
4:
    mov x0, #0
    ret

// int64_t _rush_asm_buf_fill_u8(RushAsmBuf *x0_b, int64_t x1_val)
.globl _rush_asm_buf_fill_u8
_rush_asm_buf_fill_u8:
    cbz x0, 1f
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    ldr x19, [x0, #BUF_LEN_OFF]
    ldr x0, [x0, #BUF_DATA_OFF]
    and w1, w1, #0xFF
    mov x2, x19
    bl _memset
    mov x0, x19
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
1:
    mov x0, #0
    ret

// int64_t _rush_asm_buf_copy(RushAsmBuf *x0_dst, int64_t x1_doff, RushAsmBuf *x2_src, int64_t x3_soff, int64_t x4_cnt)
.globl _rush_asm_buf_copy
_rush_asm_buf_copy:
    cbz x0, .Lbc_err
    cbz x2, .Lbc_err
    tbnz x1, #63, .Lbc_err
    tbnz x3, #63, .Lbc_err
    tbnz x4, #63, .Lbc_err
    ldr x9, [x0, #BUF_ES_OFF]
    ldr x10, [x2, #BUF_ES_OFF]
    cmp x9, x10
    b.ne .Lbc_err
    ldr x11, [x0, #BUF_LEN_OFF]
    cmp x1, x11
    b.hi .Lbc_err
    sub x11, x11, x1
    cmp x4, x11
    b.hi .Lbc_err
    ldr x12, [x2, #BUF_LEN_OFF]
    cmp x3, x12
    b.hi .Lbc_err
    sub x12, x12, x3
    cmp x4, x12
    b.hi .Lbc_err
    cbz x4, .Lbc_zero
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x4
    ldr x13, [x0, #BUF_DATA_OFF]
    ldr x14, [x2, #BUF_DATA_OFF]
    mul x15, x1, x9
    add x0, x13, x15
    mul x16, x3, x9
    add x1, x14, x16
    mul x2, x4, x9
    bl _memmove
    mov x0, x19
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
.Lbc_zero:
    mov x0, #0
    ret
.Lbc_err:
    mov x0, #-1
    ret

// Copy the low four bits of x10 bytes, without a call or overread.
// x9 is the source, x11 the destination. Both advance. Clobbers x12.
.macro RUSH_COPY_SMALL
    tbz x10, #3, 1f
    ldr x12, [x9], #8
    str x12, [x11], #8
1:
    tbz x10, #2, 2f
    ldr w12, [x9], #4
    str w12, [x11], #4
2:
    tbz x10, #1, 3f
    ldrh w12, [x9], #2
    strh w12, [x11], #2
3:
    tbz x10, #0, 4f
    ldrb w12, [x9]
    strb w12, [x11]
4:
.endm

// int64_t _rush_asm_u8_write_str(RushAsmBuf *x0_b, int64_t x1_off, RushAsmStr *x2_s)
.globl _rush_asm_u8_write_str
_rush_asm_u8_write_str:
    cbz x0, .Lws_err
    cbz x2, .Lws_err
    tbnz x1, #63, .Lws_err
    ldr x9, [x0, #BUF_LEN_OFF]
    cmp x1, x9
    b.hi .Lws_err
    ldr x10, [x2, #STR_LEN_OFF]
    sub x9, x9, x1
    cmp x10, x9
    b.hi .Lws_err
    ldr x11, [x0, #BUF_DATA_OFF]
    add x11, x11, x1
    add x9, x2, #STR_DATA_OFF
    cmp x10, #16
    b.hs .Lws_large
    RUSH_COPY_SMALL
    mov x0, x10
    ret
.Lws_large:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x10
    mov x0, x11
    mov x1, x9
    mov x2, x10
    bl _memcpy
    mov x0, x19
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
.Lws_err:
    mov x0, #-1
    ret

// int64_t _rush_asm_u8_write_int(RushAsmBuf *x0_b, int64_t x1_off, int64_t x2_val)
.globl _rush_asm_u8_write_int
_rush_asm_u8_write_int:
    cbz x0, .Lwi_err
    tbnz x1, #63, .Lwi_err
    ldr x3, [x0, #BUF_LEN_OFF]
    cmp x1, x3
    b.hs .Lwi_err
    sub x3, x3, x1
    // At most two digit pairs, with enough room for any of them.
    // Unsigned comparison sends negatives to the signed path too.
    adrp x5, .Ldecimal_pairs@PAGE
    add x5, x5, .Ldecimal_pairs@PAGEOFF
    mov x6, #100
    mov x12, #10000
    cmp x2, x12
    ccmp x3, #4, #0, lo
    b.lo .Lwi_long
    ldr x4, [x0, #BUF_DATA_OFF]
    add x4, x4, x1
    cmp w2, w6
    b.lo .Lwi_one_pair
    udiv w7, w2, w6
    msub w8, w7, w6, w2
    ldrh w8, [x5, x8, lsl #1]
    ldrh w9, [x5, x7, lsl #1]
    cmp w7, #10
    b.lo .Lwi_three
    orr w9, w9, w8, lsl #16
    str w9, [x4]
    mov w0, #4
    ret
.Lwi_three:
    lsr w9, w9, #8
    strb w9, [x4]
    strh w8, [x4, #1]
    mov w0, #3
    ret
.Lwi_one_pair:
    ldrh w9, [x5, x2, lsl #1]
    cmp w2, #10
    b.lo .Lwi_one
    strh w9, [x4]
    mov w0, #2
    ret
.Lwi_one:
    lsr w9, w9, #8
    strb w9, [x4]
    mov w0, #1
    ret

.Lwi_long:
    // Format into scratch space first. A short destination must stay intact.
    sub sp, sp, #32
    add x9, sp, #32
    mov x4, x2
    cmp x2, #0
    cneg x2, x2, lt             // unsigned magnitude, including INT64_MIN
    // Emit zero-padded groups of four before the leading 1..4 digits.
    cmp x2, x12
    b.lo .Lwi_leading
1:
    udiv x7, x2, x12
    msub x8, x7, x12, x2
    udiv w13, w8, w6
    msub w8, w13, w6, w8
    ldrh w13, [x5, x13, lsl #1]
    ldrh w8, [x5, x8, lsl #1]
    orr w8, w13, w8, lsl #16
    str w8, [x9, #-4]!
    mov x2, x7
    cmp x2, x12
    b.hs 1b
.Lwi_leading:
    cmp x2, x6
    b.lo 2f
    udiv w7, w2, w6
    msub w8, w7, w6, w2
    ldrh w8, [x5, x8, lsl #1]
    strh w8, [x9, #-2]!
    mov x2, x7
2:
    cmp x2, #10
    b.lo 3f
    ldrh w8, [x5, x2, lsl #1]
    strh w8, [x9, #-2]!
    b 4f
3:
    add w8, w2, #'0'
    strb w8, [x9, #-1]!
4:
    tbz x4, #63, 5f
    mov w8, #'-'
    strb w8, [x9, #-1]!
5:
    add x10, sp, #32
    sub x10, x10, x9
    cmp x10, x3
    b.hi .Lwi_err_sp
    ldr x11, [x0, #BUF_DATA_OFF]
    add x11, x11, x1
    tbz x10, #4, 6f             // at most 20 bytes with the sign
    ldr q0, [x9], #16
    str q0, [x11], #16
6:
    RUSH_COPY_SMALL
    mov x0, x10
    add sp, sp, #32
    ret
.Lwi_err_sp:
    add sp, sp, #32
.Lwi_err:
    mov x0, #-1
    ret

.section __TEXT,__const
.p2align 1
.Ldecimal_pairs:
    .ascii "0001020304050607080910111213141516171819"
    .ascii "2021222324252627282930313233343536373839"
    .ascii "4041424344454647484950515253545556575859"
    .ascii "6061626364656667686970717273747576777879"
    .ascii "8081828384858687888990919293949596979899"

.section __DATA,__mod_term_func,mod_term_funcs
.p2align 3
    .quad _rush_arena_ovf_shutdown
    .quad _rush_scope_pool_shutdown
