// What Windows does for tasks: starting threads, sleeping on a word, the counter of time, what it knows about the threads
// of the process. The only file for threads that names functions of the system; see windows.S.
#include "rt.inc"

#define STACK_BYTES 0x800000

#define TIMER_MS 15                     // Windows looks at the ends of sleeps every 15.6 milliseconds ...
#define TIMER_FINE 10000                // ... unless a program asks for more, here in units of 100 nanoseconds
#define SLEEP_MOST 0x7FFFFFFF           // milliseconds of one sleep; -1 would be without a limit
#define YIELD_LOOKS 16

ZEROS Lfine, 4, 2                       // 1 = the program has asked for short sleeps

TEXTS
Lno_stack:
    .asciz "fatal: the stack of a thread could not be prepared\n"
Lthreads_name:
    .short 'R', 'U', 'S', 'H', '_', 'T', 'H', 'R', 'E', 'A', 'D', 'S', 0

// ---- threads ---------------------------------------------------------------------------------------------

// edi = number for THREAD_INDEX -> eax = 0: a new thread runs rt__worker, 1 = the system has no more. Its record is made here and
// the memory of its stack is taken with the thread, so whatever is missing shows now and not when the thread runs
INNER rt__thread_start
    ENTER_5 32 + 16
    mov r12d, edi
    call rt__record_new
    test rax, rax
    jz 9f
    mov rbx, rax
    mov dword ptr [rbx + THREAD_POOL], 1
    mov [rbx + THREAD_INDEX], r12d
    xor ecx, ecx
    mov edx, STACK_BYTES
    lea r8, [rip + Lbegin]
    mov r9, rbx
    mov qword ptr [rsp + 32], 0         // the stack is memory from the start, not only addresses
    mov qword ptr [rsp + 40], 0
    WIN CreateThread
    test rax, rax
    jz 8f
    mov rcx, rax                        // nobody waits for its end in this way
    WIN CloseHandle
    xor eax, eax
    jmp 10f
8:  mov rdi, rbx
    mov esi, THREAD_BYTES
    call rt__unmap
9:  mov eax, 1
10: LEAVE_5 32 + 16
    ret

// Called by the system in the new thread: rcx = its record
LOCAL Lbegin
    ENTER
    push rcx
    sub rsp, 32 + 8
    cld
    mov rdi, rcx
    call rt__record_begin
    test eax, eax
    jz 1f
    mov rdi, [rbp - 8]
    call rt__worker
    mov rdi, [rbp - 8]
    call rt__record_end
    call rt__worker_gone
    xor ecx, ecx
    WIN ExitThread
1:  lea rdi, [rip + Lno_stack]
    call rt__fatal

// Another thread may have the core
INNER rt__yield
    ENTER
    sub rsp, 32
    WIN SwitchToThread
    leave
    ret

// -> eax = cores this process may use
INNER rt__cores_allowed
    ENTER
    sub rsp, 32 + 16
    WIN GetCurrentProcess
    mov rcx, rax
    lea rdx, [rsp + 32]
    lea r8, [rsp + 40]
    WIN GetProcessAffinityMask
    test eax, eax
    jz 1f
    popcnt rax, [rsp + 32]              // 0 = it has threads in several groups of cores
    leave
    ret
1:  leave
    ret

// -> eax = RUSH_THREADS of the environment, 0 = not set
INNER rt__threads_wanted
    ENTER
    sub rsp, 32 + 16
    lea rcx, [rip + Lthreads_name]
    lea rdx, [rsp + 32]
    mov r8d, 8
    WIN GetEnvironmentVariableW
    dec eax
    cmp eax, 6
    ja 3f                               // not set, or longer than any sensible number
    lea rcx, [rsp + 32]
    xor eax, eax
1:  movzx edx, word ptr [rcx]
    sub edx, '0'
    cmp edx, 9
    ja 2f
    lea eax, [rax + 4 * rax]
    lea eax, [rdx + 2 * rax]
    add rcx, 2
    jmp 1b
2:  leave
    ret
3:  xor eax, eax
    leave
    ret

// ---- time -----------------------------------------------------------------------------------------------

// -> rax = the counter of time. It goes CREW_FREQUENCY steps in a second
INNER rt__counter
    ENTER
    sub rsp, 32 + 16
    lea rcx, [rsp + 32]
    WIN QueryPerformanceCounter
    mov rax, [rsp + 32]
    leave
    ret

// -> rax = steps in a second
INNER rt__counter_rate
    ENTER
    sub rsp, 32 + 16
    lea rcx, [rsp + 32]
    WIN QueryPerformanceFrequency
    mov rax, [rsp + 32]
    leave
    ret

// ---- sleeping --------------------------------------------------------------------------------------------

// rdi = address of 32 bits, esi = value they had, rdx = nanoseconds, negative = no limit -> eax = 1: time is over,
// 0: something else happened. The last part of a millisecond is spent looking, the system knows no shorter sleep
INNER rt__sleep
    ENTER_5 32 + 16
    mov rbx, rdi
    mov [rsp + 32], esi
    test rdx, rdx
    js 6f
    cmp rdx, TIMER_MS * 1000000
    ja 1f
    call Lfine_timer
1:  mov rdi, rdx
    call rt__ticks
    mov r12, rax
    call rt__counter
    add r12, rax                        // the end
    jno 2f
    movabs r12, FOREVER
2:  call rt__counter
    mov r13, r12
    sub r13, rax
    jle 8f
    mov eax, 1000
    mul r13
    div qword ptr [rip + rt__crew + CREW_FREQUENCY]
    test rax, rax
    jz 4f
    mov ecx, SLEEP_MOST
    cmp rax, rcx
    cmova rax, rcx
    mov r9d, eax
    call 5f
    test eax, eax
    jz 2b                               // time is over, or almost
    jmp 7f
4:  mov ecx, YIELD_LOOKS
    mov eax, [rsp + 32]
3:  cmp [rbx], eax
    jne 7f
    pause
    dec ecx
    jnz 3b
    call rt__yield
    jmp 2b
    // Sleeps r9d milliseconds; the frame is that of the routine
5:  ENTER
    sub rsp, 32
    mov rcx, rbx
    lea rdx, [rsp + 32 + 16 + 32]
    mov r8d, 4
    WIN WaitOnAddress
    leave
    ret
6:  mov r9d, -1
    call 5b
7:  xor eax, eax
    jmp 9f
8:  mov eax, 1
9:  LEAVE_5 32 + 16
    ret

// Sleeps of a few milliseconds are asked for: from now on they end within one. It costs a little power, so only programs
// that need it do this. Keeps rdx
LOCAL Lfine_timer
    cmp dword ptr [rip + Lfine], 0
    je 1f
    ret
1:  ENTER
    push rdx
    sub rsp, 32 + 8
    mov dword ptr [rip + Lfine], 1
    mov ecx, TIMER_FINE
    mov edx, 1
    lea r8, [rsp + 32]
    WIN NtSetTimerResolution            // a failure means that sleeps last longer
    mov rdx, [rbp - 8]
    leave
    ret

// rdi = address: one thread that sleeps there goes on, or all of them. The address is only a name for the system, what it had may be gone
INNER rt__wake_one
    ENTER
    sub rsp, 32
    mov rcx, rdi
    WIN WakeByAddressSingle
    leave
    ret

INNER rt__wake_all
    ENTER
    sub rsp, 32
    mov rcx, rdi
    WIN WakeByAddressAll
    leave
    ret

// ---- the threads of the process ------------------------------------------------------------------------------

#define ASK_PROCESSES 5                 // SystemProcessInformation
#define TOO_SMALL 0xC0000004
#define LIST_FIRST 0x100000
#define LIST_MOST 0x4000000
#define PROCESS_NEXT 0                  // struct SYSTEM_PROCESS_INFORMATION, 32 bits
#define PROCESS_THREADS 4               // 32 bits
#define PROCESS_ID 80
#define PROCESS_BYTES 256               // behind it: its threads
#define THREAD_FACTS_ID 48              // struct SYSTEM_THREAD_INFORMATION
#define THREAD_FACTS_STATE 68           // 32 bits
#define THREAD_FACTS_REASON 72          // 32 bits
#define THREAD_FACTS_BYTES 80
#define STATE_WAITING 5
#define REASON_SUSPENDED 5

// -> eax = 1: all threads of the process but this one are blocked. The system has threads of its own in every process, for loading
// libraries and for its timers. They run nothing of ours, so it does not matter that they are not in our list
INNER rt__others_blocked
    ENTER_5 32 + 16
    xor r15d, r15d                      // the answer
    mov r12d, LIST_FIRST
1:  mov rdi, r12
    mov esi, PAGE_BYTES
    call rt__map
    test rax, rax
    jz 9f
    mov rbx, rax
    mov ecx, ASK_PROCESSES
    mov rdx, rbx
    mov r8d, r12d
    lea r9, [rsp + 32]
    WIN NtQuerySystemInformation
    test eax, eax
    jz 3f
    cmp eax, TOO_SMALL
    jne 8f
    mov rdi, rbx
    mov rsi, r12
    call rt__unmap
    add r12d, r12d
    cmp r12d, LIST_MOST
    jbe 1b
    jmp 9f
3:  WIN GetCurrentProcessId
    mov r13d, eax
    WIN GetCurrentThreadId
    mov rdx, rbx
4:  cmp [rdx + PROCESS_ID], r13
    je 5f
    mov ecx, [rdx + PROCESS_NEXT]
    add rdx, rcx
    test ecx, ecx
    jnz 4b
    jmp 8f
5:  mov ecx, [rdx + PROCESS_THREADS]
    add rdx, PROCESS_BYTES
6:  test ecx, ecx
    jz 7f
    cmp [rdx + THREAD_FACTS_ID], rax
    je 10f
    cmp dword ptr [rdx + THREAD_FACTS_STATE], STATE_WAITING
    jne 8f
    cmp dword ptr [rdx + THREAD_FACTS_REASON], REASON_SUSPENDED
    je 8f                               // somebody looks at the program with a debugger
10: add rdx, THREAD_FACTS_BYTES
    dec ecx
    jmp 6b
7:  mov r15d, 1
8:  mov rdi, rbx
    mov rsi, r12
    call rt__unmap
9:  mov eax, r15d
    LEAVE_5 32 + 16
    ret

// ---- stress -------------------------------------------------------------------------------------------------

#ifdef RT_STRESS
// Only in the build for stress tests (-DRT_STRESS): a random time passes. Keeps all registers and the flags
INNER rt__stress
    push rbp
    mov rbp, rsp
    pushfq
    push rax
    push rcx
    push rdx
    push r8
    push r9
    push r10
    push r11
    and rsp, -16
    sub rsp, 32
    cld
    rdtsc
    mov ecx, gs:[0x48]                  // number of the thread
    lea ecx, [rcx + 8 * rcx]
    xor eax, ecx
    movabs rcx, 0x9E3779B97F4A7C15
    imul rax, rcx
    mov rcx, rax
    shr rcx, 61
    jz 2f
    cmp ecx, 2
    ja 3f
    shr rax, 40
    and eax, 2047
1:  dec eax
    jg 1b
    jmp 3f
2:  WIN SwitchToThread
3:  lea rsp, [rbp - 64]
    pop r11
    pop r10
    pop r9
    pop r8
    pop rdx
    pop rcx
    pop rax
    popfq
    pop rbp
    ret
#endif
