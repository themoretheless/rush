// ChaCha20 and Poly1305 (RFC 8439). No branch and no address depends on keys or texts, only on
// their lengths.
//
//   rk_chacha20(key, nonce, counter, p, out, n) -> 1, 0 when the counter would pass 2^32: then
//                                         nothing was done. Encrypts and decrypts; key 32 bytes,
//                                         nonce 12 bytes, counter = number of the first block
//   rk_hchacha20(key, nonce, out)         32 bytes for a key, from a nonce of 16 bytes: with it
//                                         XChaCha20 takes nonces of 24 bytes
//   rk_poly1305(key, p, n, tag)           key 32 bytes, for one message only; tag 16 bytes
//   rk_chacha20_poly1305_seal(key, nonce, extra, extra bytes, p, n, out, tag) -> 1, 0 when n is
//                                         above 2^38 - 64: then nothing was done
//   rk_chacha20_poly1305_open(key, nonce, extra, extra bytes, p, n, out, tag) -> 1 when the tag
//                                         is right; otherwise 0, and out is all zeros
// out may be p itself; other overlaps are not allowed. A nonce must never serve twice with the
// same key. rk_chacha20_neon and ..._seal_neon, ..._open_neon never enter streaming mode.
//
// The others do for long texts, when nobody else holds the matrix unit of the cluster
// (rk_sme_enter); they take it themselves. A signal that arrives in streaming mode clears all
// but the low 128 bits of the vectors. For a cipher that would mean text written without cover,
// so nothing is stored before a check that no signal has arrived.
#include "kernels.inc"

.set SEAL, 0                            // bits of the mode in x27
.set OPEN, 1
.set STREAMING, 2
.set FIRST, 3                           // the next block of the stream is the key of the hash

// Bytes from which streaming mode is faster. Sealing hides less of the hash beside the rounds
.set STREAMING_FROM, 768
.set STREAMING_FROM_SEAL, 2048

// Offsets from sp in all functions here
.set STATE, 0                           // the state at the start, 16 words
.set COUNTER, STATE + 48
.set PAD, 64                            // second half of the key of Poly1305
.set PIECE, 80                          // address and bytes of a last piece
.set UNIT, 96                           // token of the matrix unit
.set LINK_TEXT, 104                     // return addresses
.set LINK_STREAM, 112
.set LINK_POLY, 120
.set LINK_HASH, 128
.set EXTRA, 136                         // arguments that are needed later
.set EXTRA_BYTES, 144
.set TEXT_BYTES, 152
.set TEXT_OUT, 160
.set TAG, 168
.set SQUARE, 176                        // r^2 of Poly1305
.set SHARE, 200                         // blocks to hash beside every round or two
.set ROWS_A, 208                        // twelve blocks: the numbers 0 to 3 of their states,
.set ROWS_C, 400                        // and 8 to 11
.set START_4, 592                       // the numbers of the start, four times each
.set COUNTERS, 848                      // of twelve blocks
.set STREAM, 896                        // up to 768 bytes of the stream, or the numbers after the
.set FRAME, STREAM + 1024               // first round of sixteen blocks

.p2align 4
Lconstants:
    .ascii "expand 32-byte k"
Lturn_8:                                // rotates words by 8 bits to the left
    .byte 3, 0, 1, 2, 7, 4, 5, 6, 11, 8, 9, 10, 15, 12, 13, 14
Lcount:
    .long 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11
Lclamp:
    .quad 0x0ffffffc0fffffff, 0x0ffffffc0ffffffc

// ---- Poly1305 -------------------------------------------------------------------------------------------------
// h = (h + block + 2^128) r modulo 2^130 - 5. h is in x19, x20, x21, r in x22, x23. The clamp makes
// r1 a multiple of four, so 2^128 r1 = 2^130 r1 / 4, which is 5 r1 / 4 = x24.

// h = h r, where x21 is below 8 before and after
.macro TIMES_R
    mul x6, x19, x22
    umulh x7, x19, x22
    mul x8, x19, x23
    umulh x9, x19, x23
    mul x10, x20, x24
    umulh x11, x20, x24
    mul x12, x20, x22
    umulh x13, x20, x22
    madd x7, x21, x24, x7               // below 2^63.2: these sums do not overflow
    madd x9, x21, x22, x9
    adds x6, x6, x10
    adc x7, x7, x11
    adds x8, x8, x12
    adc x9, x9, x13
    adds x20, x8, x7
    and x21, x9, #3
    cinc x21, x21, hs
    lsr x9, x9, #2                      // what stands above 2^130, times five
    add x9, x9, x9, lsl #2
    adds x19, x6, x9
    adcs x20, x20, xzr
    adc x21, x21, xzr
.endm

// h = ((h + block 1 + 2^128) r + block 2 + 2^128) r = (h + ..) r^2 + (block 2 + ..) r. Of the two
// products only the first has to wait for the last pair. r^2 is in x5, x6, x7: no clamp there, so
// the product has five words, x8..x12, and what is above 2^130 is added five times afterwards.
// x21 may be large; it grows by the factor 5 at most
.macro TWO_BLOCKS
    ldp x13, x14, [x25, #16]
    mul x8, x13, x22
    umulh x9, x13, x22
    mul x10, x13, x23
    umulh x11, x13, x23
    mul x12, x14, x24
    umulh x15, x14, x24
    mul x16, x14, x22
    umulh x17, x14, x22
    ldp x13, x14, [x25], #32
    adds x8, x8, x12
    adc x9, x9, x15
    adds x10, x10, x16
    adc x11, x11, x17
    add x9, x9, x24
    add x11, x11, x22
    adds x9, x9, x10
    adc x10, x11, xzr
    adds x19, x19, x13
    adcs x20, x20, x14
    adc x21, x21, xzr
    add x21, x21, #1
    mul x13, x19, x5
    umulh x14, x19, x5
    mul x15, x20, x6
    umulh x11, x20, x6
    mul x12, x21, x7
    adds x8, x8, x13
    adcs x9, x9, x14
    adcs x10, x10, x15
    adcs x11, x11, xzr
    adc x12, x12, xzr
    mul x13, x19, x6
    umulh x14, x19, x6
    mul x15, x21, x6
    umulh x16, x21, x6
    adds x9, x9, x13
    adcs x10, x10, x14
    adcs x11, x11, x15
    adc x12, x12, x16
    mul x13, x20, x5
    umulh x14, x20, x5
    mul x15, x20, x7
    umulh x16, x20, x7
    adds x9, x9, x13
    adcs x10, x10, x14
    adcs x11, x11, x15
    adc x12, x12, x16
    mul x13, x19, x7
    umulh x14, x19, x7
    adds x10, x10, x13
    adcs x11, x11, x14
    adc x12, x12, xzr
    mul x13, x21, x5
    umulh x14, x21, x5
    adds x10, x10, x13
    adcs x11, x11, x14
    adc x12, x12, xzr
    and x13, x10, #~3
    and x21, x10, #3
    extr x14, x11, x10, #2
    extr x15, x12, x11, #2
    lsr x16, x12, #2
    adds x19, x8, x13
    adcs x20, x9, x11
    adc x21, x21, x12
    adds x19, x19, x14
    adcs x20, x20, x15
    adc x21, x21, x16
.endm

// The first x4 of the x26 blocks that wait at x25, or all if there are fewer. Uses x4..x17
LOCAL Lpoly
    cmp x26, x4
    csel x4, x26, x4, lo
    sub x26, x26, x4
    ldp x5, x6, [sp, #SQUARE]
    ldr x7, [sp, #SQUARE + 16]
1:  subs x4, x4, #2
    b.lo 2f
    TWO_BLOCKS
    tst x4, #15 << 1                    // after sixteen pairs at the latest
    b.ne 1b
    lsr x13, x21, #2
    and x21, x21, #3
    add x13, x13, x13, lsl #2
    adds x19, x19, x13
    adcs x20, x20, xzr
    adc x21, x21, xzr
    b 1b
2:  tbz x4, #0, 3f
    ldp x12, x13, [x25], #16
    mov x5, #1
    b Lpoly_block
3:  ret

// x12, x13 as one block with x5 on top
LOCAL Lpoly_block
    adds x19, x19, x12
    adcs x20, x20, x13
    adc x21, x21, x5
    TIMES_R
    ret

// All blocks that wait, then x11 bytes at x10, fewer than 16, with zeros behind them
LOCAL Lpoly_rest
    str x30, [sp, #LINK_POLY]
    stp x10, x11, [sp, #PIECE]
    mov x4, #-1
    bl Lpoly
    ldp x10, x11, [sp, #PIECE]
    cbz x11, 1f
    bl _rk_load_below_16
    mov w5, #1
    bl Lpoly_block
1:  ldr x30, [sp, #LINK_POLY]
    ret

// r from the key at \key and its square, h = 0. Uses x5..x13
.macro POLY_KEY key
    ldp x22, x23, [\key]
    adr x5, Lclamp
    ldp x6, x7, [x5]
    and x22, x22, x6
    and x23, x23, x7
    add x24, x23, x23, lsr #2
    mov x19, x22
    mov x20, x23
    mov x21, #0
    TIMES_R
    stp x19, x20, [sp, #SQUARE]
    str x21, [sp, #SQUARE + 16]
    mov x19, #0
    mov x20, #0
    mov x21, #0
.endm

// x6, x7 = (h modulo 2^130 - 5) + x12, x13
.macro POLY_TAG
    adds x6, x19, #5
    adcs x7, x20, xzr
    adc x8, x21, xzr
    tst x8, #~3
    csel x6, x6, x19, ne
    csel x7, x7, x20, ne
    adds x6, x6, x12
    adc x7, x7, x13
.endm


.macro OPEN_FRAME
    SAVE_ALL
    sub sp, sp, #FRAME
.endm

// Keys and stream do not stay behind
.macro CLOSE_FRAME
    movi v0.16b, #0
    mov x5, sp
    mov x6, #FRAME / 64
    str q0, [sp, #FRAME - 16]
77: stp q0, q0, [x5], #32
    stp q0, q0, [x5], #32
    subs x6, x6, #1
    b.ne 77b
    mov sp, x29
    RESTORE_ALL
    ret
.endm

// The key of the hash is the first half of a block at sp + STREAM; then come the extra bytes.
// Uses x4..x17; the sealed text at x1 is what the hash goes on with
LOCAL Lstart_hash
    str x30, [sp, #LINK_HASH]
    add x5, sp, #STREAM
    ldp x12, x13, [x5, #16]
    stp x12, x13, [sp, #PAD]
    POLY_KEY x5
    ldr x25, [sp, #EXTRA]
    ldr x11, [sp, #EXTRA_BYTES]
    lsr x26, x11, #4
    add x10, x25, x26, lsl #4
    and x11, x11, #15
    bl Lpoly_rest
    mov x25, x1
    bic w27, w27, #1 << FIRST
    ldr x30, [sp, #LINK_HASH]
    ret

FUNC rk_poly1305
    OPEN_FRAME
    ldp x27, x28, [x0, #16]
    str x3, [sp, #TAG]
    mov x25, x1
    lsr x26, x2, #4
    and x11, x2, #15
    add x10, x1, x26, lsl #4
    stp x10, x11, [sp, #PIECE]
    POLY_KEY x0
    mov x4, #-1
    bl Lpoly
    ldp x10, x11, [sp, #PIECE]
    cbz x11, 2f
    bl _rk_load_below_16
    // A one behind the last byte takes the place of the bit above whole blocks
    mov x5, #1
    lsl x6, x11, #3
    lsl x5, x5, x6
    tst x11, #8
    csel x6, x5, xzr, eq
    csel x7, xzr, x5, eq
    orr x12, x12, x6
    orr x13, x13, x7
    mov x5, #0
    bl Lpoly_block
2:  mov x12, x27
    mov x13, x28
    POLY_TAG
    ldr x3, [sp, #TAG]
    stp x6, x7, [x3]
    CLOSE_FRAME

// While the vectors work: the share of this place of the blocks that wait
.macro HASH_BESIDE
    cbz x26, 77f
    ldr x4, [sp, #SHARE]
    bl Lpoly
77:
.endm
// An even number of blocks, so that all are done after \places places, unless there are too many
.macro SHARE_AMONG places
    mov x4, #2 * \places
    add x5, x26, x4
    sub x5, x5, #1
    udiv x5, x5, x4
    lsl x5, x5, #1
    str x5, [sp, #SHARE]
.endm

// ---- one block with the integer registers ------------------------------------------------------------------------------
// A step of four quarters side by side: a += b, d = (d ^ a) turned to the right by n bits
.macro WORD_STEP n, a0, b0, d0, a1, b1, d1, a2, b2, d2, a3, b3, d3
    add w\a0, w\a0, w\b0
    add w\a1, w\a1, w\b1
    add w\a2, w\a2, w\b2
    add w\a3, w\a3, w\b3
    eor w\d0, w\d0, w\a0
    eor w\d1, w\d1, w\a1
    eor w\d2, w\d2, w\a2
    eor w\d3, w\d3, w\a3
    ror w\d0, w\d0, #\n
    ror w\d1, w\d1, #\n
    ror w\d2, w\d2, #\n
    ror w\d3, w\d3, #\n
.endm
.macro WORD_ROUND a0, b0, c0, d0, a1, b1, c1, d1, a2, b2, c2, d2, a3, b3, c3, d3
    WORD_STEP 16, \a0, \b0, \d0, \a1, \b1, \d1, \a2, \b2, \d2, \a3, \b3, \d3
    WORD_STEP 20, \c0, \d0, \b0, \c1, \d1, \b1, \c2, \d2, \b2, \c3, \d3, \b3
    WORD_STEP 24, \a0, \b0, \d0, \a1, \b1, \d1, \a2, \b2, \d2, \a3, \b3, \d3
    WORD_STEP 25, \c0, \d0, \b0, \c1, \d1, \b1, \c2, \d2, \b2, \c3, \d3, \b3
.endm
.macro ADD_START word, r
    ldr w26, [sp, #STATE + 4 * \word]
    add w\r, w\r, w26
.endm

// 64 bytes of the stream; no block may wait for the hash. The numbers 0 to 15 are in w4..w17,
// w28 and w30; w26 is all that is free
LOCAL Lstream_1
    str x30, [sp, #LINK_STREAM]
    ldp w4, w5, [sp, #STATE]
    ldp w6, w7, [sp, #STATE + 8]
    ldp w8, w9, [sp, #STATE + 16]
    ldp w10, w11, [sp, #STATE + 24]
    ldp w12, w13, [sp, #STATE + 32]
    ldp w14, w15, [sp, #STATE + 40]
    ldp w16, w17, [sp, #STATE + 48]
    ldp w28, w30, [sp, #STATE + 56]
    mov w26, #10
1:  WORD_ROUND 4, 8, 12, 16,  5, 9, 13, 17,  6, 10, 14, 28,  7, 11, 15, 30
    WORD_ROUND 4, 9, 14, 30,  5, 10, 15, 16,  6, 11, 12, 17,  7, 8, 13, 28
    subs w26, w26, #1
    b.ne 1b
    ADD_START 0, 4
    ADD_START 1, 5
    ADD_START 2, 6
    ADD_START 3, 7
    ADD_START 4, 8
    ADD_START 5, 9
    ADD_START 6, 10
    ADD_START 7, 11
    ADD_START 8, 12
    ADD_START 9, 13
    ADD_START 10, 14
    ADD_START 11, 15
    ADD_START 12, 16
    ADD_START 13, 17
    ADD_START 14, 28
    ADD_START 15, 30
    add x26, sp, #STREAM
    stp w4, w5, [x26]
    stp w6, w7, [x26, #8]
    stp w8, w9, [x26, #16]
    stp w10, w11, [x26, #24]
    stp w12, w13, [x26, #32]
    stp w14, w15, [x26, #40]
    stp w16, w17, [x26, #48]
    stp w28, w30, [x26, #56]
    mov x26, #0
    ldr x30, [sp, #LINK_STREAM]
    ret

// ---- four and twelve blocks with NEON --------------------------------------------------------------------------------------
// Every vector holds the same number of four blocks. One group of four blocks leaves half of the
// units idle, because every step waits for the one before; three groups keep them busy.
.macro ADD_4 r0, r1, r2, r3, x0, x1, x2, x3
    add v\r0\().4s, v\r0\().4s, v\x0\().4s
    add v\r1\().4s, v\r1\().4s, v\x1\().4s
    add v\r2\().4s, v\r2\().4s, v\x2\().4s
    add v\r3\().4s, v\r3\().4s, v\x3\().4s
.endm
.macro XOR_4 r0, r1, r2, r3, x0, x1, x2, x3
    eor v\r0\().16b, v\r0\().16b, v\x0\().16b
    eor v\r1\().16b, v\r1\().16b, v\x1\().16b
    eor v\r2\().16b, v\r2\().16b, v\x2\().16b
    eor v\r3\().16b, v\r3\().16b, v\x3\().16b
.endm
// Words to the left: by 16 bits, by 8 bits with the table in v\t, by n bits from r to t
.macro TURN_16 r0, r1, r2, r3, t
    rev32 v\r0\().8h, v\r0\().8h
    rev32 v\r1\().8h, v\r1\().8h
    rev32 v\r2\().8h, v\r2\().8h
    rev32 v\r3\().8h, v\r3\().8h
.endm
.macro TURN_8 r0, r1, r2, r3, t
    tbl v\r0\().16b, {v\r0\().16b}, v\t\().16b
    tbl v\r1\().16b, {v\r1\().16b}, v\t\().16b
    tbl v\r2\().16b, {v\r2\().16b}, v\t\().16b
    tbl v\r3\().16b, {v\r3\().16b}, v\t\().16b
.endm
.macro TURN_BY n, r0, r1, r2, r3, t0, t1, t2, t3
    ushr v\t0\().4s, v\r0\().4s, #32 - \n
    ushr v\t1\().4s, v\r1\().4s, #32 - \n
    ushr v\t2\().4s, v\r2\().4s, #32 - \n
    ushr v\t3\().4s, v\r3\().4s, #32 - \n
    sli v\t0\().4s, v\r0\().4s, #\n
    sli v\t1\().4s, v\r1\().4s, #\n
    sli v\t2\().4s, v\r2\().4s, #\n
    sli v\t3\().4s, v\r3\().4s, #\n
.endm

// Four quarters in registers, with v16..v19 free and the table in v31
.macro ROUND_OF_4 a0, b0, c0, d0, a1, b1, c1, d1, a2, b2, c2, d2, a3, b3, c3, d3
    ADD_4 \a0, \a1, \a2, \a3, \b0, \b1, \b2, \b3
    XOR_4 \d0, \d1, \d2, \d3, \a0, \a1, \a2, \a3
    TURN_16 \d0, \d1, \d2, \d3
    ADD_4 \c0, \c1, \c2, \c3, \d0, \d1, \d2, \d3
    XOR_4 \b0, \b1, \b2, \b3, \c0, \c1, \c2, \c3
    TURN_BY 12, \b0, \b1, \b2, \b3, 16, 17, 18, 19
    ADD_4 \a0, \a1, \a2, \a3, 16, 17, 18, 19
    XOR_4 \d0, \d1, \d2, \d3, \a0, \a1, \a2, \a3
    TURN_8 \d0, \d1, \d2, \d3, 31
    ADD_4 \c0, \c1, \c2, \c3, \d0, \d1, \d2, \d3
    XOR_4 16, 17, 18, 19, \c0, \c1, \c2, \c3
    TURN_BY 7, 16, 17, 18, 19, \b0, \b1, \b2, \b3
.endm

// Of twelve blocks 48 vectors would have to stay in registers. a and c rest in memory and pass
// through v28..v31 for one group after the other. d stays in v16..v27, and b walks through
// v0..v15: what is turned goes into the four that are free. After two rounds all are back.
.macro STEP_A group, turn, t, b0, b1, b2, b3, d0, d1, d2, d3
    ldp q28, q29, [sp, #ROWS_A + 64 * \group]
    ldp q30, q31, [sp, #ROWS_A + 64 * \group + 32]
    ADD_4 28, 29, 30, 31, \b0, \b1, \b2, \b3
    stp q28, q29, [sp, #ROWS_A + 64 * \group]
    stp q30, q31, [sp, #ROWS_A + 64 * \group + 32]
    XOR_4 \d0, \d1, \d2, \d3, 28, 29, 30, 31
    \turn \d0, \d1, \d2, \d3, \t
.endm
.macro STEP_C group, first, second, n, d0, d1, d2, d3, b0, b1, b2, b3, t0, t1, t2, t3
    ldp q28, q29, [sp, #ROWS_C + 64 * \group + \first]
    ldp q30, q31, [sp, #ROWS_C + 64 * \group + \second]
    ADD_4 28, 29, 30, 31, \d0, \d1, \d2, \d3
    stp q28, q29, [sp, #ROWS_C + 64 * \group + \first]
    stp q30, q31, [sp, #ROWS_C + 64 * \group + \second]
    XOR_4 \b0, \b1, \b2, \b3, 28, 29, 30, 31
    TURN_BY \n, \b0, \b1, \b2, \b3, \t0, \t1, \t2, \t3
.endm
.macro TWO_ROUNDS_OF_12
    STEP_A 0, TURN_16, 0,  0, 1, 2, 3,  16, 17, 18, 19
    STEP_A 1, TURN_16, 0,  4, 5, 6, 7,  20, 21, 22, 23
    STEP_A 2, TURN_16, 0,  8, 9, 10, 11,  24, 25, 26, 27
    STEP_C 0, 0, 32, 12,  16, 17, 18, 19,  0, 1, 2, 3,  12, 13, 14, 15
    STEP_C 1, 0, 32, 12,  20, 21, 22, 23,  4, 5, 6, 7,  0, 1, 2, 3
    STEP_C 2, 0, 32, 12,  24, 25, 26, 27,  8, 9, 10, 11,  4, 5, 6, 7
    ldr q8, [x5]
    STEP_A 0, TURN_8, 8,  12, 13, 14, 15,  16, 17, 18, 19
    STEP_A 1, TURN_8, 8,  0, 1, 2, 3,  20, 21, 22, 23
    STEP_A 2, TURN_8, 8,  4, 5, 6, 7,  24, 25, 26, 27
    STEP_C 0, 0, 32, 7,  16, 17, 18, 19,  12, 13, 14, 15,  8, 9, 10, 11
    STEP_C 1, 0, 32, 7,  20, 21, 22, 23,  0, 1, 2, 3,  12, 13, 14, 15
    STEP_C 2, 0, 32, 7,  24, 25, 26, 27,  4, 5, 6, 7,  0, 1, 2, 3
    // the diagonals
    STEP_A 0, TURN_16, 0,  9, 10, 11, 8,  19, 16, 17, 18
    STEP_A 1, TURN_16, 0,  13, 14, 15, 12,  23, 20, 21, 22
    STEP_A 2, TURN_16, 0,  1, 2, 3, 0,  27, 24, 25, 26
    STEP_C 0, 32, 0, 12,  19, 16, 17, 18,  9, 10, 11, 8,  5, 6, 7, 4
    STEP_C 1, 32, 0, 12,  23, 20, 21, 22,  13, 14, 15, 12,  9, 10, 11, 8
    STEP_C 2, 32, 0, 12,  27, 24, 25, 26,  1, 2, 3, 0,  13, 14, 15, 12
    ldr q0, [x5]
    STEP_A 0, TURN_8, 0,  5, 6, 7, 4,  19, 16, 17, 18
    STEP_A 1, TURN_8, 0,  9, 10, 11, 8,  23, 20, 21, 22
    STEP_A 2, TURN_8, 0,  13, 14, 15, 12,  27, 24, 25, 26
    STEP_C 0, 32, 0, 7,  19, 16, 17, 18,  5, 6, 7, 4,  1, 2, 3, 0
    STEP_C 1, 32, 0, 7,  23, 20, 21, 22,  9, 10, 11, 8,  5, 6, 7, 4
    STEP_C 2, 32, 0, 7,  27, 24, 25, 26,  13, 14, 15, 12,  9, 10, 11, 8
.endm

// The four words of four blocks, by words -> by blocks
.macro TRANSPOSE a, b, c, d, t0, t1, t2, t3
    zip1 v\t0\().4s, v\a\().4s, v\b\().4s
    zip2 v\t1\().4s, v\a\().4s, v\b\().4s
    zip1 v\t2\().4s, v\c\().4s, v\d\().4s
    zip2 v\t3\().4s, v\c\().4s, v\d\().4s
    zip1 v\a\().2d, v\t0\().2d, v\t2\().2d
    zip2 v\b\().2d, v\t0\().2d, v\t2\().2d
    zip1 v\c\().2d, v\t1\().2d, v\t3\().2d
    zip2 v\d\().2d, v\t1\().2d, v\t3\().2d
.endm
// Eight numbers of four blocks: plus those of the start from \at on, to the halves of the
// blocks at x6. The first of the start stand at \first, except for counters
.macro HALF_BLOCKS at, last, a0, a1, a2, a3, b0, b1, b2, b3, t0, t1, t2, t3
    ldp q\t0, q\t1, [sp, #START_4 + \at]
    ldp q\t2, q\t3, [sp, #START_4 + \at + 32]
    ADD_4 \a0, \a1, \a2, \a3, \t0, \t1, \t2, \t3
    ldr q\t0, [sp, #\last]
    ldr q\t1, [sp, #START_4 + \at + 80]
    ldp q\t2, q\t3, [sp, #START_4 + \at + 96]
    ADD_4 \b0, \b1, \b2, \b3, \t0, \t1, \t2, \t3
    TRANSPOSE \a0, \a1, \a2, \a3, \t0, \t1, \t2, \t3
    TRANSPOSE \b0, \b1, \b2, \b3, \t0, \t1, \t2, \t3
    stp q\a0, q\b0, [x6, #\at / 4]
    stp q\a1, q\b1, [x6, #\at / 4 + 64]
    stp q\a2, q\b2, [x6, #\at / 4 + 128]
    stp q\a3, q\b3, [x6, #\at / 4 + 192]
.endm

// The start, four times each number: also in v0..v15. Counters at COUNTERS for twelve blocks
.macro FOUR_TIMES word
    ldr s\word, [sp, #STATE + 4 * \word]
    dup v\word\().4s, v\word\().s[0]
.endm
LOCAL Lfour_times
    .irp word, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15
    FOUR_TIMES \word
    .endr
    stp q0, q1, [sp, #START_4]
    stp q2, q3, [sp, #START_4 + 32]
    stp q4, q5, [sp, #START_4 + 64]
    stp q6, q7, [sp, #START_4 + 96]
    stp q8, q9, [sp, #START_4 + 128]
    stp q10, q11, [sp, #START_4 + 160]
    stp q12, q13, [sp, #START_4 + 192]
    stp q14, q15, [sp, #START_4 + 224]
    adr x5, Lcount
    ldp q16, q17, [x5]
    ldr q18, [x5, #32]
    add v16.4s, v16.4s, v12.4s
    add v17.4s, v17.4s, v12.4s
    add v18.4s, v18.4s, v12.4s
    stp q16, q17, [sp, #COUNTERS]
    str q18, [sp, #COUNTERS + 32]
    mov v12.16b, v16.16b
    ret

// 256 or 768 bytes of the stream, and on the side the hash of blocks that wait, as many as the
// stream is long. Both use x3..x17
LOCAL Lstream_4
    str x30, [sp, #LINK_STREAM]
    bl Lfour_times
    mov x3, #10
    adr x5, Lturn_8
    ldr q31, [x5]
1:  ROUND_OF_4 0, 4, 8, 12,  1, 5, 9, 13,  2, 6, 10, 14,  3, 7, 11, 15
    ROUND_OF_4 0, 5, 10, 15,  1, 6, 11, 12,  2, 7, 8, 13,  3, 4, 9, 14
    HASH_BESIDE
    subs x3, x3, #1
    b.ne 1b
    add x6, sp, #STREAM
    HALF_BLOCKS 0, START_4 + 64,  0, 1, 2, 3,  4, 5, 6, 7,  16, 17, 18, 19
    HALF_BLOCKS 128, COUNTERS,  8, 9, 10, 11,  12, 13, 14, 15,  16, 17, 18, 19
    ldr x30, [sp, #LINK_STREAM]
    ret

.macro GROUP_DONE group, b0, b1, b2, b3, d0, d1, d2, d3
    ldp q28, q29, [sp, #ROWS_A + 64 * \group]
    ldp q30, q31, [sp, #ROWS_A + 64 * \group + 32]
    HALF_BLOCKS 0, START_4 + 64,  28, 29, 30, 31,  \b0, \b1, \b2, \b3,  12, 13, 14, 15
    ldp q28, q29, [sp, #ROWS_C + 64 * \group]
    ldp q30, q31, [sp, #ROWS_C + 64 * \group + 32]
    HALF_BLOCKS 128, COUNTERS + 16 * \group,  28, 29, 30, 31,  \d0, \d1, \d2, \d3,  12, 13, 14, 15
    add x6, x6, #256
.endm

LOCAL Lstream_12
    str x30, [sp, #LINK_STREAM]
    bl Lfour_times
    .irp group, 0, 64, 128
    stp q0, q1, [sp, #ROWS_A + \group]
    stp q2, q3, [sp, #ROWS_A + \group + 32]
    stp q8, q9, [sp, #ROWS_C + \group]
    stp q10, q11, [sp, #ROWS_C + \group + 32]
    .endr
    mov v20.16b, v17.16b
    mov v24.16b, v18.16b
    .irp group, 17, 21, 25
    mov v\group\().16b, v13.16b
    .endr
    .irp group, 18, 22, 26
    mov v\group\().16b, v14.16b
    .endr
    .irp group, 19, 23, 27
    mov v\group\().16b, v15.16b
    .endr
    .irp group, 0, 8
    mov v\group\().16b, v4.16b
    .endr
    .irp group, 1, 9
    mov v\group\().16b, v5.16b
    .endr
    .irp group, 2, 10
    mov v\group\().16b, v6.16b
    .endr
    .irp group, 3, 11
    mov v\group\().16b, v7.16b
    .endr
    mov x3, #10
1:  adr x5, Lturn_8
    TWO_ROUNDS_OF_12
    HASH_BESIDE
    subs x3, x3, #1
    b.ne 1b
    add x6, sp, #STREAM
    GROUP_DONE 0,  0, 1, 2, 3,  16, 17, 18, 19
    GROUP_DONE 1,  4, 5, 6, 7,  20, 21, 22, 23
    GROUP_DONE 2,  8, 9, 10, 11,  24, 25, 26, 27
    ldr x30, [sp, #LINK_STREAM]
    ret

// ---- sixteen blocks in streaming mode -------------------------------------------------------------------------------------------
// One vector holds a number of sixteen blocks, xar adds and turns at once, and the state at the
// start stays in z16..z31. z(4 k + j) = number k + 4 j, so a quarter of an even round works on
// four neighbours, and the sums with the start go into the rows k, k + 4, k + 8, k + 12 of a tile.
.macro Z_STEP n, a0, b0, d0, a1, b1, d1, a2, b2, d2, a3, b3, d3
    add z\a0\().s, z\a0\().s, z\b0\().s
    add z\a1\().s, z\a1\().s, z\b1\().s
    add z\a2\().s, z\a2\().s, z\b2\().s
    add z\a3\().s, z\a3\().s, z\b3\().s
    xar z\d0\().s, z\d0\().s, z\a0\().s, #\n
    xar z\d1\().s, z\d1\().s, z\a1\().s, #\n
    xar z\d2\().s, z\d2\().s, z\a2\().s, #\n
    xar z\d3\().s, z\d3\().s, z\a3\().s, #\n
.endm
.macro Z_ROUND a0, b0, c0, d0, a1, b1, c1, d1, a2, b2, c2, d2, a3, b3, c3, d3
    Z_STEP 16, \a0, \b0, \d0, \a1, \b1, \d1, \a2, \b2, \d2, \a3, \b3, \d3
    Z_STEP 20, \c0, \d0, \b0, \c1, \d1, \b1, \c2, \d2, \b2, \c3, \d3, \b3
    Z_STEP 24, \a0, \b0, \d0, \a1, \b1, \d1, \a2, \b2, \d2, \a3, \b3, \d3
    Z_STEP 25, \c0, \d0, \b0, \c1, \d1, \b1, \c2, \d2, \b2, \c3, \d3, \b3
.endm
.macro Z_START r, word
    ld1rw {z\r\().s}, p0/z, [x3, #4 * \word]
.endm
.macro Z_COPY to, from
    mov z\to\().d, z\from\().d
.endm

// x28 = bytes of the next piece: what \most bytes of the stream are enough for. A text that is
// opened must be hashed before it is overwritten, so its blocks wait beside the rounds that make
// its stream
.macro NEXT_PIECE most, places
    mov x28, #\most
    tbz w27, #FIRST, 76f
    sub x28, x28, #64
76: cmp x2, x28
    csel x28, x2, x28, lo
    tst w27, #1 << OPEN
    b.eq 77f
    tbnz w27, #FIRST, 77f
    OPENED_WAITS
77: SHARE_AMONG \places
.endm
.macro OPENED_WAITS
    mov x25, x0
    lsr x26, x28, #4
.endm
.macro FINISH_OPENED
    tbz w27, #OPEN, 77f
    and x11, x28, #15
    sub x10, x28, x11
    add x10, x10, x0
    bl Lpoly_rest
77:
.endm
.macro PIECE_DONE
    add x0, x0, x28
    add x1, x1, x28
    sub x2, x2, x28
.endm
// The sealed text from x25 to x1 waits for its hash
.macro SEALED_WAITS
    tbz w27, #SEAL, 77f
    sub x26, x1, x25
    lsr x26, x26, #4
77:
.endm

// The text at x0, x2 > 0 bytes, to x1
LOCAL Lstreaming
    str x30, [sp, #LINK_STREAM]
    NEXT_PIECE 1024, 20
    smstart
1:  ptrue p0.b
    add x3, sp, #STATE
    Z_START 16, 0                       // the first: whatever is lost later, it is as well
    Z_START 17, 4
    Z_START 18, 8
    Z_START 19, 12
    Z_START 20, 1
    Z_START 21, 5
    Z_START 22, 9
    Z_START 23, 13
    Z_START 24, 2
    Z_START 25, 6
    Z_START 26, 10
    Z_START 27, 14
    Z_START 28, 3
    Z_START 29, 7
    Z_START 30, 11
    Z_START 31, 15
    index z0.s, #0, #1
    add z19.s, z19.s, z0.s
2:  Z_COPY 0, 16
    Z_COPY 1, 17
    Z_COPY 2, 18
    Z_COPY 3, 19
    Z_COPY 4, 20
    Z_COPY 5, 21
    Z_COPY 6, 22
    Z_COPY 7, 23
    Z_COPY 8, 24
    Z_COPY 9, 25
    Z_COPY 10, 26
    Z_COPY 11, 27
    Z_COPY 12, 28
    Z_COPY 13, 29
    Z_COPY 14, 30
    Z_COPY 15, 31
    mov x3, #10
3:  Z_ROUND 0, 1, 2, 3,  4, 5, 6, 7,  8, 9, 10, 11,  12, 13, 14, 15
    HASH_BESIDE
    Z_ROUND 0, 5, 10, 15,  4, 9, 14, 3,  8, 13, 2, 7,  12, 1, 6, 11
    HASH_BESIDE
    subs x3, x3, #1
    b.ne 3b
    FINISH_OPENED
    mov w8, #0
    mov w9, #8
    add za.s[w8, 0, vgx4], {z0.s-z3.s}, {z16.s-z19.s}
    add za.s[w8, 4, vgx4], {z4.s-z7.s}, {z20.s-z23.s}
    add za.s[w9, 0, vgx4], {z8.s-z11.s}, {z24.s-z27.s}
    add za.s[w9, 4, vgx4], {z12.s-z15.s}, {z28.s-z31.s}
    // The columns of the first tile are blocks of the stream. Text and stream together become the
    // rows of the second tile. Where the first block is the key, the text begins with the second:
    // its row gets the stream alone
    mov x14, x0
    mov x15, x1
    mov x10, x28
    mov x5, #0
    mov w12, #0
    whilelo pn8.b, x5, x10, vlx4
    tbz w27, #FIRST, 4f
    sub x14, x14, #64
    sub x15, x15, #64
    add x10, x10, #64
    mov x6, #3 * 64 - 1
    whilege pn8.b, x6, xzr, vlx4        // the last three of four vectors
4:  ld1b {z4.b-z7.b}, pn8/z, [x14, x5]
    mov {z0.s-z3.s}, za0v.s[w12, 0:3]
    eor z0.d, z0.d, z4.d
    eor z1.d, z1.d, z5.d
    eor z2.d, z2.d, z6.d
    eor z3.d, z3.d, z7.d
    mov za1h.s[w12, 0:3], {z0.s-z3.s}
    add x5, x5, #256
    add w12, w12, #4
    whilelo pn8.b, x5, x10, vlx4
    b.first 4b
    ldr w6, [sp, #STATE]
    mov z0.s, w6
    cmpne p1.s, p0/z, z16.s, z0.s
    b.any 1b                            // a signal: once more
    // The rows of a tile of words are every fourth row of the tile of bytes
    mov x5, #0
    mov w13, #0
    tbz w27, #FIRST, 5f
    add x6, sp, #STREAM
    st1b {za0h.b[w13, 1]}, p0, [x6]
    mov x5, #64
    mov w13, #4
5:  whilelo p1.b, x5, x10
    st1b {za0h.b[w13, 1]}, p1, [x15, x5]
    add x5, x5, #64
    add w13, w13, #4
    cmp x5, x10
    b.lo 5b
    ldr w6, [sp, #COUNTER]
    add x7, x10, #63
    add w6, w6, w7, lsr #6
    str w6, [sp, #COUNTER]
    tbz w27, #FIRST, 51f
    bl Lstart_hash
    // What the matrix unit has just written is far from the integer registers, so the hash
    // follows one piece behind, until there is only one more piece to hide it in
51: sub x4, x2, x28
    cmp x4, #1024
    b.ls 52f
    SEALED_WAITS
    PIECE_DONE
    b 53f
52: PIECE_DONE
    SEALED_WAITS
53: cbz x2, 6f
    add z19.s, z19.s, #16
    NEXT_PIECE 1024, 20
    b 2b
6:  zero {za}
    smstop
    ldr x30, [sp, #LINK_STREAM]
    ret

// ---- texts ---------------------------------------------------------------------------------------------------------------------
// x28 bytes: the text at x0 with the stream of so many blocks at sp + STREAM to x1. Uses
// x4..x17, v0..v3
.macro COVER blocks
    tbz w27, #FIRST, 70f
    bl Lstart_hash
    tbz w27, #OPEN, 69f
    OPENED_WAITS
69: mov x6, #STREAM + 64
    b 71f
70: mov x6, #STREAM
71: str x6, [sp, #SHARE]
    FINISH_OPENED
    ldr x6, [sp, #SHARE]
    add x6, sp, x6
    mov x4, x0
    mov x5, x1
    subs x7, x28, #32
    b.lo 73f
72: ldp q0, q1, [x4], #32
    ldp q2, q3, [x6], #32
    eor v0.16b, v0.16b, v2.16b
    eor v1.16b, v1.16b, v3.16b
    stp q0, q1, [x5], #32
    subs x7, x7, #32
    b.hs 72b
73: adds x7, x7, #32
    b.eq 75f
74: ldrb w8, [x4], #1
    ldrb w9, [x6], #1
    eor w8, w8, w9
    strb w8, [x5], #1
    subs x7, x7, #1
    b.ne 74b
75: ldr w6, [sp, #COUNTER]
    add w6, w6, #\blocks
    str w6, [sp, #COUNTER]
    PIECE_DONE
    SEALED_WAITS
.endm

// The text at x0, x2 bytes, to x1. The counter in the state and the hash go on
LOCAL Ltext
    str x30, [sp, #LINK_TEXT]
    mov x25, x1
    mov x26, #0
    cbz x2, 9f
    tbz w27, #STREAMING, 1f
    mov x4, #STREAMING_FROM
    mov x5, #STREAMING_FROM_SEAL
    tst w27, #1 << SEAL
    csel x4, x5, x4, ne
    cmp x2, x4
    b.lo 1f
    stp x0, x1, [sp, #PIECE]
    str x2, [sp, #SHARE]
    bl _rk_sme_enter
    str x0, [sp, #UNIT]
    mov x9, x0
    ldp x0, x1, [sp, #PIECE]
    ldr x2, [sp, #SHARE]
    cbz x9, 1f
    bl Lstreaming
    stp x0, x1, [sp, #PIECE]
    ldr x0, [sp, #UNIT]
    bl _rk_sme_leave
    ldp x0, x1, [sp, #PIECE]
    mov x2, #0
    b 8f
    // As many blocks as the rest needs, and one for the key of the hash
1:  add x4, x2, #64
    tst w27, #1 << FIRST
    csel x4, x4, x2, ne
    cmp x4, #128
    b.ls 3f
    cmp x4, #256
    b.ls 2f
    NEXT_PIECE 768, 10
    bl Lstream_12
    COVER 12
    cbnz x2, 1b
    b 8f
2:  NEXT_PIECE 256, 10
    bl Lstream_4
    COVER 4
    b 8f
3:  mov x4, #-1                         // no block may wait
    bl Lpoly
    bl Lstream_1
    tbz w27, #FIRST, 4f
    bl Lstart_hash
    ldr w6, [sp, #COUNTER]
    add w6, w6, #1
    str w6, [sp, #COUNTER]
    b 3b
4:  NEXT_PIECE 64, 1
    COVER 1
    cbnz x2, 3b
8:  tbz w27, #SEAL, 9f                  // the last blocks of a sealed text, and its end
    SEALED_WAITS
    sub x11, x1, x25
    and x11, x11, #15
    sub x10, x1, x11
    bl Lpoly_rest
9:  ldr x30, [sp, #LINK_TEXT]
    ret

// The state at the start for the key at \key, a counter and a nonce of three words
.macro MAKE_STATE key, nonce, counter
    adr x9, Lconstants
    ldr q0, [x9]
    ldp q1, q2, [\key]
    stp q0, q1, [sp, #STATE]
    str q2, [sp, #STATE + 32]
    ldr x10, [\nonce]
    ldr w11, [\nonce, #8]
    stp \counter, w10, [sp, #COUNTER]
    lsr x10, x10, #32
    stp w10, w11, [sp, #COUNTER + 8]
.endm

// Blocks up to number 2^32 - 1 are fine
.macro CHACHA20 name, mode
FUNC rk_\name
    lsr x9, x5, #6
    tst x5, #63
    cinc x9, x9, ne
    add x9, x9, w2, uxtw
    mov x10, #1 << 32
    cmp x9, x10
    b.hi 9f
    OPEN_FRAME
    MAKE_STATE x0, x1, w2
    mov x0, x3
    mov x1, x4
    mov x2, x5
    mov w27, #\mode
    mov x26, #0
    bl Ltext
    mov w0, #1
    CLOSE_FRAME
9:  mov w0, #0
    ret
.endm
CHACHA20 chacha20, 1 << STREAMING
CHACHA20 chacha20_neon, 0

FUNC rk_hchacha20
    OPEN_FRAME
    MAKE_STATE x0, x1, wzr
    ldp x10, x11, [x1]
    stp x10, x11, [sp, #COUNTER]
    str x2, [sp, #TEXT_OUT]
    bl Lstream_1
    // Here the sum with the start is not wanted
    ldr x2, [sp, #TEXT_OUT]
    ldr q0, [sp, #STREAM]
    ldr q1, [sp, #STREAM + 48]
    ldr q2, [sp, #STATE]
    ldr q3, [sp, #STATE + 48]
    sub v0.4s, v0.4s, v2.4s
    sub v1.4s, v1.4s, v3.4s
    stp q0, q1, [x2]
    CLOSE_FRAME

// ---- both together ------------------------------------------------------------------------------------------------------------------
LOCAL Lauthenticated
    mov x9, #(1 << 38) - 64
    cmp x5, x9
    b.hi 9f
    OPEN_FRAME
    mov w27, w8
    str x3, [sp, #EXTRA_BYTES]
    stp x5, x6, [sp, #TEXT_BYTES]
    str x7, [sp, #TAG]
    str x2, [sp, #EXTRA]
    MAKE_STATE x0, x1, wzr
    mov x0, x4
    mov x1, x6
    mov x2, x5
    // Block 0 of the stream is the key of the hash. A long text that is opened needs it first; the
    // others take it from the first piece
    cbz x2, 1f
    orr w27, w27, #1 << FIRST
    tbz w27, #OPEN, 2f
    cmp x2, #256 - 64
    b.ls 2f
1:  bl Lstream_1
    bl Lstart_hash
    mov w6, #1
    str w6, [sp, #COUNTER]
2:  bl Ltext
    ldr x12, [sp, #EXTRA_BYTES]
    ldr x13, [sp, #TEXT_BYTES]
    mov x5, #1
    bl Lpoly_block
    ldp x12, x13, [sp, #PAD]
    POLY_TAG
    ldr x9, [sp, #TAG]
    tbnz w27, #OPEN, 1f
    stp x6, x7, [x9]
    mov w0, #1
    b 8f
    // All of the tag is compared before anything is decided; a forged text leaves no trace
1:  ldp x10, x11, [x9]
    eor x10, x10, x6
    eor x11, x11, x7
    orr x10, x10, x11
    cmp x10, #0
    cset w0, eq
    b.eq 8f
    ldp x2, x1, [sp, #TEXT_BYTES]
    movi v0.16b, #0
2:  subs x2, x2, #16
    b.lo 3f
    str q0, [x1], #16
    b 2b
3:  adds x2, x2, #16
    b.eq 8f
4:  strb wzr, [x1], #1
    subs x2, x2, #1
    b.ne 4b
8:  CLOSE_FRAME
9:  mov w0, #0
    ret

.macro AUTHENTICATED name, mode
FUNC rk_\name
    mov w8, #\mode
    b Lauthenticated
.endm
AUTHENTICATED chacha20_poly1305_seal, 1 << SEAL | 1 << STREAMING
AUTHENTICATED chacha20_poly1305_open, 1 << OPEN | 1 << STREAMING
AUTHENTICATED chacha20_poly1305_seal_neon, 1 << SEAL
AUTHENTICATED chacha20_poly1305_open_neon, 1 << OPEN
