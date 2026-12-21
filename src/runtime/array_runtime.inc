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
// _rush_jit_varray_copy takes the words of an element in x5 as well.
.globl _rush_jit_array_copy
.globl _rush_jit_varray_copy
_rush_jit_array_copy:
    mov x5, #1
_rush_jit_varray_copy:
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
    lsl x5, x5, #3              // bytes of an element
    madd x0, x1, x5, x13
    madd x1, x3, x5, x14
    mul x2, x4, x5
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

// A T[] of a readonly structure holds the structures themselves, x2 words
// each. Two more elements sit in front of the data: the one the array was
// made with, which a read out of range gives, and in front of it one that
// takes the writes out of range. A null initializer is a structure of zeros.
// RushAsmBuf *_rush_jit_varray_alloc(void *x0_init, int64_t x1_len, int64_t x2_words)
.globl _rush_jit_varray_alloc
_rush_jit_varray_alloc:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    str x22, [sp, #32]
    mov x20, x0
    mov x22, x2
    mov x9, #0x2000000
    cmp x1, x9
    csel x21, x1, xzr, ls
    add x0, x21, #2
    mul x0, x0, x22
    mov x1, #8
    bl _rush_jit_buf_alloc
    ldr x9, [x0, #BUF_ES_OFF]
    cbz x9, 5f
    mov x9, #16
    str x9, [x0, #BUF_ES_OFF]
    str x21, [x0, #BUF_LEN_OFF]
    ldr x10, [x0, #BUF_DATA_OFF]
    add x11, x10, x22, lsl #3   // the initial element
    add x12, x11, x22, lsl #3
    str x12, [x0, #BUF_DATA_OFF]
    mov x13, #0
1:
    mov x14, #0
    cbz x20, 2f
    ldr x14, [x20, x13, lsl #3]
2:
    str xzr, [x10, x13, lsl #3]
    str x14, [x11, x13, lsl #3]
    add x13, x13, #1
    cmp x13, x22
    b.lo 1b
    mul x13, x21, x22
    cbz x13, 5f
4:
    ldr x14, [x11], #8          // every element repeats the one before it
    str x14, [x12], #8
    subs x13, x13, #1
    b.ne 4b
5:
    ldr x22, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// RushAsmBuf *_rush_jit_varray_slice(const RushAsmBuf *x0_src, const RushAsmRange *x1_r,
//                                    int64_t x2_words)
.globl _rush_jit_varray_slice
_rush_jit_varray_slice:
    cbz x0, .Lasr_empty
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    str x24, [sp, #48]
    mov x20, x0                 // src
    mov x24, x2                 // words
    mov x0, x1
    ldr x1, [x20, #BUF_LEN_OFF]
    bl .Lrange_resolve          // x0 = first, x1 = step, x2 = count
    mov x21, x0
    mov x22, x1
    mov x23, x2
    ldr x0, [x20, #BUF_DATA_OFF]
    sub x0, x0, x24, lsl #3     // keeps the initial element of the source
    mov x1, x23
    mov x2, x24
    bl _rush_jit_varray_alloc
    ldr x9, [x0, #BUF_LEN_OFF]
    cmp x9, x23
    b.ne 3f                     // no memory: the empty buffer
    cbz x23, 3f
    ldr x9, [x20, #BUF_DATA_OFF]
    lsl x13, x24, #3
    madd x9, x21, x13, x9
    mul x11, x22, x13           // bytes from one taken element to the next
    ldr x10, [x0, #BUF_DATA_OFF]
1:
    mov x12, #0
2:
    ldr x14, [x9, x12, lsl #3]
    str x14, [x10], #8
    add x12, x12, #1
    cmp x12, x24
    b.lo 2b
    add x9, x9, x11
    subs x23, x23, #1
    b.ne 1b
3:
    ldr x24, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// A structure of its own with the x1 words found at x0
// void *_rush_jit_struct_copy(const void *x0_src, int64_t x1_words)
.globl _rush_jit_struct_copy
_rush_jit_struct_copy:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x0, x1, [sp, #16]
    mov x0, x1
    bl _rush_jit_struct_alloc
    ldp x9, x10, [sp, #16]
1:
    subs x10, x10, #1
    ldr x11, [x9, x10, lsl #3]
    str x11, [x0, x10, lsl #3]
    b.ne 1b
    ldp x29, x30, [sp], #32
    ret
