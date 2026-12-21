// Match the complete intrinsic name. Type and span checks live in Lbinary.
LstringLookup:
    cmpl $TOK_LPAREN,STEP(%r14)
    jne 1f
    movq 8(%r14),%rdx
    cmpl $0x5f727473,(%rdx)       // str_
    jne 1f
    cmpw $0x7165,4(%rdx)          // eq
    jne 1f
    cmpb $0,6(%rdx)
    je LstringEqual
1:  clc
    retq
LstringEqual:
    addq $(2*STEP),%r14
    callq Lexpr
    callq LawaitValue
    cmpl $TY_STR,%r12d
    jne _rx_reject
    BEGIN
    pushq %rax
    END
    REQUIRE(TOK_COMMA)
    callq Lexpr
    callq LawaitValue
    REQUIRE(TOK_RPAREN)
    movl $TY_STR,%edx
    movl $TOK_EQEQ,%eax
    callq Lbinary
    stc
    retq

// Both operands use the same checked length-prefixed representation.
// Stack on entry to an operator: left operand on top, right operand in rax.
LstringBinary:
    cmpl $TY_STR,%r12d
    jne _rx_reject
    pushq %rax
    callq LvalidateReference
    BEGIN
    xchgq (%rsp),%rax
    END
    callq LvalidateReference
    popq %rax
    cmpl $TOK_PLUS,%eax
    je Lconcat
    cmpl $TOK_EQEQ,%eax
    je 1f
    cmpl $TOK_NEQ,%eax
    jne _rx_reject
1:  BEGIN
    popq %rdi
    movq (%rax),%rcx
    cmpq (%rdi),%rcx
    jne 1f
    leaq 8(%rdi),%rdi
    leaq 8(%rax),%rsi
    repe cmpsq
1:  sete %al
    movzbl %al,%eax
    END
    cmpl $TOK_EQEQ,%eax
    je 2f
    BEGIN
    xorl $1,%eax
    END
2:  xorl %r12d,%r12d
    retq
Lconcat:
    // Each length was bounded by its containing mapping. Their sum fits
    // in a word and Lallocate checks remaining capacity before copying.
    BEGIN
    movq (%rsp),%rcx
    pushq %rax
    movq (%rax),%rax
    addq (%rcx),%rax
    END
    callq Lallocate
    BEGIN
    movq %rax,%rdx
    leaq 8(%rax),%rdi
    popq %rsi
    lodsq
    movq %rax,%rcx
    rep movsq
    popq %rsi
    lodsq
    movq %rax,%rcx
    rep movsq
    movq %rdx,%rax
    END
    retq
