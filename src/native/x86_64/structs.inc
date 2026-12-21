// A structure is a fixed-size record in the execution arena. Its layout
// is resolved once during signature indexing. No names survive compilation.
LstructByName:
    leaq STRUCTS(%r13),%rdi
    xorl %eax,%eax
1:  cmpl NSTRUCTS(%r13),%eax
    jae 2f
    cmpq %rdx,(%rdi)
    je 3f
    incl %eax
    addq $STRUCT_SIZE,%rdi
    jmp 1b
2:  xorl %eax,%eax
    retq
3:  addl $TY_STRUCT_BASE,%eax
    retq
LskipStruct:
    cmpl $TOK_LT,(2*STEP)(%r14)
    je LskipFamily
    NEXT
    movq 8(%r14),%rdx
    callq LstructByName
    testl %eax,%eax
    jz _rx_reject
    cmpq %r14,ST_END(%rdi)
    jbe _rx_reject
    movq ST_END(%rdi),%r14
    jmp Lstatements
LstructSignature:
    NEXT
    movq 8(%r14),%rdx
    REQUIRE(TOK_IDENT)
    callq LenumLookup
    testl %eax,%eax
    jnz _rx_reject
    cmpl $TOK_LT,(%r14)
    je LgenericStruct
    callq LstructByName
    testl %eax,%eax
    jz 8f
    cmpq %r14,ST_END(%rdi)
    jne _rx_reject
    jmp 7f
8:  cmpq STD_WORK(%r13),%r14
    jb _rx_reject
    cmpl $STRUCT_LIMIT,NSTRUCTS(%r13)
    jae _rx_reject
    incl NSTRUCTS(%r13)
7:
    movq %rdi,%rbx
    movq %rdx,(%rbx)
    leaq (-2*STEP)(%r14),%rdx
    cmpq TOKENS(%r13),%rdx
    jbe 9f
    cmpl $TK_READONLY,-STEP(%rdx)
    jne 9f
    movl $(1|ST_READING),ST_READONLY(%rbx)
9:  callq LreadStructFields
    testl $ST_NEEDS_COPY,ST_READONLY(%rbx)
    jz 1f
    testl $2,ST_READONLY(%rbx)
    jz _rx_reject
1:  andl $~(ST_READING|ST_NEEDS_COPY),ST_READONLY(%rbx)
    movq %r14,ST_END(%rbx)
    jmp LscanFn

// Shared by ordinary declarations, generic validation and specialization.
LreadStructFields:
    REQUIRE(TOK_LBRACE)
1:  cmpl $TOK_RBRACE,(%r14)
    je 3f
    movl ST_COUNT(%rbx),%ecx
    cmpl $32,%ecx
    jae _rx_reject
    shll $4,%ecx
    callq LstdNoteField
    // A field actually named "pub" is followed immediately by a colon.
    cmpl $TOK_IDENT,(%r14)
    jne 4f
    movq 8(%r14),%rax
    cmpl $0x00627570,(%rax)
    jne 4f
    cmpl $TOK_COLON,STEP(%r14)
    je 4f
    NEXT
4:  cmpl $TK_READONLY,(%r14)
    jne 5f
    movl $1,ST_FIELDS+12(%rbx,%rcx)
    NEXT
5:
    movq 8(%r14),%rax
    REQUIRE(TOK_IDENT)
    callq LuniqueField
    movq %rax,ST_FIELDS(%rbx,%rcx)
    REQUIRE(TOK_COLON)
    callq Ltype
    movl %eax,ST_FIELDS+8(%rbx,%rcx)
    incl ST_COUNT(%rbx)
    cmpl $TOK_COMMA,(%r14)
    jne 3f
    NEXT
    jmp 1b
3:  REQUIRE(TOK_RBRACE)
    movq %rbx,%rdx
    jmp LclassifyShape

LuniqueField:
    xorl %edx,%edx
1:  cmpl %ecx,%edx
    je 2f
    cmpq %rax,ST_FIELDS(%rbx,%rdx)
    je _rx_reject
    addl $16,%edx
    jmp 1b
2:  retq

// All nominal and structural types share a descriptor table.
LstructLayout:
    movl %r12d,%edi
    andl $~TY_CONST,%edi
    subl $TY_STRUCT_BASE,%edi
    cmpl NSTRUCTS(%r13),%edi
    jae _rx_reject
    imull $STRUCT_SIZE,%edi,%edi
    leaq STRUCTS(%r13,%rdi),%rdi
    retq

// r12d = owner type. Return field index in eax and type in r12d.
Lfield:
    callq LstructLayout
    cmpl $TOK_RPAREN,ST_KIND(%rdi)
    jne LnamedField
    movq 8(%r14),%rax
    REQUIRE(TOK_INT)
    movl ST_COUNT(%rdi),%ecx
    cmpq %rcx,%rax
    jae _rx_reject
    jmp LfieldType
LnamedField:
    movq 8(%r14),%rdx
    REQUIRE(TOK_IDENT)
    xorl %eax,%eax
1:  cmpl ST_COUNT(%rdi),%eax
    jae LunknownField
    movl %eax,%ecx
    shll $4,%ecx
    cmpq ST_FIELDS(%rdi,%rcx),%rdx
    je LfieldType
    incl %eax
    jmp 1b
LfieldType:
    callq LstdFieldAccess
    movl %eax,%ecx
    shll $4,%ecx
    pushq %rax
    movl %r12d,%eax
    movl ST_FIELDS+8(%rdi,%rcx),%r12d
    callq LpropagateReadonly
    popq %rax
    retq
LfieldAddress:
    NEXT
    callq LvalidateReference
    callq Lfield
    // edx controls replacement of this slot only. The referenced value
    // has its own qualifier, including through a readonly projection.
    movl ST_FIELDS+12(%rdi,%rcx),%edx
    orl ST_READONLY(%rdi),%edx
    pushq %rax
    movl ST_COUNT(%rdi),%eax
    callq LvalidateShape
    popq %rax
    BEGIN
    .byte 0x48,0x05
    END
    leal 8(,%rax,8),%eax
    EMIT32
    xorl %eax,%eax
    retq

// Confirm the descriptor matches the size of the referenced object.
LvalidateShape:
    BEGIN
    .byte 0x48,0x83,0x38
    END
    movb %al,(%r15)
    incq %r15
    BEGIN
    je 1f
    movq %r11,%rsp
    movq $-1,%rdx
    retq
1:
    END
    retq

// Only equality and inequality observe identity. No integer conversion,
// ordering or diagnostic may expose the value of a pointer.
LstructCompare:
    cmpl $TOK_EQEQ,%eax
    je 1f
    cmpl $TOK_NEQ,%eax
    jne _rx_reject
1:  andl $~TY_CONST,%edx
    subl $TY_STRUCT_BASE,%edx
    cmpl NSTRUCTS(%r13),%edx
    jae _rx_reject
    callq LstructLayout
    BEGIN
    popq %rcx
    END
    jmp LwordCompare

// A small readonly nominal structure has value semantics in an array.
// Reading a field directly never needs to materialize an independent copy.
LcopyArrayValue:
    movl %r12d,%eax
    andl $~TY_CONST,%eax
    cmpl $TY_STRUCT_BASE,%eax
    jb 1f
    callq LstructLayout
    cmpl $0,ST_KIND(%rdi)
    jne 1f
    testl $1,ST_READONLY(%rdi)
    jz 1f
    movl ST_COUNT(%rdi),%eax
    decl %eax
    cmpl $16,%eax
    jb LcopyShape
1:  retq

LcopyShape:
    callq LvalidateReference
    callq LstructLayout
    movl ST_COUNT(%rdi),%eax
    callq LvalidateShape
    BEGIN
    pushq %rax
    END
    callq Limm
    callq Lallocate
    BEGIN
    popq %rsi
    movq (%rax),%rcx
    leaq 8(%rax),%rdi
    addq $8,%rsi
    rep movsq
    END
    retq

LstructLiteral:
    callq LstdLiteralAccess
    pushq %rbx
    pushq $0                     // explicitly initialized fields
    movl %eax,%ebx
    NEXT
    REQUIRE(TOK_LBRACE)
    cmpl $TOK_DOTDOT,(%r14)
    jne 5f
    NEXT
    callq LexprMove
    callq LawaitValue
    cmpl %ebx,%r12d
    jne _rx_reject
    callq LcopyShape
    movq $-1,(%rsp)
    cmpl $TOK_RBRACE,(%r14)
    je 7f
    REQUIRE(TOK_COMMA)
    jmp 7f
5:  movl ST_COUNT(%rdi),%eax
    callq Limm
    callq Lallocate
7:
    BEGIN
    pushq %rax
    END
1:  cmpl $TOK_RBRACE,(%r14)
    je 2f
    movl %ebx,%r12d
    callq Lfield
    // As on ARM64, evaluate fields in order. A later initializer for the
    // same field replaces the earlier value without skipping its effects.
    btsq %rax,(%rsp)
    pushq %rax
    pushq %r12
    cmpl $TOK_COLON,(%r14)
    jne 3f
    NEXT
    callq LexprStore
    jmp 4f
3:  movq -8(%r14),%rax
    callq Llookup
    testl %eax,%eax
    js LmissingLocal
    callq Lload
    leaq -STEP(%r14),%rdx
    callq LmoveStore
4:  popq %rax
    callq Lconvert
    popq %rax
    callq LstoreFixedSlot
    cmpl $TOK_COMMA,(%r14)
    jne 2f
    NEXT
    jmp 1b
2:  REQUIRE(TOK_RBRACE)
    BEGIN
    popq %rax
    END
    movl %ebx,%r12d
    popq %rdx
    popq %rbx
LcheckMissingFields:
    cmpq $-1,%rdx
    je 3f
    // Omitted scalars are zero. An omitted nested record remains nullable
    // until access. A missing handle or dyn receiver is a type error.
    callq LstructLayout
    movl ST_COUNT(%rdi),%ecx
1:  decl %ecx
    js 3f
    btl %ecx,%edx
    jc 1b
    movl %ecx,%eax
    shll $4,%eax
    movl ST_FIELDS+8(%rdi,%rax),%eax
    andl $~TY_CONST,%eax
    cmpl $TY_FLOAT,%eax
    jbe 1b
    subl $TY_STRUCT_BASE,%eax
    cmpl NSTRUCTS(%r13),%eax
    jae LomittedField
    imull $STRUCT_SIZE,%eax,%eax
    cmpl $TOK_KW_DYN,STRUCTS+ST_KIND(%r13,%rax)
    je LomittedField
    cmpl $TOK_KW_FN,STRUCTS+ST_KIND(%r13,%rax)
    je LomittedField
    jmp 1b
3:  retq
