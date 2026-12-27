// Shared values: the lock in front of what a Mutex, a Channel, a Once or a static holds. Either one task changes the
// value, or any number of tasks read it.
//
// SHARED_LOCK holds the state. SHARED_NOTIFY and SHARED_PHASE are two words to sleep on that only count upwards, the first
// for writers, the second for readers.
//
//   WRITER    somebody changes the value
//   FAILED    a task has failed while it changed the value, nobody may use it before rt_lock_reset
//   READER    10 bits: how many read it
//   READERS   10 bits: how many readers wait. New ones do not pass them, unless they have looked a second time
//   WRITERS   10 bits: how many writers wait. New readers stay outside, so writers get their turn
//
// This is not the state of arm64/lock.S, which has one flag for all that wait: there the one who hands over needs to hear
// from the system whether somebody was woken. Windows does not tell. So here everybody who waits is counted until he is
// inside or gives up, and nobody has to know who sleeps.
//
// To wait:       count yourself;  n = the word;  look at the lock again;  sleep while word == n
// To hand over:  word += 1;  wake
//
// Every step on the lock is an operation with lock. If n is the new value of the word, the look at the lock behind it sees
// that it was free; if it is the old one, the sleep ends at once or by the call that wakes. So nobody misses the end.
//
// Whoever leaves the lock free while somebody is counted hands it over (Lhand): after a writer to all readers, after the
// last reader to one writer. One that has slept may pass those that wait, so the readers that were woken get in before the
// next writer. When somebody else was faster, he hands over at his end. After a failure all are woken, and each of them fails.
//
// At most 1023 threads can be counted: EXTRA_MAX in pool.S. A model of these steps was run through every order for up to five
// threads.
//
// What a thread holds: values it has locked alone form a list, newest first, from THREAD_HELD through SHARED_NEXT; those it
// reads stand in a short table, since a value with many readers has no place for their links. A run frame begins anew
// with both: what fails under it gives back what it has locked itself. A value it may have changed is marked.
#include "rt.inc"

#define WRITER 0x80000000
#define FAILED 0x40000000
#define FAILED_BIT 30
#define READER 1
#define READER_ALL 0x3FF
#define READERS (1 << 10)
#define READERS_ALL (0x3FF << 10)
#define WRITERS (1 << 20)
#define WRITERS_ALL (0x3FF << 20)
#define WAITING (READERS_ALL | WRITERS_ALL)
#define INSIDE (WRITER | READER_ALL)    // the lock is free when none of these is set

#define SPIN_NS 20000                   // locks are usually held much shorter than this
#define SPIN_PAUSES 8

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
    THREAD r8, 1f
    cmp qword ptr [rip + rt__tasks + TASKS_UNLOCK], 0
    je 1f
    xor eax, eax
    mov ecx, WRITER
    lock cmpxchg [rdi], ecx
    jne 1f
    mov rax, [r8 + THREAD_HELD]
    mov [rdi + SHARED_NEXT], rax
    mov [rdi + SHARED_HOLDER], r8
    mov [r8 + THREAD_HELD], rdi
    ret
1:  PROBE
    xor esi, esi
    jmp Lwrite

// rt_lock_reset(value): the same, also when a task has failed with it. The region of the value is empty afterwards, its
// resources are closed, the mark is gone: the caller makes a new value
FUNC rt_lock_reset
    PROBE
    ENTER
    push rdi
    sub rsp, 8
    mov esi, 1
    call Lwrite
    mov rdi, [rbp - 8]
    add rdi, SHARED_REGION
    call rt_region_reset
    mov rdi, [rbp - 8]
    lock and dword ptr [rdi], ~FAILED
    leave
    ret

#define WRITE_RESET 0                   // 32 bits each: the argument
#define WRITE_COUNTED 4                 // WRITERS once this thread is counted
// rdi = value, esi = 1: a mark does not matter. Waits and takes the lock
INNER rt__lock_write
Lwrite:
    ENTER_5 16
    mov r13, rdi
    mov [rsp + WRITE_RESET], esi
    mov dword ptr [rsp + WRITE_COUNTED], 0
    call Lmine                          // r12 = record of this thread
1:  call Lspin_end
2:  mov eax, [r13]
    bt eax, FAILED_BIT
    jnc 3f
    cmp dword ptr [rsp + WRITE_RESET], 0
    je 8f
3:  test eax, INSIDE
    jnz 4f
    mov ecx, eax
    sub ecx, [rsp + WRITE_COUNTED]
    or ecx, WRITER
    lock cmpxchg [r13], ecx
    jne 2b
    mov rax, [r12 + THREAD_HELD]
    mov [r13 + SHARED_NEXT], rax
    mov [r13 + SHARED_HOLDER], r12
    mov [r12 + THREAD_HELD], r13
    LEAVE_5 16
    ret
    // Readers come and go, there may always be one inside: new ones have to wait from now on
4:  cmp dword ptr [rsp + WRITE_COUNTED], 0
    jne 5f
    test eax, WRITER
    jnz 5f
    call 7f
    jmp 2b
5:  call Lspin
    jl 2b
    cmp dword ptr [rsp + WRITE_COUNTED], 0
    jne 6f
    call 7f
6:  YIELD_POINT
    mov r14d, [r13 + SHARED_NOTIFY]
    YIELD_POINT
    mov eax, [r13]
    test eax, INSIDE
    jz 2b
    bt eax, FAILED_BIT
    jnc 61f
    cmp dword ptr [rsp + WRITE_RESET], 0
    je 2b
61: lea rdi, [r13 + SHARED_NOTIFY]
    call Lsleep
    jmp 1b
    // One more writer that waits
7:  lock add dword ptr [r13], WRITERS
    mov dword ptr [rsp + 8 + WRITE_COUNTED], WRITERS
    ret
    // Nobody may use the value. Whoever was counted is not any more
8:  mov ecx, [rsp + WRITE_COUNTED]
    lock sub [r13], ecx
    jmp Lhalf

// rt_lock_read(value): waits until nobody changes the value. Others may read it at the same time. The task fails like in rt_lock
#define READ_COUNTED 0                  // 32 bits each: READERS once this thread is counted
#define READ_SLEPT 4                    // 1 = it has slept
FUNC rt_lock_read
    THREAD r8, 2f
    cmp byte ptr [r8 + THREAD_READS], 0
    jne 2f                              // is this one among them?
    cmp qword ptr [rip + rt__tasks + TASKS_UNLOCK], 0
    je 2f
    mov eax, [rdi]
1:  test eax, ~READER_ALL
    jnz 2f
    lea ecx, [rax + READER]
    lock cmpxchg [rdi], ecx
    jne 1b
    mov [r8 + THREAD_READ_VALUES], rdi
    mov byte ptr [r8 + THREAD_READS], 1
    ret
2:  PROBE
    ENTER_5 16
    mov r13, rdi
    mov qword ptr [rsp], 0
    call Lmine                          // r12 = record of this thread
    cmp byte ptr [r12 + THREAD_READS], READS_MAX
    jae 9f
3:  call Lspin_end
4:  mov eax, [r13]
    bt eax, FAILED_BIT
    jc 8f
    test eax, WRITER
    jnz 6f
    test eax, WRITERS_ALL
    jz 5f
    cmp dword ptr [rsp + READ_SLEPT], 0
    jne 5f
    cmp dword ptr [rsp + READ_COUNTED], 0
    je 6f
    test eax, READER_ALL
    jnz 6f                              // the last one of them wakes a writer, which goes first
5:  mov ecx, eax
    sub ecx, [rsp + READ_COUNTED]
    add ecx, READER
    lock cmpxchg [r13], ecx
    jne 4b
    movzx eax, byte ptr [r12 + THREAD_READS]
    mov [r12 + 8 * rax + THREAD_READ_VALUES], r13
    inc eax
    mov [r12 + THREAD_READS], al
    LEAVE_5 16
    ret
6:  call Lspin
    jl 4b
    cmp dword ptr [rsp + READ_COUNTED], 0
    jne 7f
    lock add dword ptr [r13], READERS
    mov dword ptr [rsp + READ_COUNTED], READERS
7:  YIELD_POINT
    mov r14d, [r13 + SHARED_PHASE]
    YIELD_POINT
    mov eax, [r13]
    bt eax, FAILED_BIT
    jc 4b
    test eax, WRITER
    jnz 71f
    cmp dword ptr [rsp + READ_SLEPT], 0
    jne 4b
    test eax, WRITERS_ALL
    jz 4b
    test eax, READER_ALL
    jz 4b
71: lea rdi, [r13 + SHARED_PHASE]
    call Lsleep
    mov dword ptr [rsp + READ_SLEPT], 1
    jmp 3b
8:  mov ecx, [rsp + READ_COUNTED]
    lock sub [r13], ecx
    jmp Lhalf
9:  lea rdi, [rip + Lreads_text]
    call rt__raise_text

// The rest of the slow ways. r13 = value, r12 = record of this thread
INNER rt__lock_half
Lhalf:
    lea rdi, [rip + Lhalf_text]
    call rt__raise_text

// r13 = value -> r12 = record of this thread. Fails if it is inside already
LOCAL Lmine
    ENTER
    call rt__thread
    mov r12, rax
    lea rcx, [rip + rt__locks_fail]     // from now on failures have to look for locks
    mov [rip + rt__tasks + TASKS_UNLOCK], rcx
    cmp [r13 + SHARED_HOLDER], r12      // only this thread ever writes its own address there
    je 3f
    movzx eax, byte ptr [r12 + THREAD_READS]
1:  dec eax
    js 2f
    cmp [r12 + 8 * rax + THREAD_READ_VALUES], r13
    jne 1b
3:  lea rdi, [rip + Ltwice_text]
    call rt__raise_text
2:  LEAVE
    ret

// -> r15 = value of the counter up to which it is better to look again than to sleep
LOCAL Lspin_end
    ENTER
    mov edi, SPIN_NS
    call rt__ticks
    mov r15, rax
    call rt__counter
    add r15, rax
    LEAVE
    ret

// Leaves the line of the lock alone for a moment -> l: before r15
LOCAL Lspin
    ENTER
    mov ecx, SPIN_PAUSES
1:  pause
    dec ecx
    jnz 1b
    call rt__counter
    cmp rax, r15
    LEAVE
    ret

// rdi = SHARED_NOTIFY or SHARED_PHASE of the value, r14d = value it had: sleeps until it has another one
LOCAL Lsleep
    ENTER
    push rdi
    sub rsp, 8
    call rt_block_begin                 // it takes longer: another thread may use the core
    mov rdi, [rbp - 8]
    mov esi, r14d
    xor edx, edx
    call rt__sleep_long
    leave
    jmp rt_block_end

// rt_unlock(value): for rt_lock and rt_lock_reset
FUNC rt_unlock
    THREAD r8, Lforeign
    cmp [rdi + SHARED_HOLDER], r8
    jne Lforeign
    mov rcx, [rdi + SHARED_NEXT]
    lea rdx, [r8 + THREAD_HELD]         // usually the newest one
1:  mov rax, [rdx]
    cmp rax, rdi
    jne 3f
    mov [rdx], rcx
    xor eax, eax
    mov [rdi + SHARED_HOLDER], rax
    mov [rdi + SHARED_NEXT], rax
    mov eax, WRITER
    lock xadd [rdi], eax                // the bit is set, so this takes it away
    test eax, WAITING
    jnz 2f
    ret
2:  mov esi, 1
    jmp rt__lock_hand
3:  test rax, rax
    jz Lforeign
    lea rdx, [rax + SHARED_NEXT]
    jmp 1b

// rt_unlock_read(value): for rt_lock_read
FUNC rt_unlock_read
    THREAD r8, Lforeign
    movzx eax, byte ptr [r8 + THREAD_READS]
    mov ecx, eax
1:  dec ecx
    js Lforeign
    cmp [r8 + 8 * rcx + THREAD_READ_VALUES], rdi // usually the newest one
    jne 1b
    dec eax
    mov rdx, [r8 + 8 * rax + THREAD_READ_VALUES]
    mov [r8 + 8 * rcx + THREAD_READ_VALUES], rdx
    mov [r8 + THREAD_READS], al
    jmp rt__lock_read_end

INNER rt__lock_foreign
Lforeign:
    lea rdi, [rip + Lforeign_text]
    jmp rt__fatal

// rdi = value: one reader less
INNER rt__lock_read_end
    mov eax, -READER
    lock xadd [rdi], eax
    dec eax
    test eax, INSIDE
    jnz 1f
    test eax, WAITING
    jz 1f
    xor esi, esi
    jmp rt__lock_hand
1:  ret

// rdi = value, whose lock is free now while somebody waits, esi = 1: a writer was inside, 0: readers
INNER rt__lock_hand
    PROBE
    YIELD_POINT
    mov eax, [rdi]
    test eax, INSIDE
    jnz 4f                              // whoever is inside does it at the end
    test eax, WRITERS_ALL
    jz 1f
    test esi, esi
    jz 3f
1:  test eax, READERS_ALL
    jz 2f
    add rdi, SHARED_PHASE
    jmp rt__lock_wake
2:  test eax, WRITERS_ALL
    jz 4f
3:  add rdi, SHARED_NOTIFY
    lock inc dword ptr [rdi]
    YIELD_POINT
    jmp rt__wake_one
4:  ret

// rdi = SHARED_NOTIFY or SHARED_PHASE of a value: all that sleep on it look again
INNER rt__lock_wake
    lock inc dword ptr [rdi]
    YIELD_POINT
    jmp rt__wake_all

// rdi = record of this thread, whose code has failed: what it has locked under the innermost run frame is free, and marked if
// it may have changed it
INNER rt__locks_fail
    ENTER_5
    mov r12, rdi
1:  mov r13, [r12 + THREAD_HELD]
    test r13, r13
    jz 2f
    mov rax, [r13 + SHARED_NEXT]
    mov [r12 + THREAD_HELD], rax
    xor eax, eax
    mov [r13 + SHARED_HOLDER], rax
    mov [r13 + SHARED_NEXT], rax
    lock or dword ptr [r13], FAILED
    lock and dword ptr [r13], WRITER - 1
    YIELD_POINT
    lea rdi, [r13 + SHARED_NOTIFY]      // whoever is counted: one that was woken before may leave because of the
    call rt__lock_wake                  // mark and wake nobody
    lea rdi, [r13 + SHARED_PHASE]
    call rt__lock_wake
    jmp 1b
2:  mov r14, [r12 + THREAD_RUN]
3:  movzx eax, byte ptr [r12 + THREAD_READS]
    cmp eax, [r14 + RUN_READS]
    jbe 4f
    dec eax
    mov [r12 + THREAD_READS], al
    mov rdi, [r12 + 8 * rax + THREAD_READ_VALUES]
    call rt__lock_read_end
    jmp 3b
4:  LEAVE_5
    ret
