// Resolve reflection against the same structural descriptors as field
// access. Publish only immutable, widened bytes in the literal pool.
.const
LreflectSize:   .asciz "size_of"
LreflectCount:  .asciz "field_count"
LreflectField:  .asciz "field_name"
LreflectName:   .asciz "type_name"
LreflectConst:  .asciz "readonly "
LreflectArray:  .asciz "array["
LreflectStruct: .asciz "struct"
LreflectScalar:
    .asciz "int","float","struct","atomic_i64","chan","i64_buf","f64_buf","u8_buf","str","struct","f32_buf","Range"
.text
LreflectLookup:
    cmpl $TOK_LT,STEP(%r14)
    jne 3f
    leaq LreflectSize(%rip),%rsi
    callq LreflectIs
    je LreflectBytes
    leaq LreflectCount(%rip),%rsi
    callq LreflectIs
    je LreflectFields
    leaq LreflectField(%rip),%rsi
    callq LreflectIs
    je LreflectAt
    jmp 4f
3:  cmpl $TOK_LPAREN,STEP(%r14)
    jne 4f
    leaq LreflectName(%rip),%rsi
    callq LreflectIs
    je LreflectType
4:  clc
    retq
LreflectIs:
    movq %rdx,%rdi
1:  lodsb
    cmpb (%rdi),%al
    jne 2f
    incq %rdi
    testb %al,%al
    jnz 1b
2:  retq

LreflectArg:
    addq $(2*STEP),%r14
    callq Ltype
    callq LcloseTypeArgs
    REQUIRE(TOK_LPAREN)
    andl $~TY_CONST,%eax
    subl $TY_STRUCT_BASE,%eax
    xorl %edi,%edi
    cmpl NSTRUCTS(%r13),%eax
    jae 1f
    imull $STRUCT_SIZE,%eax,%eax
    leaq STRUCTS(%r13,%rax),%rdi
1:  retq
LreflectBytes:
    callq LreflectArg
    movl $8,%eax
    testq %rdi,%rdi
    jz LreflectNumber
    movl ST_COUNT(%rdi),%eax
    shll $3,%eax
    jmp LreflectNumber
LreflectFields:
    callq LreflectArg
    xorl %eax,%eax
    testq %rdi,%rdi
    jz LreflectNumber
    movl ST_COUNT(%rdi),%eax
LreflectNumber:
    REQUIRE(TOK_RPAREN)
    callq Lint
    stc
    retq
LreflectAt:
    callq LreflectArg
    testq %rdi,%rdi
    jz _rx_reject
    cmpl $0,ST_KIND(%rdi)
    jne _rx_reject
    movq 8(%r14),%rax
    REQUIRE(TOK_INT)
    REQUIRE(TOK_RPAREN)
    movl ST_COUNT(%rdi),%ecx
    cmpq %rcx,%rax
    jae _rx_reject
    callq LstdFieldAccess
    shll $4,%eax
    movq ST_FIELDS(%rdi,%rax),%rsi
    movq POOL_END(%r13),%rdx
    leaq 8(%rdx),%rdi
    xorl %r8d,%r8d
    jmp LreflectAppend

LreflectType:
    addq $(2*STEP),%r14
    callq Lexpr
    callq LawaitValue
    REQUIRE(TOK_RPAREN)
    movq POOL_END(%r13),%rdx
    leaq 8(%rdx),%rdi
    testl $TY_CONST,%r12d
    jz 1f
    andl $~TY_CONST,%r12d
    leaq LreflectConst(%rip),%rsi
    callq LreflectWrite
1:  xorl %r8d,%r8d
    leal -ARRAY_BASE(%r12),%eax
    cmpl $(PARAM_BASE-ARRAY_BASE),%eax
    jae 2f
    incl %r8d
    movl %eax,%r12d
    leaq LreflectArray(%rip),%rsi
    callq LreflectWrite
2:  cmpl $TY_RANGE,%r12d
    ja 4f
    leaq LreflectScalar(%rip),%rsi
3:  decl %r12d
    js LreflectAppend
1:  lodsb
    testb %al,%al
    jne 1b
    jmp 3b
4:  leaq LreflectStruct(%rip),%rsi
    leal -TY_STRUCT_BASE(%r12),%eax
    cmpl NSTRUCTS(%r13),%eax
    jae LreflectAppend
    imull $STRUCT_SIZE,%eax,%eax
    cmpl $0,STRUCTS+ST_KIND(%r13,%rax)
    jne LreflectAppend
    movq STRUCTS(%r13,%rax),%rsi
    cmpq STD_WORK(%r13),%rsi
    jb LreflectAppend
    movq (%rsi),%rsi
LreflectAppend:
    callq LreflectWrite
    testl %r8d,%r8d
    jz 1f
    movq $93,(%rdi)
    addq $8,%rdi
1:  movq %rdi,%rax
    subq %rdx,%rax
    shrq $3,%rax
    decq %rax
    movq %rax,(%rdx)
    addq $8,%rdi
    movq %rdi,POOL_END(%r13)
    movq %rdx,%rax
    callq LpoolValue
    stc
    retq
LreflectWrite:
    // Interned names are at most 63 bytes. Leave space for ']' and NUL.
    leaq 528(%rdi),%rcx
    cmpq CODE(%r13),%rcx
    ja _rx_reject
    xorl %eax,%eax
1:  lodsb
    testb %al,%al
    jz 2f
    stosq
    jmp 1b
2:  retq
