// A dynamic receiver is an arena offset tagged with a concrete type.
// Check the trait witness at compile time and the tag before decoding.
LdynamicTarget:
    callq LstructLayout
    cmpl $TOK_KW_DYN,ST_KIND(%rdi)
    jne _rx_reject
    pushq (%rdi)
    callq Ltype
    popq %rdi
    leal -TY_STRUCT_BASE(%rax),%edx
    cmpl NSTRUCTS(%r13),%edx
    jae _rx_reject
    movl $-1,%edx
    callq LtraitWitness
    testq %rsi,%rsi
    jz _rx_reject
    xchgl %eax,%r12d
    callq LpropagateReadonly
    BEGIN
    .byte 0x3c                      // cmpb imm8,%al
    END
    movb %r12b,(%r15)
    incq %r15
    retq

LdynamicDecode:
    BEGIN
    shrq $8,%rax
    leaq -ARENA_SIZE(%r9,%rax),%rax
    END
    callq LvalidateReference
    callq LstructLayout
    movl ST_COUNT(%rdi),%eax
    jmp LvalidateShape

LdynamicIs:
    NEXT
    callq LdynamicTarget
    BEGIN
    sete %al
    movzbl %al,%eax
    END
    xorl %r12d,%r12d
    jmp Lpostfix
LdynamicAs:
    NEXT
    cmpl $TOK_QUESTION,(%r14)
    je LdynamicOption
    callq LdynamicTarget
    BEGIN
    je 1f
    movq %r11,%rsp
    movq $-1,%rdx
    retq
1:
    END
    callq LdynamicDecode
    jmp Lpostfix

LdynamicOption:
    NEXT
    callq LdynamicTarget
    BEGIN
    .byte 0x0f,0x85
    END
    callq Lhole
    pushq %rax
    callq LdynamicDecode
    BEGIN
    movl $1,%ecx
    END
    callq Ljump
    xchgq %rax,(%rsp)
    callq Lbind
    BEGIN
    xorl %eax,%eax
    xorl %ecx,%ecx
    END
    popq %rax
    callq Lbind
    // Resolve Option by its declared layout. A user enum with a
    // different tag order must never be interpreted as the std type.
    leaq ENUMS(%r13),%rdi
    movl NENUMS(%r13),%ecx
    movabsq $0x6e6f6974704f,%rdx
1:  decl %ecx
    js _rx_reject
    movq EN_NAME(%rdi),%rax
    cmpq %rdx,(%rax)
    je 2f
    addq $EN_SIZE,%rdi
    jmp 1b
2:  callq LoptionLayout
    movq $-1,%rax
    shlq $32,%rax
    movl %r12d,%edx
    andl $~TY_CONST,%edx
    orq %rdx,%rax
    callq LenumSpecialize
    andl $TY_CONST,%r12d
    orl %eax,%r12d
    callq LstoreVariant
    jmp Lpostfix

// Unlike an enum arm, a type pattern only covers one implementation.
// A match (unlike if-let) must still include a catch-all arm.
LdynamicArm:
    cmpl $TOK_KW_IS,(%r14)
    je LdynamicBinding
    movq 8(%r14),%rax
    REQUIRE(TOK_IDENT)
    cmpw $95,(%rax)
    jne _rx_reject
    jmp LcoverAll
LdynamicBinding:
    NEXT
    callq LdynamicTarget
    BEGIN
    .byte 0x0f,0x85
    END
    callq Lhole
    leaq M_MISS(%rbx),%rdi
    callq LarmLink
    callq LdynamicDecode
    movq 8(%r14),%rax
    REQUIRE(TOK_IDENT)
    cmpw $95,(%rax)
    je 1f
    xorl %edx,%edx
    callq Ldeclare
    callq Lstore
1:  retq
