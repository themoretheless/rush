// Tasks that other threads may run, and the scopes they are started in.
//
// The code that starts a task holds it until rt_join, or lets it go with rt_task_drop: then its memory goes when it
// ends. Either way it ends before its scope does, so it may use everything that lives as long as the scope. A scope
// is a record in the frame of a function (rt_scope_begin); each run frame has one as well.
//
//   scope.CHILDREN   tasks somebody holds. Only the thread that runs the code of the scope touches the list
//   scope.RUNNING    how many others have not ended. Whoever ends one of them counts it down
//   scope.FAILED     the first of those that failed. Everything in the scope is asked to end then, and the code of the
//                    scope fails with its record when it starts the next task, waits for one, or comes to the end
//
// At the end of a scope every task it still has in the list is counted as well, and the thread waits for one number.
//
// Who does what is left to do for a task that ends is decided by one word, which holds the state and the flags of
// those who are interested. The thread that ends the task exchanges it; the thread that lets it go adds its flag.
// Exactly one of the two comes second and sees both, and does the rest (Ltask_settle). The other one never touches
// the record again.
//
// Outwards from any code leads one list: its scope, the scopes around it, the task they belong to (TASK_NODE), the
// scope in which that task was started, and so on. A flag or a time limit anywhere on this way ends what blocks
// (rt_cancelled). Everything on it lives at least as long as the code, because scopes wait for their tasks.
//
// In local routines rbx = rt__crew, r12 = record of this thread, r13 = scope and r14 = task, where they say so.
#include "rt.inc"

#define JOIN_SPIN_NS 20000              // a thread that waits for a task looks so long before it sleeps
#define JOIN_PAUSES 4
#define NOT_SLEEPS 0x7FFFFFFF           // SCOPE_RUNNING without SCOPE_SLEEPS

TEXTS
Lorder_text:
    .asciz "fatal: a scope ended that is not the innermost one\n"

// \out = the 64 bits of TASK_STATE and TASK_WAITERS of \task before the flags of \flags (64 bits) were added. rax is changed
.macro WAITERS_ADD task, flags, tmp
    mov rax, [\task + TASK_STATE]
7771:
    mov \tmp, rax
    or \tmp, \flags
    lock cmpxchg [\task + TASK_STATE], \tmp
    jne 7771b
.endm

// ---- scopes ---------------------------------------------------------------------------------------------

// rt_scope_begin(scope, deadline): tasks that are started from now on belong to it. What runs in it is asked to end
// at the deadline, a time of rt_now; the largest number = never. The record lies in the frame of the caller
FUNC rt_scope_begin
    THREAD rax, 2f
1:  mov rcx, [rax + THREAD_SCOPE]
    mov rdx, [rcx + SCOPE_DEADLINE]
    cmp rsi, rdx
    cmovl rdx, rsi                      // it cannot be later than that of the scope around
    mov [rdi + SCOPE_OUTER], rcx
    mov [rdi + SCOPE_DEADLINE], rdx
    xor ecx, ecx
    mov [rdi + SCOPE_CANCEL], rcx       // also SCOPE_RUNNING
    mov [rdi + SCOPE_CHILDREN], rcx
    mov [rdi + SCOPE_FAILED], rcx
    mov [rax + THREAD_SCOPE], rdi
    ret
2:  PROBE
    ENTER
    push rdi
    push rsi
    call rt__thread
    pop rsi
    pop rdi
    LEAVE
    jmp 1b

// rt_scope_end(scope): waits for all tasks that were started in it. When one failed that nobody has waited for, that
// is a failure of the task that calls. Records of tasks somebody still holds stay
FUNC rt_scope_end
    PROBE
    ENTER_5
    mov r13, rdi
    call rt__thread
    mov r12, rax
    cmp [r12 + THREAD_SCOPE], r13
    jne 1f
    mov rdi, r13
    mov esi, WAITER_COUNTED
    call rt__scope_finish
    mov rax, [r13 + SCOPE_OUTER]
    mov [r12 + THREAD_SCOPE], rax
    LEAVE_5
    ret
1:  lea rdi, [rip + Lorder_text]
    jmp rt__fatal

// rdi = scope whose code has come to its end, esi = WAITER_COUNTED, or WAITER_DROPPED: the run frame ends, and only entries in
// the region of its task can still name a task. Those records stay until the entry lets them go, on whatever thread. Returns
// when all its tasks have ended; a failure of one of them is one of this task
INNER rt__scope_finish
    mov eax, [rdi + SCOPE_RUNNING]      // what the ended tasks have written can be read from here on, SCOPE_FAILED too
    or rax, [rdi + SCOPE_CHILDREN]
    or rax, [rdi + SCOPE_FAILED]
    jnz 1f
    ret
1:  PROBE
    ENTER_5 16
    mov r13, rdi
    mov [rsp], esi
    lea rbx, [rip + rt__crew]
    call rt__thread
    mov r12, rax
    mov r15d, [rsp]
    call Lchildren_count
    mov r15d, 1
    call Lscope_wait
    cmp qword ptr [r13 + SCOPE_FAILED], 0
    jne 4f
    // Those who hold a task find its memory with this one. Only here the list is emptied: the clean-up after a
    // failure needs it
2:  mov rdi, [r13 + SCOPE_CHILDREN]
    test rdi, rdi
    jz 3f
    mov rax, [rdi + TASK_SIBLING]
    mov [r13 + SCOPE_CHILDREN], rax
    cmp dword ptr [rsp], WAITER_DROPPED
    je 2b
    call rt__region_adopt
    jmp 2b
3:  LEAVE_5 16
    ret
4:  mov rdi, [r13 + SCOPE_FAILED]
    jmp Lscope_raise

// rdi = record of this thread: the code under the innermost run frame has failed. The tasks of its scopes are asked to end,
// those that have not begun never will. Returns when all have ended.
//
// Entries of the regions that go next still name tasks of these scopes, and closing one looks at the record. So the records stay
// until rt__graves_end: meanwhile other tasks work and would get their memory. rax = the records, linked by TASK_SIBLING
//
// When a task had failed before, everything in its scope was asked to end, and most likely the code has failed
// because of that. So the failure of the task is the one that is reported. Of several the outermost one counts:
// it may be the reason for those further in, but not the other way round
#define FALL_TASK 0                     // the task that had failed; then the records
#define FALL_LAST 8                     // the outermost scope
INNER rt__scopes_fail
    ENTER_5 16
    mov r12, rdi
    lea rbx, [rip + rt__crew]
    mov rsi, [r12 + THREAD_RUN]
    add rsi, RUN_SCOPE
    mov [rsp + FALL_LAST], rsi
    mov r13, [r12 + THREAD_SCOPE]
    xor edx, edx
    xor edi, edi                        // not 0: there are tasks
1:  mov eax, [r13 + SCOPE_RUNNING]
    or rdi, rax
    mov rcx, [r13 + SCOPE_FAILED]       // before CANCEL: failures that come from it do not count
    or rdi, rcx
    or rdi, [r13 + SCOPE_CHILDREN]
    test rcx, rcx
    cmovnz rdx, rcx
    mov eax, 1
    xchg [r13 + SCOPE_CANCEL], eax
    cmp r13, rsi
    mov r13, [r13 + SCOPE_OUTER]
    jne 1b
    mov [rsp + FALL_TASK], rdx
    test rdi, rdi
    mov eax, 0
    jz 6f
    call rt__waiting_wake
    mov rsi, [rsp + FALL_TASK]
    test rsi, rsi
    jz 7f
    TRAP_RECORD rdi, r12
    and rsi, -2
    add rsi, TASK_TRAP
    mov ecx, TRAP_BYTES / 8
    rep movsq                           // it may be there already: rt_join, rt_spawn and the end of a scope pass it on
7:  mov qword ptr [rsp + FALL_TASK], 0  // the records
    mov r13, [r12 + THREAD_SCOPE]
2:  mov r15d, WAITER_COUNTED
    call Lchildren_count
    xor r15d, r15d
    call Lscope_wait
3:  mov rdi, [r13 + SCOPE_CHILDREN]
    test rdi, rdi
    jz 4f
    mov rax, [rdi + TASK_SIBLING]
    mov [r13 + SCOPE_CHILDREN], rax
    mov rsi, [rsp + FALL_TASK]
    call rt__grave_add
    mov [rsp + FALL_TASK], rax
    jmp 3b
4:  mov rdi, [r13 + SCOPE_FAILED]
    mov qword ptr [r13 + SCOPE_FAILED], 0
    test rdi, rdi
    jz 5f
    test dil, 1
    jnz 5f                              // it was in the list
    call rt_region_free
5:  cmp r13, [rsp + FALL_LAST]
    mov r13, [r13 + SCOPE_OUTER]
    jne 2b
    mov rax, [rsp + FALL_TASK]
6:  mov rcx, [rsp + FALL_LAST]
    mov [r12 + THREAD_SCOPE], rcx
    mov dword ptr [rcx + SCOPE_CANCEL], 0 // nobody is left whom it could mean but the clean-up
    LEAVE_5 16
    ret

// rdi = SCOPE_FAILED: the code that has started this task fails like it. Jumped to
INNER rt__scope_raise
Lscope_raise:
    and rdi, -2
    add rdi, TASK_TRAP
    jmp rt_trap_pass

// r13 = scope, r12 = record of the thread, r15d = WAITER_DROPPED or WAITER_COUNTED: from now on the tasks in its list
// are counted. With WAITER_DROPPED those that no entry names leave the list, and whoever ends them gives them back
LOCAL Lchildren_count
    ENTER
    push r14
    push r15
    sub rsp, 16
    mov r14, [r13 + SCOPE_CHILDREN]
1:  test r14, r14
    jz 5f
    mov rax, [r14 + TASK_SIBLING]       // the record may be gone afterwards
    mov [rsp], rax
    cmp qword ptr [r14 + TASK_OWNER], 0
    je 4f                               // it is counted already
    mov r15d, [rbp - 16]
    cmp dword ptr [r14 + TASK_HELD], 0
    je 6f
    mov r15d, WAITER_COUNTED
6:  cmp r15d, WAITER_DROPPED
    jne 2f
    call Lchild_remove
2:  mov qword ptr [r14 + TASK_OWNER], 0
    call Lchild_started
    jz 3f
    call Ltask_count
    jmp 4f
3:  cmp r15d, WAITER_DROPPED
    jne 4f
    mov rdi, r14
    call rt__region_end
4:  mov r14, [rsp]
    jmp 1b
5:  add rsp, 16
    pop r15
    pop r14
    LEAVE
    ret

// r14 = task this thread knows -> z: rt_spawn was not called for it. Changes rax, rcx
LOCAL Lchild_started
    mov rax, [r14 + TASK_QUEUE]         // before the state, see rt__queue_remove
    mov ecx, [r14 + TASK_STATE]         // STATE_NEW is 0
    or rax, rcx
    ret

// r14 = task that was started, r13 = its scope, r15d = WAITER_*: the scope waits for it by number
LOCAL Ltask_count
    lock inc dword ptr [r13 + SCOPE_RUNNING] // before the flag: whoever sees that counts down
    YIELD_POINT
    mov edx, r15d
    shl rdx, 32
    WAITERS_ADD r14, rdx, rcx
    cmp eax, STATE_FINISHED
    jae 1f
    ret                                 // the thread that ends it does the rest
1:  mov rdi, r14
    mov esi, r15d
    mov edx, eax
    mov rcx, r13
// rdi = task that has ended, esi = WAITER_DROPPED, WAITER_COUNTED, WAITER_HANDED, edx = its state, rcx = the scope around it. When
// it was handed on and not dropped, its record may be gone already:
// what nobody holds is given back, and the scope hears of the end
Ltask_settle:
    ENTER_5
    mov r13, rdi
    mov r14, rcx
    xor r15d, r15d                      // 1: it was the first one that failed
    cmp esi, WAITER_HANDED
    je 4f
    test esi, WAITER_DROPPED
    jz 1f
    cmp edx, STATE_FAILED
    je 2f
    // Nobody will use the result. If a resource in it cannot be closed, that is a failure of the task
    lea rsi, [r13 + TASK_TRAP]
    call rt__resources_end
    test eax, eax
    jnz 2f
    jmp 3f
1:  cmp edx, STATE_FAILED
    jne 4f
    or r13, 1                           // somebody holds it
2:  xor eax, eax
    lock cmpxchg [r14 + SCOPE_FAILED], r13
    je 6f
    test r13b, 1
    jnz 4f
3:  mov rdi, r13
    call rt_region_free                 // and the record with it, if it lies there
4:  YIELD_POINT
    lea rdi, [r14 + SCOPE_RUNNING]
    mov eax, -1
    lock xadd [rdi], eax                // the last access: from here on the scope may be gone
    test eax, eax
    jns 5f                              // SCOPE_SLEEPS
    and eax, NOT_SLEEPS
    cmp eax, 1
    je 7f                               // the code of the scope waits for the last one or for a failure
    test r15d, r15d
    jz 5f
7:  call rt__wake_all                   // the address is only a name for the system
5:  LEAVE_5
    ret
    // The first failure stays until the code of the scope looks at it. That code may wait for others, or run one of
    // them itself, and these for the one that failed: so all are asked to end now
6:  mov r15d, 1
    mov [r14 + SCOPE_CANCEL], r15d
    call rt__waiting_wake
    jmp 4b

// r13 = scope, rbx = crew, r12 = record of the thread: returns when no counted task runs any more, with r15d = 1 also
// when one has failed. Meanwhile the thread runs tasks of the scope that nobody has begun
LOCAL Lscope_wait
    ENTER
    push r14
    sub rsp, 24
1:  call Lscope_done
    je 9f
    call Lscope_help
    test eax, eax
    jnz 1b
    // The last ones run on other threads, and often they end soon
    mov edi, JOIN_SPIN_NS
    call rt__ticks
    mov r14, rax
    call rt__counter
    add r14, rax
    mov eax, [r13 + SCOPE_RUNNING]
    mov [rsp], eax
2:  mov ecx, JOIN_PAUSES
3:  mov eax, [r13 + SCOPE_RUNNING]
    cmp eax, [rsp]
    jne 1b
    test eax, eax
    jz 1b
    pause
    dec ecx
    jnz 3b
    call rt__counter
    cmp rax, r14
    jl 2b
    call rt_block_begin
4:  call Lscope_done                    // eax = the word
    je 5f
    mov esi, eax
    or esi, SCOPE_SLEEPS                // whoever counts down from here on sees that somebody sleeps
    lock cmpxchg [r13 + SCOPE_RUNNING], esi
    jne 4b
    YIELD_POINT
    lea rdi, [r13 + SCOPE_RUNNING]
    mov edx, WAITS_TASKS
    call rt__sleep_long
    lock and dword ptr [r13 + SCOPE_RUNNING], NOT_SLEEPS
5:  call rt_block_end
    jmp 1b                              // it may have started tasks before it ended
9:  mov r14, [rbp - 8]
    leave
    ret

// r13, r15d as above -> e: there is nothing to wait for. eax = SCOPE_RUNNING as it was read, changes rcx
LOCAL Lscope_done
    mov eax, [r13 + SCOPE_RUNNING]      // SCOPE_FAILED is read after it, see the count down in Ltask_settle
    test eax, NOT_SLEEPS
    jz 1f
    mov rcx, [r13 + SCOPE_FAILED]
    test rcx, rcx
    jz 2f
    cmp r15d, 1                         // e: one has failed and that is enough
1:  ret
2:  cmp eax, 0                          // ne
    ret

// r13 = scope, rbx = crew, r12 = record of the thread: runs a task that belongs to the scope and waits in a queue
// -> eax = 1: did so
LOCAL Lscope_help
    ENTER
    push r14
    push r15
    // In the own queue the newest tasks were started by the code of the scope
    mov rdi, r13
    mov rsi, [r12 + THREAD_QUEUE]
    mov edx, TASK_PREV
    call Lhelp
    test eax, eax
    jnz 3f
    // Those that others have started for it wait where they were started
    lea r14, [rip + rt__queues]
    mov r15d, [rbx + CREW_STARTED]
    inc r15d
1:  cmp dword ptr [r14 + QUEUE_COUNT], 0
    je 2f
    mov rdi, r13
    mov rsi, r14
    mov edx, TASK_NEXT
    call Lhelp
    test eax, eax
    jnz 3f
2:  add r14, QUEUE_BYTES
    dec r15d
    jnz 1b
    xor eax, eax
3:  pop r15
    pop r14
    LEAVE
    ret

// rdi = scope, or TASK_NODE of a task, rsi = queue, edx = TASK_NEXT: beginning with the oldest task in it, TASK_PREV: with
// the newest; r12 = record of the thread: runs a task that belongs to the first one -> eax = 1: did so
LOCAL Lhelp
    cmp dword ptr [rsi + QUEUE_COUNT], 0
    jne 1f
    xor eax, eax
    ret
1:  ENTER_5
    mov r13, rdi
    mov r14, rsi
    mov r15d, edx
    mov rdi, r14
    call rt__lock_take
    mov ecx, HELP_TRIES
    mov rbx, [r14 + QUEUE_OLDEST]
    cmp r15d, TASK_PREV
    cmove rbx, [r14 + QUEUE_NEWEST]
2:  test rbx, rbx
    jz 5f
    // A task in a queue has not ended, so everything it belongs to is still there
    mov rax, [rbx + TASK_NODE + SCOPE_OUTER]
3:  cmp rax, r13
    je 4f
    mov rax, [rax + SCOPE_OUTER]
    test rax, rax
    jnz 3b
    mov rbx, [rbx + r15]
    dec ecx
    jnz 2b
    xor ebx, ebx
    jmp 5f
4:  mov rdi, rbx
    mov rsi, r14
    mov rdx, [r12 + THREAD_QUEUE]
    call rt__queue_remove
5:  mov rdi, r14
    call rt__lock_give
    xor eax, eax
    test rbx, rbx
    jz 6f
    mov rdi, rbx
    call rt__task_run
    mov eax, 1
6:  LEAVE_5
    ret

// ---- records of tasks -------------------------------------------------------------------------------------------

// rt_scope_back(scope): the code runs in this scope again, see rt_bell_scope
FUNC rt_scope_back
    PROBE
    ENTER
    push rdi
    sub rsp, 8
    call rt__thread
    mov rcx, [rbp - 8]
    mov [rax + THREAD_SCOPE], rcx
    xor eax, eax
    leave
    ret

// rt_task_new() -> record of a task that lies in the first chunk of its own region, so it goes together with that.
// The caller copies there what the task needs, sets fn and env and calls rt_spawn. In a chunk of 4 KiB almost 3 KiB
// are left for the task
FUNC rt_task_new
    PROBE
    ENTER_5 REGION_BYTES
    xor eax, eax
    .irp i, 0, 1, 2, 3, 4, 5
    mov [rsp + 8 * \i], rax
    .endr
    mov qword ptr [rsp + REGION_TOTAL], 1 // as if it belonged to a shared value: no list of the thread gets it
    mov rdi, rsp
    mov esi, TASK_BYTES
    mov edx, 16
    call rt_region_more
    mov r14, rax
    dec qword ptr [rsp + REGION_TOTAL]
    .irp i, 0, 1, 2, 3, 4, 5
    mov rax, [rsp + 8 * \i]
    mov [r14 + TASK_REGION + 8 * \i], rax
    .endr
    mov qword ptr [r14 + TASK_REGION + REGION_FIRST], 0
    call rt__thread
    mov r12, rax
    call Lchild_add
    mov rax, r14
    LEAVE_5 REGION_BYTES
    ret

// r14 = task, r12 = record of the thread: this thread holds the task, and it belongs to the scope that runs
LOCAL Lchild_add
    cmp qword ptr [rip + rt__task_closer], 0
    jne 1f
    // The first one: from now on others have to look for tasks. rt__task_closer comes last, another thread may be here as well
    lea rax, [rip + rt__scope_finish]
    mov [rip + rt__tasks + TASKS_FINISH], rax
    lea rax, [rip + rt__scopes_fail]
    mov [rip + rt__tasks + TASKS_FAIL], rax
    lea rax, [rip + rt__queues_serve]
    mov [rip + rt__tasks + TASKS_SERVE], rax
    lea rax, [rip + rt_task_drop]
    mov [rip + rt__task_closer], rax
1:  mov rcx, [r12 + THREAD_SCOPE]
    mov rdx, [rcx + SCOPE_DEADLINE]
    mov [r14 + TASK_NODE + SCOPE_OUTER], rcx
    mov [r14 + TASK_NODE + SCOPE_DEADLINE], rdx
    xor eax, eax
    mov [r14 + TASK_NODE + SCOPE_CANCEL], rax // and TASK_HELD
    mov [r14 + TASK_STATE], rax         // and no waiters
    mov [r14 + TASK_QUEUE], rax
    mov [r14 + TASK_SIBLING_BACK], rax
    mov [r14 + TASK_OWNER], r12
    mov rax, [rcx + SCOPE_CHILDREN]
    mov [r14 + TASK_SIBLING], rax
    test rax, rax
    jz 2f
    mov [rax + TASK_SIBLING_BACK], r14
2:  mov [rcx + SCOPE_CHILDREN], r14
    ret

// r14 = task in the list of its scope r13: leaves it. Changes rax, rcx
LOCAL Lchild_remove
    mov rax, [r14 + TASK_SIBLING]
    mov rcx, [r14 + TASK_SIBLING_BACK]
    test rax, rax
    jz 1f
    mov [rax + TASK_SIBLING_BACK], rcx
1:  test rcx, rcx
    jz 2f
    mov [rcx + TASK_SIBLING], rax
    jmp 3f
2:  mov [r13 + SCOPE_CHILDREN], rax
3:  mov qword ptr [r14 + TASK_OWNER], 0
    ret

// ---- start, wait, let go --------------------------------------------------------------------------------------

// rt_spawn(task): a thread of the pool will call task.fn(task.env). The record comes from rt_task_new, or it is
// memory of the caller that was zero before its first use and stays until the end of the scope. The region of the
// task may hold what it gets along
FUNC rt_spawn
    PROBE
    ENTER_5
    mov r14, rdi
    call rt__thread
    mov r12, rax
    cmp qword ptr [r14 + TASK_OWNER], 0
    jne 1f                              // rt_task_new has done this
    call Lchild_add
1:  call Lscope_look
    mov rax, [r12 + THREAD_USES]
    mov [r14 + TASK_USES], rax
    mov rax, [r14 + TASK_REGION + REGION_CHUNK]
    test rax, rax
    jz 2f
    cmp qword ptr [rax + CHUNK_LINK], NOT_LINKED
    je 2f
    mov rdi, r14                        // it was filled as a region of this thread, from now on it is none
    call rt__region_release
2:  mov r13, [r12 + THREAD_QUEUE]
    mov rdi, r13
    call rt__lock_take
    mov rax, [r13 + QUEUE_NEWEST]
    mov [r14 + TASK_PREV], rax
    mov qword ptr [r14 + TASK_NEXT], 0
    mov [r14 + TASK_QUEUE], r13
    test rax, rax
    jz 3f
    mov [rax + TASK_NEXT], r14
    jmp 4f
3:  mov [r13 + QUEUE_OLDEST], r14
4:  mov [r13 + QUEUE_NEWEST], r14
    mov r15d, [r13 + QUEUE_COUNT]
    inc r15d
    mov [r13 + QUEUE_COUNT], r15d
    mov rdi, r13
    call rt__lock_give                  // an xchg: the task is in the queue before IDLE is read, see pool.S
    YIELD_POINT
    lea rbx, [rip + rt__crew]
    cmp dword ptr [rbx + CREW_LIMIT], 1
    je 6f                               // only when this thread waits for something another one may work
    // One worker that looks is enough for one task; more tasks are worth more workers
    mov eax, [rbx + CREW_IDLE]
    sub eax, AWAKE_ZERO
    jle 5f
    cmp r15d, eax
    jbe 6f
    call rt__worker_wake
    jmp 6f
5:  call rt__somebody_wake
6:  LEAVE_5
    ret

// r12 = record of the thread: fails when a task of the current scope has failed that nobody holds. rsp is that of the frame - 8
LOCAL Lscope_look
    mov rax, [r12 + THREAD_SCOPE]
    mov rdi, [rax + SCOPE_FAILED]
    test rdi, rdi
    jnz Lscope_raise
    ret

// rt_join(task) -> 0 it has finished, 1 it failed. For the code that started the task: what the region of the task
// owns belongs to that code now, and rt_region_free or rt_task_drop gives it back. Others may wait for the task as
// long as that code holds it, and learn only how it ended
FUNC rt_join
    PROBE
    ENTER_5
    mov r14, rdi
    call rt__thread
    mov r12, rax
    call Lscope_look
    lea rbx, [rip + rt__crew]
    mov rdi, r14
    call Ltask_await
    mov rax, [r14 + TASK_OWNER]
    cmp rax, OWNER_HANDED
    je 2f
    cmp rax, r12
    jne 1f
    mov r13, [r14 + TASK_NODE + SCOPE_OUTER]
    call Lchild_remove
2:  mov qword ptr [r14 + TASK_OWNER], 0 // from here on it is like one that this thread has started
    mov rdi, r14
    call rt__region_adopt
    call Lscope_look
1:  xor eax, eax
    cmp dword ptr [r14 + TASK_STATE], STATE_FAILED
    sete al
    LEAVE_5
    ret

// rt_is_finished(task) -> 1: it has ended, with a result or a failure, else 0
FUNC rt_is_finished
    xor eax, eax
    cmp dword ptr [rdi + TASK_STATE], STATE_FINISHED // whoever sees 1 also sees what the task has written
    setae al
    ret

// rt_task_drop(task): nobody holds the task any more. Its memory is given back, now if it has ended or was not started,
// otherwise when it ends; if it fails, its scope does. Nothing happens when another thread has started it
FUNC rt_task_drop
    PROBE
    ENTER_5
    mov r14, rdi
    call rt__thread
    mov r12, rax
    mov rax, [r14 + TASK_OWNER]
    test rax, rax
    jz 1f                               // rt_join or the end of its scope has waited for it
    cmp rax, OWNER_HANDED
    je 3f
    cmp rax, OWNER_FAILED
    je 5f
    cmp rax, r12
    jne 2f
    mov r13, [r14 + TASK_NODE + SCOPE_OUTER]
    call Lchild_remove
    call Lchild_started
    jz 1f
    mov r15d, WAITER_DROPPED
    call Ltask_count
2:  LEAVE_5
    ret
1:  mov rdi, r14
    LEAVE_5
    jmp rt_region_free
5:  mov qword ptr [r14 + TASK_OWNER], OWNER_GONE // rt__graves_end does the rest
    jmp 2b
    // Its scope has counted it already. When it still runs, the thread that ends it gives its memory back
3:  movabs rdx, WAITER_DROPPED << 32
    WAITERS_ADD r14, rdx, rcx
    cmp eax, STATE_FINISHED
    jb 2b
    jne 4f
    mov rdi, r14
    lea rsi, [r14 + TASK_TRAP]
    call rt__resources_end
    test eax, eax
    jz 1b
    // It has failed and nobody has asked: this counts for the code that drops it, unless that is ending anyway
4:  mov rcx, [r12 + THREAD_SCOPE]
    cmp dword ptr [rcx + SCOPE_CANCEL], 0
    jne 1b
    xor eax, eax
    lock cmpxchg [rcx + SCOPE_FAILED], r14
    jne 1b
    jmp 2b                              // the scope has the record now

// rt_task_hand(task): the task that runs gives the number of a task it has started to another one, which may join or drop it on any
// thread. The scope that has started it goes on waiting for its end, but neither looks at its result nor gives its memory back
FUNC rt_task_hand
    PROBE
    ENTER_5
    mov r14, rdi
    call rt__thread
    mov r12, rax
    mov rax, [r14 + TASK_OWNER]
    test rax, rax
    jz 2f
    cmp rax, r12
    jne 1f                              // it was handed on before
    mov r13, [r14 + TASK_NODE + SCOPE_OUTER]
    call Lchild_remove
    mov qword ptr [r14 + TASK_OWNER], OWNER_HANDED
    mov r15d, WAITER_HANDED
    call Ltask_count
1:  LEAVE_5
    ret
    // The scope it was started in has ended and waited for it: its memory is with this thread
2:  mov qword ptr [r14 + TASK_OWNER], OWNER_HANDED
    cmp qword ptr [r14 + REGION_CHUNK], 0
    je 1b
    mov rdi, r14
    LEAVE_5
    jmp rt__region_release

// rdi = task that was started, rbx = crew, r12 = record of the thread: returns when it has ended
LOCAL Ltask_await
    ENTER_5
    mov r13, rdi
    mov r14, [r13 + TASK_QUEUE]         // before the state, see rt__queue_remove
    cmp dword ptr [r13 + TASK_STATE], STATE_FINISHED
    jae 9f
    test r14, r14
    jz 2f
    mov rdi, r14
    call rt__lock_take
    mov r15, [r13 + TASK_QUEUE]
    test r15, r15
    jz 1f
    mov rdi, r13
    mov rsi, r14
    mov rdx, [r12 + THREAD_QUEUE]
    call rt__queue_remove
1:  mov rdi, r14
    call rt__lock_give
    test r15, r15
    jz 2f
    mov rdi, r13
    call rt__task_run
    jmp 9f
    // It runs on another thread. Often it ends soon, or it has started tasks we can run
2:  mov edi, JOIN_SPIN_NS
    call rt__ticks
    mov r15, rax
    call rt__counter
    add r15, rax
3:  lea rdi, [r13 + TASK_NODE]
    mov rsi, [r13 + TASK_RUNNER]
    mov edx, TASK_NEXT
    call Lhelp
    test eax, eax
    jnz 2b
    mov ecx, JOIN_PAUSES
4:  cmp dword ptr [r13 + TASK_STATE], STATE_FINISHED
    jae 9f
    pause
    dec ecx
    jnz 4b
    call rt__counter
    cmp rax, r15
    jl 3b
    call rt_block_begin
5:  mov rax, [r13 + TASK_STATE]
    cmp eax, STATE_FINISHED
    jae 6f
    movabs rcx, WAITER_SLEEPS << 32     // the one who ends the task sees that somebody sleeps
    or rcx, rax
    lock cmpxchg [r13 + TASK_STATE], rcx
    jne 5b
    YIELD_POINT
    lea rdi, [r13 + TASK_STATE]
    mov esi, STATE_RUNNING
    mov rdx, r13
    call rt__sleep_long
    jmp 5b
6:  call rt_block_end
9:  LEAVE_5
    ret

// rdi = task that was taken from a queue, r12 = record of the thread: runs it to its end
INNER rt__task_run
    ENTER
    push r13
    push r14
    sub rsp, 16
    mov r13, rdi
    mov rax, [r13 + TASK_NODE + SCOPE_OUTER]
    cmp dword ptr [rax + SCOPE_CANCEL], 0 // before SCOPE_FAILED, see Ltask_settle
    jne 4f
    mov r14, [r12 + THREAD_USES]
    mov rax, [r13 + TASK_USES]
    mov [r12 + THREAD_USES], rax
    mov rdi, [r13 + TASK_FN]
    mov rsi, [r13 + TASK_ENV]
    xor edx, edx
    xor ecx, ecx
    lea r8, [r13 + TASK_TRAP]
    mov r9, r13
    mov r10, r13
    lea r11, [r13 + TASK_NODE]
    call rt__guard
    mov [r12 + THREAD_USES], r14
1:  lea r14d, [rax + STATE_FINISHED]
    mov rcx, [r13 + TASK_NODE + SCOPE_OUTER] // afterwards the record of a task that was handed on may be gone
    mov [rsp], rcx
    mov eax, r14d                       // and no waiters
    xchg [r13 + TASK_STATE], rax        // without a flag of others the last access: the record may be gone now
    shr rax, 32
    jz 3f
    mov [rsp + 8], eax
    test eax, WAITER_SLEEPS
    jz 2f
    lea rdi, [r13 + TASK_STATE]
    call rt__wake_all                   // the address is only a name for the system
2:  mov esi, [rsp + 8]
    and esi, ~WAITER_SLEEPS
    jz 3f
    mov rdi, r13
    mov edx, r14d
    mov rcx, [rsp]
    call Ltask_settle
3:  add rsp, 16
    pop r14
    pop r13
    LEAVE
    ret
    // The scope has failed before the task began: only what it got along has to be closed. Whoever waits for the task
    // learns of the failure that was the reason. That record stays until all tasks of the scope have ended
4:  mov rsi, [rax + SCOPE_FAILED]
    test rsi, rsi
    jz 5f                               // the code of the scope itself has failed, and it does not look here
    and rsi, -2
    add rsi, TASK_TRAP
    lea rdi, [r13 + TASK_TRAP]
    mov ecx, TRAP_BYTES / 8
    rep movsq
5:  mov rdi, r13
    call rt__region_fail
    mov eax, 1
    jmp 1b

// ---- asking to end ------------------------------------------------------------------------------------------------

// rt_cancel(task): asks the task, and those it has started, to end. Its calls of rt_wait return at once
FUNC rt_cancel
    PROBE
    mov dword ptr [rdi + TASK_NODE + SCOPE_CANCEL], 1
    jmp rt__waiting_wake

// rt_cancelled() -> 1 the code that runs was asked to end: a task or a scope around it, or the deadline has passed
FUNC rt_cancelled
    THREAD rcx, 2f
    mov rcx, [rcx + THREAD_SCOPE]
    mov rdx, [rcx + SCOPE_DEADLINE]     // those further out are not earlier
1:  mov eax, [rcx + SCOPE_CANCEL]
    test eax, eax
    jnz 3f
    mov rcx, [rcx + SCOPE_OUTER]
    test rcx, rcx
    jnz 1b
    movabs rax, FOREVER
    cmp rdx, rax
    jne 4f
2:  xor eax, eax
3:  ret
4:  ENTER
    push rdx
    sub rsp, 8
    call rt_now
    xor ecx, ecx
    cmp rax, [rbp - 8]
    setge cl
    mov eax, ecx
    leave
    ret

// rt_deadline(time) -> the time or the deadline of the scope the code runs in, whatever is earlier: a call that waits
// uses it as its own limit, and asks rt_cancelled when it is reached
FUNC rt_deadline
    mov rax, rdi
    THREAD rcx, 1f
    mov rcx, [rcx + THREAD_SCOPE]
    cmp rax, [rcx + SCOPE_DEADLINE]
    cmovg rax, [rcx + SCOPE_DEADLINE]
1:  ret
