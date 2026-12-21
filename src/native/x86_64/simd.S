// Darwin x86_64. Keep the ARM64 lane pairing and a single rounding for
// each multiply-add. libSystem's fma also runs on pre-FMA Intel CPUs.
.text
.globl _rush_simd_vec4_dot
_rush_simd_vec4_dot:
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

// The 32-byte aggregate uses a hidden first result pointer on SysV.
.globl _rush_simd_vec4_dot4
_rush_simd_vec4_dot4:
    pushq %rbp
    movq %rsp,%rbp
    pushq %rbx
    pushq %rcx
    pushq %r8
    pushq %r9
    movq %rdi,%rbx
    movq %rsi,%rdi
    movq %rdx,%rsi
    callq _rush_simd_vec4_dot
    movsd %xmm0,(%rbx)
    movq -16(%rbp),%rdi
    movq -24(%rbp),%rsi
    callq _rush_simd_vec4_dot
    movsd %xmm0,8(%rbx)
    movq -32(%rbp),%rdi
    movq 16(%rbp),%rsi
    callq _rush_simd_vec4_dot
    movsd %xmm0,16(%rbx)
    movq 24(%rbp),%rdi
    movq 32(%rbp),%rsi
    callq _rush_simd_vec4_dot
    movsd %xmm0,24(%rbx)
    movq %rbx,%rax
    movq -8(%rbp),%rbx
    leave
    retq

.globl _rush_simd_vec4_dot_many
_rush_simd_vec4_dot_many:
    testq %rcx,%rcx
    jz 2f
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
    callq _rush_simd_vec4_dot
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
