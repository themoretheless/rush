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
