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
