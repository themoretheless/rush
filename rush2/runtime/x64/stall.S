// When nobody can go on: every task waits for another one. The program ends with a message that says who
// waits where, instead of hanging for ever.
//
// A thread that sleeps without a limit says so in its record and counts itself in WAITING, until it has come
// back. Workers that sleep because there is nothing to do are counted in IDLE and EXTRA. Whoever goes to sleep changes
// its counter first (with lock) and then adds up all counters; so the last one to sleep sees that they
// cover every thread. That one sleeps with a limit, and when nothing has happened for a second it looks closely:
//
//   1. the system says of each other thread of the process that it is blocked. One that was woken and has not run yet is not;
//   2. none of the words somebody waits for has changed;
//   3. the counters still cover every thread.
//
// Together: no other thread will ever execute an instruction again, unless a thread that does not exist yet
// comes from outside. A program that hands functions to other libraries, which may call them on threads of
// their own at any time, says so with rt_stalls(0). Windows itself has some threads in every process; they are blocked
// too and wake nobody here.
//
// Nothing here costs anything while there is work: all of it stands in front of or behind a call of the system.
#include "rt.inc"

#define LOOK_FIRST_NS 1000000000        // after so much silence we look for the first time
#define LOOK_LAST_BITS 36               // the pauses get twice as long up to about a minute
#define TEB_THREAD 0x48                 // number of the thread, in its block

ZEROS Lsilent, 4, 2                     // 1 = the program does not want to be ended
ZEROS Lreported, 4, 2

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
    xor eax, eax
    test rdi, rdi
    setz al
    mov [rip + Lsilent], eax
    ret

// rdi = address of 32 bits, esi = value they had, rdx = the task that will change them, WAITS_LOOP = the helpers of a
// parallel loop, WAITS_TASKS = tasks of the scope, 0 = somebody. Sleeps until the word changes, somebody wakes the
// thread or nothing at all happens
INNER rt__sleep_long
    ENTER_5
    mov r13, rdi
    mov r14d, esi
    mov r15, rdx
    call rt__thread
    mov r12, rax
    mov [r12 + THREAD_FOR], r15
    mov [r12 + THREAD_FRAME], rbp
    mov [r12 + THREAD_EXPECTS], r14
    mov [r12 + THREAD_ASLEEP], r13
    lea rbx, [rip + rt__crew]
    lock inc dword ptr [rbx + CREW_WAITING]
    YIELD_POINT
    mov rdi, r13
    mov esi, r14d
    call rt__sleep_watching
    lock dec dword ptr [rbx + CREW_WAITING]
    mov qword ptr [r12 + THREAD_ASLEEP], 0
    LEAVE_5
    ret

// rdi = address of 32 bits, esi = value they had: sleeps without a limit. The thread is counted already
INNER rt__sleep_watching
    ENTER_5
    mov r13, rdi
    mov r14d, esi
    mov r15d, LOOK_FIRST_NS
1:  call Lall_asleep
    mov rdx, -1                         // no limit
    cmovnz rdx, r15
    mov rdi, r13
    mov esi, r14d
    call rt__sleep
    cmp eax, 1
    jne 2f
    call rt__stall_look
    // Two threads whose limits end at the same tick of the clock would find each other awake every time: so each adds
    // something of its own, up to a quarter of a second
    mov eax, gs:[TEB_THREAD]
    movabs rcx, 0x9E3779B97F4A7C15
    imul rax, rcx
    shr rax, 64 - 28
    lea rax, [rax + 2 * r15]
    mov rcx, rax
    shr rcx, LOOK_LAST_BITS
    cmovz r15, rax
    jmp 1b
2:  LEAVE_5
    ret

// -> nz: somebody waits, and nobody runs as far as the counters tell. Changes rax, rcx
LOCAL Lall_asleep
    lea rcx, [rip + rt__crew]
    mov eax, [rcx + CREW_WAITING]
    test eax, eax
    jz 1f
    add eax, [rcx + CREW_IDLE + 4]      // the upper halves count those that sleep
    add eax, [rcx + CREW_EXTRA + 4]
    cmp eax, [rip + rt__threads + THREADS_COUNT]
    setae al
    test al, al
1:  ret

// Nothing has happened for a while: ends the process if nothing can happen any more
INNER rt__stall_look
    ENTER
    call Lall_asleep
    jz 1f
    cmp dword ptr [rip + Lsilent], 0
    jne 1f
    call rt__others_blocked
    test eax, eax
    jz 1f
    call Lwords_same
    test eax, eax
    jz 1f
    call Lall_asleep
    jnz Lreport
1:  LEAVE
    ret

// All other threads are blocked, so their stacks and the words they wait for stay as they are
// -> eax = 1: no word has changed since its thread looked at it
LOCAL Lwords_same
    PROBE
    ENTER_5
    LOCK_THREADS
    mov ebx, 1
    mov rax, [r13 + THREADS_ALL]
1:  test rax, rax
    jz 3f
    mov rcx, [rax + THREAD_ASLEEP]
    test rcx, rcx
    jz 2f
    mov ecx, [rcx]
    cmp ecx, [rax + THREAD_EXPECTS]
    je 2f
    xor ebx, ebx
2:  mov rax, [rax + THREAD_NEXT]
    jmp 1b
3:  UNLOCK_THREADS
    mov eax, ebx
    LEAVE_5
    ret

// ---- the message --------------------------------------------------------------------------------------------

// Does not return
Lreport:
    mov eax, 1
    xchg [rip + Lreported], eax
    test eax, eax
    jnz 8f                              // another thread has seen it as well
    call rt_flush
    lea rdi, [rip + Lt_head]
    call rt__length
    mov rsi, rax
    call rt_err
    xor ebx, ebx
1:  inc ebx
    mov edi, ebx
    call Lnumbered
    test rax, rax
    jz 2f
    mov edi, ebx
    mov rsi, rax
    call Lsay_waiter
    jmp 1b
2:  call rt__files_end
    mov edi, FAILED_STATUS
    call rt__end
8:  lea rdi, [rip + Lreported]          // it stays 1 until the end
    mov esi, 1
    mov rdx, -1
    call rt__sleep
    jmp 8b

// edi = number from 1 -> rax = record of that waiting thread, 0 = there are not so many. The oldest record is number 1:
// in a program that rt_start began this is the main thread. The list has the newest one in front. Changes rcx
LOCAL Lnumbered
    mov rax, [rip + rt__threads + THREADS_ALL]
    xor ecx, ecx
1:  test rax, rax
    jz 3f
    cmp qword ptr [rax + THREAD_ASLEEP], 0
    je 2f
    inc ecx
2:  mov rax, [rax + THREAD_NEXT]
    jmp 1b
3:  sub ecx, edi                        // so many stand in front of it
    jb 7f
    mov rax, [rip + rt__threads + THREADS_ALL]
4:  test rax, rax                       // a sleeper may have woken between the two walks
    jz 7f
    cmp qword ptr [rax + THREAD_ASLEEP], 0
    je 6f
    dec ecx
    js 7f
6:  mov rax, [rax + THREAD_NEXT]
    jmp 4b
7:  ret

// rdi = task -> eax = number of the waiting thread that has it on its stack, 0 = none
LOCAL Lnumber_of
    ENTER_5
    mov r12, rdi
    xor r13d, r13d
1:  inc r13d
    mov edi, r13d
    call Lnumbered
    test rax, rax
    jz 4f
    mov rcx, [rax + THREAD_RUN]
    mov rdx, [rax + THREAD_TASK]
2:  cmp rdx, r12
    je 3f
    test rcx, rcx
    jz 1b
    mov rdx, [rcx + RUN_TASK]
    mov rcx, [rcx + RUN_PREV]
    jmp 2b
3:  mov eax, r13d
4:  LEAVE_5
    ret

// edi = number, rsi = record of the thread: "task 2 waits for task 1", the place and the callers
LOCAL Lsay_waiter
    ENTER_5 TRAP_BYTES
    mov ebx, edi
    mov r12, rsi
    xor eax, eax
    mov dword ptr [rsp + TRAP_KIND], KIND_OTHER
    mov dword ptr [rsp + TRAP_FORMS], FORMS_PLAIN
    mov [rsp + TRAP_SITE], rax
    mov [rsp + TRAP_PC], rax
    lea r13, [rsp + TRAP_TEXT]          // where the text goes on
    lea rsi, [rip + Lt_task]
    call Lappend
    mov edi, ebx
    call Lappend_number
    mov r14, [r12 + THREAD_FOR]
    lea rsi, [rip + Lt_waits]
    test r14, r14
    jz 2f
    lea rsi, [rip + Lt_for_loop]
    cmp r14, WAITS_LOOP
    je 2f
    lea rsi, [rip + Lt_for_tasks]
    cmp r14, WAITS_TASKS
    je 2f
    mov rdi, r14
    call Lnumber_of
    mov r14d, eax
    lea rsi, [rip + Lt_for_other]
    test eax, eax
    jz 2f
    lea rsi, [rip + Lt_for_task]
    call Lappend
    mov edi, r14d
    call Lappend_number
    jmp 3f
2:  call Lappend
3:  lea rax, [rsp + TRAP_TEXT]
    sub r13, rax
    mov [rsp + TRAP_TEXT_BYTES], r13d
    mov rdi, rsp
    xor esi, esi
    mov rdx, [r12 + THREAD_FRAME]
    mov rcx, r12
    xor r8d, r8d
    call rt__trace
    mov rdi, rsp
    call rt__trap_print
    LEAVE_5 TRAP_BYTES
    ret

// rsi = C string, r13 = where it goes. The texts above and two numbers are far shorter than TRAP_TEXT_MAX
LOCAL Lappend
1:  mov al, [rsi]
    test al, al
    jz 2f
    mov [r13], al
    inc rsi
    inc r13
    jmp 1b
2:  ret

// edi = number, r13 = where it goes
LOCAL Lappend_number
    ENTER
    sub rsp, 32
    mov rsi, rsp
    call rt__digits
    mov rsi, rax
    mov rcx, rdx
    mov rdi, r13
    rep movsb
    mov r13, rdi
    leave
    ret
