// Memory that comes back to its region before the region ends: buffers that have grown, values that were replaced.
//
// The last piece of the current area moves the next free byte back. Everything else goes into lists by size.
// They are looked at when the current area is full, before a new chunk is taken, so taking memory costs the same
// whether or not some has come back.
//
// The table of the lists lies in memory of the region; REGION_FIRST points to it (bit 0 tells) and the table keeps
// what stood there before. It has a row for each size up to 256 bytes and four rows for each power of two above,
// the last one takes everything from 896 KiB on. Where a piece is taken from a larger one, the rest is a piece again.
// Without more, large pieces would become small ones in the course of time. When the lists have no piece that will
// do and a third of the region lies in them, pieces that are neighbours are joined first (Lmerge); if that does not
// help either, the region grows only a little (rt__pieces_want). So a region that lives long and replaces its values
// needs at most about twice the memory of what is alive, whatever the sizes are; tests/rt/region.c measures it.
//
// A piece says in its first 16 bytes which one follows in its list and how large it is. The program has owned that memory,
// and a program with a mistake may still write to it. So these words are folded with the address of the piece and
// a key that every table makes for itself, and what is read is checked before it is used: 21 bits of an address or a
// size are always zero, 20 on Linux. The two words use different bits of the key, so that other contents look like a
// free piece once in 2^42 or 2^40 cases. That is what Lmerge relies on when it asks whether the memory behind a piece
// is free, too; therefore the words are erased when a piece is taken.
//
// A large chunk holds a single piece. BLOCK_SOLE tells where that begins in the block. When the piece comes back,
// the chunk leaves the region at once; when it grows, the block grows where it is as long as nobody else uses the
// addresses behind it.
#include "rt.inc"

#define TRIES 8                         // pieces of the first row that are looked at, and one more for each
#define TRIES_SHIFT 6                   // 64 bytes of the size, but not more than
#define TRIES_MAX 64
#define ROWS 64
#define EXACT_MAX 256                   // up to this size a row holds one size
#define SMALL_REGION 0x8000             // below this a table does not pay for a small piece
#define LARGE_SHIFT 19                  // a piece in a chunk of its own has at least 512 KiB
#define CHUNK_TRIES 256
#define PATIENCE_SHIFT 6                // a region with much free memory grows by a 64th
#define SIZE_LIMIT_BITS 47
#define NOT_IN_WORDS (15 - (1 << ADDRESS_BITS)) // bits that are zero in every address and size of a piece

// \row = row for pieces of \size bytes, a multiple of 16, at least 16
.macro PIECE_ROW row, size, tmp
    cmp \size, #EXACT_MAX
    b.hi 7771f
    lsr \row, \size, #4
    sub \row, \row, #1
    b 7772f
7771:
    clz \row, \size
    mov \tmp, #61
    sub \tmp, \tmp, \row
    lsr \tmp, \size, \tmp               // the three highest bits: 4 to 7
    sub \tmp, \tmp, \row, lsl #2
    add \tmp, \tmp, #232                // 16 + 4 * (63 - leading zeros - 8) + the two bits behind the highest
    mov \row, #ROWS - 1
    cmp \tmp, \row
    csel \row, \tmp, \row, lo
7772:
.endm

// Goes on if \value can be an address or a size
.macro CHECK_WORD value
    tst \value, #NOT_IN_WORDS
    b.ne 99f
.endm

ZEROS Ltables, 8, 3     // tables that were ever made

.macro SECRET reg
    FETCH \reg, \reg, _rt__secret
.endm

// \key = key for the words of the pieces of \table
.macro PIECES_SECRET key, table, tmp
    SECRET \key
    ldr \tmp, [\table, #PIECES_KEY]
    eor \key, \key, \tmp
.endm

// ---- giving back --------------------------------------------------------------------------------------

// rt_region_give(region, address, size): a piece that was taken from the region is not used any more. Keeps
FUNC rt_region_give
    add x2, x2, #15
    ands x2, x2, #-16
    b.eq 9f
    FETCH w3, x3, _rt__debug_flags
    cbnz w3, Lgive_watched
    lsr x3, x2, #LARGE_SHIFT
    cbnz x3, Lgive_large
Lgive:
    ldr x3, [x0, #REGION_CUR]
    add x17, x1, x2
    cmp x17, x3
    b.ne 1f
    str x1, [x0, #REGION_CUR]
9:  ret
1:  ldr x3, [x0, #REGION_TOTAL]
    tbnz x3, #1, Lgive_doubt
Lgive_own:
    ldr x3, [x0, #REGION_FIRST]
    tbz x3, #0, Lgive_table
    sub x3, x3, #1
    PIECES_SECRET x16, x3, x17
    // continues

// x1 = address, x2 = size, x3 = table, x16 = its key: the piece enters its list. Changes x0, x17
Lpiece_add:
    stp x4, x5, [sp, #-32]!
    stp x6, x7, [sp, #16]
    PIECE_ROW x17, x2, x4
    mov x5, #1
    lsl x5, x5, x17
    add x4, x3, x17, lsl #3
    ldp x0, x6, [x3, #PIECES_ROWS]      // and PIECES_FREE
    ldr x7, [x3, #PIECES_GIVEN]
    add x6, x6, x2
    add x7, x7, x2
    str x7, [x3, #PIECES_GIVEN]
    tst x0, x5
    orr x0, x0, x5
    stp x0, x6, [x3, #PIECES_ROWS]
    ldr x0, [x4, #PIECES_HEADS]         // the first piece so far ^ key
    csel x0, x0, x16, ne                // or none
    eor x0, x0, x1
    eor x5, x1, x2
    eor x5, x5, x16, ror #PIECE_ROTATE
    stp x0, x5, [x1]                    // PIECE_NEXT, PIECE_SIZE
    eor x0, x1, x16
    str x0, [x4, #PIECES_HEADS]
    ldp x6, x7, [sp, #16]
    ldp x4, x5, [sp], #32
    ret

// Bit 1 of REGION_TOTAL: code that does not know the owner of a buffer names this region, so the piece may be memory of another one. Then
// it is left alone: that region may end before this one. The chunks tell their size by their rank
LOCAL Lgive_doubt
    stp x4, x5, [sp, #-16]!
    ldr x3, [x0, #REGION_CHUNK]
    SECRET x16
1:  cbz x3, 4f
    ldr x17, [x3, #CHUNK_STAMP]
    eor x17, x17, x16
    eor x17, x17, x3                    // the rank
    cbz x17, 2f
    mov w4, #RANK_MAX + 12
    sub w4, w4, w17
    mov x5, #1
    lsl x5, x5, x4
    sub x5, x5, #1
    orr x5, x3, x5                      // the last byte
    b 3f
2:  ldur x5, [x3, #BLOCK_SIZE - BLOCK_HEAD]
    add x5, x5, x3
    sub x5, x5, #BLOCK_HEAD + 1
3:  cmp x1, x3
    ccmp x1, x5, #2, hs                 // lower than the chunk: "higher"
    b.ls 5f
    ldr x3, [x3, #CHUNK_OLDER]
    b 1b
4:  ldp x4, x5, [sp], #16
    ret
5:  ldp x4, x5, [sp], #16
    b Lgive_own

// The first piece that comes back brings the table, or the current area does. x3 = REGION_FIRST. While the region
// is small a small piece is not worth it: it is lost until the region ends
LOCAL Lgive_table
    ldp x16, x17, [x0]
    cmp x2, #PIECES_BYTES
    b.hs 1f
    ldr x3, [x0, #REGION_TOTAL]
    cmp x3, #SMALL_REGION
    b.lo 9f
    add x3, x16, #PIECES_BYTES
    cmp x3, x17
    b.hi 9f
    str x3, [x0, #REGION_CUR]
    b 2f
1:  mov x16, x1
    add x1, x1, #PIECES_BYTES
    sub x2, x2, #PIECES_BYTES
    // x16 = the table, x17 = REGION_END
2:  stp x4, x5, [sp, #-16]!
    SECRET x4
    ldr x3, [x0, #REGION_FIRST]
    eor x5, x4, x16
    eor x3, x3, x5
    eor x17, x17, x5
    eor x17, x17, #PIECES_END
    stp x3, x17, [x16, #PIECES_FIRST]
    stp xzr, xzr, [x16, #PIECES_ROWS]   // and PIECES_FREE
    add x3, x16, #1
    str x3, [x0, #REGION_FIRST]
    // The key is never the same twice, so what another table has left in this memory means nothing here
    ADDRESS x3, Ltables
    mov x5, #1
    ldadd x5, x5, [x3]
    movz x3, #0x7C15
    movk x3, #0x7F4A, lsl #16
    movk x3, #0x79B9, lsl #32
    movk x3, #0x9E37, lsl #48
    madd x5, x5, x3, x3
    eor x5, x5, x5, lsr #29             // the highest bits of a product are the best ones
    mul x5, x5, x3
    stp xzr, x5, [x16, #PIECES_GIVEN]   // and PIECES_KEY
    mov x3, x16
    eor x16, x4, x5
    ldp x4, x5, [sp], #16
    cbnz x2, Lpiece_add
9:  ret

// Freed memory is watched: it gets the pattern
LOCAL Lgive_watched
    KEEP_ALL
    stp x0, x1, [sp, #-32]!
    str x2, [sp, #16]
    mov x0, x1
    mov x1, x2
    bl _rt__fill
    ldr x2, [sp, #16]
    ldp x0, x1, [sp], #32
    UNKEEP_ALL
    lsr x3, x2, #LARGE_SHIFT
    cbz x3, Lgive
    // continues

// x1 = address, x2 = size of a piece that may have a chunk of its own
LOCAL Lgive_large
    and x3, x1, #-BLOCK_BYTES
    SECRET x16
    eor x16, x16, x3
    mov w17, #MAGIC
    eor x16, x16, x17
    ldr x17, [x3, #BLOCK_MAGIC]
    cmp x17, x16
    b.ne Lgive
    ldr w17, [x3, #BLOCK_RANK]
    cbnz w17, Lgive
    ldr w17, [x3, #BLOCK_SOLE]
    sub x16, x1, x3
    cmp x16, x17
    b.ne Lgive
    KEEP_ALL
    stp x0, x1, [sp, #-32]!
    str x2, [sp, #16]
    add x1, x3, #BLOCK_HEAD
    bl Lchunk_back
    mov x3, x0
    ldr x2, [sp, #16]
    ldp x0, x1, [sp], #32
    UNKEEP_ALL
    cbz x3, Lgive
    ret

// x0 = region, x1 = large chunk whose only piece came back -> 1 the chunk is gone, 0 it stays, its piece
// is one like others
LOCAL Lchunk_back
    PROBE
    ENTER_6
    mov x19, x0
    mov x20, x1
    bl _rt__thread
    mov x21, x0
    ldur x22, [x20, #BLOCK_SIZE - BLOCK_HEAD]
    ldr x9, [x19, #REGION_CHUNK]
    cmp x9, x20
    b.eq 3f
    mov w10, #CHUNK_TRIES
1:  ldr x11, [x9, #CHUNK_OLDER]
    cbz x11, 5f
    cmp x11, x20
    b.eq 2f
    mov x9, x11
    subs w10, w10, #1
    b.ne 1b
    b 5f
2:  ldr x12, [x20, #CHUNK_OLDER]
    str x12, [x9, #CHUNK_OLDER]
    b 4f
    // The newest one carries the links of the region. It can go when the region has nothing else
3:  ldr x9, [x20, #CHUNK_OLDER]
    ldr x10, [x19, #REGION_FINS]
    orr x9, x9, x10
    cbnz x9, 5f
    mov x0, x19
    mov x1, x20
    mov x16, x21
    bl _rt__chain_remove
    str xzr, [x19, #REGION_CHUNK]
4:  ldr x9, [x19, #REGION_TOTAL]
    sub x9, x9, x22
    str x9, [x19, #REGION_TOTAL]
    str xzr, [x20, #CHUNK_OLDER]
    mov x0, x21
    mov x1, x20
    bl _rt__chunks_give
    mov x0, #1
    LEAVE_6
    ret
5:  stur wzr, [x20, #BLOCK_SOLE - BLOCK_HEAD]
    mov x0, #0
    LEAVE_6
    ret

// ---- taking again -------------------------------------------------------------------------------------------

// The current area of a region is full. x0 = region, x1 = size, x2 = alignment, x3 = REGION_FIRST with bit 0
// -> x0 = address, 0 = no piece will do. Changes x1, x3, x16, x17
INNER rt__piece_take
    stp x29, x30, [sp, #-144]!
    mov x29, sp
    stp x4, x5, [sp, #16]
    stp x6, x7, [sp, #32]
    stp x8, x9, [sp, #48]
    stp x10, x11, [sp, #64]
    stp x12, x13, [sp, #80]
    stp x14, x15, [sp, #96]
    stp x2, x0, [sp, #112]
    sub x3, x3, #1
    PIECES_SECRET x16, x3, x17
    orr x17, x1, x2
    lsr x17, x17, #SIZE_LIMIT_BITS
    cbnz x17, 8f                        // refused by those who come next
    add x1, x1, #15
    and x1, x1, #-16
    mov w17, #16
    cmp x1, #0
    csel x1, x1, x17, ne
    cmp x2, #16
    csel x13, x2, x17, hi
    // x1 = size, x13 = alignment
1:  PIECE_ROW x4, x1, x17
    ldr x5, [x3, #PIECES_ROWS]
    lsr x5, x5, x4                      // bit 0 = row x4
    cbz x5, 6f
    lsr x12, x1, #TRIES_SHIFT
    add x12, x12, #TRIES
    mov w17, #TRIES_MAX
    cmp x12, x17
    csel x12, x12, x17, lo
2:  rbit x6, x5
    clz x6, x6
    lsr x5, x5, x6
    add x4, x4, x6                      // the next row that has pieces
    add x8, x3, x4, lsl #3
    add x8, x8, #PIECES_HEADS           // place of the link to the piece we look at,
    mov x15, x16                        // and with what it is folded
3:  ldr x9, [x8]
    eor x9, x9, x15
    CHECK_WORD x9
    cbz x9, 4f
    ldp x10, x11, [x9]
    eor x11, x11, x9
    eor x11, x11, x16, ror #PIECE_ROTATE
    CHECK_WORD x11                      // size
    neg x14, x13
    add x17, x9, x13
    sub x17, x17, #1
    and x17, x17, x14                   // address in the piece
    add x6, x17, x1                     // end of what is taken
    add x7, x9, x11                     // end of the piece
    cmp x6, x7
    b.ls 5f
    mov x8, x9
    eor x15, x9, x16
    subs x12, x12, #1
    b.hi 3b
    // In the rows behind the first one every piece is large enough: one try each is for alignments
4:  lsr x5, x5, #1
    add x4, x4, #1
    cbnz x5, 2b
    b 6f
    // Found: x9 = piece, x10 = its link. It leaves the list
5:  eor x10, x10, x9
    eor x10, x10, x16
    CHECK_WORD x10
    stp xzr, xzr, [x9]
    cmp x10, #0                         // no piece behind it
    eor x10, x10, x15
    str x10, [x8]
    ccmp x15, x16, #0, eq               // and none in front: the row is empty
    cset w10, eq
    lsl x10, x10, x4
    ldp x5, x12, [x3, #PIECES_ROWS]     // and PIECES_FREE
    bic x5, x5, x10
    sub x12, x12, x11
    stp x5, x12, [x3, #PIECES_ROWS]
    bl Lpiece_split
    b 9f
    // None. A new chunk will be the current area: what is left of this one becomes a piece. A size that
    // needs a chunk of its own leaves the current area as it is
6:  add x17, x1, x13
    add x17, x17, #CHUNK_SLACK
    lsr x17, x17, #20
    cbnz x17, 8f
    ldr x4, [sp, #120]
    ldp x9, x2, [x4]
    str x2, [x4, #REGION_CUR]
    sub x2, x2, x9
    ands x2, x2, #-16
    b.eq 7f
    mov x5, x1
    mov x1, x9
    bl Lpiece_add
    mov x1, x5
    // Joining neighbours costs as much as the number of pieces: so it has to be worth it, and as much as half of
    // the free memory must have come since the last time
7:  ldr x9, [x4, #REGION_TOTAL]
    ldp x10, x11, [x3, #PIECES_FREE]    // and PIECES_GIVEN
    add x12, x10, x10, lsl #1
    cmp x12, x9
    b.ls 8f
    cmp x10, x11, lsl #1
    b.hs 8f
    bl Lmerge
    ldr x0, [sp, #120]
    b 1b
8:  mov x0, #0
9:  ldr x2, [sp, #112]
    ldp x4, x5, [sp, #16]
    ldp x6, x7, [sp, #32]
    ldp x8, x9, [sp, #48]
    ldp x10, x11, [sp, #64]
    ldp x12, x13, [sp, #80]
    ldp x14, x15, [sp, #96]
    ldp x29, x30, [sp], #144
    ret

// x9..x7 = piece that was taken, x17..x6 = the part that is needed, x0 = region, x3 = table, x16 = its key
// -> x0 = the address. The rest: in front only with alignments above 16; behind it the larger one of the rest
// and the current area is the current area from now on
LOCAL Lpiece_split
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x17, [sp, #16]
    mov x10, x0
    FETCH w11, x11, _rt__debug_flags
    cbz w11, 1f
    mov w11, #FILL_BYTE * 0x101         // the words in front are to look like the rest of the piece
    orr w11, w11, w11, lsl #16
    orr x11, x11, x11, lsl #32
    stp x11, x11, [x9]
1:  mov x1, x9
    subs x2, x17, x9
    b.eq 2f
    bl Lpiece_add
2:  ldp x11, x12, [x10]
    sub x2, x7, x6
    sub x9, x12, x11
    cmp x2, x9
    mov x1, x6
    b.ls 3f
    stp x6, x7, [x10]
    mov x1, x11
    mov x2, x9
3:  ands x2, x2, #-16
    b.eq 4f
    bl Lpiece_add
4:  ldr x0, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// x3 = table, x16 = its key: pieces that lie side by side become one. Changes x0, x2, x4..x12, x14, x15, x17
LOCAL Lmerge
    PROBE x17                           // not in the middle of it
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x1, x13, [sp, #16]
    sub sp, sp, #8 * ROWS
    // First every piece takes in what is free right behind it. Pieces that were taken in stay in their list with
    // size 0
    ldr x5, [x3, #PIECES_ROWS]
    add x6, x3, #PIECES_HEADS
    mov x7, sp                          // copy of the first pieces
    mov w4, #ROWS
1:  ldr x9, [x6], #8
    tst x5, #1
    csel x9, x9, x16, ne
    eor x9, x9, x16
    CHECK_WORD x9
    str x9, [x7], #8
    lsr x5, x5, #1
    cbz x9, 6f
2:  ldp x10, x11, [x9]
    eor x10, x10, x9
    eor x10, x10, x16                   // the next one
    CHECK_WORD x10
    eor x11, x11, x9
    eor x11, x11, x16, ror #PIECE_ROTATE // size
    CHECK_WORD x11
    cbz x11, 5f
    mov x8, x11
3:  add x12, x9, x11                    // the address behind it
    tst x12, #PAGE_BYTES - 1
    b.ne 11f
    stp x9, x10, [sp, #-48]!            // it may be the end of the block: then we must not read there
    str x11, [sp, #16]
    mov x0, x9
    add x1, sp, #24
    bl _rt_block_of
    ldp x14, x15, [sp, #24]             // start of the block, its size
    ldr x11, [sp, #16]
    ldp x9, x10, [sp], #48
    cbz x0, 4f                          // memory of a frame
    add x14, x14, x15
    cmp x12, x14
    b.hs 4f
11: ldp x14, x15, [x12]
    eor x14, x14, x12
    eor x14, x14, x16
    tst x14, #NOT_IN_WORDS
    b.ne 4f
    eor x15, x15, x12
    eor x15, x15, x16, ror #PIECE_ROTATE
    tst x15, #NOT_IN_WORDS
    b.ne 4f
    cbz x15, 4f
    eor x17, x12, x16, ror #PIECE_ROTATE
    str x17, [x12, #PIECE_SIZE]
    add x11, x11, x15
    b 3b
4:  cmp x11, x8
    b.eq 5f
    eor x17, x11, x9
    eor x17, x17, x16, ror #PIECE_ROTATE
    str x17, [x9, #PIECE_SIZE]
5:  mov x9, x10
    cbnz x9, 2b
6:  subs w4, w4, #1
    b.ne 1b
    // Then all enter the lists anew
    stp xzr, xzr, [x3, #PIECES_ROWS]    // and PIECES_FREE
    mov x7, sp
    mov w4, #ROWS
7:  ldr x9, [x7], #8
    cbz x9, 10f
8:  ldp x10, x11, [x9]
    eor x10, x10, x9
    eor x10, x10, x16
    eor x11, x11, x9
    eor x11, x11, x16, ror #PIECE_ROTATE
    stp xzr, xzr, [x9]
    cbz x11, 9f
    mov x1, x9
    mov x2, x11
    bl Lpiece_add
9:  mov x9, x10
    cbnz x9, 8b
10: subs w4, w4, #1
    b.ne 7b
    str xzr, [x3, #PIECES_GIVEN]
    ldp x1, x13, [x29, #16]
    mov sp, x29
    ldp x29, x30, [sp], #32
    ret
    DAMAGED

// x0 = region -> x9 = the size it counts with when it chooses its next chunk: all it has, but little of that when
// a quarter of it lies in the table. Changes x10, x11
INNER rt__pieces_want
    ldr x9, [x0, #REGION_TOTAL]
    ldr x10, [x0, #REGION_FIRST]
    tbz x10, #0, 1f
    ldur x10, [x10, #PIECES_FREE - 1]
    lsr x11, x9, #PATIENCE_SHIFT
    cmp x10, x9, lsr #2
    csel x9, x11, x9, hi
1:  ret

// ---- growing ------------------------------------------------------------------------------------------------------

// rt_region_grow(region, address, old, new) -> address: the piece of old bytes gets new bytes, where it is if
// possible, otherwise somewhere else with the same contents. old = 0: a new piece. A smaller size gives the
// end of the piece back
FUNC rt_region_grow
    lsr x9, x3, #SIZE_LIMIT_BITS
    cbnz x9, 1f
    add x9, x2, #15
    ands x9, x9, #-16
    b.eq 1f
    add x10, x3, #15
    and x10, x10, #-16
    lsr x11, x9, #LARGE_SHIFT
    cbnz x11, Lgrow_large
Lgrow_small:
    cmp x10, x9
    b.ls Lshrink
    ldp x11, x12, [x0]
    add x13, x1, x9
    add x14, x1, x10
    cmp x13, x11                        // the last piece of the current area,
    ccmp x14, x12, #2, eq               // and there is room behind it
    b.hi Lgrow_move
    str x14, [x0, #REGION_CUR]
    mov x0, x1
    ret
1:  mov x1, x3                          // the task fails there when the size is too large
    mov x2, #16
    b _rt_region_more

// x9 = size so far, x10 = new size
LOCAL Lgrow_move
    ENTER_6
    mov x19, x0
    mov x20, x1
    mov x21, x9
    mov x1, x10
    mov x2, #16
    bl _rt_region_more
    mov x22, x0
    mov x1, x20
    mov x2, x21
    bl _memcpy
    mov x0, x19
    mov x1, x20
    mov x2, x21
    bl _rt_region_give
    mov x0, x22
    LEAVE_6
    ret

LOCAL Lshrink
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x1, [sp, #16]
    add x1, x1, x10
    sub x2, x9, x10
    bl _rt_region_give
    ldr x0, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// The piece may have a chunk of its own
LOCAL Lgrow_large
    and x11, x1, #-BLOCK_BYTES
    SECRET x12
    eor x12, x12, x11
    mov w13, #MAGIC
    eor x12, x12, x13
    ldp x13, x14, [x11, #BLOCK_MAGIC]   // and the size of the block
    cmp x13, x12
    b.ne Lgrow_small
    ldr w12, [x11, #BLOCK_RANK]
    cbnz w12, Lgrow_small
    ldr w12, [x11, #BLOCK_SOLE]
    sub x13, x1, x11
    cmp x13, x12
    b.ne Lgrow_small
    add x13, x13, x10
    cmp x13, x14
    b.hi 1f
    mov x0, x1                          // nobody else uses the chunk, so a smaller size is no reason to do anything
    ret
1:  PROBE
    ENTER_6
    mov x19, x0
    mov x20, x1
    mov x21, x9
    mov x22, x10
    add x0, x11, #BLOCK_HEAD
    sub x1, x13, #CHUNK_SLACK
    bl _rt__large_extend
    cbz x0, 2f
    ldr x9, [x19, #REGION_TOTAL]
    add x9, x9, x0
    str x9, [x19, #REGION_TOTAL]
    mov x0, x20
    LEAVE_6
    ret
2:  mov x0, x19
    mov x1, x20
    mov x9, x21
    mov x10, x22
    LEAVE_6
    b Lgrow_move

// ---- for the routines of regions ------------------------------------------------------------------------------------

// rt_region_deal(parent, regions, count, step): the free pieces of the parent go to `count` records that lie `step` bytes
// apart, in turn. For rounds of a parallel loop that replace what they find: they may not take memory from the outer region,
// but what the loop before has replaced lies there, and without this the outer region would grow with every loop.
// The records are zero; those that get something belong to no task from now on, and joining them brings back what they did
// not use. Little is not worth it
#define DEAL_LEAST 0x8000
#define DEAL_EACH_SHIFT 11              // a record for each 2 KiB at most
FUNC rt_region_deal
    ldr x9, [x0, #REGION_FIRST]
    tbz x9, #0, 9f
    ldur x10, [x9, #PIECES_FREE - 1]
    mov x11, #DEAL_LEAST
    cmp x10, x11
    b.hs 1f
9:  ret
1:  ENTER_10
    sub x24, x9, #1                     // the table of the parent
    mov x19, x0
    mov x20, x1
    mov x22, x3
    lsr x10, x10, #DEAL_EACH_SHIFT
    cmp x2, x10
    csel x21, x2, x10, lo
    cbz x21, 8f
    // Neighbours become one: the outer region itself takes nothing, so nobody else would do it, and what comes back is
    // cut a little smaller in every loop
    mov x3, x24
    PIECES_SECRET x16, x3, x17
    bl Lmerge
    // Every record gets a table, in memory of the parent
    mov x23, #0
2:  ldp x0, x1, [x19]
    add x9, x0, #PIECES_BYTES
    cmp x9, x1
    b.hi 3f
    str x9, [x19, #REGION_CUR]
    b 4f
3:  mov x0, x19
    mov x1, #PIECES_BYTES
    mov x2, #16
    bl _rt_region_more
4:  mov x1, x0
    madd x0, x23, x22, x20
    mov x9, #1
    str x9, [x0, #REGION_TOTAL]
    mov x2, #PIECES_BYTES
    bl Lgive_table
    add x23, x23, #1
    cmp x23, x21
    b.lo 2b
    // Then piece after piece
    PIECES_SECRET x25, x24, x9
    ldr x26, [x24, #PIECES_ROWS]
    stp xzr, xzr, [x24, #PIECES_ROWS]   // and PIECES_FREE
    str xzr, [x24, #PIECES_GIVEN]
    mov x23, #0                         // whose turn it is
    mov w27, #0                         // row
5:  tbz x26, #0, 7f
    add x9, x24, x27, lsl #3
    ldr x28, [x9, #PIECES_HEADS]
    eor x28, x28, x25
    CHECK_WORD x28
6:  cbz x28, 7f
    ldp x10, x11, [x28]
    eor x10, x10, x28
    eor x10, x10, x25                   // the next one
    CHECK_WORD x10
    eor x11, x11, x28
    eor x11, x11, x25, ror #PIECE_ROTATE // size
    CHECK_WORD x11
    madd x3, x23, x22, x20
    ldr x3, [x3, #REGION_FIRST]
    sub x3, x3, #1
    PIECES_SECRET x16, x3, x17
    mov x1, x28
    mov x2, x11
    mov x28, x10
    bl Lpiece_add
    add x23, x23, #1
    cmp x23, x21
    csel x23, x23, xzr, lo
    b 6b
7:  lsr x26, x26, #1
    add w27, w27, #1
    cbnz x26, 5b
8:  LEAVE_10
    ret
    DAMAGED

// x0 = region -> x0 = its memory in the frame, 0 = none
INNER rt__pieces_first
    ldr x0, [x0, #REGION_FIRST]
    tbz x0, #0, 1f
    sub x9, x0, #1
    SECRET x10
    ldr x0, [x9, #PIECES_FIRST]
    eor x0, x0, x9
    eor x0, x0, x10
    CHECK_WORD x0
1:  ret
    DAMAGED

// x0 = region that begins again: without table, the current area is the memory of the frame
INNER rt__pieces_end
    ldr x9, [x0, #REGION_FIRST]
    tbz x9, #0, 1f
    sub x9, x9, #1
    SECRET x10
    eor x10, x10, x9
    ldp x11, x12, [x9, #PIECES_FIRST]
    eor x11, x11, x10
    eor x10, x10, #PIECES_END
    eor x12, x12, x10
    CHECK_WORD x11
    lsr x9, x12, #ADDRESS_BITS
    cbnz x9, 99f
    str x11, [x0, #REGION_FIRST]
    stp x11, x12, [x0]
1:  ret
    DAMAGED

// x0 = parent, x1 = child without memory of a frame: the parent gets the pieces, also those that were never memory of the
// child: a round of a parallel loop gives back what it has replaced to the region that stands in for the outer one
INNER rt__pieces_join
    ldr x9, [x1, #REGION_FIRST]
    tbz x9, #0, 1f
    ldr x10, [x0, #REGION_FIRST]
    tbnz x10, #0, Lpieces_move
    str x9, [x0, #REGION_FIRST]
    sub x9, x9, #1
    SECRET x11
    eor x10, x10, x11
    eor x10, x10, x9
    str x10, [x9, #PIECES_FIRST]
1:  ret
    // Both have a table. x9, x10 = REGION_FIRST of child and parent: every piece moves, the table behind them
Lpieces_move:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    sub x3, x10, #1
    sub x8, x9, #1
    PIECES_SECRET x16, x3, x17
    PIECES_SECRET x15, x8, x17
    ldr x5, [x8, #PIECES_ROWS]
    mov w4, #0
2:  tbz x5, #0, 5f
    add x9, x8, x4, lsl #3
    ldr x9, [x9, #PIECES_HEADS]
    eor x9, x9, x15
    CHECK_WORD x9
3:  cbz x9, 5f
    ldp x10, x11, [x9]
    eor x10, x10, x9
    eor x10, x10, x15                   // the next one
    CHECK_WORD x10
    eor x11, x11, x9
    eor x11, x11, x15, ror #PIECE_ROTATE // size
    CHECK_WORD x11
    mov x1, x9
    mov x2, x11
    bl Lpiece_add
    mov x9, x10
    b 3b
5:  lsr x5, x5, #1
    add w4, w4, #1
    cbnz x5, 2b
    mov x1, x8
    mov x2, #PIECES_BYTES
    bl Lpiece_add
    ldp x29, x30, [sp], #16
    ret
    DAMAGED
