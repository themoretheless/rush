// Matrices of quantised blocks as they stand in GGUF files, times a vector; blocks to f32.
//
//   Q8_0   34 bytes for 32 weights    f16 d; i8 q[32]                 w = q * d
//   Q4_0   18 bytes for 32 weights    f16 d; 16 bytes                 w = (q - 8) * d; byte j holds
//                                     weight j low and j + 16 high
//   Q4_K   144 bytes for 256          f16 d, dmin; 12 bytes with 8 scales and 8 minima of 6 bits;
//                                     128 bytes                       w = d * scale * q - dmin * min
//   Q6_K   210 bytes for 256          128 bytes low halves; 64 bytes upper 2 bits; i8 scale[16];
//                                     f16 d                           w = d * scale * (q - 32)
//
// The vector is made ready once for all rows and all threads:
//
//   rk_act32(x, n, act), rk_act256(x, n, act)      f32 to i8 with one scale for each 32 (256)
//   rk_act32_bytes(n), rk_act256_bytes(n)          bytes of act
//
//   rk_gemv_q8_0(m, n, a, stride, act, y)          y[i] = row i of a times the vector, f32
//   rk_gemv_q4_0                                   act from rk_act32
//   rk_gemv_q4_k, rk_gemv_q6_k                     act from rk_act256
//                                                  stride = bytes from row to row, n a multiple of
//                                                  the block; threads take rows in fours
//   rk_dequant_q8_0(x, out, n), _q4_0, _q4_k, _q6_k     blocks to f32, the bits of ggml
//
// Definition: q = nearest integer (ties to even) of x * (127 / largest |x| of the block),
// dx = largest |x| / 127. The products of a block are summed exactly in integers; y is a chain
// over the blocks in order from +0, y = fma(f32(sum), d * dx, y), for Q4_K followed by
// y = fma(f32(sum of minima), -(dmin * dx), y). NaN and infinities in x make y NaN.
//
// act: i8 q[N]; f32 dx[N / block]; then for 32 i32 bias[N / 32] = -8 * sum of the q of a block,
// for 256 i16 sums[N / 16]. N = n rounded up to whole blocks.
#include "kernels.inc"

// ---- the vector ------------------------------------------------------------------------------------

// \bytes per block of \block values
.macro ACT_BYTES block, log, bytes
FUNC rk_act\block\()_bytes
    cmp x0, #1
    b.lt 1f
    add x0, x0, #\block - 1
    lsr x0, x0, #\log
    mov x1, #\bytes
    mul x0, x0, x1
    ret
1:  mov x0, #0
    ret
.endm
ACT_BYTES 32, 5, 40
ACT_BYTES 256, 8, 292

.macro LOAD_32 base
    ldp q0, q1, [\base]
    ldp q2, q3, [\base, #32]
    ldp q4, q5, [\base, #64]
    ldp q6, q7, [\base, #96]
.endm

// v16.4s = the larger of v16 and the magnitudes in v0..v7. NaN stays NaN
.macro LARGEST
    fabs v17.4s, v0.4s
    fabs v18.4s, v1.4s
    fabs v19.4s, v2.4s
    fabs v20.4s, v3.4s
    fmax v16.4s, v16.4s, v17.4s
    fmax v18.4s, v18.4s, v19.4s
    fabs v17.4s, v4.4s
    fabs v19.4s, v5.4s
    fabs v21.4s, v6.4s
    fabs v22.4s, v7.4s
    fmax v17.4s, v17.4s, v19.4s
    fmax v21.4s, v21.4s, v22.4s
    fmax v16.4s, v16.4s, v20.4s
    fmax v18.4s, v18.4s, v17.4s
    fmax v16.4s, v16.4s, v21.4s
    fmax v16.4s, v16.4s, v18.4s
.endm

// largest in s16, 127 in s24 -> s25 = dx, v26.4s = 127 / largest
.macro SCALES
    fdiv s25, s16, s24
    fdiv s26, s24, s16
    dup v26.4s, v26.s[0]
.endm

.macro ROUND r
    fmul v\r\().4s, v\r\().4s, v26.4s
    fcvtns v\r\().4s, v\r\().4s
.endm

// v0..v7 -> 32 bytes in v0, v1. A block of zeros divides by zero: NaN and then 0
.macro QUANTISE
.irp r, 0, 1, 2, 3, 4, 5, 6, 7
    ROUND \r
.endr
    sqxtn v0.4h, v0.4s
    sqxtn2 v0.8h, v1.4s
    sqxtn v2.4h, v2.4s
    sqxtn2 v2.8h, v3.4s
    sqxtn v4.4h, v4.4s
    sqxtn2 v4.8h, v5.4s
    sqxtn v6.4h, v6.4s
    sqxtn2 v6.8h, v7.4s
    sqxtn v0.8b, v0.8h
    sqxtn2 v0.16b, v2.8h
    sqxtn v1.8b, v4.8h
    sqxtn2 v1.16b, v6.8h
.endm

// The routine runs \body for whole blocks at x0 and once more for the rest, copied to the stack
// and filled with zeros. x2 = q, x3 = dx, x4 = sums
.macro EACH_BLOCK block, body
    cmp x1, #1
    b.lt 9f
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    sub sp, sp, #4 * \block
    add x5, x1, #\block - 1
    and x5, x5, #~(\block - 1)          // N
    add x3, x2, x5
    lsr x5, x5, #5 + 3 * (\block / 256)
    add x4, x3, x5, lsl #2
    movi v24.2s, #0x42, lsl #24         // 127 = 0x42fe0000
    movi v25.2s, #0xfe, lsl #16
    orr v24.8b, v24.8b, v25.8b
1:  subs x1, x1, #\block
    b.lo 3f
2:  \body
    add x0, x0, #4 * \block
    subs x1, x1, #\block
    b.hs 2b
3:  adds x1, x1, #\block
    b.eq 8f
    movi v0.2d, #0
    mov x5, sp
    mov x6, #4 * \block
4:  stp q0, q0, [x5], #32
    subs x6, x6, #32
    b.ne 4b
    mov x5, sp
5:  ldr s0, [x0], #4
    str s0, [x5], #4
    subs x1, x1, #1
    b.ne 5b
    mov x0, sp
    b 2b                                // x1 goes below zero: the end
8:  mov sp, x29
    ldp x29, x30, [sp], #16
9:  ret
.endm

.macro ACT32_BODY
    LOAD_32 x0
    movi v16.2d, #0
    LARGEST
    fmaxv s16, v16.4s
    SCALES
    QUANTISE
    stp q0, q1, [x2], #32
    str s25, [x3], #4
    saddlp v2.8h, v0.16b
    sadalp v2.8h, v1.16b
    saddlv s2, v2.8h
    shl v2.2s, v2.2s, #3
    neg v2.2s, v2.2s
    str s2, [x4], #4
.endm

.macro ACT256_BODY
    movi v16.2d, #0
.irp part, 0, 128, 256, 384, 512, 640, 768, 896
    add x5, x0, #\part
    LOAD_32 x5
    LARGEST
.endr
    fmaxv s16, v16.4s
    SCALES
    mov x5, x0
    mov x6, #8
22: LOAD_32 x5
    add x5, x5, #128
    QUANTISE
    stp q0, q1, [x2], #32
    saddlp v2.8h, v0.16b
    saddlp v3.8h, v1.16b
    addp v2.8h, v2.8h, v3.8h
    addp v2.8h, v2.8h, v2.8h
    // sums of 8 -> sums of 16
    addp v2.4h, v2.4h, v2.4h
    str s2, [x4], #4
    subs x6, x6, #1
    b.ne 22b
    str s25, [x3], #4
.endm

FUNC rk_act32
    EACH_BLOCK 32, ACT32_BODY

FUNC rk_act256
    EACH_BLOCK 256, ACT256_BODY

// ---- blocks of 32: four rows at once ----------------------------------------------------------------
// The four partial sums of four rows collapse into one vector with a lane for each row

.macro SUMS_q8_0 row, sum
    ldp q2, q3, [\row]
    movi v\sum\().2d, #0
    sdot v\sum\().4s, v2.16b, v0.16b
    sdot v\sum\().4s, v3.16b, v1.16b
.endm

.macro SUMS_q4_0 row, sum
    ldr q2, [\row]
    movi v\sum\().2d, #0
    ushr v3.16b, v2.16b, #4
    and v2.16b, v2.16b, v31.16b
    sdot v\sum\().4s, v2.16b, v0.16b
    sdot v\sum\().4s, v3.16b, v1.16b
.endm

// x0 m, x1 n, x2 a, x3 stride, x4 act, x5 y
.macro GEMV_32 t, bytes
FUNC rk_gemv_\t
    cmp x0, #1
    b.lt 9f
    lsr x6, x1, #5                      // blocks of a row
    movi v31.16b, #15
    add x2, x2, #2                      // behind the scale of the first block
1:  mov x8, x2
    cmp x0, #2                          // rows that do not exist repeat the last one
    csel x9, x3, xzr, hs
    add x9, x9, x8
    cmp x0, #3
    csel x10, x3, xzr, hs
    add x10, x10, x9
    cmp x0, #4
    csel x11, x3, xzr, hs
    add x11, x11, x10
    mov x12, x4                         // q
    add x13, x4, x6, lsl #5             // dx
    add x7, x13, x6, lsl #2             // bias
    movi v30.2d, #0
    mov x14, x6
    cbz x14, 3f
2:  ldp q0, q1, [x12]
    add x12, x12, #32
    SUMS_\t x8, 4
    SUMS_\t x9, 5
    SUMS_\t x10, 6
    SUMS_\t x11, 7
    ldurh w15, [x8, #-2]
    ldurh w16, [x9, #-2]
    ldurh w17, [x10, #-2]
    ldurh w1, [x11, #-2]
    addp v4.4s, v4.4s, v5.4s
    addp v6.4s, v6.4s, v7.4s
    orr w15, w15, w16, lsl #16
    orr w17, w17, w1, lsl #16
    orr x15, x15, x17, lsl #32
    addp v4.4s, v4.4s, v6.4s
.ifc \t, q4_0
    ld1r {v3.4s}, [x7], #4              // the 8 that every weight has too much
    add v4.4s, v4.4s, v3.4s
.endif
    fmov d5, x15
    ldr s6, [x13], #4
    fcvtl v5.4s, v5.4h
    scvtf v4.4s, v4.4s
    fmul v5.4s, v5.4s, v6.s[0]
    add x8, x8, #\bytes
    add x9, x9, #\bytes
    add x10, x10, #\bytes
    add x11, x11, #\bytes
    fmla v30.4s, v4.4s, v5.4s
    subs x14, x14, #1
    b.ne 2b
3:  subs x0, x0, #4
    b.lo 4f
    str q30, [x5], #16
    add x2, x2, x3, lsl #2
    b.ne 1b
    ret
4:  tbz x0, #1, 5f
    str d30, [x5], #8
    ext v30.16b, v30.16b, v30.16b, #8
5:  tbz x0, #0, 9f
    str s30, [x5]
9:  ret
.endm

GEMV_32 q8_0, 34
GEMV_32 q4_0, 18

// ---- blocks of 256: one row at a time -----------------------------------------------------------------

// x0 m, x1 n, x2 a, x3 stride, x4 act, x5 y
.macro GEMV_256 t, bytes
FUNC rk_gemv_\t
    cmp x0, #1
    b.lt 9f
    lsr x6, x1, #8                      // blocks of a row
    BEGIN_\t
1:  mov x8, x2
    mov x9, x4                          // q
    add x10, x4, x6, lsl #8             // dx
    add x11, x10, x6, lsl #2            // sums of 16
    movi v31.2d, #0
    mov x12, x6
    cbz x12, 3f
2:  BLOCK_\t
    add x8, x8, #\bytes
    add x9, x9, #256
    subs x12, x12, #1
    b.ne 2b
3:  str s31, [x5], #4
    add x2, x2, x3
    subs x0, x0, #1
    b.ne 1b
9:  ret
.endm

// Q4_K. Low halves of 32 bytes are one group of 32 weights, high halves the next one.
// v18, v19 = scales of the groups, v24 = exact sum of scale * q * x
.macro PAIR_OF_GROUPS index, scales, even, odd, op
    ldp q0, q1, [x8, #16 + 32 * \index]
    ldp q2, q3, [x9, #64 * \index]
    ldp q4, q5, [x9, #64 * \index + 32]
    and v6.16b, v0.16b, v30.16b
    and v7.16b, v1.16b, v30.16b
    ushr v0.16b, v0.16b, #4
    ushr v1.16b, v1.16b, #4
    movi v22.2d, #0
    movi v23.2d, #0
    sdot v22.4s, v6.16b, v2.16b
    sdot v23.4s, v0.16b, v4.16b
    sdot v22.4s, v7.16b, v3.16b
    sdot v23.4s, v1.16b, v5.16b
    \op v24.4s, v22.4s, v\scales\().s[\even]
    \op v25.4s, v23.4s, v\scales\().s[\odd]
.endm

.macro BEGIN_q4_k
    movi v30.16b, #15
.endm

// Eight numbers of 6 bits: four in \low, four spread over \high (shifted by \shift) and the
// top bits of \low
.macro SIX_BITS out, low, high, shift
    lsr w16, \high, #\shift
    and w17, \low, #0x3f3f3f3f
    and w16, w16, #0x0f0f0f0f
    lsr \low, \low, #2
    and \low, \low, #0x30303030
    orr w16, w16, \low
    orr x17, x17, x16, lsl #32
    fmov \out, x17
.endm

.macro BLOCK_q4_k
    ldp w13, w14, [x8, #4]
    ldr w15, [x8, #12]
    SIX_BITS d16, w13, w15, 0
    SIX_BITS d17, w14, w15, 4
    ldp q20, q21, [x11]
    add x11, x11, #32
    ushll v16.8h, v16.8b, #0
    ushll v17.8h, v17.8b, #0
    addp v20.8h, v20.8h, v21.8h
    ushll v18.4s, v16.4h, #0
    ushll2 v19.4s, v16.8h, #0
    smull v21.4s, v20.4h, v17.4h
    smlal2 v21.4s, v20.8h, v17.8h       // sum of minimum * sum of x
    PAIR_OF_GROUPS 0, 18, 0, 1, mul
    PAIR_OF_GROUPS 1, 18, 2, 3, mla
    PAIR_OF_GROUPS 2, 19, 0, 1, mla
    PAIR_OF_GROUPS 3, 19, 2, 3, mla
    add v24.4s, v24.4s, v25.4s
    ldr s26, [x8]                       // d, dmin
    ldr s27, [x10], #4
    addp v24.4s, v24.4s, v21.4s
    fcvtl v26.4s, v26.4h
    addp v24.4s, v24.4s, v24.4s
    fmul v26.2s, v26.2s, v27.s[0]
    scvtf v24.2s, v24.2s
    mov s25, v24.s[1]
    fmla s31, s24, v26.s[0]
    fmls s31, s25, v26.s[1]
.endm

// Q6_K. Four runs of 32 weights share 64 + 32 bytes; a group with one scale is one vector
.macro BEGIN_q6_k
    movi v30.16b, #0x3f
    movi v29.4s, #32
.endm

.macro GROUP weights, x, scales, lane
    movi v28.2d, #0
    sdot v28.4s, v\weights\().16b, v\x\().16b
    mla v24.4s, v28.4s, v\scales\().s[\lane]
.endm

// 64 weights: a byte of low halves at \low and at \low + 32, two bits of each run at \high;
// the four vectors belong to x at \at + 32 * run; scales at lanes \lane and \lane + 2 of
// two registers
.macro FOUR_RUNS low, high, at, first, second, lane
    ldr q0, [x8, #\low]
    ldr q1, [x8, #\low + 32]
    ldr q2, [x8, #\high]
    ldr q4, [x9, #\at]
    ldr q5, [x9, #\at + 32]
    ldr q6, [x9, #\at + 64]
    ldr q7, [x9, #\at + 96]
    ushr v3.16b, v2.16b, #2
    mov v16.16b, v0.16b
    mov v17.16b, v1.16b
    sli v16.16b, v2.16b, #4             // run 0: low halves, bits 0 and 1
    sli v17.16b, v3.16b, #4             // run 1: bits 2 and 3
    sri v2.16b, v0.16b, #4              // run 2: high halves, bits 4 and 5
    sri v3.16b, v1.16b, #4              // run 3: bits 6 and 7
    and v16.16b, v16.16b, v30.16b
    and v17.16b, v17.16b, v30.16b
    and v2.16b, v2.16b, v30.16b
    GROUP 16, 4, \first, \lane
    GROUP 17, 5, \first, \lane + 2
    GROUP 2, 6, \second, \lane
    GROUP 3, 7, \second, \lane + 2
.endm

.macro BLOCK_q6_k
    ldr q18, [x8, #192]                 // scales
    ldp q26, q27, [x11]                 // sums of 16
    add x11, x11, #32
    sshll v19.8h, v18.8b, #0
    sshll2 v18.8h, v18.16b, #0
    smull v25.4s, v19.4h, v26.4h
    smlal2 v25.4s, v19.8h, v26.8h
    smlal v25.4s, v18.4h, v27.4h
    smlal2 v25.4s, v18.8h, v27.8h
    sshll v20.4s, v19.4h, #0
    sshll2 v21.4s, v19.8h, #0
    sshll v22.4s, v18.4h, #0
    sshll2 v23.4s, v18.8h, #0
    movi v24.2d, #0
    FOUR_RUNS 0, 128, 0, 20, 21, 0
    FOUR_RUNS 16, 144, 16, 20, 21, 1
    FOUR_RUNS 64, 160, 128, 22, 23, 0
    FOUR_RUNS 80, 176, 144, 22, 23, 1
    mls v24.4s, v25.4s, v29.4s          // the 32 that every weight has too much
    addv s24, v24.4s
    ldr h26, [x8, #208]
    ldr s27, [x10], #4
    fcvt s26, h26
    scvtf s24, s24
    fmul s26, s26, s27
    fmadd s31, s24, s26, s31
.endm

GEMV_256 q4_k, 144
GEMV_256 q6_k, 210

// ---- blocks to f32 ----------------------------------------------------------------------------------------
// 16 bytes in v0 become 16 floats: each byte at the top of a lane, converted with \point bits
// behind the point, times v7; for Q4_K minus v6

.macro FLOATS point, convert, minus=0
    tbl v1.16b, {v0.16b}, v16.16b
    tbl v2.16b, {v0.16b}, v17.16b
    tbl v3.16b, {v0.16b}, v18.16b
    tbl v4.16b, {v0.16b}, v19.16b
    SCALED 1, \point, \convert, \minus
    SCALED 2, \point, \convert, \minus
    SCALED 3, \point, \convert, \minus
    SCALED 4, \point, \convert, \minus
    stp q1, q2, [x1]
    stp q3, q4, [x1, #32]
    add x1, x1, #64
.endm
.macro SCALED r, point, convert, minus
    \convert v\r\().4s, v\r\().4s, #\point
    fmul v\r\().4s, v\r\().4s, v7.4s
.if \minus
    fsub v\r\().4s, v\r\().4s, v6.4s
.endif
.endm

// x0 blocks, x1 out, x2 n
.macro DEQUANT t, block, bytes
FUNC rk_dequant_\t
    subs x2, x2, #\block
    b.lt 9f
    adr x3, Lplaces
    ldp q16, q17, [x3]
    ldp q18, q19, [x3, #32]
    movi v20.16b, #15
    movi v21.16b, #0x88
    movi v22.16b, #0xf0
1:  UNPACK_\t
    add x0, x0, #\bytes
    subs x2, x2, #\block
    b.ge 1b
9:  ret
.endm

.macro UNPACK_q8_0
    ldr h7, [x0]
    fcvt s7, h7
    dup v7.4s, v7.s[0]
    ldur q0, [x0, #2]
    FLOATS 24, scvtf
    ldur q0, [x0, #18]
    FLOATS 24, scvtf
.endm

// q - 8 as a signed number in the upper half of a byte
.macro UNPACK_q4_0
    ldr h7, [x0]
    ldur q5, [x0, #2]
    fcvt s7, h7
    dup v7.4s, v7.s[0]
    eor v5.16b, v5.16b, v21.16b
    shl v0.16b, v5.16b, #4
    FLOATS 28, scvtf
    and v0.16b, v5.16b, v22.16b
    FLOATS 28, scvtf
.endm

.macro UNPACK_q4_k
    ldp w13, w14, [x0, #4]
    ldr w15, [x0, #12]
    SIX_BITS d24, w13, w15, 0
    SIX_BITS d25, w14, w15, 4
    ldr s26, [x0]
    ushll v24.8h, v24.8b, #0
    ushll v25.8h, v25.8b, #0
    fcvtl v26.4s, v26.4h                // d, dmin
    ushll2 v27.4s, v24.8h, #0
    ushll v24.4s, v24.4h, #0
    ushll2 v28.4s, v25.8h, #0
    ushll v25.4s, v25.4h, #0
    ucvtf v24.4s, v24.4s
    ucvtf v27.4s, v27.4s
    ucvtf v25.4s, v25.4s
    ucvtf v28.4s, v28.4s
    fmul v24.4s, v24.4s, v26.s[0]
    fmul v27.4s, v27.4s, v26.s[0]
    fmul v25.4s, v25.4s, v26.s[1]
    fmul v28.4s, v28.4s, v26.s[1]
    UNPACK_PAIR 0, 24, 25, 0
    UNPACK_PAIR 1, 24, 25, 2
    UNPACK_PAIR 2, 27, 28, 0
    UNPACK_PAIR 3, 27, 28, 2
.endm
.macro UNPACK_PAIR index, scales, minima, lane
    ldp q29, q30, [x0, #16 + 32 * \index]
    dup v7.4s, v\scales\().s[\lane]
    dup v6.4s, v\minima\().s[\lane]
    and v0.16b, v29.16b, v20.16b
    FLOATS 24, ucvtf, 1
    and v0.16b, v30.16b, v20.16b
    FLOATS 24, ucvtf, 1
    dup v7.4s, v\scales\().s[\lane + 1]
    dup v6.4s, v\minima\().s[\lane + 1]
    ushr v0.16b, v29.16b, #4
    FLOATS 24, ucvtf, 1
    ushr v0.16b, v30.16b, #4
    FLOATS 24, ucvtf, 1
.endm

// A run of 32 weights: low or high halves at \low, two bits at \high from bit \bit on
.macro UNPACK_q6_k
    ldr h26, [x0, #208]
    fcvt s26, h26
    movi v27.16b, #0x30
    movi v28.16b, #32
    add x5, x0, #192                    // scales
    UNPACK_RUN 0, 0, 0
    UNPACK_RUN 0, 0, 1
    UNPACK_RUN 0, 1, 0
    UNPACK_RUN 0, 1, 1
    UNPACK_RUN 1, 0, 0
    UNPACK_RUN 1, 0, 1
    UNPACK_RUN 1, 1, 0
    UNPACK_RUN 1, 1, 1
.endm
.macro UNPACK_RUN half, upper, second
    UNPACK_16 64 * \half + 32 * \second, 128 + 32 * \half, \upper, \second
    UNPACK_16 64 * \half + 32 * \second + 16, 128 + 32 * \half + 16, \upper, \second
.endm
.macro UNPACK_16 low, high, upper, second
    ldr q0, [x0, #\low]
    ldr q1, [x0, #\high]
.if \upper
    ushr v0.16b, v0.16b, #4
.if \second
    ushr v1.16b, v1.16b, #2
.endif
.else
    and v0.16b, v0.16b, v20.16b
.if \second
    shl v1.16b, v1.16b, #2
.else
    shl v1.16b, v1.16b, #4
.endif
.endif
    and v1.16b, v1.16b, v27.16b
    ldr b7, [x5], #1
    orr v0.16b, v0.16b, v1.16b
    sshll v7.8h, v7.8b, #0
    sub v0.16b, v0.16b, v28.16b
    sshll v7.4s, v7.4h, #0
    scvtf s7, s7
    fmul s7, s7, s26
    dup v7.4s, v7.s[0]
    FLOATS 24, scvtf
.endm

DEQUANT q8_0, 32, 34
DEQUANT q4_0, 32, 18
DEQUANT q4_k, 256, 144
DEQUANT q6_k, 256, 210

.p2align 4
Lplaces:                                // byte i to the top of lane i, zeros below it
.irp i, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15
    .byte 255, 255, 255, \i
.endr
