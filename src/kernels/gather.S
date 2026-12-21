#include "defs.inc"

// Dense gather over variable-length binary fields, for --io programs.
// The span table is [stride, prefix_count, prefix..., rows...]. Every
// span word packs byte offset in the high u32 and byte length in the low.
// Copy the prefix once, then each selected row. Return byte count or -22.
// An error may leave a partial copy, but never an out-of-bounds write.
.section __TEXT,__text,regular,pure_instructions
.p2align 4
.globl _rush_io_gather8
_rush_io_gather8:
    cbz x0, Lg_bad
    cbz x1, Lg_bad
    cbz x2, Lg_bad
    cbz x5, Lg_bad
    cbz x6, Lg_bad
    cbz x7, Lg_bad
    cmp x0, x5
    b.eq Lg_bad
    cmp x1, x6
    b.eq Lg_bad
    cmp x1, x7
    b.eq Lg_bad
    cmp x2, x6
    b.eq Lg_bad
    cmp x2, x7
    b.eq Lg_bad
    cmp x6, x7
    b.eq Lg_bad
    ldp x2, x9, [x2, #BUF_DATA_OFF]
    subs x9, x9, x3
    b.lo Lg_bad
    cmp x9, x4
    b.lo Lg_bad
    add x2, x2, x3, lsl #3
    ldp x1, x10, [x1, #BUF_DATA_OFF]
    subs x10, x10, #2
    b.lo Lg_bad
    ldp x3, x11, [x1], #16
    // High 32 bits optionally give the first logical row ID.
    tbnz x3, #63, Lg_bad
    lsr x9, x3, #32
    fmov d4, x9
    mov w3, w3
    cbz x3, Lg_bad
    tbnz x3, #31, Lg_bad
    subs x10, x10, x11
    b.lo Lg_bad
    madd x9, x3, x4, x11
    ldp x6, x12, [x6, #BUF_DATA_OFF]
    cmp x12, x9
    b.lo Lg_bad
    ldp x7, x12, [x7, #BUF_DATA_OFF]
    cmp x12, x9
    b.lo Lg_bad
    ldp x0, x8, [x0, #BUF_DATA_OFF]
    ldp x5, x9, [x5, #BUF_DATA_OFF]
    mov x12, x1
    add x1, x1, x11, lsl #3
    mov x13, #0
    udiv x10, x10, x3
    cbnz x11, Lg_item
Lg_row:
    cbz x4, Lg_done
    ldr x14, [x2], #8
    fmov x12, d4
    sub x14, x14, x12
    cmp x14, x10
    b.hs Lg_bad
    mul x14, x14, x3
    sub x4, x4, #1
    mov x11, x3
    add x12, x1, x14, lsl #3
Lg_item:
    ldr x14, [x12], #8
    lsr x15, x14, #32
    mov w14, w14
    add x16, x15, x14
    cmp x16, x8
    b.hi Lg_bad
    add x16, x13, x14
    cmp x16, x9
    b.hi Lg_bad
    str x13, [x6], #8
    str x14, [x7], #8
    add x15, x0, x15
    add x13, x5, x13
    cmp x14, #8
    b.lo Lg_short
    cmp x14, #16
    b.hi Lg_wide
    sub x14, x14, #8
    ldr x17, [x15]
    ldr x15, [x15, x14]
    str x17, [x13]
    str x15, [x13, x14]
    b Lg_next
Lg_short:
    cbz x14, Lg_next
    tbz x14, #2, Lg_tiny
    sub x14, x14, #4
    ldr w17, [x15]
    ldr w15, [x15, x14]
    str w17, [x13]
    str w15, [x13, x14]
    b Lg_next
Lg_tiny:
    ldrb w17, [x15]
    strb w17, [x13]
    tbz x14, #1, Lg_next
    sub x14, x14, #2
    ldrh w17, [x15, x14]
    strh w17, [x13, x14]
    b Lg_next
Lg_wide:
    cmp x14, #64
    b.hs Lg_wide_blocks
    cmp x14, #32
    b.hi Lg_wide_medium
    // First and last vectors cover 17..32 bytes without passing the span end.
    sub x14, x14, #16
    ldr q0, [x15]
    str q0, [x13]
    ldr q0, [x15, x14]
    str q0, [x13, x14]
    // Duplicate the epilogue so this hot path falls through.
    mov x13, x16
    subs x11, x11, #1
    b.ne Lg_item
    b Lg_row
Lg_wide_medium:
    // Four overlapping vectors cover 33..63 bytes.
    sub x17, x14, #32
    sub x14, x14, #16
    ldr q0, [x15]
    str q0, [x13]
    ldr q0, [x15, #16]
    str q0, [x13, #16]
    ldr q0, [x15, x17]
    str q0, [x13, x17]
    ldr q0, [x15, x14]
    str q0, [x13, x14]
    b Lg_next
    // Keep the 64-byte copy loop on a fetch boundary.
    .p2align 4
Lg_wide_blocks:
2:
    ldp q0, q1, [x15], #32
    ldp q2, q3, [x15], #32
    stp q0, q1, [x13], #32
    stp q2, q3, [x13], #32
    sub x14, x14, #64
    cmp x14, #64
    b.hs 2b
    cbz x14, Lg_next
    cmp x14, #32
    b.hi Lg_wide_block_medium
    cmp x14, #16
    b.ls Lg_wide_block_tail
    ldr q0, [x15]
    str q0, [x13]
Lg_wide_block_tail:
    // End at the span boundary, overlapping only bytes already copied.
    sub x17, x14, #16
    ldr q0, [x15, x17]
    str q0, [x13, x17]
    b Lg_next
Lg_wide_block_medium:
    sub x17, x14, #32
    sub x14, x14, #16
    ldr q0, [x15]
    str q0, [x13]
    ldr q0, [x15, #16]
    str q0, [x13, #16]
    ldr q0, [x15, x17]
    str q0, [x13, x17]
    ldr q0, [x15, x14]
    str q0, [x13, x14]
    b Lg_next
Lg_next:
    mov x13, x16
    subs x11, x11, #1
    b.ne Lg_item
    b Lg_row
Lg_done:
    mov x0, x13
    ret
Lg_bad:
    mov x0, #-22
    ret

// Write a possibly repeating arithmetic progression, wrapping as i64.
// ramp64(out, start, count, value, step, period). Zero period = no repeat.
.p2align 4
.globl _rush_io_ramp64
_rush_io_ramp64:
    cbz x0, Lg_bad
    ldp x8, x9, [x0, #BUF_DATA_OFF]
    subs x9, x9, x1
    b.lo Lg_bad
    cmp x9, x2
    b.lo Lg_bad
    tbnz x5, #63, Lg_bad
    add x8, x8, x1, lsl #3
    mov x0, x2
    cbz x2, 3f
    mov x10, x3
    mov x9, x5
1:
    str x3, [x8], #8
    add x3, x3, x4
    subs x9, x9, #1
    csel x9, x5, x9, eq
    csel x3, x10, x3, eq
    subs x2, x2, #1
    b.ne 1b
3:
    ret

// Append a sequence of [offset:32, length:32] descriptors to dst at
// the supplied byte offset. All descriptors and source spans are checked.
// Return final byte offset or -22 after a possibly partial copy.
.p2align 4
.globl _rush_io_concat8
_rush_io_concat8:
    cbz x0, Lg_bad
    cbz x2, Lg_bad
    cbz x3, Lg_bad
    cmp x0, x2
    b.eq Lg_bad
    ldp x0, x8, [x0]
    cmp x1, x8
    b.hi Lg_bad
    ldp x2, x9, [x2]
    ldp x3, x10, [x3]
    cbz x10, Lconcat_done
Lconcat_one:
    ldr x11, [x3], #8
    lsr x12, x11, #32
    mov w11, w11
    add x13, x11, x12
    cmp x13, x9
    b.hi Lg_bad
    add x13, x1, x11
    cmp x13, x8
    b.hi Lg_bad
    add x12, x2, x12
    add x14, x0, x1
    mov x1, x13
    cmp x11, #16
    b.hi Lconcat_wide
    cmp x11, #8
    b.hs Lconcat_long
    tbz x11, #2, Lconcat_short
    sub x11, x11, #4
    ldr w15, [x12]
    ldr w16, [x12, x11]
    str w15, [x14]
    str w16, [x14, x11]
    b Lconcat_next
Lconcat_long:
    sub x11, x11, #8
    ldr x15, [x12]
    ldr x16, [x12, x11]
    str x15, [x14]
    str x16, [x14, x11]
    b Lconcat_next
Lconcat_wide:
    cmp x11, #32
    b.hi Lconcat_blocks
    sub x11, x11, #16
    ldr q0, [x12]
    ldr q1, [x12, x11]
    str q0, [x14]
    str q1, [x14, x11]
    b Lconcat_next
Lconcat_blocks:
    cmp x11, #64
    b.lo Lconcat_vectors
1:
    ldp q0, q1, [x12], #32
    ldp q2, q3, [x12], #32
    stp q0, q1, [x14], #32
    stp q2, q3, [x14], #32
    sub x11, x11, #64
    cmp x11, #64
    b.hs 1b
    cbz x11, Lconcat_next
Lconcat_vectors:
    cmp x11, #16
    b.ls Lconcat_tail
    ldr q0, [x12], #16
    str q0, [x14], #16
    sub x11, x11, #16
    b Lconcat_vectors
Lconcat_tail:
    // Overlap only bytes already copied; the final access ends at the span boundary.
    add x12, x12, x11
    add x14, x14, x11
    ldr q0, [x12, #-16]
    str q0, [x14, #-16]
    b Lconcat_next
Lconcat_short:
    cbz x11, Lconcat_next
    ldrb w15, [x12]
    strb w15, [x14]
    tbz x11, #1, Lconcat_next
    sub x11, x11, #2
    ldrh w15, [x12, x11]
    strh w15, [x14, x11]
Lconcat_next:
    subs x10, x10, #1
    b.ne Lconcat_one
Lconcat_done:
    mov x0, x1
    ret

// io_token8(bytes, start, size, lowercase_token). Match an entire ASCII
// whitespace-delimited token. Return -1 when Unicode handling is needed,
// -22 for invalid spans or an empty needle. No access past the slice.
.p2align 4
.globl _rush_io_token8
_rush_io_token8:
    cbz x0, Lg_bad
    cbz x3, Lg_bad
    ldp x8, x9, [x0]
    subs x9, x9, x1
    b.lo Lg_bad
    cmp x9, x2
    b.lo Lg_bad
    ldp x10, x11, [x3]
    cbz x11, Lg_bad
    add x8, x8, x1
    add x9, x8, x2
    cbz x2, Lt8_none
    // Reject an ASCII slice with no possible leading byte, looking at
    // 16 bytes at once. Overlap the tail so the last read ends exactly.
    cmp x2, #16
    b.lo Lt8_start
    ldrb w4, [x10]
    orr w4, w4, #32
    dup v0.16b, w4
    movi v1.16b, #32
    sub x6, x9, #16
    mov x5, x8
    movi v3.16b, #0
Lt8_scan:
    ldr q2, [x5]
    orr v4.16b, v2.16b, v1.16b
    cmeq v4.16b, v4.16b, v0.16b
    orr v4.16b, v4.16b, v2.16b
    orr v3.16b, v3.16b, v4.16b
    cmp x5, x6
    b.eq Lt8_decide
    add x5, x5, #16
    cmp x5, x6
    csel x5, x5, x6, lo
    b Lt8_scan
Lt8_decide:
    umaxv b3, v3.16b
    umov w4, v3.b[0]
    tbz w4, #7, Lt8_none
Lt8_start:
    mov x5, #0
Lt8_match:
    cmp x8, x9
    b.eq Lt8_end
    ldrb w4, [x8], #1
    tbnz w4, #7, Lt8_other
    cmp w4, #32
    b.eq Lt8_space
    sub w6, w4, #9
    cmp w6, #4
    b.ls Lt8_space
    cmp x5, x11
    b.hs Lt8_skip
    sub w6, w4, #65
    cmp w6, #25
    add w6, w4, #32
    csel w4, w6, w4, ls
    ldrb w6, [x10, x5]
    add x5, x5, #1
    cmp w4, w6
    b.eq Lt8_match
Lt8_skip:
    cmp x8, x9
    b.eq Lt8_none
    ldrb w4, [x8], #1
    tbnz w4, #7, Lt8_other
    cmp w4, #32
    b.eq Lt8_start
    sub w6, w4, #9
    cmp w6, #4
    b.hi Lt8_skip
    b Lt8_start
Lt8_space:
    cmp x5, x11
    b.ne Lt8_start
Lt8_end:
    cmp x5, x11
    cset x0, eq
    ret
Lt8_none:
    mov x0, #0
    ret
Lt8_other:
    mov x0, #-1
    ret

// Pack ASCII whitespace-separated tokens of 1..7 bytes into integer
// keys. Start each key with a 1 byte so leading NULs are significant.
// Skip longer terms. Non-ASCII requires the full Unicode tokenizer (-1).
// Return -22 on bad bounds or insufficient destination capacity.
.p2align 4
.globl _rush_io_words8
_rush_io_words8:
    cbz x0, Lg_bad
    cbz x3, Lg_bad
    ldp x8, x9, [x0]
    subs x9, x9, x1
    b.lo Lg_bad
    cmp x9, x2
    b.lo Lg_bad
    add x8, x8, x1
    ldp x10, x11, [x3]
    mov x0, #0
1:
    cbz x2, 7f
    mov x4, #1
    mov x5, #0
2:
    ldrb w6, [x8], #1
    sub x2, x2, #1
    tbnz w6, #7, 8f
    cmp w6, #32
    b.eq 3f
    sub w7, w6, #9
    cmp w7, #4
    b.ls 3f
    sub w7, w6, #65
    cmp w7, #25
    add w7, w6, #32
    csel w6, w7, w6, ls
    add x4, x6, x4, lsl #8
    add x5, x5, #1
    cbnz x2, 2b
3:
    sub x5, x5, #1
    cmp x5, #6
    b.hi 1b
    cmp x0, x11
    b.hs Lg_bad
    str x4, [x10, x0, lsl #3]
    add x0, x0, #1
    b 1b
7:
    ret
8:
    mov x0, #-1
    ret
