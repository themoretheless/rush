// Type variables live only in signatures. The active compiler frame owns
// substitutions; nested specialization never changes the caller's bindings.
LtypeParams:
    cmpq $0,OWNER(%r13)
    jne _rx_reject
LtypeParamList:
    NEXT
    movq %r14,F_TPARAMS(%rbx)
    movq %r14,TYPE_PARAMS(%rbp)
    xorl %ecx,%ecx
1:  cmpl $PARAM_LIMIT,%ecx
    jae _rx_reject
    movq 8(%r14),%rdx
    REQUIRE(TOK_IDENT)
    movq F_TPARAMS(%rbx),%rdi
2:  leaq STEP(%rdi),%rax
    cmpq %r14,%rax
    je 3f
    cmpq 8(%rdi),%rdx
    je _rx_reject
    addq $(STEP*2),%rdi
    jmp 2b
3:  leal PARAM_BASE(%rcx),%eax
    movl %eax,SUBSTITUTIONS(%rbp,%rcx,4)
    incl %ecx
    cmpl $TOK_COMMA,(%r14)
    jne 4f
    NEXT
    jmp 1b
4:  REQUIRE(TOK_GT)
    movl %ecx,F_NPARAMS(%rbx)
    retq

// rdx = interned name. Miss preserves the name for nominal type lookup.
LgenericType:
    callq LgenericName
    jnc LtypeAlias
    cmpl $TOK_COLON,(%r14)
    jne 4f
    cmpl $TOK_COLON,STEP(%r14)
    je LassociatedType
4:  retq

LgenericName:
    movq TYPE_PARAMS(%rbp),%rdi
    testq %rdi,%rdi
    jz 2f
    xorl %ecx,%ecx
1:  cmpq 8(%rdi),%rdx
    je 3f
    cmpl $TOK_COMMA,STEP(%rdi)
    jne 2f
    incl %ecx
    addq $(STEP*2),%rdi
    jmp 1b
2:  clc
    retq
3:  movl SUBSTITUTIONS(%rbp,%rcx,4),%eax
    stc
    retq

LspecializeTypes:
    movq F_TPARAMS(%rbx),%rax
    movq %rax,TYPE_PARAMS(%rbp)
    leaq SUBSTITUTIONS(%rbp),%rdi
    cmpq $0,F_EXPLICIT(%rbx)
    je 8f
    leaq F_BOUND(%rbx),%rsi
    movl $PARAM_LIMIT,%ecx
    rep movsl
    jmp 5f
8:
    movl $PARAM_LIMIT,%ecx
    movl $-1,%eax
    rep stosl
    xorl %ecx,%ecx
1:  cmpw F_COUNT(%rbx),%cx
    je 3f
    btw %cx,F_TYPED(%rbx)
    jnc 2f
    movzwl F_TYPES(%rbx,%rcx,2),%eax
    movzwl F_ACTUAL(%rbx,%rcx,2),%edx
    pushq %rcx
    callq Lunify
    popq %rcx
2:  incl %ecx
    jmp 1b
3:  movl F_NPARAMS(%rbx),%ecx
4:  decl %ecx
    js 5f
    cmpl $-1,SUBSTITUTIONS(%rbp,%rcx,4)
    je _rx_reject
    jmp 4b
5:  callq LcheckTraitBounds
    movq F_RESULT_TOKEN(%rbx),%r14
    testq %r14,%r14
    jz 6f
    callq Ltype
    movl %eax,F_RETURN(%rbx)
6:  retq

// eax = signature, edx = concrete argument. Only structural types
// recurse. Nominal structures must match by identity.
Lunify:
    GUARD
    cmpl %eax,%edx
    je 9f
    movl %eax,%ecx
    xorl %edx,%ecx
    testl $TASK_TYPE,%ecx
    jnz _rx_reject
    andl $~TASK_TYPE,%eax
    andl $~TASK_TYPE,%edx
    cmpl $PARAM_BASE,%eax
    jae 7f
    cmpl $ARRAY_BASE,%eax
    jb 2f
    subl $ARRAY_BASE,%eax
    subl $ARRAY_BASE,%edx
    cmpl $(PARAM_BASE-ARRAY_BASE),%edx
    jae _rx_reject
    jmp Lunify
7:
    cmpl $EN_BASE,%eax
    jae LunifyEnum
    cmpl $(PARAM_BASE+PARAM_LIMIT),%eax
    jb 8f
    subl $ARRAY_BASE,%edx
    cmpl $(TY_STRUCT_BASE+STRUCT_LIMIT),%edx
    jae _rx_reject
    subl $PARAM_LIMIT,%eax
8:
    subl $PARAM_BASE,%eax
    cmpl F_NPARAMS(%rbx),%eax
    jae _rx_reject
    cmpl $-1,%edx
    je _rx_reject
    leaq SUBSTITUTIONS(%rbp,%rax,4),%rdi
    cmpl $-1,(%rdi)
    je 1f
    cmpl %edx,(%rdi)
    jne _rx_reject
1:  movl %edx,(%rdi)
9:  retq
2:  subl $TY_STRUCT_BASE,%eax
    subl $TY_STRUCT_BASE,%edx
    cmpl NSTRUCTS(%r13),%eax
    jae _rx_reject
    cmpl NSTRUCTS(%r13),%edx
    jae _rx_reject
    imull $STRUCT_SIZE,%eax,%eax
    imull $STRUCT_SIZE,%edx,%edx
    leaq STRUCTS(%r13,%rax),%rdi
    leaq STRUCTS(%r13,%rdx),%rsi
    cmpl $0,ST_KIND(%rdi)
    je LunifyNominal
    cmpl $TOK_KW_DYN,ST_KIND(%rdi)
    je _rx_reject
    movq ST_COUNT(%rdi),%rcx
    cmpq ST_COUNT(%rsi),%rcx
    jne _rx_reject
    movl %ecx,%ecx
    shll $4,%ecx
3:  subl $16,%ecx
    js 9b
    movq ST_FIELDS(%rdi,%rcx),%rax
    cmpq ST_FIELDS(%rsi,%rcx),%rax
    jne _rx_reject
    movl ST_FIELDS+8(%rdi,%rcx),%eax
    movl ST_FIELDS+8(%rsi,%rcx),%edx
    callq LunifyChild
    jmp 3b
LunifyEnum:
    subl $EN_BASE,%eax
    subl $EN_BASE,%edx
    cmpl NENUMS(%r13),%eax
    jae _rx_reject
    cmpl NENUMS(%r13),%edx
    jae _rx_reject
    imull $EN_SIZE,%eax,%eax
    imull $EN_SIZE,%edx,%edx
    leaq ENUMS(%r13,%rax),%rdi
    leaq ENUMS(%r13,%rdx),%rsi
    movq EN_NAME(%rdi),%rax
    cmpq EN_NAME(%rsi),%rax
    jne _rx_reject
    movl EN_ARITY(%rdi),%ecx
1:  decl %ecx
    js 2f
    movl EN_ARG0(%rdi,%rcx,4),%eax
    movl EN_ARG0(%rsi,%rcx,4),%edx
    callq LunifyChild
    jmp 1b
2:  retq
LunifyChild:
    pushq %rcx
    pushq %rdi
    pushq %rsi
    callq Lunify
    popq %rsi
    popq %rdi
    popq %rcx
    retq
