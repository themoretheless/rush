#include "packed.inc"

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
.text
.p2align 4
FUNC rk_io_gather8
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
    // A single field per row needs no inner loop or stride multiply.
    cbnz x11, Lg_item
    cmp x3, #1
    b.ne Lg_row
    fmov x12, d4
Lg_single:
    cbz x4, Lg_done
    ldr x14, [x2], #8
    sub x14, x14, x12
    cmp x14, x10
    b.hs Lg_bad
    ldr x14, [x1, x14, lsl #3]
    sub x4, x4, #1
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
    cmp x14, #1
    b.ne Lg_other_size
    ldrb w17, [x15]
    strb w17, [x13]
    mov x13, x16
    b Lg_single
Lg_other_size:
    mov x11, #1
    b Lg_copy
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
Lg_copy:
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
FUNC rk_io_ramp64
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
    cmp x9, #7
    b.lo Lramp_short
    // Runs of a whole period, or a single one: four numbers at a time
    dup v2.2d, x4
    add v3.2d, v2.2d, v2.2d
    add v4.2d, v3.2d, v3.2d
    // A period of 8..16 values fits in two overlapping groups of eight.
    // Compute both once, then store only complete periods.
    cmp x9, #15
    b.hi Lramp_run
    cmp x2, x5, lsl #1
    b.lo Lramp_run
    fmov d16, x3
    add x11, x3, x4
    mov v16.d[1], x11
    add v17.2d, v16.2d, v3.2d
    add v18.2d, v16.2d, v4.2d
    add v19.2d, v17.2d, v4.2d
    sub x10, x5, #8
    mul x11, x10, x4
    dup v24.2d, x11
    add v20.2d, v16.2d, v24.2d
    add v21.2d, v17.2d, v24.2d
    add v22.2d, v18.2d, v24.2d
    add v23.2d, v19.2d, v24.2d
Lramp_period:
    add x11, x8, x10, lsl #3
    stp q16, q17, [x8]
    stp q18, q19, [x8, #32]
    stp q20, q21, [x11]
    stp q22, q23, [x11, #32]
    add x8, x11, #64
    sub x2, x2, x5
    cmp x2, x5
    b.hs Lramp_period
    cbz x2, 3f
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
FUNC rk_io_concat8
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
    // Single bytes need neither the wide copy dispatch nor a tail.
    cmp x11, #1
    b.ne Lconcat_many
    ldrb w15, [x12]
    strb w15, [x14]
    subs x10, x10, #1
    b.ne Lconcat_one
    b Lconcat_done
Lconcat_many:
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
FUNC rk_io_token8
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
FUNC rk_io_words8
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

// u8_count_records(buf, end, separator, needle) counts records containing the
// needle, once per record, over buf[0..min(end, buf.len)]. A separator ends
// the current record. A nonempty unterminated tail is also a record.
// Keys containing the separator cannot match. Empty keys match every record.

.p2align 4
FUNC rk_asm_u8_count_records
    IO_SPAN .Lrc_invalid, x0, x9, x4, 0, x0
    cmp x3, #0
    b.le .Lrc_invalid
    sub x4, x4, x9
    cmp x1, x4
    csel x1, x1, x4, le
    cmp x1, #0
    b.le .Lrc_invalid
    ldr x5, [x3, #STR_LEN_OFF]
    cmp x5, x1
    b.hi .Lrc_invalid
    and x2, x2, #255
    cbz x5, .Lrc_empty
    adds x6, x3, #STR_DATA_OFF
    b.vs .Lrc_invalid
    adds x7, x6, x5
    b.vs .Lrc_invalid
    mov x7, x5
.Lrc_check:
    ldrb w8, [x6], #1
    cmp w8, w2
    b.eq .Lrc_invalid
    subs x7, x7, #1
    b.ne .Lrc_check

    // x9: current byte, x10: exclusive end. Keep the delimiter in
    // w2/v16, needle data in x12, length in x14, record count in x0.
    add x10, x9, x1
    add x12, x3, #STR_DATA_OFF
    mov x14, x5
    dup v16.16b, w2
    mov x0, #0
    cmp x14, #2
    b.hi .Lrc_sparse

// Compare short, frequent keys at all positions in parallel. Only start
// positions with enough bytes for the entire key are eligible.
.Lrc_dense:
    sub x11, x10, x9
    subs x11, x11, x14
    b.lo .Lrc_done
    add x11, x11, #1
    // Keys of one or two bytes use the mask path unconditionally.
    // For a cluster of longer keys, use at most 32 complete blocks,
    // then re-evaluate the next part independently. x1 is the original
    // end when a sparse suffix is still pending, zero otherwise.
    mov x7, x10
    lsr x10, x11, #6
    mov x1, #0
    cmp x14, #2
    b.ls .Lrc_blocks
    cmp x10, #32
    b.ls .Lrc_blocks
    mov x1, x7
    mov x10, #32
.Lrc_blocks:
    and x11, x11, #63
    mov x17, x12
    mov x3, #0x1111111111111111
    mov x15, #0
    cbz x10, .Lrc_tail
    ld1r {v0.16b}, [x17], #1
    cmp x14, #1
    b.eq .Lrc1
    ld1r {v1.16b}, [x17], #1
    cmp x14, #2
    b.eq .Lrc2
    ld1r {v2.16b}, [x17], #1
    cmp x14, #3
    b.eq .Lrc3
    ld1r {v3.16b}, [x17], #1
    cmp x14, #4
    b.eq .Lrc4
    ld1r {v4.16b}, [x17], #1
    cmp x14, #5
    b.eq .Lrc5
    ld1r {v5.16b}, [x17], #1
    cmp x14, #6
    b.eq .Lrc6
    ld1r {v6.16b}, [x17], #1
    cmp x14, #7
    b.eq .Lrc7
    ld1r {v7.16b}, [x17]
    b .Lrc8

// Match mask M and separator mask D use one nibble per byte in input
// order. Adding M to ~D sets carry from each match until the first
// separator. At that separator the low bit of the nibble is one and the
// carry resets, so two hits in a single record can never add two counts.
// ADCS carries the state across blocks without a branch on each match.
.macro RUSH_RECORD_BLOCK width, delta
    ldr q17, [x9, #\delta]
    cmeq v18.16b, v17.16b, v16.16b
    cmeq v17.16b, v17.16b, v0.16b
.if \width >= 2
    ldur q19, [x9, #(\delta + 1)]
    cmeq v19.16b, v19.16b, v1.16b
    and v17.16b, v17.16b, v19.16b
.endif
.if \width >= 3
    ldur q20, [x9, #(\delta + 2)]
    cmeq v20.16b, v20.16b, v2.16b
.if \width >= 4
    ldur q21, [x9, #(\delta + 3)]
    cmeq v21.16b, v21.16b, v3.16b
    and v20.16b, v20.16b, v21.16b
.endif
    and v17.16b, v17.16b, v20.16b
.endif
.if \width >= 5
    ldur q22, [x9, #(\delta + 4)]
    cmeq v22.16b, v22.16b, v4.16b
.if \width >= 6
    ldur q23, [x9, #(\delta + 5)]
    cmeq v23.16b, v23.16b, v5.16b
    and v22.16b, v22.16b, v23.16b
.endif
.if \width >= 7
    ldur q24, [x9, #(\delta + 6)]
    cmeq v24.16b, v24.16b, v6.16b
.if \width >= 8
    ldur q25, [x9, #(\delta + 7)]
    cmeq v25.16b, v25.16b, v7.16b
    and v24.16b, v24.16b, v25.16b
.endif
    and v22.16b, v22.16b, v24.16b
.endif
    and v17.16b, v17.16b, v22.16b
.endif
    shrn v18.8b, v18.8h, #4
    shrn v17.8b, v17.8h, #4
    fmov x4, d18
    fmov x5, d17
    mvn x6, x4
    adcs x6, x6, x5
    and x6, x6, x4
    // The first bit of each separator nibble is the only possible
    // output. At most eight matching records can end in 16 bytes,
    // so the high nibble of this product sums the flags exactly.
    mul x6, x6, x3
    add x0, x0, x6, lsr #60
.endm

.macro RUSH_RECORDS width
    adds xzr, xzr, xzr
1:
    RUSH_RECORD_BLOCK \width, 0
    RUSH_RECORD_BLOCK \width, 16
    RUSH_RECORD_BLOCK \width, 32
    RUSH_RECORD_BLOCK \width, 48
    add x9, x9, #64
    sub x10, x10, #1
    cbnz x10, 1b
.if \width == 2
    // Keep the carry live across complete vectors in the suffix.
    // x11 counts eligible starts, so the shifted load is in bounds.
    tbz x11, #5, 2f
    RUSH_RECORD_BLOCK 2, 0
    RUSH_RECORD_BLOCK 2, 16
    add x9, x9, #32
2:
    tbz x11, #4, 3f
    RUSH_RECORD_BLOCK 2, 0
    add x9, x9, #16
3:
    and x11, x11, #15
    cbz x11, 4f
    // Overlap the last complete vector. Discard its processed prefix
    // without disturbing the carry from the previous block.
    add x9, x9, x11
    ldur q17, [x9, #-16]
    ldur q19, [x9, #-15]
    cmeq v18.16b, v17.16b, v16.16b
    cmeq v17.16b, v17.16b, v0.16b
    cmeq v19.16b, v19.16b, v1.16b
    and v17.16b, v17.16b, v19.16b
    shrn v18.8b, v18.8h, #4
    shrn v17.8b, v17.8h, #4
    fmov x4, d18
    fmov x5, d17
    neg x6, x11
    lsl x6, x6, #2
    lsr x4, x4, x6
    lsr x5, x5, x6
    mvn x6, x4
    adcs x6, x6, x5
    and x6, x6, x4
    mul x6, x6, x3
    add x0, x0, x6, lsr #60
    mov x11, #0
4:
.endif
    b .Lrc_reduce
.endm
.Lrc1:
    RUSH_RECORDS 1
.Lrc2:
    RUSH_RECORDS 2
.Lrc3:
    RUSH_RECORDS 3
.Lrc4:
    RUSH_RECORDS 4
.Lrc5:
    RUSH_RECORDS 5
.Lrc6:
    RUSH_RECORDS 6
.Lrc7:
    RUSH_RECORDS 7
.Lrc8:
    RUSH_RECORDS 8

.Lrc_reduce:
    cset x15, cs
    add x0, x0, x15
    cbnz x1, .Lrc_resume
    cbz x11, .Lrc_done
.Lrc_tail:
    ldrb w4, [x9]
    cmp w4, w2
    b.ne .Lrc_maybe
    mov x15, #0
    b .Lrc_next
.Lrc_maybe:
    cbnz x15, .Lrc_next
    mov x13, #0
.Lrc_verify:
    ldrb w4, [x9, x13]
    ldrb w5, [x12, x13]
    cmp w4, w5
    b.ne .Lrc_next
    add x13, x13, #1
    cmp x13, x14
    b.lo .Lrc_verify
    add x0, x0, #1
    mov x15, #1
.Lrc_next:
    add x9, x9, #1
    subs x11, x11, #1
    b.ne .Lrc_tail
    b .Lrc_done

.Lrc_done:
    ret

// The last record of the window may have already been counted.
// In this case skip to the next delimiter before resuming the scan.
// x11 = 0 indicates that sparse state must be reinitialized.
.Lrc_resume:
    mov x10, x1
    cbz x15, .Lrc_sparse
    mov x11, #0
    b .Lrc_skip

// For longer keys, test first and last bytes at 64 candidate starts.
// Check survivors with an unaligned word, followed by the rest of the
// key if needed. The vector loop stops early enough for both loads.
.Lrc_sparse:
    sub x3, x14, #1
    mov x13, #0
    mov x8, #8
    cmp x14, #8
    csel x8, x14, x8, lo
    mov x15, #64
    sub x15, x15, x8, lsl #3
.Lrc_pack:
    sub x8, x8, #1
    ldrb w4, [x12, x8]
    orr x13, x4, x13, lsl #8
    cbnz x8, .Lrc_pack
    ldrb w5, [x12, x3]
    dup v0.16b, w4
    dup v1.16b, w5
    mov x11, #8
    cmp x14, x11
    csel x11, x14, x11, hs
    sub x11, x10, x11
    sub x11, x11, #63
    mov x1, #0
    cmp x9, x11
    b.hi .Lrc_sparse_tail
    .p2align 4
.Lrc_scan64:
    ldp q2, q3, [x9]
    ldp q4, q5, [x9, #32]
    add x8, x9, x3
    ldp q17, q18, [x8]
    ldp q19, q20, [x8, #32]
    cmeq v2.16b, v2.16b, v0.16b
    cmeq v17.16b, v17.16b, v1.16b
    and v2.16b, v2.16b, v17.16b
    cmeq v3.16b, v3.16b, v0.16b
    cmeq v18.16b, v18.16b, v1.16b
    and v3.16b, v3.16b, v18.16b
    cmeq v4.16b, v4.16b, v0.16b
    cmeq v19.16b, v19.16b, v1.16b
    and v4.16b, v4.16b, v19.16b
    cmeq v5.16b, v5.16b, v0.16b
    cmeq v20.16b, v20.16b, v1.16b
    and v5.16b, v5.16b, v20.16b
    orr v21.16b, v2.16b, v3.16b
    orr v22.16b, v4.16b, v5.16b
    orr v21.16b, v21.16b, v22.16b
    shrn v21.8b, v21.8h, #4
    fmov x8, d21
    cbnz x8, .Lrc_candidates
.Lrc_step:
    add x9, x9, #64
.Lrc_continue:
    cmp x9, x11
    b.ls .Lrc_scan64
.Lrc_sparse_tail:
    sub x11, x10, x9
    subs x11, x11, x3
    b.le .Lrc_done
    mov x15, #0
    b .Lrc_tail
.macro RUSH_CANDIDATES reg, low, delta
    shrn \reg\().8b, \reg\().8h, #4
    fmov x4, \low
    and x4, x4, #0x1111111111111111
    cbz x4, 2f
    add x16, x9, #\delta
1:
    rbit x6, x4
    clz x6, x6
    add x7, x16, x6, lsr #2
    ldr x8, [x7]
    eor x8, x8, x13
    lslv x8, x8, x15
    cbnz x8, 4f
    cmp x14, #8
    b.ls .Lrc_match
    mov x6, #8
3:
    ldrb w8, [x7, x6]
    ldrb w17, [x12, x6]
    cmp w8, w17
    b.ne 4f
    add x6, x6, #1
    cmp x6, x14
    b.lo 3b
    b .Lrc_match
4:
    sub x6, x4, #1
    and x4, x4, x6
    cbnz x4, 1b
2:
.endm
.Lrc_candidates:
    RUSH_CANDIDATES v2, d2, 0
    RUSH_CANDIDATES v3, d3, 16
    RUSH_CANDIDATES v4, d4, 32
    RUSH_CANDIDATES v5, d5, 48
    b .Lrc_step
.Lrc_match:
    add x0, x0, #1
    add x9, x7, x14
.Lrc_skip:
    cmp x9, x10
    b.hs .Lrc_done
    ldrb w4, [x9], #1
    cmp w4, w2
    b.eq .Lrc_delimiter
.Lrc_skip_vec:
    add x8, x9, #16
    cmp x8, x10
    b.hi .Lrc_skip
    ldr q17, [x9]
    cmeq v17.16b, v17.16b, v16.16b
    shrn v17.8b, v17.8h, #4
    fmov x4, d17
    cbnz x4, .Lrc_last_byte
    mov x9, x8
    b .Lrc_skip_vec
.Lrc_last_byte:
    rbit x4, x4
    clz x4, x4
    add x9, x9, x4, lsr #2
    add x9, x9, #1
// Two matching records less than half a block apart indicate a
// local cluster. Switch to masks for the next window if eligible.
.Lrc_delimiter:
    cbz x11, .Lrc_sparse
    sub x8, x9, x1
    mov x1, x9
    cmp x8, #32
    b.hs .Lrc_continue
    cmp x14, #8
    b.hi .Lrc_continue
    b .Lrc_dense

.Lrc_empty:
    mov x4, x9
    add x16, x4, x1
    dup v16.16b, w2
    mov x0, #0
    cmp x1, #64
    b.lo .Lrc_empty_small
    // A lane grows by four per block at most: add the lanes up every 63 blocks
.Lrc_empty_run:
    lsr x6, x1, #6
    mov x7, #63
    cmp x6, x7
    csel x6, x6, x7, lo
    sub x1, x1, x6, lsl #6
    movi v21.16b, #0
    .p2align 4
.Lrc_empty64:
    ldp q17, q18, [x4], #32
    ldp q19, q20, [x4], #32
    cmeq v17.16b, v17.16b, v16.16b
    cmeq v18.16b, v18.16b, v16.16b
    cmeq v19.16b, v19.16b, v16.16b
    cmeq v20.16b, v20.16b, v16.16b
    add v17.16b, v17.16b, v18.16b
    add v19.16b, v19.16b, v20.16b
    add v17.16b, v17.16b, v19.16b
    sub v21.16b, v21.16b, v17.16b
    subs x6, x6, #1
    b.ne .Lrc_empty64
    uaddlv h21, v21.16b
    fmov w7, s21
    add x0, x0, x7
    cmp x1, #64
    b.hs .Lrc_empty_run
.Lrc_empty_small:
    cmp x1, #16
    b.lo .Lrc_empty_tail
.Lrc_empty16:
    ldr q17, [x4], #16
    cmeq v17.16b, v17.16b, v16.16b
    ushr v17.16b, v17.16b, #7
    addv b17, v17.16b
    umov w7, v17.b[0]
    add x0, x0, x7
    sub x1, x1, #16
    cmp x1, #16
    b.hs .Lrc_empty16
    b .Lrc_empty_tail
.Lrc_empty_tail:
    cbz x1, .Lrc_empty_end
.Lrc_empty_byte:
    ldrb w5, [x4], #1
    cmp w5, w2
    cinc x0, x0, eq
    subs x1, x1, #1
    b.ne .Lrc_empty_byte
.Lrc_empty_end:
    ldrb w5, [x16, #-1]
    cmp w5, w2
    cinc x0, x0, ne
    ret
.Lrc_invalid:
    mov x0, #0
    ret

// u8_gram_add(bytes, start, end, width, mask, keys, counts, state)
// Index one record of a byte column. Append disjoint slices in increasing
// offset order. Each slot belongs to its first key, counted once per record.
// All three tables must be distinct and initially zero. The exclusive end
// identifies a nonempty record. Return the number of windows, or -1 on error.
//
// Width 1 uses the byte directly. Widths 2 and 3 use CRC32C of the big-endian
// key, matching hash_i64(key). With a nonzero mask, state stores three planes
// of M words: last end, union of candidate masks (even on hash collisions),
// and (representative offset << 4) | common prefix length capped at 15.

.p2align 4
FUNC rk_asm_u8_gram_add
    cbz x0, .Lgram_bad
    cbz x5, .Lgram_bad
    cbz x6, .Lgram_bad
    cbz x7, .Lgram_bad
    ldr x8, [x0, #BUF_ES_OFF]
    cmp x8, #1
    ldr x8, [x5, #BUF_ES_OFF]
    ccmp x8, #8, #0, eq
    ldr x8, [x6, #BUF_ES_OFF]
    ccmp x8, #8, #0, eq
    ldr x8, [x7, #BUF_ES_OFF]
    ccmp x8, #8, #0, eq
    b.ne .Lgram_bad
    RUSH_DISJOINT x5, 3, x6, 3, .Lgram_bad
    RUSH_DISJOINT x5, 3, x7, 3, .Lgram_bad
    RUSH_DISJOINT x6, 3, x7, 3, .Lgram_bad
    ldr x8, [x0, #BUF_LEN_OFF]
    cmp x1, x2
    ccmp x2, x8, #2, ls
    b.hi .Lgram_bad
    sub x8, x3, #1
    cmp x8, #2
    b.hi .Lgram_bad
    ldr x8, [x5, #BUF_LEN_OFF]
    cbz x8, .Lgram_bad
    sub x9, x8, #1
    tst x8, x9
    b.ne .Lgram_bad
    ldr x10, [x6, #BUF_LEN_OFF]
    cmp x8, x10
    b.ne .Lgram_bad
    cmp x3, #1
    b.ne 1f
    cmp x8, #256
    b.lo .Lgram_bad
1:
    add x10, x8, x8, lsl #1
    cmp x4, #0
    csel x10, x8, x10, eq
    ldr x11, [x7, #BUF_LEN_OFF]
    cmp x11, x10
    b.lo .Lgram_bad
    sub x10, x2, x1
    subs x10, x10, x3
    b.lo .Lgram_empty
    add x10, x10, #1
    ldr x12, [x0, #BUF_LEN_OFF]
    ldr x0, [x0, #BUF_DATA_OFF]
    ldr x5, [x5, #BUF_DATA_OFF]
    ldr x6, [x6, #BUF_DATA_OFF]
    ldr x7, [x7, #BUF_DATA_OFF]
    // d1 is the return value. x11 is the exclusive limit for starts, x10 the
    // last one with 16 bytes of the column ahead of it.
    add x11, x1, x10
    fmov d1, x10
    sub x10, x12, #16
    cbnz x4, .Lgram_next
    cmp x3, #1
    b.ne .Lgram_hashed
    // Direct addressing has no key collisions. Advance the count only
    // when this byte occurs in a different record.
1:
    ldrb w12, [x0, x1]
    add x1, x1, #1
    ldr x13, [x7, x12, lsl #3]
    ldr x14, [x6, x12, lsl #3]
    str x12, [x5, x12, lsl #3]
    str x2, [x7, x12, lsl #3]
    cmp x13, x2
    cinc x14, x14, ne
    str x14, [x6, x12, lsl #3]
    cmp x1, x11
    b.lo 1b
    fmov x0, d1
    ret
.Lgram_hashed:
    cmp x3, #2
    b.ne .Lgram_next
    // In a count-only table, hits of the first key are the common path.
1:
    ldrh w12, [x0, x1]
    rev16 w12, w12
    add x1, x1, #1
    crc32cx w13, wzr, x12
    and x13, x13, x9
    ldr x14, [x6, x13, lsl #3]
    ldr x15, [x5, x13, lsl #3]
    ldr x16, [x7, x13, lsl #3]
    cmp x15, x12
    b.eq 2f
    cbnz x14, 3f
    str x12, [x5, x13, lsl #3]
2:
    cmp x16, x2
    cinc x14, x14, ne
    str x2, [x7, x13, lsl #3]
    str x14, [x6, x13, lsl #3]
3:
    cmp x1, x11
    b.lo 1b
    fmov x0, d1
    ret
.Lgram_next:
    cmp x1, x10
    b.gt .Lgram_near_end
    // The first bytes of four, for every width
    ldr w12, [x0, x1]
    rev w12, w12
    neg w13, w3, lsl #3
    lsr w12, w12, w13
    mov x13, x12
    cmp x3, #1
    b.eq .Lgram_slot
.Lgram_hash:
    crc32cx w13, wzr, x12
    and x13, x13, x9
.Lgram_slot:
    ldr x14, [x6, x13, lsl #3]
    ldr x16, [x5, x13, lsl #3]
    cbz x4, .Lgram_key
    add x15, x8, x13
    ldr x17, [x7, x15, lsl #3]
    orr x17, x17, x4
    str x17, [x7, x15, lsl #3]
    add x15, x15, x8
.Lgram_key:
    cbnz x14, .Lgram_seen
    str x12, [x5, x13, lsl #3]
    cbz x4, .Lgram_seen_count
    sub x12, x2, x1
    mov x16, #15
    cmp x12, x16
    csel x12, x12, x16, lo
    orr x16, x12, x1, lsl #4
    str x16, [x7, x15, lsl #3]
    mov x14, #1
    str x2, [x7, x13, lsl #3]
    str x14, [x6, x13, lsl #3]
    b .Lgram_advance
.Lgram_seen:
    cmp x12, x16
    b.ne .Lgram_advance
.Lgram_seen_count:
    ldr x12, [x7, x13, lsl #3]
    cmp x12, x2
    cinc x14, x14, ne
    str x2, [x7, x13, lsl #3]
    str x14, [x6, x13, lsl #3]
    cbz x4, .Lgram_advance
    // Refine the common prefix on every occurrence, even within a row.
    ldr x16, [x7, x15, lsl #3]
    and x17, x16, #15
    cmp x17, x3
    b.ls .Lgram_advance
    lsr x16, x16, #4
    cmp x16, x1
    b.hi .Lgram_bad
    sub x12, x2, x1
    cmp x17, x12
    csel x17, x17, x12, lo
    // x16 <= x1, so both ranges end at or before x2.
    add x13, x0, x16
    add x14, x0, x1
    orr x16, xzr, x16, lsl #4
    cmp x1, x10
    b.gt .Lgram_prefix_near_end
    ldr x12, [x13]
    ldr x9, [x14]
    eor x12, x12, x9
    cbnz x12, 1f
    // Seven more bytes matter: a marker in the eighth ends the search
    ldr x12, [x13, #8]
    ldr x9, [x14, #8]
    eor x12, x12, x9
    orr x12, x12, #0x8000000000000000
    rbit x12, x12
    clz x12, x12
    add x12, x12, #64
    b 2f
1:
    rbit x12, x12
    clz x12, x12
2:
    lsr x12, x12, #3
    cmp x12, x17
    csel x12, x12, x17, lo
    sub x9, x8, #1
    orr x16, x16, x12
    str x16, [x7, x15, lsl #3]
    b .Lgram_advance
.Lgram_prefix_near_end:
    fmov d0, x8                 // both hold a byte in this loop
    mov x12, x3
1:
    cmp x12, x17
    b.hs 2f
    ldrb w8, [x13, x12]
    ldrb w9, [x14, x12]
    cmp w8, w9
    b.ne 2f
    add x12, x12, #1
    b 1b
2:
    fmov x8, d0
    sub x9, x8, #1
    orr x16, x16, x12
    str x16, [x7, x15, lsl #3]
.Lgram_advance:
    add x1, x1, #1
    cmp x1, x11
    b.lo .Lgram_next
    fmov x0, d1
    ret
.Lgram_near_end:
    ldrb w12, [x0, x1]
    mov x13, x12
    cmp x3, #1
    b.eq .Lgram_slot
    ldrh w12, [x0, x1]
    rev16 w12, w12
    cmp x3, #2
    b.eq .Lgram_hash
    add x14, x1, #2
    ldrb w14, [x0, x14]
    orr w12, w14, w12, lsl #8
    b .Lgram_hash
.Lgram_empty:
    mov x0, #0
    ret
.Lgram_bad:
    mov x0, #-1
    ret
