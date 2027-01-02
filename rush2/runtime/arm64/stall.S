// When nobody can go on: every task waits for another one. The program ends with a message that says who
// waits where, instead of hanging for ever.
//
// A thread that sleeps without a limit says so in its record and counts itself in WAITING, until it has come
// back. Workers that sleep because there is nothing to do are counted in IDLE and EXTRA. Whoever goes to sleep changes
// its counter first and then, after a full barrier, adds up all counters; so the last one to sleep sees that they
// cover every thread. That one sleeps with a limit, and when nothing has happened for a second it looks closely:
//
//   1. the threads of the process are those we know: another library cannot wake anybody;
//   2. the system says of each other thread that it is blocked. One that was woken and has not run yet is not;
//   3. none of the words somebody waits for has changed;
//   4. the counters still cover every thread.
//
// Together: no other thread will ever execute an instruction again, unless a thread that does not exist yet
// comes from outside. A program that hands functions to other libraries, which may call them on threads of
// their own at any time, says so with rt_stalls(0).
//
// Nothing here costs anything while there is work: all of it stands in front of or behind a call of the system.
#include "rt.inc"

#define LOOK_FIRST_NS 1000000000        // after so much silence we look for the first time
#define LOOK_LAST_BITS 36               // the pauses get twice as long up to about a minute

#define LINE_BYTES 128                  // for one line of the message

ZEROS Lsilent, 4, 2  // 1 = the program does not want to be ended
ZEROS Lreported, 4, 2
ZEROS Lstagger, 4, 2

TEXTS
Lt_head:
    .asciz "error: every task waits for another one, nobody can go on\n"
Lt_task:
    .asciz "task "
Lt_waits:
    .asciz " waits"
Lt_for_task:
    .asciz " waits for task "
Lt_for_other:
    .asciz " waits for a task"
Lt_for_loop:
    .asciz " waits for a parallel loop"
Lt_for_tasks:
    .asciz " waits for the tasks it has started"

// rt_stalls(on): 0 = threads of other libraries may wake tasks at any time, so silence means nothing. 1 = the
// usual state
FUNC rt_stalls
    ADDRESS x9, Lsilent
    cmp x0, #0
    cset w10, eq
    str w10, [x9]
    ret

// x0 = address of 32 bits, w1 = value they had, x2 = the task that will change them, WAITS_LOOP = the helpers of a
// parallel loop, WAITS_TASKS = tasks of the scope, 0 = somebody. Sleeps until the word changes, somebody wakes the
// thread or nothing at all happens
INNER rt__sleep_long
    ENTER_6
    mov x21, x0
    mov w22, w1
    mov x23, x2
    bl _rt__thread
    add x24, x0, #THREAD_ASLEEP
    mov x9, x29
    stp x21, x23, [x24]
    stp x9, x22, [x24, #THREAD_FRAME - THREAD_ASLEEP]
    ADDRESS x19, _rt__crew
    mov w9, #1
    add x10, x19, #CREW_WAITING
    ldaddal w9, w9, [x10]
    dmb ish
    YIELD_POINT
    mov x0, x21
    mov w1, w22
    bl _rt__sleep_watching
    mov w9, #-1
    add x10, x19, #CREW_WAITING
    ldaddal w9, w9, [x10]
    str xzr, [x24]
    LEAVE_6
    ret

// x0 = address of 32 bits, w1 = value they had: sleeps without a limit. The thread is counted already
INNER rt__sleep_watching
    ENTER_6
    mov x21, x0
    mov w22, w1
    ADDRESS x19, _rt__crew
    movz x23, #(LOOK_FIRST_NS >> 16), lsl #16
    movk x23, #(LOOK_FIRST_NS & 0xFFFF)
1:  bl Lall_asleep
    cmp w0, #0
    csinv x2, x23, xzr, ne              // -1 = no limit
    mov x0, x21
    mov w1, w22
    bl _rt__sleep
    cmp x0, #1
    b.ne 2f
    bl _rt__stall_look
    // If several threads inspected the process together, each may have
    // seen the others awake. Keep the first check at one second. Spread
    // retries over a quarter second, as on x64. A coprime step keeps
    // consecutive probes far apart even when the clock coalesces timers.
    ADDRESS x10, Lstagger
    mov w9, #97
    ldadd w9, w9, [x10]
    and x9, x9, #255
    lsl x9, x9, #20
    add x9, x9, x23, lsl #1
    lsr x10, x9, #LOOK_LAST_BITS
    cmp x10, #0
    csel x23, x9, x23, eq
    b 1b
2:  LEAVE_6
    ret

// x19 = crew -> w0 = 1: somebody waits, and nobody runs as far as the counters tell. Changes x9..x12
LOCAL Lall_asleep
    ldr w9, [x19, #CREW_WAITING]
    cbz w9, 1f
    ldr w10, [x19, #CREW_IDLE + 4]      // the upper halves count those that sleep
    ldr w11, [x19, #CREW_EXTRA + 4]
    add w9, w9, w10
    add w9, w9, w11
    ADDRESS x12, _rt__threads
    ldr w12, [x12, #THREADS_COUNT]
    cmp w9, w12
    cset w0, hs
    ret
1:  mov w0, #0
    ret

// Nothing has happened for a while: ends the process if nothing can happen any more
INNER rt__stall_look
    ENTER_6
    ADDRESS x19, _rt__crew
    bl Lall_asleep
    cbz w0, 1f
    ADDRESS x9, Lsilent
    ldr w9, [x9]
    cbnz w9, 1f
    bl _rt__others_blocked
    cbz w0, 1f
    bl Lwords_same
    cbz w0, 1f
    bl Lall_asleep
    cbnz w0, Lreport
1:  LEAVE_6
    ret

// All other threads are blocked, so their stacks and the words they wait for stay as they are
// -> w0 = 1: no word has changed since its thread looked at it
LOCAL Lwords_same
    PROBE
    ENTER_6
    LOCK_THREADS
    mov w21, #1
    ldr x9, [x20, #THREADS_ALL]
1:  cbz x9, 3f
    add x10, x9, #THREAD_ASLEEP
    ldr x11, [x10]
    cbz x11, 2f
    ldr w11, [x11]
    ldr w12, [x10, #THREAD_EXPECTS - THREAD_ASLEEP]
    cmp w11, w12
    csel w21, w21, wzr, eq
2:  ldr x9, [x9, #THREAD_NEXT]
    b 1b
3:  UNLOCK_THREADS
    mov w0, w21
    LEAVE_6
    ret

// ---- the message --------------------------------------------------------------------------------------------

// Does not return
LOCAL Lreport
    ENTER_6
    ADDRESS x9, Lreported
    mov w10, #1
    swpal w10, w10, [x9]
    cbnz w10, 8f                        // another thread has seen it as well
    bl _rt_flush
    ADDRESS x0, Lt_head
    bl _strlen
    mov x1, x0
    ADDRESS x0, Lt_head
    bl _rt_err
    mov w21, #0
1:  add w21, w21, #1
    mov w0, w21
    bl Lnumbered
    cbz x0, 2f
    mov x1, x0
    mov w0, w21
    bl Lsay_waiter
    b 1b
2:  mov w0, #FAILED_STATUS
    bl __exit
8:  ADDRESS x0, Lreported               // it stays 1 until the end
    mov w1, #1
    mov x2, #-1
    bl _rt__sleep
    b 8b

// w0 = number from 1 -> x0 = record of that waiting thread, 0 = there are not so many. The oldest record is number 1:
// in a program that rt_start began this is the main thread. The list has the newest one in front
LOCAL Lnumbered
    ADDRESS x9, _rt__threads
    ldr x10, [x9, #THREADS_ALL]
    mov w12, #0
1:  cbz x10, 3f
    add x11, x10, #THREAD_ASLEEP
    ldr x11, [x11]
    cmp x11, #0
    cinc w12, w12, ne
    ldr x10, [x10, #THREAD_NEXT]
    b 1b
3:  subs w12, w12, w0                   // so many stand in front of it
    b.lo 5f
    ldr x0, [x9, #THREADS_ALL]
4:  cbz x0, 5f                         // a sleeper may have woken between the two walks
    add x11, x0, #THREAD_ASLEEP
    ldr x11, [x11]
    cbz x11, 6f
    cbz w12, 7f
    sub w12, w12, #1
6:  ldr x0, [x0, #THREAD_NEXT]
    b 4b
5:  mov x0, #0
7:  ret

// x0 = task -> w0 = number of the waiting thread that has it on its stack, 0 = none
LOCAL Lnumber_of
    ENTER_6
    mov x19, x0
    mov w20, #0
1:  add w20, w20, #1
    mov w0, w20
    bl Lnumbered
    cbz x0, 4f
    ldp x9, x10, [x0, #THREAD_RUN]      // run frame, task
2:  cmp x10, x19
    b.eq 3f
    cbz x9, 1b
    ldr x10, [x9, #RUN_TASK]
    ldr x9, [x9, #RUN_PREV]
    b 2b
3:  mov w0, w20
    LEAVE_6
    ret
4:  mov w0, #0
    LEAVE_6
    ret

// w0 = number, x1 = record of the thread: "task 2 waits for task 1", the place and the callers
LOCAL Lsay_waiter
    ENTER_6
    sub sp, sp, #TRAP_BYTES
    mov w19, w0
    mov x20, x1
    mov w9, #KIND_OTHER
    mov w10, #FORMS_PLAIN
    stp w9, w10, [sp, #TRAP_KIND]
    str xzr, [sp, #TRAP_SITE]
    str xzr, [sp, #TRAP_PC]
    add x21, sp, #TRAP_TEXT             // where the text goes on
    ADDRESS x0, Lt_task
    bl Lappend
    mov w0, w19
    bl Lappend_number
    add x9, x20, #THREAD_ASLEEP
    ldr x22, [x9, #THREAD_FOR - THREAD_ASLEEP]
    ADDRESS x0, Lt_waits
    cbz x22, 2f
    ADDRESS x0, Lt_for_loop
    cmp x22, #WAITS_LOOP
    b.eq 2f
    ADDRESS x0, Lt_for_tasks
    cmp x22, #WAITS_TASKS
    b.eq 2f
    mov x0, x22
    bl Lnumber_of
    mov w22, w0
    ADDRESS x0, Lt_for_other
    cbz w22, 2f
    ADDRESS x0, Lt_for_task
    bl Lappend
    mov w0, w22
    bl Lappend_number
    b 3f
2:  bl Lappend
3:  add x9, sp, #TRAP_TEXT
    sub x9, x21, x9
    str w9, [sp, #TRAP_TEXT_BYTES]
    mov x0, sp
    mov x1, #0
    add x9, x20, #THREAD_ASLEEP
    ldr x2, [x9, #THREAD_FRAME - THREAD_ASLEEP]
    mov x3, x20
    mov w4, #0
    bl _rt__trace
    mov x0, sp
    bl _rt__trap_print
    add sp, sp, #TRAP_BYTES
    LEAVE_6
    ret

// x0 = C string, x21 = where it goes. The texts above and two numbers are far shorter than TRAP_TEXT_MAX
LOCAL Lappend
1:  ldrb w9, [x0], #1
    cbz w9, 2f
    strb w9, [x21], #1
    b 1b
2:  ret

// w0 = number, x21 = where it goes
LOCAL Lappend_number
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    mov w0, w0
    add x1, sp, #16
    bl _rt__digits
1:  cbz x1, 2f
    ldrb w9, [x0], #1
    strb w9, [x21], #1
    sub x1, x1, #1
    b 1b
2:  ldp x29, x30, [sp], #48
    ret
