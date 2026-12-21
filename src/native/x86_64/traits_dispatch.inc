// Dynamic receivers fit one ordinary argument slot. The low byte selects
// an implementation, and the high bits store a validated arena offset.
// There is no vtable pointer in guest memory and no box allocation.
LdynType:
    pushq %rcx
    REQUIRE(TOK_KW_DYN)
    movq 8(%r14),%rdx
    REQUIRE(TOK_IDENT)
    callq LtraitLookup
    testq %rdi,%rdi
    jz _rx_reject
    cmpq $0,TR_PARAM(%rdi)
    jne _rx_reject
    cmpq $0,TR_ASSOC(%rdi)
    jne _rx_reject
    movl TR_TYPE(%rdi),%eax
    popq %rcx
    retq
LdynLiteral:
    callq LdynType
    pushq %rax
    REQUIRE(TOK_LPAREN)
    callq LexprMove
    REQUIRE(TOK_RPAREN)
    popq %rax
    jmp Lconvert

// Record and array stores push their declared field type before parsing
// the initializer. A non-mut generic parameter gives a readonly view for
// ordinary reads, but can transfer its original owner to a dyn slot.
// Never transfer a projection, readonly input, local alias or capture.
LexprStore:
    pushq %r14
    callq Lexpr
    popq %rdx
LmoveStore:
    cmpw $0,FRAME_DYN_TRANSFER(%rbp)
    je LmoveBare
    testl $TY_CONST,%r12d
    jz LmoveBare
    leaq STEP(%rdx),%rax
    cmpq %r14,%rax
    jne LmoveBare
    cmpl $TOK_IDENT,(%rdx)
    jne LmoveBare
    movl 8(%rsp),%eax
    subl $TY_STRUCT_BASE,%eax
    cmpl NSTRUCTS(%r13),%eax
    jae LmoveBare
    imull $STRUCT_SIZE,%eax,%eax
    cmpl $TOK_KW_DYN,STRUCTS+ST_KIND(%r13,%rax)
    jne LmoveBare
    pushq %rdx
    movq 8(%rdx),%rax
    callq Llookup
    popq %rdx
    cmpl $PARAM_LIMIT,%eax
    jae LmoveBare
    btl %eax,FRAME_DYN_TRANSFER(%rbp)
    jnc LmoveBare
    andl $~TY_CONST,%r12d
    jmp LmoveBare

LconvertDyn:
    testl $RX_TRAITS,FEATURES(%r13)
    jz LconversionError
    // Sessions use pointer comparisons to detect temporary values.
    // An encoded offset cannot participate in that protocol.
    testl $4,FEATURES(%r13)
    jnz LconversionError
    movl %eax,%edi
    andl $~TY_CONST,%edi
    subl $TY_STRUCT_BASE,%edi
    cmpl NSTRUCTS(%r13),%edi
    jae LconversionError
    imull $STRUCT_SIZE,%edi,%edi
    cmpl $TOK_KW_DYN,STRUCTS+ST_KIND(%r13,%rdi)
    jne LconversionError
    movq STRUCTS(%r13,%rdi),%rdi
    testl $TY_CONST,%r12d
    jz 1f
    testl $TY_CONST,%eax
    jz _rx_reject
1:  pushq %rax
    movl %r12d,%eax
    andl $~TY_CONST,%eax
    movl $-1,%edx
    callq LtraitWitness
    testq %rsi,%rsi
    jz _rx_reject
    callq LvalidateReference
    callq LstructLayout
    movl ST_COUNT(%rdi),%eax
    callq LvalidateShape
    BEGIN
    subq %r9,%rax
    addq $ARENA_SIZE,%rax
    shlq $8,%rax
    .byte 0x0c                  // or imm8,%al
    END
    movb %r12b,(%r15)
    incq %r15
    popq %r12
    retq

// A typed receiver may bind a later argument's T to dyn Trait. Perform
// that conversion before recording the argument tuple, so all subsequent
// calls go through the same generic specialization and ownership checks.
LtraitArgument:
    testl %ecx,%ecx
    jz 9f
    cmpw F_COUNT(%rbx),%cx
    jae _rx_reject
    cmpq $0,F_TPARAMS(%rbx)
    je 9f
    btw %cx,F_TASKS(%rbx)
    jc 9f
    movzwl F_TYPES(%rbx,%rcx,2),%edx
    subl $PARAM_BASE,%edx
    cmpl $8,%edx
    jae 9f
    movzwl F_TYPES(%rbx),%eax
    subl $TY_STRUCT_BASE,%eax
    cmpl NSTRUCTS(%r13),%eax
    jae 9f
    imull $STRUCT_SIZE,%eax,%eax
    leaq STRUCTS(%r13,%rax),%rdi
    movzwl 16(%rsp),%eax
    subl $TY_STRUCT_BASE,%eax
    cmpl NSTRUCTS(%r13),%eax
    jae 9f
    imull $STRUCT_SIZE,%eax,%eax
    leaq STRUCTS(%r13,%rax),%rsi
    movq (%rdi),%rax
    cmpq (%rsi),%rax
    jne 9f
    subq STD_WORK(%r13),%rax
    subq $STD_FAMILIES,%rax
    cmpq $(STD_FAMILY_LIMIT*16),%rax
    jae 9f
    cmpl ST_ARITY(%rdi),%edx
    jae 9f
    cmpl ST_ARITY(%rsi),%edx
    jae 9f
    leal PARAM_BASE(%rdx),%eax
    cmpl %eax,ST_ARGS(%rdi,%rdx,4)
    jne 9f
    movl ST_ARGS(%rsi,%rdx,4),%eax
    leal -TY_STRUCT_BASE(%rax),%edi
    cmpl NSTRUCTS(%r13),%edi
    jae 9f
    imull $STRUCT_SIZE,%edi,%edi
    cmpl $TOK_KW_DYN,STRUCTS+ST_KIND(%r13,%rdi)
    jne 9f
    pushq %rcx
    callq Lconvert
    popq %rcx
9:  retq

// Each dynamic method has one shared, closed dispatch entry. The calling
// convention already places self below all the remaining arguments. Swap
// in the validated concrete receiver and tail-jump to its compiled method.
// A missing or unrecognized tag unwinds through the ordinary JIT fault path.
LdynThunk:
    callq Ljump
    pushq %rax
    movq %r15,F_ENTRY(%rbx)
    movzwl F_COUNT(%rbx),%eax
    shll $3,%eax
    BEGIN
    .byte 0x48,0x8b,0x84,0x24    // mov disp32(%rsp),%rax
    END
    EMIT32
    BEGIN
    movzbl %al,%ecx
    shrq $8,%rax
    leaq -ARENA_SIZE(%r9,%rax),%rax
    .byte 0x48,0x89,0x84,0x24    // mov %rax,disp32(%rsp)
    END
    EMIT32
    movzbl F_VIRTUAL(%rbx),%eax
    decl %eax
    imull $TR_SIZE,%eax,%eax
    leaq TR_TABLE(%r13,%rax),%rax
    pushq %rax
    pushq $0
1:  movl (%rsp),%eax
    cmpl TI_COUNT(%r13),%eax
    jae 4f
    incl (%rsp)
    imull $TI_SIZE,%eax,%eax
    leaq TI_TABLE(%r13,%rax),%rdi
    movq TI_TRAIT(%rdi),%rax
    cmpq 8(%rsp),%rax
    jne 1b
    movl TI_SELF(%rdi),%r8d
    movq (%rbx),%rdx
    callq LfindMember
    testq %rax,%rax
    jz _rx_reject
    pushq %rbx
    movl F_SCOPED(%rbx),%ecx
    movq %rax,%rbx
    movq F_TYPES(%rbx),%rdx
    movq F_TYPES+8(%rbx),%rdi
    movq F_TYPES+16(%rbx),%r8
    movq F_TYPES+24(%rbx),%r9
    pushq $0                        // no implicit ownership transfer
    callq LselectFunction
    popq %rax
    jnc 2f
    callq Lmaterialize
2:  BEGIN
    .byte 0x80,0xf9              // cmp imm8,%cl
    END
    movb F_OWNER(%rbx),%al
    movb %al,(%r15)
    incq %r15
    BEGIN
    .byte 0x0f,0x84              // je rel32
    END
    movq F_ENTRY(%rbx),%rax
    callq Lback
    popq %rbx
    jmp 1b
4:  BEGIN
    movq %r11,%rsp
    movq $-1,%rdx
    retq
    END
    addq $16,%rsp
    popq %rax
    jmp Lbind
