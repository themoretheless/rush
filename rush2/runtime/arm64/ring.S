// The ring of a channel for plain values of up to 8 bytes. Ordinary
// rings have 128-byte alignment. Two capacity-one rings can instead
// start 48 bytes apart on a 64-byte boundary (low_task.r, ring_hint).
// Both CAS pairs are 16-byte aligned. See docs/runtime.md for offsets.
//
// Each side has a counter: the number of the next value that comes, or goes. Every place has a turn (after D. Vyukov): p says that the value with
// number p may be put in, p + 1 that it may be taken out. Whoever moves the counter from p to p + 1 has place p until it writes the turn.
//
// Nobody ever waits for a task of its own side. A task that loses its core between the counter and the turn holds up only those who need just that
// place. To them the ring is empty or full. (The first ring had its values published in the order of the claims: with more tasks than free cores
// each one then waited for the system to run just the one before it, 60,000 values took more than 90 seconds.)
//
// Beside each counter stands a limit: all numbers below it have been seen ready. Up to SCAN places are looked at together, then the numbers below the
// limit need no look at their turn, and no order between the loads of one value and those of the next. That order is what costs most: with it every
// line of memory that comes from the other core is waited for alone. Whoever sets a limit has a barrier between his look and all that he does later.
// Another thread that goes by this limit needs one of its own, so the limit says whose it is. Both are read and written as one (FEAT_LSE2).
//
// Those who wait: each side counts them, and who is about to sleep sets RING_WANT_BIT in the counter of the OTHER side. That side moves its counter with
// a compare and swap of the whole word, so nobody can miss the bit who claims after it was set: he takes it away, does his work and wakes one. When the
// number that we need was claimed before we set the bit, that task may not know of us; it is done within a few instructions unless it lost its core.
// Then (result 10) we sleep for a short time only and look again. Whoever has waited and goes on asks for the others that still wait: it wakes one
// if there is something for him, else it sets the bit again. So, as long as somebody sleeps without a limit, the bit is set or a wake is on its way.
#include "rt.inc"

#define RING_COMES 0                    // the number, RING_WANT_BIT: a taker waits, RING_SHUT_BIT is set at the end
#define RING_ROOM 16                    // the places of all numbers below are free, and at 24 the thread that has seen it
#define RING_GOES 128                   // the number, RING_WANT_BIT: a giver waits
#define RING_THERE 144                  // end of the ready interval and its width flag, observer at 152
#define RING_MASK 256                   // places - 1
#define RING_MOST 264                   // the capacity, at most as large as the number of places
#define RING_TAKERS 272                 // how many wait for a value
#define RING_GIVERS 280                 // how many wait for room
#define RING_SIDES 288                  // sides that tried a group: 1 = send, 2 = receive
#define RING_BLOCK 296                  // first block size minus 1, 0 for interleaved cells
#define RING_PAGED_BIT 8                // in RING_BLOCK, low bits still give the group width
#define PAGE_SHIFT 13
#define PAGE_MASK ((1 << PAGE_SHIFT)-1)
#define RING_PAD 304                    // words before the last block of a short ring
#define RING_OLDEST 312                 // first number on the oldest live page
#define RING_HELP 320                   // 0 allocator, 1 available, 2 moving a page
#define RING_CELLS 384                  // directory or blocks of turns followed by values
#define RING_PACK_BIT 62               // on a group release, values occupy the last half
#define RING_WANT_BIT 61
#define RING_SHUT_BIT 62
#define NUMBER 0x1FFFFFFFFFFFFFFF       // of a counter without its bits

#define GROUP_LEN 128
#define SCAN 64
#define LOOK_NS 50000                   // ordinary rt_ring_look deadline
#define LOOK_GROUP_NS 200000            // large grouped channel with an active peer
#define LOOK_TOGETHER_NS 2000           // so long it waits for half a ring

// Between two steps that others can come between. Changes nothing but the flags
.macro BETWEEN
#ifdef RT_STRESS
    str x30, [sp, #-16]!
    mrs x30, CNTVCT_EL0                 // one time in 32: with more threads than cores each pause can cost milliseconds
    ubfx x30, x30, #1, #5
    cbnz x30, 99f
    YIELD_POINT
99: ldr x30, [sp], #16
#endif
.endm

// x4 = the turn of number \n. Clobbers x9. A block contains
// its turns followed by the same number of consecutive words.
// Short rings have one or two blocks totalling the capacity. A zero
// block field means that each turn is followed by its own value,
// as in older IR using a power-of-two array of interleaved cells.
// On a paged ring, a null directory entry has no turns yet.
// A caller that has already claimed this number knows the page.
.macro PLACE n, missing
    ldr x9, [x0, #RING_BLOCK]
    tbnz x9, #RING_PAGED_BIT, 95f
    cbz x9, 98f
    cmp x6, #(2*GROUP_LEN-1)
    b.hs 98f
    add x9, x6, #1
    udiv x4, \n, x9
    msub x4, x4, x9, \n
    ldr x9, [x0, #RING_BLOCK]
    cmp x9, x6
    b.eq 96f
    cmp x4, x9
    b.ls 97f
    add x4, x4, x9
    add x4, x4, #1
96: ldr x9, [x0, #RING_PAD]
    add x4, x4, x9
    ldr x9, [x0, #RING_BLOCK]
    cmp x9, x6
    sub x9, x6, x9
    sub x9, x9, #1
    csel x9, x6, x9, eq
97: add x4, x5, x4, lsl #3
    b 99f
98: and x4, \n, x6
    and x9, x4, x9
    add x4, x5, x4, lsl #4
    sub x4, x4, x9, lsl #3
    ldr x9, [x0, #RING_BLOCK]
    b 99f
95: and x4, \n, x6
    lsr x9, x4, #PAGE_SHIFT
    add x9, x5, x9, lsl #3
    ldar x9, [x9]
.ifnb \missing
    cbz x9, \missing
.endif
    and x4, x4, #PAGE_MASK
    add x9, x9, x4, lsl #4
    and x4, x4, #(GROUP_LEN-1)
    sub x4, x9, x4, lsl #3
    mov x9, #(GROUP_LEN-1)
99:
.endm

// x5 is the first turn and n is a position on this lap. A
// marked release of the group covers every position. With whole=1,
// accept a group of individual releases too, after checking them all.
// The last turn alone cannot rule out a stalled consumer of the first.
// Destroys x4, x9, x10, x17, and for whole=1 also x11..x13.
.macro GROUP_FREE n, busy, whole
    orr x17, \n, #(GROUP_LEN-1)
.if \whole
    // A logical predecessor was necessarily published. Its page
    // can now be absent only after all of it was released.
    PLACE x17, 74f
.else
    PLACE x17, \busy
.endif
    ldr x9, [x4]
    orr x10, x17, #(1 << 63)
    cmp x9, x10
.if \whole
    b.eq 74f
    cmp x9, x17
    b.ne \busy
    sub x10, x4, #((GROUP_LEN-1)*8)
    sub x11, x17, #(GROUP_LEN-1)
73: ldp x12, x13, [x10], #16
    cmp x12, x11
    add x11, x11, #1
    ccmp x13, x11, #0, eq
    b.ne 9f
    add x11, x11, #1
    cmp x11, x17
    b.ls 73b
74:
.else
    b.ne \busy
.endif
.endm

// x12 = this thread
.macro MYSELF
#ifdef __ELF__
    mrs x12, TPIDR_EL0
#else
    mrs x12, TPIDRRO_EL0
    and x12, x12, #~7
#endif
.endm

// One waits less. x9 = how many there were
.macro GOES_ON word
    add x10, x0, #\word
    mov x9, #-1
    ldaddal x9, x9, [x10]
.endm

// No individual turn matched. A completed group leaves a mark
// in the last turn. A consumer of one cell can cache the remainder
// just as if it had scanned every turn. It still claims only one.
// If another task passed the group before we checked, try its new
// counter rather than treating an old turn as a full or empty ring.
.macro GROUP_REST take
    ldr x9, [x0, #RING_BLOCK]
    cbz x9, 72f
    cmp x6, #(2*GROUP_LEN-1)
    b.hs 75f
    add x9, x6, #1
    udiv x14, x13, x9
    mul x14, x14, x9
    sub x10, x13, x14
    ldr x9, [x0, #RING_BLOCK]
    cmp x10, x9
    csel x9, x9, x6, ls
    add x14, x14, x9
    PLACE x14
    b 76f
75: orr x14, x13, #(GROUP_LEN-1)
    PLACE x14, 71f
76: ldr x10, [x4]
    add x15, x14, #1
.if \take
    orr x14, x15, #(1 << 63)
    tbz x10, #RING_PACK_BIT, 77f
    orr x14, x14, #(1 << RING_PACK_BIT)
    orr x15, x15, #(1 << RING_PACK_BIT)
77:
.else
    orr x14, x14, #(1 << 63)
.endif
    cmp x10, x14
    b.ne 71f
.if !\take
    // A group of physical turns cannot promise the logical room
    // of a smaller channel. Its scan checks both limits instead.
    ldr x14, [x0, #RING_MOST]
    cmp x14, x6
    b.ls 71f
.endif
    dmb ishld
    stp x15, x12, [x7]
.if \take
    mov x14, x15
.endif
    b 2b
71:
.if \take
    ldr x10, [x17]
.else
    ldr x10, [x0]
.endif
    cmp x10, x3
    b.ne 1b
72:
.endm

// A channel of capacity one has only two states plus the closed flag.
// State and value fit in one aligned CAS pair. Even if the same pair
// comes around again, the exchange itself transfers the current value.
// Close sets the usual bit in the first word. A closed slot still drains.
//
// Register a sleeper before marking the state. The mark is sticky. A
// successful exchange after it checks the opposite count, otherwise the
// waiter sees the exchange when it marks the state and checks again.
// One exchange creates exactly one opportunity for the opposite side.
.macro ONE_WAIT word
    cmp x2, #1
    b.ne 1f
    add x9, x0, #\word
    ldaddal x2, x10, [x9]
1:  BETWEEN
    mov x9, #(1 << RING_WANT_BIT)
    ldsetal x9, x10, [x0]
    BETWEEN
.endm

.macro ONE_DONE own, other
    cbz x2, 1f
    GOES_ON \own
1:  tbz x4, #RING_WANT_BIT, 2f
    add x9, x0, #\other
    ldar x10, [x9]
    cmp x10, #0
    cset x0, ne
    ret
2:  mov x0, #0
    ret
.endm

// Only the allocator holds the ordinary mutex. It only has to wait for
// a move already in progress, which neither calls out nor allocates.
// Before the first allocation, and if the allocator fails, help is off.
FUNC rt_ring_guard
    add x9, x0, #RING_HELP
    cbz x1, 2f
1:  mov x10, #1
    casal x10, xzr, [x9]
    cmp x10, #2
    b.eq 1b
    ret
2:  mov x10, #1
    stlr x10, [x9]
    ret

// Called with the directory locked. Nobody can pass the absent
// page, so no page can wrap while it is being examined. A claim
// moves GOES before the payload was read. Check the release of
// each whole group (or all individual turns) before reusing storage.
// No memory is freed: speculative scans may still see old addresses.
// Only a successful claim permits access to the payload.
FUNC rt_ring_reuse
    ldr x3, [x0, #RING_OLDEST]
    add x7, x3, #(1 << PAGE_SHIFT)
    cmp x1, x7
    b.lo 9f
    add x4, x0, #RING_GOES
    ldar x4, [x4]
    and x4, x4, #NUMBER
    cmp x4, x7
    b.lo 9f
    add x5, x0, #RING_CELLS
    ldr x6, [x0, #RING_MASK]
    and x4, x3, x6
    lsr x4, x4, #PAGE_SHIFT
    add x14, x5, x4, lsl #3
    ldr x15, [x14]
    cbz x15, 9f
    add x3, x3, x6
    add x3, x3, #1
    add x8, x3, #(1 << PAGE_SHIFT)
1:  GROUP_FREE x3, 9f, 1
    add x3, x3, #GROUP_LEN
    cmp x3, x8
    b.lo 1b
    dmb ishld
    str x7, [x0, #RING_OLDEST]
    stlr xzr, [x14]
    // A group released as a unit left only old turns inside it.
    // Individual releases can contain a future lap's numbers. Clear
    // those before marking the group free for its new position.
    mov x3, x15
    add x4, x15, #(16 << PAGE_SHIFT)
    add x5, x1, #(GROUP_LEN-1)
    orr x5, x5, #(1 << 63)
    movi v0.2d, #0
2:  ldr x8, [x3, #((GROUP_LEN-1)*8)]
    tbnz x8, #63, 4f
    mov x9, x3
    add x10, x3, #(GROUP_LEN*8)
3:  stp q0, q0, [x9], #32
    stp q0, q0, [x9], #32
    stp q0, q0, [x9], #32
    stp q0, q0, [x9], #32
    cmp x9, x10
    b.lo 3b
4:  str x5, [x3, #((GROUP_LEN-1)*8)]
    add x5, x5, #GROUP_LEN
    add x3, x3, #(GROUP_LEN*16)
    cmp x3, x4
    b.lo 2b
    mov x0, x15
    ret
9:  mov x0, #0
    ret

// Publish a page after initializing all its turns. The first claim
// acquires its address, then releases the producer counter. Later
// scans acquire that counter before following a directory entry.
FUNC rt_ring_page
    stlr x1, [x0]
    ret

// A negative result requests a page (~absolute page number).
// No position was claimed. Retry with the original wait mode.
// rt_ring_put(ring, value, wait) -> 0 it is in, 2 no room, 10 no room yet, but look again soon, 3 closed; + 1 one who waits for a value has to be
// woken, + 4 one who waits for room. wait: 0 the caller comes back at once, 1 it will wait if there is no room, 2 it has waited and tries again
// 3 is a bounded first poll for a blocking send. It never registers a waiter.
FUNC rt_ring_put
    ldp x6, x7, [x0, #RING_MASK]
    cmp x7, #1
    b.eq Lone_put
    cmp x2, #3
    csel x2, xzr, x2, eq
    add x5, x0, #RING_CELLS
    add x7, x0, #RING_ROOM
    mov w8, #0
    MYSELF
    cmp x2, #1
    b.eq 9f
1:  ldp x9, x10, [x7]
    ldar x3, [x0]
    mov x13, x3
    cmp x3, x9
    b.hs 4f                             // also when one of the bits is set
    cmp x10, x12
    b.ne 3f
2:  // x3 = the word, x13 = its number, whose place is free
    mov x9, x3
    add x11, x13, #1
    BETWEEN
    casl x9, x11, [x0]
    cmp x9, x3
    b.ne 1b
    BETWEEN
    PLACE x13
    add x9, x4, x9, lsl #3
    str x1, [x9, #8]
    stlr x11, [x4]
    cbnz x2, 10f
    ubfx x0, x3, #RING_WANT_BIT, #1
    ret
3:  dmb ishld                           // another thread has seen that they are out: what was done before is seen after this
    b 2b
4:  tbnz x3, #RING_SHUT_BIT, 12f
    and x13, x3, #NUMBER
    cmp x13, x9
    b.lo 3b
    // Which places are free from here on?
    ldr x7, [x0, #RING_MOST]
    mov x14, #0
5:  add x15, x13, x14
    PLACE x15, Lput_page
    ldr x16, [x4]
    cmp x16, x15
    b.ne 52f
    cmp x7, x6
    b.gt 51f                            // the turns alone say when it is full
53: subs x17, x15, x7
    b.lo 51f
    PLACE x17, 51f                      // a retired page is already free
    ldr x10, [x4]
    add x17, x17, x6
    cmp x10, x17                        // the value of number x15 - capacity is out: the turn is one more than this
    b.le 54f
51: add x14, x14, #1
    cmp x14, #SCAN
    ccmp x14, x6, #0, lo
    b.ls 5b
    b 6f
52: // The turn of x15 may have been released as part of a group.
    cmp x7, x6
    b.hi 6f
    cmp x7, #(2*GROUP_LEN)
    b.lo 6f
    GROUP_FREE x15, 6f, 0
    b 53b
54: // The turn a capacity behind it may also be a group release.
    cmp x7, #(2*GROUP_LEN)
    b.lo 6f
    add x17, x17, #1
    GROUP_FREE x17, 6f, 0
    b 51b
Lput_page:
    cbnz x14, 6f                        // keep the prefix that is ready
    ldr x9, [x0, #RING_GOES]
    and x9, x9, #NUMBER
    sub x10, x13, x7
    cmp x9, x10
    mov x16, #-1
    b.le 6f                             // still full
    cmp x2, #1
    b.ne 55f
    GOES_ON RING_GIVERS                 // the retry will register again
55: lsr x0, x13, #PAGE_SHIFT
    mvn x0, x0
    ret
6:  add x7, x0, #RING_ROOM
    cbz x14, 7f
    dmb ishld
    add x15, x13, x14
    stp x15, x12, [x7]
    b 2b
7:  GROUP_REST 0
    cmp x16, x13
    b.gt 1b                             // somebody was faster, so somebody goes on
    cbnz x2, 8f
    mov x0, #2
    ret
8:  // We wait
    BETWEEN
    add x10, x0, #RING_GOES
    mov x9, #(1 << RING_WANT_BIT)
    ldsetal x9, x9, [x10]
    and x9, x9, #NUMBER
    ldr x10, [x0, #RING_MOST]
    sub x10, x13, x10
    cmp x9, x10
    mov x9, #2
    csel x9, x9, xzr, le                // whoever takes that value has not claimed it, so he will see the bit
    cbnz x9, 81f
    mov x9, #10
    add w8, w8, #1
    cmp w8, #2
    b.lo 1b
81: mov x0, x9
    ret
9:  add x10, x0, #RING_GIVERS
    ldaddal x2, x9, [x10]
    b 1b
10: // We have waited: what about the others?
    ubfx x8, x3, #RING_WANT_BIT, #1
    GOES_ON RING_GIVERS
    cmp x9, #1
    b.ls 11f
    BETWEEN
    add x10, x0, #RING_GOES
    mov x9, #(1 << RING_WANT_BIT)
    ldsetal x9, x9, [x10]
    and x9, x9, #NUMBER
    ldar x10, [x0]
    and x10, x10, #NUMBER
    ldr x12, [x0, #RING_MOST]
    sub x10, x10, x12
    cmp x10, x9
    b.ge 11f
    orr x8, x8, #4
11: mov x0, x8
    ret
12: cbz x2, 13f
    GOES_ON RING_GIVERS                 // the end wakes the others
13: mov x0, #3
    ret

// On a reserved one-way slot, RING_ROOM holds 1 plus the close bit.
// A single sender owns close. The receiver alone can clear the
// publication word. The sender writes the payload before publishing,
// and the receiver reads it before returning the slot. Keep close
// separate so that draining a slot cannot overwrite a concurrent close.
// A side registers before checking for progress, then unregisters on
// success. The release store followed by an acquire load on both
// sides prevents a missed wake. There is at most one waiter per side.
.macro SOLO_WAIT word
    cmp x2, #1
    b.ne 1f
    add x9, x0, #\word
    stlr x2, [x9]
    BETWEEN
1:
.endm

.macro SOLO_DONE own, other
    cbz x2, 1f
    add x9, x0, #\own
    stlr xzr, [x9]
1:  add x9, x0, #\other
    ldar x0, [x9]
    ret
.endm

LOCAL Lsolo_put
    tbnz x3, #RING_SHUT_BIT, 8f
    SOLO_WAIT RING_GIVERS
    ldar x4, [x0]
    cbnz x4, Lone_full
LOCAL Lsolo_write
    str x1, [x0, #8]
    mov x4, #1
    BETWEEN
    stlr x4, [x0]
    BETWEEN
    SOLO_DONE RING_GIVERS, RING_TAKERS
8:  cmp x2, #2
    b.ne Lone_shut
    GOES_ON RING_GIVERS
    b Lone_shut

LOCAL Lsolo_take
    // Only the first blocking take polls. Prefetch the publication
    // word for writing while waiting to return an empty slot.
    cmp x2, #3
    b.ne 2f
    mov x2, #0
    mov w9, #8
1:  ldar x4, [x0]
    cbnz x4, 4f
    prfm pstl1keep, [x0]
    isb
    isb
    subs w9, w9, #1
    b.ne 1b
    b 3f
2:  SOLO_WAIT RING_TAKERS
    ldar x4, [x0]
    cbnz x4, 4f
3:  add x9, x0, #RING_ROOM
    ldar x3, [x9]
    tbz x3, #RING_SHUT_BIT, Lone_busy
    // Close follows the last send. Check again after acquiring it.
    ldar x4, [x0]
    cbnz x4, 4f
    cbz x2, Lone_end
    GOES_ON RING_TAKERS
    b Lone_end
4:  ldr x5, [x0, #8]
    BETWEEN
    stlr xzr, [x0]
    str x5, [x1]
    BETWEEN
    SOLO_DONE RING_TAKERS, RING_GIVERS

// One exclusive attempt on the common path. Only a successful
// store transfers a value. Contention falls back to the CAS pair.
LOCAL Lone_put
    // A single producer can use the acquired empty slot directly.
    // Shared writers must still claim it below.
    cmp x2, #3
    b.ne 0f
    mov x2, #0
    mov w9, #64
1:  ldar x4, [x0]
    cbz x4, 2f
    tbnz x4, #RING_SHUT_BIT, Lone_shut
    prfm pstl1keep, [x0]
    isb
    isb
    subs w9, w9, #1
    b.ne 1b
    b 0f
2:  ldr x3, [x0, #RING_ROOM]
    tbz x3, #0, 1f
    tbnz x3, #RING_SHUT_BIT, Lone_shut
    b Lsolo_write
0:  ldr x3, [x0, #RING_ROOM]
    tbnz x3, #0, Lsolo_put
1:
    cbnz x2, 7f
    ldaxp x4, x5, [x0]
    tbnz x4, #RING_SHUT_BIT, 8f
    tbnz x4, #0, 8f
    orr x6, x4, #1
    BETWEEN
    stlxp w9, x6, x1, [x0]
    cbz w9, 9f
    b 3f
8:  clrex
    b 4f
7:  ONE_WAIT RING_GIVERS
3:  ldr x4, [x0]
4:  tbnz x4, #RING_SHUT_BIT, 6f
    tbnz x4, #0, Lone_full
    mov x3, x4
    mov x5, #0
    orr x6, x4, #1
    mov x7, x1
    BETWEEN
    caspal x4, x5, x6, x7, [x0]
    cmp x4, x3                          // empty implies a zero value word
    b.ne 4b
9:  BETWEEN
    ONE_DONE RING_GIVERS, RING_TAKERS
6:  cbz x2, Lone_shut
    GOES_ON RING_GIVERS
Lone_shut:
    mov x0, #3
    ret
Lone_full:
    mov x0, #2
    ret

// rt_ring_take(ring, to, wait) -> 0 the value is at `to`, 2 there is none, 10 there is none yet, but look again soon, 3 there is none and none will
// come; + 1 one who waits for room has to be woken, + 4 one who waits for a value.
// wait as above. 3 is like 0 but allows a bounded spin on a single slot for the first blocking receive.
FUNC rt_ring_take
    ldp x6, x7, [x0, #RING_MASK]
    cmp x7, #1
    b.eq Lone_take
    cmp x2, #3
    csel x2, xzr, x2, eq
    add x5, x0, #RING_CELLS
    add x7, x0, #RING_THERE
    add x17, x0, #RING_GOES
    mov w8, #0
    MYSELF
    cmp x2, #1
    b.eq 9f
1:  ldp x14, x10, [x7]
    and x9, x14, #NUMBER
    ldar x3, [x17]
    mov x13, x3
    cmp x3, x9
    b.hs 4f                             // also when the bit is set
    cmp x10, x12
    b.ne 3f
2:  // x3 = the word, x13 = its number, whose value is there
    mov x9, x3
    add x11, x13, #1
    BETWEEN
    casl x9, x11, [x17]
    cmp x9, x3
    b.ne 1b
    BETWEEN
    PLACE x13
    add x9, x4, x9, lsl #3
    tbnz x14, #RING_PACK_BIT, 63f
    ldr x15, [x9, #8]
64: add x9, x11, x6                     // the number of the next time around
    stlr x9, [x4]
    str x15, [x1]
    cbnz x2, 10f
    ubfx x0, x3, #RING_WANT_BIT, #1
    ret
63: // A narrow word is at the ordinary address plus four
    // bytes per value remaining, including this one. This can only
    // touch its own place or a later one. Reusing that place first
    // requires claiming this position on the next lap, which needs
    // the release after the load. x14 belongs to the validated
    // interval even if the last turn has since been superseded.
    sub x14, x14, x13                    // scaling by 4 shifts the width flag out
    add x9, x9, #8
    ldr w15, [x9, x14, lsl #2]
    b 64b
3:  dmb ishld                           // another thread has seen the value: it and all that was done before it was sent are seen after this
    b 2b
4:  and x13, x3, #NUMBER
    cmp x13, x9
    b.lo 3b
    // Which values are there from here on?
    mov x14, #0
5:  add x15, x13, x14
    PLACE x15, Ltake_page
    ldr x16, [x4]
    sub x16, x16, #1
    cmp x16, x15
    b.ne 6f
    add x14, x14, #1
    cmp x14, #SCAN
    ccmp x14, x6, #0, lo
    b.ls 5b
    b 6f
Ltake_page:
    mov x16, #-1
6:  cbz x14, 7f
    dmb ishld
    add x15, x13, x14
    stp x15, x12, [x7]
    mov x14, x15
    b 2b
7:  GROUP_REST 1
    cmp x16, x13
    b.gt 1b                             // somebody was faster, so somebody goes on
    // A value whose number was given out before the end is still on its way
    ldar x9, [x0]
    tbz x9, #RING_SHUT_BIT, 71f
    and x9, x9, #NUMBER
    cmp x9, x13
    b.eq 12f
71: cbnz x2, 8f
    mov x0, #2
    ret
8:  // We wait
    BETWEEN
    mov x9, #(1 << RING_WANT_BIT)
    ldsetal x9, x9, [x0]
    and x10, x9, #NUMBER
    cmp x10, x13
    b.gt 82f
    tbnz x9, #RING_SHUT_BIT, 12f
    mov x0, #2                          // whoever gives that value has not claimed it, so he will see the bit
    ret
82: add w8, w8, #1
    cmp w8, #2
    b.lo 1b
    mov x0, #10
    ret
9:  add x10, x0, #RING_TAKERS
    ldaddal x2, x9, [x10]
    b 1b
10: // We have waited: what about the others?
    ubfx x8, x3, #RING_WANT_BIT, #1
    GOES_ON RING_TAKERS
    cmp x9, #1
    b.ls 11f
    BETWEEN
    mov x9, #(1 << RING_WANT_BIT)
    ldsetal x9, x9, [x0]
    tbnz x9, #RING_SHUT_BIT, 101f
    and x9, x9, #NUMBER
    ldar x10, [x17]
    and x10, x10, #NUMBER
    cmp x9, x10
    b.le 11f
101:
    orr x8, x8, #4
11: mov x0, x8
    ret
12: cbz x2, 13f
    GOES_ON RING_TAKERS                 // the end wakes the others
13: mov x0, #3
    ret

LOCAL Lone_take
    ldr x3, [x0, #RING_ROOM]
    tbnz x3, #0, Lsolo_take
    // A blocking receiver can wait a few cycles for an immediate reply
    // before entering the full wait protocol. try_recv never spins here.
    cmp x2, #3
    b.ne 8f
    mov x2, #0
    mov w9, #64
7:  ldr x4, [x0]
    tbnz x4, #0, 9f
    tbnz x4, #RING_SHUT_BIT, Lone_end
    isb
    isb
    subs w9, w9, #1
    b.ne 7b
    b Lone_busy
5:  clrex
    b 6f
9:  ldaxp x4, x5, [x0]
    tbz x4, #0, 5b
    bic x6, x4, #1
    BETWEEN
    stlxp w9, x6, xzr, [x0]
    cbnz w9, 3f
    b 9f
8:  cbz x2, 3f
    ONE_WAIT RING_TAKERS
3:  ldp x4, x5, [x0]
4:  tbz x4, #0, 6f
    mov x3, x4
    mov x8, x5
    bic x6, x4, #1
    mov x7, #0
    BETWEEN
    caspal x4, x5, x6, x7, [x0]
    cmp x4, x3
    ccmp x5, x8, #0, eq
    b.ne 4b
9:  str x5, [x1]
    BETWEEN
    ONE_DONE RING_TAKERS, RING_GIVERS
6:  tbz x4, #RING_SHUT_BIT, Lone_busy
    cbz x2, Lone_end
    GOES_ON RING_TAKERS
Lone_end:
    mov x0, #3
    ret
Lone_busy:
    mov x0, #2
    ret

// rt_ring_write_span(ring, out, min, max), rt_ring_read_span(ring, out, min, max)
// On success return the address of the first word and save the turn and count
// for the caller. The compiler emits only infallible arithmetic and
// contiguous word accesses before publishing at the preceding turn.
// A caller that accepts 32-bit groups uses bit 62 in the minimum.
// On a read, bit 62 of the count identifies a narrow group. On a
// write, set that bit on the release turn of such a group. Its n
// words start 4*n bytes from the returned base, still ending at
// the same boundary. The release turn always precedes the base.
// Return 0 to use the original single operation instead.
// When capacity falls short of a full ring the writer must also
// verify that the previous logical window was consumed. The CAS
// rejects another claim, a waiter mark and (for sends) a close. A
// waiter arriving later sees the claim and uses the usual short wait.
//
// The last turn, with the top bit set, publishes the entire aligned group.
// A scalar can still claim any one of the places in order. Other turns
// only go forward. Skipped ones are older than the turn needed, and
// the last turn cannot be replaced until this side claims past it.
.macro RING_GROUP take
    // The compiler must not step beyond a block if code from
    // different versions shares the ring. Sides are only a hint.
    // Keep a lone producer or a lone consumer on the ordinary path.
    add x9, x0, #RING_SIDES
    ldp x8, x10, [x9]
    cbz x10, 9f
    tbnz x8, #\take, 81f
    mov x10, #(1 << \take)
    ldset x10, x8, [x9]
81:
.if \take
    tbz x8, #0, 9f
.else
    tbz x8, #1, 9f
.endif
    ldp x6, x7, [x0, #RING_MASK]
    add x8, x6, #1
    cmp x7, x8
    b.hi 9f
    // A caller which can handle narrow values requests them with
    // an otherwise impossible minimum. Earlier runtimes return zero.
    mov x17, x2
    mov x9, #(1 << RING_PACK_BIT)
    cmp x2, x9
    csel x2, xzr, x2, eq
    mov x13, x3
    mov x14, x8
    cmp x7, #(2*GROUP_LEN)
    b.hs 87f
    cmp x7, x8
    b.ne 9f
    cmp x7, #2
    b.lo 9f
    mov x15, #256                       // bounded wait for the other end
    b 80f
87: cmp x2, #GROUP_LEN
    b.hi 9f
    cmp x3, #GROUP_LEN
    b.lt 9f
    ldr x10, [x0, #RING_BLOCK]
    and x10, x10, #255
    cmp x10, #(GROUP_LEN-1)
    b.ne 9f
    mov x14, #GROUP_LEN
#ifdef __ELF__
    mov x15, #512
#else
    // Space out failed polls below and shorten the retry count.
    // Every retry still acquires the publication turn.
    mov x15, #128
#endif
80:
.if \take
    add x2, x0, #RING_GOES
.else
    mov x2, x0
.endif
82: ldar x3, [x2]
    add x10, x3, x14
    lsr x10, x10, #RING_WANT_BIT
    cbnz x10, 9f
    cmp x6, #(2*GROUP_LEN-1)
    b.lo 85f
    tst x3, #(GROUP_LEN-1)
    b.ne 9f
.if !\take
    cmp x7, x6
    b.hi 84f
    // Each new place also needs the value one capacity behind
    // it to be out. That interval can span two previous groups.
    // Add a lap so that negative positions need no signed math.
    sub x8, x8, x7
    add x8, x3, x8
    add x5, x0, #RING_CELLS
    cmp x8, x6
    b.ls 83f
    tst x8, #(GROUP_LEN-1)
    b.eq 83f                            // identical first and last group
    GROUP_FREE x8, 86f, 1
83: add x8, x8, #(GROUP_LEN-1)
    cmp x8, x6
    b.ls 84f
    GROUP_FREE x8, 86f, 1
    dmb ishld
    b 84f
86: // Share the bounded wait with the physical check.
    sub x15, x15, #1
    cbz x15, 9f
    add x8, x6, #1
    b 82b
84:
.endif
    and x8, x3, x6
    add x4, x0, #RING_CELLS
    ldr x9, [x0, #RING_BLOCK]
    tbz x9, #RING_PAGED_BIT, 81f
    lsr x9, x8, #PAGE_SHIFT
    add x4, x4, x9, lsl #3
.if \take
    ldar x4, [x4]
    cbz x4, 9f
.else
    mov x10, x4
    ldar x4, [x4]
    cbz x4, Lmove_page
.endif
    and x8, x8, #PAGE_MASK
81: add x4, x4, x8, lsl #4
    b 88f
85: // Short rings start a block at zero and possibly after the first block.
    udiv x8, x3, x14
    msub x8, x8, x14, x3
    add x4, x0, #RING_CELLS
    ldr x10, [x0, #RING_BLOCK]
    add x10, x10, #1
    cmp x10, x14
    b.hi 9f
    b.eq 92f
    cbz x8, 89f
    cmp x8, x10
    b.ne 9f
    sub x10, x14, x8
    add x4, x4, x8, lsl #4
    b 93f
92: cbnz x8, 9f
93: ldr x8, [x0, #RING_PAD]
    add x4, x4, x8, lsl #3
89: mov x9, #(1 << RING_PACK_BIT)
    cmp x17, x9
    csel x9, xzr, x17, eq
    cmp x9, x10
    b.hi 9f
    cmp x13, x10
    b.lt 9f
    mov x14, x10
88:
.if \take
    mov x13, xzr
.endif
    add x7, x3, x14
    add x5, x3, #\take
    add x14, x4, x14, lsl #3
    sub x11, x7, #(1-\take)
    orr x12, x11, #(1 << 63)
    sub x16, x14, #8
    // Short blocks stay on the same lines across laps. Prepare
    // stores early, but wait for publication before fetching data
    // on the reader. A prefetch never establishes ownership.
.if !\take
    cmp x6, #31
    b.lo 91f
    cmp x6, #(2*GROUP_LEN-1)
    b.hs 91f
    mov x9, x14
    sub x10, x7, x3
    tbz x17, #RING_PACK_BIT, 92f
    add x9, x14, x10, lsl #2
92:
    add x10, x14, x10, lsl #3
    sub x10, x10, #8
90:
    prfm pstl1keep, [x9]
    add x9, x9, #128
    cmp x9, x10
    b.ls 90b
91:
.endif
5:  ldar x10, [x16]
    cmp x10, x12
    b.eq 8f
.if \take
    tbz x10, #RING_PACK_BIT, 94f
    eor x9, x10, #(1 << RING_PACK_BIT)
    cmp x9, x12
    b.ne 4f
    tbz x17, #RING_PACK_BIT, 9f
    mov x13, #(1 << RING_PACK_BIT)
    b 8f
94:
.endif
    cmp x10, x11
    b.ne 4f
    // A single release at the end proves nothing about earlier
    // individual claims. A paused thread may still own any of them.
    sub x17, x14, x4
    tst x17, #31
    b.eq 6f
7:  ldr x8, [x4], #8
    cmp x8, x5
    b.ne 9f
    add x5, x5, #1
    cmp x4, x16
    b.lo 7b
    b 2f
6:  mov x12, x4
    mov x13, x5
1:  ldp x8, x9, [x12]
    ldp x10, x11, [x12, #16]
    cmp x8, x13
    add x8, x13, #1
    ccmp x9, x8, #0, eq
    add x9, x13, #2
    ccmp x10, x9, #0, eq
    add x10, x13, #3
    ccmp x11, x10, #0, eq
    b.ne 9f
    add x12, x12, #32
    add x13, x13, #4
    cmp x12, x14
    b.ne 1b
2:  dmb ishld
8:
.if \take
    cmp x6, #(2*GROUP_LEN-1)
    b.lo 93f
    // The acquired turn now tells us which half holds the first
    // word. Bring in the first four lines while claiming the group.
    // This is only a hint: a failed CAS must still fall back.
    add x9, x14, #(GROUP_LEN*4)
    tst x13, #(1 << RING_PACK_BIT)
    csel x9, x9, x14, ne
    prfm pldl1keep, [x9]
    prfm pldl1keep, [x9, #128]
    prfm pldl1keep, [x9, #256]
    prfm pldl1keep, [x9, #384]
    b 96f
93:
.else
    cmp x6, #31
    b.hs 96f
.endif
    mov x9, x14
    sub x10, x7, x3
    tbz x13, #RING_PACK_BIT, 92f
    add x9, x14, x10, lsl #2
92:
    add x10, x14, x10, lsl #3
    sub x10, x10, #8
95:
.if \take
    prfm pldl1keep, [x9]
.else
    prfm pstl1keep, [x9]
.endif
    add x9, x9, #128
    cmp x9, x10
    b.ls 95b
96: BETWEEN
    mov x8, x3
    casl x8, x7, [x2]
    cmp x8, x3
    b.ne 9f
    BETWEEN
.if \take
    add x5, x7, x6
.else
    mov x5, x7
.endif
    orr x5, x5, #(1 << 63)
.if !\take
    cmp x6, #(2*GROUP_LEN-1)
    b.lo 3f
    // Bring in the next group without touching its contents.
    add x16, x3, #GROUP_LEN
    and x16, x16, x6
    add x17, x0, #RING_CELLS
    ldr x9, [x0, #RING_BLOCK]
    tbz x9, #RING_PAGED_BIT, 83f
    lsr x9, x16, #PAGE_SHIFT
    add x17, x17, x9, lsl #3
    ldar x17, [x17]
    cbz x17, 3f
    and x16, x16, #PAGE_MASK
83: add x16, x17, x16, lsl #4
    prfm pstl1keep, [x16, #1024]
    prfm pstl1keep, [x16, #1152]
    prfm pstl1keep, [x16, #1280]
    prfm pstl1keep, [x16, #1408]
    prfm pstl1keep, [x16, #1536]
    prfm pstl1keep, [x16, #1664]
    prfm pstl1keep, [x16, #1792]
    prfm pstl1keep, [x16, #1920]
.endif
3:  sub x10, x7, x3
.if \take
    and x13, x13, #(1 << RING_PACK_BIT)
    orr x10, x10, x13
.endif
    stp x5, x10, [x1]                   // released after the last word
    mov x0, x14
    ret
4:  cmp x6, #(2*GROUP_LEN-1)
#ifdef __ELF__
    b.hs 41f
#else
    b.hs 43f
#endif
    cmp x6, #31
    b.lo 42f
.if \take
    prfm pldl1keep, [x16]
.else
    prfm pstl1keep, [x16]
.endif
42: isb
43: isb
41: sub x15, x15, #1
    cbnz x15, 5b
9:  mov x0, #0
    ret
.endm

// Old callers transfer the payload with a 16-byte stride. Let
// them retry with a single operation regardless of the ring layout.
FUNC rt_ring_write128
    mov x0, #0
    ret

FUNC rt_ring_read128
    mov x0, #0
    ret

FUNC rt_ring_write_span
Lwrite_block:
    RING_GROUP 0

// A group may install a recycled page without falling back to
// individual transfers. Never wait for another writer or allocate
// here. Recheck both the position and the entry after taking the lock.
Lmove_page:
    tst x3, #PAGE_MASK
    b.ne 9f
    add x8, x0, #RING_HELP
    mov x9, #1
    mov x11, #2
    casal x9, x11, [x8]
    cmp x9, #1
    b.ne 9f
    ldar x9, [x0]
    cmp x9, x3
    b.ne 8f
    ldr x9, [x10]
    cbnz x9, 8f
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x0, x1, [sp, #16]
    stp x8, x10, [sp, #32]
    mov x1, x3
    bl _rt_ring_reuse
    ldp x8, x10, [sp, #32]
    mov x9, x0
    ldp x0, x1, [sp, #16]
    ldp x29, x30, [sp], #48
    cbz x9, 8f
    stlr x9, [x10]
    mov x9, #1
    stlr x9, [x8]
    mov x2, #GROUP_LEN
    mov x3, #GROUP_LEN
    b Lwrite_block
8:  mov x9, #1
    stlr x9, [x8]
9:  mov x0, #0
    ret

FUNC rt_ring_read_span
    RING_GROUP 1

// rt_ring_leave(ring, room): a task that waited for a value (room = 0) or for room (1) was asked to end. The caller wakes the others of its side:
// the wake that it may have got belongs to one of them
FUNC rt_ring_leave
    cbnz x1, 1f
    GOES_ON RING_TAKERS
    ret
1:  GOES_ON RING_GIVERS
    ret

// rt_ring_look(ring, room) -> 1: look again, 0: sleep. Look for a value (room = 0) or a free slot (room = 1).
// Darwin one-way slots also yield after the direct poll. In a large ring look until half of the ring has changed, up to LOOK_TOGETHER_NS when there is
// something: values are then taken in a row, and the two sides do not fight for a line of memory with each of them. The core works meanwhile, on
// macOS wfe costs as many cycles as anything else
FUNC rt_ring_look
    ldp x6, x7, [x0, #RING_MASK]
    cmp x7, #1
    b.eq Lone_look
    add x5, x0, #RING_CELLS
    cmp x1, #0
    add x2, x0, #RING_GOES
    csel x3, x2, x0, eq
    ldr x3, [x3]                        // our counter
    tbnz x3, #RING_SHUT_BIT, 7f
    and x3, x3, #NUMBER
    cset x4, eq
    add x4, x4, x3                      // the turn that lets us go on
    cbz x1, 1f
    cmp x7, x6
    b.gt 1f
    // Room comes when the other counter goes on
    ldar x9, [x2]
    and x9, x9, #NUMBER
    sub x9, x3, x9
    cmp x9, x7
    b.lt 1f
    sub x4, x3, x7
    add x4, x4, #1
    mov x3, x2
    mov x10, x2
    mov x11, x4
    b 2f
1:  ldr x13, [x0, #RING_BLOCK]
    tbz x13, #RING_PAGED_BIT, 11f
    mov x0, #0
    ret
11: cbz x13, 12f
    cmp x6, #(2*GROUP_LEN-1)
    b.hs 12f
    add x9, x6, #1
    udiv x10, x3, x9
    msub x9, x10, x9, x3
    ldr x12, [x0, #RING_SIDES]
    cmp x9, x13
    csel x15, x13, x6, ls
    cmp x12, #3
    csel x12, x15, x9, eq
    sub x15, x12, x9
    add x4, x4, x15
    cmp x6, x13
    b.eq 14f
    cmp x12, x13
    b.ls 13f
    add x12, x12, x13
    add x12, x12, #1
14: ldr x15, [x0, #RING_PAD]
    add x12, x12, x15
13: add x3, x5, x12, lsl #3
    mov x10, x3
    mov x11, x4
    b 2f
12: and x9, x3, x6
    and x12, x9, x13
    add x9, x5, x9, lsl #4
    sub x9, x9, x12, lsl #3
    mov x10, x9
    mov x11, x4
    cmp x6, #63
    b.lo 3f
    add x12, x3, x7, lsr #1
    and x10, x12, x6
    and x12, x10, x13
    add x10, x5, x10, lsl #4            // half a ring further on
    sub x10, x10, x12, lsl #3
    add x11, x4, x7, lsr #1
3:  mov x3, x9
    // A whole group releases only its last turn. Watch the line
    // containing that turn, with the same bounded wait as before.
    ldr x12, [x0, #RING_SIDES]
    cmp x12, #3
    b.ne 2f
    cbz x13, 2f
    sub x9, x10, x5
    orr x12, x9, #((GROUP_LEN-1)*8)
    add x10, x5, x12
    sub x12, x12, x9
    add x11, x11, x12, lsr #3
    sub x9, x3, x5
    orr x12, x9, #((GROUP_LEN-1)*8)
    add x3, x5, x12
    sub x12, x12, x9
    add x4, x4, x12, lsr #3
2:  // x3 = near, x4 = its number when we can go on, x10, x11 = the same for the far one
    mrs x12, CNTFRQ_EL0
    movz x13, #0x4240
    movk x13, #0xF, lsl #16             // 1,000,000
    // A shorter look on small rings. A sender may have to
    // run a full job before the first value arrives.
    mov x14, #(LOOK_NS / 1000)
#ifndef __ELF__
    // When both sides use groups a single wake can enable many
    // transfers. Avoid parking between bursts on a large ring.
    cmp x6, #(2*GROUP_LEN-1)
    b.lo 81f
    ldr x15, [x0, #RING_SIDES]
    cmp x15, #3
    mov x15, #(LOOK_GROUP_NS / 1000)
    csel x14, x15, x14, eq
81:
#endif
    cmp x6, #63
    mov x15, #15
    csel x14, x15, x14, lo
    mul x14, x14, x12
    udiv x14, x14, x13
    mov x15, #(LOOK_TOGETHER_NS / 1000)
    mul x15, x15, x12
    udiv x15, x15, x13
    mrs x16, CNTVCT_EL0
    add x14, x14, x16
    add x15, x15, x16
4:  ldaxr x9, [x10]
    and x9, x9, #NUMBER
    cmp x9, x11
    b.ge 6f
    ldar x9, [x3]
    and x9, x9, #NUMBER
    cmp x9, x4
    cset w17, ge
    ldr x9, [x0]
    tbnz x9, #RING_SHUT_BIT, 6f
    mrs x16, CNTVCT_EL0
    cmp x16, x15
    ccmp w17, #0, #4, ge
    b.ne 6f
    cmp x16, x14
    b.ge 5f
    WATCH
    b 4b
5:  clrex
    mov x0, #0
    ret
6:  clrex
7:  mov x0, #1
    ret

LOCAL Lone_look
    mrs x3, CNTFRQ_EL0
    mov x4, #625
    udiv x3, x3, x4
    lsr x6, x3, #9                      // 3125 ns before the ordinary wait
#ifndef __ELF__
    // On a reserved one-way slot the only possible peer is often
    // running on another core. Allow 100 us for a direct handoff.
    ldr x5, [x0, #RING_ROOM]
    tst x5, #1
    lsr x3, x3, #4
    csel x6, x3, x6, ne
#endif
    mrs x4, CNTVCT_EL0
    add x3, x6, x4
1:  ldaxr x4, [x0]
    tbnz x4, #RING_SHUT_BIT, 2f
    ldr x5, [x0, #RING_ROOM]             // separate close on a one-way slot
    tbnz x5, #RING_SHUT_BIT, 2f
    eor x4, x4, x1
    tbnz x4, #0, 2f
    mrs x4, CNTVCT_EL0
    cmp x4, x3
    b.hs 3f
    WATCH
    b 1b
2:  clrex
    mov x0, #1
    ret
3:  clrex
#ifndef __ELF__
    // If the only peer was preempted, give it a chance to return
    // before both ends start parking on every exchange. Bound the
    // retries so a lone worker still reaches the ordinary wait.
    // The longer direct poll needs fewer trips through the scheduler.
    tbz x5, #0, 5f
    PROBE
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    str x21, [sp, #32]
    mov x19, x0
    mov x20, x1
    mov x21, #32
6:  bl _sched_yield
    ldar x4, [x19]
    ldr x5, [x19, #RING_ROOM]
    tbnz x5, #RING_SHUT_BIT, 7f
    eor x4, x4, x20
    tbnz x4, #0, 7f
    subs x21, x21, #1
    b.ne 6b
7:  cmp x21, #0
    cset x0, ne
    ldr x21, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
5:
#endif
    mov x0, #0
    ret

// rt_ring_close(ring): nothing more is put in
FUNC rt_ring_close
    ldr x10, [x0, #RING_MOST]
    cmp x10, #1
    b.ne 1f
    ldr x10, [x0, #RING_ROOM]
    tbz x10, #0, 1f
    add x9, x0, #RING_ROOM
    orr x10, x10, #(1 << RING_SHUT_BIT)
    stlr x10, [x9]
    ret
1:  mov x9, #(1 << RING_SHUT_BIT)
    ldsetal x9, x9, [x0]
    ret

// rt_ring_len(ring) -> values in it at some moment between the call and the return
FUNC rt_ring_len
    ldr x7, [x0, #RING_MOST]
    cmp x7, #1
    b.eq Lone_len
    add x10, x0, #RING_GOES
    mov w12, #64
1:  ldar x11, [x10]
    ldar x9, [x0]
    ldar x13, [x10]
    cmp x11, x13                        // when nothing has gone meanwhile, both numbers held at once
    b.eq 2f
    subs w12, w12, #1
    b.ne 1b
2:  and x9, x9, #NUMBER
    and x11, x11, #NUMBER
    sub x9, x9, x11
    ldr x12, [x0, #RING_MOST]
    cmp x9, x12
    csel x0, x9, x12, lt
    ret

LOCAL Lone_len
    ldar x9, [x0]
    and x0, x9, #1
    ret
