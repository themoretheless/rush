// Buffers contain widened f32 slots. Narrow before every f32 operation.
// Use libSystem fmaf so Intel hosts without FMA3 have the same single
// rounding and accumulation order as the ARM64 kernels.
.text
LkernelBad:
    xorl %eax,%eax
    retq
LkernelOk:
    movl $1,%eax
    retq
LminLength:
    movq (%rdi),%rax
    cmpq (%rsi),%rax
    cmovaq (%rsi),%rax
    retq

Lf32Dot:
    callq LminLength
    movq %rax,%rdx
    movq BUF_DATA(%rdi),%rdi
    movq BUF_DATA(%rsi),%rsi
    movl $1,%ecx
// rdi, rsi = data, rdx = length. ecx selects the ARM64 reduction order
// (0 = trailing matvec row, 1 = dot/RMS, 2 = four-row matvec group).
LdotSlots:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $32,%rsp
    movq %rdi,%r12
    movq %rsi,%r13
    movq %rdx,%r14
    movl %ecx,%r15d
    xorps %xmm0,%xmm0
    movaps %xmm0,(%rsp)
    movaps %xmm0,16(%rsp)
    cmpl $2,%r15d
    je LdotFour
    cmpq $8,%r14
    jb LdotFour
    xorl %ebx,%ebx
1:  cvtsd2ss (%r12),%xmm0
    cvtsd2ss (%r13),%xmm1
    movss (%rsp,%rbx,4),%xmm2
    callq _fmaf
    movss %xmm0,(%rsp,%rbx,4)
    addq $8,%r12
    addq $8,%r13
    incl %ebx
    andl $7,%ebx
    decq %r14
    testl %ebx,%ebx
    jnz 1b
    cmpq $8,%r14
    jae 1b
    movaps (%rsp),%xmm0
    addps 16(%rsp),%xmm0
LdotFour:
    cmpq $4,%r14
    jb LdotReduce
    movaps %xmm0,(%rsp)
    xorl %ebx,%ebx
1:  cvtsd2ss (%r12,%rbx,8),%xmm0
    cvtsd2ss (%r13,%rbx,8),%xmm1
    movss (%rsp,%rbx,4),%xmm2
    callq _fmaf
    movss %xmm0,(%rsp,%rbx,4)
    incl %ebx
    cmpl $4,%ebx
    jb 1b
    movaps (%rsp),%xmm0
    addq $32,%r12
    addq $32,%r13
    subq $4,%r14
    cmpq $4,%r14
    jae LdotFour
LdotReduce:
    cmpl $1,%r15d
    jne LdotSingle
    movhlps %xmm0,%xmm1
    cvtps2pd %xmm0,%xmm0
    cvtps2pd %xmm1,%xmm1
    addpd %xmm1,%xmm0
    movhlps %xmm0,%xmm1
    addsd %xmm1,%xmm0
    testq %r14,%r14
    jz LdotDone
    // Products of two f32 operands are exact in a double.
1:  movsd (%r12),%xmm1
    mulsd (%r13),%xmm1
    addsd %xmm1,%xmm0
    addq $8,%r12
    addq $8,%r13
    decq %r14
    jnz 1b
    jmp LdotDone
LdotSingle:
    callq LpairSum
    testq %r14,%r14
    jz 2f
1:  movaps %xmm0,%xmm2
    cvtsd2ss (%r12),%xmm0
    cvtsd2ss (%r13),%xmm1
    callq _fmaf
    addq $8,%r12
    addq $8,%r13
    decq %r14
    jnz 1b
2:  cvtss2sd %xmm0,%xmm0
LdotDone:
    movq %xmm0,%rax
    addq $32,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    retq
LpairSum:
    movaps %xmm0,%xmm1
    shufps $0xb1,%xmm1,%xmm1
    addps %xmm1,%xmm0
    movhlps %xmm0,%xmm1
    addss %xmm1,%xmm0
    retq

// Reject overlapping output before any matrix write. Compare only the
// active ranges so adjacent slices and unused buffer tails remain usable.
.macro CHECK_MATRIX src
    cmpq (\src),%rax
    ja LmatrixBad
    KERNEL_SPAN \src,%r12,%rax
    cmpq %rbx,%rax
    jbe 93f
    cmpq %r11,%r12
    jb LmatrixBad
93:
.endm
LmatrixBad:
    popq %r12
    popq %rbx
    jmp LkernelBad
Lq8Matvec:
    movl $34,%r10d
    jmp LvectorShape
Lq4Matvec:
    movl $18,%r10d
    jmp LvectorShape
Lf32Matvec:
    movl $1,%r10d
LvectorShape:
    movl $1,%r9d
    jmp LmatrixShape
Lf64Matmul:
    movl $-1,%r10d
    jmp LmatrixShape
Lf32Matmul:
    xorl %r10d,%r10d
LmatrixShape:
    testq %rcx,%rcx
    jle LkernelBad
    testq %r8,%r8
    jle LkernelBad
    testq %r9,%r9
    jle LkernelBad
    movq %rcx,%rax
    imulq %r9,%rax
    jo LkernelBad
    cmpq (%rdx),%rax
    ja LkernelBad
    pushq %rbx
    pushq %r12
    KERNEL_SPAN %rdx,%rbx,%r11
    movq %r8,%rax
    imulq %r9,%rax
    jo LmatrixBad
    CHECK_MATRIX %rsi
    movq %r8,%rax
    cmpl $1,%r10d
    jle 1f
    testl $31,%eax
    jnz LmatrixBad
    shrq $5,%rax
    imulq %r10,%rax
    jo LmatrixBad
1:  imulq %rcx,%rax
    jo LmatrixBad
    CHECK_MATRIX %rdi
    pushq %r13
    pushq %r14
    pushq %r15
    subq $16,%rsp
    movq BUF_DATA(%rdi),%r12
    movq BUF_DATA(%rsi),%r13
    movq BUF_DATA(%rdx),%rbx
    movq %rcx,%r14
    movq %r8,%r15
    cmpl $1,%r10d
    jg Lquantized
    je Lmatvec
    movq %r9,(%rsp)
    movq %rbx,%rdi
    imulq %r9,%rcx
    xorl %eax,%eax
    rep stosq
    testl %r10d,%r10d
    js LdoubleRow

// Match ARM's row-major, ordered FMA update in both precisions.
.macro MATRIX_ROWS label,load,update
\label:
    movq %r15,8(%rsp)
    movq %r13,%rsi
1:  \load (%r12),%xmm0
    movq %rbx,%rdi
    movq (%rsp),%rdx
    callq \update
    addq $(8),%r12
    decq 8(%rsp)
    jnz 1b
    movq %rdi,%rbx
    decq %r14
    jnz \label
    jmp LmatrixDone
.endm
    MATRIX_ROWS LmatmulRow,cvtsd2ss,LscaledAdd
    MATRIX_ROWS LdoubleRow,movsd,LdoubleAdd
Lmatvec:
    andl $3,%ecx
    movq %rcx,(%rsp)
LmatvecRow:
    movq %r12,%rdi
    movq %r13,%rsi
    movq %r15,%rdx
    xorl %ecx,%ecx
    cmpq (%rsp),%r14
    seta %cl
    addl %ecx,%ecx
    callq LdotSlots
    movq %rax,(%rbx)
    addq $8,%rbx
    leaq (%r12,%r15,8),%r12
    decq %r14
    jnz LmatvecRow
LmatrixDone:
    addq $16,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    jmp LkernelOk

Lvec4DotMany:
    testq %rcx,%rcx
    js LkernelBad
    jz LkernelOk
    movabsq $(1<<58),%rax
    cmpq %rax,%rcx
    ja LkernelBad
    cmpq %rcx,(%rdi)
    jb LkernelBad
    leaq (,%rcx,4),%rax
    cmpq %rax,(%rsi)
    jb LkernelBad
    cmpq %rax,(%rdx)
    jb LkernelBad
    movq BUF_DATA(%rdi),%r8
    movq BUF_DATA(%rsi),%r9
    movq BUF_DATA(%rdx),%r10
    leaq (%r8,%rcx,8),%r11
    movq %rcx,%rax
    shlq $5,%rax
    leaq (%r9,%rax),%rdi
    cmpq %rdi,%r8
    jae 1f
    cmpq %r11,%r9
    jb LkernelBad
1:  leaq (%r10,%rax),%rdi
    cmpq %rdi,%r8
    jae 2f
    cmpq %r11,%r10
    jb LkernelBad
2:  pushq %rbp
    movq %r8,%rdi
    movq %r9,%rsi
    movq %r10,%rdx
    callq _rush_simd_vec4_dot_many
    popq %rbp
    jmp LkernelOk

Lvec4Dot4:
    cmpq $4,(%rdi)
    jb LkernelBad
    cmpq $16,(%rsi)
    jb LkernelBad
    cmpq $16,(%rdx)
    jb LkernelBad
    pushq %rbx
    subq $64,%rsp
    movq BUF_DATA(%rdi),%rbx
    movq BUF_DATA(%rsi),%r10
    movq BUF_DATA(%rdx),%r11
    leaq 24(%rsp),%rdi
    movq %r10,%rsi
    movq %r11,%rdx
    leaq 32(%r10),%rcx
    leaq 32(%r11),%r8
    leaq 64(%r10),%r9
    leaq 64(%r11),%rax
    movq %rax,(%rsp)
    leaq 96(%r10),%rax
    movq %rax,8(%rsp)
    leaq 96(%r11),%rax
    movq %rax,16(%rsp)
    callq _rush_simd_vec4_dot4
    movups 24(%rsp),%xmm0
    movups 40(%rsp),%xmm1
    movups %xmm0,(%rbx)
    movups %xmm1,16(%rbx)
    addq $64,%rsp
    popq %rbx
    jmp LkernelOk

// Elementwise operations allow exact in-place updates. Reject shifted
// aliases rather than overwriting inputs needed by the next iteration.
.macro CHECK_ALIAS src,dst
    KERNEL_SPAN \src,%r8,%r9
    KERNEL_SPAN \dst,%r10,%r11
    cmpq %r8,%r10
    je 93f
    cmpq %r10,%r9
    jbe 93f
    cmpq %r11,%r8
    jb LkernelBad
93:
.endm
Lf32Axpy:
    callq LminLength
    testq %rax,%rax
    jz LkernelOk
    CHECK_ALIAS %rsi,%rdi
    movq %rdx,%xmm0
    cvtsd2ss %xmm0,%xmm0
    movq %rax,%rdx
    movq BUF_DATA(%rdi),%rdi
    movq BUF_DATA(%rsi),%rsi
// dst += scale * src. Return both row-end pointers for matmul.
.macro SCALED_ADD label,load,multiply
\label:
    pushq %rbx
    pushq %r12
    pushq %r13
    subq $(16),%rsp
    movq %rdi,%r12
    movq %rsi,%r13
    movq %rdx,%rbx
    movsd %xmm0,(%rsp)
1:  \load (%r13),%xmm0
    movsd (%rsp),%xmm1
    \load (%r12),%xmm2
    callq \multiply
    .ifc \load,cvtsd2ss
    cvtss2sd %xmm0,%xmm0
    .endif
    movsd %xmm0,(%r12)
    addq $(8),%r12
    addq $(8),%r13
    decq %rbx
    jnz 1b
    movq %r12,%rdi
    movq %r13,%rsi
    addq $(16),%rsp
    popq %r13
    popq %r12
    popq %rbx
    jmp LkernelOk
.endm
    SCALED_ADD LscaledAdd,cvtsd2ss,_fmaf
    SCALED_ADD LdoubleAdd,movsd,_fma

.const
.p2align 3
LunitDouble: .double 1.0
.text
// Non-empty input defines the count. The weight and output buffers may
// be longer. In-place normalization is legal after the reduction pass.
Lf32Rms:
    movq (%rdi),%rax
    testq %rax,%rax
    jz LkernelBad
    cmpq (%rsi),%rax
    ja LkernelBad
    cmpq (%rcx),%rax
    ja LkernelBad
    CHECK_ALIAS %rdi,%rcx
    CHECK_ALIAS %rsi,%rcx
    pushq %rdi
    pushq %rsi
    pushq %rdx
    pushq %rcx
    pushq %rax
    movq %rdi,%rsi
    callq Lf32Dot
    popq %rax
    popq %rcx
    popq %rdx
    popq %rsi
    popq %rdi
    movq BUF_DATA(%rdi),%rdi
    movq BUF_DATA(%rsi),%rsi
    movq BUF_DATA(%rcx),%rcx
    cvtsi2sdq %rax,%xmm1
    divsd %xmm1,%xmm0
    movq %rdx,%xmm1
    addsd %xmm1,%xmm0
    sqrtsd %xmm0,%xmm0
    movsd LunitDouble(%rip),%xmm1
    divsd %xmm0,%xmm1
    cvtsd2ss %xmm1,%xmm1
1:  cvtsd2ss -8(%rdi,%rax,8),%xmm0
    cvtsd2ss -8(%rsi,%rax,8),%xmm2
    mulss %xmm2,%xmm0
    mulss %xmm1,%xmm0
    cvtss2sd %xmm0,%xmm0
    movsd %xmm0,-8(%rcx,%rax,8)
    decq %rax
    jnz 1b
    jmp LkernelOk

// softmax and SwiGLU share a fixed-size scalar frame for libm calls.
// r12 = input, r13 = weights or output, r14 = output, rbx = count.
Lf32Swiglu:
    movq (%rdi),%rax
    cmpq (%rdx),%rax
    ja LkernelBad
    CHECK_ALIAS %rdi,%rdx
    CHECK_ALIAS %rsi,%rdx
    movq BUF_DATA(%rdx),%rdx
    jmp Lactivation
Lf32Softmax:
    movq (%rdi),%rax
    CHECK_ALIAS %rdi,%rsi
    xorl %edx,%edx
Lactivation:
    testq %rax,%rax
    jz LkernelBad
    cmpq (%rsi),%rax
    ja LkernelBad
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $16,%rsp
    movq %rax,%rbx
    movq BUF_DATA(%rdi),%r12
    movq BUF_DATA(%rsi),%r13
    movq %rdx,%r14
    xorl %r15d,%r15d
    testq %rdx,%rdx
    jnz LswigluLoop
    movsd (%r12),%xmm0
1:  maxsd -8(%r12,%rax,8),%xmm0
    decq %rax
    jnz 1b
    movsd %xmm0,(%rsp)
    movq $0,8(%rsp)
2:  movsd (%r12,%r15,8),%xmm0
    subsd (%rsp),%xmm0
    callq _exp
    movsd 8(%rsp),%xmm1
    addsd %xmm0,%xmm1
    movsd %xmm1,8(%rsp)
    cvtsd2ss %xmm0,%xmm0
    cvtss2sd %xmm0,%xmm0
    movsd %xmm0,(%r13,%r15,8)
    incq %r15
    cmpq %rbx,%r15
    jb 2b
    movsd LunitDouble(%rip),%xmm1
    divsd 8(%rsp),%xmm1
    cvtsd2ss %xmm1,%xmm1
3:  cvtsd2ss -8(%r13,%rbx,8),%xmm0
    mulss %xmm1,%xmm0
    cvtss2sd %xmm0,%xmm0
    movsd %xmm0,-8(%r13,%rbx,8)
    decq %rbx
    jnz 3b
    jmp LactivationDone
LswigluLoop:
    movq (%r12,%r15,8),%rax
    btcq $63,%rax
    movq %rax,%xmm0
    callq _exp
    addsd LunitDouble(%rip),%xmm0
    movsd (%r12,%r15,8),%xmm1
    divsd %xmm0,%xmm1
    mulsd (%r13,%r15,8),%xmm1
    cvtsd2ss %xmm1,%xmm1
    cvtss2sd %xmm1,%xmm1
    movsd %xmm1,(%r14,%r15,8)
    incq %r15
    cmpq %rbx,%r15
    jb LswigluLoop
LactivationDone:
    addq $16,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    jmp LkernelOk

// Rotate one pair across all heads before advancing to the next angle.
// r14 is the pair index. r15 is the stride within an interleaved or
// NeoX pair. Bounds are checked once, before calling any math function.
Lf32Rope:
    testq %rsi,%rsi
    jle LkernelBad
    testq %rdx,%rdx
    jle LkernelBad
    testb $1,%dl
    jnz LkernelBad
    movq %rsi,%rax
    imulq %rdx,%rax
    jo LkernelBad
    cmpq (%rdi),%rax
    ja LkernelBad
    movq %r8,%xmm0
    xorpd %xmm1,%xmm1
    ucomisd %xmm1,%xmm0
    jbe LkernelBad
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $64,%rsp
    movq BUF_DATA(%rdi),%rbx
    movq %rsi,40(%rsp)
    movq %rdx,%r13
    xorl %r14d,%r14d
    leaq (,%rdx,4),%r15
    movl $8,%eax
    testq %r9,%r9
    cmovzq %rax,%r15
    movq %r8,(%rsp)
    cvtsi2sdq %rcx,%xmm0
    movsd %xmm0,8(%rsp)
    cvtsi2sdq %rdx,%xmm0
    movsd %xmm0,16(%rsp)
LropeAngle:
    leaq (%r14,%r14),%rax
    cvtsi2sdq %rax,%xmm1
    divsd 16(%rsp),%xmm1
    movsd (%rsp),%xmm0
    callq _pow
    movsd 8(%rsp),%xmm1
    divsd %xmm0,%xmm1
    movsd %xmm1,32(%rsp)
    movapd %xmm1,%xmm0
    callq _cos
    movsd %xmm0,24(%rsp)
    movsd 32(%rsp),%xmm0
    callq _sin
    movsd %xmm0,32(%rsp)
    leaq (%r14,%r14),%rax
    cmpq $8,%r15
    cmovneq %r14,%rax
    leaq (%rbx,%rax,8),%r12
    movq 40(%rsp),%rax
    movq %rax,48(%rsp)
LropeHead:
    movsd (%r12),%xmm2
    mulsd 24(%rsp),%xmm2
    movq (%r12,%r15),%rax
    btcq $63,%rax
    movq %rax,%xmm0
    movsd 32(%rsp),%xmm1
    callq _fma
    cvtsd2ss %xmm0,%xmm0
    cvtss2sd %xmm0,%xmm0
    movsd %xmm0,56(%rsp)
    movsd (%r12),%xmm2
    mulsd 32(%rsp),%xmm2
    movsd (%r12,%r15),%xmm0
    movsd 24(%rsp),%xmm1
    callq _fma
    cvtsd2ss %xmm0,%xmm0
    cvtss2sd %xmm0,%xmm0
    movsd %xmm0,(%r12,%r15)
    movsd 56(%rsp),%xmm1
    movsd %xmm1,(%r12)
    leaq (%r12,%r13,8),%r12
    decq 48(%rsp)
    jnz LropeHead
    incq %r14
    leaq (%r14,%r14),%rax
    cmpq %r13,%rax
    jb LropeAngle
    addq $64,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    jmp LkernelOk

// Decode one little-endian binary16 scale without requiring F16C.
// Subnormal values are exact integer multiples of 2^-24.
.const
.p2align 2
LhalfUnit: .long 0x33800000
.text
LhalfScale:
    movzbl 8(%r12),%eax
    shll $8,%eax
    orb (%r12),%al
    movl %eax,%edx
    andl $0x8000,%edx
    shll $16,%edx
    andl $0x7fff,%eax
    cmpl $0x400,%eax
    jb 2f
    movl $0x38000000,%ecx
    cmpl $0x7c00,%eax
    jb 1f
    movl $0x70000000,%ecx
1:  shll $13,%eax
    addl %ecx,%eax
    jmp 3f
2:  cvtsi2ssl %eax,%xmm0
    mulss LhalfUnit(%rip),%xmm0
    movd %xmm0,%eax
3:  orl %edx,%eax
    retq

// GGML Q8_0 and Q4_0 share the 32-column block reduction. Each block
// starts with the scale followed by 32 signed bytes or 16 nibble pairs.
// The only workspace is eight partial sums and a few scalar stack slots.
Lquantized:
    subq $64,%rsp
    movq %r10,40(%rsp)
LquantRow:
    movq $0,48(%rsp)
    movl $0,36(%rsp)
LquantBlock:
    callq LhalfScale
    movl %eax,32(%rsp)
LquantLane:
    movq 48(%rsp),%rdx
    movl %edx,%ecx
    andl $31,%ecx
    cmpq $18,40(%rsp)
    je 1f
    movsbl 16(%r12,%rcx,8),%eax
    jmp 3f
1:  movl %ecx,%eax
    andl $15,%eax
    movzbl 16(%r12,%rax,8),%eax
    testl $16,%ecx
    jz 2f
    shrl $4,%eax
2:  andl $15,%eax
    subl $8,%eax
3:  cvtsi2ssl %eax,%xmm0
    cvtsd2ss (%r13,%rdx,8),%xmm1
    cmpl $8,%ecx
    jae 4f
    mulss %xmm1,%xmm0
    jmp 5f
4:  andl $7,%ecx
    movss (%rsp,%rcx,4),%xmm2
    callq _fmaf
    movq 48(%rsp),%rdx
    movl %edx,%ecx
    andl $7,%ecx
5:  movss %xmm0,(%rsp,%rcx,4)
    incq %rdx
    movq %rdx,48(%rsp)
    testl $31,%edx
    jnz LquantLane
    movaps (%rsp),%xmm0
    addps 16(%rsp),%xmm0
    callq LpairSum
    movss 32(%rsp),%xmm1
    movss 36(%rsp),%xmm2
    callq _fmaf
    movss %xmm0,36(%rsp)
    movq 40(%rsp),%rcx
    leaq (%r12,%rcx,8),%r12
    cmpq %r15,48(%rsp)
    jb LquantBlock
    cvtss2sd %xmm0,%xmm0
    movsd %xmm0,(%rbx)
    addq $8,%rbx
    decq %r14
    jnz LquantRow
    addq $64,%rsp
    jmp LmatrixDone
