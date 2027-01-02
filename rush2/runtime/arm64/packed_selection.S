#include "packed.inc"

// Operations on packed bitmaps. Bit zero selects the first element.
// Buffers carry their lengths, so callers never supply an unchecked
// pointer. Empty slices are valid. All counts and offsets are unsigned.
.text
.p2align 3
Lweights:
    .byte 1, 2, 4, 8, 16, 32, 64, 128

.text
.p2align 2

// io_mask64(source, offset, n, rhs, comparison, bitmap) -> population.
// Low bits of comparison select <, =, > respectively. Set bit 3 to
// compare IEEE binary64 bit patterns instead of signed integers. NE is
// true for unordered pairs. The final partial word is zero-padded.
FUNC rk_io_mask64
    cbz x0, Lbit_invalid
    cbz x5, Lbit_invalid
    cmp x0, x5
    b.eq Lbit_invalid
    ldr x8, [x0, #BUF_ES_OFF]
    cmp x8, #8
    b.ne Lbit_invalid
    ldr x8, [x5, #BUF_ES_OFF]
    cmp x8, #8
    b.ne Lbit_invalid
    ldp x8, x9, [x0, #BUF_DATA_OFF]
    subs x9, x9, x2
    b.lo Lbit_invalid
    cmp x1, x9
    b.hi Lbit_invalid
    add x8, x8, x1, lsl #3
    ldp x9, x10, [x5, #BUF_DATA_OFF]
    add x11, x2, #63
    cmp x10, x11, lsr #6
    b.lo Lbit_invalid
    cmp x4, #14
    b.hi Lbit_invalid
    and w11, w4, #7
    sub w11, w11, #1
    cmp w11, #5
    b.hi Lbit_invalid
    dup v0.2d, x3
    adr x11, Lweights
    ldr d1, [x11]
    mov x0, #0
    cbz x2, Lbit_done
    mov x10, xzr
    mov x11, xzr
    cmp w4, #1
    b.eq Li_lt
    cmp w4, #2
    b.eq Li_eq
    cmp w4, #3
    b.eq Li_le
    cmp w4, #4
    b.eq Li_gt
    cmp w4, #5
    b.eq Li_ne
    cmp w4, #6
    b.eq Li_ge
    cmp w4, #9
    b.eq Lf_lt
    cmp w4, #10
    b.eq Lf_eq
    cmp w4, #11
    b.eq Lf_le
    cmp w4, #12
    b.eq Lf_gt
    cmp w4, #13
    b.eq Lf_ne
    b Lf_ge

// In register: narrow four pairs of all-one/zero lanes to eight
// bytes, then take a weighted sum. The remainder reads one lane at
// a time so a short final vector never overreads the source.
.macro CMP64 op, swap
    .if \swap
        \op v2.2d, v0.2d, v2.2d
    .else
        \op v2.2d, v2.2d, v0.2d
    .endif
.endm
.macro PACK64 entry, op, swap, invert
\entry:
    cmp x2, #8
    b.lo 2f
1:
    ld1 {v2.2d-v5.2d}, [x8], #64
    CMP64 \op, \swap
    .if \swap
        \op v3.2d, v0.2d, v3.2d
        \op v4.2d, v0.2d, v4.2d
        \op v5.2d, v0.2d, v5.2d
    .else
        \op v3.2d, v3.2d, v0.2d
        \op v4.2d, v4.2d, v0.2d
        \op v5.2d, v5.2d, v0.2d
    .endif
    uzp1 v2.4s, v2.4s, v3.4s
    uzp1 v4.4s, v4.4s, v5.4s
    uzp1 v2.8h, v2.8h, v4.8h
    xtn v2.8b, v2.8h
    .if \invert
        bic v2.8b, v1.8b, v2.8b
    .else
        and v2.8b, v1.8b, v2.8b
    .endif
    addv b2, v2.8b
    umov w12, v2.b[0]
    lsl x12, x12, x11
    orr x10, x10, x12
    add x11, x11, #8
    sub x2, x2, #8
    cmp x11, #64
    b.ne 3f
    str x10, [x9], #8
    fmov d3, x10
    cnt v3.8b, v3.8b
    addv b3, v3.8b
    umov w12, v3.b[0]
    add x0, x0, x12
    mov x10, #0
    mov x11, #0
3:
    cmp x2, #8
    b.hs 1b
2:
    cbz x2, Lmask_tail
4:
    ldr d2, [x8], #8
    CMP64 \op, \swap
    fmov x12, d2
    .if \invert
        mvn x12, x12
    .endif
    and x12, x12, #1
    lsl x12, x12, x11
    orr x10, x10, x12
    add x11, x11, #1
    subs x2, x2, #1
    b.ne 4b
    b Lmask_tail
.endm
    PACK64 Li_lt, cmgt, 1, 0
    PACK64 Li_eq, cmeq, 0, 0
    PACK64 Li_le, cmge, 1, 0
    PACK64 Li_gt, cmgt, 0, 0
    PACK64 Li_ne, cmeq, 0, 1
    PACK64 Li_ge, cmge, 0, 0
    PACK64 Lf_lt, fcmgt, 1, 0
    PACK64 Lf_eq, fcmeq, 0, 0
    PACK64 Lf_le, fcmge, 1, 0
    PACK64 Lf_gt, fcmgt, 0, 0
    PACK64 Lf_ne, fcmeq, 0, 1
    PACK64 Lf_ge, fcmge, 0, 0

Lmask_tail:
    cbz x11, Lbit_done
    str x10, [x9]
    fmov d3, x10
    cnt v3.8b, v3.8b
    addv b3, v3.8b
    umov w12, v3.b[0]
    add x0, x0, x12
Lbit_done:
    ret
Lbit_invalid:
    mov x0, #-22
    ret

// io_compact64(source, offset, n, bitmap, destination) -> written.
// Enumerate set bits in order. A short output returns -34, its prefix
// may already contain values. Words past n and unused padding are ignored.
FUNC rk_io_compact64
    cbz x0, Lbit_invalid
    cbz x3, Lbit_invalid
    cbz x4, Lbit_invalid
    cmp x0, x4
    b.eq Lbit_invalid
    cmp x3, x4
    b.eq Lbit_invalid
    ldr x8, [x0, #BUF_ES_OFF]
    cmp x8, #8
    b.ne Lbit_invalid
    ldr x8, [x3, #BUF_ES_OFF]
    cmp x8, #8
    b.ne Lbit_invalid
    ldr x8, [x4, #BUF_ES_OFF]
    cmp x8, #8
    b.ne Lbit_invalid
    ldp x8, x9, [x0, #BUF_DATA_OFF]
    subs x9, x9, x2
    b.lo Lbit_invalid
    cmp x1, x9
    b.hi Lbit_invalid
    add x8, x8, x1, lsl #3
    ldp x9, x10, [x3, #BUF_DATA_OFF]
    add x11, x2, #63
    cmp x10, x11, lsr #6
    b.lo Lbit_invalid
    ldp x10, x11, [x4, #BUF_DATA_OFF]
    mov x0, #0
    cbz x2, Lbit_done
Lcompact_next:
    ldr x12, [x9], #8
    cmp x2, #64
    b.hs Lcompact_full
    mov x13, #-1
    lsl x13, x13, x2
    bic x12, x12, x13
Lcompact_full:
    cbz x12, Lcompact_advance
    cmn x12, #1
    b.ne Lcompact_sparse
    add x13, x0, #64
    cmp x13, x11
    b.hi Lcompact_short
    mov x13, #8
    add x14, x10, x0, lsl #3
1:
    ld1 {v0.2d-v3.2d}, [x8], #64
    st1 {v0.2d-v3.2d}, [x14], #64
    subs x13, x13, #1
    b.ne 1b
    add x0, x0, #64
    b Lcompact_decrement
Lcompact_sparse:
    cmp x0, x11
    b.hs Lcompact_short
    rbit x13, x12
    clz x13, x13
    ldr x13, [x8, x13, lsl #3]
    str x13, [x10, x0, lsl #3]
    add x0, x0, #1
    sub x13, x12, #1
    ands x12, x12, x13
    b.ne Lcompact_sparse
Lcompact_advance:
    add x8, x8, #512
Lcompact_decrement:
    subs x2, x2, #64
    b.hi Lcompact_next
    ret
Lcompact_short:
    mov x0, #-34
    ret


// top64(scores, valid, n, ids, selected, k) -> heap length or -22.
// The output is a min-heap with the worst retained candidate first.
// Earlier input wins equal scores. Skip missing values and NaNs.
.text
.p2align 4
FUNC rk_io_top64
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
