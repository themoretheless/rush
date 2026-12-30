// Search, count, compare and check of bytes. No function reads outside of its arrays.
//
//   rk_find_byte(p, n, byte) -> i             first i with p[i] = byte, -1 when there is none
//   rk_find_pair(p, n, a, b, distance) -> i   first i with p[i] = a and p[i + distance] = b,
//                                             -1 when there is none; distance from 1 on
//   rk_count_byte(p, n, byte) -> count
//   rk_find_difference(a, b, n) -> i          first i with a[i] != b[i], -1 when equal
//   rk_compare_bytes(a, b, n) -> -1, 0, 1     order of the first bytes that differ
//   rk_equal_secret(a, b, n) -> 0, 1          takes the same time for all contents
//   rk_utf8_check(p, n) -> i                  start of the first bad sequence, -1 when valid
//   rk_utf8_count(p, n) -> characters         of valid text
#include "kernels.inc"

// Bit masks of four vectors of 0 and -1 -> number of the first -1 among the 64 lanes in x5.
// v30 = 1, 2, 4 ... 128 twice
.macro FIRST_OF_64 a, b, c, d
    adr x5, Lbit_of_byte
    ldr q30, [x5]
    and v\a\().16b, v\a\().16b, v30.16b
    and v\b\().16b, v\b\().16b, v30.16b
    and v\c\().16b, v\c\().16b, v30.16b
    and v\d\().16b, v\d\().16b, v30.16b
    addp v\a\().16b, v\a\().16b, v\b\().16b
    addp v\c\().16b, v\c\().16b, v\d\().16b
    addp v\a\().16b, v\a\().16b, v\c\().16b
    addp v\a\().16b, v\a\().16b, v\a\().16b
    fmov x5, d\a
    rbit x5, x5
    clz x5, x5
.endm

// v\m of 0 and -1 -> x5: four bits per lane, 0 when there is no -1
.macro NIBBLES m
    shrn v\m\().8b, v\m\().8h, #4
    fmov x5, d\m
.endm

.macro FIRST_NIBBLE
    rbit x5, x5
    clz x5, x5
    lsr x5, x5, #2
.endm

.p2align 4
Lbit_of_byte:
    .byte 1, 2, 4, 8, 16, 32, 64, 128, 1, 2, 4, 8, 16, 32, 64, 128
// 16 bytes from place r on have their last r bytes set
Llast_bytes:
    .byte 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
    .byte -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1

// ---- one byte ------------------------------------------------------------------------------------------
FUNC rk_find_byte
    mov x3, x0
    cmp x1, #16
    b.lo 6f
    dup v31.16b, w2
    subs x1, x1, #128
    b.lo 3f
1:  ldp q0, q1, [x0]
    ldp q2, q3, [x0, #32]
    ldp q4, q5, [x0, #64]
    ldp q6, q7, [x0, #96]
.irp r, 0, 1, 2, 3, 4, 5, 6, 7
    cmeq v\r\().16b, v\r\().16b, v31.16b
.endr
    orr v16.16b, v0.16b, v1.16b
    orr v17.16b, v2.16b, v3.16b
    orr v18.16b, v4.16b, v5.16b
    orr v19.16b, v6.16b, v7.16b
    orr v16.16b, v16.16b, v17.16b
    orr v18.16b, v18.16b, v19.16b
    orr v20.16b, v16.16b, v18.16b
    NIBBLES 20
    cbnz x5, 2f
    add x0, x0, #128
    subs x1, x1, #128
    b.hs 1b
    b 3f
2:  NIBBLES 16
    cbz x5, 21f
    FIRST_OF_64 0, 1, 2, 3
    b 9f
21: FIRST_OF_64 4, 5, 6, 7
    add x0, x0, #64
    b 9f
3:  adds x1, x1, #128 - 16              // whole vectors, then the last 16 bytes
    b.lo 5f
4:  ldr q0, [x0]
    cmeq v0.16b, v0.16b, v31.16b
    NIBBLES 0
    cbnz x5, 8f
    add x0, x0, #16
    subs x1, x1, #16
    b.hs 4b
5:  cmn x1, #16
    b.eq 7f
    add x0, x0, x1
    ldr q0, [x0]
    cmeq v0.16b, v0.16b, v31.16b
    NIBBLES 0
    cbnz x5, 8f
7:  mov x0, #-1
    ret
8:  FIRST_NIBBLE
9:  add x0, x0, x5
    sub x0, x0, x3
    ret
    // Fewer than 16: the first and the last 8 or 4 side by side in one vector of x6 bytes
6:  add x4, x0, x1
    mov x6, #16
    tbz x1, #3, 61f
    ldr d0, [x0]
    ldur d1, [x4, #-8]
    mov v0.d[1], v1.d[0]
    b 62f
61: tbz x1, #2, 65f
    lsr x6, x6, #1
    ldr s0, [x0]
    ldur s1, [x4, #-4]
    mov v0.s[1], v1.s[0]
62: dup v31.16b, w2
    cmeq v0.16b, v0.16b, v31.16b
    NIBBLES 0
    cbz x5, 7b
    FIRST_NIBBLE
    cmp x5, x6
    b.hs 7b
    cmp x5, x6, lsr #1
    b.lo 63f
    sub x5, x5, x6
    add x5, x5, x1
63: mov x0, x5
    ret
65: cbz x1, 7b
    and w2, w2, #0xff
66: ldrb w5, [x0], #1
    cmp w5, w2
    b.eq 67f
    cmp x0, x4
    b.lo 66b
    b 7b
67: sub x0, x0, #1
    sub x0, x0, x3
    ret

// ---- two bytes at a distance ----------------------------------------------------------------------------
// 64 candidates a round, v\r = both bytes fit for 16 of them
.macro PAIR_AT r, second
    cmeq v\r\().16b, v\r\().16b, v30.16b
    cmeq v\second\().16b, v\second\().16b, v31.16b
    and v\r\().16b, v\r\().16b, v\second\().16b
.endm

FUNC rk_find_pair
    subs x1, x1, x4                     // number of candidates
    b.le 7f
    mov x6, x0
    add x4, x0, x4
    cmp x1, #16
    b.lo 6f
    dup v30.16b, w2
    dup v31.16b, w3
    subs x1, x1, #64
    b.lo 3f
1:  ldp q0, q1, [x0]
    ldp q2, q3, [x0, #32]
    ldp q4, q5, [x4]
    ldp q6, q7, [x4, #32]
    PAIR_AT 0, 4
    PAIR_AT 1, 5
    PAIR_AT 2, 6
    PAIR_AT 3, 7
    orr v16.16b, v0.16b, v1.16b
    orr v17.16b, v2.16b, v3.16b
    orr v16.16b, v16.16b, v17.16b
    NIBBLES 16
    cbnz x5, 2f
    add x0, x0, #64
    add x4, x4, #64
    subs x1, x1, #64
    b.hs 1b
    b 3f
2:  FIRST_OF_64 0, 1, 2, 3
    b 9f
3:  adds x1, x1, #64 - 16
    b.lo 5f
4:  ldr q0, [x0]
    ldr q4, [x4]
    PAIR_AT 0, 4
    NIBBLES 0
    cbnz x5, 8f
    add x0, x0, #16
    add x4, x4, #16
    subs x1, x1, #16
    b.hs 4b
5:  cmn x1, #16
    b.eq 7f
    add x0, x0, x1
    ldr q0, [x0]
    ldr q4, [x4, x1]
    PAIR_AT 0, 4
    NIBBLES 0
    cbnz x5, 8f
7:  mov x0, #-1
    ret
8:  FIRST_NIBBLE
9:  add x0, x0, x5
    sub x0, x0, x6
    ret
6:  and w2, w2, #0xff
    and w3, w3, #0xff
61: ldrb w5, [x0], #1
    ldrb w7, [x4], #1
    cmp w5, w2
    ccmp w7, w3, #0, eq
    b.eq 62f
    subs x1, x1, #1
    b.ne 61b
    b 7b
62: sub x0, x0, #1
    sub x0, x0, x6
    ret

// ---- counts ---------------------------------------------------------------------------------------------
// Lanes of 8 bits hold 255 rounds. \test sets v\r to -1 where the byte counts

.macro IS_BYTE r
    cmeq v\r\().16b, v\r\().16b, v31.16b
.endm
.macro IS_START r                       // every byte except the 2nd to 4th of a character
    cmgt v\r\().16b, v\r\().16b, v31.16b
.endm

.macro CLEAR r
    movi v\r\().16b, #0
.endm

// x0 = p, x1 = n; w2 and v31 for the two tests
.macro COUNT test, scalar_condition
    mov x6, #0
    movi v30.16b, #0
    cmp x1, #16
    b.lo 6f
1:  lsr x4, x1, #6
    mov x5, #255
    cmp x4, x5
    csel x4, x4, x5, lo                 // rounds of 64 bytes
    sub x1, x1, x4, lsl #6
    cbz x4, 3f
    CLEAR 16
    CLEAR 17
    CLEAR 18
    CLEAR 19
2:  ldp q0, q1, [x0]
    ldp q2, q3, [x0, #32]
    add x0, x0, #64
    \test 0
    \test 1
    \test 2
    \test 3
    sub v16.16b, v16.16b, v0.16b
    sub v17.16b, v17.16b, v1.16b
    sub v18.16b, v18.16b, v2.16b
    sub v19.16b, v19.16b, v3.16b
    subs x4, x4, #1
    b.ne 2b
    uaddlp v16.8h, v16.16b
    uadalp v16.8h, v17.16b
    uaddlp v18.8h, v18.16b
    uadalp v18.8h, v19.16b
    uaddlv s16, v16.8h
    uaddlv s18, v18.8h
    fmov w4, s16
    fmov w5, s18
    add x6, x6, x4
    add x6, x6, x5
    cmp x1, #64
    b.hs 1b
3:  subs x1, x1, #16
    b.lo 5f
4:  ldr q0, [x0], #16
    \test 0
    sub v30.16b, v30.16b, v0.16b
    subs x1, x1, #16
    b.hs 4b
5:  cmn x1, #16
    b.eq 7f
    ldr q0, [x0, x1]                    // the last 16 bytes, of which x1 + 16 are new
    adr x5, Llast_bytes + 16
    ldr q1, [x5, x1]
    \test 0
    and v0.16b, v0.16b, v1.16b
    sub v30.16b, v30.16b, v0.16b
7:  uaddlv h30, v30.16b
    fmov w4, s30
    add x0, x6, x4
    ret
6:  cbz x1, 63f
61: ldrsb w5, [x0], #1
    cmp w5, w2
    cinc x6, x6, \scalar_condition
    subs x1, x1, #1
    b.ne 61b
63: mov x0, x6
    ret
.endm

FUNC rk_count_byte
    dup v31.16b, w2
    sxtb w2, w2
    COUNT IS_BYTE, eq

FUNC rk_utf8_count
    mov w2, #-65                        // 0x80 to 0xbf are -128 to -65
    dup v31.16b, w2
    COUNT IS_START, gt

// ---- two arrays -------------------------------------------------------------------------------------------
FUNC rk_find_difference
    mov x3, x0
    cmp x2, #16
    b.lo 6f
    subs x2, x2, #64
    b.lo 3f
1:  ldp q0, q1, [x0]
    ldp q2, q3, [x0, #32]
    ldp q4, q5, [x1]
    ldp q6, q7, [x1, #32]
    cmeq v0.16b, v0.16b, v4.16b
    cmeq v1.16b, v1.16b, v5.16b
    cmeq v2.16b, v2.16b, v6.16b
    cmeq v3.16b, v3.16b, v7.16b
    and v16.16b, v0.16b, v1.16b
    and v17.16b, v2.16b, v3.16b
    and v16.16b, v16.16b, v17.16b
    NIBBLES 16
    cmn x5, #1
    b.ne 2f
    add x0, x0, #64
    add x1, x1, #64
    subs x2, x2, #64
    b.hs 1b
    b 3f
2:  mvn v0.16b, v0.16b
    mvn v1.16b, v1.16b
    mvn v2.16b, v2.16b
    mvn v3.16b, v3.16b
    FIRST_OF_64 0, 1, 2, 3
    b 9f
3:  adds x2, x2, #64 - 16
    b.lo 5f
4:  ldr q0, [x0]
    ldr q4, [x1]
    cmeq v0.16b, v0.16b, v4.16b
    NIBBLES 0
    mvn x5, x5
    cbnz x5, 8f
    add x0, x0, #16
    add x1, x1, #16
    subs x2, x2, #16
    b.hs 4b
5:  cmn x2, #16
    b.eq 7f
    add x0, x0, x2
    ldr q0, [x0]
    ldr q4, [x1, x2]
    cmeq v0.16b, v0.16b, v4.16b
    NIBBLES 0
    mvn x5, x5
    cbnz x5, 8f
7:  mov x0, #-1
    ret
8:  FIRST_NIBBLE
9:  add x0, x0, x5
    sub x0, x0, x3
    ret
6:  tbz x2, #3, 61f                     // the first 8 or 4 bytes, then the last
    ldr x4, [x0], #8
    ldr x5, [x1], #8
    eor x5, x4, x5
    cbnz x5, 64f
    sub x2, x2, #16
    ldr x4, [x0, x2]
    ldr x5, [x1, x2]
    eor x5, x4, x5
    add x2, x2, #8
    cbnz x5, 65f
    b 7b
61: tbz x2, #2, 62f
    ldr w4, [x0], #4
    ldr w5, [x1], #4
    eor w5, w4, w5
    cbnz x5, 64f
    sub x2, x2, #8
    ldr w4, [x0, x2]
    ldr w5, [x1, x2]
    eor w5, w4, w5
    add x2, x2, #4
    cbnz x5, 65f
    b 7b
62: cbz x2, 7b
63: ldrb w4, [x0], #1
    ldrb w5, [x1], #1
    cmp w4, w5
    b.ne 66f
    subs x2, x2, #1
    b.ne 63b
    b 7b
64: mov x2, #0
65: rbit x5, x5
    clz x5, x5
    add x0, x2, x5, lsr #3
    ret
66: sub x0, x0, #1
    sub x0, x0, x3
    ret

FUNC rk_compare_bytes
    mov x9, x30
    mov x10, x0
    mov x11, x1
    bl _rk_find_difference
    tbnz x0, #63, 1f
    ldrb w4, [x10, x0]
    ldrb w5, [x11, x0]
    cmp w4, w5
    cset w0, hi
    csinv w0, w0, wzr, hs
    ret x9
1:  mov w0, #0
    ret x9

// For checks of signatures: no branch and no address depends on the bytes
FUNC rk_equal_secret
    movi v2.16b, #0
    cmp x2, #16
    b.lo 3f
    subs x2, x2, #16
1:  ldr q0, [x0], #16
    ldr q1, [x1], #16
    eor v0.16b, v0.16b, v1.16b
    orr v2.16b, v2.16b, v0.16b
    subs x2, x2, #16
    b.hs 1b
    cmn x2, #16
    b.eq 5f
    ldr q0, [x0, x2]
    ldr q1, [x1, x2]
    eor v0.16b, v0.16b, v1.16b
    orr v2.16b, v2.16b, v0.16b
    b 5f
3:  mov w3, #0
    cbz x2, 42f
41: ldrb w4, [x0], #1
    ldrb w5, [x1], #1
    eor w4, w4, w5
    orr w3, w3, w4
    subs x2, x2, #1
    b.ne 41b
42: fmov s2, w3
5:  umaxv b2, v2.16b
    fmov w0, s2
    cmp w0, #0
    cset w0, eq
    ret

// ---- UTF-8 -------------------------------------------------------------------------------------------------
// Keiser and Lemire, "Validating UTF-8 in less than one instruction per byte" (2020). Every
// error shows in two neighbouring bytes: three tables, for the high and the low half of the
// first and the high half of the second, tell which errors are possible; an error is there when
// all three agree. The last bit means "two continuation bytes", which is right exactly where
// the second or third byte before is the start of a long character.

.set TOO_SHORT, 1                       // a start not followed by a continuation
.set TOO_LONG, 2                        // ASCII followed by one
.set OVERLONG_3, 4                      // e0 followed by 80 to 9f
.set TOO_LARGE, 8                       // f4 90 and more
.set SURROGATE, 16                      // ed a0 to ed bf
.set OVERLONG_2, 32                     // c0, c1
.set LIMITS_4, 64                       // f0 80 to f0 8f, f5 80 and more
.set TWO, 128
.set ALWAYS, TOO_SHORT | TOO_LONG | TWO

.p2align 4
Lutf8_tables:
    .byte TOO_LONG, TOO_LONG, TOO_LONG, TOO_LONG, TOO_LONG, TOO_LONG, TOO_LONG, TOO_LONG
    .byte TWO, TWO, TWO, TWO, TOO_SHORT | OVERLONG_2, TOO_SHORT, TOO_SHORT | OVERLONG_3 | SURROGATE, TOO_SHORT | TOO_LARGE | LIMITS_4

    .byte ALWAYS | OVERLONG_3 | OVERLONG_2 | LIMITS_4, ALWAYS | OVERLONG_2, ALWAYS, ALWAYS
    .byte ALWAYS | TOO_LARGE, ALWAYS | TOO_LARGE | LIMITS_4, ALWAYS | TOO_LARGE | LIMITS_4, ALWAYS | TOO_LARGE | LIMITS_4
    .byte ALWAYS | TOO_LARGE | LIMITS_4, ALWAYS | TOO_LARGE | LIMITS_4, ALWAYS | TOO_LARGE | LIMITS_4, ALWAYS | TOO_LARGE | LIMITS_4
    .byte ALWAYS | TOO_LARGE | LIMITS_4, ALWAYS | TOO_LARGE | LIMITS_4 | SURROGATE, ALWAYS | TOO_LARGE | LIMITS_4, ALWAYS | TOO_LARGE | LIMITS_4

    .byte TOO_SHORT, TOO_SHORT, TOO_SHORT, TOO_SHORT, TOO_SHORT, TOO_SHORT, TOO_SHORT, TOO_SHORT
    .byte TOO_LONG | OVERLONG_2 | TWO | OVERLONG_3 | LIMITS_4, TOO_LONG | OVERLONG_2 | TWO | OVERLONG_3 | TOO_LARGE
    .byte TOO_LONG | OVERLONG_2 | TWO | SURROGATE | TOO_LARGE, TOO_LONG | OVERLONG_2 | TWO | SURROGATE | TOO_LARGE
    .byte TOO_SHORT, TOO_SHORT, TOO_SHORT, TOO_SHORT
// the largest last bytes that leave no character open
    .byte -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, 0xef, 0xdf, 0xbf

// x with the vector \p before it; \a = errors its bytes allow the next ones, \pa = those of \p
.macro UTF8_VECTOR x, p, a, pa
    ushr v20.16b, v\x\().16b, #4
    and v21.16b, v\x\().16b, v27.16b
    tbl v22.16b, {v24.16b}, v20.16b
    tbl v21.16b, {v25.16b}, v21.16b
    tbl v20.16b, {v26.16b}, v20.16b
    and v\a\().16b, v22.16b, v21.16b
    ext v21.16b, v\pa\().16b, v\a\().16b, #15
    and v20.16b, v21.16b, v20.16b
    ext v21.16b, v\p\().16b, v\x\().16b, #14
    ext v22.16b, v\p\().16b, v\x\().16b, #13
    cmhs v21.16b, v21.16b, v28.16b      // e0 or more, only bit 7 is used
    cmhs v22.16b, v22.16b, v29.16b      // f0 or more
    orr v21.16b, v21.16b, v22.16b
    XOR_WITHOUT v20.16b, v20.16b, v21.16b, v30.16b
    orr v31.16b, v31.16b, v20.16b
.endm

// v0..v3 after the vector v16 with v17; branches to \bad
.macro UTF8_BLOCK bad
    UTF8_VECTOR 0, 16, 4, 17
    UTF8_VECTOR 1, 0, 5, 4
    UTF8_VECTOR 2, 1, 6, 5
    UTF8_VECTOR 3, 2, 17, 6
    mov v16.16b, v3.16b
    umaxp v20.4s, v31.4s, v31.4s
    fmov x4, d20
    cbnz x4, \bad
.endm

// the last vector leaves a character open
.macro UTF8_OPEN bad
    cmhi v20.16b, v16.16b, v23.16b
    umaxp v20.4s, v20.4s, v20.4s
    fmov x4, d20
    cbnz x4, \bad
.endm

.macro ALL_ASCII_64 otherwise
    orr v18.16b, v0.16b, v1.16b
    orr v19.16b, v2.16b, v3.16b
    orr v18.16b, v18.16b, v19.16b
    umaxv b18, v18.16b
    fmov w4, s18
    tbnz w4, #7, \otherwise
.endm

FUNC rk_utf8_check
    mov x3, x0
    add x2, x0, x1
    cmp x1, #64
    b.lo 10f
1:  ldp q0, q1, [x0]
    ldp q2, q3, [x0, #32]
    ALL_ASCII_64 2f
    add x0, x0, #64
    sub x1, x1, #64
    cmp x1, #64
    b.hs 1b
    cbz x1, 9f
2:  adr x5, Lutf8_tables
    ldp q24, q25, [x5]
    ldp q26, q23, [x5, #32]
    movi v27.16b, #0x0f
    movi v28.16b, #0xe0
    movi v29.16b, #0xf0
    movi v30.16b, #0x7f
    movi v31.16b, #0
    movi v16.16b, #0                    // what comes before counts as ASCII
    movi v17.16b, #TOO_LONG
    // Initially try the ASCII shortcut on every block. After four
    // further mixed blocks try once every eight. Still check errors
    // in each block so the scalar replay starts at the same byte.
    mov x11, #4
    mov x12, #1
    cmp x1, #64
    b.lo 5f
3:  UTF8_BLOCK 20f
    add x0, x0, #64
    sub x1, x1, #64
    cmp x1, #64
    b.lo 4f
    ldp q0, q1, [x0]
    ldp q2, q3, [x0, #32]
    subs x12, x12, #1
    b.gt 3b
    ALL_ASCII_64 18f
    UTF8_OPEN 20f
    b 1b
4:  cbnz x1, 5f
    UTF8_OPEN 20f
9:  mov x0, #-1
    ret
    // fewer than 64 bytes with zeros behind them: an open character at the end is an error there
5:  stp xzr, xzr, [sp, #-64]!
    stp xzr, xzr, [sp, #16]
    stp xzr, xzr, [sp, #32]
    stp xzr, xzr, [sp, #48]
    mov x10, x30
    mov x5, sp
    mov x6, x0
    mov x7, x1
    bl _rk_copy_below_64
    mov x30, x10
    ldp q2, q3, [sp, #32]
    ldp q0, q1, [sp], #64
    UTF8_BLOCK 20f
    b 9b

18: subs x11, x11, #1
    b.gt 3b
    mov x12, #8
    b 3b

    // short texts are mostly ASCII
10: cmp x1, #16
    b.lo 12f
    ldr q0, [x0]
    ldur q1, [x2, #-16]
    orr v0.16b, v0.16b, v1.16b
    cmp x1, #32
    b.lo 11f
    ldr q2, [x0, #16]
    ldur q3, [x2, #-32]
    orr v2.16b, v2.16b, v3.16b
    orr v0.16b, v0.16b, v2.16b
11: umaxv b0, v0.16b
    fmov w4, s0
    tbnz w4, #7, 2b
    b 9b
12: tbz x1, #3, 13f
    ldr x4, [x0]
    ldur x5, [x2, #-8]
    orr x4, x4, x5
    tst x4, #0x8080808080808080
    b.ne 2b
    b 9b
13: tbz x1, #2, 15f
    ldr w4, [x0]
    ldur w5, [x2, #-4]
    orr w4, w4, w5
    tst w4, #0x80808080
    b.ne 2b
    b 9b
15: cbz x1, 9b
    mov x6, x0
14: ldrsb w4, [x6], #1
    tbnz w4, #31, 2b
    cmp x6, x2
    b.lo 14b
    b 9b

    // There is an error behind x0 or in the character open there: go back to its start, then
    // one character after the other
20: mov x5, #3
21: cmp x0, x3
    b.eq 30f
    ldrb w4, [x0, #-1]!
    cmp w4, #0xc0
    b.hs 30f
    tbz w4, #7, 22f
    subs x5, x5, #1
    b.ne 21b
    add x0, x0, #2                      // three continuation bytes: the character is complete
22: add x0, x0, #1
30: cmp x0, x2
    b.hs 9b
    ldrb w4, [x0]
    tbnz w4, #7, 31f
    add x0, x0, #1
    b 30b
31: sub x5, x2, x0
    cmp w4, #0xc2
    b.lo 40f
    cmp x5, #2
    b.lo 40f
    ldrb w6, [x0, #1]
    and w7, w6, #0xc0
    cmp w7, #0x80
    b.ne 40f
    mov x8, #2
    cmp w4, #0xe0
    b.lo 33f
    b.ne 32f
    cmp w6, #0xa0
    b.lo 40f
32: cmp w4, #0xed
    b.ne 34f
    cmp w6, #0xa0
    b.hs 40f
34: cmp x5, #3
    b.lo 40f
    ldrb w7, [x0, #2]
    and w7, w7, #0xc0
    cmp w7, #0x80
    b.ne 40f
    mov x8, #3
    cmp w4, #0xf0
    b.lo 33f
    b.ne 35f
    cmp w6, #0x90
    b.lo 40f
35: cmp w4, #0xf4
    b.hi 40f
    b.ne 36f
    cmp w6, #0x90
    b.hs 40f
36: cmp x5, #4
    b.lo 40f
    ldrb w7, [x0, #3]
    and w7, w7, #0xc0
    cmp w7, #0x80
    b.ne 40f
    mov x8, #4
33: add x0, x0, x8
    b 30b
40: sub x0, x0, x3
    ret
