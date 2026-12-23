// SHA-256 of every page of an area: tools/sha256_arm64.S for a compiler that runs on x86-64. Only programs for macOS are signed
// with these hashes, so it is written to be short, not to be fast.
#include "../runtime/x64/rt.inc"

#define SHA_WORDS 0                     // frame: the 16 words of a block, a block for the end, the state, the arguments
#define SHA_LAST 64
#define SHA_STATE 192
#define SHA_OUT 224
#define SHA_LEFT 232
#define SHA_PAGE 240
#define SHA_COUNT 248
#define SHA_FROM 256
#define SHA_ROOM 288

// rt_ext_0100(v { address, bytes, bytes of a page (a multiple of 64), where 32 bytes for each page go }) -> number of pages
FUNC rt_ext_0100
    ENTER_5 SHA_ROOM
    mov rax, [rdi]
    mov rcx, [rax]
    mov [rsp + SHA_FROM], rcx
    mov rcx, [rax + 8]
    mov [rsp + SHA_LEFT], rcx
    mov rcx, [rax + 16]
    mov [rsp + SHA_PAGE], rcx
    mov rcx, [rax + 24]
    mov [rsp + SHA_OUT], rcx
    mov qword ptr [rsp + SHA_COUNT], 0
1:  mov r14, [rsp + SHA_LEFT]
    test r14, r14
    jle 9f
    vmovups ymm0, [rip + Lsha_first]
    vmovups [rsp + SHA_STATE], ymm0
    cmp r14, [rsp + SHA_PAGE]
    cmova r14, [rsp + SHA_PAGE]
    mov r15, r14                        // bytes of this page
    sub [rsp + SHA_LEFT], r14
2:  cmp r14, 64
    jb 3f
    mov rsi, [rsp + SHA_FROM]
    call Lsha_block
    add qword ptr [rsp + SHA_FROM], 64
    sub r14, 64
    jmp 2b
    // What is left, a byte 0x80, zeros and the number of bits
3:  vpxor xmm0, xmm0, xmm0
    vmovdqu [rsp + SHA_LAST], ymm0
    vmovdqu [rsp + SHA_LAST + 32], ymm0
    vmovdqu [rsp + SHA_LAST + 64], ymm0
    vmovdqu [rsp + SHA_LAST + 96], ymm0
    lea rdi, [rsp + SHA_LAST]
    mov rsi, [rsp + SHA_FROM]
    mov rcx, r14
    rep movsb
    mov [rsp + SHA_FROM], rsi
    mov byte ptr [rdi], 0x80
    shl r15, 3
    lea r12, [rsp + SHA_LAST + 56]
    lea rax, [r12 + 64]
    cmp r14, 56
    cmovae r12, rax
    movbe [r12], r15
    lea rsi, [rsp + SHA_LAST]
    cmp r14, 56
    jb 4f
    call Lsha_block
    lea rsi, [rsp + SHA_LAST + 64]
4:  call Lsha_block
    mov rdi, [rsp + SHA_OUT]
    xor ecx, ecx
5:  mov eax, [rsp + SHA_STATE + 4 * rcx]
    movbe [rdi + 4 * rcx], eax
    inc ecx
    cmp ecx, 8
    jb 5b
    add qword ptr [rsp + SHA_OUT], 32
    inc qword ptr [rsp + SHA_COUNT]
    jmp 1b
9:  mov rax, [rsp + SHA_COUNT]
    LEAVE_5 SHA_ROOM
    ret

// In the frame of rt_ext_0100. rsi = 64 bytes: changes the state. Keeps r14 r15
#define IN 16                           // the return address and rbp lie between
LOCAL Lsha_block
    push rbp
    mov rbp, rsp
    mov eax, [rsp + IN + SHA_STATE]     // eax ebx ecx edx r8d r9d r10d r11d = a b c d e f g h
    mov ebx, [rsp + IN + SHA_STATE + 4]
    mov ecx, [rsp + IN + SHA_STATE + 8]
    mov edx, [rsp + IN + SHA_STATE + 12]
    mov r8d, [rsp + IN + SHA_STATE + 16]
    mov r9d, [rsp + IN + SHA_STATE + 20]
    mov r10d, [rsp + IN + SHA_STATE + 24]
    mov r11d, [rsp + IN + SHA_STATE + 28]
    xor edi, edi
    // The word of this round: one of the block, then made of four earlier ones
1:  cmp edi, 16
    jae 2f
    movbe r12d, [rsi + 4 * rdi]
    jmp 3f
2:  lea r13d, [rdi + 1]
    and r13d, 15
    mov r13d, [rsp + IN + SHA_WORDS + 4 * r13]
    rorx r12d, r13d, 7
    shr r13d, 3
    xor r12d, r13d
    lea r13d, [rdi + 1]
    and r13d, 15
    rorx r13d, dword ptr [rsp + IN + SHA_WORDS + 4 * r13], 18
    xor r12d, r13d
    lea r13d, [rdi + 14]
    and r13d, 15
    mov r13d, [rsp + IN + SHA_WORDS + 4 * r13]
    push rsi
    rorx esi, r13d, 17
    shr r13d, 10
    xor esi, r13d
    lea r13d, [rdi + 14]
    and r13d, 15
    rorx r13d, dword ptr [rsp + 8 + IN + SHA_WORDS + 4 * r13], 19
    xor esi, r13d
    add r12d, esi
    pop rsi
    lea r13d, [rdi + 9]
    and r13d, 15
    add r12d, [rsp + IN + SHA_WORDS + 4 * r13]
    mov r13d, edi
    and r13d, 15
    add r12d, [rsp + IN + SHA_WORDS + 4 * r13]
3:  mov r13d, edi
    and r13d, 15
    mov [rsp + IN + SHA_WORDS + 4 * r13], r12d
    // r12d = h + word + constant + s1(e) + choice(e, f, g)
    lea r13, [rip + Lsha_constants]
    add r12d, [r13 + 4 * rdi]
    add r12d, r11d
    rorx r11d, r8d, 6
    rorx r13d, r8d, 11
    xor r11d, r13d
    rorx r13d, r8d, 25
    xor r11d, r13d
    add r12d, r11d
    andn r11d, r8d, r10d
    mov r13d, r8d
    and r13d, r9d
    xor r11d, r13d
    add r12d, r11d
    mov r11d, r10d
    mov r10d, r9d
    mov r9d, r8d
    lea r8d, [rdx + r12]
    // the new a = r12d + s0(a) + majority(a, b, c)
    push rsi
    mov esi, eax
    and esi, ebx
    mov r13d, eax
    xor r13d, ebx
    and r13d, ecx
    xor esi, r13d
    add r12d, esi
    rorx esi, eax, 2
    rorx r13d, eax, 13
    xor esi, r13d
    rorx r13d, eax, 22
    xor esi, r13d
    add r12d, esi
    pop rsi
    mov edx, ecx
    mov ecx, ebx
    mov ebx, eax
    mov eax, r12d
    inc edi
    cmp edi, 64
    jb 1b
    add [rsp + IN + SHA_STATE], eax
    add [rsp + IN + SHA_STATE + 4], ebx
    add [rsp + IN + SHA_STATE + 8], ecx
    add [rsp + IN + SHA_STATE + 12], edx
    add [rsp + IN + SHA_STATE + 16], r8d
    add [rsp + IN + SHA_STATE + 20], r9d
    add [rsp + IN + SHA_STATE + 24], r10d
    add [rsp + IN + SHA_STATE + 28], r11d
    pop rbp
    ret

.section .rodata, "a", @progbits
.balign 16
Lsha_first:
    .long 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
Lsha_constants:
    .long 0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5
    .long 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174
    .long 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da
    .long 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967
    .long 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85
    .long 0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070
    .long 0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3
    .long 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
