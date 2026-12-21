// Normalize embedded declarations before indexing. Generic methods become
// ordinary generic functions with an explicit receiver. Their private
// intern keys are distinct from all user names, including namesakes.
LstdDeclarations:
    testl $(STD_RESULT|STD_COLLECTIONS),STD_MASK(%r13)
    jnz 1f
    movq 8(%rsp),%rax
    movq %rax,STD_TOKENS(%r13)
    jmp LlexDone
1:  movq STD_WORK(%r13),%rbx
    leaq STD_FAMILIES(%rbx),%r10
    leaq STD_METHODS(%rbx),%r11
    movq %r14,%r15
    movq 8(%rsp),%r14
    movq STD_TOKENS(%r13),%r12
LstdNext:
    cmpq %r15,%r14
    je LlexDone
    ja LlexError
    movq %r14,%rsi
    cmpl $TK_READONLY,(%r14)
    jne 1f
    addq $STEP,%r14
1:  movl (%r14),%eax
    cmpl $TOK_KW_STRUCT,%eax
    je LstdStruct
    cmpl $TOK_KW_IMPL,%eax
    je LstdImpl
    cmpl $TOK_KW_FN,%eax
    je LstdKeep
    cmpl $TOK_KW_ENUM,%eax
    je LstdKeep
    cmpl $TOK_KW_TRAIT,%eax
    jne 2f
    // Keep the public Error contract, including its default method.
    movq (STEP+8)(%r14),%rax
    movabsq $0x726f727245,%rdx
    cmpq %rdx,(%rax)
    je 3f
    // LINQ predicates, projections, reducers and sequence expansions.
    cmpq $0x316e46,(%rax)        // Fn1
    je 3f
    cmpq $0x326e46,(%rax)        // Fn2
    je 3f
    movabsq $0x796e614d6e46,%rdx // FnMany
    cmpq %rdx,(%rax)
    jne LstdSkip
3:  orl $RX_TRAITS,FEATURES(%r13)
    jmp LstdKeep
2:
    jmp LlexError
LstdSkip:
    // Only embedded declarations are filtered. User code is always
    // indexed and checked against the resulting public signatures.
    callq LstdEndDecl
    jmp LstdNext
LstdStruct:
    cmpl $TOK_LT,(2*STEP)(%r14)
    jne LstdKeep
    leaq (STD_METHODS-16)(%rbx),%rax
    cmpq %rax,%r10
    jae LlexError
    movq (STEP+8)(%r14),%rax
    movq %rax,(%r10)
    movq %rsi,8(%r10)
    addq $16,%r10
    jmp LstdSkip
LstdKeep:
    callq LstdEndDecl
    movq %r14,%rdi
    callq LstdAppend
    jmp LstdNext
LstdImpl:
    cmpl $TOK_LT,STEP(%r14)
    jne LstdKeep
    leaq (2*STEP)(%r14),%r9
1:  cmpq %r15,%r9
    jae LlexError
    movl (%r9),%eax
    addq $STEP,%r9
    cmpl $TOK_GT,%eax
    jne 1b
    cmpl $TOK_IDENT,(%r9)
    jne LlexError
    movq %r9,%r8
2:  cmpq %r15,%r8
    jae LlexError
    cmpl $TOK_LBRACE,(%r8)
    je 3f
    addq $STEP,%r8
    jmp 2b
3:  leaq STEP(%r8),%r14
LstdMember:
    cmpq %r15,%r14
    jae LlexError
    cmpl $TOK_RBRACE,(%r14)
    jne 1f
    addq $STEP,%r14
    jmp LstdNext
1:  cmpl $TOK_KW_FN,(%r14)
    jne LlexError
    cmpl $TOK_LPAREN,(2*STEP)(%r14)
    jne LlexError
    leaq (STD_RAW-16)(%rbx),%rax
    cmpq %rax,%r11
    jae LlexError
    movq 8(%r9),%rax
    movq %rax,(%r11)
    movq (STEP+8)(%r14),%rax
    movq %rax,8(%r11)
    movq %r14,%rsi
    leaq (2*STEP)(%r14),%rdi
    callq LstdAppend
    movq %r11,-8(%r12)
    addq $16,%r11
    leaq STEP(%r9),%rsi
    movq %r8,%rdi
    callq LstdAppend
    leaq (2*STEP)(%r14),%rsi
    leaq (2*STEP)(%rsi),%rdi
    cmpl $TOK_KW_MUT,STEP(%rsi)
    jne 2f
    addq $STEP,%rdi
2:  movq %rdi,%r14
    callq LstdAppend
    leaq (STD_TEXT-4*STEP)(%rbx),%rax
    cmpq %rax,%r12
    jae LlexError
    movl $TOK_COLON,(%r12)
    addq $STEP,%r12
    movq %r9,%rsi
    movq %r8,%rdi
    callq LstdAppend
    movq %r14,%rsi
    callq LstdEndDecl
    movq %r14,%rdi
    callq LstdAppend
    jmp LstdMember

// Advance the raw cursor across a balanced declaration. Strings are
// already atomic tokens, so braces inside them do not affect nesting.
LstdEndDecl:
    xorl %edx,%edx
1:  cmpq %r15,%r14
    jae LlexError
    movl (%r14),%eax
    addq $STEP,%r14
    cmpl $TOK_LBRACE,%eax
    jne 2f
    incl %edx
2:  cmpl $TOK_RBRACE,%eax
    jne 1b
    decl %edx
    jnz 1b
    retq
LstdAppend:
    cmpq %r15,%rdi
    ja LlexError
    movq %rdi,%rcx
    subq %rsi,%rcx
    jb LlexError
    movq %r12,%rdi
    addq %rcx,%r12
    leaq (STD_TEXT-4*STEP)(%rbx),%rax
    cmpq %rax,%r12
    ja LlexError
    shrq $3,%rcx
    rep movsq
    retq
