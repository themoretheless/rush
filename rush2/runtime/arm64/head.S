// The fields of an HTTP head, 64 bytes at a time. Every rule that two programs could read differently is checked here, so that nobody can
// hide a second request in the first one: a name is made of the signs that RFC 9110 allows (5.6.2) and ends at the colon, a line ends with
// CR LF and with nothing else, no line goes on in the next one, and no control character stands anywhere.
#include "rt.inc"

// Results below zero; the library knows these numbers and finds the words for what stands at the place
#define HEAD_MORE 1                     // the empty line at the end has not come yet
#define HEAD_LINE 2                     // in a value: a control character, or the end of a line that is not CR LF
#define HEAD_NAME 3                     // in a name: a sign that it cannot have, a space at the beginning of the line, or no colon
#define HEAD_MANY 4                     // more fields than there is room for

CONSTANTS
.p2align 4
// The upper four bits of a byte choose the bit of a row, the lower four the byte of a column; a sign belongs to the set when they meet
Lrows:
    .byte 1, 2, 4, 8, 16, 32, 64, 128, 0, 0, 0, 0, 0, 0, 0, 0
Lname_signs:                            // letters, digits and !#$%&'*+-.^_`|~
    .byte 0xe8, 0xfc, 0xf8, 0xfc, 0xfc, 0xfc, 0xfc, 0xfc, 0xf8, 0xf8, 0xf4, 0x54, 0xd0, 0x54, 0xf4, 0x70
Lcontrols:                              // 0 to 31 without the tab, and 127
    .byte 3, 3, 3, 3, 3, 3, 3, 3, 3, 2, 3, 3, 3, 3, 3, 0x83
Lweights:
    .byte 1, 2, 4, 8, 16, 32, 64, 128, 1, 2, 4, 8, 16, 32, 64, 128
.text

// Sixteen bytes: \name gets 255 where a sign of a name stands, \control where a control character stands
.macro CLASSES name, control, bytes
    ushr v6.16b, \bytes\().16b, #4
    and v7.16b, \bytes\().16b, v20.16b
    tbl v6.16b, {v16.16b}, v6.16b
    tbl \name\().16b, {v17.16b}, v7.16b
    tbl \control\().16b, {v18.16b}, v7.16b
    cmtst \name\().16b, \name\().16b, v6.16b
    cmtst \control\().16b, \control\().16b, v6.16b
    and \name\().16b, \name\().16b, v19.16b
    and \control\().16b, \control\().16b, v19.16b
.endm

// The block at x9: x10 has a bit for each byte that cannot stand in a name, x11 for each control character
.macro BLOCK
    ldp q0, q1, [x9]
    ldp q2, q3, [x9, #32]
    CLASSES v21, v25, v0
    CLASSES v22, v26, v1
    CLASSES v23, v27, v2
    CLASSES v24, v28, v3
    addp v21.16b, v21.16b, v22.16b
    addp v23.16b, v23.16b, v24.16b
    addp v25.16b, v25.16b, v26.16b
    addp v27.16b, v27.16b, v28.16b
    addp v21.16b, v21.16b, v23.16b
    addp v25.16b, v25.16b, v27.16b
    addp v21.16b, v21.16b, v25.16b
    fmov x10, d21
    mov x11, v21.d[1]
    mvn x10, x10
.endm

// rt_head_fields(text, n, from, out, room, place) -> number of fields, or minus HEAD_*
// Reads the lines from text[from] to the empty one. For each field `out` gets four numbers of 32 bits: beginning and end of the name,
// beginning and end of the value without the spaces around it. `place` gets the position behind the empty line, or of what is wrong.
// The text is read in whole blocks that contain one of its bytes at least, which never touches a page that is not its own.
FUNC rt_head_fields
    add x6, x0, x2                      // where this line begins
    add x7, x0, x1
    mov x8, #0
    cmp x2, x1
    b.hs Lmore
    ADDRESS x12, Lrows
    ldp q16, q17, [x12]
    ldp q18, q19, [x12, #32]
    movi v20.16b, #15
    and x9, x6, #~63
    BLOCK
Lname:
    mov x13, x6                         // looks for the end of the name from here on
Lname_from:
    sub x12, x13, x9
    cmp x12, #64
    b.hs Lname_next
    lsr x12, x10, x13                   // the place in the block is the lowest six bits of the address
    cbz x12, Lname_next
    rbit x12, x12
    clz x12, x12
    add x13, x13, x12
    cmp x13, x7
    b.hs Lmore
    ldrb w12, [x13]
    cmp w12, #':'
    ccmp x13, x6, #4, eq                // a line cannot begin with the colon
    b.eq Lodd
    add x14, x13, #1                    // the value begins here
    mov x15, x14
Lvalue_from:
    sub x12, x15, x9
    cmp x12, #64
    b.hs Lvalue_next
    lsr x12, x11, x15
    cbz x12, Lvalue_next
    rbit x12, x12
    clz x12, x12
    add x15, x15, x12
    cmp x15, x7
    b.hs Lmore
    ldrb w12, [x15]
    cmp w12, #13
    b.ne Lline
    add x16, x15, #1
    cmp x16, x7
    b.hs Lmore
    ldrb w12, [x16]
    cmp w12, #10
    b.ne Lline
    cmp x8, x4
    b.hs Lmany
Lbefore:                                // the CR stops it at the latest
    ldrb w12, [x14]
    cmp w12, #' '
    ccmp w12, #9, #4, ne
    b.ne Lbehind
    add x14, x14, #1
    b Lbefore
Lbehind:
    cmp x15, x14
    b.eq Lfield
    ldrb w12, [x15, #-1]
    cmp w12, #' '
    ccmp w12, #9, #4, ne
    b.ne Lfield
    sub x15, x15, #1
    b Lbehind
Lfield:
    sub x6, x6, x0
    sub x13, x13, x0
    sub x14, x14, x0
    sub x15, x15, x0
    stp w6, w13, [x3], #8
    stp w14, w15, [x3], #8
    add x8, x8, #1
    add x6, x16, #1
    b Lname

Lname_next:
    add x9, x9, #64
    cmp x9, x7
    b.hs Lmore
    BLOCK
    cmp x13, x9                         // a line can begin with the second byte of a block
    csel x13, x13, x9, hi
    b Lname_from
Lvalue_next:
    add x9, x9, #64
    cmp x9, x7
    b.hs Lmore
    BLOCK
    mov x15, x9
    b Lvalue_from

    // A byte that is no sign of a name: the empty line at the end, or something is wrong
Lodd:
    mov x15, x13
    mov x9, #-HEAD_NAME
    cmp w12, #13
    ccmp x13, x6, #0, eq
    b.ne Lwrong
    add x16, x13, #1
    cmp x16, x7
    b.hs Lmore
    ldrb w12, [x16]
    cmp w12, #10
    b.ne Lline
    sub x16, x16, x0
    add x16, x16, #1
    str x16, [x5]
    mov x0, x8
    ret

Lmany:
    mov x15, x6
    mov x9, #-HEAD_MANY
    b Lwrong
Lmore:
    mov x15, x7
    mov x9, #-HEAD_MORE
    b Lwrong
Lline:
    mov x9, #-HEAD_LINE
Lwrong:
    sub x15, x15, x0
    str x15, [x5]
    mov x0, x9
    ret
