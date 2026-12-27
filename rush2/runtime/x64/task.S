// Running code so that it can fail: run frames, the way back from a failure, tasks on the calling thread.
//
// rt__guard calls a function. When a check fails under it, the frames in between are dropped: their regions, tasks and locks
// are found through the record of the thread, are ended, and rt__guard returns 1. Everything needed for that stands in its
// frame, the run frame (rt.inc). What it takes to end tasks and locks is called through rt__tasks.
#include "rt.inc"

ZEROS_SHARED rt__tasks, TASKS_BYTES, 3
ZEROS Lfail_hook, 8, 3

TEXTS
Llocked_text:
    .asciz "fatal: a function returned and kept the lock of a shared value\n"
Lscope_text:
    .asciz "fatal: a function returned and did not end its scope\n"
Lregion_text:
    .asciz "fatal: a function returned and did not free its region, or that of a task it had waited for\n"
Lno_guard:
    .asciz "fatal: the guard pages of a stack could not be put back\n"

// rdi = function, rsi, rdx, rcx = its arguments, r8 = record for a failure, r9 = the task that runs from
// now on, r10 = region of that task that ends when the function fails, 0 = none, r11 = the scope around
// what the function starts, 0 = that of the caller
// -> eax = 0 the function returned and all tasks it has started have ended, 1 a check failed
#define GUARD_FRAME (RUN_BYTES + 8)     // rsp is a multiple of 16 behind it
INNER rt__guard
    sub rsp, GUARD_FRAME
    mov [rsp + RUN_KEPT], rbx
    mov [rsp + RUN_KEPT + 8], rbp
    mov [rsp + RUN_KEPT + 16], r12
    mov [rsp + RUN_KEPT + 24], r13
    mov [rsp + RUN_KEPT + 32], r14
    mov [rsp + RUN_KEPT + 40], r15
    mov rbp, rsp
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    mov r15, rcx
    mov [rsp + RUN_TRAP], r8
    mov [rsp + RUN_TASK], r9
    mov [rsp + RUN_OWNED], r10
    mov [rsp + RUN_SCOPE + SCOPE_OUTER], r11
    call rt__thread
    mov rbx, rax
    // The list of regions goes on behind this frame
    mov rax, [rbx + THREAD_CHAIN]
    mov rcx, [rbx + THREAD_CHAIN + 8]
    mov [rsp + RUN_LINK], rax
    mov [rsp + RUN_LINK + 8], rcx
    lea rax, [rsp + RUN_REGION]
    mov [rbx + THREAD_CHAIN], rax
    mov [rbx + THREAD_CHAIN + 8], rsp
    lea rax, [rsp + RUN_CHUNK]
    mov [rsp + RUN_CHUNK], rax
    xor rax, [rbx + THREAD_SECRET]
    xor rax, RANK_RUN
    mov [rsp + RUN_STAMP], rax
    mov rax, [rbx + THREAD_RUN]
    mov [rsp + RUN_PREV], rax
    mov [rbx + THREAD_RUN], rsp
    mov r9, [rsp + RUN_TASK]
    mov rax, [rbx + THREAD_TASK]
    mov rcx, [rbx + THREAD_SCOPE]
    mov [rsp + RUN_TASK], rax
    mov [rsp + RUN_TASK + 8], rcx
    mov rax, [rbx + THREAD_IN_PIECE]    // and THREAD_BLOCKS
    mov [rsp + RUN_IN_PIECE], rax
    xor edx, edx
    mov rax, [rbx + THREAD_HELD]
    mov [rsp + RUN_HELD], rax
    mov [rbx + THREAD_HELD], rdx
    mov rax, [rbx + THREAD_USES]
    mov [rsp + RUN_USES], rax
    mov rax, [rbx + THREAD_OWN]
    mov [rsp + RUN_OWN], rax
    mov [rbx + THREAD_OWN], rdx
    movzx eax, byte ptr [rbx + THREAD_READS]
    mov [rsp + RUN_READS], eax
    vstmxcsr [rsp + RUN_FPCR]
    // The scope of the code
    lea rax, [rsp + RUN_SCOPE]
    mov r11, [rax + SCOPE_OUTER]
    test r11, r11
    cmovz r11, rcx
    mov [rax + SCOPE_OUTER], r11
    mov rcx, [r11 + SCOPE_DEADLINE]
    mov [rax + SCOPE_DEADLINE], rcx
    mov [rax + SCOPE_CANCEL], rdx       // and SCOPE_RUNNING
    mov [rax + SCOPE_CHILDREN], rdx
    mov [rax + SCOPE_FAILED], rdx
    mov [rbx + THREAD_TASK], r9
    mov [rbx + THREAD_SCOPE], rax
    mov rdi, r13
    mov rsi, r14
    mov rdx, r15
    call r12
    lea rax, [rsp + RUN_SCOPE]
    cmp [rbx + THREAD_SCOPE], rax
    jne 2f
    mov rcx, [rip + rt__tasks + TASKS_FINISH]
    test rcx, rcx
    jz 1f
    mov rdi, rax
    mov esi, WAITER_DROPPED
    call rcx                            // a task must not outlive the one that started it
1:  lea rax, [rsp + RUN_REGION]
    cmp [rbx + THREAD_CHAIN], rax
    jne 4f
    cmp qword ptr [rbx + THREAD_HELD], 0
    jne 3f
    movzx eax, byte ptr [rbx + THREAD_READS]
    cmp eax, [rsp + RUN_READS]
    jne 3f
    xor eax, eax
    jmp rt__guard_end
2:  lea rdi, [rip + Lscope_text]
    jmp rt__fatal
3:  lea rdi, [rip + Llocked_text]
    jmp rt__fatal
4:  lea rdi, [rip + Lregion_text]
    jmp rt__fatal

// eax = status, rbx = record of the thread, rsp = run frame
INNER rt__guard_end
    mov rcx, [rsp + RUN_LINK]
    mov rdx, [rsp + RUN_LINK + 8]
    mov [rbx + THREAD_CHAIN], rcx
    mov [rbx + THREAD_CHAIN + 8], rdx
    mov rcx, [rsp + RUN_PREV]
    mov [rbx + THREAD_RUN], rcx
    mov rcx, [rsp + RUN_TASK]
    mov rdx, [rsp + RUN_TASK + 8]
    mov [rbx + THREAD_TASK], rcx
    mov [rbx + THREAD_SCOPE], rdx
    mov rcx, [rsp + RUN_IN_PIECE]
    mov [rbx + THREAD_IN_PIECE], rcx
    mov rcx, [rsp + RUN_HELD]
    mov [rbx + THREAD_HELD], rcx
    mov rcx, [rsp + RUN_USES]
    mov [rbx + THREAD_USES], rcx
    mov rcx, [rsp + RUN_OWN]
    mov [rbx + THREAD_OWN], rcx
    mov ecx, [rsp + RUN_READS]
    mov [rbx + THREAD_READS], cl
    vldmxcsr [rsp + RUN_FPCR]
    mov rbx, [rsp + RUN_KEPT]
    mov rbp, [rsp + RUN_KEPT + 8]
    mov r12, [rsp + RUN_KEPT + 16]
    mov r13, [rsp + RUN_KEPT + 24]
    mov r14, [rsp + RUN_KEPT + 32]
    mov r15, [rsp + RUN_KEPT + 40]
    add rsp, GUARD_FRAME
    ret

// A check has failed and its record is complete. rdi = record of the thread, rsp = below everything
// that is still needed; the frames above it are dead up to the run frame. Does not return
INNER rt__unwind
    mov rbx, rdi
    mov r12, [rbx + THREAD_RUN]
    test r12, r12
    jz 5f
    // The clean-up goes on below the frames, so that the regions in them stay readable. When there
    // is little left (or nothing: stack overflow) it uses the stack for such cases
    mov rax, rsp
    sub rax, rbx
    cmp rax, THREAD_BYTES
    jb 1f                               // already there
    mov rax, rsp
    sub rax, [rbx + THREAD_STACK_LOW]
    cmp rax, RESCUE_BYTES
    jge 1f                              // signed: rsp may be below the end
    lea rsp, [rbx + THREAD_BYTES]
    mov gs:[TEB_STACK_HIGH], rsp
    lea rax, [rbx + THREAD_RESCUE_LOW]
    mov gs:[TEB_STACK_LOW], rax
    lea rax, [rbx + THREAD_RESCUE_END]
    mov gs:[TEB_STACK_END], rax
    mov dword ptr gs:[TEB_GUARANTEE], RESCUE_GUARD_BYTES - PAGE_BYTES
1:  and rsp, -16
    push 0                              // a frame record: the callers end at the run frame
    push r12
    mov rbp, rsp
    mov rax, [rip + rt__tasks + TASKS_UNLOCK]
    test rax, rax
    jz 11f
    mov rdi, rbx
    call rax                            // first, because others may wait for them
11: xor r13d, r13d                      // records of tasks, which stay until all entries are closed
    lea rax, [r12 + RUN_SCOPE]
    mov rcx, [rip + rt__tasks + TASKS_FAIL]
    test rcx, rcx
    jz 12f
    mov rdi, rbx
    call rcx                            // before the regions: the tasks use memory of them
    mov r13, rax
    jmp 13f
12: mov [rbx + THREAD_SCOPE], rax       // scopes without tasks
13: mov rax, [rip + Lfail_hook]
    test rax, rax
    jz 2f
    call rax                            // and so may work on another device
2:  mov rdi, [rbx + THREAD_CHAIN]
    lea rax, [r12 + RUN_REGION]
    cmp rdi, rax
    je 3f
    test rdi, rdi
    jz 99f
    // The region of a task this code has waited for: its record may stand in entries further out
    mov rax, [rdi + REGION_CHUNK]
14: mov rcx, rax
    mov rax, [rcx + CHUNK_OLDER]
    test rax, rax
    jnz 14b
    add rcx, CHUNK_HEAD
    cmp rcx, rdi
    jne 15f
    mov r14, rdi
    call rt__region_release
    mov rdi, r14
    mov rsi, r13
    call rt__grave_add
    mov r13, rax
    jmp 2b
15: call rt__region_end
    jmp 2b
3:  mov rdi, [r12 + RUN_OWNED]
    test rdi, rdi
    jz 16f
    call rt__region_fail
16: mov rdi, r13
    call rt__graves_end
4:  call rt_flush
    mov eax, [rbx + THREAD_BLOCKS]
    cmp eax, [r12 + RUN_BLOCKS]
    jbe 17f
    call rt_block_end                   // it failed between rt_block_begin and rt_block_end
    jmp 4b
17:
    // Back to the ordinary stack, with new guard pages: an overflow has opened the old ones
    mov rax, rsp
    sub rax, rbx
    cmp rax, THREAD_BYTES
    jae 6f
    mov rax, r12
    sub rax, rbx
    cmp rax, THREAD_BYTES
    jb 6f                               // the run frame lies on this stack as well
    mov rdi, rbx
    call rt__stack_guard
    test eax, eax
    jz 7f
    mov rsp, r12
    mov rax, [rbx + THREAD_STACK_HIGH]
    mov gs:[TEB_STACK_HIGH], rax
    mov rax, [rbx + THREAD_STACK_LOW]
    mov gs:[TEB_STACK_LOW], rax
    mov rax, [rbx + THREAD_STACK_END]
    mov gs:[TEB_STACK_END], rax
    mov eax, [rbx + THREAD_GUARANTEE]
    mov gs:[TEB_GUARANTEE], eax
6:  mov rsp, r12
    mov rbp, r12
    mov eax, 1
    jmp rt__guard_end
    // Code that was not started by rt_run: nobody can go on
5:  lea rdi, [rbx + THREAD_TRAP]
    and rsp, -16
    call rt__trap_exit
7:  lea rdi, [rip + Lno_guard]
    jmp rt__fatal
    DAMAGED

// rt_fail_hook(fn): fn() is called on the thread of every task that fails, before its regions and frames go. What
// still uses their memory without being a task has to end there: launches on a GPU
FUNC rt_fail_hook
    mov [rip + Lfail_hook], rdi
    ret

// rdi = region record of a task that has ended and is in no list of a thread, rsi = records so far -> rax = records with it.
// A record in memory of its own region (rt_task_new) waits; one in a frame has no entry, and its region goes at once
INNER rt__grave_add
    mov rax, [rdi + REGION_CHUNK]
    test rax, rax
    jz 2f
1:  mov rcx, rax
    mov rax, [rcx + CHUNK_OLDER]
    test rax, rax
    jnz 1b
    add rcx, CHUNK_HEAD
    cmp rcx, rdi
    jne 2f
    mov [rdi + TASK_SIBLING], rsi
    mov qword ptr [rdi + TASK_OWNER], OWNER_FAILED
    mov rax, rdi
    ret
2:  ENTER
    push rsi
    sub rsp, 8
    call rt__region_end
    mov rax, [rbp - 8]
    leave
    ret

// rdi = the records: all regions of the code that failed have ended. First all their resources, because these may be tasks of the
// list as well. A record that somebody still holds stays with him: rt_task_drop gives it back
INNER rt__graves_end
    test rdi, rdi
    jnz 1f
    ret
1:  ENTER_5
    mov r12, rdi
    mov r13, rdi
2:  mov rdi, r13
    xor esi, esi
    call rt__resources_end
    mov r13, [r13 + TASK_SIBLING]
    test r13, r13
    jnz 2b
3:  mov rdi, r12
    mov r12, [r12 + TASK_SIBLING]
    mov rax, [rdi + TASK_OWNER]
    mov qword ptr [rdi + TASK_OWNER], 0
    cmp rax, OWNER_GONE
    je 5f
    cmp dword ptr [rdi + TASK_HELD], 0
    jne 4f
5:  call rt_region_free
4:  test r12, r12
    jnz 3b
    LEAVE_5
    ret

// rdi = region of code that failed: its resources are closed, its memory is given back. A failure while
// a resource is closed ends only that; the first failure is the one that is reported
INNER rt__region_end
    ENTER
    push rdi
    sub rsp, 8
    xor esi, esi
    call rt__resources_end
    mov rdi, [rbp - 8]
    leave
    jmp rt_region_free

// rdi = region of a task that failed: the same, but the record of the task stays when it lies in the region
INNER rt__region_fail
    ENTER
    push rdi
    sub rsp, 8
    xor esi, esi
    call rt__resources_end
    mov rdi, [rbp - 8]
    leave
    jmp rt__region_strip

// rdi = region, rsi = record for the first failure, 0 = nobody asks: closes all resources, whatever happens
// -> eax = 1: one could not be closed
INNER rt__resources_end
    xor eax, eax
    cmp [rdi + REGION_FINS], rax
    jne 1f
    ret
1:  ENTER_5
    mov r12, rdi
    mov r13, rsi
    xor r14d, r14d
    call rt__thread
    mov rbx, rax
2:  mov rsi, [r12 + REGION_FINS]
    test rsi, rsi
    jz 3f
    lea rdi, [rip + rt_entry_end]
    lea r8, [rbx + THREAD_TRAP]
    test r13, r13
    cmovnz r8, r13
    mov r9, [rbx + THREAD_TASK]
    xor r10d, r10d
    xor r11d, r11d
    call rt__guard
    test eax, eax
    jz 2b
    mov r14d, 1
    xor r13d, r13d
    jmp 2b
3:  mov eax, r14d
    LEAVE_5
    ret

// ---- tasks on the calling thread --------------------------------------------------------------

// rt_run(task, fn, env) -> 0 fn(env) returned, 1 a check failed: the record is in the task, its
// region is empty
FUNC rt_run
    ENTER_5
    mov r12, rdi
    mov [r12 + TASK_FN], rsi
    mov [r12 + TASK_ENV], rdx
    mov dword ptr [r12 + TASK_STATE], STATE_RUNNING
    mov qword ptr [r12 + TASK_OWNER], 0
    call rt__thread
    mov rax, [rax + THREAD_SCOPE]
    mov rcx, [rax + SCOPE_DEADLINE]
    lea r11, [r12 + TASK_NODE]
    mov [r11 + SCOPE_OUTER], rax
    mov [r11 + SCOPE_DEADLINE], rcx
    mov dword ptr [r11 + SCOPE_CANCEL], 0
    mov rdi, [r12 + TASK_FN]
    mov rsi, [r12 + TASK_ENV]
    lea r8, [r12 + TASK_TRAP]
    mov r9, r12
    mov r10, r12
    call rt__guard
    lea ecx, [rax + STATE_FINISHED]
    mov [r12 + TASK_STATE], ecx
    LEAVE_5
    ret

// rt_region_own() -> the region where the running code may take memory that lives as long as its task: that of the task
// record, or the one rt_region_use has named. Never 0 in code that a task runs.
// Changes only rax and rcx
FUNC rt_region_own
    THREAD rcx, 2f
    mov rax, [rcx + THREAD_OWN]
    test rax, rax
    jnz 1f
    mov rax, [rcx + THREAD_TASK]        // its region is the first field
1:  ret
2:  xor eax, eax
    ret

// rt_region_use(region) -> what it was before: until it is called again, rt_region_own gives this region, 0 = that of the
// task. A piece of a parallel loop runs for the task that waits for it, often on another thread, so it has a region of
// its own meanwhile. A run frame begins without one and puts back the one from before, also when its code fails
FUNC rt_region_use
    THREAD rcx, 1f
    mov rax, [rcx + THREAD_OWN]
    mov [rcx + THREAD_OWN], rdi
    ret
1:  xor eax, eax
    ret

// ---- bounds of what code may open: docs/system.md, section 3 ------------------------------------

// rt_uses_begin(record): the function that begins may open only what the rights in the record cover, and so may
// everything it calls or starts. The record lies in its frame; word 0 is for the record around it, the rest is read by
// the library. A failure takes the records of the frames it drops off the list
FUNC rt_uses_begin
    THREAD rax, 2f
1:  mov rcx, [rax + THREAD_USES]
    mov [rdi], rcx
    mov [rax + THREAD_USES], rdi
    ret
2:  ENTER
    push rdi
    sub rsp, 8
    call rt__thread
    mov rdi, [rbp - 8]
    leave
    jmp 1b

// rt_uses_end(record): the function returns
FUNC rt_uses_end
    THREAD rax, 1f
    mov rcx, [rdi]
    mov [rax + THREAD_USES], rcx
1:  ret

// rt_uses() -> newest record that holds for the code that runs, 0 = none
FUNC rt_uses
    THREAD rax, 1f
    mov rax, [rax + THREAD_USES]
    ret
1:  xor eax, eax
    ret
