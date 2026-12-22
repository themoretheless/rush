#include "defs.inc"

#include "buffer_ranges.inc"

// Copy a span of more than 32 bytes between buffers that share no memory:
// blocks of 64, then what is left as the first and the last 32 bytes, which
// overlap. Nothing outside the span is touched. All three registers are lost.
.macro RUSH_COPY_LONG src, dst, n
    cmp \n, #64
    b.ls 2f
1:
    ldp q0, q1, [\src], #32
    ldp q2, q3, [\src], #32
    stp q0, q1, [\dst], #32
    stp q2, q3, [\dst], #32
    sub \n, \n, #64
    cmp \n, #64
    b.hi 1b
2:
    cmp \n, #32
    b.ls 3f
    ldp q0, q1, [\src]
    stp q0, q1, [\dst]
3:
    add \src, \src, \n
    add \dst, \dst, \n
    ldp q0, q1, [\src, #-32]
    stp q0, q1, [\dst, #-32]
.endm

// Reject a < bEnd && b < aEnd. Adjacent ranges may share one allocation.
.macro IO_DISJOINT a,aEnd,b,bEnd
    cmp \a, \bEnd
    ccmp \b, \aEnd, #2, lo
    b.lo Lg_bad
.endm

// Dense gather over variable-length binary fields, for --io programs.
// The span table is [stride, prefix_count, prefix..., rows...]. Every
// span word packs byte offset in the high u32 and byte length in the low.
// Copy the prefix once, then each selected row. Return byte count or -22.
// An error may leave a partial copy, but never an out-of-bounds write.
.section __TEXT,__text,regular,pure_instructions
.p2align 4
.globl _rush_io_gather8
_rush_io_gather8:
    // Keep the same-descriptor rejection even for empty buffers.
    cmp x0, x5
    ccmp x1, x5, #4, ne
    ccmp x2, x5, #4, ne
    b.eq Lg_bad
    cmp x0, x6
    ccmp x1, x6, #4, ne
    ccmp x2, x6, #4, ne
    ccmp x5, x6, #4, ne
    b.eq Lg_bad
    cmp x0, x7
    ccmp x1, x7, #4, ne
    ccmp x2, x7, #4, ne
    ccmp x5, x7, #4, ne
    ccmp x6, x7, #4, ne
    b.eq Lg_bad
    IO_SPAN Lg_bad, x5, x14, x11, 0, x0,x1,x2,x5,x6,x7
    IO_SPAN Lg_bad, x6, x15, x12, 3, x0,x1,x2,x5,x6,x7
    IO_SPAN Lg_bad, x7, x16, x13, 3, x0,x1,x2,x5,x6,x7
    IO_SPAN Lg_bad, x0, x17, x8, 0, x0,x5,x6,x7
    mov x0, x17
    IO_SPAN Lg_bad, x1, x17, x10, 3, x1,x5,x6,x7
    mov x1, x17
    IO_SPAN Lg_bad, x2, x17, x9, 3, x2,x5,x6,x7
    mov x2, x17
    mov x5, x14
    mov x6, x15
    mov x7, x16
    // Only raw, spans and ids can alias each other.
    IO_DISJOINT x0, x8, x5, x11
    IO_DISJOINT x1, x10, x5, x11
    IO_DISJOINT x2, x9, x5, x11
    IO_DISJOINT x0, x8, x6, x12
    IO_DISJOINT x1, x10, x6, x12
    IO_DISJOINT x2, x9, x6, x12
    IO_DISJOINT x0, x8, x7, x13
    IO_DISJOINT x1, x10, x7, x13
    IO_DISJOINT x2, x9, x7, x13
    IO_DISJOINT x5, x11, x6, x12
    IO_DISJOINT x5, x11, x7, x13
    IO_DISJOINT x6, x12, x7, x13
    sub x8, x8, x0
    sub x9, x9, x2
    lsr x9, x9, #3
    sub x10, x10, x1
    lsr x10, x10, #3
    sub x14, x11, x5
    sub x12, x12, x6
    sub x13, x13, x7
    cmp x12, x13
    csel x12, x12, x13, lo
    subs x9, x9, x3
    b.lo Lg_bad
    cmp x9, x4
    b.lo Lg_bad
    add x2, x2, x3, lsl #3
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
    // C callers can supply lengths beyond the Rush arena limit.
    umulh x9, x3, x4
    cbnz x9, Lg_bad
    mul x9, x3, x4
    adds x9, x9, x11
    b.cs Lg_bad
    cmp x9, x12, lsr #3
    b.hi Lg_bad
    mov x9, x14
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
    cmp x14, #32
    b.hi Lg_long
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
    .p2align 4
Lg_long:
    RUSH_COPY_LONG x15, x13, x14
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
    IO_SPAN Lg_bad, x0, x8, x9, 3, x0
    sub x9, x9, x8
    lsr x9, x9, #3
    subs x9, x9, x1
    b.lo Lg_bad
    cmp x9, x2
    b.lo Lg_bad
    tbnz x5, #63, Lg_bad
    add x8, x8, x1, lsl #3
    mov x0, x2
    cbz x2, 3f
    sub x9, x5, #1
    cmp x9, #15
    b.lo Lramp_short
    // Runs of a whole period, or a single one: four numbers at a time
    dup v2.2d, x4
    add v3.2d, v2.2d, v2.2d
    add v4.2d, v3.2d, v3.2d
Lramp_run:
    cmp x5, #0
    ccmp x5, x2, #2, ne
    csel x9, x5, x2, lo
    sub x2, x2, x9
    mov x10, x3
    subs x9, x9, #4
    b.lo 2f
    fmov d0, x3
    add x11, x3, x4
    mov v0.d[1], x11
    add v1.2d, v0.2d, v3.2d
1:
    stp q0, q1, [x8], #32
    add v0.2d, v0.2d, v4.2d
    add v1.2d, v1.2d, v4.2d
    add x10, x10, x4, lsl #2
    subs x9, x9, #4
    b.hs 1b
2:
    adds x9, x9, #4
    b.eq 4f
5:
    str x10, [x8], #8
    add x10, x10, x4
    subs x9, x9, #1
    b.ne 5b
4:
    cbnz x2, Lramp_run
    ret
Lramp_short:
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
    cmp x0, x2
    ccmp x0, x3, #4, ne
    b.eq Lg_bad
    IO_SPAN Lg_bad, x0, x14, x8, 0, x0,x2,x3
    IO_SPAN Lg_bad, x2, x15, x9, 0, x0,x2
    IO_SPAN Lg_bad, x3, x16, x10, 3, x0,x3
    mov x0, x14
    mov x2, x15
    mov x3, x16
    IO_DISJOINT x0, x8, x2, x9
    IO_DISJOINT x0, x8, x3, x10
    sub x8, x8, x0
    cmp x1, x8
    b.hi Lg_bad
    sub x9, x9, x2
    sub x10, x10, x3
    lsr x10, x10, #3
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
    RUSH_COPY_LONG x12, x14, x11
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
    IO_SPAN Lg_bad, x0, x8, x9, 0, x0
    IO_SPAN Lg_bad, x3, x10, x11, 0, x3
    sub x9, x9, x8
    sub x11, x11, x10
    subs x9, x9, x1
    b.lo Lg_bad
    cmp x9, x2
    b.lo Lg_bad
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
    cmp x0, x3
    b.eq Lg_bad
    IO_SPAN Lg_bad, x0, x8, x9, 0, x0,x3
    IO_SPAN Lg_bad, x3, x10, x11, 3, x0,x3
    IO_DISJOINT x8, x9, x10, x11
    sub x9, x9, x8
    sub x11, x11, x10
    lsr x11, x11, #3
    subs x9, x9, x1
    b.lo Lg_bad
    cmp x9, x2
    b.lo Lg_bad
    add x8, x8, x1
    mov x0, #0
    // Find the spaces in sixteen bytes at once while there are 24 ahead: a key
    // is then a load of eight from its first letter, which lies in the block or
    // before it. x1: block, x2: end, x8: start of the word. A byte outside
    // ASCII leaves the rest to the loop below, which knows what comes first.
    mov x12, x2
    add x2, x8, x2
    mov x1, x8
    sub x9, x2, #24
    movi v1.16b, #32
    movi v2.16b, #9
    movi v3.16b, #5
    mov x13, #0x3f3f3f3f3f3f3f3f    // 0x80 - 'A' in each byte
    mov w14, #0x2525                // 0x80 - '['
    orr w14, w14, w14, lsl #16
    orr x14, x14, x14, lsl #32
    cmp x12, #24                    // the length: an empty view has no address
    b.lo Lw8_rest
Lw8_block:
    ldr q0, [x1]
    umaxv b4, v0.16b
    fmov w12, s4
    tbnz w12, #7, Lw8_rest
    sub v4.16b, v0.16b, v2.16b
    cmeq v5.16b, v0.16b, v1.16b
    cmhi v4.16b, v3.16b, v4.16b
    orr v4.16b, v4.16b, v5.16b
    shrn v4.8b, v4.8h, #4
    fmov x12, d4
    ands x12, x12, #0x1111111111111111
    b.eq 2f
1:
    rbit x7, x12
    clz x7, x7
    add x7, x1, x7, lsr #2          // this space
    sub x5, x7, x8                  // length of the word before it
    sub x6, x5, #1
    cmp x6, #6
    b.hi 3f
    cmp x0, x11
    b.hs Lg_bad
    ldr x6, [x8]
    lsl x5, x5, #3
    add x16, x6, x13
    add x17, x6, x14
    bic x16, x16, x17
    and x16, x16, #0x8080808080808080
    add x6, x6, x16, lsr #2
    rev x6, x6
    neg x17, x5
    lsr x6, x6, x17
    mov x4, #1
    lsl x4, x4, x5
    orr x4, x4, x6
    str x4, [x10, x0, lsl #3]
    add x0, x0, #1
3:
    add x8, x7, #1
    sub x6, x12, #1
    ands x12, x12, x6
    b.ne 1b
2:
    add x1, x1, #16
    cmp x1, x9
    b.ls Lw8_block
Lw8_rest:
    // Go on from the start of the word, or from here if it is too long already
    sub x5, x1, x8
    cmp x5, #8
    b.lo 4f
    mov x8, x1
    sub x2, x2, x8
    mov x4, #1
    b 2f
4:
    sub x2, x2, x8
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
