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
