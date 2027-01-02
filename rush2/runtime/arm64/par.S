// Parallel loops: rt_par divides 0..n among the threads that have time.
//
// A loop takes one of a few places in memory that never goes away. The rounds are counted in units (the
// grain, or several grains when there would be too many units). Each thread has a line of its own there with
// a range of units (from, to). It takes pieces from the front of its range, an eighth of what is left
// each time, so that pieces are large at first and small at the end; when its range is empty it takes half of
// the back of another range. All of that is one compare-and-swap on 64 bits that hold the whole state of a
// range, so an old value that comes back is as good as new.
//
// Which threads take part is not known in advance. When every worker is awake and wanted each takes the line
// with its own number, so that nobody meets anybody at the beginning. Otherwise they draw lines in the order they
// come: the first ones find a share of the work there, and `threads: 2` gets whichever worker is there first.
//
// The one that calls rt_par never waits for a thread that did not come: it does everything itself if nobody
// helps. How it learns who is there (IN stands in the line with the number of the worker, whatever line it drew):
//
//   helper: IN = 1;          dmb ish;  read GATE   -> changed: IN = 0 and nothing was touched
//   caller: GATE = closed;   dmb ish;  read all IN -> waits until each one is 0
//
// At least one of the two sees the write of the other. So when the caller goes on no helper is inside, and none
// will touch the place or the frame of the caller. The end of the work of a helper is its release of IN,
// which pairs with the acquire of the caller. GATE counts the loops of the place, odd = open.
//
// A unit is done exactly once: it leaves a range only with a compare-and-swap, and whoever took it does it before
// leaving. The caller looks through all ranges until they are empty. Only a helper on an efficiency core may
// leave with units in its range, so that it does not hold up the end; it says so in LEFT, and what is still
// there when all have left is done by the caller.
//
// Failures. FAILED holds the first unit of the failing piece that begins lowest, and the line whose thread ran
// it. Units above it are not done any more, units below it still are: one of them may fail as well, and then it is
// the one that counts. So the caller fails with the first failing round in the order of the loop, whatever
// the threads did. Each line has room for the record of a failure. A helper leaves after its first one; the
// caller goes on, and what it runs then begins lower than what failed before, so it may overwrite its record.
#include "rt.inc"

#define PLACES 8
#define JOB_GATE 0
#define JOB_FN 8
#define JOB_ENV 16
#define JOB_UNIT 24                     // rounds in a unit
#define JOB_ROUNDS 32
#define JOB_CREW 40                     // 32 bits each: lines in use, units
#define JOB_UNITS 44
#define JOB_TASK 48
#define JOB_USES 56                     // THREAD_USES of the caller
#define JOB_FPCR 64                     // how the pieces compute with floats
#define JOB_DIRECT 72                   // 32 bits each: 1 = each worker takes the line with its number
#define JOB_ASLEEP 76                   // workers that are wanted and sleep, + 1
#define JOB_SCOPE 80                    // scope of the caller
#define JOB_FAILED 128                  // line + (unit << 32), NONE = no piece has failed
#define JOB_WAVE 136                    // 32 bits each: 1 = enough work for threads that sleep
#define JOB_LEFT 140                    // 1 = a helper has left units in its range
#define JOB_DRAWN 256                   // 32 bits: next line that is drawn
#define JOB_LINES 384
#define LINE_RANGE 0                    // from + (to << 32)
#define LINE_IN 8                       // 32 bits: 1 = a helper is inside, + 2 = the caller sleeps until it leaves
#define LINE_AT 16                      // 32 bits: first unit of the piece that runs
#define LINE_SHIFT 7
#define JOB_RECORDS (JOB_LINES + (WORKERS_MAX << LINE_SHIFT))
#define JOB_BYTES (JOB_RECORDS + WORKERS_MAX * TRAP_BYTES)
#define NONE -1                         // as an unsigned number larger than every unit

#define UNITS_MAX_BITS 30
#define COARSE_UNITS 64                 // up to so many units each of them may be long: helpers are called at once
#define WORTH_NS 20000                  // work that is worth waking a thread
#define END_SPIN_NS 50000               // the caller watches a helper so long before it sleeps
#define SLOW_UNITS 4                    // an efficiency core leaves ranges with fewer units to others
#define FLUSH_BIT 62                    // of the grain: subnormal floats count as zero
#define FPCR_FLUSH_BIT 24

ZEROS Ljobs, JOB_BYTES * PLACES, 7

// x\out = address of the place with the number \place
.macro JOB out, place, tmp
    mov w\tmp, #JOB_BYTES
    umull x\tmp, w\tmp, \place
    ADDRESS x\out, Ljobs
    add x\out, x\out, x\tmp
.endm

// x\out = where a failure of line \line is written, x27 = place
.macro RECORD out, line, tmp
    add x\out, x27, #JOB_RECORDS >> 12, lsl #12
    add x\out, x\out, #JOB_RECORDS & 0xFFF
    mov w\tmp, #TRAP_BYTES
    umaddl x\out, \line, w\tmp, x\out
.endm

// rt_par(fn, env, n, grain): fn(env, from, to) for pieces that together are 0..n, each from is a multiple of the
// grain. Bit 62 of the grain: subnormal floats count as zero while the pieces run
FUNC rt_par
    mov x4, #0
    b Lpar

// rt_par_regions(fn, env, n, grain, threads, regions, count): the same for rounds that take memory. `regions` is a row of
// `count` records, all zero; a piece sets bit 0 of REGION_TOTAL in those it uses, so they belong to no task, and the caller
// joins them behind the loop, in the order of the rounds. When a round fails nobody will: they end here, with the resources
// in them, then the failure goes on
#define AROUND_ARGS TASK_BYTES
#define AROUND_BYTES (TASK_BYTES + 48)
FUNC rt_par_regions
    cmp x2, #0
    b.le 9f
    ENTER_10
    mov x19, x5
    mov x20, x6
    sub sp, sp, #AROUND_BYTES
    add x9, sp, #AROUND_ARGS
    stp x0, x1, [x9]
    stp x2, x3, [x9, #16]
    str x4, [x9, #32]
    stp xzr, xzr, [sp]
    stp xzr, xzr, [sp, #16]
    stp xzr, xzr, [sp, #32]
    mov x0, sp
    ADDRESS x1, Laround
    mov x2, x9
    bl _rt_run
    cbnz w0, 1f
    // What the rounds took from the region of the task they ran for: none, each piece has its own
    mov x0, sp
    bl _rt_region_free
    add sp, sp, #AROUND_BYTES
    LEAVE_10
9:  ret
1:  cbz x20, 3f
    ldr x9, [x19, #REGION_TOTAL]
    cbz x9, 2f
    mov x0, x19
    bl _rt_region_free
2:  add x19, x19, #REGION_BYTES
    sub x20, x20, #1
    b 1b
3:  add x0, sp, #TASK_TRAP
    bl _rt_trap_pass
    DAMAGED
// x0 = the arguments
LOCAL Laround
    mov x9, x0
    ldp x0, x1, [x9]
    ldp x2, x3, [x9, #16]
    ldr x4, [x9, #32]
    b _rt_par_on

// rt_par_on(fn, env, n, grain, threads): at most so many threads, the caller included; 0 = no limit
FUNC rt_par_on
LOCAL Lpar
    cmp x2, #0
    b.le 1f
    PROBE
    ENTER_10
    mrs x28, FPCR
    tbz x3, #63, 5f
    mov x3, #1
5:  ubfx x9, x3, #FLUSH_BIT, #1
    orr x28, x28, x9, lsl #FPCR_FLUSH_BIT
    ands x3, x3, #(1 << FLUSH_BIT) - 1
    csinc x3, x3, xzr, ne
    mov x19, x0
    mov x20, x1
    mov x21, x2
    cmp x2, x3
    b.ls 3f
    mov x22, x3
    mov x24, x4
    bl _rt__thread
    mov x23, x0
    ADDRESS x25, _rt__crew
    ldr w9, [x25, #CREW_LIMIT]
    cmp x24, #0
    csel x24, x24, x9, gt
    cmp x24, x9
    csel x24, x24, x9, lo               // lines of the loop
    ldr w9, [x23, #THREAD_IN_PIECE]
    cbnz w9, 3f
    cmp x24, #1
    b.eq 3f
    // A free place
    add x9, x25, #CREW_SLOTS
    ldr w10, [x9]
4:  mvn w11, w10
    ands w11, w11, #(1 << PLACES) - 1
    b.eq 3f                             // more loops at the same time than places
    rbit w12, w11
    clz w26, w12
    mov w12, #1
    lsl w12, w12, w26
    orr w12, w12, w10
    mov w13, w10
    casal w13, w12, [x9]
    cmp w13, w10
    mov w10, w13
    b.ne 4b
    bl Lloop
    LEAVE_10
1:  ret
    // Everything on this thread. The scope is there for the tasks that the rounds start: they have ended when the
    // loop has, as with several threads. A failure brings the old mode back with its run frame
3:  sub sp, sp, #SCOPE_BYTES
    mov x0, sp
    mov x1, #FOREVER
    bl _rt_scope_begin
    mrs x22, FPCR
    cmp x22, x28
    b.eq 2f
    msr FPCR, x28
2:  mov x0, x20
    mov x1, #0
    mov x2, x21
    blr x19
    cmp x22, x28
    b.eq 6f
    msr FPCR, x22
6:  mov x0, sp
    bl _rt_scope_end
    add sp, sp, #SCOPE_BYTES
    LEAVE_10
    ret

// x19 = function, x20 = environment, x21 = rounds, x22 = grain, x23 = record of the thread, x24 = lines,
// x25 = crew, w26 = place, which is ours, x28 = FPCR for the pieces
LOCAL Lloop
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    JOB 27, w26, 9
    str x28, [x27, #JOB_FPCR]
    // Units: the grain, or as many grains as keep their number below 2^30
    sub x9, x21, #1
    udiv x10, x9, x22                   // units - 1
    lsr x11, x10, #UNITS_MAX_BITS
    cbz x11, 1f
    add x11, x11, #1
    mul x22, x22, x11                   // not more than 2 * n: cannot overflow
    udiv x10, x9, x22
1:  add w28, w10, #1
    stp x19, x20, [x27, #JOB_FN]
    stp x22, x21, [x27, #JOB_UNIT]
    stp w24, w28, [x27, #JOB_CREW]
    ldp x9, x11, [x23, #THREAD_TASK]    // and THREAD_SCOPE
    ldr x10, [x23, #THREAD_USES]
    stp x9, x10, [x27, #JOB_TASK]
    str x11, [x27, #JOB_SCOPE]
    mov x9, #NONE
    str x9, [x27, #JOB_FAILED]
    cmp w28, #COARSE_UNITS
    cset w9, ls
    stp w9, wzr, [x27, #JOB_WAVE]
    // From now on nobody may count on the workers for something else
    sub x9, x24, #1
    neg x10, x9
    add x11, x25, #CREW_IDLE
    ldaddal x10, x10, [x11]
    mov w11, #AWAKE_ZERO
    subs w10, w10, w11
    csel w10, w10, wzr, gt              // workers that wait for work
    cmp w10, w9
    csel w10, w10, w9, lo
    sub w22, w9, w10                    // that many are wanted and sleep
    add w10, w10, #1                    // shares for the caller and the workers that are awake
    ldr w9, [x25, #CREW_LIMIT]
    cmp w10, w9
    cset w9, eq
    add w11, w22, #1
    stp w9, w11, [x27, #JOB_DIRECT]
    // Coarse loops wake the whole team at once. When even a slow core can use its share,
    // give each helper a range now. Otherwise a late helper must steal a fraction of a
    // shrinking range, often too small to run. The caller can still take any unclaimed work.
    mov w9, #SLOW_UNITS
    mul w9, w24, w9
    cmp w28, #COARSE_UNITS
    ccmp w28, w9, #0, ls
    csel w10, w24, w10, hs
    mov w9, #1
    str w9, [x27, #JOB_DRAWN]           // the first line is ours
    add x11, x27, #JOB_LINES
    mov w12, #0                         // number of the line
    mov w13, #0                         // first unit of the share
2:  add w12, w12, #1
    umull x14, w28, w12
    udiv x14, x14, x10
    cmp w12, w10
    csel w14, w14, w28, lo              // the last share ends with the last unit, behind it all are empty
    orr x15, x13, x14, lsl #32
    str x15, [x11], #1 << LINE_SHIFT
    mov w13, w14
    cmp w12, w24
    b.lo 2b
    ldr x9, [x27, #JOB_GATE]
    add x9, x9, #1
    stlr x9, [x27]                      // open: whoever reads this value reads the fields above
    YIELD_POINT
    mov w9, #1
    lsl w9, w9, w26
    add x10, x25, #CREW_JOBS
    ldsetal w9, w9, [x10]               // wakes those that watch the word
    // Our own part. Not enough threads are awake: a few long units are reason enough to wake others
    cbz w22, 3f
    cmp w28, #COARSE_UNITS
    b.hi 3f
    mov x19, x25
    mov w0, #0
    bl Lwave
    mov w22, #0
3:  ADDRESS x0, Lwork
    mov w1, #0
    mov w2, w22
    bl Lguarded
    mov w22, #0
    cbnz x0, 3b                         // units below the one that failed are still to be done
    // The end: nobody gets in any more, those inside are waited for
    mov w9, #1
    lsl w9, w9, w26
    add x10, x25, #CREW_JOBS
    ldclral w9, w9, [x10]
    ldr x9, [x27, #JOB_GATE]
    add x9, x9, #1
    str x9, [x27, #JOB_GATE]
    dmb ish
    YIELD_POINT
    ldr w20, [x25, #CREW_LIMIT]
    add x21, x27, #JOB_LINES
5:  subs w20, w20, #1
    b.eq 6f
    add x21, x21, #1 << LINE_SHIFT
    add x9, x21, #LINE_IN
    ldar w9, [x9]
    cbz w9, 5b
    bl Lhelper_wait
    b 5b
6:  ldr w9, [x27, #JOB_LEFT]
    cbz w9, 8f
9:  ADDRESS x0, Lsweep
    mov w1, #0
    mov w2, #0
    bl Lguarded
    cbnz x0, 9b
8:  ldr x28, [x27, #JOB_FAILED]
    cmn x28, #1                         // NONE
    b.eq 10f
    TRAP_RECORD x20, x23                // before others may use the place
    RECORD 1, w28, 9
    mov x0, x20
    mov x2, #TRAP_BYTES
    bl _memcpy
10: sub x9, x24, #1
    add x10, x25, #CREW_IDLE
    ldaddal x9, x9, [x10]
    mov w9, #1
    lsl w9, w9, w26
    add x10, x25, #CREW_SLOTS
    ldclral w9, w9, [x10]               // the place is free for others
    cmn x28, #1                         // NONE
    b.ne 11f
    ldp x29, x30, [sp], #16
    ret
    // The failure is ours now: the callers of the loop follow those inside of the piece
11: mov x0, x20
    mov x1, #0
    mov x2, x29
    mov x3, x23
    ldr w4, [x20, #TRAP_DEPTH]
    bl _rt__trace
    mov x0, x23
    b _rt__unwind

// x0 = Lwork or Lsweep, w1 = own line, w2 = for Lwork, x27 = place -> x0 = 1: a piece has failed, everybody knows it
LOCAL Lguarded
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov w19, w1
    RECORD 4, w19, 9
    mov w3, w2
    mov w2, w1
    mov x1, x27
    ldr x5, [x27, #JOB_TASK]
    mov x6, #0
    ldr x7, [x27, #JOB_SCOPE]
    bl _rt__guard
    cbz x0, 1f
    add x9, x27, #JOB_LINES
    add x9, x9, x19, lsl #LINE_SHIFT
    ldr w9, [x9, #LINE_AT]
    orr x9, x19, x9, lsl #32
    add x10, x27, #JOB_FAILED
    lduminal x9, x9, [x10]
1:  ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// x21 = line of a helper that is inside: returns when it has left
LOCAL Lhelper_wait
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x0, #END_SPIN_NS
    bl _rt__ticks
    mrs x19, CNTVCT_EL0
    add x19, x19, x0
    add x9, x21, #LINE_IN
1:  ldaxr w10, [x9]
    cbz w10, 4f
    mrs x11, CNTVCT_EL0
    cmp x11, x19
    b.ge 2f
    WATCH
    b 1b
2:  mov w10, #1
    mov w11, #3
    casal w10, w11, [x9]                // whoever leaves sees that we sleep
    cbz w10, 4f
    YIELD_POINT
    add x0, x21, #LINE_IN
    mov w1, #3
    mov x2, #WAITS_LOOP
    bl _rt__sleep_long
    add x9, x21, #LINE_IN
    b 2b
4:  clrex
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// ---- the work ------------------------------------------------------------------------------------------

// \out = 1: this thread runs on an efficiency core at the moment. Only a hint
.macro ON_SLOW_CORE out, tmp, crew
    mrs \tmp, TPIDR_EL0
    and \tmp, \tmp, #0xFFF
    ldr w\out, [\crew, #CREW_SLOW]
    cmp \tmp, x\out
    cset w\out, lo
.endm

// The thread begins with pieces of the loop at \place. rt__guard puts back what this changes
.macro PIECE_BEGIN place
    bl _rt__thread
    mov w9, #1
    str w9, [x0, #THREAD_IN_PIECE]
    ldr x9, [\place, #JOB_USES]
    str x9, [x0, #THREAD_USES]
    ldr x9, [\place, #JOB_FPCR]
    mrs x10, FPCR
    cmp x9, x10
    b.eq 7771f
    msr FPCR, x9
7771:
.endm

// x0 = place, w1 = own line, x2 = not 0: the caller of the loop, and some workers sleep. Runs under rt__guard
LOCAL Lwork
    ENTER_10
    sub sp, sp, #32
    mov x19, x0
    mov w20, w1
    mov w27, w2
    PIECE_BEGIN x19
    add x21, x19, #JOB_LINES
    add x21, x21, x20, lsl #LINE_SHIFT
    ldr x22, [x19, #JOB_UNIT]
    ADDRESS x26, _rt__crew
    mov x0, #WORTH_NS
    bl _rt__ticks
    mrs x9, CNTVCT_EL0
    stp x9, x0, [sp]                    // start, ticks that are worth waking somebody
    str xzr, [sp, #16]                  // units done so far
    mov w28, #1                         // pieces of the caller grow while it finds out how long a unit takes
1:  ldr x9, [x19, #JOB_FAILED]
    lsr x9, x9, #32
    ldr x10, [x21, #LINE_RANGE]
2:  lsr x11, x10, #32
    mov w12, w10
    subs w13, w11, w12
    b.ls 5f
    cmp w12, w9
    b.hi 5f                             // all of it is above a failure: forgotten
    ON_SLOW_CORE 14, x15, x26
    cbz w20, 3f                         // the caller does what there is
    cbz w14, 3f
    cmp w13, #SLOW_UNITS
    b.lo 7f
3:  add w14, w14, #3
    lsr w14, w13, w14                   // an eighth, or a sixteenth on a slow core
    cmp w14, #1
    csinc w14, w14, wzr, hi
    cbz w27, 4f
    cmp w14, w28
    csel w14, w14, w28, lo
4:  add x15, x10, x14                   // from + piece: the upper half does not change
    mov x16, x10
    casal x16, x15, [x21]
    cmp x16, x10
    mov x10, x16
    b.ne 2b
    // The piece from w12, w14 units
    str w12, [x21, #LINE_AT]
    mov w23, w14
    add w13, w12, w14
    mul x1, x12, x22
    mul x2, x13, x22
    ldp x9, x0, [x19, #JOB_FN]
    ldr x10, [x19, #JOB_ROUNDS]
    cmp x2, x10
    csel x2, x2, x10, lo
    blr x9
    cbz w27, 1b
    // Is the rest worth waking somebody? It is assumed to cost as much as what is done
    ldr x11, [sp, #16]
    add x11, x11, x23
    str x11, [sp, #16]
    lsl w9, w28, #1
    cmp w9, #0
    csel w28, w9, w28, gt
    ldp x9, x10, [sp]
    mrs x12, CNTVCT_EL0
    sub x12, x12, x9
    ldr w13, [x19, #JOB_UNITS]
    sub x13, x13, x11
    mul x12, x12, x13                   // ticks * units: below 2^64 for a century
    mul x10, x10, x11
    cmp x12, x10
    b.lo 1b
    mov w9, #1
    str w9, [x19, #JOB_WAVE]
    mov x27, x19
    mov x19, x26
    mov w0, #0
    bl Lwave
    mov x19, x27
    mov w27, #0
    b 1b
    // The range is empty. Another one, beginning with the next line
5:  bl Lsteal
    cbnz x0, 1b
    b 9f
7:  mov w9, #1                          // others will find the rest, at last the caller
    str w9, [x19, #JOB_LEFT]
9:  add sp, sp, #32
    LEAVE_10
    ret

// x19 = place, w20 = own line, x21 = its address, x26 = crew: takes the back half of another range
// -> x0 = 0: there is none. Changes x9..x17
LOCAL Lsteal
    ldr w9, [x19, #JOB_CREW]
    mov w10, w20                        // line
    mov w11, w9                         // lines to look at, the own one at last
    ON_SLOW_CORE 17, x16, x26
    cmp w20, #0
    csel w17, w17, wzr, ne
1:  subs w11, w11, #1
    b.eq 4f
    add w10, w10, #1
    cmp w10, w9
    csel w10, w10, wzr, lo
    add x12, x19, #JOB_LINES
    add x12, x12, x10, lsl #LINE_SHIFT
    ldr x13, [x12, #LINE_RANGE]
2:  lsr x14, x13, #32
    subs w15, w14, w13                  // units in it
    b.ls 1b
    cbz w17, 3f
    cmp w15, #SLOW_UNITS
    b.lo 1b
    lsr w15, w15, #1                    // a slow core takes a quarter
3:  add w15, w15, #1
    lsr w15, w15, #1
    sub w16, w14, w15                   // the range ends there from now on
    mov w0, w13
    orr x0, x0, x16, lsl #32
    mov x1, x13
    casal x1, x0, [x12]
    cmp x1, x13
    mov x13, x1
    b.ne 2b
    // Ours. Nobody writes an empty range but its owner, so a store is enough; others may take from it at once
    orr x0, x16, x14, lsl #32
    stlr x0, [x21]
    mov x0, #1
    ret
4:  mov x0, #0
    ret

// x0 = place: all others have left, what they left in their ranges is done here
LOCAL Lsweep
    ENTER_6
    mov x19, x0
    PIECE_BEGIN x19
    add x20, x19, #JOB_LINES
    ldr w21, [x19, #JOB_CREW]
1:  ldr x11, [x20, #LINE_RANGE]
    str xzr, [x20, #LINE_RANGE]
    lsr x12, x11, #32
    mov w11, w11
    cmp w11, w12
    b.hs 2f
    ldr x9, [x19, #JOB_FAILED]
    cmp x11, x9, lsr #32
    b.hi 2f
    str w11, [x19, #JOB_LINES + LINE_AT]
    ldr x22, [x19, #JOB_UNIT]
    mul x1, x11, x22
    mul x2, x12, x22
    ldp x9, x0, [x19, #JOB_FN]
    ldr x10, [x19, #JOB_ROUNDS]
    cmp x2, x10
    csel x2, x2, x10, lo
    blr x9
2:  add x20, x20, #1 << LINE_SHIFT
    subs w21, w21, #1
    b.ne 1b
    LEAVE_6
    ret

// ---- helpers ------------------------------------------------------------------------------------------------

// Those that sleep are woken like a tree: number j wakes 2j + 1 and 2j + 2, the caller of the loop is number 0.
// w0 = own number, x19 = crew, x27 = place
LOCAL Lwave
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    ldr w9, [x27, #JOB_ASLEEP]
    lsl w10, w0, #1
    add w10, w10, #1
    subs w20, w9, w10                   // so many from 2j + 1 on
    b.ls 1f
    bl _rt__worker_wake
    cbz x0, 1f
    cmp w20, #1
    b.eq 1f
    bl _rt__worker_wake
1:  ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// w0 = open places, w1 = number of this worker, x2 = generations it has seen, by place, w3 = 1: it was woken just
// now, x19 = crew, x20 = record of the thread -> x0 = 1: took part in a loop
INNER rt__jobs_help
    ENTER_10
    mov w21, w0
    mov w22, w1
    mov x23, x2
    mov w24, w3
1:  cbz w21, 8f
    rbit w9, w21
    clz w25, w9
    sub w9, w21, #1
    and w21, w21, w9
    JOB 27, w25, 9
    ldar x26, [x27]
    tbz x26, #0, 1b
    ldr x9, [x23, x25, lsl #3]
    cmp x9, x26
    b.eq 1b
    str x26, [x23, x25, lsl #3]
    add x28, x27, #JOB_LINES
    add x28, x28, x22, lsl #LINE_SHIFT
    mov w9, #1
    str w9, [x28, #LINE_IN]
    dmb ish
    YIELD_POINT
    ldr x9, [x27, #JOB_GATE]
    cmp x9, x26
    b.ne 6f
    // Inside: the fields do not change until we leave
    ldp w9, w10, [x27, #JOB_CREW]
    ON_SLOW_CORE 11, x12, x19
    cbz w11, 2f
    mov w12, #SLOW_UNITS
    mul w12, w9, w12
    cmp w10, w12
    b.lo 6f                             // one slow unit would hold up the end
2:  mov w26, w22
    ldp w10, w11, [x27, #JOB_DIRECT]    // and JOB_ASLEEP
    cbnz w10, 3f
    mov w10, #1
    add x12, x27, #JOB_DRAWN
    ldadd w10, w26, [x12]
    cmp w26, w9
    b.hs 6f                             // enough others are there
    cbz w24, 3f
    ldr w10, [x27, #JOB_WAVE]
    cbz w10, 3f
    sub w10, w9, w11                    // so many were awake; whoever was not has the lines behind theirs
    subs w0, w26, w10
    csinc w0, w0, wzr, gt
    bl Lwave
3:  str w26, [x20, #THREAD_SLOT]
    ADDRESS x0, Lwork
    mov w1, w26
    mov w2, #0
    bl Lguarded
    str wzr, [x20, #THREAD_SLOT]
    bl Lleave
    mov x0, #1
    LEAVE_10
    ret
6:  bl Lleave
    b 1b
8:  mov x0, #0
    LEAVE_10
    ret

// x28 = line with our number: we touch nothing of the loop any more
LOCAL Lleave
    add x0, x28, #LINE_IN
    swpal wzr, w9, [x0]
    tbnz w9, #1, 1f
    ret
1:  mov x1, #4
    mov w2, #0
    b _os_sync_wake_by_address_all

// In the child of a fork: helpers that were inside of a loop do not exist here and will never leave. Places nobody
// ever used stay untouched
INNER rt__jobs_forget
    ADDRESS x9, Ljobs
    mov w10, #PLACES
1:  ldr x11, [x9, #JOB_GATE]
    cbz x11, 3f
    add x11, x11, #1
    and x11, x11, #-2                   // closed
    str x11, [x9, #JOB_GATE]
    add x12, x9, #JOB_LINES
    mov w13, #WORKERS_MAX
2:  str wzr, [x12, #LINE_IN]
    add x12, x12, #1 << LINE_SHIFT
    subs w13, w13, #1
    b.ne 2b
3:  mov w12, #JOB_BYTES
    add x9, x9, x12
    subs w10, w10, #1
    b.ne 1b
    ret
