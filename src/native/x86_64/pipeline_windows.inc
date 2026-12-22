// Leading zip(other) and batch(width) consume one more expression before
// the fused loop. The source tag is negative, with the first private slot
// in byte 0 and the two buffer types in bytes 1 and 2 (zero for a batch).
// Slots hold the source and either the second source or width and offset.
// No descriptor, pair or payload is allocated on the generated path.
LprepareWindow:
    cmpl $TOK_PIPE,(%r14)
    jne 9f
    cmpl $TOK_IDENT,STEP(%r14)
    jne 9f
    movq (STEP+8)(%r14),%rdx
    cmpl $0x0070697a,(%rdx)       // zip
    je 1f
    movabsq $0x6863746162,%rax    // batch
    cmpq %rax,(%rdx)
    jne 9f
1:  addq $(2*STEP),%r14
    REQUIRE(TOK_LPAREN)
    callq LstagePrivate
    shll $8,%r12d
    orl %eax,%r12d
    orl $0x80000000,%r12d
    callq Lstore
    callq LstagePrivate
    movl FEATURES(%r13),%eax
    andl $RX_LOCKED,%eax
    pushq %rax
    orl $RX_LOCKED,FEATURES(%r13)
    pushq %r12
    cmpb $122,(%rdx)
    je LzipSource
    callq LstagePrivate
    callq LconfigInteger
    REQUIRE(TOK_RPAREN)
    popq %r12
    movzbl %r12b,%eax
    incl %eax
    callq Lstore
    BEGIN
    movq %rax,%rcx
    END
    movzbl %r12b,%eax
    pushq %r12
    callq Lload
    popq %r12
    callq LwindowLive
    // ceil(len / width), without len + width - 1 overflow.
    BEGIN
    movq (%rax),%rax
    testq %rcx,%rcx
    jle 1f
    testq %rax,%rax
    jz 2f
    decq %rax
    xorl %edx,%edx
    divq %rcx
    incq %rax
    jmp 2f
1:  xorl %eax,%eax
2:
    END
    jmp LwindowBound
9:  andl $~RX_LOCAL,FEATURES(%r13)
    retq
LzipSource:
    callq Lexpr
    REQUIRE(TOK_RPAREN)
    andl $~TY_CONST,%r12d
    callq LpipelineValidateBuffer
    shll $16,%r12d
    orl %r12d,(%rsp)
    movzbl (%rsp),%eax
    incl %eax
    callq Lstore
    BEGIN
    movq (%rax),%rcx
    END
    movzbl (%rsp),%eax
    callq Lload
    popq %r12
    callq LwindowLive
    BEGIN
    movq (%rax),%rax
    cmpq %rcx,%rax
    cmovaq %rcx,%rax
    END
LwindowBound:
    movslq %r12d,%r12
    popq %rax
    andl $~RX_LOCKED,FEATURES(%r13)
    orl %eax,FEATURES(%r13)
    retq
LwindowLive:
    testl $RX_TRACK,FEATURES(%r13)
    jz 1f
    BEGIN
    LIVE_SPAN(%rax)
    END
1:  retq

LwindowPlan:
    testl $PIPE_PAR,%esi
    jnz _rx_reject
    orl $PIPE_WINDOW,%esi
    xorl %eax,%eax
    jmp LpipelineStart
LwindowIndex:
    movq %rdx,%r12
    jmp LpipelineStages
LwindowMap:
    testl %eax,%eax                // map must follow immediately
    jnz _rx_reject
    pushq $0                       // ordinary map result
    pushq %r12
    testl $0xff0000,%r12d
    jz LbatchMap
    REQUIRE(TOK_LPAREN)
    movzbl (%rsp),%eax
    movzbl 1(%rsp),%edx
    callq LwindowElement
    movq 8(%r14),%rax
    REQUIRE(TOK_IDENT)
    callq LpipelineParameter
    callq Lstore
    REQUIRE(TOK_COMMA)
    movq 8(%r14),%rax
    REQUIRE(TOK_IDENT)
    cmpq (8-3*STEP)(%r14),%rax
    je _rx_reject
    movl %ebx,%eax
    callq Lload
    movzbl (%rsp),%eax
    incl %eax
    movzbl 2(%rsp),%edx
    callq LwindowElement
    movq -8(%r14),%rax
    callq LpipelineParameter
    callq Lstore
    REQUIRE(TOK_RPAREN)
    REQUIRE(TOK_FAT_ARROW)
    jmp LpipelineLambdaBody

LbatchMap:
    movq 8(%r14),%rax
    REQUIRE(TOK_IDENT)
    REQUIRE(TOK_FAT_ARROW)
    // Only the scalar length occupies the named row. The negative type
    // tag prohibits treating it as a value, capture, or writable binding.
    // Keep the owning stage depth in bits 16..30, so another pipeline
    // lambda in this same compiler frame cannot capture the window.
    movl STAGE_DEPTH(%rbp),%ecx
    incl %ecx
    shll $16,%ecx
    orl %ecx,%r12d
    callq LpipelineParameter
    movq %rax,%rdx
    xchgq %rdx,(%rsp)
    movzbl %dl,%eax
    pushq %rax
    BEGIN
    movq %rax,%rcx
    END
    incl %eax
    callq Lload
    // The trip count ensures i * width < len even for INT64_MAX width.
    BEGIN
    imulq %rax,%rcx
    movq %rax,%rdx
    movq %rcx,%rax
    END
    movl (%rsp),%eax
    addl $2,%eax
    callq Lstore
    popq %rax
    callq Lload
    callq LwindowLive
    BEGIN
    movq (%rax),%rax
    subq %rcx,%rax
    cmpq %rdx,%rax
    cmovaq %rdx,%rax
    END
    movl (%rsp),%eax
    callq Lstore
    jmp LpipelineLambdaBody

LbatchScope:
    movl SLOTS+TYPE(%rbp,%rdx),%edx
    shrl $16,%edx
    andl $0x7fff,%edx
    cmpl STAGE_DEPTH(%rbp),%edx
    jne _rx_reject
    retq
LbatchLength:
    callq LbatchScope
    addq $(2*STEP),%r14
    xorl %r12d,%r12d
    jmp LloadSlot
LbatchIndex:
    callq LbatchScope
    REQUIRE(TOK_LBRACKET)
    pushq %rcx
    pushq %rax
    callq LboundExpr
    REQUIRE(TOK_RBRACKET)
    BEGIN
    movq %rax,%rcx
    END
    popq %rax
    callq LloadSlot
    BEGIN
    movq %rax,%rdx
    END
    movzbl (%rsp),%eax
    addl $2,%eax
    callq Lload
    // Check before adding the base. A negative or oversized relative
    // index must never address a neighbouring window, even on overflow.
    BEGIN
    cmpq %rdx,%rcx
    leaq (%rax,%rcx),%rax
    movq $-1,%rcx
    cmovaeq %rcx,%rax
    END
    popq %rcx
    movzbl %cl,%eax
    movzbl %ch,%edx
LwindowElement:
    // eax = source slot, edx = buffer type, generated rax = global index.
    pushq %rdx
    BEGIN
    movq %rax,%rcx
    END
    callq Lload
    callq LwindowLive
    BEGIN
    pushq %rax
    movq %rcx,%rax
    END
    popq %rax
    callq LindexType
    callq LcheckedAddress
    jmp LreadElement
