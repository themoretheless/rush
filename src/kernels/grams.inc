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
.globl _rush_asm_u8_gram_add
_rush_asm_u8_gram_add:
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
