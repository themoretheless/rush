#include "defs.inc"

// top64(scores, valid, n, ids, selected, k) -> heap length or -22.
// The output is a min-heap with the worst retained candidate first.
// Earlier input wins equal scores. Skip missing values and NaNs.
.section __TEXT,__text,regular,pure_instructions
.p2align 4
.globl _rush_io_top64
_rush_io_top64:
    cbz x0, Ltop_bad
    cbz x1, Ltop_bad
    cbz x3, Ltop_bad
    cbz x4, Ltop_bad
    cmp x0, x4
    b.eq Ltop_bad
    ldp x0, x9, [x0, #BUF_DATA_OFF]
    cmp x2, x9
    b.hi Ltop_bad
    ldp x1, x9, [x1, #BUF_DATA_OFF]
    cmp x2, x9
    b.hi Ltop_bad
    ldp x3, x9, [x3, #BUF_DATA_OFF]
    cmp x5, x9
    b.hi Ltop_bad
    ldp x4, x9, [x4, #BUF_DATA_OFF]
    cmp x5, x9
    b.hi Ltop_bad
    mov x6, #0
    mov x7, #0
    cbz x5, Ltop_done
    cbz x2, Ltop_done
Ltop_append:
    ldrb w8, [x1, x6]
    cbz w8, Ltop_continue
    ldr d0, [x0, x6, lsl #3]
    fcmp d0, d0
    b.vs Ltop_continue
    mov x8, x7
    add x7, x7, #1
Ltop_up:
    cbz x8, Ltop_store
    sub x9, x8, #1
    lsr x9, x9, #1
    ldr d1, [x4, x9, lsl #3]
    // Every existing ID is smaller, so equals also shift down.
    fcmp d1, d0
    b.mi Ltop_store
    ldr x10, [x3, x9, lsl #3]
    str d1, [x4, x8, lsl #3]
    str x10, [x3, x8, lsl #3]
    mov x8, x9
    b Ltop_up
Ltop_store:
    str d0, [x4, x8, lsl #3]
    str x6, [x3, x8, lsl #3]
Ltop_continue:
    add x6, x6, #1
    cmp x6, x2
    b.hs Ltop_done
    cmp x7, x5
    b.lo Ltop_append
    ldr d3, [x4]
    b Ltop_test
.p2align 4
Ltop_next:
    add x6, x6, #1
    cmp x6, x2
    b.hs Ltop_done
Ltop_test:
    ldr d0, [x0, x6, lsl #3]
    ldrb w8, [x1, x6]
    fcmp d0, d3
    b.le Ltop_next
    cbz w8, Ltop_next
    mov x8, #0
Ltop_down:
    lsl x9, x8, #1
    add x9, x9, #1
    cmp x9, x7
    b.hs Ltop_store
    add x10, x9, #1
    ldr d1, [x4, x9, lsl #3]
    ldr x11, [x3, x9, lsl #3]
    cmp x10, x7
    b.hs Ltop_choose
    ldr d2, [x4, x10, lsl #3]
    ldr x12, [x3, x10, lsl #3]
    fcmp d2, d1
    b.gt Ltop_choose
    b.mi Ltop_right
    cmp x12, x11
    b.lo Ltop_choose
Ltop_right:
    mov x9, x10
    mov x11, x12
    fmov d1, d2
Ltop_choose:
    fcmp d0, d1
    b.le Ltop_store
    str d1, [x4, x8, lsl #3]
    str x11, [x3, x8, lsl #3]
    mov x8, x9
    b Ltop_down
Ltop_done:
    mov x0, x7
    ret
Ltop_bad:
    mov x0, #-22
    ret
