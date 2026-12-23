// Blocks and chunks: where all memory comes from.
//
//   system -> blocks -> chunks of 4 KiB to 1 MiB -> caches of the threads -> regions
//
// A block is 1 MiB, aligned to 1 MiB, and holds chunks of one size; a chunk that is larger has
// a block of its own. The routines above this file (region.S) see chunks only.
//
// Everything threads share here is guarded by one lock, the first word of rt__pool: lists,
// headers of blocks, counters. It is taken when the cache of a thread runs empty or full, so
// for a few chunks at a time, and never while the system maps memory. The one exception is the
// table that finds the block of an address: it is written under the lock and read without.
//
// A header of a chunk lies in front of memory that belongs to the program. It is believed only
// after its stamp has been checked: the address, a secret of the process and the size, folded
// into one word. Whoever wrote over a header stops the program there, not somewhere later.
//
// Registers of the routines here that know each other: rbx = the pool, whose lock is held, r12 = list of the
// blocks that have to go, r13 = record of the thread, r14 = rank.
#include "rt.inc"

#define MAP_LEAF_BITS 14                // one table for 16 GiB of addresses
#define MAP_ROOTS (1 << (ADDRESS_BITS - 20 - MAP_LEAF_BITS))
#define MAP_LEAF_BYTES (4 << MAP_LEAF_BITS)

#define LARGE_STEP 0x10000              // sizes of large blocks: Windows begins a mapping only at such addresses, so
                                        // a block can grow where it is only when it ends at one
#define LARGE_TRIES 64                  // free large blocks that are looked at
#define KEEP_SHIFT 6                    // free blocks stay up to a 64th of the memory of the machine,
#define KEEP_MIN 0x4000000              // but at least 64 MiB
#define YIELD_PAUSES 64

ZEROS_SHARED rt__pool, POOL_BYTES, 7
ZEROS Lmap_roots, 8 * MAP_ROOTS, 7
ZEROS_SHARED rt__debug_flags, 4, 2
ZEROS_SHARED rt__quick_secret, 8, 3
ZEROS Lrooms_age, 4, 2

TEXTS
Lrooms:                                 // free chunks a thread keeps, 1 MiB first
    .byte 4, 2, 4, 4, 8, 8, 16, 16, 32
Lbatch:                                 // chunks that move together between a thread and the pool
    .byte 1, 1, 1, 1, 2, 2, 4, 4, 8

// ---- the block of an address -----------------------------------------------------------------------

// rt_block_of(address, out) -> 1 and out = start of the block, its bytes, address of the word for the
// GPU library; 0 = the address is not memory of a region
FUNC rt_block_of
    mov rax, rdi
    shr rax, ADDRESS_BITS
    jnz 9f
    mov rax, rdi
    shr rax, 20 + MAP_LEAF_BITS
    lea rcx, [rip + Lmap_roots]
    mov rcx, [rcx + 8 * rax]            // written last by rt__map_set: the table is zero or complete
    test rcx, rcx
    jz 9f
    mov rax, rdi
    shr rax, 20
    and eax, (1 << MAP_LEAF_BITS) - 1
    mov eax, [rcx + 4 * rax]
    test eax, eax
    jz 9f
    shl rax, 20
    mov rcx, [rax + BLOCK_SIZE]
    mov rdx, rdi
    sub rdx, rax
    cmp rdx, rcx
    jae 9f
    mov [rsi], rax
    mov [rsi + 8], rcx
    add rax, BLOCK_GPU
    mov [rsi + 16], rax
    mov eax, 1
    ret
9:  xor eax, eax
    ret

// rdi = block, rsi = its bytes, rdx = what the table says from now on: the block, or 0.
// The lock is held -> 0 done, 1 no memory for the table
INNER rt__map_set
    ENTER_5
    mov rax, rdi                        // the system never does that; the table could not hold it
    shr rax, ADDRESS_BITS
    jnz 8f
    mov r12, rdi
    shr r12, 20                         // first unit of 1 MiB
    lea r13, [rsi - 1]
    shr r13, 20
    add r13, r12                        // last one
    mov r14, rdx
    shr r14, 20
2:  mov rax, r12
    shr rax, MAP_LEAF_BITS
    lea r15, [rip + Lmap_roots]
    lea r15, [r15 + 8 * rax]
    mov rbx, [r15]
    test rbx, rbx
    jnz 3f
    test r14, r14
    jz 4f
    mov edi, MAP_LEAF_BYTES
    mov esi, PAGE_BYTES
    call rt__map
    test rax, rax
    jz 8f
    mov rbx, rax
    mov [r15], rbx
3:  mov eax, r12d
    and eax, (1 << MAP_LEAF_BITS) - 1
    mov [rbx + 4 * rax], r14d
    cmp r12, r13
    je 7f
    inc r12
    test r12d, (1 << MAP_LEAF_BITS) - 1
    jnz 3b
    jmp 2b
4:  or r12, (1 << MAP_LEAF_BITS) - 1    // nothing to clear in this table
    inc r12
    cmp r12, r13
    jbe 2b
7:  xor eax, eax
    LEAVE_5
    ret
8:  mov eax, 1
    LEAVE_5
    ret

// ---- blocks ----------------------------------------------------------------------------------------

// rdi = bytes, a multiple of the page size -> a block nobody else knows, 0 = memory or limit exhausted
INNER rt__block_new
    ENTER_5
    mov r14, rdi
2:  xor r12d, r12d
    LOCK_POOL
    mov rax, [rbx + POOL_TAKEN]
    mov rcx, [rbx + POOL_LIMIT]
    add rax, r14
    jc 8f
    test rcx, rcx
    jz 3f
    cmp r14, rcx
    ja 8f
    cmp rax, rcx
    ja 6f
3:  mov [rbx + POOL_TAKEN], rax         // counted before it is taken: the limit holds at any moment
    cmp rax, [rbx + POOL_PEAK]
    jbe 4f
    mov [rbx + POOL_PEAK], rax
4:  UNLOCK_POOL
    mov rdi, r14
    mov esi, BLOCK_BYTES
    call rt__map
    mov r13, rax
    LOCK_POOL
    test r13, r13
    jz 5f
    mov rdi, r13
    mov rsi, r14
    mov rdx, r13
    call rt__map_set
    test eax, eax
    jnz 12f
    mov rax, [rip + rt__secret]
    xor rax, MAGIC
    xor rax, r13
    mov [r13 + BLOCK_MAGIC], rax
    mov [r13 + BLOCK_SIZE], r14
    mov dword ptr [r13 + BLOCK_RANK], BLOCK_UNUSED
    mov rax, [rbx + POOL_ALL]
    mov [r13 + BLOCK_ALL_NEXT], rax
    mov qword ptr [r13 + BLOCK_ALL_PREV], 0
    test rax, rax
    jz 13f
    mov [rax + BLOCK_ALL_PREV], r13
13: mov [rbx + POOL_ALL], r13
    UNLOCK_POOL
    mov rax, r13
    LEAVE_5
    ret
12: mov rdi, r13
    mov rsi, r14
    xor edx, edx
    call rt__map_set
    mov rdi, r13
    mov rsi, r14
    call rt__unmap
5:  sub [rbx + POOL_TAKEN], r14
    // Free blocks of another size may stand in the way of the limit or of the system
6:  lea rcx, [rbx + POOL_LARGE]
    mov rdi, [rcx]
    test rdi, rdi
    jnz 7f
    lea rcx, [rbx + POOL_FREE]
    mov rdi, [rcx]
    test rdi, rdi
    jnz 7f
    cmp qword ptr [rbx + POOL_LEAVING], 0
    je 8f
    UNLOCK_POOL
    mov ecx, YIELD_PAUSES               // another thread gives something back at this moment
14: pause
    dec ecx
    jnz 14b
    jmp 2b
7:  mov rax, [rdi + BLOCK_NEXT]
    mov [rcx], rax
    mov rax, [rdi + BLOCK_SIZE]
    sub [rbx + POOL_KEPT], rax
    call rt__block_leave
    UNLOCK_POOL
    mov rdi, r12
    call rt__blocks_drop
    jmp 2b
8:  UNLOCK_POOL
    xor eax, eax
    LEAVE_5
    ret

// Gives a block back to the system in two steps, because that must not happen under the lock.
// First step, rdi = block no chunk of which is in use and that is in no list but the one of all
// blocks, rbx = the pool, its lock is held: the block enters the list r12
INNER rt__block_leave
    ENTER
    push r13
    push r13
    mov r13, rdi
    mov rax, [r13 + BLOCK_ALL_NEXT]
    mov rcx, [r13 + BLOCK_ALL_PREV]
    test rax, rax
    jz 2f
    mov [rax + BLOCK_ALL_PREV], rcx
2:  test rcx, rcx
    jz 3f
    mov [rcx + BLOCK_ALL_NEXT], rax
    jmp 4f
3:  mov [rbx + POOL_ALL], rax
4:  mov rsi, [r13 + BLOCK_SIZE]
    add [rbx + POOL_LEAVING], rsi
    xor edx, edx
    call rt__map_set
    mov [r13 + BLOCK_NEXT], r12
    mov r12, r13
    pop r13
    pop r13
    LEAVE
    ret

// Second step: rdi = the list, 0 = empty, the lock is not held
INNER rt__blocks_drop
    test rdi, rdi
    jnz 2f
    ret
2:  ENTER_5
    mov r12, rdi
    xor r13d, r13d
3:  mov r14, [r12 + BLOCK_SIZE]
    mov r15, [r12 + BLOCK_NEXT]
    mov rdi, [r12 + BLOCK_GPU]          // word of the GPU library
    test rdi, rdi
    jz 4f
    mov rax, [rip + rt__pool + POOL_HOOK]
    test rax, rax
    jz 4f
    mov rsi, r12
    mov rdx, r14
    call rax
4:  mov rdi, r12
    mov rsi, r14
    call rt__unmap                      // a failure would leave the memory mapped and unused
    add r13, r14
    mov r12, r15
    test r12, r12
    jnz 3b
    LOCK_POOL
    sub [rbx + POOL_TAKEN], r13         // only now: the limit holds at any moment
    sub [rbx + POOL_LEAVING], r13
    UNLOCK_POOL
    LEAVE_5
    ret

// ---- chunks of the pool --------------------------------------------------------------------------------

// Goes on if the header of \block is sound
.macro CHECK_BLOCK block, tmp
    mov \tmp, [rip + rt__secret]
    xor \tmp, MAGIC
    xor \tmp, \block
    cmp \tmp, [\block + BLOCK_MAGIC]
    jne 99f
.endm

// rdi = chunk with a checked stamp, rsi = its rank, rbx = the pool, its lock is held.
// A block that has to go enters the list r12. Keeps rsi
INNER rt__pool_push
    mov rdx, rdi
    and rdx, -BLOCK_BYTES
    CHECK_BLOCK rdx, rax
    cmp [rdx + BLOCK_RANK], esi
    jne 99f
    mov rax, [rdx + BLOCK_FREE]
    mov [rdi + CHUNK_OLDER], rax
    mov [rdx + BLOCK_FREE], rdi
    mov eax, [rdx + BLOCK_AVAIL]
    inc eax
    mov [rdx + BLOCK_AVAIL], eax
    cmp eax, [rdx + BLOCK_COUNT]
    je 3f
    cmp eax, 1
    jne 9f
    mov rax, [rbx + 8 * rsi + POOL_PARTIAL] // the first free one: the block enters the list
    mov [rdx + BLOCK_NEXT], rax
    mov qword ptr [rdx + BLOCK_PREV], 0
    test rax, rax
    jz 2f
    mov [rax + BLOCK_PREV], rdx
2:  mov [rbx + 8 * rsi + POOL_PARTIAL], rdx
    ret
    // No chunk is in use: the block can serve any size again. A block of one chunk was in no list
3:  cmp eax, 1
    je 6f
    mov rax, [rdx + BLOCK_NEXT]
    mov rcx, [rdx + BLOCK_PREV]
    test rax, rax
    jz 4f
    mov [rax + BLOCK_PREV], rcx
4:  test rcx, rcx
    jz 5f
    mov [rcx + BLOCK_NEXT], rax
    jmp 6f
5:  mov [rbx + 8 * rsi + POOL_PARTIAL], rax
6:  mov dword ptr [rdx + BLOCK_RANK], BLOCK_UNUSED
    mov rax, [rbx + POOL_KEPT]
    add rax, BLOCK_BYTES
    cmp rax, [rbx + POOL_KEEP]
    ja 7f
    mov [rbx + POOL_KEPT], rax
    mov rax, [rbx + POOL_FREE]
    mov [rdx + BLOCK_NEXT], rax
    mov [rbx + POOL_FREE], rdx
9:  ret
7:  ENTER
    push rsi
    push rsi
    mov rdi, rdx
    call rt__block_leave
    pop rsi
    pop rsi
    LEAVE
    ret
    DAMAGED

// ---- caches of the threads --------------------------------------------------------------------------------

// Once in a process, after the secret is there: limits of what is kept
INNER rt__memory_setup
    mov rax, [rip + rt__secret]
    mov [rip + rt__quick_secret], rax
    mov rax, [rip + rt__machine + MACHINE_MEMORY]
    shr rax, KEEP_SHIFT
    mov ecx, KEEP_MIN
    cmp rax, rcx
    cmovb rax, rcx
    mov [rip + rt__pool + POOL_KEEP], rax
    ret

// Fills the rows of a new thread. rdi = record of the thread
INNER rt__cache_init
    mov rax, [rip + rt__secret]
    mov [rdi + THREAD_SECRET], rax
    lea rdx, [rdi + THREAD_CACHE + 32 * RANK_MIN]
    mov esi, RANK_MIN
    mov r8d, BLOCK_BYTES
    xor r9d, r9d
2:  mov rax, [rip + rt__secret]
    xor rax, rsi
    mov [rdx + CACHE_CHUNK], r9
    mov [rdx + CACHE_ROOM], r9
    mov [rdx + CACHE_STAMP], rax
    mov [rdx + CACHE_BYTES], r8
    add rdx, 32
    shr r8, 1
    inc esi
    cmp esi, RANK_MAX
    jbe 2b
    jmp rt__rooms_set

// How many free chunks a thread may keep: less when memory is limited, so that the caches of 16
// threads hold at most an eighth of it; none when freed memory is watched, because then every
// chunk has to come by. The rows are empty. rdi = record of the thread
INNER rt__rooms_set
    mov eax, [rip + Lrooms_age]
    mov [rdi + THREAD_ROOMS_AGE], eax
    mov r8, [rip + rt__pool + POOL_LIMIT]
    shr r8, 7 + 3                       // for one thread and one size
    mov r9d, [rip + rt__debug_flags]
    lea r10, [rip + Lrooms]
    lea r11, [rdi + THREAD_CACHE + 32 * RANK_MIN + CACHE_ROOM]
    xor esi, esi
    mov ecx, 20
2:  movzx eax, byte ptr [r10 + rsi]
    test r8, r8
    jz 3f
    mov rdx, r8
    shr rdx, cl
    cmp rdx, rax
    cmovb rax, rdx
3:  test r9d, r9d
    jz 4f
    xor eax, eax
4:  mov [rdi + rsi + THREAD_ROOMS], al
    mov [r11], rax
    add r11, 32
    inc esi
    dec ecx
    cmp ecx, 12
    jae 2b
    ret

// Gives all free chunks and entries of a thread to the pool. rdi = record of the thread
INNER rt__cache_flush
    ENTER_5
    mov r13, rdi
    xor esi, esi
    call rt__entries_flush              // chunks can become free by that
    xor r12d, r12d
    LOCK_POOL
    lea r14, [r13 + THREAD_CACHE + 32 * RANK_MIN]
    mov esi, RANK_MIN                   // rt__pool_push keeps it
2:  mov r15, [r14 + CACHE_CHUNK]
    test r15, r15
    jz 4f
3:  mov rdi, r15
    mov r15, [rdi + CHUNK_OLDER]
    mov rax, [rdi + CHUNK_STAMP]
    xor rax, rdi
    cmp rax, [r14 + CACHE_STAMP]
    jne 99f
    call rt__pool_push
    test r15, r15
    jnz 3b
    mov [r14 + CACHE_CHUNK], r15
    movzx eax, byte ptr [r13 + rsi + THREAD_ROOMS - RANK_MIN]
    mov [r14 + CACHE_ROOM], rax
4:  add r14, 32
    inc esi
    cmp esi, RANK_MAX
    jbe 2b
    UNLOCK_POOL
    mov rdi, r12
    call rt__blocks_drop
    LEAVE_5
    ret
    DAMAGED

// rdi = record of the thread: follows a change of the limit or of the debug flags
INNER rt__rooms_follow
    mov eax, [rip + Lrooms_age]
    cmp eax, [rdi + THREAD_ROOMS_AGE]
    jne 2f
    ret
2:  ENTER
    push rdi
    push rdi
    call rt__cache_flush
    mov rdi, [rsp]
    call rt__rooms_set
    pop rdi
    pop rdi
    LEAVE
    ret

// rdi = record of the thread, rsi = rank, rdx = rank of the smallest chunk that will do
// -> rax = chunk for a region, rdx = its rank; rax = 0: memory or limit exhausted.
// What else the pool hands out goes into the cache of the thread
INNER rt__chunk_take
    ENTER_5 32
    mov r13, rdi
    mov r14, rsi
    mov [rsp], rsi
    mov [rsp + 8], rdx
    mov qword ptr [rsp + 16], 0         // 1 = the cache has been given back
    call rt__rooms_follow
2:  call Lcache_pop
    test rax, rax
    jnz 7f
    call Lcache_fill
    test rax, rax
    jnz 7f
    mov edi, BLOCK_BYTES
    call rt__block_new
    test rax, rax
    jz 3f
    mov r15, rax
    LOCK_POOL
    mov rax, [rbx + POOL_FREE]
    mov [r15 + BLOCK_NEXT], rax
    mov [rbx + POOL_FREE], r15
    add qword ptr [rbx + POOL_KEPT], BLOCK_BYTES
    UNLOCK_POOL
    jmp 2b                              // another thread may have been faster: then once more
    // Nothing left. Free chunks this thread keeps may make a whole block, and a chunk of
    // another size does as well: first smaller ones that are large enough, then larger ones
3:  cmp qword ptr [rsp + 16], 0
    jne 4f
    mov qword ptr [rsp + 16], 1
    mov rdi, r13
    call rt__cache_flush
    jmp 2b
4:  mov r14, [rsp + 8]
5:  cmp r14, [rsp]
    je 6f
    call Lcache_fill
    test rax, rax
    jnz 7f
6:  dec r14
    cmp r14, RANK_MIN
    jae 5b
    xor eax, eax
    jmp 9f
7:  cmp dword ptr [rip + rt__debug_flags], 0
    je 8f
    mov ecx, RANK_MAX + 12
    sub ecx, r14d
    mov esi, 1
    shl rsi, cl
    mov rdi, rax
    call rt__fill_chunk
8:  mov rdx, r14
9:  LEAVE_5 32
    ret

// r13 = record of the thread, r14 = rank -> rax = the newest free chunk of the thread, 0 = none
LOCAL Lcache_pop
    mov rcx, r14
    shl rcx, 5
    add rcx, r13
    mov rax, [rcx + CACHE_CHUNK]
    test rax, rax
    jz 2f
    mov rdx, [rax + CHUNK_STAMP]
    xor rdx, rax
    cmp rdx, [rcx + CACHE_STAMP]
    jne 99f
    mov rdx, [rax + CHUNK_OLDER]
    mov [rcx + CACHE_CHUNK], rdx
    inc qword ptr [rcx + CACHE_ROOM]
2:  ret

// r13 = record of the thread, r14 = rank -> rax = chunk from the pool, 0 = it has none.
// The cache of the thread gets a few more. Changes rbx
LOCAL Lcache_fill
    ENTER
    push r12
    push r15
    LOCK_POOL
    call Lpool_pop
    mov r15, rax
    test rax, rax
    jz 4f
    mov r11, r14
    shl r11, 5
    add r11, r13                        // the row
    lea rax, [rip + Lbatch]
    movzx r12d, byte ptr [rax + r14 - RANK_MIN]
    cmp r12, [r11 + CACHE_ROOM]
    cmova r12, [r11 + CACHE_ROOM]
3:  sub r12, 1
    jbe 4f
    call Lpool_pop
    test rax, rax
    jz 4f
    mov rdx, [r11 + CACHE_CHUNK]
    mov [rax + CHUNK_OLDER], rdx
    mov [r11 + CACHE_CHUNK], rax
    dec qword ptr [r11 + CACHE_ROOM]
    jmp 3b
4:  UNLOCK_POOL
    mov rax, r15
    pop r15
    pop r12
    LEAVE
    ret

// r14 = rank, rbx = the pool, its lock is held -> rax = chunk with a valid stamp, 0 = a block is
// needed. Changes rcx, rdx, r8, r9
LOCAL Lpool_pop
    mov r8, [rbx + 8 * r14 + POOL_PARTIAL]
    test r8, r8
    jnz 2f
    mov r8, [rbx + POOL_FREE]
    test r8, r8
    jz 8f
    mov rax, [r8 + BLOCK_NEXT]
    mov [rbx + POOL_FREE], rax
    sub qword ptr [rbx + POOL_KEPT], BLOCK_BYTES
    lea ecx, [r14 - RANK_MIN]
    mov eax, 1
    shl eax, cl
    mov [r8 + BLOCK_RANK], r14d
    mov [r8 + BLOCK_AVAIL], eax         // chunks that are free
    mov [r8 + BLOCK_COUNT], eax         // chunks there are
    xor eax, eax
    mov [r8 + BLOCK_CARVED], eax        // chunks that were used
    mov [r8 + BLOCK_FREE], rax
    mov [r8 + BLOCK_NEXT], rax
    mov [r8 + BLOCK_PREV], rax
    mov [rbx + 8 * r14 + POOL_PARTIAL], r8
2:  mov r9, [rip + rt__secret]
    xor r9, r14
    mov rax, [r8 + BLOCK_FREE]
    test rax, rax
    jz 3f
    mov rdx, [rax + CHUNK_STAMP]
    xor rdx, rax
    cmp rdx, r9
    jne 99f
    mov rdx, [rax + CHUNK_OLDER]        // next free chunk
    mov [r8 + BLOCK_FREE], rdx
    jmp 5f
    // Chunks nobody had yet are cut one by one, so that their pages are not touched before
3:  mov eax, [r8 + BLOCK_CARVED]
    inc dword ptr [r8 + BLOCK_CARVED]
    mov ecx, RANK_MAX + 12
    sub ecx, r14d                       // log2 of the size
    shl rax, cl
    jnz 4f
    mov eax, BLOCK_HEAD
4:  add rax, r8
    xor r9, rax
    mov [rax + CHUNK_STAMP], r9
5:  dec dword ptr [r8 + BLOCK_AVAIL]
    jnz 9f
    mov rdx, [r8 + BLOCK_NEXT]          // the last one: the block leaves the head of its list
    mov [rbx + 8 * r14 + POOL_PARTIAL], rdx
    test rdx, rdx
    jz 9f
    mov qword ptr [rdx + BLOCK_PREV], 0
9:  ret
8:  xor eax, eax
    ret
    DAMAGED

// rdi = record of the thread, rsi = chunks linked by CHUNK_OLDER, 0 = none: no region uses them any more
INNER rt__chunks_give
    ENTER_5
    mov r13, rdi
    mov r14, rsi
    call rt__rooms_follow
    test r14, r14
    jz 9f
2:  mov r15, r14
    mov r14, [r15 + CHUNK_OLDER]
    mov rbx, [r15 + CHUNK_STAMP]
    xor rbx, r15
    xor rbx, [r13 + THREAD_SECRET]      // the rank, if the header is sound
    jz 5f
    lea rax, [rbx - RANK_MIN]
    cmp rax, RANK_MAX - RANK_MIN
    ja 99f
    mov r12, rbx
    shl r12, 5
    add r12, r13                        // the row
    cmp dword ptr [rip + rt__debug_flags], 0
    je 3f
    mov rdi, r15
    mov rsi, [r12 + CACHE_BYTES]
    call rt__fill_chunk
3:  mov rax, [r12 + CACHE_ROOM]
    test rax, rax
    jz 4f
    dec rax
    mov [r12 + CACHE_ROOM], rax
    mov rax, [r12 + CACHE_CHUNK]
    mov [r15 + CHUNK_OLDER], rax
    mov [r12 + CACHE_CHUNK], r15
    jmp 8f
4:  call Lcache_spill
    jmp 8f
    // A chunk with a block of its own
5:  cmp dword ptr [rip + rt__debug_flags], 0
    je 6f
    mov rdi, r15
    mov rsi, [r15 - BLOCK_HEAD + BLOCK_SIZE]
    call rt__fill_chunk
6:  mov rdi, r15
    call Llarge_give
8:  test r14, r14
    jnz 2b
9:  LEAVE_5
    ret

// The cache is full: r15 = chunk, rbx = rank, r13 = thread, r12 = row. The chunk and half of the row
// go to the pool
LOCAL Lcache_spill
    ENTER_5
    mov r14, r12
    mov r12, rbx
    LOCK_POOL
    mov rsi, r12                        // rt__pool_push keeps it
    xor r12d, r12d
    mov rdi, r15
    call rt__pool_push
    movzx r15d, byte ptr [r13 + rsi + THREAD_ROOMS - RANK_MIN]
    shr r15d, 1
2:  test r15d, r15d
    jz 3f
    mov rdi, [r14 + CACHE_CHUNK]
    test rdi, rdi
    jz 3f
    mov rax, [rdi + CHUNK_STAMP]
    xor rax, rdi
    cmp rax, [r14 + CACHE_STAMP]
    jne 99f
    mov rax, [rdi + CHUNK_OLDER]
    mov [r14 + CACHE_CHUNK], rax
    inc qword ptr [r14 + CACHE_ROOM]
    call rt__pool_push
    dec r15d
    jmp 2b
3:  UNLOCK_POOL
    mov rdi, r12
    call rt__blocks_drop
    LEAVE_5
    ret

// rdi = chunk with a block of its own
LOCAL Llarge_give
    ENTER_5
    lea r13, [rdi - BLOCK_HEAD]
    xor r12d, r12d
    LOCK_POOL
    CHECK_BLOCK r13, rax
    mov dword ptr [r13 + BLOCK_RANK], RANK_LARGE
    mov dword ptr [r13 + BLOCK_AVAIL], 1 // free
    mov rax, [r13 + BLOCK_SIZE]
    add rax, [rbx + POOL_KEPT]
    cmp rax, [rbx + POOL_KEEP]
    ja 2f
    mov [rbx + POOL_KEPT], rax
    mov rax, [rbx + POOL_LARGE]
    mov [r13 + BLOCK_NEXT], rax
    mov [rbx + POOL_LARGE], r13
    jmp 3f
2:  mov rdi, r13
    call rt__block_leave
3:  UNLOCK_POOL
    mov rdi, r12
    call rt__blocks_drop
    LEAVE_5
    ret
    DAMAGED

// ---- large chunks ---------------------------------------------------------------------------------------------

// rdi = record of the thread, rsi = bytes for the region, below 2^48
// -> a chunk with a block of its own, 0 = memory or limit exhausted
INNER rt__large_take
    ENTER_5
    mov r13, rdi
    lea r14, [rsi + CHUNK_SLACK - 1 + LARGE_STEP]
    and r14, -LARGE_STEP
    LOCK_POOL
    mov rdx, r14
    shr rdx, 2
    add rdx, r14                        // at most a quarter too large
    lea rsi, [rbx + POOL_LARGE - BLOCK_NEXT]
    xor r15d, r15d
    mov ecx, LARGE_TRIES
2:  mov rdi, [rsi + BLOCK_NEXT]
    test rdi, rdi
    jz 4f
    sub ecx, 1
    jb 4f
    mov rax, [rdi + BLOCK_SIZE]
    cmp rax, r14
    jb 3f
    cmp rax, rdx
    ja 3f
    lea rdx, [rax - 1]                  // the best one so far: only a smaller one is better
    mov r15, rdi
    mov r12, rsi
3:  mov rsi, rdi
    jmp 2b
4:  test r15, r15
    jz 5f
    mov rax, [r15 + BLOCK_NEXT]
    mov [r12 + BLOCK_NEXT], rax
    mov rax, [r15 + BLOCK_SIZE]
    sub [rbx + POOL_KEPT], rax
    UNLOCK_POOL
    jmp 6f
5:  UNLOCK_POOL
    mov rdi, r14
    call rt__block_new
    mov r15, rax
    test rax, rax
    jnz 6f
    mov rdi, r13                        // free chunks of this thread may make whole blocks
    call rt__cache_flush
    mov rdi, r14
    call rt__block_new
    mov r15, rax
    test rax, rax
    jz 9f
6:  mov dword ptr [r15 + BLOCK_RANK], RANK_LARGE // one large chunk, none free
    mov dword ptr [r15 + BLOCK_AVAIL], 0
    mov dword ptr [r15 + BLOCK_SOLE], 0
    lea rax, [r15 + BLOCK_HEAD]
    mov rcx, [rip + rt__secret]
    xor rcx, rax
    mov [rax + CHUNK_STAMP], rcx
    cmp dword ptr [rip + rt__debug_flags], 0
    je 9f
    mov rdi, rax
    mov rsi, [r15 + BLOCK_SIZE]
    call rt__fill_chunk
9:  LEAVE_5
    ret

// rdi = chunk with a block of its own, rsi = bytes the region needs in it, below 2^48: tries to make the block
// longer where it is -> bytes it has got more, 0 = there is no room behind it
INNER rt__large_extend
    ENTER_5
    lea r13, [rdi - BLOCK_HEAD]
    lea r14, [rsi + CHUNK_SLACK - 1 + LARGE_STEP]
    and r14, -LARGE_STEP                // new size
    LOCK_POOL
    CHECK_BLOCK r13, rax
    cmp qword ptr [r13 + BLOCK_GPU], 0
    jne 8f                              // the GPU knows it with this size
    mov r15, [r13 + BLOCK_SIZE]
    mov r12, r14
    sub r12, r15                        // what is missing
    jbe 8f
    mov rax, [rbx + POOL_TAKEN]
    add rax, r12
    mov rcx, [rbx + POOL_LIMIT]
    test rcx, rcx
    jz 2f
    cmp rax, rcx
    ja 8f
2:  mov [rbx + POOL_TAKEN], rax         // counted before it is taken, as in rt__block_new
    cmp rax, [rbx + POOL_PEAK]
    jbe 3f
    mov [rbx + POOL_PEAK], rax
3:  UNLOCK_POOL
    mov rdi, r12
    lea rsi, [r13 + r15]
    call rt__map_at
    mov r15, rax
    LOCK_POOL
    test r15, r15
    jz 7f
    mov rdi, r13
    mov rsi, r14
    mov rdx, r13
    call rt__map_set
    test eax, eax
    jnz 6f
    mov [r13 + BLOCK_SIZE], r14
    UNLOCK_POOL
    mov rax, r12
    LEAVE_5
    ret
6:  mov rdi, r15
    mov rsi, r12
    call rt__unmap
7:  sub [rbx + POOL_TAKEN], r12
8:  UNLOCK_POOL
    xor eax, eax
    LEAVE_5
    ret
    DAMAGED

// rdi = chunk, rsi = its rank -> the end of its memory. The stamp has been checked. Changes rcx
INNER rt__chunk_end
    test esi, esi
    jz 2f
    mov ecx, RANK_MAX + 12
    sub ecx, esi
    mov rax, -1
    shl rax, cl
    not rax
    or rax, rdi
    inc rax
    ret
2:  mov rax, [rdi - BLOCK_HEAD + BLOCK_SIZE]
    lea rax, [rdi + rax - BLOCK_HEAD]
    ret

// rdi = address, rsi = bytes: when freed memory is watched it gets a pattern. An address read from it
// cannot be used, a number is conspicuous
INNER rt__fill
    cmp dword ptr [rip + rt__debug_flags], 0
    je 2f
    mov rcx, rsi
    mov eax, FILL_BYTE
    rep stosb
2:  ret

// The same for a chunk. rdi = chunk, rsi = its bytes, those of the whole block if it is a large one -> the chunk
INNER rt__fill_chunk
    mov rdx, rdi
    lea rcx, [rsi - CHUNK_HEAD]
    lea rax, [rsi - CHUNK_SLACK]
    test edi, BLOCK_HEAD                // the first chunk of a block starts behind the header of the block
    cmovnz rcx, rax
    add rdi, CHUNK_HEAD
    mov eax, FILL_BYTE
    rep stosb
    mov rax, rdx
    ret

// ---- what programs may ask for ------------------------------------------------------------------------------------

// Limit or flags have changed. This thread follows at once, others when they need the pool the next time
INNER rt__rooms_changed
    lock inc dword ptr [rip + Lrooms_age]
    THREAD rdi, 2f
    jmp rt__rooms_follow
2:  ret

// rt_memory_limit(bytes): at most so much is taken from the system for regions; 0 = no limit
// Free blocks go back at once if they are too much; what regions have already stays
FUNC rt_memory_limit
    PROBE
    ENTER_5
    mov r13, rdi
    call rt__thread
    LOCK_POOL
    mov [rbx + POOL_LIMIT], r13
    UNLOCK_POOL
    call rt__rooms_changed
    xor r12d, r12d
    LOCK_POOL
    mov r14, [rbx + POOL_KEEP]
    test r13, r13
    jz 3f
    xor ecx, ecx
    mov rax, [rbx + POOL_TAKEN]
    sub rax, r13
    cmovb rax, rcx                      // so much is above the limit
    mov rdx, [rbx + POOL_KEPT]
    sub rdx, rax
    cmovb rdx, rcx
    cmp rdx, r14
    cmovb r14, rdx
3:  jmp rt__memory_trim

// rt_memory_keep(bytes): free blocks above this go back to the system
FUNC rt_memory_keep
    PROBE
    ENTER_5
    mov r14, rdi
    xor r12d, r12d
    call rt__thread                     // sets the first value
    LOCK_POOL
    mov [rbx + POOL_KEEP], r14
    jmp rt__memory_trim

// The end of a routine that began with ENTER_5. r14 = bytes of free blocks that may stay, rbx = the pool, its lock is
// held, r12 = 0
INNER rt__memory_trim
2:  mov rax, [rbx + POOL_KEPT]
    cmp rax, r14
    jbe 4f
    lea rcx, [rbx + POOL_LARGE]
    mov rdi, [rcx]
    test rdi, rdi
    jnz 3f
    lea rcx, [rbx + POOL_FREE]
    mov rdi, [rcx]
    test rdi, rdi
    jz 4f
3:  mov rdx, [rdi + BLOCK_NEXT]
    mov [rcx], rdx
    sub rax, [rdi + BLOCK_SIZE]
    mov [rbx + POOL_KEPT], rax
    call rt__block_leave
    jmp 2b
4:  UNLOCK_POOL
    mov rdi, r12
    call rt__blocks_drop
    LEAVE_5
    ret

// rt_memory(what) -> bytes: 0 taken from the system for regions, 1 the largest value of that,
// 2 chunks regions hold now, 3 free blocks. The third is exact while no other thread allocates
FUNC rt_memory
    PROBE
    ENTER_5
    mov r14, rdi
    call rt__thread
    mov rdi, rax
    xor esi, esi
    call rt__entries_flush              // a chunk with entries is not in use when all of them are free
    LOCK_POOL
    mov r13, [rbx + POOL_TAKEN]
    test r14, r14
    jz 8f
    mov r13, [rbx + POOL_PEAK]
    cmp r14, 1
    je 8f
    mov r13, [rbx + POOL_KEPT]
    cmp r14, 3
    je 8f
    xor r13d, r13d
    cmp r14, 2
    jne 8f
    mov rdx, [rbx + POOL_ALL]
2:  test rdx, rdx
    jz 5f
    mov ecx, [rdx + BLOCK_RANK]
    test ecx, ecx
    jnz 3f
    cmp dword ptr [rdx + BLOCK_AVAIL], 0
    jne 4f
    add r13, [rdx + BLOCK_SIZE]
    jmp 4f
3:  cmp ecx, BLOCK_UNUSED
    je 4f
    mov eax, [rdx + BLOCK_COUNT]
    sub eax, [rdx + BLOCK_AVAIL]
    neg ecx
    add ecx, RANK_MAX + 12              // log2 of the size
    shl rax, cl
    add r13, rax
4:  mov rdx, [rdx + BLOCK_ALL_NEXT]
    jmp 2b
5:  UNLOCK_POOL
    call rt__cached
    xor ecx, ecx
    sub r13, rax
    cmovb r13, rcx
    mov rax, r13
    LEAVE_5
    ret
8:  UNLOCK_POOL
    mov rax, r13
    LEAVE_5
    ret

// rdi = record of a thread -> bytes of the free chunks it keeps. Changes rcx, rdx, rsi
INNER rt__cached_bytes
    lea rdx, [rdi + THREAD_CACHE + 32 * RANK_MIN]
    xor eax, eax
    xor esi, esi
2:  movzx ecx, byte ptr [rdi + rsi + THREAD_ROOMS]
    sub rcx, [rdx + CACHE_ROOM]
    imul rcx, [rdx + CACHE_BYTES]
    add rax, rcx
    add rdx, 32
    inc esi
    cmp esi, RANKS
    jb 2b
    ret

// rt_block_hook(fn): fn(word, block, bytes) is called before a block whose word for the GPU is not 0
// goes back to the system
FUNC rt_block_hook
    mov [rip + rt__pool + POOL_HOOK], rdi
    ret

// rt_debug(flags) -> the flags so far. 1 = memory is filled with a pattern when it is given back and
// before it is handed out
FUNC rt_debug
    PROBE
    ENTER
    push rdi
    push rdi
    call rt__thread
    mov eax, [rsp]
    xchg [rip + rt__debug_flags], eax
    mov [rsp + 8], rax
    // rt_region_reset takes its short way only when the stamp fits to this value
    mov rax, [rip + rt__secret]
    cmp dword ptr [rsp], 0
    je 2f
    not rax
2:  mov [rip + rt__quick_secret], rax
    call rt__rooms_changed
    pop rax
    pop rax
    LEAVE
    ret
