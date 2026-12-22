// Inspect top-level stages before emitting the worker. Controls are
// evaluated once in source order, in the caller, even for an empty range.
// The low three bytes hold one-based frame slots for par, cancel and buf.
LprepareControls:
    movq %r14,%r8
    xorl %esi,%esi
1:  callq LcontrolName
    cmpl $2,%eax
    jb 3f
    cmpl $6,%eax
    jb 4f
    cmpl $8,%eax
    jb 3f
    cmpl $STAGE_PAR,%eax
    je 2f
    cmpl $STAGE_CANCEL,%eax
    jne 4f
2:  movl $PIPE_CONTROLS,%esi
3:  callq LskipConfig
    jmp 1b
4:  testl %esi,%esi
    jz 9f
    cmpl $6,%eax
    jb 5f
    orl $PIPE_SERIAL,%esi
5:  pushq %r12
    pushq %r14
    pushq %rsi
    testq %r12,%r12
    jz LcontrolLoop
    cmpq $TY_RANGE,%r12
    jae LcontrolLoop
    // A window over a typed buffer, like a Range, partitions indices.
    // Keep the original descriptor in a separate private slot.
    callq LstagePrivate
    pushq %rax
    leal 1(%rbx),%eax
    callq Lload
    popq %rax
    movl %eax,%edx
    incl %edx
    shll $16,%edx
    orl %edx,(%rsp)
    callq Lstore
    BEGIN
    movq (%rax),%rax
    END
    leal 1(%rbx),%eax
    callq Lstore
LcontrolLoop:
    movq %r14,%r8
    callq LcontrolName
    movq %r8,%r14
    cmpl $2,%eax
    jb LcontrolLambda
    cmpl $STAGE_PAR,%eax
    je LcontrolPar
    cmpl $STAGE_CANCEL,%eax
    je LcontrolCancel
    cmpl $6,%eax
    je LcontrolWindow
    cmpl $7,%eax
    je LcontrolWindow
    popq %rsi
    popq %r14
    popq %r12
9:  retq
LcontrolName:
    cmpl $TOK_PIPE,(%r8)
    jne LsyntaxError
    cmpl $TOK_IDENT,STEP(%r8)
    jne LsyntaxError
    cmpl $TOK_LPAREN,(2*STEP)(%r8)
    jne LsyntaxError
    movq (STEP+8)(%r8),%rdx
    addq $(3*STEP),%r8
    jmp LstageKind
LcontrolLambda:
    // Windowing in the parent is valid only before map/filter.
    orl $PIPE_MAPPED,(%rsp)
    callq LskipConfig
    movq %r8,%r14
    jmp LcontrolLoop
LcontrolPar:
    testl $PIPE_PAR,(%rsp)
    jnz _rx_reject
    callq LstagePrivate
    callq LstagePrivate
    movb %al,(%rsp)
    callq LconfigInteger
    movzbl (%rsp),%eax
    decl %eax
    callq Lstore
    REQUIRE(TOK_COMMA)
    callq LconfigInteger
    REQUIRE(TOK_RPAREN)
    movzbl (%rsp),%eax
    callq Lstore
    jmp LcontrolLoop
LcontrolWindow:
    testl $PIPE_MAPPED,(%rsp)
    jnz _rx_reject
    pushq %rax
    callq LconfigInteger
    REQUIRE(TOK_RPAREN)
    BEGIN
    xorl %ecx,%ecx
    testq %rax,%rax
    cmovgq %rax,%rcx
    END
    movl %ebx,%eax
    callq Lload
    BEGIN
    addq %rax,%rcx
    movabsq $0x7fffffffffffffff,%rdx
    cmovoq %rdx,%rcx
    END
    leal 1(%rbx),%eax
    callq Lload
    BEGIN
    cmpq %rax,%rcx
    cmovlq %rcx,%rax
    END
    popq %rax
    leal -6(%rbx,%rax),%eax
    callq Lstore
    jmp LcontrolLoop

LcontrolCancel:
    callq Lexpr
    REQUIRE(TOK_RPAREN)
    testl $STD_MATH,STD_MASK(%r13)
    jz _rx_reject
    callq LstructLayout
    movq ST_END(%rdi),%rdx
    cmpq STD_WORK(%r13),%rdx
    jb _rx_reject
    cmpl $0,ST_KIND(%rdi)
    jne _rx_reject
    cmpl $6,ST_COUNT(%rdi)
    jne _rx_reject
    movq (%rdi),%rax
    movabsq $0x6f546c65636e6143,%rdx   // CancelToken
    cmpq %rdx,(%rax)
    jne _rx_reject
    cmpl $0x006e656b,8(%rax)
    jne _rx_reject
    movl %r12d,%edx
    andl $~TY_CONST,%edx
    cmpl %edx,ST_FIELDS+56(%rdi)
    jne _rx_reject
    movl ST_FIELDS+8(%rdi),%eax
    orl ST_FIELDS+24(%rdi),%eax
    orl ST_FIELDS+40(%rdi),%eax
    orl ST_FIELDS+72(%rdi),%eax
    orl ST_FIELDS+88(%rdi),%eax
    jnz _rx_reject
    callq LvalidateReference
    movl $6,%eax
    callq LvalidateShape
    movzbl 1(%rsp),%eax
    testl %eax,%eax
    jnz 1f
    callq LstagePrivate
    incl %eax
    movb %al,1(%rsp)
1:  decl %eax
    callq Lstore
    jmp LcontrolLoop

// Preserve the current element and link a cancelled iteration to the
// common exit, returning the partial accumulator (including fold's init).
LcancelProbe:
    pushq %r12
    BEGIN
    pushq %rax
    END
    decl %eax
    callq Lload
    BEGIN
    movq %rax,%rdi
    movq %r9,%rsi
    END
    leaq _rx_ct_is_cancelled(%rip),%rax
    callq LhostCall
    BEGIN
    testq %rax,%rax
    popq %rax
    .byte 0x0f,0x85
    END
    callq Lhole
    leaq 24(%rsp),%rdi
    callq LarmLink
    popq %r12
    retq

LearlyStage:
    cmpl $TY_FLOAT,%r12d
    ja _rx_reject
    cmpl $STAGE_ALL,%eax
    je LallStage
    REQUIRE(TOK_RPAREN)
    cmpl $STAGE_FIRST,%eax
    je LearlyValue
    movl $1,%eax
    callq Lint
LearlyValue:
    leal 2(%rbx),%eax
    callq Lstore
    callq Ljump
    leaq 8(%rsp),%rdi
    callq LarmLink
    jmp LreduceStore
LallStage:
    pushq %rax
    pushq %r12
    callq LstageSwitch
    movl $1,%eax
    callq Lint
    leal 2(%rbx),%eax
    callq Lstore
    callq LstageSwitch
    popq %r12
    popq %rax
    jmp LpipelineLambda
LallPredicate:
    cmpl $TY_FLOAT,%r12d
    ja _rx_reject
    callq Ltruth
    BEGIN
    testq %rax,%rax
    .byte 0x0f,0x85
    END
    callq Lhole
    movq %rsp,%rdi
    callq LarmLink
    xorl %eax,%eax
    callq Lint
    jmp LearlyValue
