// Shared values: the lock in front of what a Mutex, a Channel, a Once or a static holds. Either one task changes the
// value, or any number of tasks read it.
//
// SHARED_LOCK holds the state: WRITER, or the number of readers inside, and three flags. SHARED_NOTIFY and SHARED_PHASE
// are two words to sleep on that only count upwards, the first for writers, the second for readers.
//
//   WRITERS   writers sleep, or are about to. New readers stay outside, so writers get their turn
//   READERS   readers sleep, or are about to. New readers wait with them: they get in together, after the next writer
//   FAILED    a task has failed while it changed the value, nobody may use it before rt_lock_reset
//
// To sleep:      set the flag;  n = the word;     flag gone or lock free -> look again;  sleep while word == n
// To hand over:  take the flag away;  word += 1;  wake
//
// Every step is acquire and release. If n is the new value of the word, the look at the lock behind it sees that the flag
// is gone; if it is the old one, the sleep ends at once or by the call that wakes. So nobody misses the end.
//
// Whoever leaves the lock free with a flag set hands it over (Lhand): after a writer to the readers, after the last
// reader to one writer. In the second case READERS is set instead of WRITERS, so that no stream of new readers
// overtakes the writer that has been woken. From then on the one that was woken is responsible: it takes the lock, and
// when it leaves it sees the flags. So a thread that was woken has to get in: a reader that has slept may pass
// both flags, and a writer that has slept sets WRITERS again, because others may still sleep. When nobody was woken the
// flag was an old one, and the next one has its turn. After a failure all are woken.
//
// tests/rt/lock_model.py goes through every order of these steps for several threads.
//
// What a thread holds: values it has locked alone form a list, newest first, from THREAD_HELD through SHARED_NEXT; those it
// reads stand in a short table, since a value with many readers has no place for their links. A run frame begins anew
// with both: what fails under it gives back what it has locked itself. A value it may have changed is marked.
#include "rt.inc"

#define WRITER 0x80000000
#define WRITERS 0x40000000
#define READERS 0x20000000
#define FAILED 0x10000000
#define WRITER_BIT 31
#define WRITERS_BIT 30
#define READERS_BIT 29
#define FAILED_BIT 28
#define INSIDE (WRITER | 0x0FFFFFFF)    // the lock is free when none of these is set

#define SPIN_NS 20000                   // locks are usually held much shorter than this
#define SPIN_PAUSE 32

TEXTS
Ltwice_text:
    .asciz "this task holds the lock of the value already"
Lhalf_text:
    .asciz "a task failed while it changed this value"
Lreads_text:
    .asciz "this task reads too many locked values at the same time"
Lforeign_text:
    .asciz "fatal: the lock of a shared value was given back by code that does not hold it\n"

// rt_lock(value): waits until nobody else is inside. The task fails when it is inside already, or when a task has failed
// while it changed the value
FUNC rt_lock
    THREAD x9, x10, 1f
    mov w10, #0
    mov w11, #WRITER
    casa w10, w11, [x0]
    cbnz w10, 1f
    ldr x10, [x9, #THREAD_HELD]
    stp x9, x10, [x0, #SHARED_HOLDER]
    str x0, [x9, #THREAD_HELD]
    ret
1:  PROBE
    mov w1, #0
    b Lwrite

// rt_lock_reset(value): the same, also when a task has failed with it. The region of the value is empty afterwards, its
// resources are closed, the mark is gone: the caller makes a new value
FUNC rt_lock_reset
    PROBE
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x0
    mov w1, #1
    bl Lwrite
    add x0, x19, #SHARED_REGION
    bl _rt_region_reset
    mov w9, #FAILED
    ldclral w9, w9, [x19]
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// x0 = value, w1 = 1: a mark does not matter. Waits and takes the lock
LOCAL Lwrite
    ENTER_6
    mov x19, x0
    mov w22, w1
    bl _rt__thread
    mov x20, x0
    bl Lmine
    mov w23, #0                         // WRITERS once it has slept
1:  bl Lspin_end
2:  ldar w9, [x19]
    tbz w9, #FAILED_BIT, 3f
    cbz w22, Lhalf
3:  tst w9, #INSIDE
    b.ne 4f
    orr w10, w9, w23
    orr w10, w10, #WRITER
    mov w11, w9
    casal w11, w10, [x19]
    cmp w11, w9
    b.ne 2b
    ldr x9, [x20, #THREAD_HELD]
    stp x20, x9, [x19, #SHARED_HOLDER]
    str x19, [x20, #THREAD_HELD]
    LEAVE_6
    ret
    // Readers come and go, there may always be one inside: new ones have to wait from now on
4:  tbnz w9, #WRITER_BIT, 5f
    tbnz w9, #WRITERS_BIT, 5f
    orr w10, w9, #WRITERS
    casal w9, w10, [x19]
    b 2b
5:  bl Lspin
    b.lo 2b
    tbnz w9, #WRITERS_BIT, 6f
    orr w10, w9, #WRITERS
    mov w11, w9
    casal w11, w10, [x19]
    cmp w11, w9
    b.ne 2b
6:  YIELD_POINT
    add x9, x19, #SHARED_NOTIFY
    ldar w24, [x9]
    YIELD_POINT
    ldar w9, [x19]
    tbz w9, #WRITERS_BIT, 2b
    tst w9, #INSIDE
    b.eq 2b
    add x0, x19, #SHARED_NOTIFY
    bl Lsleep
    mov w23, #WRITERS
    b 1b

// rt_lock_read(value): waits until nobody changes the value. Others may read it at the same time. The task fails like in rt_lock
FUNC rt_lock_read
    THREAD x9, x10, 2f
    ldrb w10, [x9, #THREAD_READS]
    cbnz w10, 2f                        // is this one among them?
    ldr w10, [x0]
1:  tst w10, #WRITER | WRITERS | READERS | FAILED
    b.ne 2f
    add w11, w10, #1
    mov w12, w10
    casa w12, w11, [x0]
    cmp w12, w10
    mov w10, w12
    b.ne 1b
    str x0, [x9, #THREAD_READ_VALUES]
    mov w10, #1
    strb w10, [x9, #THREAD_READS]
    ret
2:  PROBE
    ENTER_6
    mov x19, x0
    bl _rt__thread
    mov x20, x0
    bl Lmine
    ldrb w9, [x20, #THREAD_READS]
    cmp w9, #READS_MAX
    b.hs 8f
    mov w23, #0                         // 1 once it has slept
3:  bl Lspin_end
4:  ldar w9, [x19]
    tbnz w9, #FAILED_BIT, Lhalf
    tbnz w9, #WRITER_BIT, 6f
    cbnz w23, 5f
    tst w9, #WRITERS | READERS
    b.ne 6f
5:  add w10, w9, #1
    mov w11, w9
    casal w11, w10, [x19]
    cmp w11, w9
    b.ne 4b
    ldrb w9, [x20, #THREAD_READS]
    add x10, x20, #THREAD_READ_VALUES
    str x19, [x10, x9, lsl #3]
    add w9, w9, #1
    strb w9, [x20, #THREAD_READS]
    LEAVE_6
    ret
6:  bl Lspin
    b.lo 4b
    tbnz w9, #READERS_BIT, 7f
    orr w10, w9, #READERS
    mov w11, w9
    casal w11, w10, [x19]
    cmp w11, w9
    b.ne 4b
7:  YIELD_POINT
    add x9, x19, #SHARED_PHASE
    ldar w24, [x9]
    YIELD_POINT
    ldar w9, [x19]
    tbz w9, #READERS_BIT, 4b
    add x0, x19, #SHARED_PHASE
    bl Lsleep
    mov w23, #1
    b 3b
8:  ADDRESS x0, Lreads_text
    b _rt__raise_text

LOCAL Lhalf
    ADDRESS x0, Lhalf_text
    b _rt__raise_text

// x19 = value, x20 = record of this thread: fails if it is inside already
LOCAL Lmine
    ldr x9, [x19, #SHARED_HOLDER]       // only this thread ever writes its own address there
    cmp x9, x20
    b.eq 3f
    ldrb w9, [x20, #THREAD_READS]
    add x10, x20, #THREAD_READ_VALUES
1:  cbz w9, 2f
    ldr x11, [x10], #8
    sub w9, w9, #1
    cmp x11, x19
    b.ne 1b
3:  ADDRESS x0, Ltwice_text
    b _rt__raise_text
2:  ret

// -> x21 = value of the counter up to which it is better to look again than to sleep
LOCAL Lspin_end
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x0, #SPIN_NS
    bl _rt__ticks
    mrs x21, CNTVCT_EL0
    add x21, x21, x0
    ldp x29, x30, [sp], #16
    ret

// Leaves the line of the lock alone for a moment -> lo: before x21. Changes x10
LOCAL Lspin
    mov w10, #SPIN_PAUSE
1:  isb
    subs w10, w10, #1
    b.ne 1b
    mrs x10, CNTVCT_EL0
    cmp x10, x21
    ret

// x0 = SHARED_NOTIFY or SHARED_PHASE of the value, w24 = value it had: sleeps until it has another one
LOCAL Lsleep
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x0, [sp, #16]
    bl _rt_block_begin                  // it takes longer: another thread may use the core
    ldr x0, [sp, #16]
    mov w1, w24
    mov x2, #0
    bl _rt__sleep_long
    ldp x29, x30, [sp], #32
    b _rt_block_end

// rt_unlock(value): for rt_lock and rt_lock_reset
FUNC rt_unlock
    THREAD x9, x10, Lforeign
    ldp x10, x11, [x0, #SHARED_HOLDER]  // and SHARED_NEXT
    cmp x10, x9
    b.ne Lforeign
    add x9, x9, #THREAD_HELD            // usually the newest one
1:  ldr x12, [x9]
    cmp x12, x0
    b.ne 3f
    str x11, [x9]
    stp xzr, xzr, [x0, #SHARED_HOLDER]
    mov w9, #WRITER
    ldclrl w9, w9, [x0]
    lsl w9, w9, #1
    cbnz w9, 2f                         // there are flags
    ret
2:  mov w1, #1
    b Lhand
3:  cbz x12, Lforeign
    add x9, x12, #SHARED_NEXT
    b 1b

// rt_unlock_read(value): for rt_lock_read
FUNC rt_unlock_read
    THREAD x9, x10, Lforeign
    ldrb w10, [x9, #THREAD_READS]
    add x11, x9, #THREAD_READ_VALUES
    mov w12, w10
1:  cbz w12, Lforeign
    sub w12, w12, #1
    ldr x13, [x11, x12, lsl #3]         // usually the newest one
    cmp x13, x0
    b.ne 1b
    sub w10, w10, #1
    ldr x13, [x11, x10, lsl #3]
    str x13, [x11, x12, lsl #3]
    strb w10, [x9, #THREAD_READS]
// x0 = value: one reader less
LOCAL Lread_end
    mov w10, #-1
    ldaddl w10, w10, [x0]
    sub w10, w10, #1
    tst w10, #INSIDE
    b.ne 1f
    tst w10, #WRITERS | READERS
    b.eq 1f
    mov w1, #0
    b Lhand
1:  ret

LOCAL Lforeign
    ADDRESS x0, Lforeign_text
    b _rt__fatal

// x0 = value, whose lock is free now with a flag set, w1 = 1: a writer was inside, 0: readers
LOCAL Lhand
    PROBE
    ENTER_6
    mov x19, x0
    mov w20, w1
1:  YIELD_POINT
    ldar w9, [x19]
    tst w9, #INSIDE
    b.ne 4f                             // whoever is inside does it at the end
    tst w9, #WRITERS | READERS
    b.eq 4f
    tbz w9, #READERS_BIT, 3f
    cbnz w20, 2f
    tbnz w9, #WRITERS_BIT, 3f
2:  and w10, w9, #~READERS
    mov w11, w9
    casal w11, w10, [x19]
    cmp w11, w9
    b.ne 1b
    YIELD_POINT
    add x0, x19, #SHARED_PHASE
    bl Lwake_all
    mov w20, #0
    cbnz w0, 1b
    b 4f
3:  and w10, w9, #~WRITERS
    orr w10, w10, #READERS
    mov w11, w9
    casal w11, w10, [x19]
    cmp w11, w9
    b.ne 1b
    YIELD_POINT
    add x0, x19, #SHARED_NOTIFY
    mov w9, #1
    ldaddal w9, w9, [x0]
    YIELD_POINT
    mov x1, #4
    mov w2, #0
    bl _os_sync_wake_by_address_any
    mov w20, #1
    cbnz w0, 1b
4:  LEAVE_6
    ret

// x0 = SHARED_NOTIFY or SHARED_PHASE of a value: all that sleep on it look again -> w0 = 0: there were some
LOCAL Lwake_all
    mov w9, #1
    ldaddal w9, w9, [x0]
    mov x1, #4
    mov w2, #0
    b _os_sync_wake_by_address_all

// x0 = record of this thread, whose code has failed: what it has locked under the innermost run frame is free, and marked if
// it may have changed it
INNER rt__locks_fail
    ENTER_6
    mov x20, x0
    ldr x21, [x20, #THREAD_RUN]
1:  ldr x19, [x20, #THREAD_HELD]
    cbz x19, 2f
    ldr x9, [x19, #SHARED_NEXT]
    str x9, [x20, #THREAD_HELD]
    stp xzr, xzr, [x19, #SHARED_HOLDER]
    mov w9, #FAILED
    swpal w9, w9, [x19]
    YIELD_POINT
    add x0, x19, #SHARED_NOTIFY         // whatever the flags were: one that was woken before may leave because of the
    bl Lwake_all                        // mark and wake nobody
    add x0, x19, #SHARED_PHASE
    bl Lwake_all
    b 1b
2:  ldrb w22, [x20, #THREAD_READS]
    ldr w9, [x21, #RUN_READS]
    cmp w22, w9
    b.ls 3f
    sub w22, w22, #1
    strb w22, [x20, #THREAD_READS]
    add x9, x20, #THREAD_READ_VALUES
    ldr x0, [x9, x22, lsl #3]
    bl Lread_end
    b 2b
3:  LEAVE_6
    ret
