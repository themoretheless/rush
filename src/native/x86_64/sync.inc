// Lower free functions and receiver syntax through one operand parser.
Lsync:
    REQUIRE(TOK_LPAREN)
    cmpl $TK_CHANNEL,%eax
    je LnewChannel
    cmpl $TK_ATOMIC,%eax
    je LnewAtomic
    pushq %rax
    callq Lexpr
    popq %rax
    cmpl $TK_SEND,%eax
    je 1f
    cmpl $TK_SET_LIMIT,%eax
    je 1f
    cmpl $TK_STORE,%eax
    jb LsyncArgs
1:  REQUIRE(TOK_COMMA)
    jmp LsyncArgs
LsyncMethod:
    // eax contains the contextual intrinsic from the dot token.
    NEXT
    REQUIRE(TOK_IDENT)
    REQUIRE(TOK_LPAREN)
LsyncArgs:
    cmpl $TK_SEND,%eax
    jb _rx_reject
    cmpl $TK_CAS,%eax
    ja _rx_reject
    cmpl $TK_ATOMIC,%eax
    je _rx_reject
    cmpl $TK_LOAD,%eax
    jae 1f
    cmpl $TY_CHAN,%r12d
    jne LtypeError
    jmp 2f
1:  cmpl $TY_ATOMIC_I64,%r12d
    jne _rx_reject
2:  pushq %rax
    callq LvalidateReference
    BEGIN
    pushq %rax
    END
    movl (%rsp),%eax
    cmpl $TK_SEND,%eax
    je 3f
    cmpl $TK_SET_LIMIT,%eax
    je 3f
    cmpl $TK_STORE,%eax
    jb 5f
3:  callq Lexpr
    testl %r12d,%r12d
    jnz _rx_reject
    cmpl $TK_CAS,(%rsp)
    jne 5f
    REQUIRE(TOK_COMMA)
    BEGIN
    pushq %rax
    END
    callq Lexpr
    testl %r12d,%r12d
    jnz _rx_reject
    BEGIN
    popq %rcx
    END
5:  REQUIRE(TOK_RPAREN)
    popq %rax
    BEGIN
    popq %rdi
    END
    xorl %r12d,%r12d
    cmpl $TK_LOAD,%eax
    jae Latomic
    BEGIN
    movq %rax,%rdx
    leaq -ARENA_SIZE(%r9),%rcx
    .byte 0xbe
    END
    EMIT32
    leaq _rx_channel(%rip),%rax
    callq LhostCall
    jmp LcheckHostFault

LnewChannel:
    orl $RX_GROUP,FEATURES(%r13)
    callq Lgroup
    testl %r12d,%r12d
    jnz _rx_reject
    BEGIN
    cmpq $2,%rax
    jge 1f
    movl $2,%eax
1:  cmpq $(ARENA_OBJECT_LIMIT/8),%rax
    jbe 2f
    movq %r11,%rsp
    movq $-1,%rdx
    retq
2:  decq %rax
    bsrq %rax,%rcx
    movl $2,%eax
    shlq %cl,%rax
    addq $(Q_VALUES/8-1),%rax
    END
    callq Lallocate
    BEGIN
    movq (%rax),%rcx
    subq $(Q_VALUES/8-1),%rcx
    movq %rcx,Q_CAP(%rax)
    movq %rcx,Q_LIMIT(%rax)
    END
    movl $TY_CHAN,%r12d
    retq
LnewAtomic:
    callq Lgroup
    testl %r12d,%r12d
    jnz _rx_reject
    BEGIN
    pushq %rax
    movl $1,%eax
    END
    callq Lallocate
    BEGIN
    popq 8(%rax)
    END
    movl $TY_ATOMIC_I64,%r12d
    retq
Latomic:
    cmpl $TK_LOAD,%eax
    jne 1f
    BEGIN
    movq 8(%rdi),%rax
    END
    retq
1:  cmpl $TK_STORE,%eax
    jne 1f
    BEGIN
    movq %rax,%rcx
    xchgq %rcx,8(%rdi)
    END
    retq
1:  cmpl $TK_SWAP,%eax
    jne 1f
    BEGIN
    xchgq %rax,8(%rdi)
    END
    retq
1:  cmpl $TK_CAS,%eax
    jne 1f
    BEGIN
    xchgq %rcx,%rax
    lock cmpxchgq %rcx,8(%rdi)
    sete %al
    movzbl %al,%eax
    END
    retq
1:  cmpl $TK_SUB,%eax
    jne 2f
    BEGIN
    negq %rax
    END
2:  BEGIN
    lock xaddq %rax,8(%rdi)
    END
    retq

// Keep short method names contextual. User methods named add or load on
// other types continue through the nominal method resolver.
LatomicNames:
    .asciz "load","store","add","sub","swap","cas"
LatomicMethod:
    movq (STEP+8)(%r14),%r8
    leaq LatomicNames(%rip),%rsi
    movl $TK_LOAD,%edx
1:  movq %r8,%rdi
2:  lodsb
    cmpb (%rdi),%al
    jne 3f
    incq %rdi
    testb %al,%al
    jnz 2b
    addq $(2*STEP),%r14
    REQUIRE(TOK_LPAREN)
    movl %edx,%eax
    jmp LsyncArgs
3:  testb %al,%al
    jz 4f
    lodsb
    jmp 3b
4:  incl %edx
    cmpl $TK_CAS,%edx
    jbe 1b
    jmp _rx_reject
