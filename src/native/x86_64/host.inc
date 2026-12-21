Ltool:
    testl $RX_TOOLS,FEATURES(%r13)
    jz _rx_reject
    REQUIRE(TOK_LPAREN)
    callq Lexpr
    cmpl $TY_STR,%r12d
    jne _rx_reject
    callq LvalidateReference
    BEGIN
    pushq %rax
    END
    REQUIRE(TOK_COMMA)
    callq Lexpr
    REQUIRE(TOK_RPAREN)
    cmpl $TY_STR,%r12d
    jne _rx_reject
    callq LvalidateReference
    BEGIN
    movq %rax,%rsi
    popq %rdi
    END
    jmp LtoolInvoke
LtoolInput:
    testl $RX_TOOLS,FEATURES(%r13)
    jz _rx_reject
    NEXT
    REQUIRE(TOK_LPAREN)
    REQUIRE(TOK_RPAREN)
    movl $TY_STR,%r12d
    BEGIN
    xorl %edi,%edi
    END
LtoolInvoke:
    leaq _rx_call_tool(%rip),%rax
    callq LhostCall
    BEGIN
    pushq %rdx
    END
    callq Lallocate
    BEGIN
    popq %rsi
    movq (%rax),%rcx
    jrcxz 2f
1:  movzbl -1(%rsi,%rcx),%edx
    movq %rdx,(%rax,%rcx,8)
    decq %rcx
    jnz 1b
2:
    END
    retq
