// A getter sees the original receiver qualifier. A projection from a
// readonly receiver cannot be used as a writable reference.
LopReadIndex:
    pushq %r12
    BEGIN
    pushq %rax
    END
    REQUIRE(TOK_LBRACKET)
    callq Lexpr
    callq LawaitValue
    REQUIRE(TOK_RBRACKET)
    movl (%rsp),%edx
    movl $OP_GET,%eax
    callq LopResolve
    callq LopCallBinary
    popq %rax
    jmp LpropagateReadonly

// Setters accept a simple assignment only. The receiver was checked by
// LwritePath. Evaluate the key once and transfer a bare mutable RHS.
LopSetIndex:
    movl %r12d,%edx
    movl $OP_SET,%eax
    callq LopResolve
    testq %rax,%rax
    jz _rx_reject
    cmpw $3,F_COUNT(%rax)
    jne _rx_reject
    testw $1,F_MUT(%rax)
    jz _rx_reject
    pushq %rbx
    movq %rax,%rbx
    pushq $0
    pushq $0
    xorl %ecx,%ecx
    callq LcheckArgType
    movw %r12w,(%rsp)
    BEGIN
    pushq %rax
    END
    REQUIRE(TOK_LBRACKET)
    callq Lexpr
    callq LawaitValue
    REQUIRE(TOK_RBRACKET)
    REQUIRE(TOK_EQ)
    movl $1,%ecx
    callq LcheckArgType
    movw %r12w,2(%rsp)
    BEGIN
    pushq %rax
    END
    callq LexprMove
    callq LawaitValue
    testl $4,FEATURES(%r13)
    jz 1f
    cmpl $TY_FLOAT,%r12d
    ja _rx_reject
1:  movl $2,%ecx
    callq LcheckArgType
    movw %r12w,4(%rsp)
    popq %rdx
    jmp LopDispatch
