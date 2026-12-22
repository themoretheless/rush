#include "object_format.inc"
#include "buffer_ranges.inc"
// u8_count_records(buf, end, separator, needle) counts records containing the
// needle, once per record, over buf[0..min(end, buf.len)]. A separator ends
// the current record. A nonempty unterminated tail is also a record.
// Keys containing the separator cannot match. Empty keys match every record.

.p2align 4
RUSH_ENTRY(rush_asm_u8_count_records)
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
