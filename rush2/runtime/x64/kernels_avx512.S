// x86-64 AVX-512 / AVX512_BF16 / AVX512_FP16 / AVX512_VNNI + AVX2 fallback kernels.
// Assembles cleanly with clang --target=x86_64-linux-gnu (no host dependency on AVX-512).
#include "rt.inc"

// Feature bits returned by rt_x64_features()
#define X64_FEAT_AVX2         (1 << 0)
#define X64_FEAT_FMA          (1 << 1)
#define X64_FEAT_AVX512F      (1 << 2)
#define X64_FEAT_AVX512BW     (1 << 3)
#define X64_FEAT_AVX512DQ     (1 << 4)
#define X64_FEAT_AVX512VL     (1 << 5)
#define X64_FEAT_AVX512_VNNI  (1 << 6)
#define X64_FEAT_AVX512_BF16  (1 << 7)
#define X64_FEAT_AVX512_FP16  (1 << 8)

ZEROS Lx64_feat_cache, 8, 3
ZEROS Lx64_feat_known, 8, 3

// rt_x64_features() -> bitmask of X64_FEAT_*
FUNC rt_x64_features
    cmp qword ptr [rip + Lx64_feat_known], 0
    jne 9f
    push rbx
    xor r8d, r8d                        // result bits

    // Leaf 1: check OSXSAVE (ecx bit 27) and FMA (ecx bit 12)
    mov eax, 1
    xor ecx, ecx
    cpuid
    test ecx, (1 << 12)
    jz 1f
    or r8d, X64_FEAT_FMA
1:  test ecx, (1 << 27)
    jz 8f
    test ecx, (1 << 28)                 // AVX
    jz 8f
    xor ecx, ecx
    xgetbv                              // eax = XCR0 low
    mov r9d, eax
    and eax, 0x06                       // XMM + YMM
    cmp eax, 0x06
    jne 8f

    // Leaf 7, subleaf 0: AVX2 + AVX512F/DQ/BW/VNNI/FP16/VL
    mov eax, 7
    xor ecx, ecx
    cpuid
    test ebx, (1 << 5)                  // AVX2
    jz 2f
    or r8d, X64_FEAT_AVX2
2:  and r9d, 0xE6                       // XMM + YMM + opmask + ZMM_Hi256 + Hi16_ZMM
    cmp r9d, 0xE6
    jne 8f
    test ebx, (1 << 16)                 // AVX512F
    jz 8f
    or r8d, X64_FEAT_AVX512F
    test ebx, (1 << 17)                 // AVX512DQ
    jz 3f
    or r8d, X64_FEAT_AVX512DQ
3:  test ebx, (1 << 30)                 // AVX512BW
    jz 4f
    or r8d, X64_FEAT_AVX512BW
4:  test ebx, (1 << 31)                 // AVX512VL
    jz 5f
    or r8d, X64_FEAT_AVX512VL
5:  test ecx, (1 << 11)                 // AVX512_VNNI
    jz 6f
    or r8d, X64_FEAT_AVX512_VNNI
6:  test edx, (1 << 23)                 // AVX512_FP16
    jz 7f
    or r8d, X64_FEAT_AVX512_FP16

7:  // Leaf 7, subleaf 1: AVX512_BF16 (eax bit 5)
    mov eax, 7
    mov ecx, 1
    cpuid
    test eax, (1 << 5)
    jz 8f
    or r8d, X64_FEAT_AVX512_BF16

8:  mov [rip + Lx64_feat_cache], r8
    mov qword ptr [rip + Lx64_feat_known], 1
    pop rbx
9:  mov rax, [rip + Lx64_feat_cache]
    ret

// rk_dot_f32_avx512(a: Ptr<f32>, b: Ptr<f32>, n: int) -> f32 in xmm0
NAMED rk_dot_f32_avx512
    ENTER_5
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    call rt_x64_features
    test eax, X64_FEAT_AVX512F
    jz Ldot_avx2

    vxorps zmm0, zmm0, zmm0
    vxorps zmm1, zmm1, zmm1
    vxorps zmm2, zmm2, zmm2
    vxorps zmm3, zmm3, zmm3
    xor ecx, ecx
    mov r8, r14
    and r8, -64
1:  cmp rcx, r8
    jae 2f
    vmovups zmm4, [r12 + rcx * 4]
    vmovups zmm5, [r13 + rcx * 4]
    vfmadd231ps zmm0, zmm4, zmm5
    vmovups zmm6, [r12 + rcx * 4 + 64]
    vmovups zmm7, [r13 + rcx * 4 + 64]
    vfmadd231ps zmm1, zmm6, zmm7
    vmovups zmm8, [r12 + rcx * 4 + 128]
    vmovups zmm9, [r13 + rcx * 4 + 128]
    vfmadd231ps zmm2, zmm8, zmm9
    vmovups zmm10, [r12 + rcx * 4 + 192]
    vmovups zmm11, [r13 + rcx * 4 + 192]
    vfmadd231ps zmm3, zmm10, zmm11
    add rcx, 64
    jmp 1b
2:  vaddps zmm0, zmm0, zmm1
    vaddps zmm2, zmm2, zmm3
    vaddps zmm0, zmm0, zmm2
    mov r8, r14
    and r8, -16
3:  cmp rcx, r8
    jae 4f
    vmovups zmm4, [r12 + rcx * 4]
    vmovups zmm5, [r13 + rcx * 4]
    vfmadd231ps zmm0, zmm4, zmm5
    add rcx, 16
    jmp 3b
4:  // Tail with k1 opmask
    mov rax, r14
    sub rax, rcx
    test rax, rax
    jz 5f
    mov edx, 1
    mov ecx, eax
    shl edx, cl
    dec edx
    kmovw k1, edx
    mov rcx, r8
    vmovups zmm4 {k1}{z}, [r12 + rcx * 4]
    vmovups zmm5 {k1}{z}, [r13 + rcx * 4]
    vfmadd231ps zmm0, zmm4, zmm5
5:  // Horizontal reduction zmm0 -> xmm0
    vextractf64x4 ymm1, zmm0, 1
    vaddps ymm0, ymm0, ymm1
    vextractf128 xmm1, ymm0, 1
    vaddps xmm0, xmm0, xmm1
    vmovshdup xmm1, xmm0
    vaddps xmm0, xmm0, xmm1
    vmovhlps xmm1, xmm1, xmm0
    vaddss xmm0, xmm0, xmm1
    vzeroupper
    LEAVE_5
    ret

Ldot_avx2:
    vxorps ymm0, ymm0, ymm0
    xor ecx, ecx
    mov r8, r14
    and r8, -8
1:  cmp rcx, r8
    jae 2f
    vmovups ymm1, [r12 + rcx * 4]
    vmovups ymm2, [r13 + rcx * 4]
    vfmadd231ps ymm0, ymm1, ymm2
    add rcx, 8
    jmp 1b
2:  vextractf128 xmm1, ymm0, 1
    vaddps xmm0, xmm0, xmm1
    vmovshdup xmm1, xmm0
    vaddps xmm0, xmm0, xmm1
    vmovhlps xmm1, xmm1, xmm0
    vaddss xmm0, xmm0, xmm1
3:  cmp rcx, r14
    jae 4f
    vmovss xmm1, [r12 + rcx * 4]
    vmovss xmm2, [r13 + rcx * 4]
    vfmadd231ss xmm0, xmm1, xmm2
    inc rcx
    jmp 3b
4:  vzeroupper
    LEAVE_5
    ret

// rk_dot_bf16_avx512(a: Ptr<bf16>, b: Ptr<bf16>, n: int) -> f32 in xmm0
// Uses native vdpbf16ps when AVX512_BF16 is present.
NAMED rk_dot_bf16_avx512
    ENTER_5
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    call rt_x64_features
    test eax, X64_FEAT_AVX512_BF16
    jz Lbf16_scalar

    vxorps zmm0, zmm0, zmm0
    xor ecx, ecx
    mov r8, r14
    and r8, -32
1:  cmp rcx, r8
    jae 2f
    vmovups zmm1, [r12 + rcx * 2]
    vmovups zmm2, [r13 + rcx * 2]
    vdpbf16ps zmm0, zmm1, zmm2
    add rcx, 32
    jmp 1b
2:  vextractf64x4 ymm1, zmm0, 1
    vaddps ymm0, ymm0, ymm1
    vextractf128 xmm1, ymm0, 1
    vaddps xmm0, xmm0, xmm1
    vmovshdup xmm1, xmm0
    vaddps xmm0, xmm0, xmm1
    vmovhlps xmm1, xmm1, xmm0
    vaddss xmm0, xmm0, xmm1
    vzeroupper
    jmp 3f

Lbf16_scalar:
    vxorps xmm0, xmm0, xmm0
    xor ecx, ecx
3:  cmp rcx, r14
    jae 4f
    movzx eax, word ptr [r12 + rcx * 2]
    shl eax, 16
    vmovd xmm1, eax
    movzx eax, word ptr [r13 + rcx * 2]
    shl eax, 16
    vmovd xmm2, eax
    vfmadd231ss xmm0, xmm1, xmm2
    inc rcx
    jmp 3b
4:  LEAVE_5
    ret

// rk_gemv_f32_avx512(m, n, a, lda, x, y)
NAMED rk_gemv_f32_avx512
    ENTER_5 16
    mov [rsp + 0], rdi                  // m
    mov [rsp + 8], rsi                  // n
    mov r12, rdx                        // a
    mov r13, rcx                        // lda
    mov r14, r8                         // x
    mov r15, r9                         // y
    xor rbx, rbx
1:  cmp rbx, [rsp + 0]
    jae 2f
    mov rdi, r12
    mov rsi, r14
    mov rdx, [rsp + 8]
    call rk_dot_f32_avx512
    vmovss [r15 + rbx * 4], xmm0
    lea r12, [r12 + r13 * 4]
    inc rbx
    jmp 1b
2:  LEAVE_5 16
    ret

// rk_gemm_f32_avx512(m, n, k, a, lda, b, ldb, c, ldc, beta)
//   6x32 ZMM register-blocked microkernel (zmm16..zmm27 accumulators) with scalar tails and fallback.
NAMED rk_gemm_f32_avx512
    ENTER_5 32
    // Args: rdi=m, rsi=n, rdx=k, rcx=a, r8=lda, r9=b
    // Stack: [rbp+16]=ldb, [rbp+24]=c, [rbp+32]=ldc, [rbp+40]=beta
    mov [rsp + 0], rdi                  // m
    mov [rsp + 8], rsi                  // n
    mov [rsp + 16], rdx                 // k
    mov r12, rcx                        // a
    mov r13, r8                         // lda
    mov r14, r9                         // b
    call rt_x64_features
    test eax, X64_FEAT_AVX512F
    jz Lgemm_scalar

    mov r15, [rbp + 24]                 // c
    mov r10, [rbp + 16]                 // ldb
    mov r11, [rbp + 32]                 // ldc
    mov [rsp + 24], r11
    xor rbx, rbx                        // i = 0
Lgm_row6:
    lea rax, [rbx + 6]
    cmp rax, [rsp + 0]
    ja Lgm_row1
    xor rcx, rcx                        // j = 0
Lgm_col32:
    lea rax, [rcx + 32]
    cmp rax, [rsp + 8]
    ja Lgm_col_tail

    // The product contract starts each FMA chain with C when beta is set.
    cmp qword ptr [rbp + 40], 0
    je Lgm_zero
    mov r11, [rsp + 24]
    mov rax, rbx
    imul rax, r11
    add rax, rcx
    lea r9, [r15 + rax * 4]
    mov r8, r11
    shl r8, 2
    vmovups zmm16, [r9]
    vmovups zmm17, [r9 + 64]
    add r9, r8
    vmovups zmm18, [r9]
    vmovups zmm19, [r9 + 64]
    add r9, r8
    vmovups zmm20, [r9]
    vmovups zmm21, [r9 + 64]
    add r9, r8
    vmovups zmm22, [r9]
    vmovups zmm23, [r9 + 64]
    add r9, r8
    vmovups zmm24, [r9]
    vmovups zmm25, [r9 + 64]
    add r9, r8
    vmovups zmm26, [r9]
    vmovups zmm27, [r9 + 64]
    jmp Lgm_init_done
Lgm_zero:
    // Zero 6x2 ZMM accumulators (zmm16..zmm27)
    vxorps zmm16, zmm16, zmm16
    vxorps zmm17, zmm17, zmm17
    vxorps zmm18, zmm18, zmm18
    vxorps zmm19, zmm19, zmm19
    vxorps zmm20, zmm20, zmm20
    vxorps zmm21, zmm21, zmm21
    vxorps zmm22, zmm22, zmm22
    vxorps zmm23, zmm23, zmm23
    vxorps zmm24, zmm24, zmm24
    vxorps zmm25, zmm25, zmm25
    vxorps zmm26, zmm26, zmm26
    vxorps zmm27, zmm27, zmm27

Lgm_init_done:
    // Compute a_row0 = a + i*lda*4, b_col = b + j*4
    mov rax, rbx
    imul rax, r13
    lea rdi, [r12 + rax * 4]            // a0
    mov rax, r10
    lea rsi, [r14 + rcx * 4]            // b_p
    xor rdx, rdx                        // p = 0
    mov r8, r13
    shl r8, 2                           // lda bytes
    shl rax, 2                          // ldb bytes
Lgm_k:
    cmp rdx, [rsp + 16]
    jae Lgm_store
    vmovups zmm0, [rsi]                 // B[p, j..j+15]
    vmovups zmm1, [rsi + 64]            // B[p, j+16..j+31]
    mov r9, rdi
    vbroadcastss zmm2, [r9 + rdx * 4]
    vfmadd231ps zmm16, zmm2, zmm0
    vfmadd231ps zmm17, zmm2, zmm1
    add r9, r8
    vbroadcastss zmm2, [r9 + rdx * 4]
    vfmadd231ps zmm18, zmm2, zmm0
    vfmadd231ps zmm19, zmm2, zmm1
    add r9, r8
    vbroadcastss zmm2, [r9 + rdx * 4]
    vfmadd231ps zmm20, zmm2, zmm0
    vfmadd231ps zmm21, zmm2, zmm1
    add r9, r8
    vbroadcastss zmm2, [r9 + rdx * 4]
    vfmadd231ps zmm22, zmm2, zmm0
    vfmadd231ps zmm23, zmm2, zmm1
    add r9, r8
    vbroadcastss zmm2, [r9 + rdx * 4]
    vfmadd231ps zmm24, zmm2, zmm0
    vfmadd231ps zmm25, zmm2, zmm1
    add r9, r8
    vbroadcastss zmm2, [r9 + rdx * 4]
    vfmadd231ps zmm26, zmm2, zmm0
    vfmadd231ps zmm27, zmm2, zmm1
    add rsi, rax
    inc rdx
    jmp Lgm_k

Lgm_store:
    mov r11, [rsp + 24]
    mov rax, rbx
    imul rax, r11
    add rax, rcx
    lea r9, [r15 + rax * 4]
    mov r8, r11
    shl r8, 2
    vmovups [r9], zmm16
    vmovups [r9 + 64], zmm17
    add r9, r8
    vmovups [r9], zmm18
    vmovups [r9 + 64], zmm19
    add r9, r8
    vmovups [r9], zmm20
    vmovups [r9 + 64], zmm21
    add r9, r8
    vmovups [r9], zmm22
    vmovups [r9 + 64], zmm23
    add r9, r8
    vmovups [r9], zmm24
    vmovups [r9 + 64], zmm25
    add r9, r8
    vmovups [r9], zmm26
    vmovups [r9 + 64], zmm27

    add rcx, 32
    jmp Lgm_col32

Lgm_col_tail:
    // Scalar tail for columns [rcx..n) on rows [rbx..rbx+6)
    xor rdx, rdx
Lgt_r:
    cmp rdx, 6
    jae Lgt_next6
    lea rdi, [rbx + rdx]
    imul rdi, r13
    mov r8, rcx
Lgt_c:
    cmp r8, [rsp + 8]
    jae Lgt_r_end
    vxorps xmm0, xmm0, xmm0
    cmp qword ptr [rbp + 40], 0
    je 6f
    lea rax, [rbx + rdx]
    imul rax, [rsp + 24]
    add rax, r8
    vmovss xmm0, [r15 + rax * 4]
6:  xor rsi, rsi
7:  cmp rsi, [rsp + 16]
    jae 8f
    lea rax, [rdi + rsi]
    vmovss xmm1, [r12 + rax * 4]
    mov rax, rsi
    imul rax, r10
    add rax, r8
    vmovss xmm2, [r14 + rax * 4]
    vfmadd231ss xmm0, xmm1, xmm2
    inc rsi
    jmp 7b
8:  lea rax, [rbx + rdx]
    imul rax, [rsp + 24]
    add rax, r8
    vmovss [r15 + rax * 4], xmm0
    inc r8
    jmp Lgt_c
Lgt_r_end:
    inc rdx
    jmp Lgt_r
Lgt_next6:
    add rbx, 6
    jmp Lgm_row6

Lgm_row1:
    vzeroupper
    jmp Lsc_i
Lgemm_scalar:
    mov r10, [rbp + 16]                 // ldb
    mov r15, [rbp + 24]                 // c
    mov r11, [rbp + 32]                 // ldc
    xor rbx, rbx
Lsc_i:
    cmp rbx, [rsp + 0]
    jae Lsc_done
    xor rcx, rcx
Lsc_j:
    cmp rcx, [rsp + 8]
    jae Lsc_i_end
    vxorps xmm0, xmm0, xmm0
    cmp qword ptr [rbp + 40], 0
    je 1f
    mov rax, rbx
    imul rax, r11
    add rax, rcx
    vmovss xmm0, [r15 + rax * 4]
1:  xor rdx, rdx
2:  cmp rdx, [rsp + 16]
    jae 3f
    mov rax, rbx
    imul rax, r13
    add rax, rdx
    vmovss xmm1, [r12 + rax * 4]
    mov rax, rdx
    imul rax, r10
    add rax, rcx
    vmovss xmm2, [r14 + rax * 4]
    vfmadd231ss xmm0, xmm1, xmm2
    inc rdx
    jmp 2b
3:  mov rax, rbx
    imul rax, r11
    add rax, rcx
    vmovss [r15 + rax * 4], xmm0
    inc rcx
    jmp Lsc_j
Lsc_i_end:
    inc rbx
    jmp Lsc_i
Lsc_done:
    LEAVE_5 32
    ret

// rk_gemv_f64_avx512(rdi=m, rsi=n, rdx=a, rcx=lda, r8=x, r9=y)
NAMED rk_gemv_f64_avx512
    ENTER_5 16
    mov [rsp + 0], rdi                  // m
    mov [rsp + 8], rsi                  // n
    mov r12, rdx                        // a
    mov r13, rcx                        // lda
    mov r14, r8                         // x
    mov r15, r9                         // y
    call rt_x64_features
    mov r10, rax
    xor rbx, rbx                        // row
Lgv64_row:
    cmp rbx, [rsp + 0]
    jae Lgv64_done
    mov rax, rbx
    imul rax, r13
    lea rdi, [r12 + rax * 8]            // row ptr
    xor rcx, rcx                        // col
    vxorpd ymm4, ymm4, ymm4
    test r10d, X64_FEAT_AVX512F
    jz Lgv64_tail
    vxorpd zmm0, zmm0, zmm0
Lgv64_z8:
    lea rax, [rcx + 8]
    cmp rax, [rsp + 8]
    ja Lgv64_z_end
    vmovupd zmm1, [rdi + rcx * 8]
    vmovupd zmm2, [r14 + rcx * 8]
    vfmadd231pd zmm0, zmm1, zmm2
    add rcx, 8
    jmp Lgv64_z8
Lgv64_z_end:
    vextractf64x4 ymm1, zmm0, 1
    vaddpd ymm4, ymm0, ymm1
Lgv64_tail:
    vextractf128 xmm1, ymm4, 1
    vaddpd xmm4, xmm4, xmm1
    vunpckhpd xmm1, xmm4, xmm4
    vaddsd xmm4, xmm4, xmm1
Lgv64_sc:
    cmp rcx, [rsp + 8]
    jae Lgv64_store
    vmovsd xmm1, [rdi + rcx * 8]
    vmovsd xmm2, [r14 + rcx * 8]
    vfmadd231sd xmm4, xmm1, xmm2
    inc rcx
    jmp Lgv64_sc
Lgv64_store:
    vmovsd [r15 + rbx * 8], xmm4
    inc rbx
    jmp Lgv64_row
Lgv64_done:
    vzeroupper
    LEAVE_5 16
    ret

// rk_gemm_f64_avx512(m, n, k, a, lda, b, ldb, c, ldc, beta)
NAMED rk_gemm_f64_avx512
    ENTER_5 32
    // Args: rdi=m, rsi=n, rdx=k, rcx=a, r8=lda, r9=b
    // Stack: [rbp+16]=ldb, [rbp+24]=c, [rbp+32]=ldc, [rbp+40]=beta
    mov [rsp + 0], rdi                  // m
    mov [rsp + 8], rsi                  // n
    mov [rsp + 16], rdx                 // k
    mov r12, rcx                        // a
    mov r13, r8                         // lda
    mov r14, r9                         // b
    call rt_x64_features
    mov r15, [rbp + 24]                 // c
    mov r10, [rbp + 16]                 // ldb
    mov r11, [rbp + 32]                 // ldc
    test eax, X64_FEAT_AVX512F
    jz Lgm64_scalar

    xor rbx, rbx                        // i = 0
Lgm64_i:
    cmp rbx, [rsp + 0]
    jae Lgm64_done
    xor rcx, rcx                        // j = 0
Lgm64_j8:
    lea rax, [rcx + 8]
    cmp rax, [rsp + 8]
    ja Lgm64_j_tail
    mov rax, rbx
    imul rax, r11
    add rax, rcx
    lea r9, [r15 + rax * 8]
    vxorpd zmm0, zmm0, zmm0
    cmp qword ptr [rbp + 40], 0
    je 1f
    vmovupd zmm0, [r9]
1:  mov rax, rbx
    imul rax, r13
    lea rdi, [r12 + rax * 8]            // a[i, 0]
    lea rsi, [r14 + rcx * 8]            // b[0, j]
    mov r8, r10
    shl r8, 3                           // ldb bytes
    xor rdx, rdx                        // p = 0
Lgm64_k:
    cmp rdx, [rsp + 16]
    jae Lgm64_st8
    vbroadcastsd zmm1, [rdi + rdx * 8]
    vmovupd zmm2, [rsi]
    vfmadd231pd zmm0, zmm1, zmm2
    add rsi, r8
    inc rdx
    jmp Lgm64_k
Lgm64_st8:
    vmovupd [r9], zmm0
    add rcx, 8
    jmp Lgm64_j8
Lgm64_j_tail:
    cmp rcx, [rsp + 8]
    jae Lgm64_i_next
    vxorpd xmm0, xmm0, xmm0
    cmp qword ptr [rbp + 40], 0
    je 2f
    mov rax, rbx
    imul rax, r11
    add rax, rcx
    vmovsd xmm0, [r15 + rax * 8]
2:  xor rdx, rdx
3:  cmp rdx, [rsp + 16]
    jae 4f
    mov rax, rbx
    imul rax, r13
    add rax, rdx
    vmovsd xmm1, [r12 + rax * 8]
    mov rax, rdx
    imul rax, r10
    add rax, rcx
    vmovsd xmm2, [r14 + rax * 8]
    vfmadd231sd xmm0, xmm1, xmm2
    inc rdx
    jmp 3b
4:  mov rax, rbx
    imul rax, r11
    add rax, rcx
    vmovsd [r15 + rax * 8], xmm0
    inc rcx
    jmp Lgm64_j_tail
Lgm64_i_next:
    inc rbx
    jmp Lgm64_i

Lgm64_scalar:
    xor rbx, rbx
Lsc64_i:
    cmp rbx, [rsp + 0]
    jae Lgm64_done
    xor rcx, rcx
Lsc64_j:
    cmp rcx, [rsp + 8]
    jae Lsc64_i_next
    vxorpd xmm0, xmm0, xmm0
    cmp qword ptr [rbp + 40], 0
    je 5f
    mov rax, rbx
    imul rax, r11
    add rax, rcx
    vmovsd xmm0, [r15 + rax * 8]
5:  xor rdx, rdx
6:  cmp rdx, [rsp + 16]
    jae 7f
    mov rax, rbx
    imul rax, r13
    add rax, rdx
    vmovsd xmm1, [r12 + rax * 8]
    mov rax, rdx
    imul rax, r10
    add rax, rcx
    vmovsd xmm2, [r14 + rax * 8]
    vfmadd231sd xmm0, xmm1, xmm2
    inc rdx
    jmp 6b
7:  mov rax, rbx
    imul rax, r11
    add rax, rcx
    vmovsd [r15 + rax * 8], xmm0
    inc rcx
    jmp Lsc64_j
Lsc64_i_next:
    inc rbx
    jmp Lsc64_i
Lgm64_done:
    vzeroupper
    LEAVE_5 32
    ret

// rk_gemm_f32_t_avx512(m, n, k, a, lda, b, ldb, c, ldc, beta, turned)
//   turned bit 0 = transA, bit 1 = transB
NAMED rk_gemm_f32_t_avx512
    ENTER_5 32
    // Args: rdi=m, rsi=n, rdx=k, rcx=a, r8=lda, r9=b
    // Stack: [rbp+16]=ldb, [rbp+24]=c, [rbp+32]=ldc, [rbp+40]=beta, [rbp+48]=turned
    mov rax, [rbp + 48]
    test rax, rax
    jnz Lgmt_general
    mov rax, [rbp + 40]
    mov [rsp + 24], rax
    mov rax, [rbp + 32]
    mov [rsp + 16], rax
    mov rax, [rbp + 24]
    mov [rsp + 8], rax
    mov rax, [rbp + 16]
    mov [rsp + 0], rax
    call rk_gemm_f32_avx512
    LEAVE_5 32
    ret

Lgmt_general:
    mov [rsp + 0], rdi                  // m
    mov [rsp + 8], rsi                  // n
    mov [rsp + 16], rdx                 // k
    mov [rsp + 24], rax                 // turned
    mov r12, rcx                        // a
    mov r13, r8                         // lda
    mov r14, r9                         // b
    mov r15, [rbp + 24]                 // c
    mov r10, [rbp + 16]                 // ldb
    mov r11, [rbp + 32]                 // ldc
    xor rbx, rbx                        // i = 0
Lgmt_i:
    cmp rbx, [rsp + 0]
    jae Lgmt_done
    xor rcx, rcx                        // j = 0
Lgmt_j:
    cmp rcx, [rsp + 8]
    jae Lgmt_i_next
    vxorps xmm0, xmm0, xmm0
    cmp qword ptr [rbp + 40], 0
    je 1f
    mov rax, rbx
    imul rax, r11
    add rax, rcx
    vmovss xmm0, [r15 + rax * 4]
1:  xor rdx, rdx                        // p = 0
Lgmt_k:
    cmp rdx, [rsp + 16]
    jae Lgmt_store
    test qword ptr [rsp + 24], 1
    jz 2f
    mov rax, rdx
    imul rax, r13
    add rax, rbx
    jmp 3f
2:  mov rax, rbx
    imul rax, r13
    add rax, rdx
3:  vmovss xmm1, [r12 + rax * 4]
    test qword ptr [rsp + 24], 2
    jz 4f
    mov rax, rcx
    imul rax, r10
    add rax, rdx
    jmp 5f
4:  mov rax, rdx
    imul rax, r10
    add rax, rcx
5:  vmovss xmm2, [r14 + rax * 4]
    vfmadd231ss xmm0, xmm1, xmm2
    inc rdx
    jmp Lgmt_k
Lgmt_store:
    mov rax, rbx
    imul rax, r11
    add rax, rcx
    vmovss [r15 + rax * 4], xmm0
    inc rcx
    jmp Lgmt_j
Lgmt_i_next:
    inc rbx
    jmp Lgmt_i
Lgmt_done:
    LEAVE_5 32
    ret
