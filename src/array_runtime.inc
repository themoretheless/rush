// array(n, instance) initializes every element to the same struct
// reference. A checked out-of-range read returns this original reference,
// kept in the reserved header word immediately before the data span.
.globl _rush_jit_array_alloc
_rush_jit_array_alloc:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x0, [sp, #16]
    mov x9, #0x2000000
    cmp x1, x9
    csel x0, x1, xzr, ls
    mov x1, #8
    bl _rush_jit_buf_alloc
    ldr x9, [x0, #BUF_ES_OFF]
    cbz x9, 1f
    ldr x4, [sp, #16]
    str x4, [x0, #24]
    // A distinct element tag excludes primitive buffer copies.
    mov x9, #16
    str x9, [x0, #BUF_ES_OFF]
    ldp x1, x2, [x0]
    bl _rush_fill_i64_words
1:
    ldp x29, x30, [sp], #32
    ret

// int64_t _rush_jit_array_copy(RushAsmBuf *x0_dst, int64_t x1_doff,
//                              RushAsmBuf *x2_src, int64_t x3_soff, int64_t x4_cnt)
.globl _rush_jit_array_copy
_rush_jit_array_copy:
    cbz x0, .Lac_err
    cbz x2, .Lac_err
    tbnz x1, #63, .Lac_err
    tbnz x3, #63, .Lac_err
    tbnz x4, #63, .Lac_err
    ldr x9, [x0, #BUF_ES_OFF]
    cmp x9, #16
    b.ne .Lac_err
    ldr x10, [x2, #BUF_ES_OFF]
    cmp x10, #16
    b.ne .Lac_err
    ldr x11, [x0, #BUF_LEN_OFF]
    cmp x1, x11
    b.hi .Lac_err
    sub x11, x11, x1
    cmp x4, x11
    b.hi .Lac_err
    ldr x12, [x2, #BUF_LEN_OFF]
    cmp x3, x12
    b.hi .Lac_err
    sub x12, x12, x3
    cmp x4, x12
    b.hi .Lac_err
    cbz x4, .Lac_zero
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x4
    ldr x13, [x0, #BUF_DATA_OFF]
    ldr x14, [x2, #BUF_DATA_OFF]
    add x0, x13, x1, lsl #3
    add x1, x14, x3, lsl #3
    lsl x2, x4, #3
    bl _memmove
    mov x0, x19
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
.Lac_zero:
    mov x0, #0
    ret
.Lac_err:
    mov x0, #-1
    ret
