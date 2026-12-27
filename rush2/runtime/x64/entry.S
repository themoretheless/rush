// Resources of regions: what has to be closed, a file, a socket, a library. Each one that is open has an entry in
// the list of its region, and fn(value) is called when the region ends, the newest entry first.
//
// Compiled code holds the address of the entry, and that stands for the resource: the first word is the value. An
// entry does not lie in the memory of its region, because it can move to another one. It comes from a chunk of 4 KiB
// that holds nothing but entries:
//
//   thread.ENTRIES   free entries of the thread, used without a lock; above ENTRIES_MOST some of them go back
//   chunk.STOCK      free entries of a chunk, under the lock of the pool. POOL_STOCK is the list of the chunks that
//                    have any; a chunk whose entries are all free leaves it and goes back like the chunk of a region
//
// So it does not matter which thread opens and which one closes, and nothing stays when threads end.
//
// Every entry carries a stamp, another one while it is free. It is compared before a list is changed: the second end
// of the same entry stops the process, and so does an entry something has written over.
#include "rt.inc"

#define ENTRIES_MOST 64                 // free entries a thread keeps
#define ENTRIES_BATCH 32                // so many move together

// Goes on when \entry has the stamp for \state. Changes \tmp
.macro CHECK_ENTRY entry, state, tmp
    mov \tmp, [rip + rt__secret]
    xor \tmp, \entry
    xor \tmp, [\entry + ENTRY_STAMP]
    cmp \tmp, \state
    jne 99f
.endm

// Address of rt_task_drop, 0 = this program has no tasks. Who makes the first task sets it: a program that only has
// files is to be linked without the routines of tasks
ZEROS_SHARED rt__task_closer, 8, 3

// ---- what compiled code calls ---------------------------------------------------------------------------

// rt_region_close(region, fn, value) -> entry: fn(value) is called when the region ends, if not earlier. When there
// is no memory for the entry the resource is closed at once and the task fails
FUNC rt_region_close
    PROBE
    ENTER_5
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    cmp qword ptr [rbx + REGION_CHUNK], 0
    jne 2f
    call rt__region_begin               // the thread knows only regions that have a chunk
    test rax, rax
    jz 4f
2:  call rt__thread
    mov rdi, rax
    call Lentry_take
    test rax, rax
    jz 4f
    mov [rax + ENTRY_VALUE], r13
    mov [rax + ENTRY_FN], r12
    cmp r12, [rip + rt__task_closer]
    jne 3f
    mov dword ptr [r13 + TASK_HELD], 1  // see rt__graves_end
3:  mov rdi, rax
    mov rsi, rbx
    call rt__entry_link
    mov rax, rdi
    LEAVE_5
    ret
4:  mov rdi, r13
    call r12
    mov esi, ENTRY_BYTES
    call rt__exhausted

// rdi = record of the thread -> rax = an entry in no list, 0 = there is no memory
LOCAL Lentry_take
    mov rax, [rdi + THREAD_ENTRIES]     // the newest free one
    test rax, rax
    jz 2f
    CHECK_ENTRY rax, ENTRY_FREE, rcx
    mov rcx, [rax + ENTRY_NEXT]
    mov [rdi + THREAD_ENTRIES], rcx
    dec qword ptr [rdi + THREAD_ENTRIES_COUNT]
    xor qword ptr [rax + ENTRY_STAMP], ENTRY_FREE ^ ENTRY_LIVE
    ret
2:  ENTER
    push rdi
    push rdi
    call Lentries_fetch
    pop rdi
    pop rdi
    LEAVE
    test eax, eax
    jnz Lentry_take
    ret
    DAMAGED

// rdi = record of a thread without free entries -> 1: it has some, 0: there is no memory
LOCAL Lentries_fetch
    PROBE
    ENTER_5
    mov r12, rdi
    LOCK_POOL
    xor r13d, r13d                      // the entries for the thread
    xor r14d, r14d                      // and their number
2:  mov r15, [rbx + POOL_STOCK]
    test r15, r15
    jz 5f
    mov rax, [r15 + STOCK_FREE]
3:  mov rcx, [rax + ENTRY_NEXT]
    mov [rax + ENTRY_NEXT], r13
    mov r13, rax
    mov rax, rcx
    inc r14d
    dec dword ptr [r15 + STOCK_COUNT]
    jz 4f
    cmp r14d, ENTRIES_BATCH
    jne 3b
4:  mov [r15 + STOCK_FREE], rax
    cmp dword ptr [r15 + STOCK_COUNT], 0
    jne 5f
    mov rdi, r15
    call rt__stock_unlink               // this chunk has none left
    cmp r14d, ENTRIES_BATCH
    jne 2b
5:  UNLOCK_POOL
    test r14d, r14d
    jz 6f
    mov [r12 + THREAD_ENTRIES], r13
    mov [r12 + THREAD_ENTRIES_COUNT], r14
    mov eax, 1
    LEAVE_5
    ret
    // A new chunk for all. This thread takes its entries from it before anybody else gets the lock: a chunk goes back when an entry
    // returns to it, so one that nobody takes from would stay for good
6:  mov rdi, r12
    mov esi, RANK_MAX
    mov edx, RANK_MAX
    call rt__chunk_take
    test rax, rax
    jz 9f
    mov r15, rax
    call Lstock_cut
    LOCK_POOL
    mov rdi, r15
    call rt__stock_link
    jmp 2b                              // r13 and r14 are still 0
9:  LEAVE_5
    ret

// r15 = new chunk: divides its first 4 KiB into entries. It has more only when memory has become scarce
LOCAL Lstock_cut
    mov r8, [rip + rt__secret]
    xor r8, ENTRY_FREE
    lea rax, [r15 + STOCK_HEAD]
    mov rcx, r15
    or rcx, STOCK_SPAN - 1
    sub rcx, ENTRY_BYTES - 1            // no entry begins behind this address
    xor edx, edx
    xor esi, esi
2:  mov rdi, r8
    xor rdi, rax
    mov [rax + ENTRY_STAMP], rdi
    mov [rax + ENTRY_NEXT], rdx
    mov rdx, rax
    inc esi
    add rax, ENTRY_BYTES
    cmp rax, rcx
    jbe 2b
    mov [r15 + STOCK_COUNT], esi
    mov [r15 + STOCK_ALL], esi
    mov [r15 + STOCK_FREE], rdx
    ret

// rt_entry_close(entry) -> result of fn(value), 0 when the resource was closed before. The value is -1 from now on,
// the entry stays where it is
FUNC rt_entry_close
    CHECK_ENTRY rdi, ENTRY_LIVE, rax
    mov rax, [rdi + ENTRY_FN]
    test rax, rax
    jz 2f
    mov rcx, [rdi + ENTRY_VALUE]
    mov qword ptr [rdi + ENTRY_VALUE], -1 // first: if fn fails, the clean-up does not call it again
    mov qword ptr [rdi + ENTRY_FN], 0
    mov rdi, rcx
    jmp rax
2:  ret                                 // rax = 0
    DAMAGED

// rt_entry_end(entry): the variable that holds the resource ends. Closes it if it is still open; the entry is gone
FUNC rt_entry_end
    PROBE
    ENTER_5
    mov rbx, rdi
    call rt__entry_unlink
    mov r12, [rbx + ENTRY_VALUE]
    mov r13, [rbx + ENTRY_FN]
    call rt__thread
    mov rdi, rax
    mov rsi, rbx
    call Lentry_give
    mov rdi, r12
    mov rax, r13
    LEAVE_5
    test rax, rax
    jz 2f
    jmp rax
2:  ret

// rdi = record of the thread, rsi = entry in no list whose stamp was checked. Whoever still reads the value gets -1
LOCAL Lentry_give
    mov rax, [rip + rt__secret]
    xor rax, rsi
    xor rax, ENTRY_FREE
    mov [rsi + ENTRY_STAMP], rax
    mov qword ptr [rsi + ENTRY_VALUE], -1
    mov qword ptr [rsi + ENTRY_FN], 0
    mov rax, [rdi + THREAD_ENTRIES]
    mov [rsi + ENTRY_NEXT], rax
    mov [rdi + THREAD_ENTRIES], rsi
    inc qword ptr [rdi + THREAD_ENTRIES_COUNT]
    cmp qword ptr [rdi + THREAD_ENTRIES_COUNT], ENTRIES_MOST
    ja 2f
    ret
2:  mov esi, ENTRIES_MOST - ENTRIES_BATCH
    jmp rt__entries_flush

// rt_entry_hand(entry, region): rt_entry_move for code of another task: a task in the entry gets a new owner (rt_task_hand)
FUNC rt_entry_hand
    PROBE
    CHECK_ENTRY rdi, ENTRY_LIVE, rax
    mov rax, [rdi + ENTRY_FN]
    test rax, rax
    jz 2f                               // it was closed: there is no task any more
    cmp rax, [rip + rt__task_closer]
    jne 2f
    ENTER
    push rdi
    push rsi
    mov rdi, [rdi + ENTRY_VALUE]
    call rt_task_hand
    pop rsi
    pop rdi
    LEAVE
2:  jmp rt_entry_move
    DAMAGED

// rt_entry_move(entry, region): the resource belongs to that region from now on, as its newest one
FUNC rt_entry_move
    PROBE
    ENTER_5
    mov rbx, rdi
    mov r12, rsi
    cmp qword ptr [r12 + REGION_CHUNK], 0
    jne 2f
    mov rdi, r12
    call rt__region_begin
    test rax, rax
    jz 3f                               // it stays where it is, where the clean-up finds it
2:  mov rdi, rbx
    call rt__entry_unlink
    mov rdi, rbx
    mov rsi, r12
    call rt__entry_link
    LEAVE_5
    ret
3:  mov esi, ENTRY_BYTES
    call rt__exhausted

// ---- the list of a region ----------------------------------------------------------------------------------

// rdi = entry in no list, rsi = region with a chunk: its newest one. Keeps rdi
INNER rt__entry_link
    mov rax, [rsi + REGION_FINS]
    mov [rdi + ENTRY_NEXT], rax
    lea rcx, [rsi + REGION_FINS]
    mov [rdi + ENTRY_BACK], rcx
    test rax, rax
    jz 2f
    lea rcx, [rdi + ENTRY_NEXT]
    mov [rax + ENTRY_BACK], rcx
2:  mov [rsi + REGION_FINS], rdi
    ret

// rdi = entry: leaves the list of its region
INNER rt__entry_unlink
    CHECK_ENTRY rdi, ENTRY_LIVE, rax
    mov rax, [rdi + ENTRY_NEXT]
    mov rcx, [rdi + ENTRY_BACK]
    cmp [rcx], rdi
    jne 99f
    mov [rcx], rax
    test rax, rax
    jz 2f
    mov [rax + ENTRY_BACK], rcx
2:  ret
    DAMAGED

// rdi = region: closes its resources, the newest first. Each one leaves the list before it is closed: when that fails,
// the clean-up goes on with the next one
INNER rt__entries_close
    ENTER
    push rbx
    push rbx
    mov rbx, rdi
2:  mov rdi, [rbx + REGION_FINS]
    test rdi, rdi
    jz 3f
    call rt_entry_end
    jmp 2b
3:  pop rbx
    pop rbx
    LEAVE
    ret

// rdi = region with a chunk, rsi = region that ends: the entries of the second one are the newest of the first one
INNER rt__entries_join
    mov rax, [rsi + REGION_FINS]
    test rax, rax
    jz 5f
    mov qword ptr [rsi + REGION_FINS], 0
    mov rcx, rax
2:  mov rdx, [rcx + ENTRY_NEXT]
    test rdx, rdx
    jz 3f
    mov rcx, rdx
    jmp 2b
3:  add rcx, ENTRY_NEXT                 // behind the oldest one come those the first region has
    mov rdx, [rdi + REGION_FINS]
    mov [rcx], rdx
    test rdx, rdx
    jz 4f
    mov [rdx + ENTRY_BACK], rcx
4:  mov [rdi + REGION_FINS], rax
    lea rcx, [rdi + REGION_FINS]
    mov [rax + ENTRY_BACK], rcx
5:  ret

// ---- free entries ------------------------------------------------------------------------------------------------

// rdi = record of a thread, rsi = so many free entries it may keep: the others go back to their chunks
INNER rt__entries_flush
    cmp [rdi + THREAD_ENTRIES_COUNT], rsi
    ja 2f
    ret
2:  PROBE
    ENTER_5
    mov r12, rdi
    mov r13, rsi
    xor r14d, r14d                      // chunks whose entries are all free
    LOCK_POOL
3:  cmp [r12 + THREAD_ENTRIES_COUNT], r13
    jbe 6f
    mov rdx, [r12 + THREAD_ENTRIES]
    CHECK_ENTRY rdx, ENTRY_FREE, rax
    mov rax, [rdx + ENTRY_NEXT]
    mov [r12 + THREAD_ENTRIES], rax
    dec qword ptr [r12 + THREAD_ENTRIES_COUNT]
    mov r15, rdx
    and r15, -STOCK_SPAN
    test r15d, BLOCK_BYTES - 1
    jnz 4f
    add r15, BLOCK_HEAD                 // the first chunk of a block begins behind the header of the block
4:  mov rax, [r15 + STOCK_FREE]
    mov [rdx + ENTRY_NEXT], rax
    mov [r15 + STOCK_FREE], rdx
    mov eax, [r15 + STOCK_COUNT]
    inc eax
    mov [r15 + STOCK_COUNT], eax
    mov rdi, r15
    cmp eax, [r15 + STOCK_ALL]
    je 5f
    cmp eax, 1
    jne 3b
    call rt__stock_link
    jmp 3b
5:  call rt__stock_unlink
    mov [r15 + CHUNK_OLDER], r14
    mov r14, r15
    jmp 3b
6:  UNLOCK_POOL
    mov rdi, r12
    mov rsi, r14
    call rt__chunks_give
    LEAVE_5
    ret
    DAMAGED

// rdi = chunk with entries, rbx = the pool, its lock is held: into the list of those with free entries
INNER rt__stock_link
    mov rax, [rbx + POOL_STOCK]
    mov [rdi + CHUNK_OLDER], rax
    mov qword ptr [rdi + STOCK_NEWER], 0
    test rax, rax
    jz 2f
    mov [rax + STOCK_NEWER], rdi
2:  mov [rbx + POOL_STOCK], rdi
    ret

// The same: out of it
INNER rt__stock_unlink
    mov rax, [rdi + CHUNK_OLDER]
    mov rcx, [rdi + STOCK_NEWER]
    test rax, rax
    jz 2f
    mov [rax + STOCK_NEWER], rcx
2:  test rcx, rcx
    jz 3f
    mov [rcx + CHUNK_OLDER], rax
    ret
3:  mov [rbx + POOL_STOCK], rax
    ret
