// The postfix operator propagates only a compatible failure variant.
// Check both the family and the layout before reusing its unchanged
// descriptor. Success may change the payload type across the call.
LtryPayload:
    testl $RX_LOCKED,FEATURES(%r13)
    jnz _rx_reject
    // A stage yields the value of one element, not that of the function.
    cmpl $0,STAGE_DEPTH(%rbp)
    jne _rx_reject
    cmpq $0,REGIONS(%rbp)
    jne _rx_reject
    NEXT
    callq LawaitValue
    callq LvalidateVariant
    callq LenumLayout
    pushq %r12
    pushq %rdi
    movl RETTYPE(%rbp),%r12d
    callq LenumLayout
    popq %rsi
    popq %r12
    movq EN_NAME(%rsi),%rax
    cmpq %rax,EN_NAME(%rdi)
    jne _rx_reject
    cmpl $2,EN_COUNT(%rdi)
    jne _rx_reject
    movabsq $0x6e6f6974704f,%rcx    // Option
    cmpq %rcx,(%rax)
    jne 1f
    callq LoptionLayout
    movl $1,%eax
    jmp 2f
1:  movabsq $0x746c75736552,%rcx    // Result
    cmpq %rcx,(%rax)
    jne _rx_reject
    cmpl $2,EN_ARITY(%rdi)
    jne _rx_reject
    cmpl $-2,EN_FIELDS+8(%rdi)
    jne _rx_reject
    cmpl $-3,EN_FIELDS+24(%rdi)
    jne _rx_reject
    movq EN_FIELDS(%rdi),%rax
    cmpq $0x6b4f,(%rax)
    jne _rx_reject
    movq EN_FIELDS+16(%rdi),%rax
    cmpq $0x727245,(%rax)
    jne _rx_reject
    movl EN_ARG1(%rsi),%eax
    cmpl EN_ARG1(%rdi),%eax
    jne _rx_reject
    testl $TY_CONST,%r12d
    jz 3f
    testl $TY_CONST,RETTYPE(%rbp)
    jnz 3f
    callq LmakeReadonly
    cmpl EN_ARG1(%rdi),%eax
    jne _rx_reject
3:  xorl %eax,%eax
2:  pushq %rsi
    BEGIN
    .byte 0x48,0x83,0x78,0x08
    END
    movb %al,(%r15)
    incq %r15
    BEGIN
    .byte 0x0f,0x84
    END
    callq Lhole
    pushq %rax
    callq Lepilogue
    popq %rax
    callq Lbind
    popq %rsi
    movl %r12d,%eax
    movl EN_ARG0(%rsi),%r12d
    cmpl $-1,%r12d
    je _rx_reject
    callq LpropagateReadonly
    BEGIN
    movq 16(%rax),%rax
    END
    jmp Lpostfix

LoptionLayout:
    cmpl $2,EN_COUNT(%rdi)
    jne _rx_reject
    cmpl $1,EN_ARITY(%rdi)
    jne _rx_reject
    cmpl $-1,EN_FIELDS+8(%rdi)
    jne _rx_reject
    cmpl $-2,EN_FIELDS+24(%rdi)
    jne _rx_reject
    movq EN_FIELDS(%rdi),%rax
    cmpq $0x656e6f4e,(%rax)
    jne _rx_reject
    movq EN_FIELDS+16(%rdi),%rax
    cmpq $0x656d6f53,(%rax)
    jne _rx_reject
    retq
