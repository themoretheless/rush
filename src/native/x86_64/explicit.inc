// Explicit function arguments are part of the specialization key, even
// for a zero-argument function. Keep the original signature immutable.
// A bare pipeline call may instead be followed by a comparison.
LangleCall:
    GUARD
    movq %r14,%rdi
    xorl %ecx,%ecx
1:  movl (%rdi),%esi
    addq $STEP,%rdi
    cmpl $TOK_LT,%esi
    jne 2f
    incl %ecx
    jmp 1b
2:  cmpl $TOK_SHR,%esi
    jne 3f
    decl %ecx
    jmp 4f
3:  cmpl $TOK_GT,%esi
    je 4f
    cmpl $TOK_IDENT,%esi
    je 1b
    cmpl $TOK_KW_DYN,%esi
    je 1b
    cmpl $TOK_KW_FN,%esi
    je 1b
    cmpl $TOK_LPAREN,%esi
    je 1b
    cmpl $TOK_RPAREN,%esi
    je 1b
    cmpl $TOK_ARROW,%esi
    je 1b
    cmpl $TOK_COMMA,%esi
    je 1b
    cmpl $TOK_LBRACKET,%esi
    je 1b
    cmpl $TOK_RBRACKET,%esi
    je 1b
    cmpl $TK_INT_CAST,%esi
    jb 9f
    cmpl $TK_READONLY,%esi
    jbe 1b
    jmp 9f
4:  decl %ecx
    jg 1b
    js 9f
    cmpl $TOK_LPAREN,(%rdi)
    je 5f
9:  clc
    retq
5:  xorl %r8d,%r8d
    callq LfindCallable
    testq %rax,%rax
    jz _rx_reject
    movq %rax,%rbx
    cmpq $0,F_TPARAMS(%rbx)
    je _rx_reject
    pushq %r12
    subq $(4*PARAM_LIMIT),%rsp
    movq %rsp,%rdi
    movl $PARAM_LIMIT,%ecx
    movl $-1,%eax
    rep stosl
    NEXT
    xorl %r12d,%r12d
1:  callq Ltype
    cmpl $(TYPE_LIMIT-1),%eax
    ja _rx_reject
    movl %eax,(%rsp,%r12,4)
    incl %r12d
    cmpl F_NPARAMS(%rbx),%r12d
    je 2f
    cmpl $PARAM_LIMIT,%r12d
    jae _rx_reject
    REQUIRE(TOK_COMMA)
    jmp 1b
2:  callq LcloseTypeArgs
    REQUIRE(TOK_LPAREN)
    movl NFNS(%r13),%eax
    imull $FN_SIZE,%eax,%eax
    leaq FUNCTIONS(%r13,%rax),%rdx
    movq %rbx,%rax
3:  addq $FN_SIZE,%rax
    cmpq %rdx,%rax
    jae 5f
    cmpq %rbx,F_EXPLICIT(%rax)
    jne 3b
    leaq F_BOUND(%rax),%rdi
    movq %rsp,%rsi
    movl $PARAM_LIMIT,%ecx
    repe cmpsl
    jne 3b
    movq %rax,%rbx
    jmp 8f
5:  pushq %rax
    callq LreserveFunction
    popq %rax
    movq %rbx,%rsi
    movq %rax,%rdi
    movl $(FN_SIZE/8),%ecx
    rep movsq
    movq %rbx,F_EXPLICIT(%rax)
    movq %rax,%rbx
    movq $0,F_ENTRY(%rbx)
    movq $0,F_NEXT(%rbx)
    movl F_DECLARED(%rbx),%eax
    movl %eax,F_RETURN(%rbx)
    leaq F_BOUND(%rbx),%rdi
    movq %rsp,%rsi
    movl $PARAM_LIMIT,%ecx
    rep movsl
    pushq %rbp
    pushq %r14
    subq $FRAME_SIZE,%rsp
    movq %rsp,%rbp
    callq Lframe
    callq LspecializeTypes
    movq F_PARAMS(%rbx),%r14
    xorl %ecx,%ecx
6:  cmpw F_COUNT(%rbx),%cx
    je 7f
    cmpl $TOK_KW_MUT,(%r14)
    jne 1f
    NEXT
1:  REQUIRE(TOK_IDENT)
    callq Lannotation
    andl $~(TY_CONST|TASK_TYPE),%eax
    movw %ax,F_TYPES(%rbx,%rcx,2)
    cmpl $TOK_EQ,(%r14)
    jne 2f
    movq 8(%r14),%r14
2:  incl %ecx
    cmpl $TOK_COMMA,(%r14)
    jne 6b
    NEXT
    jmp 6b
7:  addq $FRAME_SIZE,%rsp
    popq %r14
    popq %rbp
8:  addq $(4*PARAM_LIMIT),%rsp
    popq %r12
    stc
    retq
