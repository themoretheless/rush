// Each u8 occupies one widened slot. Pack four consecutive slots to a
// little-endian f32 using SSE2, with no temporary heap buffer.
.macro LOAD_FLOAT base, dst
    movdqu (\base),\dst
    movdqu 16(\base),%xmm3
    shufps $0x88,%xmm3,\dst
    packssdw \dst,\dst
    packuswb \dst,\dst
    addq $32,\base
.endm
Ldot32:
    movq %rcx,%r8
    movq %rdx,%rcx
    movq %rdi,%rdx
Ldot32x:
    // Check count before multiplying. The total span cannot exceed an arena.
    cmpq $(ARENA_SIZE/32),%r8
    ja LzeroDot
    leaq (,%r8,4),%r9
    SPAN(%rdi,%rsi,%r9,%rax,LzeroDot)
    SPAN(%rdx,%rcx,%r9,%rax,LzeroDot)
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    subq $72,%rsp
    movq BUF_DATA(%rdi),%rdi
    leaq (%rdi,%rsi,8),%r12
    movq BUF_DATA(%rdx),%rdx
    leaq (%rdx,%rcx,8),%r13
    movq %r8,%r14
    xorps %xmm0,%xmm0
    cmpq $16,%r14
    jb LdotTail
    // Match ARM's four vectors, pairwise reduction and f64 scalar tail.
    movaps %xmm0,0(%rsp)
    movaps %xmm0,16(%rsp)
    movaps %xmm0,32(%rsp)
    movaps %xmm0,48(%rsp)
1:  xorl %ebx,%ebx
2:  LOAD_FLOAT %r12,%xmm0
    LOAD_FLOAT %r13,%xmm1
    movss (%rsp,%rbx,4),%xmm2
    callq _fmaf
    movss %xmm0,(%rsp,%rbx,4)
    incl %ebx
    cmpl $16,%ebx
    jb 2b
    subq $16,%r14
    cmpq $16,%r14
    jae 1b
    movaps (%rsp),%xmm0
    movaps 32(%rsp),%xmm1
    addps 16(%rsp),%xmm0
    addps 48(%rsp),%xmm1
    addps %xmm1,%xmm0
    movaps %xmm0,%xmm1
    shufps $0xb1,%xmm1,%xmm1
    addps %xmm1,%xmm0
    movhlps %xmm0,%xmm1
    addss %xmm1,%xmm0
    cvtss2sd %xmm0,%xmm0
LdotTail:
    testq %r14,%r14
    jz 2f
1:  LOAD_FLOAT %r12,%xmm1
    LOAD_FLOAT %r13,%xmm2
    cvtss2sd %xmm1,%xmm1
    cvtss2sd %xmm2,%xmm2
    mulsd %xmm1,%xmm2
    addsd %xmm2,%xmm0
    decq %r14
    jne 1b
2:  movq %xmm0,%rax
    addq $72,%rsp
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    retq
LzeroDot:
    xorl %eax,%eax
    retq

Ldoti8:
    SPAN(%rdi,%rsi,%r8,%rax,LzeroDot)
    SPAN(%rdx,%rcx,%r8,%rax,LzeroDot)
    movq BUF_DATA(%rdi),%rdi
    leaq (%rdi,%rsi,8),%rdi
    movq BUF_DATA(%rdx),%rdx
    leaq (%rdx,%rcx,8),%rsi
    xorl %eax,%eax
    testq %r8,%r8
    jz 2f
1:  movsbq -8(%rdi,%r8,8),%rdx
    movsbq -8(%rsi,%r8,8),%rcx
    imulq %rcx,%rdx
    addq %rdx,%rax
    decq %r8
    jne 1b
2:  retq

// Neumaier compensated summation from widened f64 slots. Add back the
// low-order residual from whichever operand had larger absolute value.
Lneumaier:
    SPAN(%rdi,%rsi,%rdx,%rax,LzeroDot)
    testq %rdx,%rdx
    jz LzeroDot
    movq BUF_DATA(%rdi),%rdi
    leaq (%rdi,%rsi,8),%rdi
    xorpd %xmm0,%xmm0
    xorpd %xmm1,%xmm1
1:  movsd (%rdi),%xmm2
    movapd %xmm0,%xmm3
    addsd %xmm2,%xmm3
    movq %xmm0,%rax
    movq %xmm2,%rcx
    addq %rax,%rax
    addq %rcx,%rcx
    cmpq %rcx,%rax
    jb 2f
    subsd %xmm3,%xmm0
    addsd %xmm2,%xmm0
    jmp 3f
2:  subsd %xmm3,%xmm2
    addsd %xmm2,%xmm0
3:  addsd %xmm0,%xmm1
    movapd %xmm3,%xmm0
    addq $8,%rdi
    decq %rdx
    jne 1b
    addsd %xmm1,%xmm0
    movq %xmm0,%rax
    retq
