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
#define RING_THERE 144                  // the values of all numbers below are there, and at 152 the thread that has seen it
#define RING_MASK 256                   // places - 1
#define RING_MOST 264                   // the capacity, at most as large as the number of places
#define RING_TAKERS 272                 // how many wait for a value
#define RING_GIVERS 280                 // how many wait for room
#define RING_SIDES 288                  // sides that tried a group: 1 = send, 2 = receive
#define RING_CELLS 384                  // a turn and a value for each place
#define RING_WANT_BIT 61
#define RING_SHUT_BIT 62
#define NUMBER 0x1FFFFFFFFFFFFFFF       // of a counter without its bits

#define GROUP_LEN 128
#define SCAN 64
#define LOOK_NS 50000                   // rt_ring_look gives up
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

// x4 = the place of number \n
.macro PLACE n
    and x4, \n, x6
    add x4, x5, x4, lsl #4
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
    cmp x6, #(GROUP_LEN-1)
    b.lo 72f
    orr x14, x13, #(GROUP_LEN-1)
    PLACE x14
    ldr x10, [x4]
    add x15, x14, #1
.if \take
    orr x14, x15, #(1 << 63)
.else
    orr x14, x14, #(1 << 63)
.endif
    cmp x10, x14
    b.ne 71f
    dmb ishld
    stp x15, x12, [x7]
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

// rt_ring_put(ring, value, wait) -> 0 it is in, 2 no room, 10 no room yet, but look again soon, 3 closed; + 1 one who waits for a value has to be
// woken, + 4 one who waits for room. wait: 0 the caller comes back at once, 1 it will wait if there is no room, 2 it has waited and tries again
FUNC rt_ring_put
    ldp x6, x7, [x0, #RING_MASK]
    cmp x7, #1
    b.eq Lone_put
    add x5, x0, #RING_CELLS
    add x7, x0, #RING_ROOM
    mov w8, #0
    MYSELF
    cmp x2, #1
    b.eq 9f
1:  ldp x9, x10, [x7]
    ldr x3, [x0]
    mov x13, x3
    cmp x3, x9
    b.hs 4f                             // also when one of the bits is set
    cmp x10, x12
    b.ne 3f
2:  // x3 = the word, x13 = its number, whose place is free
    mov x9, x3
    add x11, x13, #1
    BETWEEN
    cas x9, x11, [x0]
    cmp x9, x3
    b.ne 1b
    BETWEEN
    PLACE x13
    str x1, [x4, #8]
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
    PLACE x15
    ldr x16, [x4]
    cmp x16, x15
    b.ne 6f
    cmp x7, x6
    b.gt 51f                            // the turns alone say when it is full
    sub x17, x15, x7
    PLACE x17
    ldr x10, [x4]
    add x17, x17, x6
    cmp x10, x17                        // the value of number x15 - capacity is out: the turn is one more than this
    b.le 6f
51: add x14, x14, #1
    cmp x14, #SCAN
    ccmp x14, x6, #0, lo
    b.ls 5b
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

LOCAL Lone_put
    cbz x2, 3f
    ONE_WAIT RING_GIVERS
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
    BETWEEN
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
1:  ldp x9, x10, [x7]
    ldr x3, [x17]
    mov x13, x3
    cmp x3, x9
    b.hs 4f                             // also when the bit is set
    cmp x10, x12
    b.ne 3f
2:  // x3 = the word, x13 = its number, whose value is there
    mov x9, x3
    add x11, x13, #1
    BETWEEN
    cas x9, x11, [x17]
    cmp x9, x3
    b.ne 1b
    BETWEEN
    PLACE x13
    ldr x15, [x4, #8]
    add x9, x11, x6                     // the number of the next time around
    stlr x9, [x4]
    str x15, [x1]
    cbnz x2, 10f
    ubfx x0, x3, #RING_WANT_BIT, #1
    ret
3:  dmb ishld                           // another thread has seen the value: it and all that was done before it was sent are seen after this
    b 2b
4:  and x13, x3, #NUMBER
    cmp x13, x9
    b.lo 3b
    // Which values are there from here on?
    mov x14, #0
5:  add x15, x13, x14
    PLACE x15
    ldr x16, [x4]
    sub x16, x16, #1
    cmp x16, x15
    b.ne 6f
    add x14, x14, #1
    cmp x14, #SCAN
    ccmp x14, x6, #0, lo
    b.ls 5b
6:  cbz x14, 7f
    dmb ishld
    add x15, x13, x14
    stp x15, x12, [x7]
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
    // A blocking receiver can wait a few cycles for an immediate reply
    // before entering the full wait protocol. try_recv never spins here.
    cmp x2, #3
    b.ne 8f
    mov x2, #0
    mov w9, #32
7:  ldp x4, x5, [x0]
    tbnz x4, #0, 4f
    tbnz x4, #RING_SHUT_BIT, Lone_end
    isb
    subs w9, w9, #1
    b.ne 7b
    b Lone_busy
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
    str x5, [x1]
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

// rt_ring_write128(ring, turn), rt_ring_read128(ring, turn)
// On success return the address of the first word and save the turn
// for the caller. The compiler emits only infallible arithmetic and
// accesses at stride 16 before the release store to the last turn.
// Return 0 to use the original single operation instead.
// Only a whole power-of-two ring can rely on turns alone. The CAS
// rejects another claim, a waiter mark and (for sends) a close. A
// waiter arriving later sees the claim and uses the usual short wait.
//
// The last turn, with the top bit set, publishes the entire aligned group.
// A scalar can still claim any one of the places in order. Other turns
// only go forward. Skipped ones are older than the turn needed, and
// the last turn cannot be replaced until this side claims past it.
.macro RING_GROUP take
    // The flags at RING_SIDES only guide whether to try.
    // Keep a lone producer or a lone consumer on the ordinary path.
    add x9, x0, #RING_SIDES
    ldr x8, [x9]
    tbnz x8, #\take, 81f
    mov x10, #(1 << \take)
    ldset x10, x8, [x9]
81:
.if \take
    tbz x8, #0, 9f
.else
    tbz x8, #1, 9f
.endif
    mov x15, #128                       // bounded look at the last turn
    ldp x6, x7, [x0, #RING_MASK]
    cmp x6, #(GROUP_LEN-1)
    b.lo 9f
    add x8, x6, #1
    cmp x8, x7
    b.ne 9f
.if \take
    add x2, x0, #RING_GOES
.else
    mov x2, x0
.endif
    ldr x3, [x2]
    add x7, x3, #GROUP_LEN
    lsr x8, x7, #RING_WANT_BIT
    cbnz x8, 9f
    tst x3, #(GROUP_LEN-1)
    b.ne 9f
    and x8, x3, x6
    add x4, x0, #RING_CELLS
    add x4, x4, x8, lsl #4
    add x5, x3, #\take
    add x14, x4, #(GROUP_LEN*16)
    add x11, x5, #(GROUP_LEN-1)
    orr x12, x11, #(1 << 63)
    sub x16, x14, #16
5:  ldar x10, [x16]
    cmp x10, x12
    b.eq 8f
    cmp x10, x11
    b.ne 4f
    // A single release at the end proves nothing about earlier
    // individual claims. A paused thread may still own any of them.
    mov x12, x4
    mov x13, x5
1:  ldr x8, [x12]
    ldr x9, [x12, #16]
    ldr x10, [x12, #32]
    ldr x11, [x12, #48]
    cmp x8, x13
    add x8, x13, #1
    ccmp x9, x8, #0, eq
    add x9, x13, #2
    ccmp x10, x9, #0, eq
    add x10, x13, #3
    ccmp x11, x10, #0, eq
    b.ne 9f
    add x12, x12, #64
    add x13, x13, #4
    cmp x12, x14
    b.ne 1b
    dmb ishld
8:  BETWEEN
    mov x8, x3
    cas x8, x7, [x2]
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
    // Bring in the next group without touching its contents.
    add x16, x3, #GROUP_LEN
    and x16, x16, x6
    add x17, x0, #RING_CELLS
    add x16, x17, x16, lsl #4
    prfm pstl1keep, [x16, #0]
    prfm pstl1keep, [x16, #128]
    prfm pstl1keep, [x16, #256]
    prfm pstl1keep, [x16, #384]
    prfm pstl1keep, [x16, #512]
    prfm pstl1keep, [x16, #640]
    prfm pstl1keep, [x16, #768]
    prfm pstl1keep, [x16, #896]
    prfm pstl1keep, [x16, #1024]
    prfm pstl1keep, [x16, #1152]
    prfm pstl1keep, [x16, #1280]
    prfm pstl1keep, [x16, #1408]
    prfm pstl1keep, [x16, #1536]
    prfm pstl1keep, [x16, #1664]
    prfm pstl1keep, [x16, #1792]
    prfm pstl1keep, [x16, #1920]
.endif
    str x5, [x1]                        // released by the caller after transferring every word
    add x0, x4, #8
    ret
4:  sub x15, x15, #1
    cbnz x15, 5b
9:  mov x0, #0
    ret
.endm

FUNC rt_ring_write128
    RING_GROUP 0

FUNC rt_ring_read128
    RING_GROUP 1

// rt_ring_leave(ring, room): a task that waited for a value (room = 0) or for room (1) was asked to end. The caller wakes the others of its side:
// the wake that it may have got belongs to one of them
FUNC rt_ring_leave
    cbnz x1, 1f
    GOES_ON RING_TAKERS
    ret
1:  GOES_ON RING_GIVERS
    ret

// rt_ring_look(ring, room) -> 1: look again, 0: for LOOK_NS nothing has come (room = 0) or nothing was taken out of a full ring (room = 1): sleep.
// It never takes longer. In a large ring it goes on until half of the ring has changed, but not longer than LOOK_TOGETHER_NS when there is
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
1:  and x9, x3, x6
    add x9, x5, x9, lsl #4
    mov x10, x9
    mov x11, x4
    cmp x6, #63
    b.lo 3f
    add x12, x3, x7, lsr #1
    and x10, x12, x6
    add x10, x5, x10, lsl #4            // half a ring further on
    add x11, x4, x7, lsr #1
3:  mov x3, x9
    // A whole group releases only its last turn. Watch the line
    // containing that turn, with the same bounded wait as before.
    ldr x12, [x0, #RING_SIDES]
    cmp x12, #3
    b.ne 2f
    cmp x6, #(GROUP_LEN-1)
    b.lo 2f
    cmp x7, x6
    b.ls 2f
    sub x9, x10, x5
    orr x12, x9, #((GROUP_LEN-1)*16)
    add x10, x5, x12
    sub x12, x12, x9
    add x11, x11, x12, lsr #4
    sub x9, x3, x5
    orr x12, x9, #((GROUP_LEN-1)*16)
    add x3, x5, x12
    sub x12, x12, x9
    add x4, x4, x12, lsr #4
2:  // x3 = near, x4 = its number when we can go on, x10, x11 = the same for the far one
    mrs x12, CNTFRQ_EL0
    movz x13, #0x4240
    movk x13, #0xF, lsl #16             // 1,000,000
    // A shorter look on small rings. A sender may have to
    // run a full job before the first value arrives.
    cmp x6, #63
    mov x14, #(LOOK_NS / 1000)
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
    mov x4, #(1000000000 / LOOK_NS)
    udiv x3, x3, x4
    mrs x4, CNTVCT_EL0
    add x3, x3, x4
1:  ldaxr x4, [x0]
    tbnz x4, #RING_SHUT_BIT, 2f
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
    mov x0, #0
    ret

// rt_ring_close(ring): nothing more is put in
FUNC rt_ring_close
    mov x9, #(1 << RING_SHUT_BIT)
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
