// The record of a thread.
//
// A thread gets a record when it calls the runtime for the first time: its cache of chunks, its regions, its stacks. The
// address stands in a slot of the block of the thread and is read directly (macro THREAD), because it is needed at every new
// chunk. The record of a thread of the pool is made by who starts it (windows_threads.S).
//
// Only threads of the pool give their record back when they end. The main thread ends with the process, and nobody else starts
// threads that call this program.
#include "rt.inc"

ZEROS_SHARED rt__key, 8, 3
ZEROS_SHARED rt__secret, 8, 3
ZEROS_SHARED rt__machine, MACHINE_BYTES, 3
ZEROS_SHARED rt__threads, THREADS_BYTES, 3
ZEROS Lonce, 4, 2                       // a lock

TEXTS
Lno_entropy:
    .asciz "fatal: the system gives no random numbers\n"
Lno_support:
    .asciz "fatal: this version of the system is not supported\n"
Lno_thread:
    .asciz "fatal: no memory for the record of a thread\n"
Ldamaged_text:
    .asciz "fatal: the memory of a region was overwritten or used after its end\n"

// ---- the end of all things ------------------------------------------------------------------

#define FATAL_STATUS 134                // as shells show a program that gave up

// Something wrote where it must not: nothing in this process can be believed any more
INNER rt__damaged
    lea rdi, [rip + Ldamaged_text]
    jmp rt__fatal

// rdi = a line: it is written and the process ends at once. May be jumped to with any stack
INNER rt__fatal
    ENTER
    and rsp, -16
    mov rbx, rdi
    call rt__length
    mov rdx, rax
    mov rsi, rbx
    mov edi, 2
    call rt__write
    mov edi, FATAL_STATUS
    call rt__end

// ---- records --------------------------------------------------------------------------------------

// Runs once in a process, before the first record is made. The lock Lonce is held
INNER rt__setup
    ENTER
    lea rdi, [rip + rt__secret]
    mov esi, 8
    call rt__entropy
    test eax, eax
    jnz 8f
    call rt__machine_facts
    call rt__memory_setup
    call rt__pool_setup
    call rt__faults_setup
    call rt__key_new
    test rax, rax
    jz 9f
    mov [rip + rt__key], rax            // threads that miss it wait for the lock
    pop rbp
    ret
8:  lea rdi, [rip + Lno_entropy]
    jmp rt__fatal
9:  lea rdi, [rip + Lno_support]
    jmp rt__fatal

// -> rax = record of this thread
INNER rt__thread
    THREAD rax, 1f
    ret
1:  ENTER_5
    lea rdi, [rip + Lonce]
    call rt__lock_take
    cmp qword ptr [rip + rt__key], 0
    jne 2f
    call rt__setup
2:  lea rdi, [rip + Lonce]
    call rt__lock_give
    call rt__record_new
    test rax, rax
    jz 9f
    mov rbx, rax
    mov rdi, rax
    call rt__record_begin
    test eax, eax
    jz 8f
    mov rax, rbx
    LEAVE_5
    ret
8:  lea rdi, [rip + Lno_support]
    jmp rt__fatal
9:  lea rdi, [rip + Lno_thread]
    jmp rt__fatal

// -> rax = record for a thread that may not exist yet, 0 = no memory
INNER rt__record_new
    ENTER
    push rbx
    sub rsp, 8
    mov edi, THREAD_BYTES
    mov esi, PAGE_BYTES
    call rt__map
    mov rbx, rax
    test rax, rax
    jz 2f
    mov rdi, rax
    call rt__rescue_guard
    test eax, eax
    jz 1f
    mov qword ptr [rbx + THREAD_CHAIN + 8], -1 // every region comes before the end of the list
    lea rax, [rbx + THREAD_ROOT]
    mov [rbx + THREAD_SCOPE], rax
    movabs rcx, FOREVER
    mov [rax + SCOPE_DEADLINE], rcx
    lea rax, [rip + rt__queues]
    mov [rbx + THREAD_QUEUE], rax
    mov rdi, rbx
    call rt__cache_init
    jmp 2f
1:  mov rdi, rbx
    mov esi, THREAD_BYTES
    call rt__unmap
    xor ebx, ebx
2:  mov rax, rbx
    mov rbx, [rbp - 8]
    leave
    ret

// rdi = record: it is that of this thread from now on -> eax = 0: the system does not want the stack as we need it
INNER rt__record_begin
    ENTER_5
    mov rbx, rdi
    call rt__stack_prepare
    test eax, eax
    jz 2f
    LOCK_THREADS
    mov rax, [r13 + THREADS_ALL]
    mov [rbx + THREAD_NEXT], rax
    test rax, rax
    jz 1f
    mov [rax + THREAD_PREV], rbx
1:  mov [r13 + THREADS_ALL], rbx
    inc dword ptr [r13 + THREADS_COUNT]
    UNLOCK_THREADS
    mov rcx, [rip + rt__key]
    mov gs:[rcx], rbx
    mov eax, 1
2:  LEAVE_5
    ret

// rdi = record of this thread, which ends: gives back everything it has. The runtime is not called on it any more
INNER rt__record_end
    ENTER_5
    mov rbx, rdi
    call rt__cache_flush
    mov rcx, [rip + rt__key]
    mov qword ptr gs:[rcx], 0
    LOCK_THREADS
    mov rax, [rbx + THREAD_NEXT]
    mov rcx, [rbx + THREAD_PREV]
    test rax, rax
    jz 1f
    mov [rax + THREAD_PREV], rcx
1:  test rcx, rcx
    jz 2f
    mov [rcx + THREAD_NEXT], rax
    jmp 3f
2:  mov [r13 + THREADS_ALL], rax
3:  dec dword ptr [r13 + THREADS_COUNT]
    UNLOCK_THREADS
    mov rdi, rbx
    mov esi, THREAD_BYTES
    call rt__unmap
    LEAVE_5
    ret

// -> rax = bytes of the free chunks all threads keep
INNER rt__cached
    ENTER_5
    xor r13d, r13d
    lea rbx, [rip + rt__threads]
    mov rdi, rbx
    call rt__lock_take
    mov r12, [rbx + THREADS_ALL]
1:  test r12, r12
    jz 2f
    mov rdi, r12
    call rt__cached_bytes
    add r13, rax
    mov r12, [r12 + THREAD_NEXT]
    jmp 1b
2:  mov rdi, rbx
    call rt__lock_give
    mov rax, r13
    LEAVE_5
    ret
