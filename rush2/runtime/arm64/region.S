// Regions: memory that is given back as a whole. The resources that are closed with it: entry.S.
//
// Compiled code takes memory from the current chunk by itself; it calls rt_region_more when the
// chunk is full. The path that matters is short: the size tells the rank of the next chunk, the
// cache of the thread has one, the region takes it. Everything else is done by ordinary routines
// behind a frame that saves all registers.
//
// What a failed task leaves behind must be found, and allocation must not pay for it. So only the
// step from "no chunk" to "first chunk" and back touches a list of the thread:
//
//   thread.CHAIN -> innermost region -> next one -> ... -> run frame -> regions of the frames
//                                                          above it -> ... -> end of the list
//
// Each link is a pair (region, key) and stands in the header of the newest chunk of the region in
// front. The key is the address of the region, or of the run frame: the stack grows down, so the
// list is sorted and its first key tells whether a new region belongs at the head. Regions that do
// not lie on the stack of the thread:
//   - the region of a task that runs on another thread than the one that waits for it: in no list
//     (NOT_LINKED), rt__guard and rt_join know it from the task;
//   - the same after rt_join: it belongs to the waiting frame, its key is that of the run frame - 16;
//   - the region of a shared value (bit 0 of its total): in no list, because it outlives the task.
//
// The current area (cur to end) is the rest of the newest chunk, with two exceptions: a large chunk holds a
// single piece and is never the current area, and a region to which pieces came back (pieces.S) goes on
// wherever there was room.
#include "rt.inc"

#define SIZE_LIMIT_BITS 47              // larger requests cannot be met and could overflow

TEXTS
Lframe_text:
    .asciz "fatal: a region with memory of a frame was handed over\n"
Lused_text:
    .asciz "fatal: a region was handed over to a record that is not empty\n"

// ---- new memory ------------------------------------------------------------------------------

// rt_region_more(region, size, align) -> address. Keeps
FUNC rt_region_more
    THREAD x16, x3, Lmore_slow
    ldr x3, [x0, #REGION_FIRST]
    tbnz x3, #0, Lmore_pieces
Lmore_chunk:
    ldr x3, [x0, #REGION_TOTAL]
    adds x17, x1, #CHUNK_SLACK - 1
    b.cs Lmore_slow
    cmp x2, #16
    b.hi Lmore_slow
    orr x17, x17, x3                    // twice as much as the region has, but enough for the size
Lmore_rank:
    lsr x2, x17, #20
    cbnz x2, Lmore_slow_16
    lsr x17, x17, #12
    clz x17, x17
    add x17, x16, x17, lsl #5           // the row of this rank
    ldr x2, [x17, #CACHE_CHUNK]
    cbz x2, Lmore_slow_16
    stp x4, x5, [sp, #-32]!
    stp x6, x7, [sp, #16]
    ldp x4, x5, [x2]                    // next free chunk, stamp
    ldp x6, x7, [x17, #CACHE_STAMP]     // the stamp without the address, bytes
    eor x5, x5, x2
    cmp x5, x6
    b.ne 99f
    ldr x5, [x17, #CACHE_ROOM]
    add x5, x5, #1
    stp x4, x5, [x17]
    add x5, x3, x7
    str x5, [x0, #REGION_TOTAL]
    sub x7, x7, #1
    orr x3, x2, x7
    add x3, x3, #1                      // the end: the first chunk of a block does not start at a multiple
    ldr x4, [x0, #REGION_CHUNK]
    cbz x4, 2f
    ldp x6, x7, [x4, #CHUNK_LINK]
1:  str x4, [x2, #CHUNK_OLDER]
    stp x6, x7, [x2, #CHUNK_LINK]
    str x2, [x0, #REGION_CHUNK]
    add x2, x2, #CHUNK_HEAD
    add x1, x1, #15
    and x1, x1, #-16
    add x1, x1, x2
    stp x1, x3, [x0]
    mov x0, x2
    ldp x6, x7, [sp, #16]
    ldp x4, x5, [sp], #32
    ret
    // The first chunk of a region. Usually the region is deeper in the stack than all others
2:  tbnz x5, #0, 4f
    ldp x6, x7, [x16, #THREAD_CHAIN]
    cmp sp, x0
    ccmp x0, x7, #2, ls                 // lower or equal: compare with the key, else "not lower"
    b.hs 3f
    stp x0, x0, [x16, #THREAD_CHAIN]
    b 1b
3:  stp x8, x9, [sp, #-80]!
    stp x10, x11, [sp, #16]
    stp x12, x13, [sp, #32]
    stp x14, x15, [sp, #48]
    str x30, [sp, #64]
    bl Lchain_insert
    ldr x30, [sp, #64]
    ldp x14, x15, [sp, #48]
    ldp x12, x13, [sp, #32]
    ldp x10, x11, [sp, #16]
    ldp x8, x9, [sp], #80
    b 1b
4:  mov x6, #NOT_LINKED
    mov x7, #0
    b 1b

// Pieces have come back to this region: they come first
LOCAL Lmore_pieces
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x0, x1, [sp, #16]
    bl _rt__piece_take
    cbz x0, 1f
    ldp x29, x30, [sp], #32
    ret
1:  ldp x0, x1, [sp, #16]
    THREAD x16, x3, 2f
    cmp x2, #16
    b.hi 2f
    adds x3, x1, #CHUNK_SLACK - 1
    b.cs 2f
    stp x9, x10, [sp, #-32]!
    str x11, [sp, #16]
    bl _rt__pieces_want
    orr x17, x9, x3
    ldr x11, [sp, #16]
    ldp x9, x10, [sp], #32
    ldp x29, x30, [sp], #32
    ldr x3, [x0, #REGION_TOTAL]
    b Lmore_rank
2:  ldp x29, x30, [sp], #32
    b Lmore_slow

LOCAL Lmore_slow_16
    mov x2, #16
LOCAL Lmore_slow
    KEEP_ALL
    bl Lmore
    UNKEEP_ALL
    ret

// As rt_region_more, C convention
LOCAL Lmore
    PROBE
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x1, [sp, #16]
    bl Lgrow
    cbz x0, 1f
    ldp x29, x30, [sp], #32
    ret
1:  ldr x1, [sp, #16]
    b _rt__exhausted

// x1 = bytes that were asked for: the task fails
INNER rt__exhausted
    mov x0, #KIND_MEMORY
    ADDRESS x2, _rt__pool
    ldr x2, [x2, #POOL_LIMIT]
    mov w3, #FORM_SIGNED
    b _rt__raise

// x0 = region without a chunk: gets one, although nothing is asked for, and the rest of the memory of its frame is
// not used -> 0 = memory or limit exhausted
INNER rt__region_begin
    stp xzr, xzr, [x0]
    mov x1, #0
    mov x2, #16
    b Lgrow

// x0 = region, x1 = size, x2 = alignment, a power of two -> address, 0 = memory or limit exhausted
LOCAL Lgrow
    ENTER_10
    mov x19, x0
    lsr x9, x1, #SIZE_LIMIT_BITS
    cbnz x9, 8f
    lsr x9, x2, #SIZE_LIMIT_BITS
    cbnz x9, 8f
    add x20, x1, #15
    and x20, x20, #-16
    cmp x2, #16
    mov w9, #16
    csel x21, x2, x9, hi
    bl _rt__thread
    mov x22, x0
    // The compiler sends alignments above 16 here without a look at the chunk
    ldp x9, x10, [x19]
    neg x11, x21
    add x12, x9, x21
    sub x12, x12, #1
    and x12, x12, x11                   // address
    add x13, x12, x20
    cbz x10, 1f
    cmp x13, x10
    b.hi 1f
    str x13, [x19]
    mov x0, x12
    b 9f
1:  add x23, x20, x21
    sub x23, x23, #16                   // enough for the size and any address the chunk may have
    add x24, x23, #CHUNK_SLACK - 1
    lsr x9, x24, #20
    cbnz x9, 2f
    lsr x9, x24, #12
    clz x2, x9                          // the smallest chunk that will do
    mov x0, x19
    bl _rt__pieces_want
    mov x11, #BLOCK_BYTES - 1
    cmp x9, x11
    csel x10, x9, x11, lo
    orr x24, x24, x10
    lsr x9, x24, #12
    clz x1, x9                          // the one that doubles the region
    mov x0, x22
    bl _rt__chunk_take
    mov x24, x1
    b 3f
    // A chunk of its own, which is never the current one: when the piece comes back, the chunk can go
2:  mov x0, x22
    mov x1, x23
    bl _rt__large_take
    cbz x0, 9f
    mov x23, x0
    ldur x9, [x23, #BLOCK_SIZE - BLOCK_HEAD]
    ldr x10, [x19, #REGION_TOTAL]
    add x10, x10, x9
    str x10, [x19, #REGION_TOTAL]
    neg x11, x21
    add x12, x23, #CHUNK_HEAD - 1
    add x12, x12, x21
    and x26, x12, x11                   // address
    sub x9, x26, x23
    add x9, x9, #BLOCK_HEAD
    stur w9, [x23, #BLOCK_SOLE - BLOCK_HEAD]
    ldr x9, [x19, #REGION_CHUNK]
    cbnz x9, 10f
    mov x0, x19
    mov x16, x22
    bl Lchain_insert
    stp x6, x7, [x23, #CHUNK_LINK]
    str xzr, [x23, #CHUNK_OLDER]
    str x23, [x19, #REGION_CHUNK]
    mov x0, x26
    b 9f
3:  cbz x0, 9f
    mov x23, x0
    mov x1, x24
    bl _rt__chunk_end
    mov x25, x0
    // The bytes of the chunk count with its header and, if it is the first one, that of the block
    mov w9, #RANK_MAX + 12
    sub w10, w9, w24
    mov x9, #1
    lsl x9, x9, x10
    ldr x10, [x19, #REGION_TOTAL]
    add x10, x10, x9
    str x10, [x19, #REGION_TOTAL]
    neg x11, x21
    add x12, x23, #CHUNK_HEAD - 1
    add x12, x12, x21
    and x26, x12, x11                   // address
    add x27, x26, x20                   // what is free behind it
    ldr x9, [x19, #REGION_CHUNK]
    cbz x9, 5f
    ldp x10, x11, [x19]
    sub x10, x11, x10
    sub x11, x25, x27
    cmp x11, x10
    b.hs 6f
    // The chunk so far has more room left: it stays the current one. x9 = that chunk
10: ldr x10, [x9, #CHUNK_OLDER]
    str x10, [x23, #CHUNK_OLDER]
    str x23, [x9, #CHUNK_OLDER]
    mov x0, x26
    b 9f
5:  mov x0, x19
    mov x16, x22
    bl Lchain_insert
    str xzr, [x23, #CHUNK_OLDER]
    b 7f
6:  ldp x6, x7, [x9, #CHUNK_LINK]
    str x9, [x23, #CHUNK_OLDER]
7:  stp x6, x7, [x23, #CHUNK_LINK]
    str x23, [x19, #REGION_CHUNK]
    stp x27, x25, [x19]
    mov x0, x26
    b 9f
8:  mov x0, #0
9:  LEAVE_10
    ret

// ---- the list of the thread ----------------------------------------------------------------------

// Goes on with the header of a chunk that is in use: \header = chunk, x17 = secret
.macro CHECK_CHUNK header, tmp
    ldr \tmp, [\header, #CHUNK_STAMP]
    eor \tmp, \tmp, x17
    eor \tmp, \tmp, \header
    cmp \tmp, #RANK_MAX
    b.hi 99f
.endm

// x0 = region that had no chunk, x16 = record of the thread: enters the region into the list
// -> x6, x7 = the pair for the header of its first chunk. Changes x8..x15, x17
LOCAL Lchain_insert
    ldr x9, [x0, #REGION_TOTAL]
    tbnz x9, #0, 2f
    ldp x10, x11, [x16, #THREAD_STACK_LOW]
    sub x9, x0, x10
    sub x11, x11, x10
    mov x12, #0                         // 1 = the region lies on the ordinary stack
    cmp x9, x11
    cset w12, lo
    b.lo 1f
    sub x9, x0, x16
    cmp x9, #THREAD_BYTES
    b.lo 1f
2:  mov x6, #NOT_LINKED
    mov x7, #0
    ret
1:  mov x8, x0
    // x8 = key: goes on
LOCAL Lchain_insert_key
    ldr x17, [x16, #THREAD_SECRET]
    add x13, x16, #THREAD_CHAIN         // address of the pair that names the next region
1:  ldp x6, x7, [x13]
    cbz x12, 2f
    sub x9, x7, x16                     // regions on the stack for clean-up are always further in
    cmp x9, #THREAD_BYTES
    b.lo 3f
2:  cmp x7, x8
    b.hs 4f
3:  ldr x14, [x6, #REGION_CHUNK]
    CHECK_CHUNK x14, x15
    add x13, x14, #CHUNK_LINK
    b 1b
4:  cmp x6, x0
    b.eq 99f                            // the function that had a region here did not free it
    stp x0, x8, [x13]
    ret
    DAMAGED

// x0 = region, x1 = its newest chunk with a sound header, x16 = record of the thread: takes the region
// out of the list. Changes x6..x9, x13..x15, x17
INNER rt__chain_remove
    ldp x6, x7, [x1, #CHUNK_LINK]
    cmp x6, #NOT_LINKED
    b.eq 3f
    ldr x17, [x16, #THREAD_SECRET]
    add x13, x16, #THREAD_CHAIN
1:  ldr x8, [x13]
    cmp x8, x0
    b.eq 2f
    cbz x8, 99f                         // it is in the list of another thread, or was freed before
    ldr x14, [x8, #REGION_CHUNK]
    CHECK_CHUNK x14, x15
    add x13, x14, #CHUNK_LINK
    b 1b
2:  stp x6, x7, [x13]
3:  ret
    DAMAGED

// rt_region_hand(to, from): a message changes hands. What the region `from` owns belongs to the empty record `to` from now
// on, the slot of a channel. Like the region of a shared value it is in no list of a task, until rt_region_join gives it to
// one or rt_region_free ends it
FUNC rt_region_hand
    ldr x9, [x0, #REGION_CHUNK]
    ldr x10, [x0, #REGION_FIRST]
    orr x9, x9, x10
    cbnz x9, 1f
    mov x9, #1
    str x9, [x0, #REGION_TOTAL]
    b _rt_region_join
1:  ADDRESS x0, Lused_text
    b _rt__fatal

// x0 = region of a task another thread has run: from now on it belongs to the frames under the
// innermost run frame of this thread
INNER rt__region_adopt
    ldr x1, [x0, #REGION_CHUNK]
    cbz x1, 9f
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x0, x1, [sp, #16]
    bl _rt__thread
    mov x16, x0
    ldp x0, x1, [sp, #16]
    ldr x17, [x16, #THREAD_SECRET]
    CHECK_CHUNK x1, x9
    ldr x9, [x1, #CHUNK_LINK]
    cmp x9, #NOT_LINKED
    b.ne 2f
    ldp x10, x11, [x16, #THREAD_STACK_LOW]
    sub x9, x0, x10
    sub x11, x11, x10
    mov x8, x0
    mov w12, #1
    cmp x9, x11
    b.lo 1f
    mov x12, #0
    ldr x9, [x16, #THREAD_RUN]          // 0 = no run frame: the last key of all
    sub x8, x9, #16
1:  bl Lchain_insert_key
    ldr x1, [sp, #24]
    stp x6, x7, [x1, #CHUNK_LINK]
2:  ldp x29, x30, [sp], #32
9:  ret
    DAMAGED

// x0 = region with chunks this thread has filled: another thread goes on with it
INNER rt__region_release
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x0, [sp, #16]
    bl _rt__thread
    mov x16, x0
    ldr x0, [sp, #16]
    ldr x1, [x0, #REGION_CHUNK]
    ldr x17, [x16, #THREAD_SECRET]
    CHECK_CHUNK x1, x9
    bl _rt__chain_remove
    mov x6, #NOT_LINKED
    stp x6, xzr, [x1, #CHUNK_LINK]
    ldp x29, x30, [sp], #32
    ret
    DAMAGED

// ---- the end of a region --------------------------------------------------------------------------------

// rt_region_free(region). Keeps
FUNC rt_region_free
    ldp x1, x2, [x0, #REGION_CHUNK]
    cbz x1, 3f
    cbnz x2, Lfree_slow                 // resources
    THREAD x16, x3, Lfree_slow
    ldr x3, [x16, #THREAD_CHAIN]
    cmp x3, x0
    b.ne Lfree_slow
    stp x4, x5, [sp, #-32]!
    stp x6, x7, [sp, #16]
    ldp x6, x7, [x1, #CHUNK_LINK]
    ldr x17, [x16, #THREAD_SECRET]
    ldp x2, x3, [x1]                    // older chunk, stamp
    eor x3, x3, x17
    eor x3, x3, x1                      // the rank
    sub x4, x3, #RANK_MIN
    cmp x4, #RANK_MAX - RANK_MIN
    b.hi 4f
    stp x6, x7, [x16, #THREAD_CHAIN]
1:  add x3, x16, x3, lsl #5
    ldp x4, x5, [x3]
    cbz x5, 5f                          // the cache is full
    sub x5, x5, #1
    str x4, [x1, #CHUNK_OLDER]
    stp x1, x5, [x3]
    cbz x2, 2f
    mov x1, x2
    ldp x2, x3, [x1]
    eor x3, x3, x17
    eor x3, x3, x1
    sub x4, x3, #RANK_MIN
    cmp x4, #RANK_MAX - RANK_MIN
    b.ls 1b
    b 5f                                // a large chunk or a damaged one: not our business
2:  ldp x6, x7, [sp, #16]
    ldp x4, x5, [sp], #32
3:  stp xzr, xzr, [x0]
    stp xzr, xzr, [x0, #16]
    stp xzr, xzr, [x0, #32]
    ret
4:  ldp x6, x7, [sp, #16]
    ldp x4, x5, [sp], #32
    b Lfree_slow
    // The region is out of the list, x1 = the chunks it still has
5:  ldp x6, x7, [sp, #16]
    ldp x4, x5, [sp], #32
    // The record may lie in one of them, and other threads may have them as soon as they are given back: it is cleared before
    stp xzr, xzr, [x0]
    stp xzr, xzr, [x0, #16]
    stp xzr, xzr, [x0, #32]
    KEEP_ALL
    PROBE
    stp x19, x1, [sp, #-16]!
    bl _rt__thread
    ldr x1, [sp, #8]
    bl _rt__chunks_give
    ldp x19, x1, [sp], #16
    UNKEEP_ALL
    ret

LOCAL Lfree_slow
    KEEP_ALL
    bl Lfree
    UNKEEP_ALL
    ret

// As rt_region_free, C convention
LOCAL Lfree
    PROBE
    ENTER_6
    mov x19, x0
    bl _rt__entries_close
    bl _rt__thread
    mov x16, x0
    mov x20, x0
    ldr x1, [x19, #REGION_CHUNK]
    mov x0, x19
    ldr x17, [x16, #THREAD_SECRET]
    CHECK_CHUNK x1, x9
    bl _rt__chain_remove
    ldr x1, [x19, #REGION_CHUNK]
    stp xzr, xzr, [x19]
    stp xzr, xzr, [x19, #16]
    stp xzr, xzr, [x19, #32]
    mov x0, x20
    bl _rt__chunks_give
    LEAVE_6
    ret
    DAMAGED

// x0 = region of a task that failed, without resources. If the record of the task lies in the first place of a chunk of
// the region, this chunk stays and becomes the only one; everything else is given back
INNER rt__region_strip
    PROBE
    ENTER_6
    mov x19, x0
    ldr x21, [x19, #REGION_CHUNK]
    cbz x21, 5f
    bl _rt__thread
    mov x20, x0
    ldr x17, [x20, #THREAD_SECRET]
    CHECK_CHUNK x21, x9
    mov x0, x19
    mov x1, x21
    mov x16, x20
    bl _rt__chain_remove
    mov x22, x21                        // the chunk that stays
    mov x11, #0                         // the one in front of it
1:  add x9, x22, #CHUNK_HEAD
    cmp x9, x19
    b.eq 2f
    mov x11, x22
    ldr x22, [x22, #CHUNK_OLDER]
    cbnz x22, 1b
    mov x13, #0
    b 4f
2:  ldr x12, [x22, #CHUNK_OLDER]
    cbz x11, 3f
    str x12, [x11, #CHUNK_OLDER]
    mov x12, x21
3:  mov x21, x12
    mov x9, #NOT_LINKED
    str xzr, [x22, #CHUNK_OLDER]
    stp x9, xzr, [x22, #CHUNK_LINK]
    ldr x17, [x20, #THREAD_SECRET]
    CHECK_CHUNK x22, x9                 // x9 = its rank
    mov w12, #RANK_MAX + 12
    sub w12, w12, w9
    mov x13, #1
    lsl x13, x13, x12
4:  stp xzr, xzr, [x19]
    stp x22, xzr, [x19, #REGION_CHUNK]
    stp x13, xzr, [x19, #REGION_TOTAL]
    mov x0, x20
    mov x1, x21
    bl _rt__chunks_give
5:  LEAVE_6
    ret
    DAMAGED

// rt_region_reset(region): for the next round of a loop. Keeps
FUNC rt_region_reset
    ldp x1, x2, [x0, #REGION_CHUNK]
    ldr x3, [x0, #REGION_FIRST]         // memory of the frame, or none: then the end is 0 as well
    tbnz x3, #0, 2f                     // pieces came back: the current area can be anywhere
    cbz x1, 1f
    FETCH x16, x16, _rt__quick_secret    // does not fit when freed memory is watched
    ldp x3, x17, [x1]                   // older chunk, stamp
    orr x2, x2, x3
    cbnz x2, 2f
    eor x17, x17, x16
    eor x17, x17, x1
    sub x17, x17, #RANK_MIN
    cmp x17, #RANK_MAX - RANK_MIN
    b.hi 2f
    add x1, x1, #CHUNK_HEAD
    str x1, [x0, #REGION_CUR]
    ret
1:  str x3, [x0, #REGION_CUR]
    ret
2:  KEEP_ALL
    bl Lreset
    UNKEEP_ALL
    ret

LOCAL Lreset
    PROBE
    ENTER_6
    mov x19, x0
    bl _rt__entries_close
    bl _rt__thread
    mov x20, x0
    mov x0, x19
    bl _rt__pieces_end                  // cur, end and first are again as without the table
    ldr x21, [x19, #REGION_CHUNK]
    cbz x21, 9f
    ldr x17, [x20, #THREAD_SECRET]
    CHECK_CHUNK x21, x22                // x22 = rank
    ldr x1, [x21, #CHUNK_OLDER]
    str xzr, [x21, #CHUNK_OLDER]
    mov x0, x20
    bl _rt__chunks_give
    mov x0, x21
    mov x1, x22
    bl _rt__chunk_end
    add x9, x21, #CHUNK_HEAD
    stp x9, x0, [x19]
    cbnz x22, 1f
    // A large chunk that is the current area from now on can hold more than one piece
    stur wzr, [x21, #BLOCK_SOLE - BLOCK_HEAD]
    ldur x11, [x21, #BLOCK_SIZE - BLOCK_HEAD]
    b 2f
1:  mov w12, #RANK_MAX + 12
    sub w12, w12, w22
    mov x11, #1
    lsl x11, x11, x12
2:  ldr x12, [x19, #REGION_TOTAL]
    bfxil x11, x12, #0, #2              // the marks stay
    str x11, [x19, #REGION_TOTAL]
    mov x0, x9
    ldr x1, [x19, #REGION_END]
    sub x1, x1, x9
    bl _rt__fill
9:  LEAVE_6
    ret
    DAMAGED

// ---- handing over ----------------------------------------------------------------------------------------------

#define TAIL_LEAST 256
// rt_region_join(parent, child): the parent owns what the child owned, the child is empty.
// A child with memory of its frame cannot be joined, the memory would end with the frame
FUNC rt_region_join
    PROBE
    ENTER_6
    mov x19, x0
    mov x20, x1
    mov x0, x20
    bl _rt__pieces_first
    cbnz x0, 10f
    mov x0, x19
    mov x1, x20
    bl _rt__pieces_join
    str xzr, [x20, #REGION_FIRST]
    ldr x21, [x20, #REGION_CHUNK]
    cbz x21, 7f
    bl _rt__thread
    mov x22, x0
    mov x16, x0
    ldr x17, [x16, #THREAD_SECRET]
    CHECK_CHUNK x21, x9
    mov x0, x20
    mov x1, x21
    bl _rt__chain_remove
    ldr x23, [x19, #REGION_CHUNK]
    cbnz x23, 1f
    // The parent had none: it takes the place of the child
    mov x0, x19
    mov x16, x22
    bl Lchain_insert
    stp x6, x7, [x21, #CHUNK_LINK]
    ldp x9, x10, [x20]
    stp x9, x10, [x19]
    str x21, [x19, #REGION_CHUNK]
    b 5f
    // Two lists of chunks: the one with more room left stays or comes in front, the room of the other one becomes a piece
1:  mov x9, x21                         // the oldest chunk of the child
2:  ldr x10, [x9, #CHUNK_OLDER]
    cbz x10, 3f
    mov x9, x10
    b 2b
3:  ldp x10, x11, [x19]
    ldp x12, x13, [x20]
    mov x22, x10
    mov x14, x12
    sub x10, x11, x10
    sub x11, x13, x12
    cmp x11, x10
    csel x24, x22, x14, hi              // start and bytes of the smaller one
    csel x22, x10, x11, hi
    b.hi 4f
    ldr x10, [x23, #CHUNK_OLDER]
    str x10, [x9, #CHUNK_OLDER]
    str x21, [x23, #CHUNK_OLDER]
    b 6f
4:  str x23, [x9, #CHUNK_OLDER]
    ldp x6, x7, [x23, #CHUNK_LINK]
    stp x6, x7, [x21, #CHUNK_LINK]
    str x21, [x19, #REGION_CHUNK]
    stp x12, x13, [x19]
6:  cmp x22, #TAIL_LEAST
    b.lo 5f
    mov x0, x19
    mov x1, x24
    mov x2, x22
    bl _rt_region_give
5:  mov x0, x19
    mov x1, x20
    bl _rt__entries_join                // they are younger and closed first
    ldr x9, [x19, #REGION_TOTAL]
    ldr x10, [x20, #REGION_TOTAL]
    and x11, x10, #-4                   // each keeps the marks it has
    add x9, x9, x11
    str x9, [x19, #REGION_TOTAL]
    and x10, x10, #3
    stp xzr, xzr, [x20]
    stp xzr, xzr, [x20, #16]
    stp x10, xzr, [x20, #REGION_TOTAL]
9:  LEAVE_6
    ret
    // It has no chunk, but its current area may be the rest of a piece that was dealt out to it
7:  ldp x1, x9, [x20]
    subs x2, x9, x1
    stp xzr, xzr, [x20]
    b.eq 8f
    mov x0, x19
    bl _rt_region_give
8:  mov x0, x19
    mov x1, x20
    bl _rt__entries_join
    b 9b
10: ADDRESS x0, Lframe_text
    b _rt__fatal
    DAMAGED
