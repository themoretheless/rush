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
    // Arrays carry the element type above ARRAY_BASE. Their descriptors
    // have identity even when elements define an equality overload.
    leal -ARRAY_BASE(%rcx),%edi
    cmpl $(TY_STRUCT_BASE+STRUCT_LIMIT),%edi
    jb LbufferCompare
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
// c + a*b and c - a*b round once, as on ARM64. The product has just been
// emitted and is the whole right operand. eax operator, edx lhs type.
// CF set leaves the operands to Lbinary.
LfuseProduct:
    cmpq %r15,PRODUCT_END(%r13)
    jne 8f
    cmpl $TY_FLOAT,%edx
    jne 8f
    cmpl $TOK_PLUS,%eax
    je 1f
    cmpl $TOK_MINUS,%eax
    jne 8f
1:  movq $0,PRODUCT_END(%r13)
    subq $9,%r15                // mulsd %xmm1,%xmm0 ; movq %xmm0,%rax
    pushq %rax
    BEGIN
    popq %rcx
    movq %rcx,%xmm2
    END
    testl $RX_EMIT,FEATURES(%r13)
    jnz 2f
    callq _rx_fma_state
    cmpl $2,%eax
    jne 3f
    callq LfuseInline
    jmp 7f
    // The machine that runs the program decides
2:  movl $REF_FMA,%eax
    callq Lfixup
    BEGIN
    cmpl $2,(%rax)
    .byte 0x0f,0x85             // jne to the call
    END
    callq Lhole
    popq %rdx
    pushq %rax
    pushq %rdx
    movl %edx,%eax
    callq LfuseInline
    callq Ljump
    popq %rdx
    xchgq %rax,(%rsp)
    pushq %rdx
    callq Lbind
    callq LfuseSign
    BEGIN
    movq 8(%rax),%rax
    END
    callq LhostSequence
    popq %rdx
    popq %rax
    pushq %rdx
    callq Lbind
    jmp 7f
3:  callq LfuseSign
    leaq _rx_fma_call(%rip),%rax
    callq Limm
    callq LhostSequence
7:  popq %rax
    callq Lpack
    clc
    retq
8:  stc
    retq
// The operator is the word above the return address
LfuseInline:
    cmpl $TOK_PLUS,8(%rsp)
    jne 1f
    BEGIN
    vfmadd213sd %xmm2,%xmm1,%xmm0
    END
    retq
1:  BEGIN
    vfnmadd213sd %xmm2,%xmm1,%xmm0
    END
    retq
LfuseSign:
    cmpl $TOK_PLUS,8(%rsp)
    je 1f
    BEGIN
    movq %xmm0,%rcx
    btcq $63,%rcx
    movq %rcx,%xmm0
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
    callq Lpack
    movq %r15,PRODUCT_END(%r13)
    retq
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
    ja LtypeError               // % & ^ << >> take integers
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
