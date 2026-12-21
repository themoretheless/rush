// Trait declarations reuse the method index. Their receiver is a hidden
// nominal ID with no user-addressable fields. Its private key points to the
// trait row, so no source spelling can construct one as a struct literal.
LtraitBegin:
    movq %r14,IMPL(%r13)
    NEXT
    movq 8(%r14),%rdx
    REQUIRE(TOK_IDENT)
    callq LtraitLookup
    testq %rdi,%rdi
    jnz _rx_reject
    callq LstructByName
    testl %eax,%eax
    jnz _rx_reject
    movl TR_COUNT(%r13),%eax
    cmpl $TR_LIMIT,%eax
    jae _rx_reject
    incl TR_COUNT(%r13)
    imull $TR_SIZE,%eax,%eax
    leaq TR_TABLE(%r13,%rax),%rdi
    movq %rdi,TR_ACTIVE(%r13)
    movq %rdx,TR_NAME(%rdi)
    movl NFNS(%r13),%eax
    movl %eax,TR_FIRST(%rdi)
    movl NSTRUCTS(%r13),%eax
    cmpl $STRUCT_LIMIT,%eax
    jae _rx_reject
    incl NSTRUCTS(%r13)
    imull $STRUCT_SIZE,%eax,%ecx
    leaq STRUCTS(%r13,%rcx),%rcx
    movq %rdi,(%rcx)
    movl $TOK_KW_DYN,ST_KIND(%rcx)
    addl $TY_STRUCT_BASE,%eax
    movl %eax,TR_TYPE(%rdi)
    movl %eax,OWNER(%r13)
    cmpl $TOK_LT,(%r14)
    jne 1f
    GUARD
    subq $FN_SIZE,%rsp
    movq %rsp,%rbx
    callq LtypeParamList
    movq TR_ACTIVE(%r13),%rdi
    movl F_NPARAMS(%rbx),%eax
    cmpl $TR_ARG_LIMIT,%eax
    ja _rx_reject
    movl %eax,TR_ARITY(%rdi)
    movq F_TPARAMS(%rbx),%rax
    movq %rax,TR_PARAM(%rdi)
    movq $0,TYPE_PARAMS(%rbp)
    addq $FN_SIZE,%rsp
1:  REQUIRE(TOK_LBRACE)
    jmp LscanFn

LtraitImpl:
    movq 8(%r14),%rdx
    REQUIRE(TOK_IDENT)
    callq LtraitLookup
    testq %rdi,%rdi
    jz _rx_reject
    pushq %rdi
    pushq $-1
    cmpl $0,TR_ARITY(%rdi)
    je 1f
    REQUIRE(TOK_LT)
    xorl %ecx,%ecx
2:  callq Ltype
    callq LtraitKeyType
    movb %al,(%rsp,%rcx)
    incl %ecx
    movq 8(%rsp),%rdi
    cmpl TR_ARITY(%rdi),%ecx
    je 3f
    REQUIRE(TOK_COMMA)
    jmp 2b
3:  REQUIRE(TOK_GT)
1:  REQUIRE(TOK_KW_FOR)
    movq 8(%r14),%rdx
    REQUIRE(TOK_IDENT)
    callq LstructByName
    testl %eax,%eax
    jz _rx_reject
    cmpl $0,ST_KIND(%rdi)
    jne _rx_reject
    popq %rdx
    popq %rdi
    callq LtraitWitness
    testq %rsi,%rsi
    jnz _rx_reject
    movl TI_COUNT(%r13),%ecx
    cmpl $TI_LIMIT,%ecx
    jae _rx_reject
    incl TI_COUNT(%r13)
    imull $TI_SIZE,%ecx,%ecx
    leaq TI_TABLE(%r13,%rcx),%rsi
    movq %rdi,TI_TRAIT(%rsi)
    movl %eax,TI_SELF(%rsi)
    movl %eax,OWNER(%r13)
    movl %edx,TI_ARG(%rsi)
    movl $-1,TI_ASSOC(%rsi)
    movl NFNS(%r13),%ecx
    movl %ecx,TI_FIRST(%rsi)
    movq %rsi,TI_ACTIVE(%r13)
    REQUIRE(TOK_LBRACE)
    jmp LscanFn

LtraitMember:
    movq TR_ACTIVE(%r13),%rdi
    movq TI_ACTIVE(%r13),%rsi
    movq %rdi,%rcx
    orq %rsi,%rcx
    jz _rx_reject
    cmpl $TOK_SEMI,(%r14)
    je 2f
    movq 8(%r14),%rax
    REQUIRE(TOK_IDENT)
    cmpl $0x65707974,(%rax)        // type
    jne _rx_reject
    cmpb $0,4(%rax)
    jne _rx_reject
    movq 8(%r14),%rax
    REQUIRE(TOK_IDENT)
    testq %rdi,%rdi
    jz 1f
    cmpq $0,TR_ASSOC(%rdi)
    jne _rx_reject
    movq %rax,TR_ASSOC(%rdi)
    jmp LscanFn
1:  movq TI_TRAIT(%rsi),%rdi
    cmpq %rax,TR_ASSOC(%rdi)
    jne _rx_reject
    cmpl $-1,TI_ASSOC(%rsi)
    jne _rx_reject
    REQUIRE(TOK_EQ)
    pushq %rsi
    callq Ltype
    popq %rsi
    movl %eax,TI_ASSOC(%rsi)
    jmp LscanFn
2:  NEXT
    jmp LscanFn

// Every witness must be a synchronous, typed method on its concrete
// receiver. The same receiver checks apply to defaults and overrides.
LtraitMethod:
    cmpb $0,F_ASYNC(%rbx)
    jne _rx_reject
    cmpb $2,F_VIS(%rbx)
    jae _rx_reject
    cmpl $TOK_LPAREN,(%r14)
    jne _rx_reject
    leaq STEP(%r14),%rcx
    cmpl $TOK_KW_MUT,(%rcx)
    jne 1f
    addq $STEP,%rcx
1:  cmpl $TOK_IDENT,(%rcx)
    jne _rx_reject
    movq 8(%rcx),%rax
    cmpl $0x666c6573,(%rax)        // self
    jne _rx_reject
    cmpb $0,4(%rax)
    jne _rx_reject
    cmpl $TOK_COLON,STEP(%rcx)
    je _rx_reject
    movw $1,F_TYPED(%rbx)
    movw %r8w,F_TYPES(%rbx)
    movq TR_ACTIVE(%r13),%rdi
    testq %rdi,%rdi
    jz 2f
    movl TR_COUNT(%r13),%eax
    movb %al,F_VIRTUAL(%rbx)
    movq TR_PARAM(%rdi),%rax
    movq %rax,TYPE_PARAMS(%rbp)
    movl TR_ARITY(%rdi),%ecx
1:  decl %ecx
    js 2f
    leal PARAM_BASE(%rcx),%eax
    movl %eax,SUBSTITUTIONS(%rbp,%rcx,4)
    jmp 1b
2:  retq

LtraitPrototype:
    movzwl F_COUNT(%rbx),%ecx
    movl $1,%edx
    shll %cl,%edx
    decl %edx
    cmpw %dx,F_TYPED(%rbx)
    jne _rx_reject
    cmpl $-1,F_RETURN(%rbx)
    je _rx_reject
    cmpl $0,(F_DEFAULTS-4)(%rbx,%rcx,4)
    jne _rx_reject
    cmpl $TOK_LBRACE,(%r14)
    je LsignatureBody
    movq %r14,F_END(%rbx)
    jmp LscanFn

LtraitFinish:
    movq TR_ACTIVE(%r13),%rdi
    testq %rdi,%rdi
    jz 1f
    movl NFNS(%r13),%eax
    movl %eax,TR_END(%rdi)
    movq $0,TR_ACTIVE(%r13)
    retq
1:  movq TI_ACTIVE(%r13),%rsi
    testq %rsi,%rsi
    jz 9f
    movq TI_TRAIT(%rsi),%rdi
    cmpq $0,TR_ASSOC(%rdi)
    je 2f
    cmpl $-1,TI_ASSOC(%rsi)
    je _rx_reject
2:  movl TR_FIRST(%rdi),%eax
    imull $FN_SIZE,%eax,%eax
    leaq FUNCTIONS(%r13,%rax),%rbx
    movl TR_END(%rdi),%eax
    imull $FN_SIZE,%eax,%eax
    leaq FUNCTIONS(%r13,%rax),%rax
    pushq %rax
3:  cmpq (%rsp),%rbx
    je 6f
    movq TI_ACTIVE(%r13),%rsi
    movl TI_SELF(%rsi),%r8d
    movq (%rbx),%rdx
    callq LfindMember
    testq %rax,%rax
    jnz 4f
    callq LtraitDefault
4:  callq LtraitSignature
    addq $FN_SIZE,%rbx
    jmp 3b
6:  popq %rax
    movq TI_ACTIVE(%r13),%rsi
    movq TI_TRAIT(%rsi),%rdi
    movl TR_END(%rdi),%ecx
    subl TR_FIRST(%rdi),%ecx
    addl TI_FIRST(%rsi),%ecx
    cmpl NFNS(%r13),%ecx
    jne _rx_reject
    movq $0,TI_ACTIVE(%r13)
9:  retq

// A default reuses the exact token pointers of the trait method. Only
// its method owner and the self parameter differ in the concrete copy.
LtraitDefault:
    cmpq $0,F_BODY(%rbx)
    je _rx_reject
    cmpl $-1,TI_ARG(%rsi)
    jne _rx_reject
    callq LreserveFunction
    imull $FN_SIZE,%eax,%eax
    leaq FUNCTIONS(%r13,%rax),%rax
    movq %rax,%rdi
    movq %rbx,%rsi
    movl $(FN_SIZE/8),%ecx
    rep movsq
    movb $0,F_VIRTUAL(%rax)
    movl %r8d,F_OWNER(%rax)
    movw %r8w,F_TYPES(%rax)
    retq

// rbx = declared interface method, rax = implementation. Verify every
// parameter and the result before any dynamic entry can be materialized.
LtraitSignature:
    movq TI_ACTIVE(%r13),%rsi
    movl TI_FIRST(%rsi),%edx
    imull $FN_SIZE,%edx,%edx
    leaq FUNCTIONS(%r13,%rdx),%rdx
    cmpq %rdx,%rax
    jb _rx_reject
    movl F_TYPED(%rbx),%ecx
    cmpl F_TYPED(%rax),%ecx
    jne _rx_reject
    movl F_MUT(%rbx),%ecx
    cmpl F_MUT(%rax),%ecx
    jne _rx_reject
    movzwl F_TASKS(%rbx),%ecx
    cmpw F_TASKS(%rax),%cx
    jne _rx_reject
    movzwl F_COUNT(%rbx),%ecx
    cmpl $0,(F_DEFAULTS-4)(%rax,%rcx,4)
    jne _rx_reject
    cmpl $-1,TI_ARG(%rsi)
    jne LgenericTraitSignature
    movl F_RETURN(%rbx),%edx
    cmpl %edx,F_RETURN(%rax)
    jne _rx_reject
1:  decl %ecx
    jz 2f
    movzwl F_TYPES(%rbx,%rcx,2),%edx
    cmpw %dx,F_TYPES(%rax,%rcx,2)
    jne _rx_reject
    jmp 1b
2:  retq

// Generic contracts can contain composite types such as Vec<U>. Parse
// under the impl's concrete bindings so the normal type cache is used.
LgenericTraitSignature:
    GUARD
    pushq %rbp
    pushq %r14
    pushq %rax
    subq $FRAME_SIZE,%rsp
    movq %rsp,%rbp
    movq TI_TRAIT(%rsi),%rdi
    movq TR_PARAM(%rdi),%rax
    movq %rax,TYPE_PARAMS(%rbp)
    movl TR_ARITY(%rdi),%ecx
1:  decl %ecx
    js 2f
    movzbl TI_ARG(%rsi,%rcx),%eax
    movl %eax,SUBSTITUTIONS(%rbp,%rcx,4)
    jmp 1b
2:  movq F_RESULT_TOKEN(%rbx),%r14
    callq Ltype
    movq FRAME_SIZE(%rbp),%rdi
    cmpl %eax,F_RETURN(%rdi)
    jne _rx_reject
    movq F_PARAMS(%rbx),%r14
    cmpl $TOK_KW_MUT,(%r14)
    jne 3f
    NEXT
3:  REQUIRE(TOK_IDENT)
    movl $1,%ecx
4:  cmpw F_COUNT(%rbx),%cx
    je 6f
    REQUIRE(TOK_COMMA)
    cmpl $TOK_KW_MUT,(%r14)
    jne 5f
    NEXT
5:  REQUIRE(TOK_IDENT)
    REQUIRE(TOK_COLON)
    callq Ltype
    movq FRAME_SIZE(%rbp),%rdi
    cmpw %ax,F_TYPES(%rdi,%rcx,2)
    jne _rx_reject
    incl %ecx
    jmp 4b
6:  addq $(FRAME_SIZE+8),%rsp
    popq %r14
    popq %rbp
    retq

// A dyn receiver may be copied only when every implementation is itself
// shareable and no method takes mut self. Finalize the closed set once,
// before lowering expressions or specializing collection methods.
LtraitShareable:
    movl TR_COUNT(%r13),%r8d
    leaq TR_TABLE(%r13),%rdi
1:  testl %r8d,%r8d
    jz 6f
    movl TR_FIRST(%rdi),%eax
2:  cmpl TR_END(%rdi),%eax
    jae 3f
    imull $FN_SIZE,%eax,%edx
    testw $1,(FUNCTIONS+F_MUT)(%r13,%rdx)
    jnz 5f
    incl %eax
    jmp 2b
3:  movl TI_COUNT(%r13),%ecx
    leaq TI_TABLE(%r13),%rsi
    xorl %r9d,%r9d
4:  decl %ecx
    js 7f
    addq $TI_SIZE,%rsi
    cmpq %rdi,(TI_TRAIT-TI_SIZE)(%rsi)
    jne 4b
    movl (TI_SELF-TI_SIZE)(%rsi),%eax
    subl $TY_STRUCT_BASE,%eax
    imull $STRUCT_SIZE,%eax,%eax
    testl $2,(STRUCTS+ST_READONLY)(%r13,%rax)
    jz 5f
    movl $3,%r9d
    jmp 4b
7:  movl TR_TYPE(%rdi),%eax
    subl $TY_STRUCT_BASE,%eax
    imull $STRUCT_SIZE,%eax,%eax
    movl %r9d,(STRUCTS+ST_READONLY)(%r13,%rax)
5:  addq $TR_SIZE,%rdi
    decl %r8d
    jmp 1b
6:  retq
