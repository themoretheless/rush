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
