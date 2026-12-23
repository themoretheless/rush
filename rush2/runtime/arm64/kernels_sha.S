// SHA-256, SHA-384 and SHA-512 (FIPS 180-4) with the instructions for them.
//
//   rk_sha256(p, n, out)                the whole of it: out has 32 bytes
//   rk_sha384(p, n, out)                48 bytes
//   rk_sha512(p, n, out)                64 bytes
// A message in pieces: start, blocks as often as wanted, end.
//   rk_sha256_start(state)              8 words of 32 bits
//   rk_sha256_blocks(state, p, blocks)  blocks of 64 bytes
//   rk_sha256_end(state, p, n, total, out)      the last n < 64 bytes, and the bytes of the
//                                       whole message; the state is used up
//   rk_sha384_start, rk_sha512_start(state)     8 words of 64 bits
//   rk_sha512_blocks(state, p, blocks)  blocks of 128 bytes, for both
//   rk_sha384_end, rk_sha512_end(state, p, n, total, out)       n < 128
// Two messages of the same length side by side take little longer than one:
//   rk_sha256_blocks_2(state, p, state 2, p 2, blocks)
// All of them take the same time for the same lengths, whatever the bytes are.
#include "kernels.inc"

// ---- constants --------------------------------------------------------------------------------------------
// Fractions of the cube roots of the first primes, and of their square roots for the start
.p2align 6
Lsha256_k:
    .long 0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5
    .long 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5
    .long 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3
    .long 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174
    .long 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc
    .long 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da
    .long 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7
    .long 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967
    .long 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13
    .long 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85
    .long 0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3
    .long 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070
    .long 0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5
    .long 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3
    .long 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208
    .long 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
Lsha512_k:
    .quad 0x428a2f98d728ae22, 0x7137449123ef65cd
    .quad 0xb5c0fbcfec4d3b2f, 0xe9b5dba58189dbbc
    .quad 0x3956c25bf348b538, 0x59f111f1b605d019
    .quad 0x923f82a4af194f9b, 0xab1c5ed5da6d8118
    .quad 0xd807aa98a3030242, 0x12835b0145706fbe
    .quad 0x243185be4ee4b28c, 0x550c7dc3d5ffb4e2
    .quad 0x72be5d74f27b896f, 0x80deb1fe3b1696b1
    .quad 0x9bdc06a725c71235, 0xc19bf174cf692694
    .quad 0xe49b69c19ef14ad2, 0xefbe4786384f25e3
    .quad 0x0fc19dc68b8cd5b5, 0x240ca1cc77ac9c65
    .quad 0x2de92c6f592b0275, 0x4a7484aa6ea6e483
    .quad 0x5cb0a9dcbd41fbd4, 0x76f988da831153b5
    .quad 0x983e5152ee66dfab, 0xa831c66d2db43210
    .quad 0xb00327c898fb213f, 0xbf597fc7beef0ee4
    .quad 0xc6e00bf33da88fc2, 0xd5a79147930aa725
    .quad 0x06ca6351e003826f, 0x142929670a0e6e70
    .quad 0x27b70a8546d22ffc, 0x2e1b21385c26c926
    .quad 0x4d2c6dfc5ac42aed, 0x53380d139d95b3df
    .quad 0x650a73548baf63de, 0x766a0abb3c77b2a8
    .quad 0x81c2c92e47edaee6, 0x92722c851482353b
    .quad 0xa2bfe8a14cf10364, 0xa81a664bbc423001
    .quad 0xc24b8b70d0f89791, 0xc76c51a30654be30
    .quad 0xd192e819d6ef5218, 0xd69906245565a910
    .quad 0xf40e35855771202a, 0x106aa07032bbd1b8
    .quad 0x19a4c116b8d2d0c8, 0x1e376c085141ab53
    .quad 0x2748774cdf8eeb99, 0x34b0bcb5e19b48a8
    .quad 0x391c0cb3c5c95a63, 0x4ed8aa4ae3418acb
    .quad 0x5b9cca4f7763e373, 0x682e6ff3d6b2b8a3
    .quad 0x748f82ee5defb2fc, 0x78a5636f43172f60
    .quad 0x84c87814a1f0ab72, 0x8cc702081a6439ec
    .quad 0x90befffa23631e28, 0xa4506cebde82bde9
    .quad 0xbef9a3f7b2c67915, 0xc67178f2e372532b
    .quad 0xca273eceea26619c, 0xd186b8c721c0c207
    .quad 0xeada7dd6cde0eb1e, 0xf57d4f7fee6ed178
    .quad 0x06f067aa72176fba, 0x0a637dc5a2c898a6
    .quad 0x113f9804bef90dae, 0x1b710b35131c471b
    .quad 0x28db77f523047d84, 0x32caab7b40c72493
    .quad 0x3c9ebe0a15c9bebc, 0x431d67c49c100d4c
    .quad 0x4cc5d4becb3e42b6, 0x597f299cfc657e2a
    .quad 0x5fcb6fab3ad6faec, 0x6c44198c4a475817
Lsha256_start:
    .long 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a
    .long 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
Lsha384_start:
    .quad 0xcbbb9d5dc1059ed8, 0x629a292a367cd507
    .quad 0x9159015a3070dd17, 0x152fecd8f70e5939
    .quad 0x67332667ffc00b31, 0x8eb44a8768581511
    .quad 0xdb0c2e0d64f98fa7, 0x47b5481dbefa4fa4
Lsha512_start:
    .quad 0x6a09e667f3bcc908, 0xbb67ae8584caa73b
    .quad 0x3c6ef372fe94f82b, 0xa54ff53a5f1d36f1
    .quad 0x510e527fade682d1, 0x9b05688c2b3e6c1f
    .quad 0x1f83d9abfb41bd6b, 0x5be0cd19137e2179

.macro START name, vectors
FUNC rk_\name\()_start
    adr x1, L\name\()_start
    ldp q0, q1, [x1]
    stp q0, q1, [x0]
    .if \vectors == 4
    ldp q2, q3, [x1, #32]
    stp q2, q3, [x0, #32]
    .endif
    ret
.endm
START sha256, 2
START sha384, 4
START sha512, 4

// ---- SHA-256 ----------------------------------------------------------------------------------------------
// Four rounds: \abcd and \efgh with the words \m0; \t and \s are free. While words are still to
// come, \m0 becomes the four that follow sixteen later
.macro SHA256_ROUNDS k, abcd, efgh, t, s, m0, m1, m2, m3, more=1
    add v\t\().4s, v\m0\().4s, v\k\().4s
    mov v\s\().16b, v\abcd\().16b
    .if \more
    sha256su0 v\m0\().4s, v\m1\().4s
    .endif
    sha256h q\abcd, q\efgh, v\t\().4s
    sha256h2 q\efgh, q\s, v\t\().4s
    .if \more
    sha256su1 v\m0\().4s, v\m2\().4s, v\m3\().4s
    .endif
.endm

.macro SHA256_16 more=1
    ldp q26, q27, [x5], #32
    ldp q28, q29, [x5], #32
    SHA256_ROUNDS 26, 0, 1, 2, 3, 4, 5, 6, 7, \more
    SHA256_ROUNDS 27, 0, 1, 2, 3, 5, 6, 7, 4, \more
    SHA256_ROUNDS 28, 0, 1, 2, 3, 6, 7, 4, 5, \more
    SHA256_ROUNDS 29, 0, 1, 2, 3, 7, 4, 5, 6, \more
.endm

.macro SHA256_LOAD p, m0, m1, m2, m3
    ldp q\m0, q\m1, [\p], #32
    ldp q\m2, q\m3, [\p], #32
    rev32 v\m0\().16b, v\m0\().16b
    rev32 v\m1\().16b, v\m1\().16b
    rev32 v\m2\().16b, v\m2\().16b
    rev32 v\m3\().16b, v\m3\().16b
.endm

FUNC rk_sha256_blocks
    cbz x2, 2f
    ldp q0, q1, [x0]
1:  adr x5, Lsha256_k
    mov v30.16b, v0.16b
    mov v31.16b, v1.16b
    SHA256_LOAD x1, 4, 5, 6, 7
    SHA256_16
    SHA256_16
    SHA256_16
    SHA256_16 0
    add v0.4s, v0.4s, v30.4s
    add v1.4s, v1.4s, v31.4s
    subs x2, x2, #1
    b.ne 1b
    stp q0, q1, [x0]
2:  ret

.macro SHA256_16_TWICE more=1
    ldp q26, q27, [x5], #32
    ldp q28, q29, [x5], #32
    SHA256_ROUNDS 26, 0, 1, 2, 3, 4, 5, 6, 7, \more
    SHA256_ROUNDS 26, 16, 17, 18, 19, 20, 21, 22, 23, \more
    SHA256_ROUNDS 27, 0, 1, 2, 3, 5, 6, 7, 4, \more
    SHA256_ROUNDS 27, 16, 17, 18, 19, 21, 22, 23, 20, \more
    SHA256_ROUNDS 28, 0, 1, 2, 3, 6, 7, 4, 5, \more
    SHA256_ROUNDS 28, 16, 17, 18, 19, 22, 23, 20, 21, \more
    SHA256_ROUNDS 29, 0, 1, 2, 3, 7, 4, 5, 6, \more
    SHA256_ROUNDS 29, 16, 17, 18, 19, 23, 20, 21, 22, \more
.endm

FUNC rk_sha256_blocks_2
    cbz x4, 2f
    ldp q0, q1, [x0]
    ldp q16, q17, [x2]
    mov v30.16b, v0.16b
    mov v31.16b, v1.16b
    mov v24.16b, v16.16b
    mov v25.16b, v17.16b
1:  adr x5, Lsha256_k
    SHA256_LOAD x1, 4, 5, 6, 7
    SHA256_LOAD x3, 20, 21, 22, 23
    SHA256_16_TWICE
    SHA256_16_TWICE
    SHA256_16_TWICE
    SHA256_16_TWICE 0
    add v0.4s, v0.4s, v30.4s
    add v1.4s, v1.4s, v31.4s
    add v16.4s, v16.4s, v24.4s
    add v17.4s, v17.4s, v25.4s
    mov v30.16b, v0.16b
    mov v31.16b, v1.16b
    mov v24.16b, v16.16b
    mov v25.16b, v17.16b
    subs x4, x4, #1
    b.ne 1b
    stp q0, q1, [x0]
    stp q16, q17, [x2]
2:  ret

// ---- SHA-512 ----------------------------------------------------------------------------------------------
// Two rounds with the words \m0. In: \ab \cd \ef \gh, out: ab in \gh, cd in \ab, ef in \t, gh in \ef;
// \cd is free after them
.macro SHA512_ROUNDS k, ab, cd, ef, gh, t, m0, m1, m4, m5, m7, more=1
    add v5.2d, v\m0\().2d, v\k\().2d
    ext v6.16b, v\ef\().16b, v\gh\().16b, #8
    ext v5.16b, v5.16b, v5.16b, #8
    ext v7.16b, v\cd\().16b, v\ef\().16b, #8
    add v\gh\().2d, v\gh\().2d, v5.2d
    .if \more
    ext v5.16b, v\m4\().16b, v\m5\().16b, #8
    sha512su0 v\m0\().2d, v\m1\().2d
    .endif
    sha512h q\gh, q6, v7.2d
    .if \more
    sha512su1 v\m0\().2d, v\m7\().2d, v5.2d
    .endif
    add v\t\().2d, v\cd\().2d, v\gh\().2d
    sha512h2 q\gh, q\cd, v\ab\().2d
.endm

// Ten rounds bring the names of the registers back to where they were. \more = how many of the
// five pairs of words have a successor
.macro SHA512_10 m0, m1, m2, m3, m4, m5, m6, m7, more=5
    ldp q24, q25, [x5], #32
    ldp q26, q27, [x5], #32
    ldr q28, [x5], #16
    SHA512_ROUNDS 24, 0, 1, 2, 3, 4, \m0, \m1, \m4, \m5, \m7, (\more > 0)
    SHA512_ROUNDS 25, 3, 0, 4, 2, 1, \m1, \m2, \m5, \m6, \m0, (\more > 1)
    SHA512_ROUNDS 26, 2, 3, 1, 4, 0, \m2, \m3, \m6, \m7, \m1, (\more > 2)
    SHA512_ROUNDS 27, 4, 2, 0, 1, 3, \m3, \m4, \m7, \m0, \m2, (\more > 3)
    SHA512_ROUNDS 28, 1, 4, 3, 0, 2, \m4, \m5, \m0, \m1, \m3, (\more > 4)
.endm

FUNC rk_sha512_blocks
#ifdef PLAIN_CPU
    UNLESS_FEATURE FEATURE_SHA512, _rk_sha512_plain_blocks
#endif
    cbz x2, 2f
    stp d8, d9, [sp, #-32]!
    stp d10, d11, [sp, #16]
    ldp q8, q9, [x0]
    ldp q10, q11, [x0, #32]
1:  adr x5, Lsha512_k
    ldp q16, q17, [x1], #32
    ldp q18, q19, [x1], #32
    ldp q20, q21, [x1], #32
    ldp q22, q23, [x1], #32
    rev64 v16.16b, v16.16b
    rev64 v17.16b, v17.16b
    rev64 v18.16b, v18.16b
    rev64 v19.16b, v19.16b
    rev64 v20.16b, v20.16b
    rev64 v21.16b, v21.16b
    rev64 v22.16b, v22.16b
    rev64 v23.16b, v23.16b
    mov v0.16b, v8.16b
    mov v1.16b, v9.16b
    mov v2.16b, v10.16b
    mov v3.16b, v11.16b
    SHA512_10 16, 17, 18, 19, 20, 21, 22, 23
    SHA512_10 21, 22, 23, 16, 17, 18, 19, 20
    SHA512_10 18, 19, 20, 21, 22, 23, 16, 17
    SHA512_10 23, 16, 17, 18, 19, 20, 21, 22
    SHA512_10 20, 21, 22, 23, 16, 17, 18, 19
    SHA512_10 17, 18, 19, 20, 21, 22, 23, 16
    SHA512_10 22, 23, 16, 17, 18, 19, 20, 21, 2
    SHA512_10 19, 20, 21, 22, 23, 16, 17, 18, 0
    add v8.2d, v8.2d, v0.2d
    add v9.2d, v9.2d, v1.2d
    add v10.2d, v10.2d, v2.2d
    add v11.2d, v11.2d, v3.2d
    subs x2, x2, #1
    b.ne 1b
    stp q8, q9, [x0]
    stp q10, q11, [x0, #32]
    ldp d10, d11, [sp, #16]
    ldp d8, d9, [sp], #32
2:  ret

// The same without special instructions, for processors of ARMv8.2 that do not have them. x5 = constants, x6 = end of
// them, x8 = the word of this round; the last 16 words are at sp
.macro PLAIN_ROUND a, b, c, d, e, f, g, h, i, later
    .if \later
    ldr x8, [sp, #8 * \i]
    ldr x9, [sp, #8 * ((\i + 1) & 15)]
    ldr x10, [sp, #8 * ((\i + 9) & 15)]
    ldr x11, [sp, #8 * ((\i + 14) & 15)]
    add x8, x8, x10
    ror x12, x9, #1
    eor x12, x12, x9, ror #8
    eor x12, x12, x9, lsr #7
    add x8, x8, x12
    ror x12, x11, #19
    eor x12, x12, x11, ror #61
    eor x12, x12, x11, lsr #6
    add x8, x8, x12
    .else
    ldr x8, [x1], #8
    rev x8, x8
    .endif
    str x8, [sp, #8 * \i]
    ldr x9, [x5], #8
    add \h, \h, x8
    add \h, \h, x9
    ror x9, \e, #14
    eor x9, x9, \e, ror #18
    eor x9, x9, \e, ror #41
    add \h, \h, x9
    and x9, \e, \f
    bic x10, \g, \e
    add \h, \h, x9
    add \h, \h, x10
    add \d, \d, \h
    ror x9, \a, #28
    eor x9, x9, \a, ror #34
    eor x9, x9, \a, ror #39
    add \h, \h, x9
    eor x9, \a, \b
    and x9, x9, \c
    and x10, \a, \b
    add \h, \h, x9
    add \h, \h, x10
.endm
.macro PLAIN_8 i, later
    PLAIN_ROUND x19, x20, x21, x22, x23, x24, x25, x26, \i, \later
    PLAIN_ROUND x26, x19, x20, x21, x22, x23, x24, x25, (\i + 1), \later
    PLAIN_ROUND x25, x26, x19, x20, x21, x22, x23, x24, (\i + 2), \later
    PLAIN_ROUND x24, x25, x26, x19, x20, x21, x22, x23, (\i + 3), \later
    PLAIN_ROUND x23, x24, x25, x26, x19, x20, x21, x22, (\i + 4), \later
    PLAIN_ROUND x22, x23, x24, x25, x26, x19, x20, x21, (\i + 5), \later
    PLAIN_ROUND x21, x22, x23, x24, x25, x26, x19, x20, (\i + 6), \later
    PLAIN_ROUND x20, x21, x22, x23, x24, x25, x26, x19, (\i + 7), \later
.endm

FUNC rk_sha512_plain_blocks
    cbz x2, 3f
    sub sp, sp, #240
    stp x19, x20, [sp, #128]
    stp x21, x22, [sp, #144]
    stp x23, x24, [sp, #160]
    stp x25, x26, [sp, #176]
    stp x6, x8, [sp, #192]              // the routines of this file rely on these, as the version above leaves them alone
    stp x9, x10, [sp, #208]
    stp x11, x12, [sp, #224]
    ldp x19, x20, [x0]
    ldp x21, x22, [x0, #16]
    ldp x23, x24, [x0, #32]
    ldp x25, x26, [x0, #48]
1:  adr x5, Lsha512_k
    add x6, x5, #640
    PLAIN_8 0, 0
    PLAIN_8 8, 0
2:  PLAIN_8 0, 1
    PLAIN_8 8, 1
    cmp x5, x6
    b.ne 2b
    ldp x9, x10, [x0]
    ldp x11, x12, [x0, #16]
    add x19, x19, x9
    add x20, x20, x10
    add x21, x21, x11
    add x22, x22, x12
    ldp x9, x10, [x0, #32]
    ldp x11, x12, [x0, #48]
    add x23, x23, x9
    add x24, x24, x10
    add x25, x25, x11
    add x26, x26, x12
    stp x19, x20, [x0]
    stp x21, x22, [x0, #16]
    stp x23, x24, [x0, #32]
    stp x25, x26, [x0, #48]
    subs x2, x2, #1
    b.ne 1b
    movi v0.16b, #0                     // nothing of the message stays on the stack
    stp q0, q0, [sp]
    stp q0, q0, [sp, #32]
    stp q0, q0, [sp, #64]
    stp q0, q0, [sp, #96]
    ldp x21, x22, [sp, #144]
    ldp x23, x24, [sp, #160]
    ldp x25, x26, [sp, #176]
    ldp x19, x20, [sp, #128]
    ldp x6, x8, [sp, #192]
    ldp x9, x10, [sp, #208]
    ldp x11, x12, [sp, #224]
    add sp, sp, #240
3:  ret

// ---- the end of a message ------------------------------------------------------------------------------------
// One or two blocks on the stack: the rest, 0x80, zeros, the number of bits as a big-endian
// number of \block / 8 bytes; its upper half stays zero for SHA-512
.macro END name, blocks, block, shift, words, out
FUNC rk_\name\()_end
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    sub sp, sp, #2 * \block
    mov x10, x4
    mov x11, x3
    movi v0.16b, #0
    .irp at, 0, 32, 64, 96
    stp q0, q0, [sp, #\at]
    .endr
    .if \block == 128
    .irp at, 128, 160, 192, 224
    stp q0, q0, [sp, #\at]
    .endr
    .endif
    mov x7, x2
    mov x6, x1
    mov x5, sp
    .if \block == 128
    cmp x7, #64
    b.lo 1f
    ldp q0, q1, [x6], #32
    ldp q2, q3, [x6], #32
    stp q0, q1, [x5], #32
    stp q2, q3, [x5], #32
    sub x7, x7, #64
    .endif
1:  bl _rk_copy_below_64
    mov w9, #0x80
    strb w9, [sp, x2]
    cmp x2, #\block - \block / 8
    mov x9, #1
    cinc x2, x9, hs                     // blocks
    lsl x9, x2, #\shift
    add x9, sp, x9
    lsl x11, x11, #3
    rev x11, x11
    str x11, [x9, #-8]
    mov x1, sp
    bl _\blocks
    // The digest, and nothing of the message stays on the stack
    ldp q0, q1, [x0]
    .if \words == 4
    ldp q2, q3, [x0, #32]
    .endif
    .if \block == 64
    rev32 v0.16b, v0.16b
    rev32 v1.16b, v1.16b
    .else
    rev64 v0.16b, v0.16b
    rev64 v1.16b, v1.16b
    rev64 v2.16b, v2.16b
    rev64 v3.16b, v3.16b
    .endif
    stp q0, q1, [x10]
    .if \out == 48
    str q2, [x10, #32]
    .elseif \out == 64
    stp q2, q3, [x10, #32]
    .endif
    movi v0.16b, #0
    .irp at, 0, 32, 64, 96
    stp q0, q0, [sp, #\at]
    .endr
    .if \block == 128
    .irp at, 128, 160, 192, 224
    stp q0, q0, [sp, #\at]
    .endr
    .endif
    mov sp, x29
    ldp x29, x30, [sp], #16
    ret
.endm
END sha256, rk_sha256_blocks, 64, 6, 2, 32
END sha384, rk_sha512_blocks, 128, 7, 4, 48
END sha512, rk_sha512_blocks, 128, 7, 4, 64

// The whole message at once
.macro WHOLE name, blocks, block, shift
FUNC rk_\name
    stp x29, x30, [sp, #-112]!
    mov x29, sp
    stp x0, x1, [sp, #16]
    str x2, [sp, #32]
    add x0, sp, #48
    bl _rk_\name\()_start
    ldp x1, x2, [sp, #16]
    lsr x2, x2, #\shift
    bl _\blocks
    ldp x5, x3, [sp, #16]
    ldr x4, [sp, #32]
    and x2, x3, #\block - 1
    sub x1, x3, x2
    add x1, x5, x1
    bl _rk_\name\()_end
    movi v0.16b, #0                     // x0 = state still
    stp q0, q0, [x0]
    stp q0, q0, [x0, #32]
    ldp x29, x30, [sp], #112
    ret
.endm
WHOLE sha256, rk_sha256_blocks, 64, 6
WHOLE sha384, rk_sha512_blocks, 128, 7
WHOLE sha512, rk_sha512_blocks, 128, 7
