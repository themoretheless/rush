// Blocks and chunks: where all memory comes from.
//
//   system -> blocks -> chunks of 4 KiB to 1 MiB -> caches of the threads -> regions
//
// A block is 1 MiB, aligned to 1 MiB, and holds chunks of one size; a chunk that is larger has
// a block of its own. The routines above this file (region.S) see chunks only.
//
// Everything threads share here is guarded by one lock, the first word of _rt__pool: lists,
// headers of blocks, counters. It is taken when the cache of a thread runs empty or full, so
// for a few chunks at a time, and never while the system maps memory. The one exception is the
// table that finds the block of an address: it is written under the lock and read without.
//
// A header of a chunk lies in front of memory that belongs to the program. It is believed only
// after its stamp has been checked: the address, a secret of the process and the size, folded
// into one word. Whoever wrote over a header stops the program there, not somewhere later.
#include "rt.inc"

#define MAP_LEAF_BITS 14                // one table for 16 GiB of addresses
#define MAP_ROOTS (1 << (ADDRESS_BITS - 20 - MAP_LEAF_BITS))
#define MAP_LEAF_BYTES (4 << MAP_LEAF_BITS)

#define LARGE_TRIES 64                  // free large blocks that are looked at
#define KEEP_SHIFT 6                    // free blocks stay up to a 64th of the memory of the machine,
#define KEEP_MIN 0x4000000              // but at least 64 MiB

SHARED_ZEROS _rt__pool, POOL_BYTES, 7
// The low 256 GiB cover the usual program heap. Put this small part
// of the directory among the hot globals, leaving the rest untouched.
#define MAP_LOW 16
ZEROS Lmap_low, 8 * MAP_LOW, 7
ZEROS Lmap_roots, 8 * (MAP_ROOTS - MAP_LOW), 7

.macro MAP_ROOT out, index
    ADDRESS \out, Lmap_low
    cmp \index, #MAP_LOW
    b.lo 87f
    ADDRESS \out, Lmap_roots
    sub \index, \index, #MAP_LOW
87: add \out, \out, \index, lsl #3
.endm
#ifndef __ELF__
// Tables live as long as the pool. Reserve one in zero-fill so that registering
// the first block needs no second mapping, whatever its address.
ZEROS Lmap_first, MAP_LEAF_BYTES, 7
ZEROS Lmap_used, 4, 2
#endif
SHARED_ZEROS _rt__debug_flags, 4, 2
SHARED_ZEROS _rt__quick_secret, 8, 3
ZEROS Lrooms_age, 4, 2

CONSTANTS
Lrooms:                                 // free chunks a thread keeps, 1 MiB first
    .byte 4, 2, 4, 4, 8, 8, 16, 16, 32
Lbatch:                                 // chunks that move together between a thread and the pool
    .byte 1, 1, 1, 1, 2, 2, 4, 4, 8

// ---- which block does an address belong to ------------------------------------------------------

// rt_block_of(address, out) -> 1 and out = start of the block, its bytes, address of the word for the
// GPU library; 0 = the address is not memory of a region
FUNC rt_block_of
    lsr x9, x0, #ADDRESS_BITS
    cbnz x9, 9f
    lsr x9, x0, #20 + MAP_LEAF_BITS
    MAP_ROOT x10, x9
    ldar x10, [x10]                     // pairs with stlr in Lmap_set: the table is zero or complete
    cbz x10, 9f
    ubfx x9, x0, #20, #MAP_LEAF_BITS
    ldr w9, [x10, x9, lsl #2]
    cbz w9, 9f
    lsl x9, x9, #20
    ldr x10, [x9, #BLOCK_SIZE]
    sub x11, x0, x9
    cmp x11, x10
    b.hs 9f
    add x11, x9, #BLOCK_GPU
    stp x9, x10, [x1]
    str x11, [x1, #16]
    mov x0, #1
    ret
9:  mov x0, #0
    ret

// x0 = block, x1 = its bytes, x2 = what the table says from now on: the block, or 0.
// The lock is held -> 0 done, 1 no memory for the table
LOCAL Lmap_set
    ENTER_6
    lsr x20, x0, #20                    // first unit of 1 MiB
    sub x1, x1, #1
    add x21, x20, x1, lsr #20           // last one
    lsr x22, x2, #20
    lsr x9, x0, #ADDRESS_BITS           // the system never does that; the table could not hold it
    cbnz x9, 8f
1:  lsr x9, x20, #MAP_LEAF_BITS
    MAP_ROOT x23, x9
    ldr x24, [x23]
    cbnz x24, 2f
    cbz x22, 3f
#ifndef __ELF__
    ADDRESS x10, Lmap_used             // the pool lock covers all writers
    ldr w11, [x10]
    cbnz w11, 4f
    mov w11, #1
    str w11, [x10]
    ADDRESS x24, Lmap_first
    b 5f
4:
#endif
    mov x0, #MAP_LEAF_BYTES
    mov x1, #PAGE_BYTES
    bl _rt__map
    cbz x0, 8f
    mov x24, x0
5:  stlr x24, [x23]
2:  and x9, x20, #(1 << MAP_LEAF_BITS) - 1
    str w22, [x24, x9, lsl #2]
    cmp x20, x21
    b.eq 7f
    add x20, x20, #1
    tst x20, #(1 << MAP_LEAF_BITS) - 1
    b.ne 2b
    b 1b
3:  orr x20, x20, #(1 << MAP_LEAF_BITS) - 1     // nothing to clear in this table
    add x20, x20, #1
    cmp x20, x21
    b.ls 1b
7:  mov x0, #0
    LEAVE_6
    ret
8:  mov x0, #1
    LEAVE_6
    ret

// ---- blocks ----------------------------------------------------------------------------------------

// x0 = bytes, a multiple of the page size -> a block nobody else knows, 0 = memory or limit exhausted
LOCAL Lblock_new
    ENTER_6
    mov x22, x0
1:  mov x20, #0
    LOCK_POOL
    ldp x9, x10, [x19, #POOL_TAKEN]
    ldr x11, [x19, #POOL_LIMIT]
    adds x9, x9, x22
    b.cs 8f
    cbz x11, 2f
    cmp x22, x11
    b.hi 8f
    cmp x9, x11
    b.hi 6f
2:  cmp x9, x10
    csel x10, x9, x10, hi
    stp x9, x10, [x19, #POOL_TAKEN]     // counted before it is taken: the limit holds at any moment
    UNLOCK_POOL
    mov x0, x22
    mov x1, #BLOCK_BYTES
    bl _rt__map
    mov x21, x0
    LOCK_POOL
    cbz x21, 5f
    mov x0, x21
    mov x1, x22
    mov x2, x21
    bl Lmap_set
    cbnz x0, 4f
    ADDRESS x9, _rt__secret
    ldr x9, [x9]
    mov w10, #MAGIC
    eor x9, x9, x10
    eor x9, x9, x21
    stp x9, x22, [x21, #BLOCK_MAGIC]
    mov w9, #BLOCK_UNUSED
    str w9, [x21, #BLOCK_RANK]
    ldr x9, [x19, #POOL_ALL]
    stp x9, xzr, [x21, #BLOCK_ALL_NEXT]
    cbz x9, 3f
    str x21, [x9, #BLOCK_ALL_PREV]
3:  str x21, [x19, #POOL_ALL]
    UNLOCK_POOL
    mov x0, x21
    LEAVE_6
    ret
4:  mov x0, x21
    mov x1, x22
    mov x2, #0
    bl Lmap_set
    mov x0, x21
    mov x1, x22
    bl _munmap
5:  ldr x9, [x19, #POOL_TAKEN]
    sub x9, x9, x22
    str x9, [x19, #POOL_TAKEN]
    // Free blocks of another size may stand in the way of the limit or of the system
6:  ldr x0, [x19, #POOL_LARGE]
    add x10, x19, #POOL_LARGE
    cbnz x0, 7f
    ldr x0, [x19, #POOL_FREE]
    add x10, x19, #POOL_FREE
    cbnz x0, 7f
    ldr x21, [x19, #POOL_LEAVING]
    cbz x21, 8f
    UNLOCK_POOL
    bl _sched_yield                     // another thread gives something back at this moment
    b 1b
7:  ldr x9, [x0, #BLOCK_NEXT]
    str x9, [x10]
    ldr x9, [x0, #BLOCK_SIZE]
    ldr x10, [x19, #POOL_KEPT]
    sub x10, x10, x9
    str x10, [x19, #POOL_KEPT]
    bl Lblock_leave
    UNLOCK_POOL
    mov x0, x20
    bl Lblocks_drop
    b 1b
8:  UNLOCK_POOL
    mov x0, #0
    LEAVE_6
    ret

// Gives a block back to the system in two steps, because that must not happen under the lock.
// First step, x0 = block no chunk of which is in use and that is in no list but the one of all
// blocks, x19 = the pool, its lock is held: the block enters the list x20
LOCAL Lblock_leave
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x21, [sp, #16]
    mov x21, x0
    ldp x9, x10, [x21, #BLOCK_ALL_NEXT]
    cbz x9, 1f
    str x10, [x9, #BLOCK_ALL_PREV]
1:  cbz x10, 2f
    str x9, [x10, #BLOCK_ALL_NEXT]
    b 3f
2:  str x9, [x19, #POOL_ALL]
3:  ldr x1, [x21, #BLOCK_SIZE]
    ldr x9, [x19, #POOL_LEAVING]
    add x9, x9, x1
    str x9, [x19, #POOL_LEAVING]
    mov x2, #0
    bl Lmap_set
    str x20, [x21, #BLOCK_NEXT]
    mov x20, x21
    ldr x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Second step: x0 = the list, 0 = empty, the lock is not held
LOCAL Lblocks_drop
    cbnz x0, 1f
    ret
1:  ENTER_6
    mov x20, x0
    mov x21, #0
2:  ldp x22, x24, [x20, #BLOCK_SIZE]    // size, word of the GPU library
    ldr x23, [x20, #BLOCK_NEXT]
    cbz x24, 3f
    ADDRESS x9, _rt__pool
    add x9, x9, #POOL_HOOK
    ldar x9, [x9]
    cbz x9, 3f
    mov x0, x24
    mov x1, x20
    mov x2, x22
    blr x9
3:  mov x0, x20
    mov x1, x22
    bl _munmap                          // a failure would leave the memory mapped and unused
    add x21, x21, x22
    mov x20, x23
    cbnz x20, 2b
    LOCK_POOL
    ldr x9, [x19, #POOL_TAKEN]
    sub x9, x9, x21
    str x9, [x19, #POOL_TAKEN]          // only now: the limit holds at any moment
    ldr x9, [x19, #POOL_LEAVING]
    sub x9, x9, x21
    str x9, [x19, #POOL_LEAVING]
    UNLOCK_POOL
    LEAVE_6
    ret

// ---- chunks of the pool --------------------------------------------------------------------------------

// x1 = rank, x19 = the pool, its lock is held -> x0 = chunk with a valid stamp, 0 = a block is
// needed. Changes x8..x14
LOCAL Lpool_pop
    add x8, x19, x1, lsl #3
    ldr x9, [x8, #POOL_PARTIAL]
    cbnz x9, 1f
    ldr x9, [x19, #POOL_FREE]
    cbz x9, 8f
    ldr x10, [x9, #BLOCK_NEXT]
    ldr x11, [x19, #POOL_KEPT]
    sub x11, x11, #BLOCK_BYTES
    str x10, [x19, #POOL_FREE]
    str x11, [x19, #POOL_KEPT]
    sub w10, w1, #RANK_MIN
    mov w11, #1
    lsl w11, w11, w10
    stp w1, w11, [x9, #BLOCK_RANK]      // rank, chunks that are free
    stp w11, wzr, [x9, #BLOCK_COUNT]    // chunks there are, chunks that were used
    str xzr, [x9, #BLOCK_FREE]
    stp xzr, xzr, [x9, #BLOCK_NEXT]
    str x9, [x8, #POOL_PARTIAL]
1:  ADDRESS x12, _rt__secret
    ldr x12, [x12]
    eor x12, x12, x1
    ldr x0, [x9, #BLOCK_FREE]
    cbz x0, 2f
    ldp x10, x11, [x0]                  // next free chunk, stamp
    eor x11, x11, x0
    cmp x11, x12
    b.ne 99f
    str x10, [x9, #BLOCK_FREE]
    b 4f
    // Chunks nobody had yet are cut one by one, so that their pages are not touched before
2:  ldr w10, [x9, #BLOCK_CARVED]
    add w11, w10, #1
    str w11, [x9, #BLOCK_CARVED]
    mov w11, #RANK_MAX + 12
    sub w11, w11, w1                    // log2 of the size
    lsl x10, x10, x11
    add x0, x9, x10
    cbnz x10, 3f
    add x0, x0, #BLOCK_HEAD
3:  eor x11, x0, x12
    str x11, [x0, #CHUNK_STAMP]
4:  ldr w10, [x9, #BLOCK_AVAIL]
    subs w10, w10, #1
    str w10, [x9, #BLOCK_AVAIL]
    b.ne 9f
    ldr x10, [x9, #BLOCK_NEXT]          // the last one: the block leaves the head of its list
    str x10, [x8, #POOL_PARTIAL]
    cbz x10, 9f
    str xzr, [x10, #BLOCK_PREV]
9:  ret
8:  mov x0, #0
    ret

// x0 = block -> goes on if its header is sound. Changes x10..x12
.macro CHECK_BLOCK block
    ADDRESS x10, _rt__secret
    ldr x10, [x10]
    mov w11, #MAGIC
    eor x10, x10, x11
    ldr x12, [\block, #BLOCK_MAGIC]
    eor x10, x10, \block
    cmp x10, x12
    b.ne 99f
.endm

// x0 = chunk with a checked stamp, x1 = its rank, x19 = the pool, its lock is held.
// A block that has to go enters the list x20. Changes x0, x8..x14
LOCAL Lpool_push
    and x9, x0, #-BLOCK_BYTES
    CHECK_BLOCK x9
    ldr w10, [x9, #BLOCK_RANK]
    cmp w10, w1
    b.ne 99f
    ldr x10, [x9, #BLOCK_FREE]
    str x10, [x0, #CHUNK_OLDER]
    str x0, [x9, #BLOCK_FREE]
    ldp w10, w11, [x9, #BLOCK_AVAIL]    // free ones, all
    add w10, w10, #1
    str w10, [x9, #BLOCK_AVAIL]
    add x8, x19, x1, lsl #3
    cmp w10, w11
    b.eq 2f
    cmp w10, #1
    b.ne 9f
    ldr x10, [x8, #POOL_PARTIAL]        // the first free one: the block enters the list
    stp x10, xzr, [x9, #BLOCK_NEXT]
    cbz x10, 1f
    str x9, [x10, #BLOCK_PREV]
1:  str x9, [x8, #POOL_PARTIAL]
    ret
    // No chunk is in use: the block can serve any size again. A block of one chunk was in no list
2:  cmp w11, #1
    b.eq 5f
    ldp x10, x11, [x9, #BLOCK_NEXT]
    cbz x10, 3f
    str x11, [x10, #BLOCK_PREV]
3:  cbz x11, 4f
    str x10, [x11, #BLOCK_NEXT]
    b 5f
4:  str x10, [x8, #POOL_PARTIAL]
5:  mov w10, #BLOCK_UNUSED
    str w10, [x9, #BLOCK_RANK]
    ldp x10, x11, [x19, #POOL_KEPT]     // free now, limit
    add x10, x10, #BLOCK_BYTES
    cmp x10, x11
    b.hi 6f
    str x10, [x19, #POOL_KEPT]
    ldr x10, [x19, #POOL_FREE]
    str x10, [x9, #BLOCK_NEXT]
    str x9, [x19, #POOL_FREE]
9:  ret
6:  stp x1, x30, [sp, #-16]!
    mov x0, x9
    bl Lblock_leave
    ldp x1, x30, [sp], #16
    ret
    DAMAGED

// ---- caches of the threads --------------------------------------------------------------------------------

// Once in a process, after the secret is there: limits of what is kept
INNER rt__memory_setup
    ADDRESS x9, _rt__secret
    ldr x9, [x9]
    ADDRESS x10, _rt__quick_secret
    str x9, [x10]
    ADDRESS x9, _rt__machine
    ldr x9, [x9, #MACHINE_MEMORY]
    lsr x9, x9, #KEEP_SHIFT
    mov x10, #KEEP_MIN
    cmp x9, x10
    csel x9, x9, x10, hi
    ADDRESS x10, _rt__pool
    str x9, [x10, #POOL_KEEP]
    ret

// Fills the rows of a new thread. x0 = record of the thread
INNER rt__cache_init
    ADDRESS x9, _rt__secret
    ldr x9, [x9]
    str x9, [x0, #THREAD_SECRET]
    mov x10, #RANK_MIN
    add x11, x0, #THREAD_CACHE + 32 * RANK_MIN
    mov x12, #BLOCK_BYTES
1:  eor x13, x9, x10
    stp xzr, xzr, [x11]
    stp x13, x12, [x11, #CACHE_STAMP]
    add x11, x11, #32
    lsr x12, x12, #1
    add x10, x10, #1
    cmp x10, #RANK_MAX
    b.ls 1b
    b Lrooms_set

// How many free chunks a thread may keep: less when memory is limited, so that the caches of 16
// threads hold at most an eighth of it; none when freed memory is watched, because then every
// chunk has to come by. The rows are empty. Changes x9..x17
LOCAL Lrooms_set
    ADDRESS x9, Lrooms_age
    ldar w9, [x9]
    str w9, [x0, #THREAD_ROOMS_AGE]
    ADDRESS x9, _rt__pool
    ldr x9, [x9, #POOL_LIMIT]
    lsr x9, x9, #7 + 3                  // for one thread and one size
    ADDRESS x10, _rt__debug_flags
    ldr w10, [x10]
    ADDRESS x11, Lrooms
    add x12, x0, #THREAD_ROOMS
    add x13, x0, #THREAD_CACHE + 32 * RANK_MIN
    mov w14, #20
1:  ldrb w15, [x11], #1
    cbz x9, 2f
    lsr x16, x9, x14
    cmp x16, x15
    csel x15, x16, x15, lo
2:  cmp w10, #0
    csel x15, x15, xzr, eq
    strb w15, [x12], #1
    str x15, [x13, #CACHE_ROOM]
    add x13, x13, #32
    sub w14, w14, #1
    cmp w14, #12
    b.hs 1b
    ret

// Gives all free chunks and entries of a thread to the pool. x0 = record of the thread
INNER rt__cache_flush
    ENTER_6
    mov x21, x0
    mov x1, #0
    bl _rt__entries_flush               // chunks can become free by that
    mov x20, #0
    LOCK_POOL
    mov x22, #RANK_MIN
1:  add x23, x21, x22, lsl #5
    ldr x24, [x23, #CACHE_CHUNK]
    cbz x24, 3f
2:  mov x0, x24
    mov x1, x22
    ldp x24, x9, [x0]
    ldr x10, [x23, #CACHE_STAMP]
    eor x9, x9, x0
    cmp x9, x10
    b.ne 99f
    bl Lpool_push
    cbnz x24, 2b
    str xzr, [x23, #CACHE_CHUNK]
    sub x9, x22, #RANK_MIN
    add x10, x21, #THREAD_ROOMS
    ldrb w9, [x10, x9]
    str x9, [x23, #CACHE_ROOM]
3:  add x22, x22, #1
    cmp x22, #RANK_MAX
    b.ls 1b
    UNLOCK_POOL
    mov x0, x20
    bl Lblocks_drop
    LEAVE_6
    ret
    DAMAGED

// x0 = record of the thread: follows a change of the limit or of the debug flags
LOCAL Lrooms_follow
    ADDRESS x9, Lrooms_age
    ldar w9, [x9]
    ldr w10, [x0, #THREAD_ROOMS_AGE]
    cmp w9, w10
    b.ne 1f
    ret
1:  stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x0
    bl _rt__cache_flush
    mov x0, x19
    bl Lrooms_set
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// x0 = record of the thread, x1 = rank, x2 = rank of the smallest chunk that will do
// -> x0 = chunk for a region, x1 = its rank; x0 = 0: memory or limit exhausted.
// What else the pool hands out goes into the cache of the thread
INNER rt__chunk_take
    ENTER_10
    mov x21, x0
    mov x22, x1
    mov x25, x1
    mov x26, x2
    mov x27, #0
    bl Lrooms_follow
1:  bl Lcache_pop
    cbnz x0, 7f
    bl Lcache_fill
    cbnz x0, 7f
    mov x0, #BLOCK_BYTES
    bl Lblock_new
    cbz x0, 3f
    mov x24, x0
    LOCK_POOL
    ldr x9, [x19, #POOL_FREE]
    str x9, [x24, #BLOCK_NEXT]
    str x24, [x19, #POOL_FREE]
    ldr x9, [x19, #POOL_KEPT]
    add x9, x9, #BLOCK_BYTES
    str x9, [x19, #POOL_KEPT]
    UNLOCK_POOL
    b 1b                                // another thread may have been faster: then once more
    // Nothing left. Free chunks this thread keeps may make a whole block, and a chunk of
    // another size does as well: first smaller ones that are large enough, then larger ones
3:  cbnz x27, 4f
    mov x27, #1
    mov x0, x21
    bl _rt__cache_flush
    b 1b
4:  mov x22, x26
5:  cmp x22, x25
    b.eq 6f
    bl Lcache_fill
    cbnz x0, 7f
6:  sub x22, x22, #1
    cmp x22, #RANK_MIN
    b.hs 5b
    mov x0, #0
    b 9f
7:  mov x24, x0
    ADDRESS x9, _rt__debug_flags
    ldr w9, [x9]
    cbz w9, 8f
    mov w9, #RANK_MAX + 12
    sub w9, w9, w22
    mov x1, #1
    lsl x1, x1, x9
    bl Lfill
8:  mov x0, x24
    mov x1, x22
9:  LEAVE_10
    ret

// x21 = record of the thread, x22 = rank -> x0 = the newest free chunk of the thread, 0 = none
LOCAL Lcache_pop
    add x23, x21, x22, lsl #5
    ldr x0, [x23, #CACHE_CHUNK]
    cbz x0, 1f
    ldp x9, x10, [x0]
    ldr x11, [x23, #CACHE_STAMP]
    eor x10, x10, x0
    cmp x10, x11
    b.ne 99f
    ldr x10, [x23, #CACHE_ROOM]
    add x10, x10, #1
    stp x9, x10, [x23]
1:  ret
    DAMAGED

// x21 = record of the thread, x22 = rank -> x0 = chunk from the pool, 0 = it has none.
// The cache of the thread gets a few more
LOCAL Lcache_fill
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x24, [sp, #16]
    LOCK_POOL
    mov x1, x22
    bl Lpool_pop
    mov x24, x0
    cbz x24, 2f
    add x23, x21, x22, lsl #5
    ADDRESS x9, Lbatch
    sub x10, x22, #RANK_MIN
    ldrb w20, [x9, x10]
    ldr x9, [x23, #CACHE_ROOM]
    cmp x20, x9
    csel x20, x20, x9, ls
1:  subs x20, x20, #1
    b.ls 2f
    mov x1, x22
    bl Lpool_pop
    cbz x0, 2f
    ldp x9, x10, [x23]
    str x9, [x0, #CHUNK_OLDER]
    sub x10, x10, #1
    stp x0, x10, [x23]
    b 1b
2:  UNLOCK_POOL
    mov x0, x24
    ldp x20, x24, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// x0 = record of the thread, x1 = chunks linked by CHUNK_OLDER, 0 = none: no region uses them any more
INNER rt__chunks_give
    ENTER_6
    mov x21, x0
    mov x22, x1
    bl Lrooms_follow
    cbz x22, 9f
1:  mov x0, x22
    ldp x22, x9, [x0]
    ldr x10, [x21, #THREAD_SECRET]
    eor x9, x9, x10
    eor x1, x9, x0                      // the rank, if the header is sound
    cbz x1, 5f
    sub x9, x1, #RANK_MIN
    cmp x9, #RANK_MAX - RANK_MIN
    b.hi 99f
    add x23, x21, x1, lsl #5
    ADDRESS x9, _rt__debug_flags
    ldr w9, [x9]
    cbz w9, 2f
    mov x24, x1
    ldr x1, [x23, #CACHE_BYTES]
    bl Lfill
    mov x1, x24
2:  ldp x9, x10, [x23]
    cbz x10, 3f
    sub x10, x10, #1
    str x9, [x0, #CHUNK_OLDER]
    stp x0, x10, [x23]
    b 8f
3:  bl Lcache_spill
    b 8f
    // A chunk with a block of its own
5:  mov x23, x0
    ADDRESS x9, _rt__debug_flags
    ldr w9, [x9]
    cbz w9, 6f
    sub x9, x23, #BLOCK_HEAD
    ldr x1, [x9, #BLOCK_SIZE]
    bl Lfill
6:  mov x0, x23
    bl Llarge_give
8:  cbnz x22, 1b
9:  LEAVE_6
    ret

// The cache is full: x0 = chunk, x1 = rank, x21 = thread, x23 = row. The chunk and half of the row
// go to the pool
LOCAL Lcache_spill
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x24, x25, [sp, #32]
    stp x0, x1, [sp, #48]
    mov x20, #0
    LOCK_POOL
    ldp x0, x1, [sp, #48]
    bl Lpool_push
    add x9, x21, #THREAD_ROOMS - RANK_MIN
    ldrb w24, [x9, x1]
    lsr x24, x24, #1
1:  cbz x24, 2f
    ldr x0, [x23, #CACHE_CHUNK]
    cbz x0, 2f
    ldp x9, x10, [x0]
    ldr x11, [x23, #CACHE_STAMP]
    eor x10, x10, x0
    cmp x10, x11
    b.ne 99f
    ldr x10, [x23, #CACHE_ROOM]
    add x10, x10, #1
    stp x9, x10, [x23]
    bl Lpool_push
    sub x24, x24, #1
    b 1b
2:  UNLOCK_POOL
    mov x0, x20
    bl Lblocks_drop
    ldp x24, x25, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
    DAMAGED

// ---- large chunks ---------------------------------------------------------------------------------------------

// x0 = record of the thread, x1 = bytes for the region, below 2^48
// -> a chunk with a block of its own, 0 = memory or limit exhausted
INNER rt__large_take
    ENTER_6
    mov x23, x0
    add x20, x1, #CHUNK_SLACK - 1
    add x20, x20, #PAGE_BYTES
    and x20, x20, #-PAGE_BYTES
    LOCK_POOL
    add x10, x20, x20, lsr #2           // at most a quarter too large
    add x11, x19, #POOL_LARGE - BLOCK_NEXT
    mov x21, #0
    mov w13, #LARGE_TRIES
1:  ldr x9, [x11, #BLOCK_NEXT]
    cbz x9, 3f
    subs w13, w13, #1
    b.lo 3f
    ldr x12, [x9, #BLOCK_SIZE]
    cmp x12, x20
    b.lo 2f
    cmp x12, x10
    b.hi 2f
    sub x10, x12, #1                    // the best one so far: only a smaller one is better
    mov x21, x9
    mov x22, x11
2:  mov x11, x9
    b 1b
3:  cbz x21, 4f
    ldr x9, [x21, #BLOCK_NEXT]
    str x9, [x22, #BLOCK_NEXT]
    ldr x9, [x21, #BLOCK_SIZE]
    ldr x10, [x19, #POOL_KEPT]
    sub x10, x10, x9
    str x10, [x19, #POOL_KEPT]
    UNLOCK_POOL
    b 5f
4:  UNLOCK_POOL
    mov x0, x20
    bl Lblock_new
    mov x21, x0
    cbnz x0, 5f
    mov x0, x23                         // free chunks of this thread may make whole blocks
    bl _rt__cache_flush
    mov x0, x20
    bl Lblock_new
    mov x21, x0
    cbz x0, 9f
5:  stp wzr, wzr, [x21, #BLOCK_RANK]    // one large chunk, none free
    str wzr, [x21, #BLOCK_SOLE]
    ADDRESS x9, _rt__secret
    ldr x9, [x9]
    add x0, x21, #BLOCK_HEAD
    eor x9, x9, x0
    str x9, [x0, #CHUNK_STAMP]
    ADDRESS x9, _rt__debug_flags
    ldr w9, [x9]
    cbz w9, 9f
    ldr x1, [x21, #BLOCK_SIZE]
    bl Lfill
9:  LEAVE_6
    ret

// x0 = chunk with a block of its own, x1 = bytes the region needs in it, below 2^48: tries to make the block
// longer where it is -> x0 = bytes it has got more, 0 = there is no room behind it
INNER rt__large_extend
    ENTER_6
    sub x21, x0, #BLOCK_HEAD
    add x20, x1, #CHUNK_SLACK - 1
    add x20, x20, #PAGE_BYTES
    and x20, x20, #-PAGE_BYTES          // new size
    LOCK_POOL
    CHECK_BLOCK x21
    ldp x24, x9, [x21, #BLOCK_SIZE]
    cbnz x9, 8f                         // the GPU knows it with this size
    subs x22, x20, x24                  // what is missing
    b.ls 8f
    ldp x9, x10, [x19, #POOL_TAKEN]
    ldr x11, [x19, #POOL_LIMIT]
    add x9, x9, x22
    cbz x11, 1f
    cmp x9, x11
    b.hi 8f
1:  cmp x9, x10
    csel x10, x9, x10, hi
    stp x9, x10, [x19, #POOL_TAKEN]     // counted before it is taken, as in Lblock_new
    UNLOCK_POOL
    mov x0, x22
    add x1, x21, x24
    bl _rt__map_at
    mov x23, x0
    LOCK_POOL
    cbz x23, 7f
    mov x0, x21
    mov x1, x20
    mov x2, x21
    bl Lmap_set
    cbnz x0, 6f
    str x20, [x21, #BLOCK_SIZE]
    UNLOCK_POOL
    mov x0, x22
    LEAVE_6
    ret
6:  mov x0, x23
    mov x1, x22
    bl _munmap
7:  ldr x9, [x19, #POOL_TAKEN]
    sub x9, x9, x22
    str x9, [x19, #POOL_TAKEN]
8:  UNLOCK_POOL
    mov x0, #0
    LEAVE_6
    ret

// x0 = chunk with a block of its own
LOCAL Llarge_give
    ENTER_6
    sub x21, x0, #BLOCK_HEAD
    mov x20, #0
    LOCK_POOL
    CHECK_BLOCK x21
    mov w9, #1
    stp wzr, w9, [x21, #BLOCK_RANK]     // free
    ldr x11, [x21, #BLOCK_SIZE]
    ldp x9, x10, [x19, #POOL_KEPT]
    add x9, x9, x11
    cmp x9, x10
    b.hi 1f
    str x9, [x19, #POOL_KEPT]
    ldr x9, [x19, #POOL_LARGE]
    str x9, [x21, #BLOCK_NEXT]
    str x21, [x19, #POOL_LARGE]
    b 2f
1:  mov x0, x21
    bl Lblock_leave
2:  UNLOCK_POOL
    mov x0, x20
    bl Lblocks_drop
    LEAVE_6
    ret
    DAMAGED

// x0 = chunk -> x0 = the end of its memory. The stamp has been checked, x1 = rank. Changes x9, x10
INNER rt__chunk_end
    cbz x1, 1f
    mov w9, #RANK_MAX + 12
    sub w9, w9, w1
    mov x10, #-1
    lsl x10, x10, x9
    orn x0, x0, x10
    add x0, x0, #1
    ret
1:  sub x0, x0, #BLOCK_HEAD
    ldr x9, [x0, #BLOCK_SIZE]
    add x0, x0, x9
    ret

// x0 = address, x1 = bytes: when freed memory is watched it gets a pattern. An address read from it
// cannot be used, a number is conspicuous
INNER rt__fill
    ADDRESS x9, _rt__debug_flags
    ldr w9, [x9]
    cbz w9, 1f
    mov x2, x1
    mov w1, #FILL_BYTE
    b _memset
1:  ret

// The same for a chunk. x0 = chunk, x1 = its bytes, those of the whole block if it is a large one
LOCAL Lfill
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x0
    sub x2, x1, #CHUNK_HEAD
    sub x9, x1, #CHUNK_SLACK
    tst x0, #BLOCK_HEAD                 // the first chunk of a block starts behind the header of the block
    csel x2, x2, x9, eq
    add x0, x0, #CHUNK_HEAD
    mov w1, #FILL_BYTE
    bl _memset
    mov x0, x19
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// ---- what programs may ask for ------------------------------------------------------------------------------------

// Limit or flags have changed. This thread follows at once, others when they need the pool the next time
LOCAL Lrooms_changed
    ADDRESS x9, Lrooms_age
    mov w10, #1
    ldaddal w10, w11, [x9]
    THREAD x0, x9, 1f
    b Lrooms_follow
1:  ret

// rt_memory_limit(bytes): at most so much is taken from the system for regions; 0 = no limit
// Free blocks go back at once if they are too much; what regions have already stays
FUNC rt_memory_limit
    PROBE
    ENTER_6
    mov x21, x0
    bl _rt__thread
    LOCK_POOL
    str x21, [x19, #POOL_LIMIT]
    UNLOCK_POOL
    bl Lrooms_changed
    mov x20, #0
    LOCK_POOL
    ldp x9, x10, [x19, #POOL_KEPT]      // and POOL_KEEP
    cbz x21, 1f
    ldr x11, [x19, #POOL_TAKEN]
    subs x11, x11, x21
    csel x11, x11, xzr, hi              // so much is above the limit
    subs x11, x9, x11
    csel x11, x11, xzr, hi
    cmp x10, x11
    csel x10, x10, x11, lo
1:  b Ltrim

// rt_memory_keep(bytes): free blocks above this go back to the system
FUNC rt_memory_keep
    PROBE
    ENTER_6
    mov x21, x0
    mov x20, #0
    bl _rt__thread                      // sets the first value
    LOCK_POOL
    str x21, [x19, #POOL_KEEP]
    mov x10, x21
    b Ltrim

// The end of a routine that began with ENTER_6. x10 = bytes of free blocks that may stay, x19 = the pool, its lock is
// held, x20 = 0
LOCAL Ltrim
    mov x22, x10
1:  ldr x9, [x19, #POOL_KEPT]
    cmp x9, x22
    b.ls 3f
    add x11, x19, #POOL_LARGE
    ldr x0, [x11]
    cbnz x0, 2f
    add x11, x19, #POOL_FREE
    ldr x0, [x11]
    cbz x0, 3f
2:  ldr x12, [x0, #BLOCK_NEXT]
    str x12, [x11]
    ldr x12, [x0, #BLOCK_SIZE]
    sub x9, x9, x12
    str x9, [x19, #POOL_KEPT]
    bl Lblock_leave
    b 1b
3:  UNLOCK_POOL
    mov x0, x20
    bl Lblocks_drop
    LEAVE_6
    ret

// rt_memory(what) -> bytes: 0 taken from the system for regions, 1 the largest value of that,
// 2 chunks regions hold now, 3 free blocks. The third is exact while no other thread allocates
FUNC rt_memory
    PROBE
    ENTER_6
    mov x20, x0
    bl _rt__thread
    mov x1, #0
    bl _rt__entries_flush               // a chunk with entries is not in use when all of them are free
    LOCK_POOL
    ldp x21, x9, [x19, #POOL_TAKEN]
    cbz x20, 8f
    mov x21, x9
    cmp x20, #1
    b.eq 8f
    ldr x21, [x19, #POOL_KEPT]
    cmp x20, #3
    b.eq 8f
    mov x21, #0
    cmp x20, #2
    b.ne 8f
    ldr x9, [x19, #POOL_ALL]
1:  cbz x9, 4f
    ldp w10, w11, [x9, #BLOCK_RANK]
    ldr w12, [x9, #BLOCK_COUNT]
    cbnz w10, 2f
    ldr x13, [x9, #BLOCK_SIZE]
    cmp w11, #0
    csel x13, x13, xzr, eq
    add x21, x21, x13
    b 3f
2:  cmp w10, #BLOCK_UNUSED
    b.eq 3f
    sub w12, w12, w11
    mov w13, #RANK_MAX + 12
    sub w13, w13, w10
    lsl x12, x12, x13
    add x21, x21, x12
3:  ldr x9, [x9, #BLOCK_ALL_NEXT]
    b 1b
4:  UNLOCK_POOL
    bl _rt__cached
    subs x21, x21, x0
    csel x21, x21, xzr, hs
    mov x0, x21
    LEAVE_6
    ret
8:  UNLOCK_POOL
    mov x0, x21
    LEAVE_6
    ret

// x0 = record of a thread -> bytes of the free chunks it keeps. Changes x9..x13
INNER rt__cached_bytes
    add x9, x0, #THREAD_ROOMS
    add x10, x0, #THREAD_CACHE + 32 * RANK_MIN
    mov x0, #0
    mov w11, #RANKS
1:  ldrb w12, [x9], #1
    ldr x13, [x10, #CACHE_ROOM]
    sub x12, x12, x13
    ldr x13, [x10, #CACHE_BYTES]
    madd x0, x12, x13, x0
    add x10, x10, #32
    subs w11, w11, #1
    b.ne 1b
    ret

// rt_block_hook(fn): fn(word, block, bytes) is called before a block whose word for the GPU is not 0
// goes back to the system
FUNC rt_block_hook
    ADDRESS x9, _rt__pool
    add x9, x9, #POOL_HOOK
    stlr x0, [x9]
    ret

// rt_debug(flags) -> the flags so far. 1 = memory is filled with a pattern when it is given back and
// before it is handed out
FUNC rt_debug
    PROBE
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x0, [x29, #24]
    bl _rt__thread
    ldr x0, [x29, #24]
    ADDRESS x9, _rt__debug_flags
    swpal w0, w10, [x9]
    str w10, [x29, #16]
    // rt_region_reset takes its short way only when the stamp fits to this value
    ADDRESS x9, _rt__secret
    ldr x9, [x9]
    mvn x10, x9
    cmp w0, #0
    csel x9, x9, x10, eq
    ADDRESS x10, _rt__quick_secret
    str x9, [x10]
    bl Lrooms_changed
    ldr w0, [x29, #16]
    ldp x29, x30, [sp], #32
    ret
