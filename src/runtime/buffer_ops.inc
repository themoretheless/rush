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
