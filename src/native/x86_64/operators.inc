// eax operator, edx lhs type, r12d rhs type. Binary operations consume
// exactly one saved word, leaving the result bits in the generated rax.
Lbinary:
    cmpl $TY_FLOAT,%edx
    ja LreferenceBinary
    cmpl $TY_FLOAT,%r12d
    ja LreverseMultiply
    BEGIN
    popq %rcx
    END
    movl %edx,%edi
    orl %r12d,%edi
    jnz Lfloating
    cmpl $TOK_PLUS,%eax
    jne 1f
    BEGIN
    addq %rcx,%rax
    END
    retq
1:  cmpl $TOK_MINUS,%eax
    jne 1f
    BEGIN
    subq %rax,%rcx
    movq %rcx,%rax
    END
    retq
1:  cmpl $TOK_STAR,%eax
    jne 1f
    BEGIN
    imulq %rcx,%rax
    END
    retq
1:  cmpl $TOK_SLASH,%eax
    je Ldivide
    cmpl $TOK_PERCENT,%eax
    je Ldivide
    cmpl $TOK_AMP,%eax
    jne 1f
    BEGIN
    andq %rcx,%rax
    END
    retq
1:  cmpl $TOK_CARET,%eax
    jne 1f
    BEGIN
    xorq %rcx,%rax
    END
    retq
1:  cmpl $TOK_PIPE,%eax
    jne 1f
    BEGIN
    orq %rcx,%rax
    END
    retq
1:  cmpl $TOK_SHL,%eax
    jne 1f
    BEGIN
    xchgq %rax,%rcx
    shlq %cl,%rax
    END
    retq
1:  cmpl $TOK_SHR,%eax
    jne 1f
    BEGIN
    xchgq %rax,%rcx
    sarq %cl,%rax
    END
    retq
1:
LwordCompare:
    BEGIN
    cmpq %rax,%rcx
    END
    leaq Licc(%rip),%rdx
    jmp Lcompare
LreferenceBinary:
    cmpl $TY_STR,%edx
    je LstringBinary
    movl %edx,%ecx
    andl $~TY_CONST,%ecx
    cmpl $TY_STRUCT_BASE,%ecx
    jae LnominalBinary
    cmpl $TY_F32_BUF,%ecx
    je LbufferCompare
    subl $TY_I64_BUF,%ecx
    cmpl $(TY_U8_BUF-TY_I64_BUF),%ecx
    ja _rx_reject
// Identity only. No ordering, mixed element types or integer coercion.
LbufferCompare:
    cmpl $TOK_EQEQ,%eax
    je 1f
    cmpl $TOK_NEQ,%eax
    jne _rx_reject
1:  xorl %r12d,%edx
    andl $~TY_CONST,%edx
    jnz _rx_reject
    BEGIN
    popq %rcx
    END
    jmp LwordCompare
Ldivide:
    BEGIN
    xchgq %rax,%rcx
    testq %rcx,%rcx
    jnz 1f
    movq %r11,%rsp
    movl $-1,%edx
    retq
1:  cmpq $-1,%rcx
    jne 2f
    negq %rax
    xorl %edx,%edx
    jmp 3f
2:  cqto
    idivq %rcx
3:
    END
    cmpl $TOK_PERCENT,%eax
    jne 1f
    BEGIN
    movq %rdx,%rax
    END
1:  retq
Lfloating:
    testl %edx,%edx
    jnz 1f
    BEGIN
    cvtsi2sdq %rcx,%xmm0
    END
    jmp 2f
1:  BEGIN
    movq %rcx,%xmm0
    END
2:  testl %r12d,%r12d
    jnz 1f
    BEGIN
    cvtsi2sdq %rax,%xmm1
    END
    jmp 2f
1:  BEGIN
    movq %rax,%xmm1
    END
2:  cmpl $TOK_PLUS,%eax
    jne 1f
    BEGIN
    addsd %xmm1,%xmm0
    END
    jmp Lpack
1:  cmpl $TOK_MINUS,%eax
    jne 1f
    BEGIN
    subsd %xmm1,%xmm0
    END
    jmp Lpack
1:  cmpl $TOK_STAR,%eax
    jne 1f
    BEGIN
    mulsd %xmm1,%xmm0
    END
    jmp Lpack
1:  cmpl $TOK_SLASH,%eax
    jne 1f
    BEGIN
    divsd %xmm1,%xmm0
    END
Lpack:
    BEGIN
    movq %xmm0,%rax
    END
    movl $TY_FLOAT,%r12d
    retq
1:  BEGIN
    ucomisd %xmm1,%xmm0
    END
    leaq Lfcc(%rip),%rdx
Lcompare:
    subl $TOK_EQEQ,%eax
    cmpl $5,%eax
    ja _rx_reject
    movzbl (%rdx,%rax),%edx
    BEGIN
    .byte 0x0f
    END
    movb %dl,(%r15)
    movb $0xc0,1(%r15)
    addq $2,%r15
    testb $0x40,%dl
    jz Lwiden
    andb $0xbf,-2(%r15)
    cmpl $1,%eax
    je 1f
    BEGIN
    setnp %cl
    andb %cl,%al
    END
    jmp Lwiden
1:  BEGIN
    setp %cl
    orb %cl,%al
    END
Lwiden:
    BEGIN
    movzbl %al,%eax
    END
    xorl %r12d,%r12d
    retq
// setcc opcodes in token order. Bit 6 marks unordered-sensitive results.
Licc: .byte 0x94,0x95,0x9c,0x9e,0x9f,0x9d
Lfcc: .byte 0xd4,0xd5,0xd2,0xd6,0x97,0x93
