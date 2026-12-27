// Memory that comes back to its region before the region ends: buffers that have grown, values that were replaced.
//
// The last piece of the current area moves the next free byte back. Everything else goes into lists by size.
// They are looked at when the current area is full, before a new chunk is taken, so taking memory costs the same
// whether or not some has come back.
//
// The table of the lists lies in memory of the region; REGION_FIRST points to it (bit 0 tells) and the table keeps
// what stood there before. It has a row for each size up to 256 bytes and four rows for each power of two above,
// the last one takes everything from 896 KiB on. Where a piece is taken from a larger one, the rest is a piece again.
// Without more, large pieces would become small ones in the course of time. When the lists have no piece that will
// do and a third of the region lies in them, pieces that are neighbours are joined first (rt__pieces_merge); if that does
// not help either, the region grows only a little (rt__pieces_want). So a region that lives long and replaces its values
// needs at most about twice the memory of what is alive, whatever the sizes are; tests/rt/region.c measures it.
//
// A piece says in its first 16 bytes which one follows in its list and how large it is. The program has owned that memory,
// and a program with a mistake may still write to it. So these words are folded with the address of the piece and
// a key that every table makes for itself, and what is read is checked before it is used: 21 bits of an address or a
// size are always zero. The two words use different bits of the key, so that other contents look like a
// free piece once in 2^42 cases. That is what rt__pieces_merge relies on when it asks whether the memory behind a piece
// is free, too; therefore the words are erased when a piece is taken.
//
// A large chunk holds a single piece. BLOCK_SOLE tells where that begins in the block. When the piece comes back,
// the chunk leaves the region at once; when it grows, the block grows where it is as long as nobody else uses the
// addresses behind it.
#include "rt.inc"

#define TRIES 8                         // pieces of the first row that are looked at, and one more for each
#define TRIES_SHIFT 6                   // 64 bytes of the size, but not more than
#define TRIES_MAX 64
#define ROWS 64
#define EXACT_MAX 256                   // up to this size a row holds one size
#define SMALL_REGION 0x8000             // below this a table does not pay for a small piece
#define LARGE_SHIFT 19                  // a piece in a chunk of its own has at least 512 KiB
#define CHUNK_TRIES 256
#define PATIENCE_SHIFT 6                // a region with much free memory grows by a 64th
#define SIZE_LIMIT_BITS 47

// \row = row for pieces of \size bytes, a multiple of 16, at least 16
.macro PIECE_ROW row, size, tmp
    cmp \size, EXACT_MAX
    ja 7771f
    mov \row, \size
    shr \row, 4
    dec \row
    jmp 7772f
7771:
    lzcnt \row, \size
    mov \tmp, 61
    sub \tmp, \row
    shrx \tmp, \size, \tmp              // the three highest bits: 4 to 7
    shl \row, 2
    sub \tmp, \row
    lea \row, [\tmp + 232]              // 16 + 4 * (63 - leading zeros - 8) + the two bits behind the highest
    mov \tmp, ROWS - 1
    cmp \row, \tmp
    cmova \row, \tmp
7772:
.endm

// Goes on if \value can be an address or a size: the 17 highest and the 4 lowest bits are zero
.macro CHECK_WORD value, tmp, other=99f
    rorx \tmp, \value, ADDRESS_BITS
    test \tmp, 0x1FFFFF
    jnz \other
.endm

ZEROS Ltables, 8, 3     // tables that were ever made

// \key = key for the words of the pieces of \table
.macro PIECES_SECRET key, table
    mov \key, [rip + rt__secret]
    xor \key, [\table + PIECES_KEY]
.endm

// \next = the piece behind \piece in its list, 0 = none. \key = that of the table. Changes \tmp
.macro READ_NEXT next, piece, key, tmp
    mov \next, [\piece + PIECE_NEXT]
    xor \next, \piece
    xor \next, \key
    CHECK_WORD \next, \tmp
.endm

// \size = bytes of \piece
.macro READ_SIZE size, piece, key, tmp
    rorx \tmp, \key, PIECE_ROTATE
    mov \size, [\piece + PIECE_SIZE]
    xor \size, \piece
    xor \size, \tmp
    CHECK_WORD \size, \tmp
.endm

// ---- giving back --------------------------------------------------------------------------------------

// rt_region_give(region, address, size): a piece that was taken from the region is not used any more. Keeps
FUNC rt_region_give
    add rdx, 15
    and rdx, -16
    jz 9f
    cmp dword ptr [rip + rt__debug_flags], 0
    jne Lgive_watched
    cmp rdx, 1 << LARGE_SHIFT
    jae Lgive_large
Lgive:
    lea rax, [rsi + rdx]
    cmp rax, [rdi + REGION_CUR]
    jne 2f
    mov [rdi + REGION_CUR], rsi
9:  ret
2:  test byte ptr [rdi + REGION_TOTAL], 2
    jnz Lgive_doubt
Lgive_own:
    mov rcx, [rdi + REGION_FIRST]
    test cl, 1
    jz 3f
    dec rcx
    PIECES_SECRET r11, rcx
    jmp rt__piece_add
3:  jmp rt__pieces_table

// Bit 1 of REGION_TOTAL: code that does not know the owner of a buffer names this region, so the piece may be memory of another one. Then
// it is left alone: that region may end before this one. The chunks tell their size by their rank
LOCAL Lgive_doubt
    mov rcx, [rdi + REGION_CHUNK]
2:  test rcx, rcx
    jz 9b
    mov rax, [rcx + CHUNK_STAMP]
    xor rax, [rip + rt__secret]
    xor rax, rcx                        // the rank
    jz 3f
    neg eax
    add eax, RANK_MAX + 12
    mov r11, -1
    shlx r11, r11, rax
    not r11
    or r11, rcx                         // the last byte
    jmp 4f
3:  mov r11, [rcx - BLOCK_HEAD + BLOCK_SIZE]
    lea r11, [r11 + rcx - BLOCK_HEAD - 1]
4:  cmp rsi, rcx
    jb 5f
    cmp rsi, r11
    jbe Lgive_own
5:  mov rcx, [rcx + CHUNK_OLDER]
    jmp 2b

// Freed memory is watched: it gets the pattern
LOCAL Lgive_watched
    KEEP_ALL
    push rdi
    push rsi
    push rdx
    push rdx
    mov rdi, rsi
    mov rsi, rdx
    call rt__fill
    pop rdx
    pop rdx
    pop rsi
    pop rdi
    UNKEEP_ALL
    cmp rdx, 1 << LARGE_SHIFT
    jb Lgive
    // continues

// rsi = address, rdx = size of a piece that may have a chunk of its own
LOCAL Lgive_large
    mov rcx, rsi
    and rcx, -BLOCK_BYTES
    mov rax, [rip + rt__secret]
    xor rax, rcx
    xor rax, MAGIC
    cmp [rcx + BLOCK_MAGIC], rax
    jne Lgive
    cmp dword ptr [rcx + BLOCK_RANK], RANK_LARGE
    jne Lgive
    mov eax, esi
    sub eax, ecx
    cmp [rcx + BLOCK_SOLE], eax
    jne Lgive
    KEEP_ALL
    push rdi
    push rsi
    push rdx
    push rdx
    lea rsi, [rcx + BLOCK_HEAD]
    call Lchunk_back
    pop rdx
    pop rdx
    pop rsi
    pop rdi
    UNKEEP_ALL
    test eax, eax
    jz Lgive
    ret

// rdi = region, rsi = large chunk whose only piece came back -> 1 the chunk is gone, 0 it stays, its piece
// is one like others
LOCAL Lchunk_back
    PROBE
    ENTER_5
    mov rbx, rdi
    mov r12, rsi
    call rt__thread
    mov r13, rax
    mov r14, [r12 - BLOCK_HEAD + BLOCK_SIZE]
    mov rdx, [rbx + REGION_CHUNK]
    cmp rdx, r12
    je 4f
    mov ecx, CHUNK_TRIES
2:  mov rax, [rdx + CHUNK_OLDER]
    test rax, rax
    jz 6f
    cmp rax, r12
    je 3f
    mov rdx, rax
    dec ecx
    jnz 2b
    jmp 6f
3:  mov rax, [r12 + CHUNK_OLDER]
    mov [rdx + CHUNK_OLDER], rax
    jmp 5f
    // The newest one carries the links of the region. It can go when the region has nothing else
4:  mov rax, [r12 + CHUNK_OLDER]
    or rax, [rbx + REGION_FINS]
    jnz 6f
    mov rdi, rbx
    mov rsi, r12
    mov r11, r13
    call rt__chain_remove
    mov qword ptr [rbx + REGION_CHUNK], 0
5:  sub [rbx + REGION_TOTAL], r14
    mov qword ptr [r12 + CHUNK_OLDER], 0
    mov rdi, r13
    mov rsi, r12
    call rt__chunks_give
    mov eax, 1
    LEAVE_5
    ret
6:  mov dword ptr [r12 - BLOCK_HEAD + BLOCK_SOLE], 0
    xor eax, eax
    LEAVE_5
    ret

// rsi = address, rdx = size, rcx = table, r11 = its key: the piece enters its list. Changes rax, rdx, rdi
INNER rt__piece_add
    PIECE_ROW rax, rdx, rdi
    add [rcx + PIECES_FREE], rdx
    add [rcx + PIECES_GIVEN], rdx
    mov rdi, [rcx + PIECES_ROWS]
    bts rdi, rax                        // carry = the row has pieces
    mov [rcx + PIECES_ROWS], rdi
    mov rdi, [rcx + 8 * rax + PIECES_HEADS] // the first piece so far ^ key
    cmovnc rdi, r11                     // or none
    xor rdi, rsi
    mov [rsi + PIECE_NEXT], rdi
    rorx rdi, r11, PIECE_ROTATE
    xor rdx, rdi
    xor rdx, rsi
    mov [rsi + PIECE_SIZE], rdx
    mov rdi, rsi
    xor rdi, r11
    mov [rcx + 8 * rax + PIECES_HEADS], rdi
    ret

// The first piece that comes back brings the table, or the current area does. rdi = region without a table, rsi = address,
// rdx = size. While the region is small a small piece is not worth it: it is lost until the region ends. Changes
// what a routine that keeps may change
INNER rt__pieces_table
    cmp rdx, PIECES_BYTES
    jae 2f
    cmp qword ptr [rdi + REGION_TOTAL], SMALL_REGION
    jb 9f
    mov rcx, [rdi + REGION_CUR]
    lea rax, [rcx + PIECES_BYTES]
    cmp rax, [rdi + REGION_END]
    ja 9f
    mov [rdi + REGION_CUR], rax
    jmp 3f
2:  mov rcx, rsi
    add rsi, PIECES_BYTES
    sub rdx, PIECES_BYTES
    // rcx = the table
3:  mov r11, [rip + rt__secret]
    xor r11, rcx
    mov rax, [rdi + REGION_FIRST]
    xor rax, r11
    mov [rcx + PIECES_FIRST], rax
    mov rax, [rdi + REGION_END]
    xor rax, r11
    xor rax, PIECES_END
    mov [rcx + PIECES_END], rax
    lea rax, [rcx + 1]
    mov [rdi + REGION_FIRST], rax
    xor eax, eax
    mov [rcx + PIECES_ROWS], rax
    mov [rcx + PIECES_FREE], rax
    mov [rcx + PIECES_GIVEN], rax
    // The key is never the same twice, so what another table has left in this memory means nothing here
    mov eax, 1
    lock xadd [rip + Ltables], rax
    movabs rdi, 0x9E3779B97F4A7C15
    imul rax, rdi
    add rax, rdi
    mov r11, rax
    shr r11, 29
    xor rax, r11                        // the highest bits of a product are the best ones
    imul rax, rdi
    mov [rcx + PIECES_KEY], rax
    mov r11, [rip + rt__secret]
    xor r11, rax
    test rdx, rdx
    jnz rt__piece_add
9:  ret

// ---- taking again -------------------------------------------------------------------------------------------

// The current area of a region is full. rdi = region with a table, rsi = size, rdx = alignment
// -> address, 0 = no piece will do. Keeps
INNER rt__piece_take
    ENTER_5 32
#define SEEK_TRIES 24
    mov [rsp], r8
    mov [rsp + 8], r9
    mov [rsp + 16], r10
    mov rbx, rdi
    mov rcx, [rdi + REGION_FIRST]
    dec rcx
    PIECES_SECRET r11, rcx
    mov rax, rsi
    or rax, rdx
    shr rax, SIZE_LIMIT_BITS
    jnz 8f                              // refused by those who come next
    mov r13d, 16
    lea r12, [rsi + 15]
    and r12, -16
    cmovz r12, r13
    cmp rdx, r13
    cmova r13, rdx
    // rbx = region, rcx = table, r11 = its key, r12 = size, r13 = alignment
2:  PIECE_ROW r15, r12, rax
    mov r14, [rcx + PIECES_ROWS]
    shrx r14, r14, r15                  // bit 0 = row r15
    test r14, r14
    jz 6f
    mov rax, r12
    shr rax, TRIES_SHIFT
    add rax, TRIES
    mov edx, TRIES_MAX
    cmp rax, rdx
    cmova rax, rdx
    mov [rsp + SEEK_TRIES], rax
3:  tzcnt rax, r14
    shrx r14, r14, rax
    add r15, rax                        // the next row that has pieces
    lea r8, [rcx + 8 * r15 + PIECES_HEADS] // place of the link to the piece we look at,
    mov r10, r11                        // and with what it is folded
4:  mov r9, [r8]
    xor r9, r10
    CHECK_WORD r9, rax
    test r9, r9
    jz 5f
    READ_SIZE rsi, r9, r11, rax
    mov rax, r13
    neg rax
    lea rdx, [r9 + r13 - 1]
    and rdx, rax                        // address in the piece
    lea rdi, [rdx + r12]                // end of what is taken
    add rsi, r9                         // end of the piece
    cmp rdi, rsi
    jbe 7f
    mov r8, r9
    mov r10, r9
    xor r10, r11
    sub qword ptr [rsp + SEEK_TRIES], 1
    jg 4b
    // In the rows behind the first one every piece is large enough: one try each is for alignments
5:  inc r15
    shr r14, 1
    jnz 3b
    // None. A new chunk will be the current area: what is left of this one becomes a piece. A size that
    // needs a chunk of its own leaves the current area as it is
6:  lea rax, [r12 + r13 + CHUNK_SLACK]
    shr rax, 20
    jnz 8f
    mov rsi, [rbx + REGION_CUR]
    mov rdx, [rbx + REGION_END]
    mov [rbx + REGION_CUR], rdx
    sub rdx, rsi
    and rdx, -16
    jz 12f
    call rt__piece_add
    // Joining neighbours costs as much as the number of pieces: so it has to be worth it, and as much as half of
    // the free memory must have come since the last time
12: mov rax, [rcx + PIECES_FREE]
    lea rdx, [rax + 2 * rax]
    cmp rdx, [rbx + REGION_TOTAL]
    jbe 8f
    mov rdx, [rcx + PIECES_GIVEN]
    add rdx, rdx
    cmp rax, rdx
    jae 8f
    call rt__pieces_merge
    jmp 2b
    // Found: r9..rsi = piece, rdx..rdi = the part that is needed. It leaves the list
7:  READ_NEXT rax, r9, r11, r14
    mov r14, rax
    xor rax, r10
    mov [r8], rax
    xor eax, eax
    mov [r9 + PIECE_NEXT], rax
    mov [r9 + PIECE_SIZE], rax
    test r14, r14                       // no piece behind it
    jnz 13f
    cmp r10, r11                        // and none in front: the row is empty
    jne 13f
    mov rax, [rcx + PIECES_ROWS]
    btr rax, r15
    mov [rcx + PIECES_ROWS], rax
13: mov rax, r9
    sub rax, rsi
    add [rcx + PIECES_FREE], rax
    // The rest: in front only with alignments above 16; behind it the larger one of the rest and the current area is the
    // current area from now on
    mov r12, rdx
    mov r14, rdi
    mov r15, rsi
    cmp dword ptr [rip + rt__debug_flags], 0
    je 14f
    movabs rax, FILL_BYTE * 0x0101010101010101 // the words in front are to look like the rest of the piece
    mov [r9 + PIECE_NEXT], rax
    mov [r9 + PIECE_SIZE], rax
14: mov rsi, r9
    mov rdx, r12
    sub rdx, r9
    jz 15f
    call rt__piece_add
15: mov rsi, r14
    mov rdx, r15
    sub rdx, r14
    mov rax, [rbx + REGION_CUR]
    mov r8, [rbx + REGION_END]
    sub r8, rax
    cmp rdx, r8
    jbe 16f
    mov [rbx + REGION_CUR], r14
    mov [rbx + REGION_END], r15
    mov rsi, rax
    mov rdx, r8
16: and rdx, -16
    jz 17f
    call rt__piece_add
17: mov rax, r12
    jmp 9f
8:  xor eax, eax
9:  mov r8, [rsp]
    mov r9, [rsp + 8]
    mov r10, [rsp + 16]
    LEAVE_5 32
    ret
    DAMAGED

// rcx = table, r11 = its key: pieces that lie side by side become one. Leaves rcx and r11 alone
INNER rt__pieces_merge
    PROBE                               // not in the middle of it
#define MERGE_NEXT 0
#define MERGE_SIZE 8                    // of the piece before it takes in others
#define MERGE_BLOCK 16                  // what rt_block_of tells: 24 bytes
#define MERGE_HEADS 48                  // copy of the first pieces
#define MERGE_ROOM (MERGE_HEADS + 8 * ROWS)
    ENTER_5 MERGE_ROOM
    mov rbx, rcx
    mov r12, r11
    // First every piece takes in what is free right behind it. Pieces that were taken in stay in their list with
    // size 0
    xor r13d, r13d
2:  mov rax, [rbx + PIECES_ROWS]
    mov r14, [rbx + 8 * r13 + PIECES_HEADS]
    bt rax, r13
    cmovnc r14, r12
    xor r14, r12
    CHECK_WORD r14, rax
    mov [rsp + 8 * r13 + MERGE_HEADS], r14
    test r14, r14
    jz 7f
3:  READ_NEXT rax, r14, r12, rcx
    mov [rsp + MERGE_NEXT], rax
    READ_SIZE r15, r14, r12, rcx
    test r15, r15
    jz 6f
    mov [rsp + MERGE_SIZE], r15
4:  lea rdx, [r14 + r15]                // the address behind it
    test edx, PAGE_BYTES - 1
    jnz 5f
    mov rdi, r14                        // it may be the end of the block: then we must not read there
    lea rsi, [rsp + MERGE_BLOCK]
    call rt_block_of
    test eax, eax
    jz 12f                              // memory of a frame
    mov rax, [rsp + MERGE_BLOCK]
    add rax, [rsp + MERGE_BLOCK + 8]
    lea rdx, [r14 + r15]
    cmp rdx, rax
    jae 12f
5:  mov rax, [rdx + PIECE_NEXT]
    xor rax, rdx
    xor rax, r12
    CHECK_WORD rax, rcx, 12f
    rorx rsi, r12, PIECE_ROTATE
    xor rsi, rdx                        // the word of size 0
    mov rax, [rdx + PIECE_SIZE]
    xor rax, rsi
    CHECK_WORD rax, rcx, 12f
    test rax, rax
    jz 12f
    mov [rdx + PIECE_SIZE], rsi
    add r15, rax
    jmp 4b
12: cmp r15, [rsp + MERGE_SIZE]
    je 6f
    rorx rax, r12, PIECE_ROTATE
    xor rax, r14
    xor rax, r15
    mov [r14 + PIECE_SIZE], rax
6:  mov r14, [rsp + MERGE_NEXT]
    test r14, r14
    jnz 3b
7:  inc r13d
    cmp r13d, ROWS
    jb 2b
    // Then all enter the lists anew
    mov rcx, rbx
    mov r11, r12
    xor eax, eax
    mov [rcx + PIECES_ROWS], rax
    mov [rcx + PIECES_FREE], rax
    xor r13d, r13d
8:  mov rsi, [rsp + 8 * r13 + MERGE_HEADS]
    test rsi, rsi
    jz 15f
13: mov r14, [rsi + PIECE_NEXT]
    xor r14, rsi
    xor r14, r11
    rorx rax, r11, PIECE_ROTATE
    mov rdx, [rsi + PIECE_SIZE]
    xor rdx, rsi
    xor rdx, rax
    xor eax, eax
    mov [rsi + PIECE_NEXT], rax
    mov [rsi + PIECE_SIZE], rax
    test rdx, rdx
    jz 14f
    call rt__piece_add
14: mov rsi, r14
    test rsi, rsi
    jnz 13b
15: inc r13d
    cmp r13d, ROWS
    jb 8b
    mov qword ptr [rcx + PIECES_GIVEN], 0
    LEAVE_5 MERGE_ROOM
    ret
    DAMAGED

// rdi = region -> the size it counts with when it chooses its next chunk: all it has, but little of that when
// a quarter of it lies in the table. Changes rcx, rdx
INNER rt__pieces_want
    mov rax, [rdi + REGION_TOTAL]
    mov rcx, [rdi + REGION_FIRST]
    test cl, 1
    jz 2f
    mov rdx, rax
    shr rdx, 2
    cmp [rcx + PIECES_FREE - 1], rdx
    jbe 2f
    shr rax, PATIENCE_SHIFT
2:  ret

// ---- growing ------------------------------------------------------------------------------------------------------

// rt_region_grow(region, address, old, new) -> address: the piece of old bytes gets new bytes, where it is if
// possible, otherwise somewhere else with the same contents. old = 0: a new piece. A smaller size gives the
// end of the piece back
FUNC rt_region_grow
    mov rax, rcx
    shr rax, SIZE_LIMIT_BITS
    jnz 2f
    lea r8, [rdx + 15]
    and r8, -16
    jz 2f
    lea r9, [rcx + 15]
    and r9, -16
    cmp r8, 1 << LARGE_SHIFT
    jae Lgrow_large
Lgrow_small:
    cmp r9, r8
    jbe Lshrink
    lea rax, [rsi + r8]
    cmp rax, [rdi + REGION_CUR]         // the last piece of the current area,
    jne Lgrow_move
    lea rax, [rsi + r9]
    cmp rax, [rdi + REGION_END]         // and there is room behind it
    ja Lgrow_move
    mov [rdi + REGION_CUR], rax
    mov rax, rsi
    ret
2:  mov rsi, rcx                        // the task fails there when the size is too large
    mov edx, 16
    jmp rt_region_more

// r8 = size so far, r9 = new size
LOCAL Lgrow_move
    ENTER_5
    mov rbx, rdi
    mov r12, rsi
    mov r13, r8
    mov rsi, r9
    mov edx, 16
    call rt_region_more
    mov r14, rax
    mov rdi, rax
    mov rsi, r12
    mov rcx, r13
    shr rcx, 3
    rep movsq
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    call rt_region_give
    mov rax, r14
    LEAVE_5
    ret

LOCAL Lshrink
    ENTER
    push rsi
    push rsi
    add rsi, r9
    mov rdx, r8
    sub rdx, r9
    call rt_region_give
    pop rax
    pop rax
    LEAVE
    ret

// The piece may have a chunk of its own
LOCAL Lgrow_large
    mov rdx, rsi
    and rdx, -BLOCK_BYTES
    mov rax, [rip + rt__secret]
    xor rax, rdx
    xor rax, MAGIC
    cmp [rdx + BLOCK_MAGIC], rax
    jne Lgrow_small
    cmp dword ptr [rdx + BLOCK_RANK], RANK_LARGE
    jne Lgrow_small
    mov eax, esi
    sub eax, edx
    cmp [rdx + BLOCK_SOLE], eax
    jne Lgrow_small
    add rax, r9
    cmp rax, [rdx + BLOCK_SIZE]
    ja 2f
    mov rax, rsi                        // nobody else uses the chunk, so a smaller size is no reason to do anything
    ret
2:  PROBE
    ENTER_5
    mov rbx, rdi
    mov r12, rsi
    mov r13, r8
    mov r14, r9
    lea rdi, [rdx + BLOCK_HEAD]
    lea rsi, [rax - CHUNK_SLACK]
    call rt__large_extend
    test rax, rax
    jz 3f
    add [rbx + REGION_TOTAL], rax
    mov rax, r12
    LEAVE_5
    ret
3:  mov rdi, rbx
    mov rsi, r12
    mov r8, r13
    mov r9, r14
    LEAVE_5
    jmp Lgrow_move

// ---- for the routines of regions ------------------------------------------------------------------------------------

// rt_region_deal(parent, regions, count, step): the free pieces of the parent go to `count` records that lie `step` bytes
// apart, in turn. For rounds of a parallel loop that replace what they find: they may not take memory from the outer region,
// but what the loop before has replaced lies there, and without this the outer region would grow with every loop.
// The records are zero; those that get something belong to no task from now on, and joining them brings back what they did
// not use. Little is not worth it
#define DEAL_LEAST 0x8000
#define DEAL_EACH_SHIFT 11              // a record for each 2 KiB at most
FUNC rt_region_deal
    mov r8, [rdi + REGION_FIRST]
    test r8b, 1
    jz 9f
    mov rax, [r8 + PIECES_FREE - 1]
    cmp rax, DEAL_LEAST
    jae 2f
9:  ret
2:  ENTER_5 16
#define DEAL_REGIONS 0
#define DEAL_LEFT 8                     // records behind the one whose turn it is, and that one
    lea r14, [r8 - 1]                   // the table of the parent
    mov rbx, rdi
    mov [rsp + DEAL_REGIONS], rsi
    mov r15, rcx
    shr rax, DEAL_EACH_SHIFT
    cmp rdx, rax
    cmova rdx, rax
    mov r12, rdx
    test rdx, rdx
    jz 8f
    // Neighbours become one: the outer region itself takes nothing, so nobody else would do it, and what comes back is
    // cut a little smaller in every loop
    mov rcx, r14
    PIECES_SECRET r11, rcx
    call rt__pieces_merge
    // Every record gets a table, in memory of the parent
    mov r13, [rsp + DEAL_REGIONS]
    mov [rsp + DEAL_LEFT], r12
3:  mov rax, [rbx + REGION_CUR]
    lea rcx, [rax + PIECES_BYTES]
    cmp rcx, [rbx + REGION_END]
    ja 4f
    mov [rbx + REGION_CUR], rcx
    jmp 5f
4:  mov rdi, rbx
    mov esi, PIECES_BYTES
    mov edx, 16
    call rt_region_more
5:  mov rdi, r13
    mov rsi, rax
    mov qword ptr [rdi + REGION_TOTAL], 1
    mov edx, PIECES_BYTES
    call rt__pieces_table
    add r13, r15
    dec qword ptr [rsp + DEAL_LEFT]
    jnz 3b
    // Then piece after piece
    PIECES_SECRET r9, r14
    mov r8, [r14 + PIECES_ROWS]
    xor r10d, r10d                      // row
    mov [r14 + PIECES_ROWS], r10
    mov [r14 + PIECES_FREE], r10
    mov [r14 + PIECES_GIVEN], r10
    mov r13, [rsp + DEAL_REGIONS]       // whose turn it is
    mov [rsp + DEAL_LEFT], r12
6:  test r8b, 1
    jz 12f
    mov rsi, [r14 + 8 * r10 + PIECES_HEADS]
    xor rsi, r9
    CHECK_WORD rsi, rax
7:  test rsi, rsi
    jz 12f
    READ_NEXT rbx, rsi, r9, rax
    READ_SIZE rdx, rsi, r9, rax
    mov rcx, [r13 + REGION_FIRST]
    dec rcx
    PIECES_SECRET r11, rcx
    call rt__piece_add
    mov rsi, rbx
    add r13, r15
    dec qword ptr [rsp + DEAL_LEFT]
    jnz 7b
    mov r13, [rsp + DEAL_REGIONS]
    mov [rsp + DEAL_LEFT], r12
    jmp 7b
12: inc r10d
    shr r8, 1
    jnz 6b
8:  LEAVE_5 16
    ret
    DAMAGED

// rdi = region -> its memory in the frame, 0 = none
INNER rt__pieces_first
    mov rax, [rdi + REGION_FIRST]
    test al, 1
    jz 2f
    lea rcx, [rax - 1]
    mov rax, [rcx + PIECES_FIRST]
    xor rax, rcx
    xor rax, [rip + rt__secret]
    CHECK_WORD rax, rdx
2:  ret
    DAMAGED

// rdi = region that begins again: without table, the current area is the memory of the frame
INNER rt__pieces_end
    mov rcx, [rdi + REGION_FIRST]
    test cl, 1
    jz 2f
    dec rcx
    mov rdx, [rip + rt__secret]
    xor rdx, rcx
    mov rsi, [rcx + PIECES_END]
    xor rsi, rdx
    xor rsi, PIECES_END
    xor rdx, [rcx + PIECES_FIRST]
    CHECK_WORD rdx, rax
    mov rax, rsi
    shr rax, ADDRESS_BITS
    jnz 99f
    mov [rdi + REGION_FIRST], rdx
    mov [rdi + REGION_CUR], rdx
    mov [rdi + REGION_END], rsi
2:  ret
    DAMAGED

// rdi = parent, rsi = child without memory of a frame: the parent gets the pieces, also those that were never memory of the
// child: a round of a parallel loop gives back what it has replaced to the region that stands in for the outer one
INNER rt__pieces_join
    mov r8, [rsi + REGION_FIRST]
    test r8b, 1
    jz 2f
    mov rcx, [rdi + REGION_FIRST]
    test cl, 1
    jnz Lpieces_move
    mov [rdi + REGION_FIRST], r8
    dec r8
    xor rcx, [rip + rt__secret]
    xor rcx, r8
    mov [r8 + PIECES_FIRST], rcx
2:  ret

// Both have a table. r8, rcx = REGION_FIRST of child and parent: every piece moves, the table behind them
LOCAL Lpieces_move
    ENTER
    push r12
    push r13
    dec rcx
    dec r8
    PIECES_SECRET r11, rcx
    PIECES_SECRET r9, r8
    mov r12, [r8 + PIECES_ROWS]
    xor r10d, r10d
3:  test r12b, 1
    jz 5f
    mov rsi, [r8 + 8 * r10 + PIECES_HEADS]
    xor rsi, r9
    CHECK_WORD rsi, rax
4:  test rsi, rsi
    jz 5f
    READ_NEXT r13, rsi, r9, rax
    READ_SIZE rdx, rsi, r9, rax
    call rt__piece_add
    mov rsi, r13
    jmp 4b
5:  inc r10d
    shr r12, 1
    jnz 3b
    mov rsi, r8
    mov edx, PIECES_BYTES
    call rt__piece_add
    pop r13
    pop r12
    LEAVE
    ret
    DAMAGED
