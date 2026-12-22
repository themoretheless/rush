// Darwin x86_64. Keep the ARM64 lane pairing and a single rounding for
// each multiply-add. Dispatch to FMA3 when CPUID+XGETBV report OS-enabled
// AVX/FMA support; fall back to SSE2 + libSystem fma on pre-FMA/Rosetta 2.
.zerofill __DATA,__bss,LfmaState,4,2
.text
// Preserves rdi, rsi, rdx, rcx, r8, r9 and rbx. Returns 2 (FMA3) or 1 (SSE2).
LprobeFma:
    pushq %rbx
    pushq %rcx
    pushq %rdx
    movl $1,%eax
    cpuid
    andl $0x18001000,%ecx       // FMA (12) | OSXSAVE (27) | AVX (28)
    cmpl $0x18001000,%ecx
    jne 1f
    xorl %ecx,%ecx
    xgetbv
    andl $6,%eax                // XMM (1) | YMM (2)
    cmpl $6,%eax
    jne 1f
    movl $2,%eax
    jmp 2f
1:  movl $1,%eax
2:  movl %eax,LfmaState(%rip)
    popq %rdx
    popq %rcx
    popq %rbx
    retq

// What the machine can do, then the call to make where it cannot. Generated
// code reads both through one address.
.data
.p2align 3
.private_extern _rx_fma
_rx_fma:
    .quad 0
    .quad _rx_fma_call
.text
.private_extern _rx_fma_state
_rx_fma_state:
    movl _rx_fma(%rip),%eax
    testl %eax,%eax
    jnz 1f
    callq LprobeFma
    movl %eax,_rx_fma(%rip)
1:  retq
// xmm0 * xmm1 + xmm2, rounded once
.private_extern _rx_fma_call
_rx_fma_call:
    callq _rx_fma_state
    cmpl $2,%eax
    jne _fma
    vfmadd213sd %xmm2,%xmm1,%xmm0
    retq

// int rush_abi_version(void): RUSH_ABI_VERSION of include/rush.h
.globl _rush_abi_version
_rush_abi_version:
    movl $1,%eax
    retq

.globl _rush_simd_vec4_dot
_rush_simd_vec4_dot:
    movl LfmaState(%rip),%eax
    cmpl $2,%eax
    je LdotFma
    cmpl $1,%eax
    je LdotSse
    callq LprobeFma
    cmpl $2,%eax
    je LdotFma
LdotSse:
    pushq %rbx
    pushq %r12
    subq $24,%rsp
    movq %rdi,%rbx
    movq %rsi,%r12
    movupd (%rdi),%xmm2
    movupd (%rsi),%xmm1
    mulpd %xmm1,%xmm2
    movhpd %xmm2,(%rsp)
    movsd 16(%rdi),%xmm0
    movsd 16(%rsi),%xmm1
    callq _fma
    movsd %xmm0,8(%rsp)
    movsd 24(%rbx),%xmm0
    movsd 24(%r12),%xmm1
    movsd (%rsp),%xmm2
    callq _fma
    addsd 8(%rsp),%xmm0
    addq $24,%rsp
    popq %r12
    popq %rbx
    retq
LdotFma:
    vmovupd (%rdi),%xmm0
    vmovupd (%rsi),%xmm1
    vmulpd %xmm1,%xmm0,%xmm0
    vmovupd 16(%rdi),%xmm1
    vmovupd 16(%rsi),%xmm2
    vfmadd231pd %xmm2,%xmm1,%xmm0
    vunpckhpd %xmm0,%xmm0,%xmm1
    vaddsd %xmm1,%xmm0,%xmm0
    retq

// The 32-byte aggregate uses a hidden first result pointer on SysV.
.globl _rush_simd_vec4_dot4
_rush_simd_vec4_dot4:
    movl LfmaState(%rip),%eax
    cmpl $2,%eax
    je Ldot4Fma
    cmpl $1,%eax
    je Ldot4Sse
    callq LprobeFma
    cmpl $2,%eax
    je Ldot4Fma
Ldot4Sse:
    pushq %rbp
    movq %rsp,%rbp
    pushq %rbx
    pushq %rcx
    pushq %r8
    pushq %r9
    movq %rdi,%rbx
    movq %rsi,%rdi
    movq %rdx,%rsi
    callq LdotSse
    movsd %xmm0,(%rbx)
    movq -16(%rbp),%rdi
    movq -24(%rbp),%rsi
    callq LdotSse
    movsd %xmm0,8(%rbx)
    movq -32(%rbp),%rdi
    movq 16(%rbp),%rsi
    callq LdotSse
    movsd %xmm0,16(%rbx)
    movq 24(%rbp),%rdi
    movq 32(%rbp),%rsi
    callq LdotSse
    movsd %xmm0,24(%rbx)
    movq %rbx,%rax
    movq -8(%rbp),%rbx
    leave
    retq
Ldot4Fma:
    // Load all four pairs before storing so aliases stay safe.
    movq 8(%rsp),%rax
    movq 16(%rsp),%r10
    movq 24(%rsp),%r11
    vmovupd (%rsi),%xmm0
    vmovupd 16(%rsi),%xmm1
    vmovupd (%rdx),%xmm8
    vmovupd 16(%rdx),%xmm9
    vmovupd (%rcx),%xmm2
    vmovupd 16(%rcx),%xmm3
    vmovupd (%r8),%xmm10
    vmovupd 16(%r8),%xmm11
    vmovupd (%r9),%xmm4
    vmovupd 16(%r9),%xmm5
    vmovupd (%rax),%xmm12
    vmovupd 16(%rax),%xmm13
    vmovupd (%r10),%xmm6
    vmovupd 16(%r10),%xmm7
    vmovupd (%r11),%xmm14
    vmovupd 16(%r11),%xmm15
    vmulpd %xmm8,%xmm0,%xmm0
    vmulpd %xmm10,%xmm2,%xmm2
    vmulpd %xmm12,%xmm4,%xmm4
    vmulpd %xmm14,%xmm6,%xmm6
    vfmadd231pd %xmm9,%xmm1,%xmm0
    vfmadd231pd %xmm11,%xmm3,%xmm2
    vfmadd231pd %xmm13,%xmm5,%xmm4
    vfmadd231pd %xmm15,%xmm7,%xmm6
    vunpckhpd %xmm0,%xmm0,%xmm1
    vaddsd %xmm1,%xmm0,%xmm0
    vmovsd %xmm0,(%rdi)
    vunpckhpd %xmm2,%xmm2,%xmm3
    vaddsd %xmm3,%xmm2,%xmm2
    vmovsd %xmm2,8(%rdi)
    vunpckhpd %xmm4,%xmm4,%xmm5
    vaddsd %xmm5,%xmm4,%xmm4
    vmovsd %xmm4,16(%rdi)
    vunpckhpd %xmm6,%xmm6,%xmm7
    vaddsd %xmm7,%xmm6,%xmm6
    vmovsd %xmm6,24(%rdi)
    movq %rdi,%rax
    retq

.globl _rush_simd_vec4_dot_many
_rush_simd_vec4_dot_many:
    testq %rcx,%rcx
    jz 2f
    movl LfmaState(%rip),%eax
    cmpl $2,%eax
    je LdotManyFma
    cmpl $1,%eax
    je LdotManySse
    callq LprobeFma
    cmpl $2,%eax
    je LdotManyFma
LdotManySse:
    pushq %rbp
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    movq %rdi,%rbx
    movq %rsi,%r12
    movq %rdx,%r13
    movq %rcx,%r14
1:  movq %r12,%rdi
    movq %r13,%rsi
    callq LdotSse
    movsd %xmm0,(%rbx)
    addq $32,%r12
    addq $32,%r13
    addq $8,%rbx
    decq %r14
    jnz 1b
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    popq %rbp
2:  retq
LdotManyFma:
    cmpq $2,%rcx
    jb 4f
3:  vmovupd (%rsi),%xmm0
    vmovupd (%rdx),%xmm1
    vmovupd 32(%rsi),%xmm4
    vmovupd 32(%rdx),%xmm5
    vmulpd %xmm1,%xmm0,%xmm0
    vmulpd %xmm5,%xmm4,%xmm4
    vmovupd 16(%rsi),%xmm2
    vmovupd 16(%rdx),%xmm3
    vmovupd 48(%rsi),%xmm6
    vmovupd 48(%rdx),%xmm7
    vfmadd231pd %xmm3,%xmm2,%xmm0
    vfmadd231pd %xmm7,%xmm6,%xmm4
    vunpckhpd %xmm0,%xmm0,%xmm1
    vaddsd %xmm1,%xmm0,%xmm0
    vunpckhpd %xmm4,%xmm4,%xmm5
    vaddsd %xmm5,%xmm4,%xmm4
    vmovsd %xmm0,(%rdi)
    vmovsd %xmm4,8(%rdi)
    addq $64,%rsi
    addq $64,%rdx
    addq $16,%rdi
    subq $2,%rcx
    cmpq $2,%rcx
    jae 3b
4:  testq %rcx,%rcx
    jz 5f
    vmovupd (%rsi),%xmm0
    vmovupd (%rdx),%xmm1
    vmulpd %xmm1,%xmm0,%xmm0
    vmovupd 16(%rsi),%xmm1
    vmovupd 16(%rdx),%xmm2
    vfmadd231pd %xmm2,%xmm1,%xmm0
    vunpckhpd %xmm0,%xmm0,%xmm1
    vaddsd %xmm1,%xmm0,%xmm0
    vmovsd %xmm0,(%rdi)
5:  retq
