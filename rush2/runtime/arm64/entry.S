// Resources of regions: what has to be closed, a file, a socket, a library. Each one that is open has an entry in
// the list of its region, and fn(value) is called when the region ends, the newest entry first.
//
// Compiled code holds the address of the entry, and that stands for the resource: the first word is the value. An
// entry does not lie in the memory of its region, because it can move to another one. It comes from a chunk of 4 KiB
// that holds nothing but entries:
//
//   thread.ENTRIES   free entries of the thread, used without a lock; above ENTRIES_MOST some of them go back
//   chunk.STOCK      free entries of a chunk, under the lock of the pool. POOL_STOCK is the list of the chunks that
//                    have any; a chunk whose entries are all free leaves it and goes back like the chunk of a region
//
// So it does not matter which thread opens and which one closes, and nothing stays when threads end.
//
// Every entry carries a stamp, another one while it is free. It is compared before a list is changed: the second end
// of the same entry stops the process, and so does an entry something has written over.
#include "rt.inc"

#define ENTRIES_MOST 64                 // free entries a thread keeps
#define ENTRIES_BATCH 32                // so many move together

// Goes on when \entry has the stamp for \state. \own = its address ^ secret afterwards
.macro CHECK_ENTRY entry, state, own, tmp
    FETCH \own, \own, _rt__secret
    ldr \tmp, [\entry, #ENTRY_STAMP]
    eor \own, \own, \entry
    eor \tmp, \tmp, \own
    cmp \tmp, #\state
    b.ne 99f
.endm

// ---- what compiled code calls ---------------------------------------------------------------------------

// rt_region_close(region, fn, value) -> entry: fn(value) is called when the region ends, if not earlier. When there
// is no memory for the entry the resource is closed at once and the task fails
FUNC rt_region_close
    PROBE
    ENTER_6
    mov x19, x0
    mov x20, x1
    mov x21, x2
    ldr x9, [x19, #REGION_CHUNK]
    cbnz x9, 1f
    bl _rt__region_begin                // the thread knows only regions that have a chunk
    cbz x0, 2f
1:  bl _rt__thread
    bl Lentry_take
    cbz x0, 2f
    stp x21, x20, [x0, #ENTRY_VALUE]
    ADDRESS x9, _rt_task_drop
    cmp x20, x9
    b.ne 3f
    mov w9, #1
    str w9, [x21, #TASK_HELD]           // see rt__graves_end
3:  mov x1, x19
    bl Lentry_link
    LEAVE_6
    ret
2:  mov x0, x21
    blr x20
    mov x1, #ENTRY_BYTES
    b _rt__exhausted

// rt_entry_close(entry) -> result of fn(value), 0 when the resource was closed before. The value is -1 from now on,
// the entry stays where it is
FUNC rt_entry_close
    CHECK_ENTRY x0, ENTRY_LIVE, x9, x10
    ldp x9, x1, [x0, #ENTRY_VALUE]
    cbz x1, 1f
    mov x10, #-1
    stp x10, xzr, [x0, #ENTRY_VALUE]    // first: if fn fails, the clean-up does not call it again
    mov x0, x9
    br x1
1:  mov x0, #0
    ret
    DAMAGED

// rt_entry_end(entry): the variable that holds the resource ends. Closes it if it is still open; the entry is gone
FUNC rt_entry_end
    PROBE
    ENTER_6
    mov x19, x0
    bl Lentry_unlink
    ldp x20, x21, [x19, #ENTRY_VALUE]
    bl _rt__thread
    mov x1, x19
    bl Lentry_give
    mov x0, x20
    mov x1, x21
    LEAVE_6
    cbz x1, 1f
    br x1
1:  ret

// rt_entry_hand(entry, region): rt_entry_move for code of another task: a task in the entry gets a new owner (rt_task_hand)
FUNC rt_entry_hand
    PROBE
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x0, x1, [sp, #16]
    CHECK_ENTRY x0, ENTRY_LIVE, x9, x10
    ldp x0, x9, [x0, #ENTRY_VALUE]
    ADDRESS x10, _rt_task_drop
    cmp x9, x10
    b.ne 1f
    bl _rt_task_hand
1:  ldp x0, x1, [sp, #16]
    ldp x29, x30, [sp], #32
    b _rt_entry_move

// rt_entry_move(entry, region): the resource belongs to that region from now on, as its newest one
FUNC rt_entry_move
    PROBE
    ENTER_6
    mov x19, x0
    mov x20, x1
    ldr x9, [x20, #REGION_CHUNK]
    cbnz x9, 1f
    mov x0, x20
    bl _rt__region_begin
    cbz x0, 2f                          // it stays where it is, where the clean-up finds it
1:  mov x0, x19
    bl Lentry_unlink
    mov x0, x19
    mov x1, x20
    bl Lentry_link
    LEAVE_6
    ret
2:  mov x1, #ENTRY_BYTES
    b _rt__exhausted

// ---- the list of a region ----------------------------------------------------------------------------------

// x0 = entry in no list, x1 = region with a chunk: its newest one. Keeps x0
LOCAL Lentry_link
    ldr x9, [x1, #REGION_FINS]
    add x10, x1, #REGION_FINS
    stp x9, x10, [x0, #ENTRY_NEXT]      // and ENTRY_BACK
    cbz x9, 1f
    add x10, x0, #ENTRY_NEXT
    str x10, [x9, #ENTRY_BACK]
1:  str x0, [x1, #REGION_FINS]
    ret

// x0 = entry: leaves the list of its region
LOCAL Lentry_unlink
    CHECK_ENTRY x0, ENTRY_LIVE, x9, x10
    ldp x9, x10, [x0, #ENTRY_NEXT]
    ldr x11, [x10]
    cmp x11, x0
    b.ne 99f
    str x9, [x10]
    cbz x9, 1f
    str x10, [x9, #ENTRY_BACK]
1:  ret
    DAMAGED

// x0 = region: closes its resources, the newest first. Each one leaves the list before it is closed: when that fails,
// the clean-up goes on with the next one
INNER rt__entries_close
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x0
1:  ldr x0, [x19, #REGION_FINS]
    cbz x0, 2f
    bl _rt_entry_end
    b 1b
2:  ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// x0 = region with a chunk, x1 = region that ends: the entries of the second one are the newest of the first one
INNER rt__entries_join
    ldr x9, [x1, #REGION_FINS]
    cbz x9, 3f
    str xzr, [x1, #REGION_FINS]
    mov x10, x9
1:  ldr x11, [x10, #ENTRY_NEXT]
    cbz x11, 2f
    mov x10, x11
    b 1b
2:  add x10, x10, #ENTRY_NEXT           // behind the oldest one come those the first region has
    ldr x11, [x0, #REGION_FINS]
    str x11, [x10]
    cbz x11, 4f
    str x10, [x11, #ENTRY_BACK]
4:  str x9, [x0, #REGION_FINS]
    add x10, x0, #REGION_FINS
    str x10, [x9, #ENTRY_BACK]
3:  ret

// ---- free entries ------------------------------------------------------------------------------------------------

// x0 = record of the thread -> x0 = an entry in no list, 0 = there is no memory
LOCAL Lentry_take
    ldp x9, x10, [x0, #THREAD_ENTRIES]  // the newest free one, how many there are
    cbz x9, 1f
    CHECK_ENTRY x9, ENTRY_FREE, x11, x12
    ldr x12, [x9, #ENTRY_NEXT]
    sub x10, x10, #1
    stp x12, x10, [x0, #THREAD_ENTRIES]
    eor x11, x11, #ENTRY_LIVE
    str x11, [x9, #ENTRY_STAMP]
    mov x0, x9
    ret
1:  stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x0, [sp, #16]
    bl Lentries_fetch
    mov x9, x0
    ldr x0, [sp, #16]
    ldp x29, x30, [sp], #32
    cbnz x9, Lentry_take
    mov x0, #0
    ret
    DAMAGED

// x0 = record of the thread, x1 = entry in no list whose stamp was checked. Whoever still reads the value gets -1
LOCAL Lentry_give
    FETCH x9, x9, _rt__secret
    eor x9, x9, x1
    eor x9, x9, #ENTRY_FREE
    str x9, [x1, #ENTRY_STAMP]
    mov x9, #-1
    stp x9, xzr, [x1, #ENTRY_VALUE]
    ldp x9, x10, [x0, #THREAD_ENTRIES]
    str x9, [x1, #ENTRY_NEXT]
    add x10, x10, #1
    stp x1, x10, [x0, #THREAD_ENTRIES]
    cmp x10, #ENTRIES_MOST
    b.hi 1f
    ret
1:  mov x1, #ENTRIES_MOST - ENTRIES_BATCH
    b _rt__entries_flush

// x0 = record of a thread without free entries -> x0 = 1: it has some, 0: there is no memory
LOCAL Lentries_fetch
    PROBE
    ENTER_6
    mov x20, x0
    LOCK_POOL
    mov x21, #0                         // the entries for the thread
    mov x22, #0                         // and their number
2:  ldr x23, [x19, #POOL_STOCK]
    cbz x23, 5f
    ldr x9, [x23, #STOCK_FREE]
    ldr w10, [x23, #STOCK_COUNT]
3:  ldr x11, [x9, #ENTRY_NEXT]
    str x21, [x9, #ENTRY_NEXT]
    mov x21, x9
    mov x9, x11
    add x22, x22, #1
    subs w10, w10, #1
    b.eq 4f
    cmp x22, #ENTRIES_BATCH
    b.ne 3b
4:  str x9, [x23, #STOCK_FREE]
    str w10, [x23, #STOCK_COUNT]
    cbnz w10, 5f
    bl Lstock_unlink                    // this chunk has none left
    cmp x22, #ENTRIES_BATCH
    b.ne 2b
5:  UNLOCK_POOL
    cbz x22, 6f
    stp x21, x22, [x20, #THREAD_ENTRIES]
    mov x0, #1
    LEAVE_6
    ret
    // A new chunk for all. This thread takes its entries from it before anybody else gets the lock: a chunk goes back when an entry
    // returns to it, so one that nobody takes from would stay for good
6:  mov x0, x20
    mov x1, #RANK_MAX
    mov x2, #RANK_MAX
    bl _rt__chunk_take
    cbz x0, 9f
    mov x23, x0
    bl Lstock_cut
    LOCK_POOL
    bl Lstock_link
    b 2b                                // x21 and x22 are still 0
9:  LEAVE_6
    ret

// x23 = new chunk: divides its first 4 KiB into entries. It has more only when memory has become scarce
LOCAL Lstock_cut
    FETCH x9, x9, _rt__secret
    eor x9, x9, #ENTRY_FREE
    add x10, x23, #STOCK_HEAD
    orr x11, x23, #STOCK_SPAN - 1
    sub x11, x11, #ENTRY_BYTES - 1      // no entry begins behind this address
    mov x12, #0
    mov w13, #0
1:  eor x14, x9, x10
    str x14, [x10, #ENTRY_STAMP]
    str x12, [x10, #ENTRY_NEXT]
    mov x12, x10
    add w13, w13, #1
    add x10, x10, #ENTRY_BYTES
    cmp x10, x11
    b.ls 1b
    stp w13, w13, [x23, #STOCK_COUNT]   // and STOCK_ALL
    str x12, [x23, #STOCK_FREE]
    ret

// x0 = record of a thread, x1 = so many free entries it may keep: the others go back to their chunks
INNER rt__entries_flush
    ldr x9, [x0, #THREAD_ENTRIES_COUNT]
    cmp x9, x1
    b.hi 1f
    ret
1:  PROBE
    ENTER_6
    mov x20, x0
    mov x21, x1
    mov x22, #0                         // chunks whose entries are all free
    LOCK_POOL
2:  ldp x9, x10, [x20, #THREAD_ENTRIES]
    cmp x10, x21
    b.ls 4f
    CHECK_ENTRY x9, ENTRY_FREE, x11, x12
    ldr x11, [x9, #ENTRY_NEXT]
    sub x10, x10, #1
    stp x11, x10, [x20, #THREAD_ENTRIES]
    and x23, x9, #-STOCK_SPAN
    tst x23, #BLOCK_BYTES - 1
    add x10, x23, #BLOCK_HEAD
    csel x23, x10, x23, eq              // the first chunk of a block begins behind the header of the block
    ldr x10, [x23, #STOCK_FREE]
    str x10, [x9, #ENTRY_NEXT]
    str x9, [x23, #STOCK_FREE]
    ldp w9, w10, [x23, #STOCK_COUNT]    // and STOCK_ALL
    add w9, w9, #1
    str w9, [x23, #STOCK_COUNT]
    cmp w9, w10
    b.eq 3f
    cmp w9, #1
    b.ne 2b
    bl Lstock_link
    b 2b
3:  bl Lstock_unlink
    str x22, [x23, #CHUNK_OLDER]
    mov x22, x23
    b 2b
4:  UNLOCK_POOL
    mov x0, x20
    mov x1, x22
    bl _rt__chunks_give
    LEAVE_6
    ret
    DAMAGED

// x23 = chunk with entries, x19 = the pool, its lock is held: into the list of those with free entries, and out of it
LOCAL Lstock_link
    ldr x9, [x19, #POOL_STOCK]
    str x9, [x23, #CHUNK_OLDER]
    str xzr, [x23, #STOCK_NEWER]
    cbz x9, 1f
    str x23, [x9, #STOCK_NEWER]
1:  str x23, [x19, #POOL_STOCK]
    ret

LOCAL Lstock_unlink
    ldr x9, [x23, #CHUNK_OLDER]
    ldr x10, [x23, #STOCK_NEWER]
    cbz x9, 1f
    str x10, [x9, #STOCK_NEWER]
1:  cbz x10, 2f
    str x9, [x10, #CHUNK_OLDER]
    ret
2:  str x9, [x19, #POOL_STOCK]
    ret
