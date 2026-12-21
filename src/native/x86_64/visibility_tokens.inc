// Visibility is contextual. Ordinary bindings and fields may be named
// pub, priv or test. Fold only a complete modifier before fn, retaining
// the async flag separately from the visibility byte.
LuserVisibility:
    movq %r14,%rsi
    xorl %edx,%edx
    cmpq 16(%rsp),%r14
    je 5f
    cmpl $TOK_KW_ASYNC,-STEP(%r14)
    jne 1f
    subq $STEP,%r14
    movl $256,%edx
    cmpq 16(%rsp),%r14
    je 5f
1:  cmpl $TOK_RPAREN,-STEP(%r14)
    je 3f
    cmpl $TOK_IDENT,-STEP(%r14)
    jne 5f
    movq (8-STEP)(%r14),%rdi
    cmpl $0x00627570,(%rdi)      // pub
    jne 2f
    movb $1,%dl
    subq $STEP,%r14
    jmp 5f
2:  cmpl $0x76697270,(%rdi)      // priv
    jne 5f
    cmpb $0,4(%rdi)
    jne 5f
    movb $2,%dl
    subq $STEP,%r14
    jmp 5f
3:  leaq (-4*STEP)(%r14),%rdi
    cmpq 16(%rsp),%rdi
    jb 5f
    cmpl $TOK_IDENT,(%rdi)
    jne 5f
    cmpl $TOK_LPAREN,STEP(%rdi)
    jne 5f
    cmpl $TOK_IDENT,(2*STEP)(%rdi)
    jne 5f
    movq 8(%rdi),%rcx
    cmpl $0x00627570,(%rcx)
    jne 5f
    movq (2*STEP+8)(%rdi),%rcx
    cmpl $0x74736574,(%rcx)      // test
    jne 5f
    cmpb $0,4(%rcx)
    jne 5f
    movb $3,%dl
    movq %rdi,%r14
5:  cmpq %r14,%rsi
    je 6f
    subq $STEP,%rsi
    movq $0,(%rsi)
    movq $0,8(%rsi)
    jmp 5b
6:  movq %rdx,8(%r14)
    retq
