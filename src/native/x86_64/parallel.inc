// Recognize a conservative subset before emitting a separate entry point.
// Reject calls, mutation, nested pipelines, control transfer and non-scalar
// captures here. The ordinary fused loop still handles these cases in order.
LparallelPlan:
    cmpq $0,LAMBDA_FN(%rbp)
    jne LserialPlan
    movq LIVE(%rbp),%r8
1:  testq %r8,%r8
    jz 2f
    bsfq %r8,%rax
    btrq %rax,%r8
    shll $4,%eax
    cmpl $TY_FLOAT,SLOTS+TYPE(%rbp,%rax)
    ja LserialPlan
    jmp 1b
2:  movq %r14,%r8
LplanStage:
    cmpl $TOK_PIPE,(%r8)
    jne LserialPlan
    cmpl $TOK_IDENT,STEP(%r8)
    jne LserialPlan
    cmpl $TOK_LPAREN,(2*STEP)(%r8)
    jne LserialPlan
    movq (STEP+8)(%r8),%rdx
    callq LstageKind
    cmpl $6,%eax
    jae LserialPlan
    cmpl $4,%eax
    jae LparallelPlanReady
    cmpl $2,%eax
    jae LserialPlan
    addq $(3*STEP),%r8
    movl $1,%ecx
LplanToken:
    movl (%r8),%eax
    addq $STEP,%r8
    cmpl $TOK_LPAREN,%eax
    je 1f
    cmpl $TOK_RPAREN,%eax
    je 2f
    cmpl $TOK_IDENT,%eax
    je 3f
    cmpl $TOK_INT,%eax
    je LplanToken
    cmpl $TOK_FLOAT,%eax
    je LplanToken
    cmpl $TOK_FAT_ARROW,%eax
    je LplanToken
    cmpl $TOK_EQ,%eax
    je LserialPlan
    subl $TOK_PLUS,%eax
    cmpl $(TOK_BANG-TOK_PLUS),%eax
    jbe LplanToken
    jmp LserialPlan
1:  incl %ecx
    jmp LplanToken
2:  decl %ecx
    jnz LplanToken
    jmp LplanStage
3:  cmpl $TOK_LPAREN,(%r8)
    jne LplanToken
LserialPlan:
    xorl %eax,%eax
    retq
LparallelPlanReady:
    callq Ljump
    pushq %rax
    callq Lprologue
    // _rx_enter puts its last argument at +16, then state at +24.
    BEGIN
    movq 16(%rbp),%rsi
    subq $512,%rsi
    leaq -512(%rbp),%rdi
    movl $64,%ecx
    rep movsq
    movq 24(%rbp),%rdx
    movq (%rdx),%rax
    END
    movl %ebx,%eax
    callq Lstore
    BEGIN
    movq 8(%rdx),%rax
    END
    leal 1(%rbx),%eax
    callq Lstore
    popq %rax
    retq

// rax points to the jump around the worker, r12d is the reduction type.
LparallelCall:
    pushq %rax
    pushq %r12
    callq Lepilogue
    movq 8(%rsp),%rax
    callq Lbind
    movl %ebx,%eax
    callq Lload
    BEGIN
    movq %rax,%rdi
    END
    leal 1(%rbx),%eax
    callq Lload
    BEGIN
    movq %rax,%rsi
    movq %rbp,%rcx
    .byte 0x41,0xb8
    END
    popq %r12
    movl %r12d,%eax
    EMIT32
    BEGIN
    .byte 0x48,0x8d,0x15
    END
    popq %rax
    addq $4,%rax
    callq Lback
    leaq _rx_parallel(%rip),%rax
    callq LhostCall
    jmp LcheckHostFault
