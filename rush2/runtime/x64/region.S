// Regions: memory that is given back as a whole. The resources that are closed with it: entry.S.
//
// Compiled code takes memory from the current chunk by itself; it calls rt_region_more when the
// chunk is full. The path that matters is short: the size tells the rank of the next chunk, the
// cache of the thread has one, the region takes it. Everything else is done by ordinary routines
// behind a frame that saves all registers.
//
// What a failed task leaves behind must be found, and allocation must not pay for it. So only the
// step from "no chunk" to "first chunk" and back touches a list of the thread:
//
//   thread.CHAIN -> innermost region -> next one -> ... -> run frame -> regions of the frames
//                                                          above it -> ... -> end of the list
//
// Each link is a pair (region, key) and stands in the header of the newest chunk of the region in
// front. The key is the address of the region, or of the run frame: the stack grows down, so the
// list is sorted and its first key tells whether a new region belongs at the head. Regions that do
// not lie on the stack of the thread:
//   - the region of a task that runs on another thread than the one that waits for it: in no list
//     (NOT_LINKED), rt__guard and rt_join know it from the task;
//   - the same after rt_join: it belongs to the waiting frame, its key is that of the run frame - 16;
//   - the region of a shared value (bit 0 of its total): in no list, because it outlives the task.
//
// The current area (cur to end) is the rest of the newest chunk, with two exceptions: a large chunk holds a
// single piece and is never the current area, and a region to which pieces came back (pieces.S) goes on
// wherever there was room.
//
// The routines around the list of the thread take its record in r11 and leave r11, rdi and rsi alone.
#include "rt.inc"

#define SIZE_LIMIT_BITS 47              // larger requests cannot be met and could overflow
#define SPREAD_LEAST 0x20000            // pieces from here on begin at another place in a page than the one before
#define SPREAD_STEP 2496                // so far on, modulo a page: a multiple of 64, the golden section of a page
#define SPREAD_MASK 0xFC0

ZEROS Lspread, 4, 2

// The record is empty from now on. Changes rax
.macro CLEAR_REGION region
    xor eax, eax
    mov [\region + REGION_CUR], rax
    mov [\region + REGION_END], rax
    mov [\region + REGION_CHUNK], rax
    mov [\region + REGION_FINS], rax
    mov [\region + REGION_TOTAL], rax
    mov [\region + REGION_FIRST], rax
.endm

// Goes on with the header of a chunk that is in use: \header = chunk, r11 = record of the thread. \rank = its rank
.macro CHECK_CHUNK header, rank
    mov \rank, [\header + CHUNK_STAMP]
    xor \rank, [r11 + THREAD_SECRET]
    xor \rank, \header
    cmp \rank, RANK_MAX
    ja 99f
.endm

TEXTS
Lframe_text:
    .asciz "fatal: a region with memory of a frame was handed over\n"
Lused_text:
    .asciz "fatal: a region was handed over to a record that is not empty\n"

// ---- new memory ------------------------------------------------------------------------------

// rt_region_more(region, size, align) -> address. Keeps
FUNC rt_region_more
    THREAD r11, Lmore_slow
    test byte ptr [rdi + REGION_FIRST], 1
    jnz Lmore_pieces
    mov rax, rsi
    add rax, CHUNK_SLACK - 1
    jc Lmore_slow
    cmp rdx, 16
    ja Lmore_slow
    or rax, [rdi + REGION_TOTAL]        // twice as much as the region has, but enough for the size
    // rax = the size that decides, r11 = record of the thread
Lmore_rank:
    cmp rsi, SPREAD_LEAST
    jae Lmore_slow
    mov rcx, rax
    shr rcx, 20
    jnz Lmore_slow_16
    shr rax, 12
    lzcnt rax, rax
    shl rax, 5
    add rax, r11                        // the row of this rank
    mov rdx, [rax + CACHE_CHUNK]
    test rdx, rdx
    jz Lmore_slow_16
    mov rcx, [rdx + CHUNK_STAMP]
    xor rcx, rdx
    cmp rcx, [rax + CACHE_STAMP]
    jne 99f
    cmp byte ptr [rsp - 128], 0         // the stack has room for label 5: nothing may end half done
    mov rcx, [rdx + CHUNK_OLDER]        // next free chunk
    mov [rax + CACHE_CHUNK], rcx
    inc qword ptr [rax + CACHE_ROOM]
    mov rcx, [rax + CACHE_BYTES]
    add [rdi + REGION_TOTAL], rcx
    dec rcx
    or rcx, rdx
    inc rcx                             // the end: the first chunk of a block does not start at a multiple
    mov [rdi + REGION_END], rcx
    mov rcx, [rdi + REGION_CHUNK]
    test rcx, rcx
    jz 4f
    mov rax, [rcx + CHUNK_LINK]
    mov r11, [rcx + CHUNK_LINK_KEY]
2:  mov [rdx + CHUNK_LINK], rax
    mov [rdx + CHUNK_LINK_KEY], r11
3:  mov [rdx + CHUNK_OLDER], rcx
    mov [rdi + REGION_CHUNK], rdx
    lea rax, [rdx + CHUNK_HEAD]
    add rsi, 15
    and rsi, -16
    add rsi, rax
    mov [rdi + REGION_CUR], rsi
    ret
    // The first chunk of a region, rcx = 0. Usually the region is deeper in the stack than all others
4:  test byte ptr [rdi + REGION_TOTAL], 1
    jnz 6f
    cmp rsp, rdi
    ja 5f
    mov rax, [r11 + THREAD_CHAIN + 8]
    cmp rdi, rax
    jae 5f
    mov [rdx + CHUNK_LINK_KEY], rax
    mov rax, [r11 + THREAD_CHAIN]
    mov [rdx + CHUNK_LINK], rax
    mov [r11 + THREAD_CHAIN], rdi
    mov [r11 + THREAD_CHAIN + 8], rdi
    jmp 3b
5:  ENTER
    push r8
    push r9
    push r10
    push rdx
    call rt__chain_insert
    mov r11, rdx
    pop rdx
    pop r10
    pop r9
    pop r8
    LEAVE
    xor ecx, ecx
    jmp 2b
6:  mov eax, NOT_LINKED
    xor r11d, r11d
    jmp 2b

// Pieces have come back to this region: they come first
LOCAL Lmore_pieces
    ENTER
    push rdi
    push rsi
    push rdx
    push rdx
    call rt__piece_take
    test rax, rax
    jz 2f
    mov rsp, rbp
    LEAVE
    ret
2:  mov rdi, [rsp + 24]
    call rt__pieces_want
    pop rdx
    pop rdx
    pop rsi
    pop rdi
    LEAVE
    cmp rdx, 16
    ja Lmore_slow
    mov rcx, rsi
    add rcx, CHUNK_SLACK - 1
    jc Lmore_slow
    or rax, rcx
    THREAD r11, Lmore_slow
    jmp Lmore_rank

LOCAL Lmore_slow_16
    mov edx, 16
LOCAL Lmore_slow
    KEEP_ALL
    call Lmore
    UNKEEP_ALL
    ret
    DAMAGED

// As rt_region_more, but changes what any routine may change
LOCAL Lmore
    PROBE
    ENTER
    push rsi
    push rsi
    call rt__region_take
    pop rsi
    pop rsi
    test rax, rax
    jz 2f
    LEAVE
    ret
2:  call rt__exhausted

// rsi = bytes that were asked for: the task fails. rbp = the frame record of the caller. Does not return
INNER rt__exhausted
    sub rsp, 8
    mov edi, KIND_MEMORY
    mov rdx, [rip + rt__pool + POOL_LIMIT]
    mov ecx, FORM_SIGNED
    call rt__raise

// rdi = region without a chunk: gets one, although nothing is asked for, and the rest of the memory of its frame is
// not used -> 0 = memory or limit exhausted
INNER rt__region_begin
    xor esi, esi
    mov [rdi + REGION_CUR], rsi
    mov [rdi + REGION_END], rsi
    mov edx, 16
    jmp rt__region_take

// rdi = region, rsi = size, rdx = alignment, a power of two -> address, 0 = memory or limit exhausted
INNER rt__region_take
    ENTER_5 32
#define TAKE_RANK 0                     // while a chunk is looked for: bytes it needs
#define TAKE_END 8
#define TAKE_ADDRESS 16
#define TAKE_SPREAD 24                  // how far behind the header a large piece begins
    mov rax, rsi
    or rax, rdx
    shr rax, SIZE_LIMIT_BITS
    jnz 8f
    mov rbx, rdi
    lea r12, [rsi + 15]
    and r12, -16
    mov r13d, 16
    cmp rdx, r13
    cmova r13, rdx
    call rt__thread
    mov r14, rax
    // The compiler sends alignments above 16 here without a look at the chunk
    mov rdx, r13
    neg rdx
    mov rax, [rbx + REGION_CUR]
    lea rax, [rax + r13 - 1]
    and rax, rdx                        // address
    mov rcx, [rbx + REGION_END]
    test rcx, rcx
    jz 2f
    lea rdx, [rax + r12]
    cmp rdx, rcx
    ja 2f
    mov [rbx + REGION_CUR], rdx
    jmp 9f
    // Two arrays of the same size would begin at the same place of a page. A loop that reads one and writes the other then
    // waits for stores it has nothing to do with: a program loses up to a quarter
2:  xor eax, eax
    cmp r12, SPREAD_LEAST
    jb 1f
    cmp r13, 64
    ja 1f
    mov eax, SPREAD_STEP
    lock xadd [rip + Lspread], eax
    and eax, SPREAD_MASK
1:  mov [rsp + TAKE_SPREAD], rax
    lea r15, [r12 + r13 - 16]           // enough for the size and any address the chunk may have
    lea rcx, [r15 + CHUNK_SLACK - 1]
    mov rax, rcx
    shr rax, 20
    jnz 3f
    mov [rsp + TAKE_RANK], rcx
    mov rdi, rbx
    call rt__pieces_want
    mov ecx, BLOCK_BYTES - 1
    cmp rax, rcx
    cmova rax, rcx
    mov rcx, [rsp + TAKE_RANK]
    or rax, rcx
    shr rax, 12
    lzcnt rsi, rax                      // the one that doubles the region
    shr rcx, 12
    lzcnt rdx, rcx                      // the smallest chunk that will do
    mov rdi, r14
    call rt__chunk_take
    test rax, rax
    jz 9f
    mov r15, rax
    mov [rsp + TAKE_RANK], rdx
    mov rdi, rax
    mov rsi, rdx
    call rt__chunk_end
    mov [rsp + TAKE_END], rax
    // The bytes of the chunk count with its header and, if it is the first one, that of the block
    mov ecx, RANK_MAX + 12
    sub ecx, [rsp + TAKE_RANK]
    mov eax, 1
    shl rax, cl
    add [rbx + REGION_TOTAL], rax
    mov rcx, r13
    neg rcx
    lea rax, [r15 + r13 + CHUNK_HEAD - 1]
    and rax, rcx
    mov rcx, [rsp + TAKE_SPREAD]
    add rcx, rax
    lea rdx, [rcx + r12]
    cmp rdx, [rsp + TAKE_END]
    cmovbe rax, rcx                     // if there is room for it
    mov [rsp + TAKE_ADDRESS], rax
    add r12, rax                        // what is free behind it
    mov rcx, [rbx + REGION_CHUNK]
    test rcx, rcx
    jz 5f
    mov rax, [rbx + REGION_END]
    sub rax, [rbx + REGION_CUR]
    mov rdx, [rsp + TAKE_END]
    sub rdx, r12
    cmp rdx, rax
    jae 6f
    // The chunk so far has more room left: it stays the current one. rcx = that chunk
4:  mov rax, [rcx + CHUNK_OLDER]
    mov [r15 + CHUNK_OLDER], rax
    mov [rcx + CHUNK_OLDER], r15
    mov rax, [rsp + TAKE_ADDRESS]
    jmp 9f
5:  mov rdi, rbx
    mov r11, r14
    call rt__chain_insert
    mov qword ptr [r15 + CHUNK_OLDER], 0
    jmp 7f
6:  mov rax, [rcx + CHUNK_LINK]
    mov rdx, [rcx + CHUNK_LINK_KEY]
    mov [r15 + CHUNK_OLDER], rcx
7:  mov [r15 + CHUNK_LINK], rax
    mov [r15 + CHUNK_LINK_KEY], rdx
    mov [rbx + REGION_CHUNK], r15
    mov [rbx + REGION_CUR], r12
    mov rax, [rsp + TAKE_END]
    mov [rbx + REGION_END], rax
    mov rax, [rsp + TAKE_ADDRESS]
    jmp 9f
    // A chunk of its own, which is never the current one: when the piece comes back, the chunk can go
3:  mov rdi, r14
    mov rsi, r15
    add rsi, [rsp + TAKE_SPREAD]
    call rt__large_take
    test rax, rax
    jz 9f
    mov r15, rax
    mov rax, [r15 - BLOCK_HEAD + BLOCK_SIZE]
    add [rbx + REGION_TOTAL], rax
    mov rcx, r13
    neg rcx
    lea rax, [r15 + r13 + CHUNK_HEAD - 1]
    and rax, rcx
    add rax, [rsp + TAKE_SPREAD]
    mov [rsp + TAKE_ADDRESS], rax
    sub rax, r15
    add eax, BLOCK_HEAD
    mov [r15 - BLOCK_HEAD + BLOCK_SOLE], eax
    mov rcx, [rbx + REGION_CHUNK]
    test rcx, rcx
    jnz 4b
    mov rdi, rbx
    mov r11, r14
    call rt__chain_insert
    mov [r15 + CHUNK_LINK], rax
    mov [r15 + CHUNK_LINK_KEY], rdx
    mov qword ptr [r15 + CHUNK_OLDER], 0
    mov [rbx + REGION_CHUNK], r15
    mov rax, [rsp + TAKE_ADDRESS]
    jmp 9f
8:  xor eax, eax
9:  LEAVE_5 32
    ret

// ---- the list of the thread ----------------------------------------------------------------------

// rdi = region that had no chunk, r11 = record of the thread: enters the region into the list
// -> rax, rdx = the pair for the header of its first chunk. Changes rcx, r8, r9, r10
INNER rt__chain_insert
    test byte ptr [rdi + REGION_TOTAL], 1
    jnz 2f
    mov rax, rdi
    sub rax, [r11 + THREAD_STACK_LOW]
    mov rcx, [r11 + THREAD_STACK_HIGH]
    sub rcx, [r11 + THREAD_STACK_LOW]
    xor r9d, r9d
    mov r8, rdi
    cmp rax, rcx
    setb r9b                            // 1 = the region lies on the ordinary stack
    jb rt__chain_insert_key
    mov rax, rdi
    sub rax, r11
    cmp rax, THREAD_BYTES
    jb rt__chain_insert_key
2:  mov eax, NOT_LINKED
    xor edx, edx
    ret

// The same with r8 = key, r9 = 1 if the region lies on the ordinary stack
INNER rt__chain_insert_key
    lea r10, [r11 + THREAD_CHAIN]       // address of the pair that names the next region
2:  mov rax, [r10]
    mov rdx, [r10 + 8]
    test r9d, r9d
    jz 3f
    mov rcx, rdx                        // regions on the stack for clean-up are always further in
    sub rcx, r11
    cmp rcx, THREAD_BYTES
    jb 4f
3:  cmp rdx, r8
    jae 5f
4:  mov r10, [rax + REGION_CHUNK]
    CHECK_CHUNK r10, rcx
    add r10, CHUNK_LINK
    jmp 2b
5:  cmp rax, rdi
    je 99f                              // the function that had a region here did not free it
    mov [r10], rdi
    mov [r10 + 8], r8
    ret
    DAMAGED

// rdi = region, rsi = its newest chunk with a sound header, r11 = record of the thread: takes the region
// out of the list. Changes rax, rcx, rdx
INNER rt__chain_remove
    mov rax, [rsi + CHUNK_LINK]
    cmp rax, NOT_LINKED
    je 4f
    lea rdx, [r11 + THREAD_CHAIN]
2:  mov rcx, [rdx]
    cmp rcx, rdi
    je 3f
    test rcx, rcx
    jz 99f                              // it is in the list of another thread, or was freed before
    mov rdx, [rcx + REGION_CHUNK]
    CHECK_CHUNK rdx, rcx
    add rdx, CHUNK_LINK
    jmp 2b
3:  mov [rdx], rax
    mov rcx, [rsi + CHUNK_LINK_KEY]
    mov [rdx + 8], rcx
4:  ret
    DAMAGED

// rt_region_hand(to, from): a message changes hands. What the region `from` owns belongs to the empty record `to` from now
// on, the slot of a channel. Like the region of a shared value it is in no list of a task, until rt_region_join gives it to
// one or rt_region_free ends it
FUNC rt_region_hand
    mov rax, [rdi + REGION_CHUNK]
    or rax, [rdi + REGION_FIRST]
    jnz 2f
    mov qword ptr [rdi + REGION_TOTAL], 1
    jmp rt_region_join
2:  lea rdi, [rip + Lused_text]
    jmp rt__fatal

// rdi = region of a task another thread has run: from now on it belongs to the frames under the
// innermost run frame of this thread
INNER rt__region_adopt
    cmp qword ptr [rdi + REGION_CHUNK], 0
    jne 2f
    ret
2:  ENTER
    push rdi
    push rdi
    call rt__thread
    mov r11, rax
    mov rdi, [rsp]
    mov rsi, [rdi + REGION_CHUNK]
    CHECK_CHUNK rsi, rax
    cmp qword ptr [rsi + CHUNK_LINK], NOT_LINKED
    jne 4f
    mov rax, rdi
    sub rax, [r11 + THREAD_STACK_LOW]
    mov rcx, [r11 + THREAD_STACK_HIGH]
    sub rcx, [r11 + THREAD_STACK_LOW]
    mov r8, rdi
    mov r9d, 1
    cmp rax, rcx
    jb 3f
    xor r9d, r9d
    mov r8, [r11 + THREAD_RUN]          // 0 = no run frame: the last key of all
    sub r8, 16
3:  call rt__chain_insert_key
    mov [rsi + CHUNK_LINK], rax
    mov [rsi + CHUNK_LINK_KEY], rdx
4:  pop rdi
    pop rdi
    LEAVE
    ret
    DAMAGED

// rdi = region with chunks this thread has filled: another thread goes on with it
INNER rt__region_release
    ENTER
    push rdi
    push rdi
    call rt__thread
    mov r11, rax
    pop rdi
    pop rdi
    mov rsi, [rdi + REGION_CHUNK]
    CHECK_CHUNK rsi, rax
    call rt__chain_remove
    mov qword ptr [rsi + CHUNK_LINK], NOT_LINKED
    mov qword ptr [rsi + CHUNK_LINK_KEY], 0
    LEAVE
    ret
    DAMAGED

// ---- the end of a region --------------------------------------------------------------------------------

// rt_region_free(region). Keeps
FUNC rt_region_free
    mov rsi, [rdi + REGION_CHUNK]
    test rsi, rsi
    jz 3f
    cmp qword ptr [rdi + REGION_FINS], 0
    jne Lfree_slow                      // resources
    THREAD r11, Lfree_slow
    cmp [r11 + THREAD_CHAIN], rdi
    jne Lfree_slow
    mov rcx, [rsi + CHUNK_STAMP]
    xor rcx, [r11 + THREAD_SECRET]
    xor rcx, rsi                        // the rank
    lea rax, [rcx - RANK_MIN]
    cmp rax, RANK_MAX - RANK_MIN
    ja Lfree_slow
    mov rax, [rsi + CHUNK_LINK]
    mov [r11 + THREAD_CHAIN], rax
    mov rax, [rsi + CHUNK_LINK_KEY]
    mov [r11 + THREAD_CHAIN + 8], rax
2:  shl rcx, 5
    add rcx, r11
    cmp qword ptr [rcx + CACHE_ROOM], 0
    je 5f                               // the cache is full
    dec qword ptr [rcx + CACHE_ROOM]
    mov rdx, [rsi + CHUNK_OLDER]
    mov rax, [rcx + CACHE_CHUNK]
    mov [rsi + CHUNK_OLDER], rax
    mov [rcx + CACHE_CHUNK], rsi
    test rdx, rdx
    jz 3f
    mov rsi, rdx
    mov rcx, [rsi + CHUNK_STAMP]
    xor rcx, [r11 + THREAD_SECRET]
    xor rcx, rsi
    lea rax, [rcx - RANK_MIN]
    cmp rax, RANK_MAX - RANK_MIN
    jbe 2b
    jmp 5f                              // a large chunk or a damaged one: not our business
3:  CLEAR_REGION rdi
    ret
    // The region is out of the list, rsi = the chunks it still has. The record may lie in one of them, and other threads
    // may have them as soon as they are given back: it is cleared before
5:  CLEAR_REGION rdi
    KEEP_ALL
    PROBE
    push rsi
    push rsi
    call rt__thread
    mov rdi, rax
    pop rsi
    pop rsi
    call rt__chunks_give
    UNKEEP_ALL
    ret

LOCAL Lfree_slow
    KEEP_ALL
    call Lfree
    UNKEEP_ALL
    ret

// As rt_region_free, but changes what any routine may change
LOCAL Lfree
    PROBE
    ENTER_5
    mov rbx, rdi
    call rt__entries_close
    call rt__thread
    mov r12, rax
    mov r11, rax
    mov rdi, rbx
    mov rsi, [rbx + REGION_CHUNK]
    CHECK_CHUNK rsi, rax
    call rt__chain_remove
    CLEAR_REGION rbx
    mov rdi, r12
    call rt__chunks_give
    LEAVE_5
    ret
    DAMAGED

// rdi = region of a task that failed, without resources. If the record of the task lies in the first place of a chunk of
// the region, this chunk stays and becomes the only one; everything else is given back
INNER rt__region_strip
    PROBE
    ENTER_5
    mov rbx, rdi
    mov r13, [rbx + REGION_CHUNK]
    test r13, r13
    jz 6f
    call rt__thread
    mov r12, rax
    mov r11, rax
    CHECK_CHUNK r13, rax
    mov rdi, rbx
    mov rsi, r13
    call rt__chain_remove
    mov r14, r13                        // the chunk that stays
    xor ecx, ecx                        // the one in front of it
2:  lea rax, [r14 + CHUNK_HEAD]
    cmp rax, rbx
    je 3f
    mov rcx, r14
    mov r14, [r14 + CHUNK_OLDER]
    test r14, r14
    jnz 2b
    xor edx, edx
    jmp 5f
3:  mov rax, [r14 + CHUNK_OLDER]
    test rcx, rcx
    jz 4f
    mov [rcx + CHUNK_OLDER], rax
    mov rax, r13
4:  mov r13, rax
    mov qword ptr [r14 + CHUNK_OLDER], 0
    mov qword ptr [r14 + CHUNK_LINK], NOT_LINKED
    mov qword ptr [r14 + CHUNK_LINK_KEY], 0
    CHECK_CHUNK r14, rax                // rax = its rank
    mov ecx, RANK_MAX + 12
    sub ecx, eax
    mov edx, 1
    shl rdx, cl
5:  CLEAR_REGION rbx
    mov [rbx + REGION_CHUNK], r14
    mov [rbx + REGION_TOTAL], rdx
    mov rdi, r12
    mov rsi, r13
    call rt__chunks_give
6:  LEAVE_5
    ret
    DAMAGED

// rt_region_reset(region): for the next round of a loop. Keeps
FUNC rt_region_reset
    mov rsi, [rdi + REGION_CHUNK]
    mov rdx, [rdi + REGION_FINS]
    mov rax, [rdi + REGION_FIRST]       // memory of the frame, or none: then the end is 0 as well
    test al, 1
    jnz 3f                              // pieces came back: the current area can be anywhere
    test rsi, rsi
    jz 2f
    or rdx, [rsi + CHUNK_OLDER]
    jnz 3f
    mov rcx, [rsi + CHUNK_STAMP]
    xor rcx, [rip + rt__quick_secret]   // does not fit when freed memory is watched
    xor rcx, rsi
    sub rcx, RANK_MIN
    cmp rcx, RANK_MAX - RANK_MIN
    ja 3f
    lea rax, [rsi + CHUNK_HEAD]
2:  mov [rdi + REGION_CUR], rax
    ret
3:  KEEP_ALL
    call Lreset
    UNKEEP_ALL
    ret

LOCAL Lreset
    PROBE
    ENTER_5
    mov rbx, rdi
    call rt__entries_close
    call rt__thread
    mov r12, rax
    mov rdi, rbx
    call rt__pieces_end                 // cur, end and first are again as without the table
    mov r13, [rbx + REGION_CHUNK]
    test r13, r13
    jz 9f
    mov r11, r12
    CHECK_CHUNK r13, r14                // r14 = rank
    mov rsi, [r13 + CHUNK_OLDER]
    mov qword ptr [r13 + CHUNK_OLDER], 0
    mov rdi, r12
    call rt__chunks_give
    mov rdi, r13
    mov rsi, r14
    call rt__chunk_end
    mov [rbx + REGION_END], rax
    lea rdi, [r13 + CHUNK_HEAD]
    mov [rbx + REGION_CUR], rdi
    test r14, r14
    jnz 2f
    // A large chunk that is the current area from now on can hold more than one piece
    mov dword ptr [r13 - BLOCK_HEAD + BLOCK_SOLE], 0
    mov rdx, [r13 - BLOCK_HEAD + BLOCK_SIZE]
    jmp 3f
2:  mov ecx, RANK_MAX + 12
    sub ecx, r14d
    mov edx, 1
    shl rdx, cl
3:  mov rcx, [rbx + REGION_TOTAL]
    and ecx, 3                          // the marks stay
    or rdx, rcx
    mov [rbx + REGION_TOTAL], rdx
    mov rsi, rax
    sub rsi, rdi
    call rt__fill
9:  LEAVE_5
    ret
    DAMAGED

// ---- handing over ----------------------------------------------------------------------------------------------

#define TAIL_LEAST 256
// rt_region_join(parent, child): the parent owns what the child owned, the child is empty.
// A child with memory of its frame cannot be joined, the memory would end with the frame
FUNC rt_region_join
    PROBE
    ENTER_5
    mov rbx, rdi
    mov r12, rsi
    mov rdi, r12
    call rt__pieces_first
    test rax, rax
    jnz 12f
    mov rdi, rbx
    mov rsi, r12
    call rt__pieces_join
    mov qword ptr [r12 + REGION_FIRST], 0
    mov r13, [r12 + REGION_CHUNK]
    test r13, r13
    jz 7f
    call rt__thread
    mov r11, rax
    CHECK_CHUNK r13, rax
    mov rdi, r12
    mov rsi, r13
    call rt__chain_remove
    mov r14, [rbx + REGION_CHUNK]
    test r14, r14
    jnz 2f
    // The parent had none: it takes the place of the child
    mov rdi, rbx
    call rt__chain_insert
    mov [r13 + CHUNK_LINK], rax
    mov [r13 + CHUNK_LINK_KEY], rdx
    mov rax, [r12 + REGION_CUR]
    mov [rbx + REGION_CUR], rax
    mov rax, [r12 + REGION_END]
    mov [rbx + REGION_END], rax
    mov [rbx + REGION_CHUNK], r13
    jmp 5f
    // Two lists of chunks: the one with more room left stays or comes in front, the room of the other one becomes a piece
2:  mov rcx, r13                        // the oldest chunk of the child
3:  mov rax, [rcx + CHUNK_OLDER]
    test rax, rax
    jz 4f
    mov rcx, rax
    jmp 3b
4:  mov r8, [rbx + REGION_CUR]
    mov r9, [rbx + REGION_END]
    sub r9, r8                          // room of the parent
    mov rsi, [r12 + REGION_CUR]
    mov rdx, [r12 + REGION_END]
    sub rdx, rsi                        // and of the child
    cmp rdx, r9
    ja 8f
    mov rax, [r14 + CHUNK_OLDER]
    mov [rcx + CHUNK_OLDER], rax
    mov [r14 + CHUNK_OLDER], r13
    jmp 6f
8:  mov [rcx + CHUNK_OLDER], r14
    mov rax, [r14 + CHUNK_LINK]
    mov [r13 + CHUNK_LINK], rax
    mov rax, [r14 + CHUNK_LINK_KEY]
    mov [r13 + CHUNK_LINK_KEY], rax
    mov [rbx + REGION_CHUNK], r13
    mov [rbx + REGION_CUR], rsi
    mov rax, [r12 + REGION_END]
    mov [rbx + REGION_END], rax
    mov rsi, r8
    mov rdx, r9
    // rsi, rdx = start and bytes of the smaller one
6:  cmp rdx, TAIL_LEAST
    jb 5f
    mov rdi, rbx
    call rt_region_give
5:  mov rdi, rbx
    mov rsi, r12
    call rt__entries_join               // they are younger and closed first
    mov rcx, [r12 + REGION_TOTAL]
    mov rax, rcx
    and rax, -4                         // each keeps the marks it has
    add [rbx + REGION_TOTAL], rax
    and ecx, 3
    CLEAR_REGION r12
    mov [r12 + REGION_TOTAL], rcx
9:  LEAVE_5
    ret
    // It has no chunk, but its current area may be the rest of a piece that was dealt out to it
7:  mov rsi, [r12 + REGION_CUR]
    mov rdx, [r12 + REGION_END]
    mov [r12 + REGION_CUR], r13
    mov [r12 + REGION_END], r13
    sub rdx, rsi
    jz 13f
    mov rdi, rbx
    call rt_region_give
13: mov rdi, rbx
    mov rsi, r12
    call rt__entries_join
    jmp 9b
12: lea rdi, [rip + Lframe_text]
    call rt__fatal
    DAMAGED
