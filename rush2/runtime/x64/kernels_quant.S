// x86-64 quantized and half-precision GEMV kernels (no libc dependencies; safe for runtime_windows.a).
//   rk_gemv_f16_x64(m, n, a, lda, x, y)
//   rk_gemv_bf16_x64(m, n, a, lda, x, y)
//   rk_gemv_q8_0_x64(m, n, a, stride, x, y)
//   rk_gemv_q4_0_x64(m, n, a, stride, x, y)
//   rk_gemv_q4_k_x64(m, n, a, stride, x, y)
//   rk_gemv_q6_k_x64(m, n, a, stride, x, y)
#include "rt.inc"

// Exact IEEE 754 binary16 (in eax, low 16 bits) -> binary32 (in xmm0).
// Clobbers eax, ecx, edx.
LOCAL Lf16_to_f32
    movzx eax, ax
    mov ecx, eax
    and ecx, 0x8000                     // sign
    shl ecx, 16
    mov edx, eax
    and edx, 0x7FFF                     // abs half
    test edx, edx
    jz 2f                               // +-0
    mov eax, edx
    shr eax, 10                         // exp
    and edx, 0x03FF                     // frac
    cmp eax, 31
    je 3f                               // Inf / NaN
    test eax, eax
    jz 1f                               // subnormal
    add eax, 112                        // 127 - 15
    shl eax, 23
    shl edx, 13
    or eax, edx
    or ecx, eax
    jmp 2f
1:  mov eax, 113                        // subnormal half -> normal f32
11: shl edx, 1
    dec eax
    test edx, 0x0400
    jz 11b
    and edx, 0x03FF
    shl eax, 23
    shl edx, 13
    or eax, edx
    or ecx, eax
    jmp 2f
3:  shl edx, 13
    or edx, 0x7F800000
    or ecx, edx
2:  vmovd xmm0, ecx
    ret

// rk_gemv_f16_x64(rdi=m, rsi=n, rdx=a, rcx=lda, r8=x, r9=y)
NAMED rk_gemv_f16_x64
    ENTER_5 16
    mov [rsp + 0], rdi
    mov [rsp + 8], rsi
    mov r12, rdx
    mov r13, rcx
    mov r14, r8
    mov r15, r9
    xor rbx, rbx
Lf16_row:
    cmp rbx, [rsp + 0]
    jae Lf16_done
    mov rax, rbx
    imul rax, r13
    lea rdi, [r12 + rax * 2]
    xor r8, r8
    vxorps xmm4, xmm4, xmm4
Lf16_col:
    cmp r8, [rsp + 8]
    jae Lf16_store
    movzx eax, word ptr [rdi + r8 * 2]
    call Lf16_to_f32
    vmovss xmm1, [r14 + r8 * 4]
    vfmadd231ss xmm4, xmm0, xmm1
    inc r8
    jmp Lf16_col
Lf16_store:
    vmovss [r15 + rbx * 4], xmm4
    inc rbx
    jmp Lf16_row
Lf16_done:
    LEAVE_5 16
    ret

// rk_gemv_bf16_x64(rdi=m, rsi=n, rdx=a, rcx=lda, r8=x, r9=y)
NAMED rk_gemv_bf16_x64
    ENTER_5 16
    mov [rsp + 0], rdi
    mov [rsp + 8], rsi
    mov r12, rdx
    mov r13, rcx
    mov r14, r8
    mov r15, r9
    xor rbx, rbx
Lbf16_row:
    cmp rbx, [rsp + 0]
    jae Lbf16_done
    mov rax, rbx
    imul rax, r13
    lea rdi, [r12 + rax * 2]
    xor r8, r8
    vxorps xmm4, xmm4, xmm4
Lbf16_col:
    cmp r8, [rsp + 8]
    jae Lbf16_store
    movzx eax, word ptr [rdi + r8 * 2]
    shl eax, 16
    vmovd xmm0, eax
    vmovss xmm1, [r14 + r8 * 4]
    vfmadd231ss xmm4, xmm0, xmm1
    inc r8
    jmp Lbf16_col
Lbf16_store:
    vmovss [r15 + rbx * 4], xmm4
    inc rbx
    jmp Lbf16_row
Lbf16_done:
    LEAVE_5 16
    ret

// rk_gemv_q8_0_x64(rdi=m, rsi=n, rdx=a, rcx=stride_bytes, r8=x, r9=y)
// Q8_0 block: 32 elems, 34 bytes = [f16 d; i8 qs[32]]
NAMED rk_gemv_q8_0_x64
    ENTER_5 24
    mov [rsp + 0], rdi
    mov [rsp + 8], rsi
    shr rsi, 5
    mov [rsp + 16], rsi
    mov r12, rdx
    mov r13, rcx
    mov r14, r8
    mov r15, r9
    xor rbx, rbx
Lq8_row:
    cmp rbx, [rsp + 0]
    jae Lq8_done
    mov rax, rbx
    imul rax, r13
    lea rdi, [r12 + rax]
    mov rsi, r14
    xor r8, r8
    vxorps xmm4, xmm4, xmm4
Lq8_blk:
    cmp r8, [rsp + 16]
    jae Lq8_store
    movzx eax, word ptr [rdi]
    call Lf16_to_f32
    xor r9, r9
Lq8_elem:
    cmp r9, 32
    jae Lq8_next
    movsx eax, byte ptr [rdi + 2 + r9]
    vcvtsi2ss xmm1, xmm1, eax
    vmulss xmm1, xmm1, xmm0
    vmovss xmm2, [rsi + r9 * 4]
    vfmadd231ss xmm4, xmm1, xmm2
    inc r9
    jmp Lq8_elem
Lq8_next:
    add rdi, 34
    add rsi, 128
    inc r8
    jmp Lq8_blk
Lq8_store:
    vmovss [r15 + rbx * 4], xmm4
    inc rbx
    jmp Lq8_row
Lq8_done:
    LEAVE_5 24
    ret

// rk_gemv_q4_0_x64(rdi=m, rsi=n, rdx=a, rcx=stride_bytes, r8=x, r9=y)
// Q4_0 block: 32 elems, 18 bytes = [f16 d; u8 qs[16]] (low nibbles -> 0..15, high nibbles -> 16..31, -8)
NAMED rk_gemv_q4_0_x64
    ENTER_5 24
    mov [rsp + 0], rdi
    mov [rsp + 8], rsi
    shr rsi, 5
    mov [rsp + 16], rsi
    mov r12, rdx
    mov r13, rcx
    mov r14, r8
    mov r15, r9
    xor rbx, rbx
Lq40_row:
    cmp rbx, [rsp + 0]
    jae Lq40_done
    mov rax, rbx
    imul rax, r13
    lea rdi, [r12 + rax]
    mov rsi, r14
    xor r8, r8
    vxorps xmm4, xmm4, xmm4
Lq40_blk:
    cmp r8, [rsp + 16]
    jae Lq40_store
    movzx eax, word ptr [rdi]
    call Lf16_to_f32
    xor r9, r9
Lq40_elem:
    cmp r9, 16
    jae Lq40_next
    movzx eax, byte ptr [rdi + 2 + r9]
    mov ecx, eax
    and ecx, 15
    sub ecx, 8
    vcvtsi2ss xmm1, xmm1, ecx
    vmulss xmm1, xmm1, xmm0
    vmovss xmm2, [rsi + r9 * 4]
    vfmadd231ss xmm4, xmm1, xmm2
    shr eax, 4
    sub eax, 8
    vcvtsi2ss xmm1, xmm1, eax
    vmulss xmm1, xmm1, xmm0
    vmovss xmm2, [rsi + r9 * 4 + 64]
    vfmadd231ss xmm4, xmm1, xmm2
    inc r9
    jmp Lq40_elem
Lq40_next:
    add rdi, 18
    add rsi, 128
    inc r8
    jmp Lq40_blk
Lq40_store:
    vmovss [r15 + rbx * 4], xmm4
    inc rbx
    jmp Lq40_row
Lq40_done:
    LEAVE_5 24
    ret

// rk_gemv_q4_k_x64(rdi=m, rsi=n, rdx=a, rcx=stride_bytes, r8=x, r9=y)
// Q4_K block: 256 elems, 144 bytes = [f16 d; f16 dmin; u8 scales[12]; u8 qs[128]]
NAMED rk_gemv_q4_k_x64
    ENTER_5 48
    mov [rsp + 0], rdi
    shr rsi, 8
    mov [rsp + 8], rsi
    mov r12, rdx
    mov r13, rcx
    mov r14, r8
    mov r15, r9
    xor rbx, rbx
Lq4k_row:
    cmp rbx, [rsp + 0]
    jae Lq4k_done
    mov rax, rbx
    imul rax, r13
    lea rdi, [r12 + rax]
    mov rsi, r14
    xor r8, r8
    vxorps xmm4, xmm4, xmm4
Lq4k_blk:
    cmp r8, [rsp + 8]
    jae Lq4k_store
    movzx eax, word ptr [rdi]
    call Lf16_to_f32
    vmovss [rsp + 16], xmm0             // d
    movzx eax, word ptr [rdi + 2]
    call Lf16_to_f32
    vmovss [rsp + 20], xmm0             // dmin
    xor r9, r9                          // sub-block g = 0..7
Lq4k_g:
    cmp r9, 8
    jae Lq4k_next
    cmp r9, 4
    jae 1f
    movzx eax, byte ptr [rdi + 4 + r9]
    and eax, 63
    movzx ecx, byte ptr [rdi + 8 + r9]
    and ecx, 63
    jmp 2f
1:  mov r10, r9
    sub r10, 4
    movzx eax, byte ptr [rdi + 12 + r10]
    mov ecx, eax
    and eax, 15
    movzx edx, byte ptr [rdi + 4 + r10]
    shr edx, 6
    shl edx, 4
    or eax, edx
    shr ecx, 4
    movzx edx, byte ptr [rdi + 8 + r10]
    shr edx, 6
    shl edx, 4
    or ecx, edx
2:  vcvtsi2ss xmm5, xmm5, eax
    vmulss xmm5, xmm5, [rsp + 16]       // eff_d = d * sc
    vcvtsi2ss xmm6, xmm6, ecx
    vmulss xmm6, xmm6, [rsp + 20]       // eff_m = dmin * mn
    mov r10, r9
    shr r10, 1
    shl r10, 5
    lea r10, [rdi + 16 + r10]
    mov r11, r9
    and r11, 1
    shl r11, 2
    mov [rsp + 24], r11                 // shift = 0 or 4
    mov rax, r9
    shl rax, 5
    lea rdx, [rsi + rax * 4]            // x + g*32
    xor r11, r11
Lq4k_el:
    cmp r11, 32
    jae Lq4k_g_next
    movzx eax, byte ptr [r10 + r11]
    mov ecx, [rsp + 24]
    shr eax, cl
    and eax, 15
    vcvtsi2ss xmm1, xmm1, eax
    vmulss xmm1, xmm1, xmm5
    vsubss xmm1, xmm1, xmm6             // eff_d * q - eff_m
    vmovss xmm2, [rdx + r11 * 4]
    vfmadd231ss xmm4, xmm1, xmm2
    inc r11
    jmp Lq4k_el
Lq4k_g_next:
    inc r9
    jmp Lq4k_g
Lq4k_next:
    add rdi, 144
    add rsi, 1024
    inc r8
    jmp Lq4k_blk
Lq4k_store:
    vmovss [r15 + rbx * 4], xmm4
    inc rbx
    jmp Lq4k_row
Lq4k_done:
    LEAVE_5 48
    ret

// rk_gemv_q6_k_x64(rdi=m, rsi=n, rdx=a, rcx=stride_bytes, r8=x, r9=y)
// Q6_K block: 256 elems, 210 bytes = [u8 ql[128]; u8 qh[64]; i8 groups[16]; f16 scale]
// Formula matching std/tensor.rush:
//   q = nibble(ql, i, 64) | ((qh[i/128*32 + i%32] >> ((i/32)%4*2) & 3) << 4)
//   val = scale * groups[i/16] * (q - 32)
NAMED rk_gemv_q6_k_x64
    ENTER_5 48
    mov [rsp + 0], rdi                  // m
    shr rsi, 8                          // nblocks = n / 256
    mov [rsp + 8], rsi
    mov r12, rdx                        // a
    mov r13, rcx                        // stride
    mov r14, r8                         // x
    mov r15, r9                         // y
    xor rbx, rbx                        // row
Lq6k_row:
    cmp rbx, [rsp + 0]
    jae Lq6k_done
    mov rax, rbx
    imul rax, r13
    lea rdi, [r12 + rax]                // block ptr
    mov rsi, r14                        // x ptr
    xor r8, r8                          // block idx
    vxorps xmm4, xmm4, xmm4             // acc
Lq6k_blk:
    cmp r8, [rsp + 8]
    jae Lq6k_store
    mov [rsp + 24], r8                  // save block idx
    movzx eax, word ptr [rdi + 208]     // f16 scale
    call Lf16_to_f32
    vmovss xmm5, xmm0, xmm0             // xmm5 = scale (preserved across loop)
    xor r9, r9                          // i = 0..255
Lq6k_elem:
    cmp r9, 256
    jae Lq6k_next
    // ql byte: (i / 128) * 64 + (i % 64)
    mov rax, r9
    shr rax, 7
    shl rax, 6
    mov rcx, r9
    and rcx, 63
    add rax, rcx
    movzx r10d, byte ptr [rdi + rax]
    // shift = ((i / 64) & 1) * 4
    mov rcx, r9
    shr rcx, 6
    and rcx, 1
    shl rcx, 2
    shr r10d, cl
    and r10d, 15                        // low 4 bits

    // qh byte: (i / 128) * 32 + (i % 32)
    mov rax, r9
    shr rax, 7
    shl rax, 5
    mov rcx, r9
    and rcx, 31
    add rax, rcx
    movzx r11d, byte ptr [rdi + 128 + rax]
    // shift = ((i / 32) & 3) * 2
    mov rcx, r9
    shr rcx, 5
    and rcx, 3
    shl rcx, 1
    shr r11d, cl
    and r11d, 3
    shl r11d, 4
    or r10d, r11d
    sub r10d, 32                        // signed q in [-32..31]

    // group scale: groups[i / 16] (i8)
    mov rax, r9
    shr rax, 4
    movsx r11d, byte ptr [rdi + 192 + rax]
    imul r10d, r11d
    vcvtsi2ss xmm1, xmm1, r10d
    vmulss xmm1, xmm1, xmm5
    vmovss xmm2, [rsi + r9 * 4]
    vfmadd231ss xmm4, xmm1, xmm2
    inc r9
    jmp Lq6k_elem
Lq6k_next:
    mov r8, [rsp + 24]
    add rdi, 210
    add rsi, 1024
    inc r8
    jmp Lq6k_blk
Lq6k_store:
    vmovss [r15 + rbx * 4], xmm4
    inc rbx
    jmp Lq6k_row
Lq6k_done:
    LEAVE_5 48
    ret
