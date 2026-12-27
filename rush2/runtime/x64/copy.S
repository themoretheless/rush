// Copies and fills that compiled programs ask for by the names of C: there is no C library here.
// Both have no frame and leave the stack alone, so a fault in them shows the caller of the copy.
#include "rt.inc"

// memmove(to, from, bytes) -> to. The two may overlap: whatever a store could destroy has been read before
NAMED memmove
    mov rax, rdi
    cmp rdx, 32
    ja 5f
    cmp edx, 16
    jae 4f
    cmp edx, 8
    jae 3f
    cmp edx, 4
    jae 2f
    test edx, edx
    jz 1f
    movzx ecx, byte ptr [rsi]           // 1 to 3: first, middle, last
    movzx r8d, byte ptr [rsi + rdx - 1]
    mov r9d, edx
    shr r9d, 1
    movzx r10d, byte ptr [rsi + r9]
    mov [rdi], cl
    mov [rdi + r9], r10b
    mov [rdi + rdx - 1], r8b
1:  ret
2:  mov ecx, [rsi]
    mov r8d, [rsi + rdx - 4]
    mov [rdi], ecx
    mov [rdi + rdx - 4], r8d
    ret
3:  mov rcx, [rsi]
    mov r8, [rsi + rdx - 8]
    mov [rdi], rcx
    mov [rdi + rdx - 8], r8
    ret
4:  vmovdqu xmm0, [rsi]
    vmovdqu xmm1, [rsi + rdx - 16]
    vmovdqu [rdi], xmm0
    vmovdqu [rdi + rdx - 16], xmm1
    ret
5:  vmovdqu ymm0, [rsi]
    vmovdqu ymm1, [rsi + rdx - 32]
    cmp rdx, 64
    ja 6f
    vmovdqu [rdi], ymm0
    vmovdqu [rdi + rdx - 32], ymm1
    vzeroupper
    ret
6:  vmovdqu ymm2, [rsi + 32]
    vmovdqu ymm3, [rsi + rdx - 64]
    cmp rdx, 128
    jbe 9f
    mov rcx, rdi
    sub rcx, rsi
    cmp rcx, rdx
    jb 7f
    // Upwards, from the first border of 32 bytes. ymm0 is the beginning; the last 128 bytes are read now, written at the end
    vmovdqu ymm2, [rsi + rdx - 96]
    vmovdqu ymm4, [rsi + rdx - 128]
    lea r8, [rdi + rdx - 128]
    sub rsi, rdi
    lea rcx, [rdi + 32]
    and rcx, -32
    .p2align 4
61: cmp rcx, r8
    jae 62f
    vmovdqu ymm5, [rsi + rcx]
    vmovdqu ymm6, [rsi + rcx + 32]
    vmovdqu ymm7, [rsi + rcx + 64]
    vmovdqu ymm8, [rsi + rcx + 96]
    vmovdqa [rcx], ymm5
    vmovdqa [rcx + 32], ymm6
    vmovdqa [rcx + 64], ymm7
    vmovdqa [rcx + 96], ymm8
    sub rcx, -128
    jmp 61b
62: vmovdqu [r8], ymm4
    vmovdqu [r8 + 32], ymm2
    vmovdqu [r8 + 64], ymm3
    vmovdqu [r8 + 96], ymm1
    vmovdqu [rax], ymm0
    vzeroupper
    ret
    // Downwards, because the target begins inside of the source. ymm1 is the end; the first 128 bytes are written last
7:  vmovdqu ymm3, [rsi + 64]
    vmovdqu ymm4, [rsi + 96]
    lea r8, [rdi + 128]
    lea r9, [rdi + rdx - 32]
    lea rcx, [rdi + rdx - 1]
    and rcx, -32
    sub rsi, rdi
    .p2align 4
71: cmp rcx, r8
    jbe 72f
    vmovdqu ymm5, [rsi + rcx - 32]
    vmovdqu ymm6, [rsi + rcx - 64]
    vmovdqu ymm7, [rsi + rcx - 96]
    vmovdqu ymm8, [rsi + rcx - 128]
    vmovdqa [rcx - 32], ymm5
    vmovdqa [rcx - 64], ymm6
    vmovdqa [rcx - 96], ymm7
    vmovdqa [rcx - 128], ymm8
    add rcx, -128
    jmp 71b
72: vmovdqu [r9], ymm1
    vmovdqu [rax], ymm0
    vmovdqu [rax + 32], ymm2
    vmovdqu [rax + 64], ymm3
    vmovdqu [rax + 96], ymm4
    vzeroupper
    ret
9:  vmovdqu [rdi], ymm0                 // 65 to 128
    vmovdqu [rdi + 32], ymm2
    vmovdqu [rdi + rdx - 64], ymm3
    vmovdqu [rdi + rdx - 32], ymm1
    vzeroupper
    ret

// memset(to, byte, bytes) -> to
NAMED memset
    mov rax, rdi
    vmovd xmm0, esi
    vpbroadcastb ymm0, xmm0
    cmp rdx, 32
    jae 4f
    cmp edx, 16
    jae 3f
    vmovq rcx, xmm0
    cmp edx, 8
    jae 2f
    cmp edx, 4
    jae 1f
    test edx, edx
    jz 8f
    mov [rdi], cl                       // 1 to 3: first, middle, last
    mov [rdi + rdx - 1], cl
    shr edx, 1
    mov [rdi + rdx], cl
    jmp 8f
1:  mov [rdi], ecx
    mov [rdi + rdx - 4], ecx
    jmp 8f
2:  mov [rdi], rcx
    mov [rdi + rdx - 8], rcx
    jmp 8f
3:  vmovdqu [rdi], xmm0
    vmovdqu [rdi + rdx - 16], xmm0
    jmp 8f
4:  vmovdqu [rdi], ymm0
    lea r8, [rdi + rdx - 32]
    vmovdqu [r8], ymm0
    lea rcx, [rdi + 32]
    and rcx, -32
5:  cmp rcx, r8
    jae 8f
    vmovdqa [rcx], ymm0
    add rcx, 32
    jmp 5b
8:  vzeroupper
    ret
