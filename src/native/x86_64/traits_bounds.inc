// Normalize parameter lists before saving any token pointers. Every
// removed bound becomes a checked row indexed by the parameter list and
// variable ordinal. Move the spans along with their tokens, in place.
LtraitPrepare:
    movq %r14,%r8
    movq SPANS(%r13),%r9
    cmpq TOKENS(%r13),%r14
    je 1f
    xorl %r9d,%r9d             // embedded module has no user source spans
1:
    movq %r14,%rsi
    movq %r14,%rdi
LtbNext:
    movl (%rsi),%eax
    testl %eax,%eax
    jz LtbEnd
    cmpl $TOK_LT,%eax
    jne LtbOrdinary
    cmpq %r8,%rdi
    je LtbOrdinary
    cmpl $TOK_KW_IMPL,-STEP(%rdi)
    je LtbParameters
    leaq (2*STEP)(%r8),%rax
    cmpq %rax,%rdi
    jb LtbOrdinary
    cmpl $TOK_IDENT,-STEP(%rdi)
    jne LtbOrdinary
    cmpl $TOK_KW_STRUCT,(-2*STEP)(%rdi)
    je LtbParameters
    cmpl $TOK_KW_FN,(-2*STEP)(%rdi)
    je LtbParameters
LtbOrdinary:
    callq LtbCopy
    jmp LtbNext
LtbEnd:
    movq $0,(%rdi)
    movq $0,8(%rdi)
    retq
LtbCopy:
    movdqu (%rsi),%xmm0
    movdqu %xmm0,(%rdi)
    testq %r9,%r9
    jz 1f
    movq %rsi,%rax
    subq %r8,%rax
    shrq $1,%rax
    movq (%r9,%rax),%rcx
    movq %rdi,%rax
    subq %r8,%rax
    shrq $1,%rax
    movq %rcx,(%r9,%rax)
1:
    addq $STEP,%rdi
    addq $STEP,%rsi
    retq
LtbParameters:
    callq LtbCopy
    movq %rdi,%r10
    xorl %r11d,%r11d
1:  cmpl $PARAM_LIMIT,%r11d
    jae _rx_reject
    cmpl $TOK_IDENT,(%rsi)
    jne _rx_reject
    callq LtbCopy
    cmpl $TOK_COLON,(%rsi)
    jne 4f
2:  addq $STEP,%rsi
    cmpl $TOK_IDENT,(%rsi)
    jne _rx_reject
    movl TB_COUNT(%r13),%eax
    cmpl $TB_LIMIT,%eax
    jae _rx_reject
    incl TB_COUNT(%r13)
    imull $TB_SIZE,%eax,%eax
    leaq TB_TABLE(%r13,%rax),%rdx
    movq %r10,TB_PARAMS(%rdx)
    movl %r11d,TB_INDEX(%rdx)
    movq 8(%rsi),%rax
    movq %rax,TB_NAME(%rdx)
    addq $STEP,%rsi
    cmpl $TOK_LT,(%rsi)
    jne 3f
    xorl %ecx,%ecx
7:  addq $STEP,%rsi
    cmpl $TR_ARG_LIMIT,%ecx
    jae _rx_reject
    movl (%rsi),%eax
    callq LboundArgument
    movw %ax,TB_ARGUMENT(%rdx,%rcx,2)
    incl %ecx
    addq $STEP,%rsi
    cmpl $TOK_COMMA,(%rsi)
    je 7b
    movl %ecx,TB_ARITY(%rdx)
    cmpl $TOK_SHR,(%rsi)
    jne 5f
    // Nested closing brackets use one lexical token.
    movl $TOK_GT,(%rsi)
    movl $5,4(%rsi)
    jmp 4f
5:  cmpl $TOK_GT,(%rsi)
    jne _rx_reject
    addq $STEP,%rsi
3:  cmpl $TOK_PLUS,(%rsi)
    je 2b
4:  cmpl $TOK_COMMA,(%rsi)
    jne 6f
    callq LtbCopy
    incl %r11d
    jmp 1b
6:  cmpl $TOK_GT,(%rsi)
    jne _rx_reject
    jmp LtbOrdinary

// Primitive IDs are already concrete. Keep other spellings as a bounded
// intern index until nominal types and caller substitutions are known.
LboundArgument:
    cmpl $TOK_IDENT,%eax
    jne 2f
    movq 8(%rsi),%rax
    subq NAME_BASE(%r13),%rax
    shrq $NAME_SHIFT,%rax
    cmpq $NAME_LIMIT,%rax
    jae _rx_reject
    addl $256,%eax
    retq
2:
    cmpl $TK_STR,%eax
    je 1f
    subl $TK_INT_CAST,%eax
    cmpl $TY_FLOAT,%eax
    ja _rx_reject
    retq
1:  movl $TY_STR,%eax
    retq

// Both sides of a witness must fit the packed key without truncation.
// 0xff is the empty slot. No handle, qualifier or abstract ID is valid.
LtraitKeyType:
    cmpl $TY_FLOAT,%eax
    jbe 1f
    cmpl $TY_STR,%eax
    je 1f
    cmpl $255,%eax
    jae _rx_reject
    leal -TY_STRUCT_BASE(%rax),%edi
    cmpl NSTRUCTS(%r13),%edi
    jae _rx_reject
    imull $STRUCT_SIZE,%edi,%edi
    cmpl $0,STRUCTS+ST_KIND(%r13,%rdi)
    jne _rx_reject
    cmpl $0,STRUCTS+ST_ABSTRACT(%r13,%rdi)
    jne _rx_reject
1:  retq

// r10 = bound, rdi = trait. Return the same packed type tuple used by
// impl declarations. Empty positions use 0xff, never a concrete type ID.
LboundKey:
    movl TB_ARITY(%r10),%ecx
    cmpl TR_ARITY(%rdi),%ecx
    jne _rx_reject
    movl $-1,%edx
    testl %ecx,%ecx
    jz 4f
    pushq %rax
    pushq %rdi
    pushq $-1
    xorl %esi,%esi
1:  movzwl TB_ARGUMENT(%r10,%rsi,2),%eax
    cmpl $256,%eax
    jb 2f
    subl $256,%eax
    shll $NAME_SHIFT,%eax
    movq NAME_BASE(%r13),%rdx
    addq %rax,%rdx
    callq LgenericName
    jc 2f
    callq LtypeAlias
    cmpl $-1,%eax
    jne 2f
    callq LstructByName
    testl %eax,%eax
    jz _rx_reject
2:  callq LtraitKeyType
    movb %al,(%rsp,%rsi)
    incl %esi
    cmpl TB_ARITY(%r10),%esi
    jb 1b
    popq %rdx
    popq %rdi
    popq %rax
4:  retq

// rdx = interned trait name. Return descriptor in rdi or null.
LtraitLookup:
    movl TR_COUNT(%r13),%ecx
    leaq TR_TABLE(%r13),%rdi
1:  testl %ecx,%ecx
    jz 2f
    cmpq %rdx,TR_NAME(%rdi)
    je 3f
    addq $TR_SIZE,%rdi
    decl %ecx
    jmp 1b
2:  xorl %edi,%edi
3:  retq

// rdi = trait, eax = receiver type, edx = concrete generic argument
// or -1. Return implementation in rsi or null. No structural fallback.
LtraitWitness:
    movl TI_COUNT(%r13),%ecx
    leaq TI_TABLE(%r13),%rsi
1:  testl %ecx,%ecx
    jz 2f
    cmpq %rdi,TI_TRAIT(%rsi)
    jne 3f
    cmpl %eax,TI_SELF(%rsi)
    jne 3f
    cmpl %edx,TI_ARG(%rsi)
    je 4f
3:  addq $TI_SIZE,%rsi
    decl %ecx
    jmp 1b
2:  xorl %esi,%esi
4:  retq

// Verify concrete parameter bindings both for functions and structures.
// Arguments of a caller and callee may have identical spellings.
LcheckTraitBounds:
    testl $RX_TRAITS,FEATURES(%r13)
    jz 9f
    movq TYPE_PARAMS(%rbp),%r8
    movl TB_COUNT(%r13),%r9d
    leaq TB_TABLE(%r13),%r10
1:  testl %r9d,%r9d
    jz 9f
    cmpq %r8,TB_PARAMS(%r10)
    jne 2f
    movq TB_NAME(%r10),%rdx
    callq LtraitLookup
    testq %rdi,%rdi
    jz _rx_reject
    movl TB_INDEX(%r10),%eax
    movl SUBSTITUTIONS(%rbp,%rax,4),%eax
    callq LboundKey
    cmpl $-1,%edx
    jne 3f
    cmpl TR_TYPE(%rdi),%eax
    je 2f
3:  leal -TY_STRUCT_BASE(%rax),%ecx
    cmpl NSTRUCTS(%r13),%ecx
    jae _rx_reject
    imull $STRUCT_SIZE,%ecx,%ecx
    leaq STRUCTS(%r13,%rcx),%rsi
    cmpl $TOK_KW_FN,ST_KIND(%rsi)
    jne 4f
    callq LdelegateBound
    jmp 2f
4:  callq LtraitWitness
    testq %rsi,%rsi
    jz _rx_reject
2:  addq $TB_SIZE,%r10
    decl %r9d
    jmp 1b
9:  retq

// Resolve the variable's projection from its bounds. An abstract result
// is reparsed by LspecializeTypes after the receiver has been unified.
LassociatedType:
    addq $(2*STEP),%r14
    movq 8(%r14),%r11
    REQUIRE(TOK_IDENT)
    movl %eax,%r8d
    movl TB_COUNT(%r13),%r9d
    leaq TB_TABLE(%r13),%r10
    pushq %rcx
    pushq $-1
1:  testl %r9d,%r9d
    jz 5f
    movq TYPE_PARAMS(%rbp),%rax
    cmpq %rax,TB_PARAMS(%r10)
    jne 2f
    movl 8(%rsp),%eax
    cmpl %eax,TB_INDEX(%r10)
    jne 2f
    movq TB_NAME(%r10),%rdx
    callq LtraitLookup
    testq %rdi,%rdi
    jz _rx_reject
    cmpq %r11,TR_ASSOC(%rdi)
    jne 2f
    cmpl $-1,(%rsp)
    jne _rx_reject
    cmpl $PARAM_BASE,%r8d
    jb 3f
    // Allow projection in generic results only. An unresolved type in
    // a parameter would otherwise enter unification as its receiver.
    leaq (-5*STEP)(%r14),%rax
    cmpq TOKENS(%r13),%rax
    jb _rx_reject
    cmpl $TOK_ARROW,(%rax)
    jne _rx_reject
    movl %r8d,(%rsp)
    jmp 2f
3:  movl %r8d,%eax
    callq LboundKey
    callq LtraitWitness
    testq %rsi,%rsi
    jz _rx_reject
    movl TI_ASSOC(%rsi),%eax
    movl %eax,(%rsp)
2:  addq $TB_SIZE,%r10
    decl %r9d
    jmp 1b
5:  popq %rax
    popq %rcx
    cmpl $-1,%eax
    je _rx_reject
    retq
