// rax = interned name. Resolve the newest live slot, or -1.
Llookup:
    callq LlookupValue
    testl %eax,%eax
    js 1f
    // A temporary batch has no first-class value. Only reads of its
    // length and elements may resolve it. This also excludes captures.
    cmpl $0,SLOTS+TYPE(%rbp,%rdx)
    js _rx_reject
1:  retq
LlookupValue:
    movl NSLOTS(%rbp),%ecx
1:  decl %ecx
    js 2f
    btq %rcx,LIVE(%rbp)
    jnc 1b
    movl %ecx,%edx
    shll $4,%edx
    cmpq %rax,SLOTS(%rbp,%rdx)
    jne 1b
    movl %ecx,%eax
    retq
2:  movl $-1,%eax
    retq

// rax = name, edx = mutability, r12d = type. Reuse same-typed rows
// across branches so an intersection of masks represents definite binding.
Ldeclare:
    callq LbindingReadonly
    cmpq $0,REGIONS(%rbp)
    jne 3f
    movl NSLOTS(%rbp),%ecx
1:  decl %ecx
    js 3f
    movl %ecx,%edi
    shll $4,%edi
    cmpq %rax,SLOTS(%rbp,%rdi)
    jne 1b
    cmpl %r12d,SLOTS+TYPE(%rbp,%rdi)
    jne 5f
    cmpl $TY_FLOAT,%r12d
    jbe 4f
    btq %rcx,LIVE(%rbp)
    jnc 4f
    jmp 3f
5:  btq %rcx,LIVE(%rbp)
    jnc 1b
3:  movl NSLOTS(%rbp),%ecx
    cmpl $64,%ecx
    jae _rx_reject
    incl NSLOTS(%rbp)
    movl %ecx,%edi
    shll $4,%edi
    movq %rax,SLOTS(%rbp,%rdi)
    movl %r12d,SLOTS+TYPE(%rbp,%rdi)
4:  movl %edx,SLOTS+MUT(%rbp,%rdi)
    btrq %rcx,FRESH_BUFFERS(%rbp)
    btrq %rcx,MOVED(%rbp)
    btsq %rcx,LIVE(%rbp)
    movl %ecx,%eax
    retq
Lload:
    btq %rax,MOVED(%rbp)
    jc _rx_reject
    movl %eax,%edx
    shll $4,%edx
    movl SLOTS+TYPE(%rbp,%rdx),%r12d
    cmpl $LAMBDA_BASE,%r12d
    jae _rx_reject
    cmpq $0,REGIONS(%rbp)
    je 1f
    movq REGIONS(%rbp),%rdi
    cmpl $TOK_KW_SCOPE,REG_KIND(%rdi)
    jne 1f
    cmpl REG_SLOT(%rdi),%eax
    jae 1f
    xchgl %eax,%r12d
    callq LmakeReadonly
    xchgl %eax,%r12d
1:
LloadSlot:
    BEGIN
    .byte 0x48,0x8b,0x85
    END
    jmp Lslot
Lstore:
    // A write to the induction variable invalidates a fixed trip count.
    cmpl LOCAL_SLOT(%rbp),%eax
    jne 1f
    andl $~RX_LOCAL,FEATURES(%r13)
1:
    BEGIN
    .byte 0x48,0x89,0x85
    END
Lslot:
    incl %eax
    negl %eax
    shll $3,%eax
    EMIT32
    retq
Lpromote:
    cmpl $TY_FLOAT,%r12d
    ja _rx_reject
    testl %r12d,%r12d
    jnz 1f
    BEGIN
    cvtsi2sdq %rax,%xmm0
    movq %xmm0,%rax
    END
    movl $TY_FLOAT,%r12d
1:  retq
Lconvert:
    testl $TASK_TYPE,%eax
    jnz 8f
    testl $TASK_TYPE,%r12d
    jz 8f
    pushq %rax
    callq LwaitTask
    popq %rax
8:
    callq LpropagateReadonly
    cmpl $TY_FLOAT,%eax
    je Lpromote
    cmpl %eax,%r12d
    je 1f
    movl %eax,%edx
    andl $~TY_CONST,%edx
    subl $EN_BASE,%edx
    cmpl $EN_LIMIT,%edx
    jb LenumConvert
    jmp LconvertDyn
1:  retq
Lannotation:
    movl $-1,%eax
    cmpl $TOK_COLON,(%r14)
    jne 1f
    NEXT
Ltype:
    cmpl $TK_READONLY,(%r14)
    je LreadonlyType
    callq LbaseType
    cmpl $TOK_LBRACKET,(%r14)
    jne 1f
    NEXT
    REQUIRE(TOK_RBRACKET)
    cmpl $PARAM_BASE,%eax
    jb LarrayType
    cmpl $(PARAM_BASE+PARAM_LIMIT),%eax
    jae _rx_reject
    // Signature-only T[] occupies the 16 identifiers before EN_BASE.
    addl $PARAM_LIMIT,%eax
1:  retq
LarrayType:
    cmpl $TY_FLOAT,%eax
    jbe 1f
    cmpl $TY_STR,%eax
    je 1f
    cmpl $TY_RANGE,%eax
    je 1f
    cmpl $TY_STRUCT_BASE,%eax
    jb _rx_reject
    cmpl $(TY_STRUCT_BASE+STRUCT_LIMIT),%eax
    jae _rx_reject
1:  addl $ARRAY_BASE,%eax
    retq
LbaseType:
    movl (%r14),%eax
    cmpl $TOK_KW_FN,%eax
    je LdelegateType
    cmpl $TOK_KW_DYN,%eax
    je LdynType
    cmpl $TOK_LPAREN,%eax
    je LaggregateType
    cmpl $TOK_LBRACE,%eax
    je LaggregateType
    cmpl $TOK_IDENT,%eax
    jne 3f
    pushq %rcx
    movq 8(%r14),%rdx
    NEXT
    cmpl $0x676e6152,(%rdx)     // Range
    jne 5f
    cmpw $0x65,4(%rdx)
    jne 5f
    movl $TY_RANGE,%eax
    popq %rcx
    retq
5:  cmpl $0x6574754d,(%rdx)     // Mutex<T>
    jne 6f
    cmpw $0x78,4(%rdx)
    jne 6f
    GUARD
    REQUIRE(TOK_LT)
    callq Ltype
    callq LmutexType
    addl $MUTEX_BASE,%eax
    callq LcloseTypeArgs
    popq %rcx
    retq
6:  cmpl $0x6b736154,(%rdx)     // Task<T>
    jne 1f
    cmpb $0,4(%rdx)
    jne 1f
    GUARD
    REQUIRE(TOK_LT)
    callq Ltype
    testl $(TASK_TYPE|TY_CONST),%eax
    jnz _rx_reject
    orl $TASK_TYPE,%eax
    callq LcloseTypeArgs
    popq %rcx
    retq
1:  callq LgenericType
    cmpl $-1,%eax
    je 9f
    popq %rcx
    retq
9:  callq LenumLookup
    testl %eax,%eax
    jz 8f
    callq LenumArguments
    popq %rcx
    retq
8:  callq LnominalType
    popq %rcx
    testl %eax,%eax
    jz _rx_reject
    retq
3:
    cmpl $TK_CHANNEL,%eax
    jne 4f
    movl $TY_CHAN,%eax
    NEXT
    retq
4:  cmpl $TK_ATOMIC,%eax
    jne 5f
    movl $TY_ATOMIC_I64,%eax
    NEXT
    retq
5:  cmpl $TK_I64,%eax
    jb 2f
    cmpl $TK_F32,%eax
    ja _rx_reject
    cmpl $101,%eax
    je _rx_reject
    subl $(TK_I64-TY_I64_BUF),%eax
    NEXT
    retq
2:
    subl $TK_INT_CAST,%eax
    cmpl $1,%eax
    ja _rx_reject
    NEXT
1:  retq
