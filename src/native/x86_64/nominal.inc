// Eight canonical arguments are sufficient for a record. A full key
// distinguishes families whose first two arguments happen to coincide.
LnominalArguments:
    GUARD
    REQUIRE(TOK_LT)
    pushq %rdi
    subq $32,%rsp
    xorl %ecx,%ecx
1:  pushq %rcx
    callq Ltype
    popq %rcx
    movl %eax,(%rsp,%rcx,4)
    incl %ecx
    cmpl $TOK_COMMA,(%r14)
    jne 2f
    cmpl $8,%ecx
    jae _rx_reject
    NEXT
    jmp 1b
2:  callq LcloseTypeArgs
    movq %rsp,%rdx
    movq 32(%rsp),%rsi
    callq LinternNominal
    addq $40,%rsp
    retq

// rsi = family, rdx = keys, ecx = arity, eax = type, rdi = descriptor.
LinternNominal:
    GUARD
    leaq STRUCTS(%r13),%rdi
    xorl %eax,%eax
1:  cmpl NSTRUCTS(%r13),%eax
    jae LnewNominal
    cmpq %rsi,(%rdi)
    jne 3f
    cmpl %ecx,ST_ARITY(%rdi)
    jne _rx_reject
    xorl %r8d,%r8d
2:  movl (%rdx,%r8,4),%r9d
    cmpl %r9d,ST_ARGS(%rdi,%r8,4)
    jne 3f
    incl %r8d
    cmpl %ecx,%r8d
    jb 2b
    addl $TY_STRUCT_BASE,%eax
    retq
3:  incl %eax
    addq $STRUCT_SIZE,%rdi
    jmp 1b

LnewNominal:
    cmpl $STRUCT_LIMIT,%eax
    jae _rx_reject
    incl NSTRUCTS(%r13)
    addl $TY_STRUCT_BASE,%eax
    movq %rsi,(%rdi)
    movl %ecx,ST_ARITY(%rdi)
    movq $-1,ST_END(%rdi)
    pushq %rax
    pushq %rdi
    pushq %r14
    pushq %rbx
    pushq %rbp
    movq %rdi,%rbx
    movq 8(%rsi),%r14
    cmpl $TK_READONLY,(%r14)
    jne 1f
    movl $1,ST_READONLY(%rbx)
    NEXT
1:  addq $(3*STEP),%r14
    movq %r14,%rsi
    xorl %r8d,%r8d
2:  REQUIRE(TOK_IDENT)
    movl (%rdx,%r8,4),%eax
    movl %eax,ST_ARGS(%rbx,%r8,4)
    cmpl $2,%r8d
    jae 3f
    movl %eax,ST_END(%rbx,%r8,4)
3:  andl $~(TY_CONST|TASK_TYPE),%eax
    cmpl $PARAM_BASE,%eax
    jb 4f
    cmpl $EN_BASE,%eax
    jb 6f
4:  cmpl $ARRAY_BASE,%eax
    jb 5f
    subl $ARRAY_BASE,%eax
5:  subl $TY_STRUCT_BASE,%eax
    cmpl NSTRUCTS(%r13),%eax
    jae 7f
    imull $STRUCT_SIZE,%eax,%eax
    cmpl $0,STRUCTS+ST_ABSTRACT(%r13,%rax)
    je 7f
6:  movl $1,ST_ABSTRACT(%rbx)
7:  incl %r8d
    cmpl %ecx,%r8d
    je 8f
    REQUIRE(TOK_COMMA)
    jmp 2b
8:  REQUIRE(TOK_GT)
    cmpl $0,ST_ABSTRACT(%rbx)
    jne 9f
    subq $FRAME_SIZE,%rsp
    movq %rsp,%rbp
    pushq %rcx
    pushq %r12
    callq Lframe
    popq %r12
    popq %rcx
    movq %rsi,TYPE_PARAMS(%rbp)
    leaq ST_ARGS(%rbx),%rsi
    leaq SUBSTITUTIONS(%rbp),%rdi
    rep movsl
    callq LcheckTraitBounds
    callq LreadStructFields
    addq $FRAME_SIZE,%rsp
9:  popq %rbp
    popq %rbx
    popq %r14
    popq %rdi
    popq %rax
    retq

LunifyNominal:
    movq (%rdi),%rax
    cmpq (%rsi),%rax
    jne _rx_reject
    subq STD_WORK(%r13),%rax
    subq $STD_FAMILIES,%rax
    cmpq $(STD_FAMILY_LIMIT*16),%rax
    jae _rx_reject
    movl ST_ARITY(%rdi),%ecx
    cmpl ST_ARITY(%rsi),%ecx
    jne _rx_reject
1:  decl %ecx
    js 2f
    movl ST_ARGS(%rdi,%rcx,4),%eax
    movl ST_ARGS(%rsi,%rcx,4),%edx
    callq LunifyChild
    jmp 1b
2:  retq
