// Checksums against accidents, not against attackers.
//
//   rk_crc32(crc, p, n) -> crc          that of zip, gzip, png and Ethernet
//   rk_crc32c(crc, p, n) -> crc         polynomial of Castagnoli: iSCSI, ext4, databases
//   rk_adler32(adler, p, n) -> adler    that of zlib streams
//        The start is 0 for the first two and 1 for the last; the result of one piece is the
//        start of the next
//   rk_crc32_combine(crc of a, crc of b, bytes of b) -> crc of a followed by b
//   rk_crc32c_combine, rk_adler32_combine: the same, for pieces done by several threads
#include "kernels.inc"
.arch_extension crc

// ---- cyclic codes ----------------------------------------------------------------------------------------
// Gopal and others, "Fast CRC computation for generic polynomials using PCLMULQDQ" (2009): 16
// bytes times x^d modulo the polynomial can be added to the 16 bytes that lie d bits behind.
// A pmull and the eor behind it are one operation of the processor when they have the same
// destination, so a step costs two operations and 6 cycles of latency: twelve lanes.
// Constants: tools/kernels/crc_constants.py
.p2align 4
Lfold_crc32:
    .quad 0x1821d8bc0, 0x12e958ac4    // 1536 bits
    .quad 0x154442bd4, 0x1c6e41596    // 512 bits
    .quad 0x03db1ecdc, 0x174359406    // 384 bits
    .quad 0x0f1da05aa, 0x15a546366    // 256 bits
    .quad 0x1751997d0, 0x0ccaa009e    // 128 bits
    .quad 0x3f036dc2                 // one byte, for combining
Lfold_crc32c:
    .quad 0x0a87ab8a8, 0x0ab7aff2a    // 1536 bits
    .quad 0x0740eef02, 0x09e4addf8    // 512 bits
    .quad 0x01c291d04, 0x1d82c63da    // 384 bits
    .quad 0x1384aa63a, 0x0ba4fc28e    // 256 bits
    .quad 0x0f20c0dfe, 0x14cd00bd6    // 128 bits
    .quad 0xbf818109                 // one byte, for combining

.set FOLD_1536, 0                       // offsets in these tables
.set FOLD_512, 16
.set FOLD_384, 32
.set FOLD_256, 48
.set FOLD_128, 64
.set ONE_BYTE, 80

// x = x * k + next
.macro FOLD x, next, k
    pmull v24.1q, v\x\().1d, v\k\().1d
    eor v24.16b, v24.16b, v\next\().16b
    pmull2 v\x\().1q, v\x\().2d, v\k\().2d
    eor v\x\().16b, v\x\().16b, v24.16b
.endm

.macro FOLD_4 a, b, c, d, k
    ldp q20, q21, [x1], #32
    ldp q22, q23, [x1], #32
    FOLD \a, 20, \k
    FOLD \b, 21, \k
    FOLD \c, 22, \k
    FOLD \d, 23, \k
.endm

.macro CRC name, letter
FUNC rk_\name
    mvn w0, w0
    subs x2, x2, #64
    b.lo 5f
    adr x3, Lfold_\name
    ldp q0, q1, [x1], #32
    ldp q2, q3, [x1], #32
    fmov s24, w0
    eor v0.16b, v0.16b, v24.16b
    ldr q30, [x3, #FOLD_512]
    subs x2, x2, #384 - 64              // twelve lanes from two rounds on
    b.lo 2f
    ldp q4, q5, [x1], #32
    ldp q6, q7, [x1], #32
    ldp q16, q17, [x1], #32
    ldp q18, q19, [x1], #32
    ldr q31, [x3, #FOLD_1536]
1:  FOLD_4 0, 1, 2, 3, 31
    FOLD_4 4, 5, 6, 7, 31
    FOLD_4 16, 17, 18, 19, 31
    subs x2, x2, #192
    b.hs 1b
    FOLD 0, 4, 30                       // to four lanes
    FOLD 1, 5, 30
    FOLD 2, 6, 30
    FOLD 3, 7, 30
    FOLD 0, 16, 30
    FOLD 1, 17, 30
    FOLD 2, 18, 30
    FOLD 3, 19, 30
    adds x2, x2, #192 - 64              // bytes left - 64
    b.hs 3f
    b 4f
2:  adds x2, x2, #384 - 64 - 64
    b.lo 4f
3:  FOLD_4 0, 1, 2, 3, 30
    subs x2, x2, #64
    b.hs 3b
4:  ldp q28, q29, [x3, #FOLD_384]       // to one lane, the products side by side
    ldr q27, [x3, #FOLD_128]
    pmull v20.1q, v0.1d, v28.1d
    eor v20.16b, v20.16b, v3.16b
    pmull2 v21.1q, v0.2d, v28.2d
    pmull v22.1q, v1.1d, v29.1d
    eor v22.16b, v22.16b, v21.16b
    pmull2 v23.1q, v1.2d, v29.2d
    pmull v24.1q, v2.1d, v27.1d
    eor v24.16b, v24.16b, v23.16b
    pmull2 v25.1q, v2.2d, v27.2d
    eor v25.16b, v25.16b, v20.16b
    XOR3 v0.16b, v22.16b, v24.16b, v25.16b
    fmov x4, d0
    mov x5, v0.d[1]
    crc32\letter\()x w0, wzr, x4
    crc32\letter\()x w0, w0, x5
5:  adds x2, x2, #64 - 8                // fewer than 64 bytes
    b.lo 7f
6:  ldr x4, [x1], #8
    crc32\letter\()x w0, w0, x4
    subs x2, x2, #8
    b.hs 6b
7:  tbz x2, #2, 8f
    ldr w4, [x1], #4
    crc32\letter\()w w0, w0, w4
8:  tbz x2, #1, 9f
    ldrh w4, [x1], #2
    crc32\letter\()h w0, w0, w4
9:  tbz x2, #0, 10f
    ldrb w4, [x1]
    crc32\letter\()b w0, w0, w4
10: mvn w0, w0
    ret

// crc of a times x^(8 bytes of b), by squaring
FUNC rk_\name\()_combine
    mov w0, w0
    cbz x2, 4f
    adr x3, Lfold_\name
    ldr d1, [x3, #ONE_BYTE]
    fmov d0, x0
1:  tbz x2, #0, 2f
    pmull v0.1q, v0.1d, v1.1d
    fmov x4, d0
    crc32\letter\()x w4, wzr, x4
    fmov d0, x4
2:  lsr x2, x2, #1
    cbz x2, 3f
    pmull v1.1q, v1.1d, v1.1d
    fmov x5, d1
    crc32\letter\()x w5, wzr, x5
    fmov d1, x5
    b 1b
3:  fmov w0, s0
4:  eor w0, w0, w1
    ret
.endm

CRC crc32
CRC crc32c, c

// ---- Adler-32 ---------------------------------------------------------------------------------------------
// Two sums modulo 65521: a = 1 + all bytes, b = the sum of all values of a. Over k more bytes b
// grows by k a and by every byte times the number of bytes from it to the end.
.p2align 4
Lweights:
    .set weight, 128
    .rept 128
    .byte weight
    .set weight, weight - 1
    .endr
.set WEIGHTS_16, 112                    // where the weights 16 to 1 stand

.set MODULUS, 65521
.set ROUNDS, 512                        // of 128 bytes before a sum could leave 32 bits

// The sums of this round are chains of their own, so rounds overlap
.macro ADD_PAIR w0, w1
    ldp q0, q1, [x1], #32
    udot v2.4s, v0.16b, v24.16b
    udot v3.4s, v0.16b, v\w0\().16b
    udot v2.4s, v1.16b, v24.16b
    udot v3.4s, v1.16b, v\w1\().16b
.endm

.macro START_SUMS
    movi v25.4s, #0                     // bytes
    movi v26.4s, #0                     // sum of v25 before every round
    movi v27.4s, #0                     // weighted bytes
.endm

// v2, v3 = bytes and weighted bytes of one round
.macro END_ROUND
    add v26.4s, v26.4s, v25.4s
    add v25.4s, v25.4s, v2.4s
    add v27.4s, v27.4s, v3.4s
.endm

// a in x4 and b in x5 after rounds of 2^shift bytes, x9 bytes in all
.macro END_SUMS shift
    madd x5, x4, x9, x5
    uaddlv d0, v26.4s
    uaddlv d1, v27.4s
    uaddlv d2, v25.4s
    fmov x10, d0
    fmov x11, d1
    fmov x12, d2
    add x5, x5, x10, lsl #\shift
    add x5, x5, x11
    add x4, x4, x12
    REMAINDER x4
    REMAINDER x5
.endm

.macro REMAINDER x
    udiv x10, \x, x6
    msub \x, x10, x6, \x
.endm

FUNC rk_adler32
    and x4, x0, #0xffff
    ubfx x5, x0, #16, #16
    mov w6, #MODULUS
    cmp x2, #16
    b.lo 6f
    adr x3, Lweights
    ldr q23, [x3, #WEIGHTS_16]
    movi v24.16b, #1
    lsr x8, x2, #7
    cbz x8, 3f
    ldp q16, q17, [x3]
    ldp q18, q19, [x3, #32]
    ldp q20, q21, [x3, #64]
    ldr q22, [x3, #96]
    mov w13, #ROUNDS
1:  cmp x8, x13
    csel x7, x8, x13, lo
    sub x8, x8, x7
    lsl x9, x7, #7
    START_SUMS
2:  movi v2.4s, #0
    movi v3.4s, #0
    ADD_PAIR 16, 17
    ADD_PAIR 18, 19
    ADD_PAIR 20, 21
    ADD_PAIR 22, 23
    END_ROUND
    subs x7, x7, #1
    b.ne 2b
    END_SUMS 7
    cbnz x8, 1b
    and x2, x2, #127
3:  lsr x7, x2, #4
    cbz x7, 5f
    and x9, x2, #0x70
    START_SUMS
4:  movi v2.4s, #0
    movi v3.4s, #0
    ldr q0, [x1], #16
    udot v2.4s, v0.16b, v24.16b
    udot v3.4s, v0.16b, v23.16b
    END_ROUND
    subs x7, x7, #1
    b.ne 4b
    END_SUMS 4
5:  ands x2, x2, #15
    b.eq 9f
    // The last 16 bytes again; those already counted become 0
    add x1, x1, x2
    ldur q0, [x1, #-16]
    dup v1.16b, w2
    cmhs v1.16b, v1.16b, v23.16b
    and v0.16b, v0.16b, v1.16b
    movi v2.4s, #0
    movi v3.4s, #0
    udot v2.4s, v0.16b, v24.16b
    udot v3.4s, v0.16b, v23.16b
    madd x5, x4, x2, x5
    addv s2, v2.4s
    addv s3, v3.4s
    fmov w7, s2
    fmov w8, s3
    add x4, x4, x7
    add x5, x5, x8
    b 8f
6:  cbz x2, 9f
7:  ldrb w7, [x1], #1
    add x4, x4, x7
    add x5, x5, x4
    subs x2, x2, #1
    b.ne 7b
8:  REMAINDER x4
    REMAINDER x5
9:  orr w0, w4, w5, lsl #16
    ret

FUNC rk_adler32_combine
    mov w6, #MODULUS
    and x4, x0, #0xffff
    ubfx x5, x0, #16, #16
    and x7, x1, #0xffff
    ubfx x8, x1, #16, #16
    REMAINDER x2
    add x5, x5, x8
    add x4, x4, x6
    sub x4, x4, #1                      // a - 1, not below 0
    madd x5, x4, x2, x5
    add x4, x4, x7
    REMAINDER x4
    REMAINDER x5
    orr w0, w4, w5, lsl #16
    ret
