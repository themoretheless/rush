// A zero minimum power leaves '..' to a surrounding slice or counted for.
// Parenthesized operands still parse full expressions.
LnoRange:
    xorl %eax,%eax
    jmp Lprec
LrangeCheck:
    cmpl $1,%ebx
    jne LexprDone
    cmpl $TOK_DOTDOT,(%r14)
    je 1f
    cmpl $TOK_DOTDOT_EQ,(%r14)
    jne LexprDone
1:  xorl %eax,%eax
    callq LrangeMake
    jmp Lpostfix
LrangeOpen:
    xorl %eax,%eax
    callq Lint
    movl $RNG_OPEN_START,%eax
    jmp LrangeMake
LrangeRelative:
    NEXT
    movl $8,%eax
    callq Lprec
    movl $RNG_FROM_END_START,%eax
LrangeMake:
    testl %r12d,%r12d
    jnz LtypeError
    cmpl $TOK_DOTDOT_EQ,(%r14)
    jne 1f
    // Do not consume a new statement as the missing inclusive bound.
    cmpl $TOK_EOF,STEP(%r14)
    je LsyntaxError
    cmpq STD_WORK(%r13),%r14
    jae 8f
    movq %r14,%rcx
    subq TOKENS(%r13),%rcx
    shrq $1,%rcx
    addq SPANS(%r13),%rcx
    movl 4(%rcx),%edx
    cmpl 12(%rcx),%edx
    jne LsyntaxError
8:  orl $RNG_INCL_BIT,%eax
    jmp 2f
1:  cmpl $TOK_DOTDOT,(%r14)
    jne _rx_reject
2:  NEXT
    BEGIN
    pushq %rax
    END
    movl (%r14),%edx
    cmpl $TOK_EOF,%edx
    je 3f
    cmpl $TOK_RPAREN,%edx
    je 3f
    cmpl $TOK_RBRACKET,%edx
    je 3f
    cmpl $TOK_RBRACE,%edx
    je 3f
    cmpl $TOK_LBRACE,%edx
    je 3f
    cmpl $TOK_COMMA,%edx
    je 3f
    cmpl $TOK_PIPE,%edx
    je 3f
    cmpl $TOK_SEMI,%edx
    je 3f
    cmpl $TOK_CARET,%edx
    jne 4f
    NEXT
    orl $RNG_FROM_END_END,%eax
4:  pushq %rax
    movl $8,%eax              // stop at the first pipeline stage
    callq Lprec
    testl %r12d,%r12d
    jnz LtypeError
    jmp 5f
3:  testl $RNG_INCL_BIT,%eax
    jnz _rx_reject
    orl $RNG_OPEN_END,%eax
    pushq %rax
    BEGIN
    xorl %eax,%eax
    END
5:  BEGIN
    pushq %rax
    movl $5,%eax
    END
    callq LrangeReserve
    BEGIN
    popq RX_END(%rax)
    popq RX_START(%rax)
    movq $1,RX_STEP(%rax)
    movq $0,RX_FLAGS(%rax)
    END
    popq %rax
    movb %al,-4(%r15)
LrangeCount:
    // Signed direction, unsigned distance. Subtract one before dividing
    // an exclusive interval, including when it crosses the sign bit.
    BEGIN
    movq %rax,%rsi
    movq $0,RX_RLEN(%rsi)
    testb $RX_DEFERRED,RX_FLAGS(%rsi)
    jnz 3f
    movq RX_STEP(%rsi),%rcx
    movq RX_END(%rsi),%rax
    movq RX_START(%rsi),%rdi
    testq %rcx,%rcx
    jns 1f
    negq %rcx
    xchgq %rdi,%rax
1:  cmpq %rdi,%rax
    jl 3f
    subq %rdi,%rax
    testb $RNG_INCL_BIT,RX_FLAGS(%rsi)
    jnz 2f
    subq $1,%rax
    jb 3f
2:  cmpq $1,%rcx
    je 4f
    xorl %edx,%edx
    divq %rcx
4:  incq %rax
    movq %rax,RX_RLEN(%rsi)
3:  movq %rsi,%rax
    END
LrangeResult:
    movl $TY_RANGE,%r12d
    retq

LrangeReserve:
    movl $48,%eax
    jmp LboundedReserve

LrangeValidate:
    callq LvalidateReference
    movl $5,%eax
    callq LvalidateShape
    BEGIN
    cmpq $0,RX_STEP(%rax)
    jne 1f
    movq %r11,%rsp
    movq $-1,%rdx
    retq
1:
    END
    retq
LrangeLength:
    callq LrangeValidate
LrangeSize:
    BEGIN
    movq RX_RLEN(%rax),%rax
    END
LrangeScalar:
    xorl %r12d,%r12d
    retq

LrangeMember:
    NEXT
    callq LrangeValidate
    movq 8(%r14),%rdx
    REQUIRE(TOK_IDENT)
    cmpl $0x70657473,(%rdx)
    jne 1f
    cmpb $0,4(%rdx)
    jne _rx_reject
    cmpl $TOK_LPAREN,(%r14)
    je LrangeStep
    BEGIN
    movq RX_STEP(%rax),%rax
    END
    jmp LrangeScalar
1:  cmpl $0x00646e65,(%rdx)
    jne 2f
    BEGIN
    movq RX_END(%rax),%rax
    END
    jmp LrangeScalar
2:  cmpl $0x72617473,(%rdx)
    jne 3f
    cmpw $0x74,4(%rdx)
    jne _rx_reject
    BEGIN
    movq RX_START(%rax),%rax
    END
    jmp LrangeScalar
3:  REQUIRE(TOK_LPAREN)
    movabsq $0x736e6961746e6f63,%rax
    cmpq %rax,(%rdx)
    jne 4f
    cmpb $0,8(%rdx)
    jne _rx_reject
    jmp LrangeContains
4:  REQUIRE(TOK_RPAREN)
    cmpl $0x006e656c,(%rdx)
    je LrangeSize
    cmpl $0x00766572,(%rdx)
    je LrangeReverse
    movabsq $0x7974706d655f7369,%rax
    cmpq %rax,(%rdx)
    jne _rx_reject
    cmpb $0,8(%rdx)
    jne _rx_reject
    BEGIN
    cmpq $0,RX_RLEN(%rax)
    sete %al
    movzbl %al,%eax
    END
    jmp LrangeScalar

LrangeArg:
    BEGIN
    pushq %rax
    END
    callq Lgroup
    testl %r12d,%r12d
    jnz _rx_reject
    retq
LrangeContains:
    callq LrangeArg
    BEGIN
    popq %rsi
    movq RX_START(%rsi),%rdi
    movq RX_STEP(%rsi),%rcx
    movl RX_FLAGS(%rsi),%r8d
    testl $(RNG_FROM_END_START|RNG_FROM_END_END),%r8d
    jnz 8f
    testl $RNG_OPEN_START,%r8d
    jnz 3f
    testq %rcx,%rcx
    js 1f
    cmpq %rdi,%rax
    jl 8f
    subq %rdi,%rax
    jmp 2f
1:  cmpq %rdi,%rax
    jg 8f
    subq %rax,%rdi
    movq %rdi,%rax
    negq %rcx
2:  xorl %edx,%edx
    divq %rcx
    testq %rdx,%rdx
    jnz 8f
    testl $RNG_OPEN_END,%r8d
    jnz 7f
    cmpq RX_RLEN(%rsi),%rax
    jb 7f
    jmp 8f
3:  testl $RNG_OPEN_END,%r8d
    jnz 7f
    cmpq RX_END(%rsi),%rax
    jl 7f
    jg 8f
    testl $RNG_INCL_BIT,%r8d
    jz 8f
7:  movl $1,%eax
    jmp 9f
8:  xorl %eax,%eax
9:
    END
    jmp LrangeScalar

// Copy five payload words into a fresh immutable descriptor. Never modify
// the input even when a different thread retains the original range.
LrangeClone:
    BEGIN
    movl $5,%eax
    END
    callq LrangeReserve
    BEGIN
    popq %rsi
    movq %rax,%rdi
    movl $6,%ecx
    rep movsq
    END
    retq
LrangeStep:
    NEXT
    callq LrangeArg
    BEGIN
    xchgq %rax,(%rsp)
    pushq %rax
    END
    callq LrangeClone
    BEGIN
    popq %rcx
    testq %rcx,%rcx
    jle 3f
    testb $RNG_REV_BIT,RX_FLAGS(%rax)
    jz 1f
    andq $~RNG_REV_BIT,RX_FLAGS(%rax)
    negq %rcx
1:  cmpq $0,RX_STEP(%rax)
    jns 2f
    negq %rcx
2:  movq %rcx,RX_STEP(%rax)
    jmp 4f
3:  movq $0,RX_START(%rax)
    movq $0,RX_END(%rax)
    movq $1,RX_STEP(%rax)
    movq $0,RX_FLAGS(%rax)
4:
    END
    jmp LrangeCount
LrangeReverse:
    BEGIN
    pushq %rax
    END
    callq LrangeClone
    BEGIN
    movq RX_STEP(%rax),%rcx
    testb $RX_DEFERRED,RX_FLAGS(%rax)
    jz 1f
    cmpq $1,%rcx
    je 2f
    cmpq $-1,%rcx
    je 2f
    xorq $RNG_REV_BIT,RX_FLAGS(%rax)
    jmp 4f
1:  movq RX_RLEN(%rax),%rdx
    testq %rdx,%rdx
    jz 3f
    decq %rdx
    imulq %rcx,%rdx
    movq RX_START(%rax),%rdi
    movq %rdi,RX_END(%rax)
    addq %rdi,%rdx
    movq %rdx,RX_START(%rax)
    movq $RNG_INCL_BIT,RX_FLAGS(%rax)
2:  negq RX_STEP(%rax)
    jmp 4f
3:  movq $0,RX_START(%rax)
    movq $0,RX_END(%rax)
    movq $1,RX_STEP(%rax)
    movq $0,RX_FLAGS(%rax)
4:
    END
    jmp LrangeResult
