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
//   helper: IN = 1;          mfence;  read GATE   -> changed: IN = 0 and nothing was touched
//   caller: GATE = closed;   mfence;  read all IN -> waits until each one is 0
//
// At least one of the two sees the write of the other; the writes are xchg, which is a fence as well. So when the caller goes
// on no helper is inside, and none will touch the place or the frame of the caller. GATE counts the loops of the place, odd = open.
//
// A unit is done exactly once: it leaves a range only with a compare-and-swap, and whoever took it does it before
// leaving. The caller looks through all ranges until they are empty. All cores count as equally fast here: what arm64/par.S does
// for efficiency cores is left out.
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
#define JOB_FPCR 64                     // 32 bits: how the pieces compute with floats, mxcsr
#define JOB_DIRECT 72                   // 32 bits each: 1 = each worker takes the line with its number
#define JOB_ASLEEP 76                   // workers that are wanted and sleep, + 1
#define JOB_SCOPE 80                    // scope of the caller
#define JOB_FAILED 128                  // line + (unit << 32), NONE = no piece has failed
#define JOB_WAVE 136                    // 32 bits: 1 = enough work for threads that sleep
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
#define END_PAUSES 4
#define FLUSH_BIT 62                    // of the grain: subnormal floats count as zero
#define MXCSR_FLUSH 0x8040              // those that come out, those that go in

ZEROS Ljobs, JOB_BYTES * PLACES, 7

// \out = address of the place with the number \place (64 bits), which is changed
.macro JOB out, place
    imul \place, \place, JOB_BYTES
    lea \out, [rip + Ljobs]
    add \out, \place
.endm

// \out = where a failure of the line with the number in \out is written, \job = place
.macro RECORD out, job
    imul \out, \out, TRAP_BYTES
    lea \out, [\out + \job + JOB_RECORDS]
.endm

// rt_par(fn, env, n, grain): fn(env, from, to) for pieces that together are 0..n, each from is a multiple of the
// grain. Bit 62 of the grain: subnormal floats count as zero while the pieces run
FUNC rt_par
    xor r8d, r8d
    jmp rt_par_on

// rt_par_regions(fn, env, n, grain, threads, regions, count): the same for rounds that take memory. `regions` is a row of
// `count` records, all zero; a piece sets bit 0 of REGION_TOTAL in those it uses, so they belong to no task, and the caller
// joins them behind the loop, in the order of the rounds. When a round fails nobody will: they end here, with the resources
// in them, then the failure goes on
#define AROUND_ARGS TASK_BYTES
#define AROUND_BYTES (TASK_BYTES + 48)
FUNC rt_par_regions
    test rdx, rdx
    jle 9f
    PROBE
    mov rax, [rsp + 8]                  // the seventh argument
    ENTER_5 AROUND_BYTES
    mov r12, r9
    mov r13, rax
    mov [rsp + AROUND_ARGS], rdi
    mov [rsp + AROUND_ARGS + 8], rsi
    mov [rsp + AROUND_ARGS + 16], rdx
    mov [rsp + AROUND_ARGS + 24], rcx
    mov [rsp + AROUND_ARGS + 32], r8
    xor eax, eax
    .irp i, 0, 1, 2, 3, 4, 5
    mov [rsp + 8 * \i], rax
    .endr
    mov rdi, rsp
    lea rsi, [rip + Laround]
    lea rdx, [rsp + AROUND_ARGS]
    call rt_run
    test eax, eax
    jnz 1f
    // What the rounds took from the region of the task they ran for: none, each piece has its own
    mov rdi, rsp
    call rt_region_free
    LEAVE_5 AROUND_BYTES
9:  ret
1:  test r13, r13
    jz 3f
    cmp qword ptr [r12 + REGION_TOTAL], 0
    je 2f
    mov rdi, r12
    call rt_region_free
2:  add r12, REGION_BYTES
    dec r13
    jmp 1b
3:  lea rdi, [rsp + TASK_TRAP]
    call rt_trap_pass
// rdi = the arguments
LOCAL Laround
    mov rax, rdi
    mov rdi, [rax]
    mov rsi, [rax + 8]
    mov rdx, [rax + 16]
    mov rcx, [rax + 24]
    mov r8, [rax + 32]
    jmp rt_par_on

#define PAR_THREADS 0
#define PAR_FPCR 8                      // 32 bits each: for the pieces, of the caller
#define PAR_FPCR_BACK 12
#define PAR_SCOPE 16
#define PAR_ROOM (PAR_SCOPE + SCOPE_BYTES)
// rt_par_on(fn, env, n, grain, threads): at most so many threads, the caller included; 0 = no limit
FUNC rt_par_on
    test rdx, rdx
    jle 1f
    PROBE
    ENTER_5 PAR_ROOM
    mov [rsp + PAR_THREADS], r8
    vstmxcsr [rsp + PAR_FPCR_BACK]
    mov eax, [rsp + PAR_FPCR_BACK]
    and eax, ~0x3F                      // without the notes about what has happened
    test rcx, rcx
    jns 5f
    mov ecx, 1
5:  btr rcx, FLUSH_BIT
    jnc 51f
    or eax, MXCSR_FLUSH
51: mov [rsp + PAR_FPCR], eax
    cmp rcx, 1
    adc rcx, 0                          // at least one
    mov r13, rdi
    mov r14, rsi
    mov r15, rdx
    cmp rdx, rcx
    jbe 3f
    mov rbx, rcx
    call rt__thread
    mov r12, rax
    mov rcx, rbx                        // grain
    lea rbx, [rip + rt__crew]
    mov eax, [rbx + CREW_LIMIT]
    mov r8, [rsp + PAR_THREADS]
    test r8, r8
    cmovle r8, rax
    cmp r8, rax
    cmova r8, rax                       // lines of the loop
    cmp dword ptr [r12 + THREAD_IN_PIECE], 0
    jne 3f
    cmp r8d, 1
    je 3f
    // A free place
    mov eax, [rbx + CREW_SLOTS]
4:  mov r9d, eax
    not r9d
    and r9d, (1 << PLACES) - 1
    jz 3f                               // more loops at the same time than places
    tzcnt r9d, r9d
    mov edx, eax
    bts edx, r9d
    lock cmpxchg [rbx + CREW_SLOTS], edx
    jne 4b
    mov rdi, r13
    mov rsi, r14
    mov rdx, r15
    mov r10d, [rsp + PAR_FPCR]
    call Lloop
    LEAVE_5 PAR_ROOM
1:  ret
    // Everything on this thread. The scope is there for the tasks that the rounds start: they have ended when the
    // loop has, as with several threads. A failure brings the old mode back with its run frame
3:  lea rdi, [rsp + PAR_SCOPE]
    movabs rsi, FOREVER
    call rt_scope_begin
    vldmxcsr [rsp + PAR_FPCR]
    mov rdi, r14
    xor esi, esi
    mov rdx, r15
    call r13
    vldmxcsr [rsp + PAR_FPCR_BACK]
    lea rdi, [rsp + PAR_SCOPE]
    call rt_scope_end
    LEAVE_5 PAR_ROOM
    ret

#define LOOP_LINES 0                    // 32 bits each: lines
#define LOOP_PLACE 4                    // number of the place
#define LOOP_WANTED 8                   // workers that sleep and are wanted
#define LOOP_FAILED 16                  // JOB_FAILED at the end
// rdi = function, rsi = environment, rdx = rounds, rcx = grain, r8 = lines, r9d = place, which is ours, r10d = mxcsr
// for the pieces, r12 = record of the thread, rbx = crew
LOCAL Lloop
    ENTER_5 32
    mov [rsp + LOOP_LINES], r8d
    mov [rsp + LOOP_PLACE], r9d
    JOB r13, r9
    mov [r13 + JOB_FPCR], r10d
    mov [r13 + JOB_FN], rdi
    mov [r13 + JOB_ENV], rsi
    mov [r13 + JOB_ROUNDS], rdx
    // Units: the grain, or as many grains as keep their number below 2^30
    lea rsi, [rdx - 1]
    mov rax, rsi
    xor edx, edx
    div rcx                             // units - 1
    mov r11, rax
    shr r11, UNITS_MAX_BITS
    jz 1f
    inc r11
    imul rcx, r11                       // not more than 2 * n: cannot overflow
    mov rax, rsi
    xor edx, edx
    div rcx
1:  lea r14d, [rax + 1]                 // units
    mov [r13 + JOB_UNIT], rcx
    mov [r13 + JOB_CREW], r8d
    mov [r13 + JOB_UNITS], r14d
    mov rax, [r12 + THREAD_TASK]
    mov [r13 + JOB_TASK], rax
    mov rax, [r12 + THREAD_SCOPE]
    mov [r13 + JOB_SCOPE], rax
    mov rax, [r12 + THREAD_USES]
    mov [r13 + JOB_USES], rax
    mov qword ptr [r13 + JOB_FAILED], NONE
    xor eax, eax
    cmp r14d, COARSE_UNITS
    setbe al
    mov [r13 + JOB_WAVE], eax
    // From now on nobody may count on the workers for something else
    lea ecx, [r8 - 1]
    mov rax, rcx
    neg rax
    lock xadd [rbx + CREW_IDLE], rax
    xor edx, edx
    sub eax, AWAKE_ZERO
    cmovle eax, edx                     // workers that wait for work
    cmp eax, ecx
    cmova eax, ecx
    sub ecx, eax                        // that many are wanted and sleep
    mov [rsp + LOOP_WANTED], ecx
    inc ecx
    mov [r13 + JOB_ASLEEP], ecx
    lea r9d, [rax + 1]                  // shares: for them and for us; the other lines begin empty
    cmp r9d, [rbx + CREW_LIMIT]
    sete dl
    mov [r13 + JOB_DIRECT], edx
    mov dword ptr [r13 + JOB_DRAWN], 1  // the first line is ours
    lea rdi, [r13 + JOB_LINES]
    xor esi, esi                        // number of the line
    xor r10d, r10d                      // first unit of the share
2:  inc esi
    mov eax, r14d                       // the last share ends with the last unit, behind it all are empty
    cmp esi, r9d
    jae 21f
    imul rax, rsi
    xor edx, edx
    div r9
21: mov rcx, rax
    shl rcx, 32
    or rcx, r10
    mov [rdi + LINE_RANGE], rcx
    add rdi, 1 << LINE_SHIFT
    mov r10d, eax
    cmp esi, r8d
    jb 2b
    inc qword ptr [r13 + JOB_GATE]      // open: whoever reads this value reads the fields above
    YIELD_POINT
    mov ecx, [rsp + LOOP_PLACE]
    mov eax, 1
    shl eax, cl
    lock or [rbx + CREW_JOBS], eax
    // Our own part. Not enough threads are awake: a few long units are reason enough to wake others
    cmp dword ptr [rsp + LOOP_WANTED], 0
    je 3f
    cmp r14d, COARSE_UNITS
    ja 3f
    xor edi, edi
    mov rsi, r13
    call Lwave
    mov dword ptr [rsp + LOOP_WANTED], 0
3:  xor esi, esi
    mov edx, [rsp + LOOP_WANTED]
    mov rdi, r13
    call Lguarded
    mov dword ptr [rsp + LOOP_WANTED], 0
    test eax, eax
    jnz 3b                              // units below the one that failed are still to be done
    // The end: nobody gets in any more, those inside are waited for
    mov eax, [rsp + LOOP_PLACE]
    lock btr [rbx + CREW_JOBS], eax
    lock inc qword ptr [r13 + JOB_GATE]
    YIELD_POINT
    mov r14d, [rbx + CREW_LIMIT]
    lea r15, [r13 + JOB_LINES]
5:  dec r14d
    jz 6f
    add r15, 1 << LINE_SHIFT
    cmp dword ptr [r15 + LINE_IN], 0
    je 5b
    call Lhelper_wait
    jmp 5b
6:  mov rax, [r13 + JOB_FAILED]
    mov [rsp + LOOP_FAILED], rax
    cmp rax, NONE
    je 10f
    mov esi, eax                        // the line
    RECORD rsi, r13
    TRAP_RECORD r14, r12                // before others may use the place
    mov rdi, r14
    mov ecx, TRAP_BYTES / 8
    rep movsq
10: mov eax, [rsp + LOOP_LINES]
    dec eax
    lock add [rbx + CREW_IDLE], rax
    mov eax, [rsp + LOOP_PLACE]
    lock btr [rbx + CREW_SLOTS], eax    // the place is free for others
    cmp qword ptr [rsp + LOOP_FAILED], NONE
    jne 11f
    LEAVE_5 32
    ret
    // The failure is ours now: the callers of the loop follow those inside of the piece
11: mov rdi, r14
    xor esi, esi
    mov rdx, rbp
    mov rcx, r12
    mov r8d, [r14 + TRAP_DEPTH]
    call rt__trace
    mov rdi, r12
    jmp rt__unwind

// rdi = place, esi = own line, edx = for Lwork -> eax = 1: a piece has failed, everybody knows it
LOCAL Lguarded
    ENTER
    push r13
    push r14
    mov r13, rdi
    mov r14d, esi
    mov ecx, edx
    mov edx, esi
    mov rsi, rdi
    mov r8d, r14d
    RECORD r8, r13
    lea rdi, [rip + Lwork]
    mov r9, [r13 + JOB_TASK]
    xor r10d, r10d
    mov r11, [r13 + JOB_SCOPE]
    call rt__guard
    test eax, eax
    jz 3f
    mov rcx, r14
    shl rcx, LINE_SHIFT
    mov ecx, [r13 + rcx + JOB_LINES + LINE_AT]
    shl rcx, 32
    or rcx, r14
    mov rax, [r13 + JOB_FAILED]
1:  cmp rcx, rax
    jae 2f
    lock cmpxchg [r13 + JOB_FAILED], rcx
    jne 1b
2:  mov eax, 1
3:  pop r14
    pop r13
    LEAVE
    ret

// r15 = line of a helper that is inside: returns when it has left
LOCAL Lhelper_wait
    ENTER
    push r14
    sub rsp, 8
    mov edi, END_SPIN_NS
    call rt__ticks
    mov r14, rax
    call rt__counter
    add r14, rax
1:  mov ecx, END_PAUSES
2:  cmp dword ptr [r15 + LINE_IN], 0
    je 4f
    pause
    dec ecx
    jnz 2b
    call rt__counter
    cmp rax, r14
    jl 1b
3:  mov eax, 1
    mov ecx, 3
    lock cmpxchg [r15 + LINE_IN], ecx   // whoever leaves sees that we sleep
    test eax, eax
    jz 4f
    YIELD_POINT
    lea rdi, [r15 + LINE_IN]
    mov esi, 3
    mov edx, WAITS_LOOP
    call rt__sleep_long
    jmp 3b
4:  add rsp, 8
    pop r14
    LEAVE
    ret

// ---- the work ------------------------------------------------------------------------------------------

#define WORK_START 0                    // of the counter
#define WORK_WORTH 8                    // steps that are worth waking somebody
#define WORK_DONE 16                    // units done so far
#define WORK_GROWS 24                   // 32 bits each: pieces of the caller grow while it finds out how long a unit takes
#define WORK_PIECE 28                   // units of the piece that runs
#define WORK_ROOM 32
// rdi = place, esi = own line, edx = not 0: the caller of the loop, and some workers sleep. Runs under rt__guard, which puts back
// what this changes in the record of the thread
LOCAL Lwork
    ENTER_5 WORK_ROOM
    mov r13, rdi
    mov r14d, esi
    mov r15d, edx
    call rt__thread
    mov dword ptr [rax + THREAD_IN_PIECE], 1
    mov rcx, [r13 + JOB_USES]
    mov [rax + THREAD_USES], rcx
    vldmxcsr [r13 + JOB_FPCR]
    lea rbx, [rip + rt__crew]
    mov r12, r14
    shl r12, LINE_SHIFT
    lea r12, [r13 + r12 + JOB_LINES]
    test r15d, r15d
    jz 1f
    mov edi, WORTH_NS
    call rt__ticks
    mov [rsp + WORK_WORTH], rax
    call rt__counter
    mov [rsp + WORK_START], rax
    mov qword ptr [rsp + WORK_DONE], 0
    mov dword ptr [rsp + WORK_GROWS], 1
1:  mov r8d, [r13 + JOB_FAILED + 4]
    mov rax, [r12 + LINE_RANGE]
2:  mov r9, rax
    shr r9, 32
    mov r10d, eax                       // from
    sub r9d, r10d
    jbe 5f
    cmp r10d, r8d
    ja 5f                               // all of it is above a failure: forgotten
    shr r9d, 3                          // an eighth
    cmp r9d, 1
    adc r9d, 0
    test r15d, r15d
    jz 4f
    cmp r9d, [rsp + WORK_GROWS]
    cmova r9d, [rsp + WORK_GROWS]
4:  lea rdx, [rax + r9]                 // from + piece: the upper half does not change
    lock cmpxchg [r12 + LINE_RANGE], rdx
    jne 2b
    // The piece from r10d, r9d units
    mov [r12 + LINE_AT], r10d
    mov [rsp + WORK_PIECE], r9d
    mov rcx, [r13 + JOB_UNIT]
    mov rsi, r10
    imul rsi, rcx
    lea rdx, [r10 + r9]
    imul rdx, rcx
    cmp rdx, [r13 + JOB_ROUNDS]
    cmova rdx, [r13 + JOB_ROUNDS]
    mov rdi, [r13 + JOB_ENV]
    call [r13 + JOB_FN]
    test r15d, r15d
    jz 1b
    // Is the rest worth waking somebody? It is assumed to cost as much as what is done
    mov eax, [rsp + WORK_PIECE]
    add [rsp + WORK_DONE], rax
    mov eax, [rsp + WORK_GROWS]
    add eax, eax
    js 41f
    mov [rsp + WORK_GROWS], eax
41: call rt__counter
    sub rax, [rsp + WORK_START]
    mov ecx, [r13 + JOB_UNITS]
    sub rcx, [rsp + WORK_DONE]
    imul rax, rcx                       // steps * units: below 2^64 for a century
    mov rcx, [rsp + WORK_WORTH]
    imul rcx, [rsp + WORK_DONE]
    cmp rax, rcx
    jb 1b
    mov dword ptr [r13 + JOB_WAVE], 1
    xor edi, edi
    mov rsi, r13
    call Lwave
    xor r15d, r15d
    jmp 1b
    // The range is empty. Another one, beginning with the next line
5:  call Lsteal
    test eax, eax
    jnz 1b
    LEAVE_5 WORK_ROOM
    ret

// r13 = place, r14d = own line, r12 = its address: takes the back half of another range
// -> eax = 0: there is none. Changes what any routine may change
LOCAL Lsteal
    mov r9d, [r13 + JOB_CREW]
    mov r10d, r14d                      // line
    mov r11d, r9d                       // lines to look at, the own one at last
1:  dec r11d
    jz 4f
    inc r10d
    cmp r10d, r9d
    jb 11f
    xor r10d, r10d
11: mov rdi, r10
    shl rdi, LINE_SHIFT
    lea rdi, [r13 + rdi + JOB_LINES]
    mov rax, [rdi + LINE_RANGE]
2:  mov r8, rax
    shr r8, 32                          // to
    mov ecx, r8d
    sub ecx, eax                        // units in it
    jbe 1b
    inc ecx
    shr ecx, 1
    mov edx, r8d
    sub edx, ecx                        // the range ends there from now on
    mov esi, edx
    shl rdx, 32
    mov ecx, eax
    or rdx, rcx
    lock cmpxchg [rdi + LINE_RANGE], rdx
    jne 2b
    // Ours. Nobody writes an empty range but its owner, so a store is enough; others may take from it at once
    shl r8, 32
    or r8, rsi
    mov [r12 + LINE_RANGE], r8
    mov eax, 1
    ret
4:  xor eax, eax
    ret

// Those that sleep are woken like a tree: number j wakes 2j + 1 and 2j + 2, the caller of the loop is number 0.
// edi = own number, rsi = place, rbx = crew
LOCAL Lwave
    ENTER
    push r14
    sub rsp, 8
    mov r14d, [rsi + JOB_ASLEEP]
    lea eax, [rdi + rdi + 1]
    sub r14d, eax                       // so many from 2j + 1 on
    jbe 1f
    call rt__worker_wake
    test eax, eax
    jz 1f
    cmp r14d, 1
    je 1f
    call rt__worker_wake
1:  add rsp, 8
    pop r14
    LEAVE
    ret

// ---- helpers ------------------------------------------------------------------------------------------------

#define HELP_OPEN 0                     // 32 bits each: the arguments
#define HELP_NUMBER 4
#define HELP_WOKEN 8
#define HELP_SEEN 16
// edi = open places, esi = number of this worker, rdx = generations it has seen, by place, ecx = 1: it was woken just
// now, rbx = crew, r12 = record of the thread -> eax = 1: took part in a loop
INNER rt__jobs_help
    ENTER_5 32
    mov [rsp + HELP_OPEN], edi
    mov [rsp + HELP_NUMBER], esi
    mov [rsp + HELP_WOKEN], ecx
    mov [rsp + HELP_SEEN], rdx
1:  mov eax, [rsp + HELP_OPEN]
    test eax, eax
    jz 8f
    tzcnt ecx, eax
    lea edx, [rax - 1]
    and eax, edx
    mov [rsp + HELP_OPEN], eax
    mov rdx, [rsp + HELP_SEEN]
    lea rdx, [rdx + 8 * rcx]
    JOB r13, rcx
    mov rax, [r13 + JOB_GATE]
    test al, 1
    jz 1b
    cmp [rdx], rax
    je 1b
    mov [rdx], rax
    mov r14d, [rsp + HELP_NUMBER]
    mov r15, r14
    shl r14, LINE_SHIFT
    lea r14, [r13 + r14 + JOB_LINES]
    mov ecx, 1
    xchg [r14 + LINE_IN], ecx
    YIELD_POINT
    cmp [r13 + JOB_GATE], rax
    jne 6f
    // Inside: the fields do not change until we leave
    cmp dword ptr [r13 + JOB_DIRECT], 0
    jne 3f
    mov r15d, 1
    lock xadd [r13 + JOB_DRAWN], r15d
    mov eax, [r13 + JOB_CREW]
    cmp r15d, eax
    jae 6f                              // enough others are there
    cmp dword ptr [rsp + HELP_WOKEN], 0
    je 3f
    cmp dword ptr [r13 + JOB_WAVE], 0
    je 3f
    sub eax, [r13 + JOB_ASLEEP]         // so many were awake; whoever was not has the lines behind theirs
    mov edi, r15d
    sub edi, eax
    mov eax, 1
    cmovle edi, eax
    mov rsi, r13
    call Lwave
3:  mov [r12 + THREAD_SLOT], r15d
    mov rdi, r13
    mov esi, r15d
    xor edx, edx
    call Lguarded
    mov dword ptr [r12 + THREAD_SLOT], 0
    call Lleave
    mov eax, 1
    LEAVE_5 32
    ret
6:  call Lleave
    jmp 1b
8:  xor eax, eax
    LEAVE_5 32
    ret

// r14 = line with our number: we touch nothing of the loop any more
LOCAL Lleave
    lea rdi, [r14 + LINE_IN]
    xor eax, eax
    xchg [rdi], eax
    test eax, 2
    jnz rt__wake_all
    ret
