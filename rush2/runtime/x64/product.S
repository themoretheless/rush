// The product of matrices as the compiler calls it for let c[i, j] = sum[k](a[i, k] * b[k, j]), row major.
//
//   rt_product_f32(record)        m, n, k, a, lda, b, ldb, c, ldc, work, beta: eleven words. A is m x k, B is k x n
//   rt_product_f64(record)        C = A * B, with beta = 1 C + A * B. C lies apart from the others
//   rt_product_f32_work(record)   bytes of work memory, from m, n, k; 0 = none
//   rt_product_f64_work(record)
//
// Element c[i][j] is one chain: it starts with +0, or with what C holds when beta = 1, and adds a[i][0] * b[0][j],
// a[i][1] * b[1][j], ... in this order, each with one rounding. So the bits do not depend on the blocks below and are
// those of arm64/kernels_gemm.S.
//
// Two registers of 32 bytes hold a strip of C. The kernel does six rows of a strip, twelve chains, which keeps both units
// for multiplication busy. B is copied into strips that lie in one piece; the rows of A are read where they are.
//
//   for up to WIDE columns, for DEEP steps of k: copy this part of B          third level cache
//       for ROWS rows of A                                                    second level
//           for every strip of B                                              first level
//               for six rows: the kernel
#include "rt.inc"

#define REC_M 0
#define REC_N 8
#define REC_K 16
#define REC_A 24
#define REC_LDA 32
#define REC_B 40
#define REC_LDB 48
#define REC_C 56
#define REC_LDC 64
#define REC_WORK 72
#define REC_BETA 80

#define STRIP 64                        // bytes
#define DEEP 256
#define ROWS 96                         // a multiple of 6
#define WIDE_BYTES 16384                // of a row of B, a multiple of STRIP
#define SMALL 64                        // rows * steps * strips up to which copying does not pay

// Variables of the routine, from rsp
#define AT_COL 0                        // first column of the part of B
#define AT_COLS 8                       // columns in it
#define AT_STEP 16
#define AT_STEPS 24
#define AT_ROW 32
#define AT_ROWS 40
#define AT_WORK 48
#define AT_LEFT 56                      // columns that are left of the part
#define VARS 64

.section .rodata.product_lanes, "a", @progbits
.p2align 6
.Llanes:                                // read from 64 - bytes of the strip that exist
.fill 16, 4, -1
.fill 16, 4, 0

// Calls \op for each of the rows: registers, address in A, address in C
.macro EACH_ROW op, t, rows
    \op \t, ymm4, ymm5, "rsi", "rdi"
    .if \rows > 1
    \op \t, ymm6, ymm7, "rsi + r8", "rdi + r9"
    .endif
    .if \rows > 2
    \op \t, ymm8, ymm9, "rsi + 2 * r8", "rdi + 2 * r9"
    .endif
    .if \rows > 3
    \op \t, ymm10, ymm11, "r11", "r12"
    .endif
    .if \rows > 4
    \op \t, ymm12, ymm13, "r11 + r8", "r12 + r9"
    .endif
    .if \rows > 5
    \op \t, ymm14, ymm15, "r11 + 2 * r8", "r12 + 2 * r9"
    .endif
.endm

.macro ROW_ZERO t, lo, hi, a, c
    vxorps \lo, \lo, \lo
    vxorps \hi, \hi, \hi
.endm
.macro ROW_LOAD t, lo, hi, a, c
    vmovup\t \lo, [\c]
    vmovup\t \hi, [\c + 32]
.endm
.macro ROW_LOAD_PART t, lo, hi, a, c
    vmaskmovp\t \lo, ymm0, [\c]
    vmaskmovp\t \hi, ymm1, [\c + 32]
.endm
.macro ROW_STEP t, lo, hi, a, c
    vbroadcasts\t ymm2, [\a]
    vfmadd231p\t \lo, ymm0, ymm2
    vfmadd231p\t \hi, ymm1, ymm2
.endm
.macro ROW_STORE t, lo, hi, a, c
    vmovup\t [\c], \lo
    vmovup\t [\c + 32], \hi
.endm
.macro ROW_STORE_PART t, lo, hi, a, c
    vmaskmovp\t [\c], ymm0, \lo
    vmaskmovp\t [\c + 32], ymm1, \hi
.endm

// rax = steps, rsi = A, r8 = bytes between its rows, rdx = strip of B, rdi = C, r9 = bytes between its rows,
// r10 = 1: C is added to, + 2: only the lanes at rbx exist. Changes rax rdx rsi r11 r12 and the vectors
.macro KERNEL t, bytes, rows
LOCAL .Lkernel_\t\()_\rows
    .if \rows > 3
    lea r11, [r8 + 2 * r8]
    add r11, rsi
    lea r12, [r9 + 2 * r9]
    add r12, rdi
    .endif
    test r10d, 1
    jnz 1f
    EACH_ROW ROW_ZERO, \t, \rows
    jmp 3f
1:  test r10d, 2
    jnz 2f
    EACH_ROW ROW_LOAD, \t, \rows
    jmp 3f
2:  vmovups ymm0, [rbx]
    vmovups ymm1, [rbx + 32]
    EACH_ROW ROW_LOAD_PART, \t, \rows
    .p2align 5
3:  vmovup\t ymm0, [rdx]
    vmovup\t ymm1, [rdx + 32]
    EACH_ROW ROW_STEP, \t, \rows
    add rsi, \bytes
    .if \rows > 3
    add r11, \bytes
    .endif
    add rdx, STRIP
    dec rax
    jnz 3b
    test r10d, 2
    jnz 4f
    EACH_ROW ROW_STORE, \t, \rows
    ret
4:  vmovups ymm0, [rbx]
    vmovups ymm1, [rbx + 32]
    EACH_ROW ROW_STORE_PART, \t, \rows
    ret
.endm

// rdi = record: carry or zero when the product is done without work memory. Changes rax rdx
.macro IS_SMALL shift
    mov rax, [rdi + REC_N]
    add rax, (STRIP >> \shift) - 1
    shr rax, 6 - \shift
    imul rax, [rdi + REC_K]
    mov rdx, [rdi + REC_M]
    imul rax, rdx
    cmp rdx, 2                          // copying B is as much work as the product
    jbe 77f
    cmp rax, SMALL
77:
.endm

.macro PRODUCT name, t, bytes, shift
FUNC rt_product_\name\()_work
    xor eax, eax
    cmp qword ptr [rdi + REC_M], 1
    jl 9f
    cmp qword ptr [rdi + REC_N], 1
    jl 9f
    cmp qword ptr [rdi + REC_K], 1
    jl 9f
    IS_SMALL \shift
    mov eax, 0
    jbe 9f
    mov rax, [rdi + REC_N]
    shl rax, \shift
    add rax, STRIP - 1
    and rax, -STRIP
    mov edx, WIDE_BYTES
    cmp rax, rdx
    cmova rax, rdx
    mov rdx, [rdi + REC_K]
    mov ecx, DEEP
    cmp rdx, rcx
    cmova rdx, rcx
    imul rax, rdx
    add rax, STRIP                      // to begin at a multiple
9:  ret

FUNC rt_product_\name
    cmp qword ptr [rdi + REC_M], 1
    jl 9f
    cmp qword ptr [rdi + REC_N], 1
    jl 9f
    ENTER_5 VARS
    mov r13, rdi
    mov r8, [r13 + REC_LDA]
    shl r8, \shift
    mov r9, [r13 + REC_LDC]
    shl r9, \shift
    cmp qword ptr [r13 + REC_K], 1
    jl .Lempty_\name
    // Dispatch to AVX-512F kernel when CPU supports it and m * n * k >= 256
    mov rax, [r13 + REC_M]
    imul rax, [r13 + REC_N]
    imul rax, [r13 + REC_K]
    cmp rax, 256
    jb .Lno512_\name
    call rt_x64_features
    test eax, 4                         // X64_FEAT_AVX512F
    jz .Lno512_\name
    mov rdi, [r13 + REC_M]
    mov rsi, [r13 + REC_N]
    mov rdx, [r13 + REC_K]
    mov rcx, [r13 + REC_A]
    mov r8,  [r13 + REC_LDA]
    mov r9,  [r13 + REC_B]
    mov rax, [r13 + REC_LDB]
    mov [rsp + 0], rax
    mov rax, [r13 + REC_C]
    mov [rsp + 8], rax
    mov rax, [r13 + REC_LDC]
    mov [rsp + 16], rax
    mov rax, [r13 + REC_BETA]
    mov [rsp + 24], rax
    call rk_gemm_\name\()_avx512
    jmp .Lend_\name
.Lno512_\name:
    mov r8, [r13 + REC_LDA]
    shl r8, \shift
    mov r9, [r13 + REC_LDC]
    shl r9, \shift
    IS_SMALL \shift
    jbe .Lsmall_\name

    mov rax, [r13 + REC_WORK]
    add rax, STRIP - 1
    and rax, -STRIP
    mov [rsp + AT_WORK], rax
    mov qword ptr [rsp + AT_COL], 0
.Lcols_\name:
    mov rax, [r13 + REC_N]
    sub rax, [rsp + AT_COL]
    mov ecx, WIDE_BYTES >> \shift
    cmp rax, rcx
    cmova rax, rcx
    mov [rsp + AT_COLS], rax
    mov qword ptr [rsp + AT_STEP], 0
.Lsteps_\name:
    mov rax, [r13 + REC_K]
    sub rax, [rsp + AT_STEP]
    mov ecx, DEEP
    cmp rax, rcx
    cmova rax, rcx
    mov [rsp + AT_STEPS], rax

    // This part of B, strip after strip; lanes that do not exist are 0
    mov rcx, [r13 + REC_LDB]
    mov rsi, [rsp + AT_STEP]
    imul rsi, rcx
    add rsi, [rsp + AT_COL]
    shl rsi, \shift
    add rsi, [r13 + REC_B]
    shl rcx, \shift
    mov rdi, [rsp + AT_WORK]
    mov r10, [rsp + AT_COLS]
    shl r10, \shift                     // bytes that are left of a row
1:  mov rax, [rsp + AT_STEPS]
    mov rdx, rsi
    cmp r10, STRIP
    jb 3f
    .p2align 4
2:  vmovups ymm0, [rdx]
    vmovups ymm1, [rdx + 32]
    vmovaps [rdi], ymm0
    vmovaps [rdi + 32], ymm1
    add rdx, rcx
    add rdi, STRIP
    dec rax
    jnz 2b
    add rsi, STRIP
    sub r10, STRIP
    jnz 1b
    jmp 5f
3:  lea rbx, [rip + .Llanes + STRIP]
    sub rbx, r10
    vmovups ymm2, [rbx]
    vmovups ymm3, [rbx + 32]
4:  vmaskmovps ymm0, ymm2, [rdx]
    vmaskmovps ymm1, ymm3, [rdx + 32]
    vmovaps [rdi], ymm0
    vmovaps [rdi + 32], ymm1
    add rdx, rcx
    add rdi, STRIP
    dec rax
    jnz 4b
5:
    mov qword ptr [rsp + AT_ROW], 0
.Lrows_\name:
    mov rax, [r13 + REC_M]
    sub rax, [rsp + AT_ROW]
    mov ecx, ROWS
    cmp rax, rcx
    cmova rax, rcx
    mov [rsp + AT_ROWS], rax
    mov r15, [rsp + AT_WORK]
    mov rax, [rsp + AT_COLS]
    shl rax, \shift
    mov [rsp + AT_LEFT], rax
.Lstrip_\name:
    xor r10d, r10d
    mov rax, [r13 + REC_BETA]
    or rax, [rsp + AT_STEP]
    setnz r10b
    mov rax, [rsp + AT_LEFT]
    cmp rax, STRIP
    jae 1f
    or r10d, 2
    lea rbx, [rip + .Llanes + STRIP]
    sub rbx, rax
1:  mov r14, [rsp + AT_ROW]
    mov rdi, r14
    imul r14, r8
    mov rax, [rsp + AT_STEP]
    shl rax, \shift
    add r14, rax
    add r14, [r13 + REC_A]
    imul rdi, r9
    mov rax, [rsp + AT_COL]
    add rax, [rsp + AT_COLS]
    shl rax, \shift
    sub rax, [rsp + AT_LEFT]
    add rdi, rax
    add rdi, [r13 + REC_C]
    mov rcx, [rsp + AT_ROWS]
2:  mov rax, [rsp + AT_STEPS]
    mov rsi, r14
    mov rdx, r15
    cmp rcx, 6
    jb 3f
    call .Lkernel_\t\()_6
    lea rax, [r8 + 2 * r8]
    lea r14, [r14 + 2 * rax]
    lea rax, [r9 + 2 * r9]
    lea rdi, [rdi + 2 * rax]
    sub rcx, 6
    jnz 2b
    jmp 8f
3:  cmp ecx, 3
    jb 5f
    je 4f
    cmp ecx, 5
    je 6f
    call .Lkernel_\t\()_4
    jmp 8f
6:  call .Lkernel_\t\()_5
    jmp 8f
4:  call .Lkernel_\t\()_3
    jmp 8f
5:  cmp ecx, 2
    je 7f
    call .Lkernel_\t\()_1
    jmp 8f
7:  call .Lkernel_\t\()_2
8:  mov rax, [rsp + AT_STEPS]
    shl rax, 6
    add r15, rax
    sub qword ptr [rsp + AT_LEFT], STRIP
    jg .Lstrip_\name

    mov rax, [rsp + AT_ROW]
    add rax, [rsp + AT_ROWS]
    mov [rsp + AT_ROW], rax
    cmp rax, [r13 + REC_M]
    jl .Lrows_\name
    mov rax, [rsp + AT_STEP]
    add rax, [rsp + AT_STEPS]
    mov [rsp + AT_STEP], rax
    cmp rax, [r13 + REC_K]
    jl .Lsteps_\name
    mov rax, [rsp + AT_COL]
    add rax, [rsp + AT_COLS]
    mov [rsp + AT_COL], rax
    cmp rax, [r13 + REC_N]
    jl .Lcols_\name
.Lend_\name:
    vzeroupper
    LEAVE_5 VARS
9:  ret

    // One row of one strip after the other, B read where it is
.Lsmall_\name:
    mov r14, [r13 + REC_A]
    mov r15, [r13 + REC_C]
    mov r11, [r13 + REC_LDB]
    shl r11, \shift
    mov r12, [r13 + REC_M]
1:  mov rdi, r15
    mov rcx, [r13 + REC_B]
    mov r10, [r13 + REC_N]
    shl r10, \shift
2:  lea rbx, [rip + .Llanes]
    cmp r10, STRIP
    jae 3f
    add rbx, STRIP
    sub rbx, r10
3:  vmovups ymm0, [rbx]
    vmovups ymm1, [rbx + 32]
    vxorps ymm4, ymm4, ymm4
    vxorps ymm5, ymm5, ymm5
    cmp qword ptr [r13 + REC_BETA], 0
    je 4f
    vmaskmovps ymm4, ymm0, [rdi]
    vmaskmovps ymm5, ymm1, [rdi + 32]
4:  mov rax, [r13 + REC_K]
    mov rsi, r14
    mov rdx, rcx
    .p2align 4
5:  vbroadcasts\t ymm2, [rsi]
    vmaskmovps ymm6, ymm0, [rdx]
    vmaskmovps ymm7, ymm1, [rdx + 32]
    vfmadd231p\t ymm4, ymm6, ymm2
    vfmadd231p\t ymm5, ymm7, ymm2
    add rsi, \bytes
    add rdx, r11
    dec rax
    jnz 5b
    cmp r10, STRIP
    jb 6f
    vmovups [rdi], ymm4
    vmovups [rdi + 32], ymm5
    add rdi, STRIP
    add rcx, STRIP
    sub r10, STRIP
    jnz 2b
    jmp 7f
6:  vmaskmovps [rdi], ymm0, ymm4
    vmaskmovps [rdi + 32], ymm1, ymm5
7:  add r14, r8
    add r15, r9
    dec r12
    jnz 1b
    jmp .Lend_\name

    // Nothing to add
.Lempty_\name:
    cmp qword ptr [r13 + REC_BETA], 0
    jne .Lend_\name
    mov rsi, [r13 + REC_C]
    mov r12, [r13 + REC_M]
    xor eax, eax
1:  mov rdi, rsi
    mov rcx, [r13 + REC_N]
    shl rcx, \shift
    rep stosb
    add rsi, r9
    dec r12
    jnz 1b
    jmp .Lend_\name

    .irp rows, 1, 2, 3, 4, 5, 6
    KERNEL \t, \bytes, \rows
    .endr
.endm

PRODUCT f32, s, 4, 2
PRODUCT f64, d, 8, 3

// rt_product_f32_t_work(record) -> 0 (no scratch buffer needed)
FUNC rt_product_f32_t_work
    xor eax, eax
    ret

// rt_product_f32_t(record): [0]=m, [8]=n, [16]=k, [24]=a, [32]=lda, [40]=b, [48]=ldb, [56]=c, [64]=ldc, [80]=beta, [88]=turned
FUNC rt_product_f32_t
    ENTER_5 48
    mov rbx, rdi
    mov rdi, [rbx + REC_M]
    mov rsi, [rbx + REC_N]
    mov rdx, [rbx + REC_K]
    mov rcx, [rbx + REC_A]
    mov r8,  [rbx + REC_LDA]
    mov r9,  [rbx + REC_B]
    mov rax, [rbx + REC_LDB]
    mov [rsp + 0], rax
    mov rax, [rbx + REC_C]
    mov [rsp + 8], rax
    mov rax, [rbx + REC_LDC]
    mov [rsp + 16], rax
    mov rax, [rbx + REC_BETA]
    mov [rsp + 24], rax
    mov rax, [rbx + 88]
    mov [rsp + 32], rax
    call rk_gemm_f32_t_avx512
    LEAVE_5 48
    ret

// rt_product_gemv_f32 / f64(record): [0]=m, [8]=k, [16]=a, [24]=lda, [32]=x, [40]=y
.macro PRODUCT_GEMV t
FUNC rt_product_gemv_\t
    ENTER_5
    mov rbx, rdi
    mov rdi, [rbx + 0]
    mov rsi, [rbx + 8]
    mov rdx, [rbx + 16]
    mov rcx, [rbx + 24]
    mov r8,  [rbx + 32]
    mov r9,  [rbx + 40]
    call rk_gemv_\t\()_avx512
    LEAVE_5
    ret
.endm
PRODUCT_GEMV f32
PRODUCT_GEMV f64

// rt_axpy_f32(x=rdi, y=rsi, n=rdx, a_bits=rcx)
FUNC rt_axpy_f32
    movd xmm1, ecx
    test rdx, rdx
    jle 9f
1:  movss xmm0, [rdi]
    mulss xmm0, xmm1
    addss xmm0, [rsi]
    movss [rsi], xmm0
    add rdi, 4
    add rsi, 4
    dec rdx
    jnz 1b
9:  ret

// rt_axpy_f64(x=rdi, y=rsi, n=rdx, a_bits=rcx)
FUNC rt_axpy_f64
    movq xmm1, rcx
    test rdx, rdx
    jle 9f
1:  movsd xmm0, [rdi]
    mulsd xmm0, xmm1
    addsd xmm0, [rsi]
    movsd [rsi], xmm0
    add rdi, 8
    add rsi, 8
    dec rdx
    jnz 1b
9:  ret

// rt_scale_f32(x=rdi, out=rsi, n=rdx, a_bits=rcx)
FUNC rt_scale_f32
    movd xmm1, ecx
    test rdx, rdx
    jle 9f
1:  movss xmm0, [rdi]
    mulss xmm0, xmm1
    movss [rsi], xmm0
    add rdi, 4
    add rsi, 4
    dec rdx
    jnz 1b
9:  ret

// rt_scale_f64(x=rdi, out=rsi, n=rdx, a_bits=rcx)
FUNC rt_scale_f64
    movq xmm1, rcx
    test rdx, rdx
    jle 9f
1:  movsd xmm0, [rdi]
    mulsd xmm0, xmm1
    movsd [rsi], xmm0
    add rdi, 8
    add rsi, 8
    dec rdx
    jnz 1b
9:  ret

// rt_dot_add_f32_lanes(x=rdi, y=rsi, n=rdx, lanes=rcx)
FUNC rt_dot_add_f32_lanes
    xor r8d, r8d
    cmp r8, rdx
    jge 9f
1:  mov r9, r8
    and r9d, 31
    movss xmm0, [rdi + r8 * 4]
    mulss xmm0, [rsi + r8 * 4]
    addss xmm0, [rcx + r9 * 4]
    movss [rcx + r9 * 4], xmm0
    inc r8
    cmp r8, rdx
    jl 1b
9:  ret

// rt_dot_add_f64_lanes(x=rdi, y=rsi, n=rdx, lanes=rcx)
FUNC rt_dot_add_f64_lanes
    xor r8d, r8d
    cmp r8, rdx
    jge 9f
1:  mov r9, r8
    and r9d, 31
    movsd xmm0, [rdi + r8 * 8]
    mulsd xmm0, [rsi + r8 * 8]
    addsd xmm0, [rcx + r9 * 8]
    movsd [rcx + r9 * 8], xmm0
    inc r8
    cmp r8, rdx
    jl 1b
9:  ret

// rt_exp_sub_lanes_f32(x=rdi, out=rsi, n=rdx, top_bits=rcx, lanes=r8)
// Self-contained SSE2 degree-6 minimax exp(x - top) with zero libm dependency.
FUNC rt_exp_sub_lanes_f32
    test rdx, rdx
    jle 9f
    movd xmm7, ecx
    mov eax, 0x3fb8aa3b                 // 1/ln2
    movd xmm8, eax
    mov eax, 0x3f317217                 // ln2_hi
    movd xmm9, eax
    mov eax, 0x3377d1cf                 // ln2_lo
    movd xmm10, eax
    mov eax, 0x4b40007f                 // shift = 1.5*2^23 + 127
    movd xmm11, eax
    mov eax, 0xc2b00f34                 // -88.02969f
    movd xmm12, eax
    mov eax, 0x42b17218                 // +88.72284f
    movd xmm13, eax
    mov eax, 0x3f800000                 // 1.0f
    movd xmm14, eax
    xor r9d, r9d
1:  movss xmm0, [rdi + r9 * 4]
    subss xmm0, xmm7
    maxss xmm0, xmm12
    minss xmm0, xmm13
    movaps xmm1, xmm0
    mulss xmm1, xmm8
    addss xmm1, xmm11
    movd r10d, xmm1
    subss xmm1, xmm11
    movaps xmm2, xmm1
    mulss xmm2, xmm9
    subss xmm0, xmm2
    movaps xmm2, xmm1
    mulss xmm2, xmm10
    subss xmm0, xmm2                    // r
    shl r10d, 23
    movd xmm1, r10d                     // 2^n
    movaps xmm2, xmm0
    mulss xmm2, xmm0                    // r^2
    mov eax, 0x3ab52926                 // c6
    movd xmm3, eax
    mulss xmm3, xmm2
    mov eax, 0x3c091cb7                 // c5
    movd xmm4, eax
    mulss xmm4, xmm0
    addss xmm3, xmm4
    mov eax, 0x3d2aac55                 // c4
    movd xmm4, eax
    addss xmm3, xmm4
    mulss xmm3, xmm2
    mov eax, 0x3e2aaa49                 // c3
    movd xmm4, eax
    mulss xmm4, xmm0
    addss xmm3, xmm4
    mov eax, 0x3efffffe                 // c2
    movd xmm4, eax
    addss xmm3, xmm4
    mulss xmm3, xmm2
    addss xmm0, xmm3
    addss xmm0, xmm14
    mulss xmm0, xmm1
    movss [rsi + r9 * 4], xmm0
    mov r10, r9
    and r10d, 31
    addss xmm0, [r8 + r10 * 4]
    movss [r8 + r10 * 4], xmm0
    inc r9
    cmp r9, rdx
    jl 1b
9:  ret
