// Runtime calls use Darwin's ABI. The generated stack may contain an odd
// number of operands, so realign it temporarily. r13 is the task list.
LhostCall:
    callq LhostTarget
LhostSequence:
    BEGIN
    pushq %r9
    pushq %r10
    pushq %r11
    movq %rsp,%r11
    andq $-16,%rsp
    subq $16,%rsp
    movq %r11,(%rsp)
    callq *%rax
    movq (%rsp),%rsp
    popq %r11
    popq %r10
    popq %r9
    END
    retq
Lspawn:
    GUARD
    cmpl $TOK_LBRACE,(%r14)
    je LspawnBlock
    movl $2,%eax
    jmp Lcall

// A block is an anonymous function with a snapshot of its environment.
// Synthesize its parameter list on the compiler stack. As on ARM64,
// non-shareable references transfer ownership, and the limit is four.
#define CAPTURE_LIMIT 4
#define CAPTURE_FRAME (FN_SIZE + CAPTURE_LIMIT*2*STEP)
LspawnBlock:
    pushq %rbx
    subq $CAPTURE_FRAME,%rsp
    movq %rsp,%rbx
    movq %rsp,%rdi
    movl $(CAPTURE_FRAME/8),%ecx
    xorl %eax,%eax
    rep stosq
    // A synthetic body shares its enclosing concrete type environment.
    movq TYPE_PARAMS(%rbp),%rax
    testq %rax,%rax
    jz 1f
    movq %rax,F_TPARAMS(%rbx)
    movq %rbx,F_EXPLICIT(%rbx)
    leaq SUBSTITUTIONS(%rbp),%rsi
    leaq F_BOUND(%rbx),%rdi
    movl $PARAM_LIMIT,%ecx
    rep movsl
1:  movq %r14,F_BODY(%rbx)
    movl $-1,F_RETURN(%rbx)
    leaq FN_SIZE(%rbx),%rax
    movq %rax,F_PARAMS(%rbx)
    xorl %r8d,%r8d
    xorl %r9d,%r9d
LcaptureScan:
    movl (%r14),%eax
    testl %eax,%eax
    jz _rx_reject
    NEXT
    cmpl $TOK_LBRACE,%eax
    jne 1f
    incl %r8d
    jmp LcaptureScan
1:  cmpl $TOK_RBRACE,%eax
    jne 2f
    decl %r8d
    jnz LcaptureScan
    callq Lmaterialize
    callq LemitTask
    callq LdropArgs
    addq $CAPTURE_FRAME,%rsp
    popq %rbx
    jmp LtaskResult
2:  cmpl $TOK_IDENT,%eax
    jne LcaptureScan
    cmpl $TOK_KW_MUT,(-2*STEP)(%r14)
    je LcaptureScan
    cmpl $TOK_KW_LET,(-2*STEP)(%r14)
    je LcaptureScan
    cmpl $TOK_DOT,(-2*STEP)(%r14)
    je LcaptureScan
    cmpl $TOK_LPAREN,(%r14)
    je LcaptureScan
    cmpl $TOK_COLON,(%r14)
    je LcaptureScan
    movq -8(%r14),%rax
    callq Llookup
    testl %eax,%eax
    js LcaptureScan
    btsq %rax,%r9
    jc LcaptureScan
    callq Lload
    testl $TASK_TYPE,%r12d
    jnz _rx_reject
    movzwl F_COUNT(%rbx),%ecx
    cmpl $CAPTURE_LIMIT,%ecx
    jae _rx_reject
    movl %r12d,%eax
    callq LmakeReadonly
    cmpl %r12d,%eax
    je 4f
    btsw %cx,F_MUT(%rbx)
    leaq -STEP(%r14),%rdx
    callq LmoveBare
    movzwl F_COUNT(%rbx),%ecx
4:  movw %r12w,F_ACTUAL(%rbx,%rcx,2)
    testl $TY_CONST,%r12d
    jz 3f
    btsw %cx,F_READONLY(%rbx)
3:  incw F_COUNT(%rbx)
    shll $5,%ecx
    movq -8(%r14),%rax
    movq %rax,FN_SIZE+8(%rbx,%rcx)
    movl $TOK_COMMA,FN_SIZE+STEP(%rbx,%rcx)
    BEGIN
    pushq %rax
    END
    jmp LcaptureScan
LstartTask:
    callq LemitTask
    jmp LpopArgs
// Starting work inside a reclaimable lexical region would let another
// thread retain its backing store. A scope instead waits before exiting.
LallowConcurrent:
    // A future launch primitive must opt in before the first reservation.
    testl $RX_MAY_FORK,FEATURES(%r13)
    jz _rx_reject
    testl $(RX_LEASE|RX_TRACK|RX_CHUNK|RX_LOCKED),FEATURES(%r13)
    jnz _rx_reject
    movq REGIONS(%rbp),%rcx
    testq %rcx,%rcx
    jz 1f
    cmpl $TOK_KW_SCOPE,REG_KIND(%rcx)
    jne _rx_reject
1:  orl $RX_TASKS,FEATURES(%r13)
    retq
LemitTask:
    callq LallowConcurrent
    andl $~RX_LOCAL,FEATURES(%r13)
    orl $2,FEATURES(%r13)
    BEGIN
    .byte 0x48,0x8d,0x3d
    END
    movq F_ENTRY(%rbx),%rax
    callq Lback
    BEGIN
    movq %rsp,%rdx
    movq %r9,%rcx
    .byte 0xbe
    END
    movzwl F_COUNT(%rbx),%eax
    EMIT32
    leaq _rx_spawn(%rip),%rax
    callq LhostCall
    BEGIN
    testq %rax,%rax
    jnz 1f
    movq %r11,%rsp
    movq $-1,%rdx
    retq
1:  movq %r13,(%rax)
    movq %rax,%r13
    END
    retq
// An explicitly task-typed parameter borrows a named handle as-is.
LtaskOperand:
    cmpl $TOK_IDENT,(%r14)
    jne Lexpr
    cmpl $TOK_COMMA,STEP(%r14)
    je 1f
    cmpl $TOK_RPAREN,STEP(%r14)
    jne Lexpr
1:  movq 8(%r14),%rax
    NEXT
    callq Llookup
    testl %eax,%eax
    js LmissingLocal
    jmp Lload

// Keep the handle sequence in place. Unlike the padded ARM stack,
// each generated push already occupies exactly one pointer slot.
LtaskRace:
    movl $1,%eax
    jmp LtaskSet
LtaskAll:
    xorl %eax,%eax
LtaskSet:
    pushq %rbx
    pushq %rax
    pushq $TY_INT
    xorl %ebx,%ebx
    NEXT
    NEXT
LsetArg:
    cmpl $TOK_RPAREN,(%r14)
    je LsetCall
    cmpl $256,%ebx
    jae _rx_reject
    callq LtaskOperand
3:  testl $TASK_TYPE,%r12d
    jz _rx_reject
    cmpl $0,8(%rsp)
    je 5f
    andl $~TASK_TYPE,%r12d
    testl %ebx,%ebx
    jnz 4f
    movl %r12d,(%rsp)
4:  cmpl %r12d,(%rsp)
    jne _rx_reject
5:  BEGIN
    pushq %rax
    END
    incl %ebx
    cmpl $TOK_COMMA,(%r14)
    jne LsetCall
    NEXT
    jmp LsetArg
LsetCall:
    REQUIRE(TOK_RPAREN)
    popq %r12
    popq %rdx
    testl %ebx,%ebx
    jnz 1f
    popq %rbx
    xorl %eax,%eax
    jmp Lint
1:  BEGIN
    movq %rsp,%rdi
    movq %r13,%rsi
    .byte 0xba
    END
    movl %ebx,%eax
    EMIT32
    BEGIN
    .byte 0xb9
    END
    movl %edx,%eax
    EMIT32
    leaq _rx_wait_many(%rip),%rax
    callq LhostCall
    callq LcheckHostFault
    BEGIN
    .byte 0x48,0x81,0xc4
    END
    leal (,%rbx,8),%eax
    EMIT32
    popq %rbx
    retq
LwaitTask:
    BEGIN
    movq %rax,%rdi
    movq %r13,%rsi
    END
    leaq _rx_wait(%rip),%rax
    callq LhostCall
    subl $TASK_TYPE,%r12d
LcheckHostFault:
    BEGIN
    testq %rdx,%rdx
    jz 1f
    movq %r11,%rsp
    retq
1:
    END
    retq
