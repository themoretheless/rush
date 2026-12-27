// Known images: compiled code with its tables for messages. A program has one; the server that
// compiles and runs parts of a program in one process has many at a time.
//
// The table is read by the handler of faults, so readers take no lock: the number of changes is odd
// while a row is written, and a reader starts again when it has changed. A writer cannot fault
// between the two steps, because it touches nothing but the table: the handler never waits for a
// writer on its own thread. This processor shows stores and loads to others in the order of the program, so no
// fences are needed.
#include "rt.inc"

#define IMAGES_LOCK 0
#define IMAGES_CHANGES 4
#define IMAGES_USED 8                   // rows up to the last one in use
#define IMAGES_ROWS 16
#define IMAGES_MAX 4096
#define ROW_START 0                     // first byte of the code, 0 = free
#define ROW_END 8
#define ROW_BLOCK 16
#define ROW_BYTES 24

ZEROS_SHARED rt__images, IMAGES_ROWS + ROW_BYTES * IMAGES_MAX, 3

// rt_image_add(block) -> 1 the code behind this information block is known from now on,
// 0 = it is no information block, or the table is full
FUNC rt_image_add
    PROBE
    ENTER_5
    mov r12, rdi
    movabs rcx, 0x31464E4948535552      // RUSHINF1
    cmp [r12], rcx
    jne 8f
    mov r13, [r12 + 8]                  // distance to the code
    add r13, r12
    mov r14, [r12 + INFO_CODE_BYTES]
    test r14, r14
    jz 8f
    add r14, r13
    jc 8f
    lea rbx, [rip + rt__images]
    mov rdi, rbx
    call rt__lock_take
    mov ecx, [rbx + IMAGES_USED]
    lea rdx, [rbx + IMAGES_ROWS]
    xor eax, eax
1:  cmp eax, ecx
    jae 2f
    cmp qword ptr [rdx + ROW_START], 0
    je 3f
    add rdx, ROW_BYTES
    inc eax
    jmp 1b
2:  cmp ecx, IMAGES_MAX
    jae 7f
3:  inc eax                             // the row may be a new one at the end
    cmp eax, ecx
    cmovb eax, ecx
    inc dword ptr [rbx + IMAGES_CHANGES]
    mov [rdx + ROW_START], r13
    mov [rdx + ROW_END], r14
    mov [rdx + ROW_BLOCK], r12
    mov [rbx + IMAGES_USED], eax
    inc dword ptr [rbx + IMAGES_CHANGES]
    mov r12d, 1
    jmp 9f
7:  xor r12d, r12d
9:  mov rdi, rbx
    call rt__lock_give
    mov eax, r12d
    LEAVE_5
    ret
8:  xor eax, eax
    LEAVE_5
    ret

// rt_image_remove(block): forgets the code. None of it may run, and no record of a failure in it
// may be waiting for its text
FUNC rt_image_remove
    PROBE
    ENTER_5
    mov r12, rdi
    lea rbx, [rip + rt__images]
    mov rdi, rbx
    call rt__lock_take
    mov ecx, [rbx + IMAGES_USED]
    lea rdx, [rbx + IMAGES_ROWS]
1:  test ecx, ecx
    jz 3f
    cmp [rdx + ROW_BLOCK], r12
    jne 2f
    cmp qword ptr [rdx + ROW_START], 0
    jne 4f
2:  add rdx, ROW_BYTES
    dec ecx
    jmp 1b
4:  xor eax, eax
    inc dword ptr [rbx + IMAGES_CHANGES]
    mov [rdx + ROW_START], rax
    mov [rdx + ROW_END], rax
    mov [rdx + ROW_BLOCK], rax
    inc dword ptr [rbx + IMAGES_CHANGES]
3:  mov rdi, rbx
    call rt__lock_give
    LEAVE_5
    ret

// rdi = return address -> rax = information block, rdx, rcx = first byte and end of the code; rax = 0: in no
// known image. A return address may stand right behind the code, but not on its first byte.
// Safe in the handler of faults. Changes rsi r8 r9 r10 as well
INNER rt__image_find
    lea rsi, [rip + rt__images]
1:  mov r8d, [rsi + IMAGES_CHANGES]
    test r8d, 1
    jnz 4f
    mov r9d, [rsi + IMAGES_USED]
    lea r10, [rsi + IMAGES_ROWS]
    xor eax, eax
2:  test r9d, r9d
    jz 3f
    mov rdx, [r10 + ROW_START]
    mov rcx, [r10 + ROW_END]
    add r10, ROW_BYTES
    dec r9d
    cmp rdi, rdx
    jbe 2b
    cmp rdi, rcx
    ja 2b
    mov rax, [r10 + ROW_BLOCK - ROW_BYTES]
3:  cmp r8d, [rsi + IMAGES_CHANGES]
    jne 1b
    ret
4:  pause
    jmp 1b

// The tables in a block are sorted by the first 32 bits of a row, an offset in the code.
// rdi = first row, esi = number of rows, edx = bytes of a row, ecx = offset
// -> rax = the last row that does not start behind the offset, 0 = none. Changes rsi r8 r9
INNER rt__row_find
    xor r8d, r8d                        // rows below are not higher, those from esi on are
1:  cmp r8d, esi
    jae 2f
    lea r9, [r8 + rsi]
    shr r9, 1
    mov rax, r9
    imul rax, rdx
    cmp [rdi + rax], ecx
    ja 3f
    lea r8d, [r9 + 1]
    jmp 1b
3:  mov esi, r9d
    jmp 1b
2:  xor eax, eax
    test r8d, r8d
    jz 4f
    lea eax, [r8 - 1]
    imul rax, rdx
    add rax, rdi
4:  ret

// rt_symbol(name, length) -> address of the routine of the runtime with this name, 0 = there is none
FUNC rt_symbol
    lea r8, [rip + __start_rt_syms]
    lea r9, [rip + __stop_rt_syms]
1:  cmp r8, r9
    jae 4f
    mov r10, [r8]
    mov r11, [r8 + 8]
    add r8, 16
    xor eax, eax
2:  movzx ecx, byte ptr [r10 + rax]
    cmp rax, rsi
    jae 3f
    movzx edx, byte ptr [rdi + rax]
    inc rax
    cmp ecx, edx
    jne 1b
    test ecx, ecx
    jnz 2b
    jmp 1b                              // a zero byte in the name that is asked for
3:  test ecx, ecx
    jnz 1b
    mov rax, r11
    ret
4:  xor eax, eax
    ret
