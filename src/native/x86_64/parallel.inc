// Recognize a conservative subset before emitting a separate entry point.
// Reject calls, mutation, nested pipelines, control transfer and non-scalar
// captures here. An explicit par requires a worker plan. Without it the
// ordinary fused loop handles unsupported cases in order. Return rax = jump
// around the worker and preserve esi, the prepared pipeline controls.
LparallelPlan:
    cmpq $0,LAMBDA_FN(%rbp)
    jne LserialPlan
    xorl %r10d,%r10d
    movq LIVE(%rbp),%r8
1:  testq %r8,%r8
    jz 2f
    bsfq %r8,%rax
    btrq %rax,%r8
    shll $4,%eax
    cmpl $TY_FLOAT,SLOTS+TYPE(%rbp,%rax)
    jbe 1b
    movl $1,%r10d               // keep implicit plans conservative
    jmp 1b
2:  movq %r14,%r8
    movzbl %sil,%r9d
LplanStage:
    cmpl $TOK_PIPE,(%r8)
    jne LserialPlan
    cmpl $TOK_IDENT,STEP(%r8)
    jne LserialPlan
    cmpl $TOK_LPAREN,(2*STEP)(%r8)
    jne LserialPlan
    movq (STEP+8)(%r8),%rdx
    callq LstageKind
    testl $PIPE_CONTROLS,%esi
    jz 1f
    cmpl $6,%eax
    jae LplanConfig
1:
    cmpl $6,%eax
    jae LserialPlan
    cmpl $4,%eax
    jae LparallelPlanReady
    cmpl $2,%eax
    jae LplanReduce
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
    je LserialPlan
    testl %r10d,%r10d
    jz LplanToken
    // An unrelated buffer may be live when par is explicit. Keep all
    // actual worker captures scalar; no worker may borrow its contents.
    pushq %rcx
    movq (8-STEP)(%r8),%rax
    callq Llookup
    popq %rcx
    testl %eax,%eax
    js LplanToken
    cmpl $TY_FLOAT,SLOTS+TYPE(%rbp,%rdx)
    jbe LplanToken
LserialPlan:
    testl $PIPE_PAR,%esi
    jnz _rx_reject
    xorl %eax,%eax
    retq

LplanConfig:
    addq $(3*STEP),%r8
    callq LskipConfig
    jmp LplanStage

// The scalar arguments are parsed in the parent frame exactly once.
// Both the initial scan and the worker skip their balanced token span.
LskipConfig:
    movl $1,%ecx
1:  movl (%r8),%eax
    testl %eax,%eax
    jz _rx_reject
    addq $STEP,%r8
    cmpl $TOK_LPAREN,%eax
    jne 2f
    incl %ecx
    jmp 1b
2:  cmpl $TOK_RPAREN,%eax
    jne 1b
    decl %ecx
    jnz 1b
    retq
LplanReduce:
    testq %r9,%r9
    jz LserialPlan
LparallelPlanReady:
    testl %r9d,%r9d
    jnz 1f
    testl %r10d,%r10d
    jnz LserialPlan
1:  pushq %rsi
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
    popq %rsi
    retq

LconfigInteger:
    callq Lexpr
    testl %r12d,%r12d
    jnz LtypeError
    retq

// rax points to the jump around the worker, r12d is the reduction type.
// The upper bytes of kind encode the configuration slot, zero by default.
LparallelCall:
    pushq %rax
    pushq %r12
    testl $PIPE_CANCEL,%edi
    jz 1f
    orl $PAR_USE_ARENA,(%rsp)
1:  andl $PIPE_PAR,%edi
    shll $8,%edi
    orl %edi,(%rsp)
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
    andl $1,%r12d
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
