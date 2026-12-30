#include "packed.inc"

.text
.p2align 4
Lneon_expf_consts:
    .long 0x3FB8AA3B            // [0]  inv_ln2  = 1 / ln(2)
    .long 0x3F318000            // [1]  ln2_hi   = 0.693359375f
    .long 0xB95E8083            // [2]  ln2_lo   = -2.12194440e-4f
    .long 0x3AB60B61            // [3]  c6       = 1 / 720
    .long 0x3C088889            // [4]  c5       = 1 / 120
    .long 0x3D2AAAAB            // [5]  c4       = 1 / 24
    .long 0x3E2AAAAB            // [6]  c3       = 1 / 6
    .long 0x3F000000            // [7]  c2       = 1 / 2
    .long 0x3F800000            // [8]  one      = 1.0f
    .long 0xC2AEAC50            // [9]  x_min    = -87.33654785f
    .long 0x42B0C0A5            // [10] x_max    = 88.37625885f
    .long 0x7F800000            // [11] +inf

.text
.p2align 2

// Load NEON expf constants into v16..v28 (clobbers x9).
.macro NEON_EXPF_LOAD_CONSTS
    adr x9, Lneon_expf_consts
    ld1r {v16.4s}, [x9], #4
    ld1r {v17.4s}, [x9], #4
    ld1r {v18.4s}, [x9], #4
    ld1r {v19.4s}, [x9], #4
    ld1r {v20.4s}, [x9], #4
    ld1r {v21.4s}, [x9], #4
    ld1r {v22.4s}, [x9], #4
    ld1r {v23.4s}, [x9], #4
    ld1r {v24.4s}, [x9], #4
    ld1r {v25.4s}, [x9], #4
    ld1r {v26.4s}, [x9], #4
    ld1r {v27.4s}, [x9]
    movi v28.4s, #127
.endm

// Branchless 4-wide expf(v0.4s) -> v0.4s via Cody-Waite reduction + degree-6 Horner.
// Preserves NaN, flushes x < x_min to +0.0, saturates x > x_max to +inf.
// Clobbers v1..v5; preserves v6, v7, v16..v28.
.macro NEON_EXPF_4S
    fmax v1.4s, v0.4s, v25.4s
    fmin v1.4s, v1.4s, v26.4s
    fmul v2.4s, v1.4s, v16.4s
    fcvtns v3.4s, v2.4s
    scvtf v2.4s, v3.4s
    fmls v1.4s, v2.4s, v17.4s
    fmls v1.4s, v2.4s, v18.4s
    mov v2.16b, v20.16b
    fmla v2.4s, v19.4s, v1.4s
    mov v4.16b, v21.16b
    fmla v4.4s, v2.4s, v1.4s
    mov v2.16b, v22.16b
    fmla v2.4s, v4.4s, v1.4s
    mov v4.16b, v23.16b
    fmla v4.4s, v2.4s, v1.4s
    mov v2.16b, v24.16b
    fmla v2.4s, v4.4s, v1.4s
    mov v4.16b, v24.16b
    fmla v4.4s, v2.4s, v1.4s
    add v3.4s, v3.4s, v28.4s
    shl v3.4s, v3.4s, #23
    fmul v1.4s, v4.4s, v3.4s
    fcmge v4.4s, v0.4s, v25.4s
    and v1.16b, v1.16b, v4.16b
    fcmgt v4.4s, v0.4s, v26.4s
    bit v1.16b, v27.16b, v4.16b
    fcmeq v5.4s, v0.4s, v0.4s
    bsl v5.16b, v1.16b, v0.16b
    mov v0.16b, v5.16b
.endm

// int64_t _rk_asm_f32_swiglu(const RushAsmBuf *x0_gate, const RushAsmBuf *x1_up, RushAsmBuf *x2_out)
.p2align 4
FUNC rk_asm_f32_swiglu
    cbz x0, Lf32sw_bad
    cbz x1, Lf32sw_bad
    cbz x2, Lf32sw_bad
    ldr x9, [x0, #BUF_ES_OFF]
    cmp x9, #4
    b.ne Lf32sw_bad
    ldr x9, [x1, #BUF_ES_OFF]
    cmp x9, #4
    b.ne Lf32sw_bad
    ldr x9, [x2, #BUF_ES_OFF]
    cmp x9, #4
    b.ne Lf32sw_bad
    ldp x3, x4, [x0, #BUF_DATA_OFF]
    cbz x3, Lf32sw_bad
    cmp x4, #0
    b.le Lf32sw_bad
    ldp x5, x6, [x1, #BUF_DATA_OFF]
    cbz x5, Lf32sw_bad
    cmp x6, x4
    b.lo Lf32sw_bad
    ldp x7, x8, [x2, #BUF_DATA_OFF]
    cbz x7, Lf32sw_bad
    cmp x8, x4
    b.lo Lf32sw_bad

    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp d8, d9, [sp, #48]
    mov x19, x3                 // gate
    mov x20, x5                 // up
    mov x21, x7                 // out
    mov x22, x4                 // n

    NEON_EXPF_LOAD_CONSTS
Lf32sw_vec:
    cmp x22, #4
    b.lo Lf32sw_tail
    ldr q7, [x19], #16          // g
    ldr q6, [x20], #16          // u
    fneg v0.4s, v7.4s           // -g
    NEON_EXPF_4S                // exp(-g)
    fadd v0.4s, v0.4s, v24.4s   // 1 + exp(-g)
    fdiv v0.4s, v7.4s, v0.4s    // silu(g)
    fmul v0.4s, v0.4s, v6.4s    // silu(g) * u
    str q0, [x21], #16
    sub x22, x22, #4
    b Lf32sw_vec
Lf32sw_tail:
    cbz x22, Lf32sw_ok
Lf32sw_loop:
    ldr s8, [x19], #4
    ldr s9, [x20], #4
    fcvt d8, s8                 // g
    fneg d0, d8
#ifdef __ELF__
    bl exp
#else
    bl _exp
#endif
    fmov d1, #1.0
    fadd d0, d0, d1
    fdiv d0, d8, d0             // silu(g)
    fcvt d9, s9                 // u
    fmul d0, d0, d9
    fcvt s0, d0
    str s0, [x21], #4
    subs x22, x22, #1
    b.ne Lf32sw_loop
Lf32sw_ok:
    mov x0, #1
    ldp d8, d9, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
Lf32sw_bad:
    mov x0, #0
    ret
