// Integer patterns are comparisons only. Keep one scrutinee on the JIT
// stack and OR alternatives before linking the arm's single miss jump.
LintegerPattern:
    cmpl $TOK_IDENT,(%r14)
    jne 1f
    movq 8(%r14),%rax
    NEXT
    cmpw $95,(%rax)
    je 2f
    // A final identifier binds the scrutinee only inside this arm.
    movl NSLOTS(%rbp),%ecx
    cmpl $64,%ecx
    jae _rx_reject
    incl NSLOTS(%rbp)
    btsq %rcx,LIVE(%rbp)
    movl %ecx,%edi
    shll $4,%edi
    movq %rax,SLOTS(%rbp,%rdi)
    movl %ecx,%eax
    callq Lstore
2:  movl $1,M_SEEN(%rbx)
    movl $1,M_SEEN+4(%rbx)
    retq
1:  BEGIN
    xorl %r8d,%r8d
    END
LintegerAlternative:
    cmpl $TOK_DOTDOT,(%r14)
    je 1f
    cmpl $TOK_DOTDOT_EQ,(%r14)
    je 1f
    callq LpatternBound
    BEGIN
    cmpq %rax,(%rsp)
    setge %cl
    sete %al
    END
    cmpl $TOK_DOTDOT,(%r14)
    jne 2f
    cmpl $TOK_PIPE,STEP(%r14)
    je 4f
    cmpl $TOK_FAT_ARROW,STEP(%r14)
    jne 3f
4:  NEXT
    BEGIN
    movb %cl,%al
    END
    jmp 5f
2:  cmpl $TOK_DOTDOT_EQ,(%r14)
    jne 5f
    jmp 3f
1:  BEGIN
    movb $1,%cl
    END
3:  pushq (%r14)
    NEXT
    callq LpatternBound
    popq %rax
    cmpl $TOK_DOTDOT_EQ,%eax
    je 6f
    BEGIN
    cmpq %rax,(%rsp)
    setl %al
    END
    jmp 7f
6:  BEGIN
    cmpq %rax,(%rsp)
    setle %al
    END
7:  BEGIN
    andb %cl,%al
    END
5:  BEGIN
    orb %al,%r8b
    END
    cmpl $TOK_PIPE,(%r14)
    jne 8f
    NEXT
    jmp LintegerAlternative
8:  BEGIN
    testb %r8b,%r8b
    .byte 0x0f,0x84
    END
    callq Lhole
    leaq M_MISS(%rbx),%rdi
    jmp LarmLink
LpatternBound:
    cmpl $TOK_MINUS,(%r14)
    jne 1f
    NEXT
    REQUIRE(TOK_INT)
    movq -8(%r14),%rax
    negq %rax
    jmp Limm
1:  REQUIRE(TOK_INT)
    movq -8(%r14),%rax
    jmp Limm
