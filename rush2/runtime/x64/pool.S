// Threads of the pool, the queues of tasks they take from, waiting.
//
// One line of 128 bytes for each thing that several threads change:
//
//   IDLE    how many workers look for work (AWAKE) and how many sleep in the kernel (SLEEP)
//   TOKENS  what sleeping workers wait for: one token lets one of them go on
//   JOBS    open parallel loops, one bit each (par.S); idle workers watch this word
//   EXTRA   threads beyond the usual number, for those that are blocked
//   queues  tasks nobody runs yet, one queue for each worker, the first one for all other threads
//
// Nothing is lost between a thread that publishes work and one that goes to sleep, because each of them
// first writes its own word and then, after an operation with lock, reads the word of the other:
//
//   publish: put the task into a queue;  mfence;  read IDLE      -> nobody awake: wake one
//   sleep:   AWAKE-1, SLEEP+1 in IDLE;            read all queues -> not empty: do not sleep
//
// At least one of the two reads sees the write of the other side. A worker that takes a task leaves AWAKE
// by the same rule: it writes IDLE and then looks at the queues once more, and wakes another worker if
// something is left and nobody else is looking. So "AWAKE > 0" is a promise that queues will be read later.
//
// A task waits in a queue until somebody takes it, under the lock of the queue. Whoever waits for a task that is
// still in a queue takes it out and runs it: a pair of start and wait costs little when all other threads are busy,
// and it works without any other thread. While a thread waits for something that runs elsewhere it runs only tasks
// that belong to that (scope.S). Any other task could wait for something this thread holds further out on its stack,
// and then both would wait for ever.
//
// In all local routines rbx = rt__crew and r12 = record of this thread.
#include "rt.inc"

#define EXTRA_ACTIVE 0                  // 32 bits each: extra threads that work, that sleep
#define EXTRA_ASLEEP 4
#define EXTRA_MAX 900                   // with the workers fewer than 1024: lock.S counts threads in 10 bits

#define SPIN_NS 30000                   // a worker without work watches so long before it sleeps
#define SPIN_PAUSES 8                   // between two looks at the queues
#define WAIT_SPIN_NS 2000               // rt_wait: long enough for an answer from another core
#define EXTRA_STAY_NS 1000000000        // an extra thread ends when nobody needed it so long

ZEROS_SHARED rt__crew, CREW_BYTES, 7
ZEROS_SHARED rt__queues, QUEUE_BYTES * WORKERS_MAX, 7
ZEROS_SHARED rt__waiters_hook, 8, 3     // a routine that wakes the threads that sleep for a descriptor, 0 = there are none

// Once in a process, before the first record of a thread is made
INNER rt__pool_setup
    ENTER
    push rbx
    sub rsp, 8
    lea rbx, [rip + rt__crew]
    mov eax, AWAKE_ZERO
    mov [rbx + CREW_IDLE], rax
    call rt__counter_rate
    mov [rbx + CREW_FREQUENCY], rax
    mov edi, [rip + rt__machine + MACHINE_FAST]
    add edi, [rip + rt__machine + MACHINE_SLOW]
    mov [rbp - 16], edi
    call rt__cores_allowed
    mov edi, [rbp - 16]
    test eax, eax
    jz 1f                               // not known
    cmp eax, edi
    cmovb edi, eax
1:  call rt__limit_set
    call rt__threads_wanted
    test eax, eax
    jz 2f
    mov edi, eax
    call rt__limit_set
2:  mov rbx, [rbp - 8]
    leave
    ret

// edi = threads that work at the same time
INNER rt__limit_set
    cmp edi, 1
    jge 1f
    mov edi, 1
1:  mov eax, WORKERS_MAX
    cmp edi, eax
    cmova edi, eax
    mov [rip + rt__crew + CREW_LIMIT], edi
    ret

// rdi = nanoseconds, not negative -> rax = steps of the counter, FOREVER at most. Changes rdx, rcx
INNER rt__ticks
    mov rax, rdi
    mul qword ptr [rip + rt__crew + CREW_FREQUENCY]
    mov ecx, 1000000000
    cmp rdx, 500000000                  // else more than 2^63 steps: centuries
    jae 1f
    div rcx
    ret
1:  movabs rax, FOREVER
    ret

// ---- waking -------------------------------------------------------------------------------------------

// rdi = word with tokens: one more, and somebody who sleeps there wakes up
INNER rt__token_give
    lock inc dword ptr [rdi]            // everything written before belongs to the one who takes it
    jmp rt__wake_one

// rbx = crew: wakes a sleeping worker or starts the next one -> eax = 1: done
INNER rt__worker_wake
    mov rax, [rbx + CREW_IDLE]
1:  mov rcx, rax
    shr rcx, 32
    jz 2f
    mov ecx, 0xFFFFFFFF
    mov rdx, rax
    sub rdx, rcx                        // SLEEP-1, AWAKE+1
    lock cmpxchg [rbx + CREW_IDLE], rdx
    jne 1b
    ENTER
    lea rdi, [rbx + CREW_TOKENS]
    call rt__token_give
    mov eax, 1
    LEAVE
    ret
    // Starts the next worker, if not all are there
2:  mov eax, [rbx + CREW_STARTED]
3:  mov ecx, [rbx + CREW_LIMIT]
    dec ecx
    cmp eax, ecx
    jge 8f
    cmp dword ptr [rbx + CREW_STOP], 0
    jne 8f
    lea edx, [rax + 1]
    lock cmpxchg [rbx + CREW_STARTED], edx
    jne 3b
    lock inc dword ptr [rbx + CREW_LIVE]
    lock add qword ptr [rbx + CREW_IDLE], AWAKE_ONE // counted for it, so that nobody starts a second one meanwhile
    ENTER
    mov edi, edx
    call rt__thread_start
    LEAVE
    test eax, eax
    jz 7f
    // The system has no more threads. The number stays taken: what it would do is done by others
    lock sub qword ptr [rbx + CREW_IDLE], AWAKE_ONE
    lock dec dword ptr [rbx + CREW_LIVE]
8:  xor eax, eax
    ret
7:  mov eax, 1
    ret

// rbx = crew: there are tasks in the queues and perhaps nobody who looks at them
INNER rt__somebody_wake
    cmp dword ptr [rbx + CREW_IDLE], AWAKE_ZERO
    jle 1f
    ret                                 // that worker will read the queues
1:  ENTER
    call rt__worker_wake
    test eax, eax
    jnz 8f
    // All workers are busy. For each one that is blocked there may be an extra thread
    mov rax, [rbx + CREW_EXTRA]
2:  cmp eax, [rbx + CREW_BLOCKED]
    jae 8f
    mov rcx, rax
    shr rcx, 32
    jz 3f
    mov ecx, 0xFFFFFFFF
    mov rdx, rax
    sub rdx, rcx                        // one less asleep, one more active
    lock cmpxchg [rbx + CREW_EXTRA], rdx
    jne 2b
    lea rdi, [rbx + CREW_EXTRA_TOKENS]
    call rt__token_give
    jmp 8f
3:  cmp eax, EXTRA_MAX
    jae 8f
    cmp dword ptr [rbx + CREW_STOP], 0
    jne 8f
    lea rdx, [rax + 1]
    lock cmpxchg [rbx + CREW_EXTRA], rdx
    jne 2b
    lock inc dword ptr [rbx + CREW_LIVE]
    mov edi, WORKERS_MAX                // the number of all extra threads: they have no queue of their own
    call rt__thread_start
    test eax, eax
    jz 8f
    lock dec dword ptr [rbx + CREW_LIVE]
    lock dec dword ptr [rbx + CREW_EXTRA + EXTRA_ACTIVE]
8:  LEAVE
    ret

// ---- queues ------------------------------------------------------------------------------------------------

// rdi = task, rsi = the queue it is in, whose lock is held, rdx = queue of the thread that runs it from now on.
// Changes rax, rcx, r8
INNER rt__queue_remove
    mov rax, [rdi + TASK_NEXT]
    mov rcx, [rdi + TASK_PREV]
    lea r8, [rax + TASK_PREV]
    test rax, rax
    jnz 1f
    lea r8, [rsi + QUEUE_NEWEST]
1:  mov [r8], rcx                       // the newer neighbour, or the end of the queue
    lea r8, [rcx + TASK_NEXT]
    test rcx, rcx
    jnz 2f
    lea r8, [rsi + QUEUE_OLDEST]
2:  mov [r8], rax
    dec dword ptr [rsi + QUEUE_COUNT]
    mov [rdi + TASK_RUNNER], rdx
    mov dword ptr [rdi + TASK_STATE], STATE_RUNNING
    mov qword ptr [rdi + TASK_QUEUE], 0 // the last one: rt_join reads the queue first and then the state
    ret

// rbx = crew -> eax = 0: all queues are empty. Changes rcx, rdx
INNER rt__queues_look
    lea rdx, [rip + rt__queues]
    mov ecx, [rbx + CREW_STARTED]
    inc ecx
    xor eax, eax
1:  or eax, [rdx + QUEUE_COUNT]
    add rdx, QUEUE_BYTES
    dec ecx
    jnz 1b
    test eax, eax
    ret

// This thread is going to sleep: if there are tasks somebody else takes them
INNER rt__queues_serve
    ENTER
    push rbx
    sub rsp, 8
    lea rbx, [rip + rt__crew]
    call rt__queues_look
    jz 1f
    call rt__somebody_wake
1:  mov rbx, [rbp - 8]
    leave
    ret

// ---- life of a worker --------------------------------------------------------------------------------------------

#define SEEN 0                          // generations of the loops it has helped with, by place
#define WOKEN SEEN_BYTES                // 32 bits: 1 = just woken, brings others along if there is much to do
#define WORKER_ROOM (SEEN_BYTES + 16)

// rdi = record of this thread, THREAD_INDEX = its number, WORKERS_MAX = an extra thread
INNER rt__worker
    ENTER_5 WORKER_ROOM
    mov r12, rdi
    lea rbx, [rip + rt__crew]
    mov eax, [r12 + THREAD_INDEX]
    cmp eax, WORKERS_MAX
    je Lextra
    shl eax, QUEUE_SHIFT
    lea rcx, [rip + rt__queues]
    add rax, rcx
    mov [r12 + THREAD_QUEUE], rax
    xor eax, eax
    .irp i, 0, 1, 2, 3, 4, 5, 6, 7
    mov [rsp + SEEN + 8 * \i], rax
    .endr
    mov edi, SPIN_NS
    call rt__ticks
    mov r13, rax
    mov dword ptr [rsp + WOKEN], 1
1:  call rt__counter
    mov r15, rax
2:  mov r14d, [rbx + CREW_JOBS]
    test r14d, r14d
    jz 3f
    mov edi, r14d
    mov esi, [r12 + THREAD_INDEX]
    lea rdx, [rsp + SEEN]
    mov ecx, [rsp + WOKEN]
    call rt__jobs_help
    test eax, eax
    jz 3f
    mov dword ptr [rsp + WOKEN], 0
    jmp 1b
3:  mov dword ptr [rsp + WOKEN], 0
    call Ltask_take
    test rax, rax
    jz 4f
    mov [rsp + WOKEN + 8], rax
    // Nobody may rely on us any longer
    mov rax, -AWAKE_ONE
    lock xadd [rbx + CREW_IDLE], rax
    YIELD_POINT
    dec eax
    cmp eax, AWAKE_ZERO
    jg 31f
    call rt__queues_look
    jz 31f
    call rt__somebody_wake
31: mov rdi, [rsp + WOKEN + 8]
    call rt__task_run
    lock add qword ptr [rbx + CREW_IDLE], AWAKE_ONE
    jmp 1b
4:  call rt__counter
    sub rax, r15
    cmp rax, r13
    jae 5f
    mov ecx, SPIN_PAUSES
41: cmp [rbx + CREW_JOBS], r14d
    jne 2b
    pause
    dec ecx
    jnz 41b
    jmp 2b
    // Nothing for a while. Memory it does not need goes back to all
5:  mov rdi, r12
    call rt__cache_flush
    mov eax, 0xFFFFFFFF                 // SLEEP+1, AWAKE-1
    lock add [rbx + CREW_IDLE], rax
    YIELD_POINT
    call rt__queues_look
    jnz 6f
    cmp [rbx + CREW_JOBS], r14d
    jne 6f
    cmp dword ptr [rbx + CREW_STOP], 0
    je 8f
    // There is something. Back to AWAKE, unless somebody has just done that for us: then the token is ours
6:  mov rax, [rbx + CREW_IDLE]
7:  mov rcx, rax
    shr rcx, 32
    jz 8f
    mov ecx, 0xFFFFFFFF
    mov rdx, rax
    sub rdx, rcx
    lock cmpxchg [rbx + CREW_IDLE], rdx
    jne 7b
    jmp 9f
8:  lea rdi, [rbx + CREW_TOKENS]
    mov rsi, -1
    call Ltoken_take
    mov dword ptr [rsp + WOKEN], 1
9:  cmp dword ptr [rbx + CREW_STOP], 0
    je 1b
    lock sub qword ptr [rbx + CREW_IDLE], AWAKE_ONE
    jmp Lworker_end

// An extra thread: runs tasks while there are fewer such threads than blocked ones
Lextra:
    mov dword ptr [r12 + THREAD_INDEX], 0
1:  mov eax, [rbx + CREW_EXTRA + EXTRA_ACTIVE]
    cmp eax, [rbx + CREW_BLOCKED]
    ja 2f
    call Ltask_take
    test rax, rax
    jz 2f
    mov rdi, rax
    call rt__task_run
    jmp 1b
2:  mov rdi, r12
    call rt__cache_flush
    mov eax, 0xFFFFFFFF                 // one more asleep, one less active
    lock add [rbx + CREW_EXTRA], rax
    YIELD_POINT
    call rt__queues_look
    jz 3f
    call rt__somebody_wake              // perhaps us
3:  lea rdi, [rbx + CREW_EXTRA_TOKENS]
    mov esi, EXTRA_STAY_NS
    call Ltoken_take
    test eax, eax
    jnz 4f
    cmp dword ptr [rbx + CREW_STOP], 0
    je 1b
    lock dec dword ptr [rbx + CREW_EXTRA + EXTRA_ACTIVE]
    jmp Lworker_end
    // Nobody needed it. If somebody just counted on it, the token is on its way
4:  call rt__stall_look
    mov rax, [rbx + CREW_EXTRA]
5:  mov rcx, rax
    shr rcx, 32
    jz 3b
    movabs rcx, 0x100000000
    mov rdx, rax
    sub rdx, rcx
    lock cmpxchg [rbx + CREW_EXTRA], rdx
    jne 5b

// The rest is done when the record of the thread has gone: rt__worker_gone
Lworker_end:
    LEAVE_5 WORKER_ROOM
    ret

// -> rax = a task that is now ours, 0 = there is none.
// The own queue gives the newest, its data is still in the caches; others give the oldest, which is
// usually the largest piece of work
LOCAL Ltask_take
    ENTER_5
1:  mov r13, [r12 + THREAD_QUEUE]
    cmp dword ptr [r13 + QUEUE_COUNT], 0
    je 2f
    mov rdi, r13
    call rt__lock_take
    mov r14, [r13 + QUEUE_NEWEST]
    call Ltake_give
    jnz 8f
2:  mov ecx, [rbx + CREW_STARTED]
    inc ecx
    mov eax, [r12 + THREAD_INDEX]
    mov edx, ecx
    xor r8d, r8d
3:  inc eax
    cmp eax, ecx
    cmovae eax, r8d
    mov r13d, eax
    shl r13d, QUEUE_SHIFT
    lea r9, [rip + rt__queues]
    add r13, r9
    cmp dword ptr [r13 + QUEUE_COUNT], 0
    jne 4f
    dec edx
    jnz 3b
    xor r14d, r14d
    jmp 8f
4:  mov rdi, r13
    call rt__lock_take
    mov r14, [r13 + QUEUE_OLDEST]
    call Ltake_give
    jz 1b                               // somebody was faster: once more from the start
8:  mov rax, r14
    LEAVE_5
    ret

// r14 = task in the queue r13 or 0: takes it out and gives the lock back -> flags of r14
LOCAL Ltake_give
    ENTER
    test r14, r14
    jz 1f
    mov rdi, r14
    mov rsi, r13
    mov rdx, [r12 + THREAD_QUEUE]
    call rt__queue_remove
1:  mov rdi, r13
    call rt__lock_give
    test r14, r14
    LEAVE
    ret

// rdi = word with tokens, rsi = nanoseconds, negative = no limit -> eax = 0: got one, 1: time is over
LOCAL Ltoken_take
    ENTER_5
    mov r13, rdi
    mov r14, rsi
1:  mov eax, [r13]
2:  test eax, eax
    jz 3f
    lea ecx, [rax - 1]
    lock cmpxchg [r13], ecx
    jne 2b
    xor eax, eax
    jmp 9f
3:  mov rdi, r13
    xor esi, esi
    test r14, r14
    js 4f
    mov rdx, r14
    call rt__sleep
    cmp eax, 1
    jne 1b
9:  LEAVE_5
    ret
4:  call rt__sleep_watching
    jmp 1b

// A thread of the pool has given back everything it had
INNER rt__worker_gone
    lea rdi, [rip + rt__crew + CREW_LIVE]
    lock dec dword ptr [rdi]
    jmp rt__wake_all

// ---- waiting ----------------------------------------------------------------------------------------------------------------

// Some tasks have been asked to end: threads that sleep in rt_wait look whether they are meant. They sleep on words
// of the program that do not change now, so one wake could come just before a thread begins to sleep:
// repeated until the thread was seen awake once
INNER rt__waiting_wake
    ENTER_5
    mfence                              // the flags before THREAD_WAITING: see rt_wait
    LOCK_THREADS
    mov r12, [r13 + THREADS_ALL]
1:  test r12, r12
    jz 4f
    mov r14d, [r12 + THREAD_WAKES]
2:  mov rdi, [r12 + THREAD_WAITING]
    test rdi, rdi
    jz 3f
    cmp [r12 + THREAD_WAKES], r14d
    jne 3f
    call rt__wake_all
    call rt__yield
    jmp 2b
3:  mov r12, [r12 + THREAD_NEXT]
    jmp 1b
4:  UNLOCK_THREADS
    mov rax, [rip + rt__waiters_hook]
    test rax, rax
    jz 5f
    call rax                            // and those that sleep for a descriptor
5:  LEAVE_5
    ret

// rt_wait(address, expected, nanoseconds) -> 0 the 32 bits at the address are different, or somebody called rt_wake,
// or nothing happened at all: the caller has to look again; 1 time is over; 2 the task was asked to end.
// Negative nanoseconds: no limit
FUNC rt_wait
    PROBE
    ENTER_5 16
    mov r13, rdi
    mov r14d, esi
    mov r15, rdx
    call rt__thread
    mov r12, rax
    lea rbx, [rip + rt__crew]
    // A short look, in case the answer is already on its way
    mov edi, WAIT_SPIN_NS
    cmp r15, rdi
    cmovb rdi, r15
    call rt__ticks
    mov [rsp], rax
    call rt__counter
    add [rsp], rax
1:  cmp [r13], r14d
    jne 7f
    pause
    call rt__counter
    cmp rax, [rsp]
    jl 1b
    test r15, r15
    jz 8f
    call Lwait_limit
    call rt_block_begin
    mov rax, r13
    xchg [r12 + THREAD_WAITING], rax    // pairs with the fence in rt__waiting_wake: either we see the flag or they see us
    YIELD_POINT
    call rt_cancelled
    test eax, eax
    jnz 3f
    mov rdi, r13
    mov esi, r14d
    mov rdx, r15
    test r15, r15
    js 4f
    call rt__sleep
3:  mov [rsp], eax
    inc dword ptr [r12 + THREAD_WAKES]
    mov qword ptr [r12 + THREAD_WAITING], 0
    call rt_block_end
    call rt_cancelled
    test eax, eax
    jnz 9f
    mov eax, [rsp]
    LEAVE_5 16
    ret
4:  xor edx, edx                        // nobody knows who will change the word
    call rt__sleep_long
    xor eax, eax
    jmp 3b
7:  xor eax, eax
    LEAVE_5 16
    ret
8:  mov eax, 1
    LEAVE_5 16
    ret
9:  mov eax, 2
    LEAVE_5 16
    ret

// r15 = nanoseconds, negative = no limit: not longer than until the deadline of the scope
LOCAL Lwait_limit
    mov rax, [r12 + THREAD_SCOPE]
    mov rax, [rax + SCOPE_DEADLINE]
    movabs rcx, FOREVER
    cmp rax, rcx
    jne 1f
    ret
1:  ENTER
    push rax
    sub rsp, 8
    call rt_now
    mov rcx, [rbp - 8]
    xor edx, edx
    sub rcx, rax
    cmovle rcx, rdx
    cmp r15, rcx
    cmova r15, rcx                      // unsigned: no limit is the largest number
    leave
    ret

// rt_yield(): other work goes first: tasks that wait in queues get a thread, other threads of the machine the core
FUNC rt_yield
    PROBE
    ENTER
    call rt_block_begin
    call rt__yield
    LEAVE
    jmp rt_block_end

// rt_spin(): one round of a loop that waits for a word to change, short enough to miss nothing
FUNC rt_spin
    pause
    ret

// rt_wake(address, all): wakes one thread that sleeps in rt_wait on this address, or all of them
FUNC rt_wake
    PROBE
    test esi, esi
    jnz rt__wake_all
    jmp rt__wake_one

// rt_block_begin(): what follows may sleep, the pool may use the core for something else
FUNC rt_block_begin
    PROBE
    ENTER
    call rt__thread
    mov ecx, [rax + THREAD_BLOCKS]
    inc dword ptr [rax + THREAD_BLOCKS]
    test ecx, ecx
    jnz 1f
    lock inc dword ptr [rip + rt__crew + CREW_BLOCKED] // as in "publish": first our word, then the queues
    YIELD_POINT
    mov rax, [rip + rt__tasks + TASKS_SERVE]
    test rax, rax
    jz 1f                               // there has never been a task
    call rax
1:  LEAVE
    ret

// rt_block_end(): the counterpart
FUNC rt_block_end
    ENTER
    call rt__thread
    dec dword ptr [rax + THREAD_BLOCKS]
    jnz 1f
    lock dec dword ptr [rip + rt__crew + CREW_BLOCKED]
1:  LEAVE
    ret

// ---- the pool as a whole -----------------------------------------------------------------------------------------------

// rt_threads() -> threads that work at the same time, the caller included
FUNC rt_threads
    PROBE
    ENTER
    call rt__thread
    mov eax, [rip + rt__crew + CREW_LIMIT]
    LEAVE
    ret

// rt_threads_set(n): 1 = loops stay on the calling thread, and tasks run when it waits for them or sleeps. Only while
// no other thread uses the pool
FUNC rt_threads_set
    PROBE
    ENTER
    push rdi
    sub rsp, 8
    call rt_threads_stop
    mov rdi, [rbp - 8]
    leave
    jmp rt__limit_set

// rt_threads_stop(): ends the threads of the pool and waits until everything they had is given back. The
// next parallel work starts new ones. Not for threads of the pool
FUNC rt_threads_stop
    PROBE
    ENTER_5
    call rt__thread
    cmp dword ptr [rax + THREAD_POOL], 0
    jne 9f
    lea rbx, [rip + rt__crew]
    mov eax, 1
    xchg [rbx + CREW_STOP], eax         // the flag before the counts of sleepers: see rt__worker
1:  cmp dword ptr [rbx + CREW_IDLE + 4], 0
    je 2f
    call rt__worker_wake
    jmp 1b
2:  mov rax, [rbx + CREW_EXTRA]
3:  mov rcx, rax
    shr rcx, 32
    jz 4f
    mov ecx, 0xFFFFFFFF
    mov rdx, rax
    sub rdx, rcx
    lock cmpxchg [rbx + CREW_EXTRA], rdx
    jne 3b
    lea rdi, [rbx + CREW_EXTRA_TOKENS]
    call rt__token_give
    jmp 2b
4:  mov esi, [rbx + CREW_LIVE]
    test esi, esi
    jz 5f
    lea rdi, [rbx + CREW_LIVE]
    mov edx, 1000000                    // those that were awake may go to sleep only now
    call rt__sleep
    jmp 1b
5:  mov dword ptr [rbx + CREW_STARTED], 0
    mov dword ptr [rbx + CREW_STOP], 0
9:  LEAVE_5
    ret

// rt_worker() -> number of this thread in the parallel loop that runs, 0 = the thread that called rt_par, or
// no loop runs. Each number belongs to one thread at a time
FUNC rt_worker
    THREAD rax, 1f
    mov eax, [rax + THREAD_SLOT]
    ret
1:  xor eax, eax
    ret
