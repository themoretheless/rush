// Loops of the elementary functions, for both widths of floats.
//
// A round takes four vectors. The fast code (name_CORE) runs when all numbers of the round are
// ordinary; otherwise, and for the last elements, each vector goes through the routine
// Lgeneral_name, which gives ordinary numbers the same bits. So a result never depends on the
// neighbours or on the place in the array. out may be x itself.
//
// x0 = x, x1 = out, x2 = n; x3, w5, v16 and above = constants of the function.
// Lgeneral_name: v0 -> v0; keeps x0..x3, x5, v1..v3 and the constants.

// The first vectors of an array of fewer than a whole one: missing lanes are zero
.macro LOAD_PART shift
.if \shift == 2
    cmp x2, #4
    b.hs 74f
    tbz x2, #1, 71f
    ldr d0, [x0]
    tbz x2, #0, 75f
    add x4, x0, #8
    ld1 {v0.s}[2], [x4]
    b 75f
71: ldr s0, [x0]
    b 75f
.else
    cmp x2, #2
    b.hs 74f
    ldr d0, [x0]
    b 75f
.endif
74: ldr q0, [x0]
75:
.endm

.macro STORE_PART shift
.if \shift == 2
    cmp x2, #4
    b.hs 74f
    tbz x2, #1, 71f
    str d0, [x1]
    tbz x2, #0, 75f
    add x4, x1, #8
    st1 {v0.s}[2], [x4]
    b 75f
71: str s0, [x1]
    b 75f
.else
    cmp x2, #2
    b.hs 74f
    str d0, [x1]
    b 75f
.endif
74: str q0, [x1]
75:
.endm

// Branches to \special unless all magnitudes of the round are below a limit. The top 16 bits
// of a number are enough; w5 = those of the limit without the sign, shifted left by one
.macro ONLY_BELOW_LIMIT shift, special
.if \shift == 2
    uzp2 v4.8h, v0.8h, v1.8h
    uzp2 v5.8h, v2.8h, v3.8h
.else
    uzp2 v4.4s, v0.4s, v1.4s
    uzp2 v5.4s, v2.4s, v3.4s
    uzp2 v4.8h, v4.8h, v5.8h
.endif
    shl v4.8h, v4.8h, #1
.if \shift == 2
    shl v5.8h, v5.8h, #1
    umax v4.8h, v4.8h, v5.8h
.endif
    umaxv h4, v4.8h
    fmov w4, s4
    cmp w4, w5
    b.hs \special
.endm

// Unless all numbers are normal and positive. v31.8h = first top bits of a normal number,
// w5 = how many values of the top bits are ordinary
.macro ONLY_POSITIVE shift, special
.if \shift == 2
    uzp2 v4.8h, v0.8h, v1.8h
    uzp2 v5.8h, v2.8h, v3.8h
    sub v4.8h, v4.8h, v31.8h
    sub v5.8h, v5.8h, v31.8h
    umax v4.8h, v4.8h, v5.8h
.else
    uzp2 v4.4s, v0.4s, v1.4s
    uzp2 v5.4s, v2.4s, v3.4s
    uzp2 v4.8h, v4.8h, v5.8h
    sub v4.8h, v4.8h, v31.8h
.endif
    umaxv h4, v4.8h
    fmov w4, s4
    cmp w4, w5
    b.hs \special
.endm

// \check = ONLY_BELOW_LIMIT, ONLY_POSITIVE or nothing; \core works on all four vectors when
// \whole = 1, otherwise on the one whose number it gets. \shift = log2 of the size of an element
.macro MAP name, t, shift, check, whole=0
FUNC rk_\name\()_\t
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    \name\()_CONSTANTS_\t
    subs x2, x2, #64 >> \shift
    b.lt 3f
1:  ldp q0, q1, [x0]
    ldp q2, q3, [x0, #32]
.ifnb \check
    \check \shift, 5f
.endif
.if \whole
    \name\()_CORE_\t
.else
    \name\()_CORE_\t 0
    \name\()_CORE_\t 1
    \name\()_CORE_\t 2
    \name\()_CORE_\t 3
.endif
    stp q0, q1, [x1]
    stp q2, q3, [x1, #32]
2:  add x0, x0, #64
    add x1, x1, #64
    subs x2, x2, #64 >> \shift
    b.ge 1b
3:  adds x2, x2, #64 >> \shift
    b.le 9f
4:  LOAD_PART \shift
    bl Lgeneral_\name\()_\t
    STORE_PART \shift
    add x0, x0, #16
    add x1, x1, #16
    subs x2, x2, #16 >> \shift
    b.hi 4b
9:  ldp x29, x30, [sp], #16
    ret
.ifnb \check
5:  bl Lgeneral_\name\()_\t
    str q0, [x1]
    mov v0.16b, v1.16b
    bl Lgeneral_\name\()_\t
    str q0, [x1, #16]
    mov v0.16b, v2.16b
    bl Lgeneral_\name\()_\t
    str q0, [x1, #32]
    mov v0.16b, v3.16b
    bl Lgeneral_\name\()_\t
    str q0, [x1, #48]
    b 2b
.endif
.endm
