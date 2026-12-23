// Bytes as text: base64 (RFC 4648) and hexadecimal digits. out must not overlap p; no function
// reads or writes outside of its arrays.
//
//   rk_base64_encode(p, n, out, flags) -> characters written
//   rk_base64_decode(p, n, out, flags) -> bytes written, or -1 - i when the text is wrong at i
//        flags: 1 = the alphabet for file names and URLs (- and _ in place of + and /),
//               2 = without the = at the end
//        Only what the encoder writes is accepted: no spaces, no unused bits
//   rk_hex_encode(p, n, out, upper) -> 2 n        upper = 1: digits A to F, 0: a to f
//   rk_hex_decode(p, n, out) -> n / 2, or -1 - i  takes both kinds of digits
#include "kernels.inc"

.set URL_ALPHABET, 0                    // bits of flags
.set NO_PADDING, 1

.p2align 4
Lalphabet:
    .ascii "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    .ascii "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"

// For the characters from '+' to 'z': 0x80 + value, 0 when there is none
.set FIRST_CHARACTER, 0x2b
.macro VALUES_BEHIND_DIGITS slash_like  // ':' to '`'
    .byte 0, 0, 0, 0, 0, 0, 0
    .byte 0x80, 0x81, 0x82, 0x83, 0x84, 0x85, 0x86, 0x87, 0x88, 0x89, 0x8a, 0x8b, 0x8c
    .byte 0x8d, 0x8e, 0x8f, 0x90, 0x91, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99
    .byte 0, 0, 0, 0, \slash_like, 0
    .byte 0x9a, 0x9b, 0x9c, 0x9d, 0x9e, 0x9f, 0xa0, 0xa1, 0xa2, 0xa3, 0xa4, 0xa5, 0xa6
    .byte 0xa7, 0xa8, 0xa9, 0xaa, 0xab, 0xac, 0xad, 0xae, 0xaf, 0xb0, 0xb1, 0xb2, 0xb3
.endm
.set CHARACTERS, 80
Lvalues:
    .byte 0xbe, 0, 0, 0, 0xbf, 0xb4, 0xb5, 0xb6, 0xb7, 0xb8, 0xb9, 0xba, 0xbb, 0xbc, 0xbd
    VALUES_BEHIND_DIGITS 0
    .byte 0, 0, 0xbe, 0, 0, 0xb4, 0xb5, 0xb6, 0xb7, 0xb8, 0xb9, 0xba, 0xbb, 0xbc, 0xbd
    VALUES_BEHIND_DIGITS 0xbf
    .p2align 4

Lhex_digits:
    .ascii "0123456789abcdef0123456789ABCDEF"

// ---- base64 --------------------------------------------------------------------------------------------
// 48 bytes in v0..v2, one of three in each -> 64 characters, one of four in each of v4..v7
.macro ENCODE_48
    ushr v4.16b, v0.16b, #2
    ushr v5.16b, v1.16b, #4
    sli v5.16b, v0.16b, #4
    ushr v6.16b, v2.16b, #6
    sli v6.16b, v1.16b, #2
    and v5.16b, v5.16b, v31.16b
    and v6.16b, v6.16b, v31.16b
    and v7.16b, v2.16b, v31.16b
    tbl v4.16b, {v16.16b, v17.16b, v18.16b, v19.16b}, v4.16b
    tbl v5.16b, {v16.16b, v17.16b, v18.16b, v19.16b}, v5.16b
    tbl v6.16b, {v16.16b, v17.16b, v18.16b, v19.16b}, v6.16b
    tbl v7.16b, {v16.16b, v17.16b, v18.16b, v19.16b}, v7.16b
.endm

FUNC rk_base64_encode
    mov x10, x30
    mov x11, x2
    adr x5, Lalphabet
    ubfx x6, x3, #URL_ALPHABET, #1
    add x5, x5, x6, lsl #6
    ldp q16, q17, [x5]
    ldp q18, q19, [x5, #32]
    movi v31.16b, #0x3f
    subs x1, x1, #48
    b.lo 2f
1:  ld3 {v0.16b, v1.16b, v2.16b}, [x0], #48
    ENCODE_48
    st4 {v4.16b, v5.16b, v6.16b, v7.16b}, [x2], #64
    subs x1, x1, #48
    b.hs 1b
2:  adds x7, x1, #48
    b.eq 4f
    // The rest with zeros behind it, in a buffer
    sub sp, sp, #64
    mov x5, sp
    mov x6, x0
    mov x12, x7
    stp xzr, xzr, [sp]
    stp xzr, xzr, [sp, #16]
    stp xzr, xzr, [sp, #32]
    bl _rk_copy_below_64
    mov x6, sp
    ld3 {v0.16b, v1.16b, v2.16b}, [x6]
    ENCODE_48
    st4 {v4.16b, v5.16b, v6.16b, v7.16b}, [x6]
    add x7, x12, x12, lsl #1            // 4/3 of the bytes, rounded up
    add x7, x7, x12
    add x7, x7, #2
    mov x8, #3
    udiv x7, x7, x8
    mov x12, x7
    mov x5, x2
    bl _rk_copy_below_64
    add x2, x2, x12
    add sp, sp, #64
    tbnz x3, #NO_PADDING, 4f
    mov w5, #'='
3:  tst x12, #3
    b.eq 4f
    strb w5, [x2], #1
    add x12, x12, #1
    b 3b
4:  sub x0, x2, x11
    ret x10

// Characters in v0..v3, one of four in each -> 48 bytes in v0, v1, v3; bit 7 of every byte of
// v7 is set when all were in the alphabet
.macro DECODE_64
    sub v0.16b, v0.16b, v30.16b
    sub v1.16b, v1.16b, v30.16b
    sub v2.16b, v2.16b, v30.16b
    sub v3.16b, v3.16b, v30.16b
    CHARACTER_VALUE 4, 0
    CHARACTER_VALUE 5, 1
    CHARACTER_VALUE 6, 2
    CHARACTER_VALUE 7, 3
    and v0.16b, v4.16b, v5.16b
    and v1.16b, v6.16b, v7.16b
    mov v3.16b, v7.16b
    and v7.16b, v0.16b, v1.16b
    ushr v0.16b, v5.16b, #4
    sli v0.16b, v4.16b, #2
    ushr v1.16b, v6.16b, #2
    sli v1.16b, v5.16b, #4
    sli v3.16b, v6.16b, #6
.endm
.macro CHARACTER_VALUE value, place
    tbl v\value\().16b, {v16.16b, v17.16b, v18.16b, v19.16b}, v\place\().16b
    sub v\place\().16b, v\place\().16b, v31.16b
    tbx v\value\().16b, {v20.16b}, v\place\().16b
.endm

FUNC rk_base64_decode
    mov x10, x30
    mov x11, x2
    mov x12, x0                         // start of the text
    mov x13, x1
    tbnz x3, #NO_PADDING, 1f
    tst x1, #3
    b.ne 8f
    cbz x1, 1f
    sub x5, x1, #1                      // one or two = at the end
    ldrb w6, [x0, x5]
    cmp w6, #'='
    csel x1, x5, x1, eq
    b.ne 1f
    sub x5, x1, #1
    ldrb w6, [x0, x5]
    cmp w6, #'='
    csel x1, x5, x1, eq
1:  and x5, x1, #3
    cmp x5, #1
    b.eq 8f
    adr x5, Lvalues
    ubfx x6, x3, #URL_ALPHABET, #1
    mov w7, #CHARACTERS
    madd x5, x6, x7, x5
    ldp q16, q17, [x5]
    ldp q18, q19, [x5, #32]
    ldr q20, [x5, #64]
    movi v30.16b, #FIRST_CHARACTER
    movi v31.16b, #64
    subs x1, x1, #64
    b.lo 3f
2:  ld4 {v0.16b, v1.16b, v2.16b, v3.16b}, [x0]
    DECODE_64
    uminv b7, v7.16b
    fmov w5, s7
    tbz w5, #7, 6f
    add x0, x0, #64
    mov v2.16b, v3.16b
    st3 {v0.16b, v1.16b, v2.16b}, [x2], #48
    subs x1, x1, #64
    b.hs 2b
3:  adds x7, x1, #64
    b.eq 5f
    // The rest with zeros behind it
    sub sp, sp, #64
    movi v0.16b, #'A'
    stp q0, q0, [sp]
    stp q0, q0, [sp, #32]
    mov x5, sp
    mov x6, x0
    mov x1, x7
    bl _rk_copy_below_64
    mov x6, sp
    ld4 {v0.16b, v1.16b, v2.16b, v3.16b}, [x6]
    DECODE_64
    uminv b7, v7.16b
    fmov w5, s7
    tbz w5, #7, 7f
    mov v2.16b, v3.16b
    st3 {v0.16b, v1.16b, v2.16b}, [x6]
    add x7, x1, x1, lsl #1
    lsr x7, x7, #2
    tst x1, #3
    b.eq 4f
    ldrb w5, [x6, x7]                   // the bits that are left over must be zero
    cbnz w5, 9f
4:  mov x5, x2
    add x2, x2, x7
    bl _rk_copy_below_64
    add sp, sp, #64
5:  sub x0, x2, x11
    ret x10
    // A bad character from x0 on
7:  add sp, sp, #64
6:  adr x5, Lvalues
    ubfx x6, x3, #URL_ALPHABET, #1
    mov w7, #CHARACTERS
    madd x5, x6, x7, x5
61: ldrb w6, [x0], #1
    sub w6, w6, #FIRST_CHARACTER
    cmp w6, #CHARACTERS
    b.hs 62f
    ldrb w7, [x5, x6]
    cbnz w7, 61b
62: sub x0, x12, x0                     // -1 - (its place)
    ret x10
8:  mvn x0, x13                         // the text ends too early
    ret x10
9:  add sp, sp, #64
    add x0, x0, x1
    sub x0, x12, x0
    ret x10

// ---- hexadecimal digits -----------------------------------------------------------------------------------
.macro HEX_16 high, low
    ushr v\high\().16b, v\low\().16b, #4
    and v\low\().16b, v\low\().16b, v31.16b
    tbl v\high\().16b, {v16.16b}, v\high\().16b
    tbl v\low\().16b, {v16.16b}, v\low\().16b
.endm

FUNC rk_hex_encode
    mov x10, x30
    lsl x11, x1, #1
    adr x5, Lhex_digits
    ubfx x6, x3, #0, #1
    add x5, x5, x6, lsl #4
    ldr q16, [x5]
    movi v31.16b, #15
    subs x1, x1, #32
    b.lo 2f
1:  ldr q1, [x0]
    ldr q3, [x0, #16]
    add x0, x0, #32
    HEX_16 0, 1
    HEX_16 2, 3
    st2 {v0.16b, v1.16b}, [x2], #32
    st2 {v2.16b, v3.16b}, [x2], #32
    subs x1, x1, #32
    b.hs 1b
2:  adds x7, x1, #32
    b.eq 3f
    sub sp, sp, #64
    mov x5, sp
    mov x6, x0
    lsl x12, x7, #1
    bl _rk_copy_below_64
    ldp q1, q3, [sp]
    HEX_16 0, 1
    HEX_16 2, 3
    zip1 v4.16b, v0.16b, v1.16b
    zip2 v5.16b, v0.16b, v1.16b
    zip1 v6.16b, v2.16b, v3.16b
    zip2 v7.16b, v2.16b, v3.16b
    stp q4, q5, [sp]
    stp q6, q7, [sp, #32]
    mov x5, x2
    mov x6, sp
    mov x7, x12
    bl _rk_copy_below_64
    add sp, sp, #64
3:  mov x0, x11
    ret x10

// Digits -> values; others give 16 or more. '0' to '9' move to the end of the range of a byte,
// then 6 less, where the difference stops at 0, leaves a gap below them. The letters:
// (c | 32) - 'a' + 10, where the sum stops at 255
.macro DIGIT_VALUE r
    add v18.16b, v\r\().16b, v26.16b
    uqsub v18.16b, v18.16b, v27.16b
    add v18.16b, v18.16b, v28.16b
    orr v19.16b, v\r\().16b, v29.16b
    sub v19.16b, v19.16b, v30.16b
    uqadd v19.16b, v19.16b, v31.16b
    umin v\r\().16b, v18.16b, v19.16b
.endm

// 64 digits in v0..v3 -> 32 bytes in v1 and v3; branches to \bad
.macro DECODE_HEX_64 bad
    DIGIT_VALUE 0
    DIGIT_VALUE 1
    DIGIT_VALUE 2
    DIGIT_VALUE 3
    orr v4.16b, v0.16b, v1.16b
    orr v5.16b, v2.16b, v3.16b
    orr v4.16b, v4.16b, v5.16b
    umaxv b4, v4.16b
    fmov w5, s4
    cmp w5, #15
    b.hi \bad
    sli v1.16b, v0.16b, #4
    sli v3.16b, v2.16b, #4
.endm

FUNC rk_hex_decode
    mov x10, x30
    mov x12, x0
    tbnz x1, #0, 8f
    lsr x11, x1, #1
    movi v25.16b, #'0'
    movi v26.16b, #255 - '9'
    movi v27.16b, #6
    movi v28.16b, #256 - 0xf0
    movi v29.16b, #32
    movi v30.16b, #'a'
    movi v31.16b, #10
    subs x1, x1, #64
    b.lo 2f
1:  ld2 {v0.16b, v1.16b}, [x0]
    add x6, x0, #32
    ld2 {v2.16b, v3.16b}, [x6]
    DECODE_HEX_64 6f
    add x0, x0, #64
    stp q1, q3, [x2], #32
    subs x1, x1, #64
    b.hs 1b
2:  adds x7, x1, #64
    b.eq 3f
    sub sp, sp, #64
    stp q25, q25, [sp]
    stp q25, q25, [sp, #32]
    mov x5, sp
    mov x6, x0
    mov x13, x7
    bl _rk_copy_below_64
    mov x5, sp
    ld2 {v0.16b, v1.16b}, [x5], #32
    ld2 {v2.16b, v3.16b}, [x5]
    DECODE_HEX_64 7f
    stp q1, q3, [sp]
    mov x5, x2
    mov x6, sp
    lsr x7, x13, #1
    bl _rk_copy_below_64
    add sp, sp, #64
3:  mov x0, x11
    ret x10
7:  add sp, sp, #64
6:  ldrb w6, [x0], #1
    sub w7, w6, #'0'
    cmp w7, #10
    b.lo 6b
    orr w7, w6, #32
    sub w7, w7, #'a'
    cmp w7, #6
    b.lo 6b
    sub x0, x12, x0
    ret x10
8:  mvn x0, x1
    ret x10
