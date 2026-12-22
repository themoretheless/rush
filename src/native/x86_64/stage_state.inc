// Stateful stages preserve order and therefore use the serial fused loop.
// Stage kinds 6..10 are skip, take, fold, min and max respectively.
LstatefulKind:
    cmpl $3,%eax
    jne _rx_reject
    movl $6,%eax
    cmpl $0x70696b73,(%rdx)
    je 1f
    incl %eax
    cmpl $0x656b6174,(%rdx)
    je 1f
    incl %eax
    cmpl $0x646c6f66,(%rdx)
    je 1f
    incl %eax
    cmpl $0x006e696d,(%rdx)
    je 2f
    incl %eax
    cmpl $0x0078616d,(%rdx)
    jne _rx_reject
    retq
1:  cmpb $0,4(%rdx)
    jne _rx_reject
2:  retq

// Each initializer is reached once from the previous initializer. Loop
// iterations jump over it. Keep the setup jump in the pipeline frame
// above the loop head, exit and continue chains, kind and element type.
LstageSwitch:
    callq Ljump
    xchgq %rax,48(%rsp)
    jmp Lbind
LstagePrivate:
    movl NSLOTS(%rbp),%eax
    cmpl $64,%eax
    jae _rx_reject
    incl NSLOTS(%rbp)
    retq

LstatefulStage:
    testl $PIPE_WINDOW,48(%rsp)
    jnz 1f
    andl $~RX_LOCAL,FEATURES(%r13)
1:
    cmpl $TY_FLOAT,%r12d
    ja _rx_reject
    pushq %rax
    pushq %r12
    callq LstageSwitch
    cmpl $8,8(%rsp)
    je LfoldStage
    ja LextremeStage
    callq Lgroup
    testl %r12d,%r12d
    jnz _rx_reject
    callq LstagePrivate
    movl %eax,%edx
    callq Lstore
    callq LstageSwitch
    BEGIN
    movq %rax,%rcx
    END
    movl %edx,%eax
    callq Lload
    popq %r12
    popq %rax
    cmpl $6,%eax
    je 1f
    // Take exits when exhausted. Skip links to the filter's next item.
    BEGIN
    testq %rax,%rax
    .byte 0x0f,0x8e
    END
    callq Lhole
    leaq 8(%rsp),%rdi
    callq LarmLink
    callq LwindowAdvance
    jmp 2f
1:  BEGIN
    testq %rax,%rax
    .byte 0x0f,0x8e
    END
    callq Lhole
    pushq %rax
    callq LwindowAdvance
    callq Ljump
    leaq 8(%rsp),%rdi
    callq LarmLink
    popq %rax
    callq Lbind
2:  BEGIN
    movq %rcx,%rax
    END
    jmp Lstage
LwindowAdvance:
    BEGIN
    decq %rax
    END
    movl NSLOTS(%rbp),%eax
    decl %eax
    jmp Lstore

LfoldStage:
    // The initializer belongs to the caller, not to the worker. Permit
    // its synchronous helpers while forbidding task transfer or escape.
    testl $PIPE_CONTROLS,64(%rsp)
    jz 1f
    testl $RX_CHUNK,FEATURES(%r13)
    jz 1f
    movl FEATURES(%r13),%eax
    andl $(RX_CHUNK|RX_LOCKED),%eax
    pushq %rax
    andl $~RX_CHUNK,FEATURES(%r13)
    orl $RX_LOCKED,FEATURES(%r13)
    callq Lexpr
    popq %rax
    andl $~(RX_CHUNK|RX_LOCKED),FEATURES(%r13)
    orl %eax,FEATURES(%r13)
    jmp 2f
1:  callq Lexpr
2:
    cmpl $TY_FLOAT,%r12d
    ja _rx_reject
    leal 2(%rbx),%eax
    callq Lstore
    callq LstageSwitch
    REQUIRE(TOK_COMMA)
    REQUIRE(TOK_LPAREN)
    leal 2(%rbx),%eax
    callq LstageBinding
    REQUIRE(TOK_COMMA)
    movq 8(%r14),%rdx
    cmpq (8-2*STEP)(%r14),%rdx
    je _rx_reject
    movq %r12,8(%rsp)
    movl (%rsp),%r12d
    callq LstagePrivate
    callq LstageBinding
    callq Lstore
    REQUIRE(TOK_RPAREN)
    REQUIRE(TOK_FAT_ARROW)
    // A fold lambda nested in a stage has its own capture boundary.
    pushq STAGE_DEPTH(%rbp)
    testl $PIPE_WINDOW,72(%rsp)
    jnz 2f
    cmpl $0,STAGE_DEPTH(%rbp)
    je 1f
2:
    incl STAGE_DEPTH(%rbp)
1:
    callq Lexpr
    popq STAGE_DEPTH(%rbp)
    REQUIRE(TOK_RPAREN)
    addq $8,%rsp
    popq %rax
    callq Lconvert
    movq 64(%rsp),%rax
    movq %rax,LIVE(%rbp)
    jmp LreduceStore
LstageBinding:
    movq 8(%r14),%rdx
    REQUIRE(TOK_IDENT)
    jmp LpipelineBinding

// Use a separate seen bit instead of a numeric sentinel. The first
// surviving item initializes the accumulator and empty inputs return zero.
LextremeStage:
    REQUIRE(TOK_RPAREN)
    callq LstagePrivate
    movl %eax,%edx
    BEGIN
    xorl %eax,%eax
    END
    callq Lstore
    callq LstageSwitch
    BEGIN
    movq %rax,%rcx
    END
    movl %edx,%eax
    callq Lload
    BEGIN
    testq %rax,%rax
    .byte 0x0f,0x85
    END
    callq Lhole
    pushq %rax
    BEGIN
    incq %rax
    END
    movl NSLOTS(%rbp),%eax
    decl %eax
    callq Lstore
    BEGIN
    movq %rcx,%rax
    END
    callq Ljump
    xchgq %rax,(%rsp)
    callq Lbind
    leal 2(%rbx),%eax
    callq Lload
    cmpl $TY_FLOAT,8(%rsp)
    je 3f
    cmpl $9,16(%rsp)
    jne 1f
    BEGIN
    cmpq %rax,%rcx
    cmovlq %rcx,%rax
    END
    jmp 5f
1:  BEGIN
    cmpq %rax,%rcx
    cmovgq %rcx,%rax
    END
    jmp 5f
3:  BEGIN
    movq %rax,%xmm0
    movq %rcx,%xmm1
    END
    cmpl $9,16(%rsp)
    jne 4f
    BEGIN
    minsd %xmm1,%xmm0
    END
    jmp 6f
4:  BEGIN
    maxsd %xmm1,%xmm0
    END
6:  BEGIN
    movq %xmm0,%rax
    END
5:  popq %rax
    callq Lbind
    popq %r12
    addq $8,%rsp
    jmp LreduceStore
