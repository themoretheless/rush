// AES (FIPS 197) and its counter modes with the instructions for them. No branch and no address
// depends on keys or texts, only on their lengths.
//
//   rk_aes_expand(key, bytes, schedule) -> rounds, 0 when bytes is not 16, 24 or 32
//                                         the schedule has 240 bytes
//   rk_aes_encrypt(schedule, rounds, p, out, blocks)    every block of 16 bytes for itself
//   rk_aes_invert(schedule, rounds, inverse)            the schedule for decrypting
//   rk_aes_decrypt(inverse, rounds, p, out, blocks)
//   rk_aes_ctr(schedule, rounds, counter, p, out, n)    encrypts and decrypts. The counter is a
//                                         big-endian number of 16 bytes; it moves on by the
//                                         blocks that were begun
// Galois counter mode (NIST SP 800-38D) with nonces of 12 bytes and tags of 16:
//   rk_gcm_start(key, bytes, context) -> rounds, 0 for a wrong key size; 512 bytes, aligned to 16
//   rk_gcm_seal(context, nonce, extra, extra bytes, p, n, out, tag) -> 1, 0 when n is above
//                                         2^36 - 32: then nothing was done
//   rk_gcm_open(context, nonce, extra, extra bytes, p, n, out, tag) -> 1 when the tag is right;
//                                         otherwise 0, and out is all zeros
//   rk_ghash(context, state, p, n)        the hash of the mode for texts in pieces: state 16
//                                         bytes, zeros at the start; n is filled up to 16
// out may be p itself; other overlaps are not allowed. A nonce must never serve twice.
#include "kernels.inc"

.set GCM_ROUNDS, 240                    // context: schedule, rounds, powers of the hash key
.set GCM_POWERS, 256

// On the stack of the modes: eight blocks of the stream, and for GCM two registers and the
// block that covers the tag
.set STREAM_BYTES, 128
.set PIECE, 128
.set TAG_COVER, 144

.p2align 4
Lnumbers:                               // of blocks, as big-endian counters
    .byte 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
    .byte 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1
    .byte 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2
    .byte 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3
    .byte 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 4
    .byte 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 5
    .byte 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 6
    .byte 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 7

// ---- keys ----------------------------------------------------------------------------------------------------
// The S-box on the four bytes of \w: with four equal columns the shift of the rows does nothing
.macro SUBSTITUTE w
    dup v0.4s, \w
    aese v0.16b, v1.16b
    fmov \w, s0
.endm

FUNC rk_aes_expand
    sub x3, x1, #16
    ror x3, x3, #3
    cmp x3, #2                          // 16, 24 or 32
    b.hi 9f
    lsr w3, w1, #2                      // words of the key
    add w4, w3, #6                      // rounds
    mov x5, x2
    mov x6, x3
1:  ldr w7, [x0], #4
    str w7, [x5], #4
    subs x6, x6, #1
    b.ne 1b
    movi v1.16b, #0
    add w8, w4, #1
    lsl w8, w8, #2
    sub w8, w8, w3                      // words to come
    mov w9, #1                          // constant of the round
    mov w10, #0                         // number of the word modulo those of the key
2:  cbnz w10, 3f
    ror w7, w7, #8
    SUBSTITUTE w7
    eor w7, w7, w9
    lsl w9, w9, #1
    tbz w9, #8, 4f
    mov w9, #0x1b
    b 4f
3:  cmp w3, #8
    ccmp w10, #4, #0, eq
    b.ne 4f
    SUBSTITUTE w7
4:  ldr w11, [x2], #4
    eor w7, w7, w11
    str w7, [x5], #4
    add w10, w10, #1
    cmp w10, w3
    csel w10, wzr, w10, eq
    subs w8, w8, #1
    b.ne 2b
    mov w0, w4
    ret
9:  mov w0, #0
    ret

FUNC rk_aes_invert
    add x3, x0, w1, uxtw #4
    ldr q0, [x3], #-16
    str q0, [x2], #16
    sub w1, w1, #1
1:  ldr q0, [x3], #-16
    aesimc v0.16b, v0.16b
    str q0, [x2], #16
    subs w1, w1, #1
    b.ne 1b
    ldr q0, [x3]
    str q0, [x2]
    ret

// ---- rounds ----------------------------------------------------------------------------------------------------
// The first key in v30, one to four more in v26..v29 where there are more than ten rounds, the
// other nine in v16..v24 and the last in v25. The number of rounds is in w1. Uses x17
.macro LOAD_KEYS schedule
    add x17, \schedule, w1, uxtw #4
    ldr q30, [\schedule]
    ldp q26, q27, [\schedule, #16]
    ldp q28, q29, [\schedule, #48]
    ldur q16, [x17, #-144]
    ldp q17, q18, [x17, #-128]
    ldp q19, q20, [x17, #-96]
    ldp q21, q22, [x17, #-64]
    ldp q23, q24, [x17, #-32]
    ldr q25, [x17]
.endm

// The two instructions of a round are one operation when they stand side by side
.macro ROUND x, key, step, mix
    \step v\x\().16b, v\key\().16b
    \mix v\x\().16b, v\x\().16b
.endm
.macro LAST_ROUND x, step
    \step v\x\().16b, v24.16b
.endm
.macro ADD_LAST_KEY x
    eor v\x\().16b, v\x\().16b, v25.16b
.endm

.macro ALL_8 what
    .irp x, 0, 1, 2, 3, 4, 5, 6, 7
    \what \x
    .endr
.endm
.macro ROUND_8 key, step, mix
    .irp x, 0, 1, 2, 3, 4, 5, 6, 7
    ROUND \x, \key, \step, \mix
    .endr
.endm
.macro LAST_8 step
    .irp x, 0, 1, 2, 3, 4, 5, 6, 7
    LAST_ROUND \x, \step
    .endr
.endm

// All rounds of \each blocks but the addition of the last key
.macro ROUNDS each, step=aese, mix=aesmc
    ROUND_\each 30, \step, \mix
    tbz w1, #2, 77f                     // ten rounds
    ROUND_\each 26, \step, \mix
    ROUND_\each 27, \step, \mix
    tbz w1, #1, 77f                     // twelve
    ROUND_\each 28, \step, \mix
    ROUND_\each 29, \step, \mix
77:
    .irp key, 16, 17, 18, 19, 20, 21, 22, 23
    ROUND_\each \key, \step, \mix
    .endr
    LAST_\each \step
.endm
.macro ROUND_1 key, step, mix
    ROUND 0, \key, \step, \mix
.endm
.macro LAST_1 step
    LAST_ROUND 0, \step
.endm

.macro BLOCKS name, step, mix
FUNC rk_aes_\name
    LOAD_KEYS x0
    subs x4, x4, #8
    b.lo 2f
1:  ldp q0, q1, [x2]
    ldp q2, q3, [x2, #32]
    ldp q4, q5, [x2, #64]
    ldp q6, q7, [x2, #96]
    add x2, x2, #128
    ROUNDS 8, \step, \mix
    ALL_8 ADD_LAST_KEY
    stp q0, q1, [x3]
    stp q2, q3, [x3, #32]
    stp q4, q5, [x3, #64]
    stp q6, q7, [x3, #96]
    add x3, x3, #128
    subs x4, x4, #8
    b.hs 1b
2:  adds x4, x4, #8
    b.eq 4f
3:  ldr q0, [x2], #16
    ROUNDS 1, \step, \mix
    eor v0.16b, v0.16b, v25.16b
    str q0, [x3], #16
    subs x4, x4, #1
    b.ne 3b
4:  ret
.endm
BLOCKS encrypt, aese, aesmc
BLOCKS decrypt, aesd, aesimc

// ---- counter mode -------------------------------------------------------------------------------------------------
// Eight blocks always start at a multiple of eight. So the counters differ from the first one in
// bits that are zero there, the first round can add it together with the first key, and making
// the counters costs nothing: v30 = first key ^ first counter, the texts start as 0 to 7.
.macro LOAD_NUMBERS from
    ldp q0, q1, [\from]
    ldp q2, q3, [\from, #32]
    ldp q4, q5, [\from, #64]
    ldp q6, q7, [\from, #96]
.endm

// Eight blocks of the stream to the stack
.macro STREAM_TO_STACK
    ALL_8 ADD_LAST_KEY
    stp q0, q1, [sp]
    stp q2, q3, [sp, #32]
    stp q4, q5, [sp, #64]
    stp q6, q7, [sp, #96]
.endm

LOCAL Lrounds_8
    ROUNDS 8
    ret

.macro CLEAR_STACK
    movi v0.16b, #0
    stp q0, q0, [sp]
    stp q0, q0, [sp, #32]
    stp q0, q0, [sp, #64]
    stp q0, q0, [sp, #96]
.endm

// x7 bytes from x3 to x4 with the stream at x10; moves all of them on. Uses x14, x15, v0, v1
LOCAL Ladd_stream
    subs x7, x7, #16
    b.lo 2f
1:  ldr q0, [x3], #16
    ldr q1, [x10], #16
    eor v0.16b, v0.16b, v1.16b
    str q0, [x4], #16
    subs x7, x7, #16
    b.hs 1b
2:  adds x7, x7, #16
    b.eq 4f
3:  ldrb w14, [x3], #1
    ldrb w15, [x10], #1
    eor w14, w14, w15
    strb w14, [x4], #1
    subs x7, x7, #1
    b.ne 3b
4:  ret

.macro ADD_TEXT x
    ldr q31, [x3], #16
    XOR3 v\x\().16b, v\x\().16b, v25.16b, v31.16b
.endm

FUNC rk_aes_ctr
    cbz x5, 9f
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    sub sp, sp, #STREAM_BYTES
    LOAD_KEYS x0
    ldp x11, x12, [x2]
    rev x11, x11
    rev x12, x12                        // counter x11:x12
    add x6, x5, #15
    lsr x6, x6, #4
    adds x6, x12, x6
    cinc x7, x11, hs
    rev x6, x6
    rev x7, x7
    stp x7, x6, [x2]
    fmov x13, d30                       // first key
    mov x16, v30.d[1]
    adr x9, Lnumbers
    and x6, x12, #7
    and x12, x12, #~7
1:  rev x7, x11
    eor x7, x7, x13
    mov v30.d[0], x7
2:  rev x7, x12
    eor x7, x7, x16
    mov v30.d[1], x7
    LOAD_NUMBERS x9
    ROUNDS 8
    cbnz x6, 4f
    cmp x5, #128
    b.lo 4f
    ALL_8 ADD_TEXT
    stp q0, q1, [x4]
    stp q2, q3, [x4, #32]
    stp q4, q5, [x4, #64]
    stp q6, q7, [x4, #96]
    add x4, x4, #128
    sub x5, x5, #128
3:  cbz x5, 8f
    adds x12, x12, #8
    cinc x11, x11, hs
    b.hs 1b
    b 2b
    // A part of the eight blocks, from the x6th on
4:  STREAM_TO_STACK
    add x10, sp, x6, lsl #4
    mov x7, #8
    sub x7, x7, x6
    lsl x7, x7, #4
    cmp x5, x7
    csel x7, x5, x7, lo
    sub x5, x5, x7
    mov x6, #0
    bl Ladd_stream
    b 3b
8:  CLEAR_STACK
    mov sp, x29
    ldp x29, x30, [sp], #16
9:  ret

// ---- the hash of the Galois counter mode --------------------------------------------------------------------------------
// Numbers are polynomials modulo x^128 + x^7 + x^2 + x + 1. With the bits of every byte turned
// round, bit 0 of the first byte is x^0, as pmull wants it. Eight blocks are multiplied by the
// eighth to the first power of the key and reduced once.
// The table holds pairs from the eighth power down: the power, and it with its halves swapped.
// The state is in v8, the constant of the polynomial in v31.

// Products of block \x with v11 and v12 to the sums low \l, high \h, middle \a and \b. The new
// sums are in \f \l \h \a and \b is free: a pmull and the eor behind it are one operation only
// when they have the same destination
.macro PRODUCT x, l, h, a, b, f
    pmull v\f\().1q, v\x\().1d, v11.1d
    eor v\f\().16b, v\f\().16b, v\l\().16b
    pmull2 v\l\().1q, v\x\().2d, v11.2d
    eor v\l\().16b, v\l\().16b, v\h\().16b
    pmull v\h\().1q, v\x\().1d, v12.1d
    eor v\h\().16b, v\h\().16b, v\a\().16b
    pmull2 v\a\().1q, v\x\().2d, v12.2d
    eor v\a\().16b, v\a\().16b, v\b\().16b
.endm

// v8 = the sums modulo the polynomial; \t is free
.macro REDUCE l, h, a, b, t
    eor v\a\().16b, v\a\().16b, v\b\().16b
    pmull2 v\t\().1q, v\h\().2d, v31.2d
    eor v\t\().16b, v\t\().16b, v\a\().16b
    pmull v\h\().1q, v\h\().1d, v31.1d
    eor v\h\().16b, v\h\().16b, v\l\().16b
    pmull2 v8.1q, v\t\().2d, v31.2d
    eor v8.16b, v8.16b, v\h\().16b
    movi v\a\().16b, #0
    ext v\t\().16b, v\a\().16b, v\t\().16b, #8
    eor v8.16b, v8.16b, v\t\().16b
.endm

// The blocks v0..v7; the one that needs the state of before comes last
.macro HASH_8 powers
    ldp q11, q12, [\powers, #32]
    pmull v9.1q, v1.1d, v11.1d
    pmull2 v10.1q, v1.2d, v11.2d
    pmull v13.1q, v1.1d, v12.1d
    pmull2 v14.1q, v1.2d, v12.2d
    ldp q11, q12, [\powers, #64]
    PRODUCT 2, 9, 10, 13, 14, 15
    ldp q11, q12, [\powers, #96]
    PRODUCT 3, 15, 9, 10, 13, 14
    ldp q11, q12, [\powers, #128]
    PRODUCT 4, 14, 15, 9, 10, 13
    ldp q11, q12, [\powers, #160]
    PRODUCT 5, 13, 14, 15, 9, 10
    ldp q11, q12, [\powers, #192]
    PRODUCT 6, 10, 13, 14, 15, 9
    ldp q11, q12, [\powers, #224]
    PRODUCT 7, 9, 10, 13, 14, 15
    ldp q11, q12, [\powers]
    eor v0.16b, v0.16b, v8.16b
    PRODUCT 0, 15, 9, 10, 13, 14
    REDUCE 14, 15, 9, 10, 13
.endm

.macro TURN_BITS x
    rbit v\x\().16b, v\x\().16b
.endm

// x11 bytes at x10 into v8, powers at x27. Uses x12..x17, v0..v15
LOCAL Lhash
    subs x11, x11, #128
    b.lo 2f
1:  LOAD_NUMBERS x10
    add x10, x10, #128
    ALL_8 TURN_BITS
    HASH_8 x27
    subs x11, x11, #128
    b.hs 1b
2:  adds x11, x11, #128
    b.eq 6f
    add x16, x11, #15                   // the last blocks, one to eight
    lsr x16, x16, #4
    add x17, x27, #256
    sub x17, x17, x16, lsl #5
    movi v9.16b, #0
    movi v10.16b, #0
    movi v13.16b, #0
    movi v14.16b, #0
3:  cmp x11, #16
    b.lo 7f
    ldr q0, [x10], #16
4:  rbit v0.16b, v0.16b
    eor v0.16b, v0.16b, v8.16b          // only into the first
    movi v8.16b, #0
    ldp q11, q12, [x17], #32
    PRODUCT 0, 9, 10, 13, 14, 15
    mov v14.16b, v13.16b
    mov v13.16b, v10.16b
    mov v10.16b, v9.16b
    mov v9.16b, v15.16b
    subs x11, x11, #16
    b.hi 3b
    REDUCE 9, 10, 13, 14, 15
6:  ret
7:  mov x16, x30
    bl _rk_load_below_16
    mov x30, x16
    fmov d0, x12
    mov v0.d[1], x13
    b 4b

// v8 = v8 times the first power
.macro TIMES_KEY
    pmull v9.1q, v8.1d, v11.1d
    pmull2 v10.1q, v8.2d, v11.2d
    pmull v13.1q, v8.1d, v12.1d
    pmull2 v14.1q, v8.2d, v12.2d
    REDUCE 9, 10, 13, 14, 15
.endm

.macro LOAD_POLYNOMIAL
    movi v31.8h, #0x87
    ushr v31.2d, v31.2d, #48
.endm

FUNC rk_gcm_start
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp d8, d9, [sp, #16]
    stp d10, d11, [sp, #32]
    stp d12, d13, [sp, #48]
    stp d14, d15, [sp, #64]
    mov x15, x2
    bl _rk_aes_expand
    cbz w0, 9f
    str x0, [x15, #GCM_ROUNDS]
    mov w1, w0
    LOAD_KEYS x15
    movi v0.16b, #0
    ROUNDS 1
    eor v0.16b, v0.16b, v25.16b
    rbit v11.16b, v0.16b
    ext v12.16b, v11.16b, v11.16b, #8
    LOAD_POLYNOMIAL
    mov v8.16b, v11.16b
    add x3, x15, #GCM_POWERS + 7 * 32
    mov w2, #8
1:  ext v0.16b, v8.16b, v8.16b, #8
    stp q8, q0, [x3], #-32
    TIMES_KEY
    subs w2, w2, #1
    b.ne 1b
9:  ldp d8, d9, [sp, #16]
    ldp d10, d11, [sp, #32]
    ldp d12, d13, [sp, #48]
    ldp d14, d15, [sp, #64]
    ldp x29, x30, [sp], #80
    ret

FUNC rk_ghash
    stp x29, x30, [sp, #-96]!
    mov x29, sp
    stp d8, d9, [sp, #16]
    stp d10, d11, [sp, #32]
    stp d12, d13, [sp, #48]
    stp d14, d15, [sp, #64]
    str x27, [sp, #80]
    add x27, x0, #GCM_POWERS
    mov x10, x2
    mov x11, x3
    LOAD_POLYNOMIAL
    ldr q8, [x1]
    rbit v8.16b, v8.16b
    bl Lhash
    rbit v8.16b, v8.16b
    str q8, [x1]
    ldr x27, [sp, #80]
    ldp d8, d9, [sp, #16]
    ldp d10, d11, [sp, #32]
    ldp d12, d13, [sp, #48]
    ldp d14, d15, [sp, #64]
    ldp x29, x30, [sp], #96
    ret

// ---- Galois counter mode ---------------------------------------------------------------------------------------------------
.macro ADD_TWO x, y, p, q, at
    XOR3 v\x\().16b, v\x\().16b, v25.16b, v\p\().16b
    XOR3 v\y\().16b, v\y\().16b, v25.16b, v\q\().16b
    stp q\x, q\y, [x4, #\at]
.endm

// Two blocks of text at x3 to x4; \x and \y become those of the sealed text, bits turned round
.macro SEAL_TWO x, y, at
    ldp q11, q12, [x3, #\at]
    ADD_TWO \x, \y, 11, 12, \at
    rbit v\x\().16b, v\x\().16b
    rbit v\y\().16b, v\y\().16b
.endm
.macro OPEN_TWO x, y, at
    ldp q11, q12, [x3, #\at]
    ADD_TWO \x, \y, 11, 12, \at
    rbit v\x\().16b, v11.16b
    rbit v\y\().16b, v12.16b
.endm

// Fewer than eight blocks: x7 bytes with the stream at x10. The hash runs over the sealed text,
// which in place exists only before it is opened
.macro SEAL_SOME
    stp x4, x7, [sp, #PIECE]
    bl Ladd_stream
    ldp x10, x11, [sp, #PIECE]
    bl Lhash
.endm
.macro OPEN_SOME
    stp x10, x7, [sp, #PIECE]
    mov x10, x3
    mov x11, x7
    bl Lhash
    ldp x10, x7, [sp, #PIECE]
    bl Ladd_stream
.endm

// The low word of the counter alone counts
.macro COUNT_FROM w
    rev w7, \w
    eor w7, w7, w8
    mov v30.s[3], w7
.endm

.macro GCM name, some, two, finish
FUNC rk_gcm_\name
    mov x8, #0xfffffffe0
    cmp x5, x8
    b.hi 9f
    SAVE_ALL
    sub sp, sp, #STREAM_BYTES + 32
    mov x19, x0
    mov x21, x3                         // extra bytes
    mov x22, x5                         // all bytes of the text
    mov x23, x5                         // bytes left
    mov x24, x6                         // start of out
    mov x26, x7                         // tag
    mov x3, x4
    mov x4, x6
    add x27, x19, #GCM_POWERS
    mov x8, x1                          // nonce
    ldr w1, [x19, #GCM_ROUNDS]
    adr x9, Lnumbers
    mov x10, x2
    mov x11, x21
    LOAD_KEYS x19
    ldr d0, [x8]
    ldr s1, [x8, #8]
    mov v0.d[1], v1.d[0]
    eor v30.16b, v30.16b, v0.16b
    mov w8, v30.s[3]
    LOAD_NUMBERS x9
    bl Lrounds_8
    STREAM_TO_STACK
    str q1, [sp, #TAG_COVER]            // block 0 is not used, 1 is for the tag, the text starts at 2
    LOAD_POLYNOMIAL
    movi v8.16b, #0
    bl Lhash                            // the extra bytes
    mov x7, #6 * 16
    cmp x23, x7
    csel x7, x23, x7, lo
    sub x23, x23, x7
    add x10, sp, #2 * 16
    \some
    mov w28, #8                         // counter
    subs x23, x23, #128
    b.lo 2f
1:  COUNT_FROM w28
    add w28, w28, #8
    LOAD_NUMBERS x9
    ROUNDS 8
    \two 0, 1, 0
    \two 2, 3, 32
    \two 4, 5, 64
    \two 6, 7, 96
    add x3, x3, #128
    add x4, x4, #128
    HASH_8 x27
    subs x23, x23, #128
    b.hs 1b
2:  adds x23, x23, #128
    b.eq 3f
    COUNT_FROM w28
    LOAD_NUMBERS x9
    bl Lrounds_8
    STREAM_TO_STACK
    mov x7, x23
    mov x10, sp
    \some
3:  lsl x12, x21, #3                    // both lengths in bits
    lsl x13, x22, #3
    rev x12, x12
    rev x13, x13
    fmov d0, x12
    mov v0.d[1], x13
    rbit v0.16b, v0.16b
    eor v8.16b, v8.16b, v0.16b
    ldp q11, q12, [x27, #7 * 32]
    TIMES_KEY
    rbit v8.16b, v8.16b
    ldr q1, [sp, #TAG_COVER]
    eor v8.16b, v8.16b, v1.16b
    CLEAR_STACK
    str q0, [sp, #TAG_COVER]
    \finish
    mov sp, x29
    RESTORE_ALL
    ret
9:  mov w0, #0
    ret
.endm

.macro SEAL_TAG
    str q8, [x26]
    mov w0, #1
.endm

// Compares all of the tag before anything is decided; a forged text leaves no trace in out
.macro OPEN_TAG
    ldr q1, [x26]
    eor v1.16b, v1.16b, v8.16b
    umaxp v1.4s, v1.4s, v1.4s
    fmov x0, d1
    cmp x0, #0
    cset w0, eq
    cbnz w0, 7f
    mov x1, x24
    mov x2, x22
5:  subs x2, x2, #16
    b.lo 6f
    str q0, [x1], #16
    b 5b
6:  adds x2, x2, #16
    b.eq 7f
61: strb wzr, [x1], #1
    subs x2, x2, #1
    b.ne 61b
7:
.endm

GCM seal, SEAL_SOME, SEAL_TWO, SEAL_TAG
GCM open, OPEN_SOME, OPEN_TWO, OPEN_TAG
