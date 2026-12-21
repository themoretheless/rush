// Non-escaping lambdas have a compiler-only handle. The call site passes
// its frame as a hidden final stack word. Captures use private slots in
// that frame so subsequent writes do not change the saved values.
#define F_CAPTURES F_DEFAULTS
LlambdaStart:
    cmpl $-1,(%rsp)
    jne LordinaryBinding
    cmpl $TOK_LPAREN,(%r14)
    jne LordinaryBinding
    cmpl $TOK_RPAREN,STEP(%r14)
    jne 1f
    cmpl $TOK_FAT_ARROW,(2*STEP)(%r14)
    je LlambdaBinding
    jmp LordinaryBinding
1:  cmpl $TOK_IDENT,STEP(%r14)
    jne LordinaryBinding
    cmpl $TOK_COLON,(2*STEP)(%r14)
    jne LordinaryBinding
LlambdaBinding:
    GUARD
    cmpl $0,16(%rsp)
    jne _rx_reject
    addq $8,%rsp
    pushq %rbx
    callq LnewLambda
    NEXT
    callq LlambdaParameters
    callq LcompileLambda
    movl F_ID(%rbx),%r12d
    popq %rbx
    popq %rax
    popq %rdx
    callq Ldeclare
    xorl %eax,%eax
    callq Lint
    jmp Lstatements

LlambdaParameters:
    movq %r14,F_PARAMS(%rbx)
    cmpl $TOK_RPAREN,(%r14)
    je 3f
1:  movzwl F_COUNT(%rbx),%ecx
    cmpl $PARAM_LIMIT,%ecx
    jae _rx_reject
    movq F_PARAMS(%rbx),%rdi
    movq 8(%r14),%rdx
2:  cmpq %r14,%rdi
    je 4f
    cmpq 8(%rdi),%rdx
    je _rx_reject
    addq $(4*STEP),%rdi
    jmp 2b
4:  REQUIRE(TOK_IDENT)
    REQUIRE(TOK_COLON)
    cmpb $3,F_LAMBDA(%rbx)
    jne 5f
    // A one-token parameter keeps the duplicate check's stride exact.
    pushq %rcx
    leaq STEP(%r14),%rax
    pushq %rax
    callq LdelegateScalar
    popq %rcx
    cmpq %r14,%rcx
    jne _rx_reject
    popq %rcx
    jmp 6f
5:  movl (%r14),%eax
    subl $TK_INT_CAST,%eax
    cmpl $TY_FLOAT,%eax
    ja _rx_reject
    NEXT
6:  movw %ax,F_TYPES(%rbx,%rcx,2)
    movw %ax,F_ACTUAL(%rbx,%rcx,2)
    incw F_COUNT(%rbx)
    cmpl $TOK_COMMA,(%r14)
    jne 3f
    NEXT
    jmp 1b
3:  REQUIRE(TOK_RPAREN)
    REQUIRE(TOK_FAT_ARROW)
    retq

LnewLambda:
    orl $SCRATCH_BLOCKED,FRAME_SCRATCH(%rbp)
    andl $~RX_LOCAL,FEATURES(%r13) // the body may be invoked repeatedly
    callq LreserveFunction
    leal LAMBDA_BASE(%rax),%ecx
    imull $FN_SIZE,%eax,%eax
    leaq FUNCTIONS(%r13,%rax),%rbx
    movl %ecx,F_ID(%rbx)
    movb $1,F_LAMBDA(%rbx)
    movl $-1,F_RETURN(%rbx)
    movl FRAME_OWNER(%rbp),%eax
    movl %eax,F_OWNER(%rbx)
    retq

LcompileLambda:
    movq %r14,F_BODY(%rbx)
    callq Lmaterialize
    cmpl $TY_FLOAT,F_RETURN(%rbx)
    ja _rx_reject
    movq F_END(%rbx),%r14
    // Materialize captures exactly once, after jumping over the body.
    xorl %r8d,%r8d
1:  cmpq $64,%r8
    je 2f
    cmpb $0,F_CAPTURES(%rbx,%r8)
    je 3f
    movl %r8d,%eax
    callq Lload
    movzbl F_CAPTURES(%rbx,%r8),%eax
    decl %eax
    callq Lstore
3:  incq %r8
    jmp 1b
2:  retq

// Frame loans never outlive the immediate lexical parent. Delegates
// instead resolve a snapshot through their chain of environments.
LcaptureTarget:
    movl $2,%r9d
    jmp LborrowParent
LlambdaWrite:
    movl $1,%r9d
    jmp LborrowParent
LlambdaCapture:
    xorl %r9d,%r9d
LborrowParent:
    movq LAMBDA_FN(%rbp),%r8
    cmpb $3,F_LAMBDA(%r8)
    je LdelegateCapture
    pushq %rbp
    xorl %r10d,%r10d
6:  movq LAMBDA_PARENT(%rbp),%rbp
    movq -8(%r14),%rax
    callq Llookup
    testl %eax,%eax
    jns 7f
    // Only another synchronous lock has a live lexical frame here.
    cmpb $2,F_LAMBDA(%r8)
    jne LmissingLocal
    movq LAMBDA_FN(%rbp),%rax
    testq %rax,%rax
    jz LmissingLocal
    cmpb $2,F_LAMBDA(%rax)
    jne LmissingLocal
    incl %r10d
    jmp 6b
7:
    btq %rax,MOVED(%rbp)
    jc _rx_reject
    testl %r9d,%r9d
    jz 1f
    cmpl $0,SLOTS+MUT(%rbp,%rdx)
    je LimmutablePath
    btq %rax,BORROWED(%rbp)
    jc _rx_reject
    cmpq $0,REGIONS(%rbp)
    jne _rx_reject
1:  movl SLOTS+TYPE(%rbp,%rdx),%r12d
    cmpl $TASK_TYPE,%r12d
    jae _rx_reject
    testl $(RX_CHUNK|RX_LOCKED),FEATURES(%r13)
    jz 2f
    cmpl $TY_FLOAT,%r12d
    jbe 2f
    // Only a synchronous lock callback may borrow a parent buffer or
    // record. A parallel worker can still capture scalars only.
    cmpb $2,F_LAMBDA(%r8)
    jne _rx_reject
    testl $RX_CHUNK,FEATURES(%r13)
    jnz _rx_reject
    movl %r12d,%ecx
    andl $~TY_CONST,%ecx
    leal -MUTEX_BASE(%rcx),%edi
    cmpl $LOCK_TYPES,%edi
    jb 2f
    cmpl $TY_I64_BUF,%ecx
    jb _rx_reject
    cmpl $TY_F32_BUF,%ecx
    jbe 2f
    subl $TY_STRUCT_BASE,%ecx
    cmpl NSTRUCTS(%r13),%ecx
    jae _rx_reject
2:  // A lock callback always runs synchronously with its caller paused.
    // Borrow the original slot so repeated reads see earlier writes.
    leal 1(%rax),%ecx
    cmpb $2,F_LAMBDA(%r8)
    je 1f
    movzbl F_CAPTURES(%r8,%rax),%ecx
    testl %ecx,%ecx
    jnz 1f
    movl NSLOTS(%rbp),%ecx
    cmpl $64,%ecx
    jae _rx_reject
    incl %ecx
    movl %ecx,NSLOTS(%rbp)
    movb %cl,F_CAPTURES(%r8,%rax)
1:  movl %eax,%edx
    movl %r12d,%eax
    cmpb $2,F_LAMBDA(%r8)
    jne 3f
    // This loan ends when the callback returns. Keep existing readonly
    // qualifiers and never upgrade a prior loan or an outer scope's slot.
    movl %edx,%edi
    shll $4,%edi
    cmpl $0,SLOTS+MUT(%rbp,%rdi)
    je 4f
    btq %rdx,BORROWED(%rbp)
    jc 4f
    cmpq $0,REGIONS(%rbp)
    je 2f
4:  callq LmakeReadonly
    jmp 2f
3:
    callq LmakeReadonly
    cmpl %eax,%r12d
    je 2f
    btsq %rdx,BORROWED(%rbp)
2:  popq %rbp
    movl %eax,%r12d
    movl %ecx,%edx
    BEGIN
    .byte 0x48,0x8b,0x85
    END
    movzwl F_COUNT(%r8),%eax
    leal 16(,%rax,8),%eax
    EMIT32
6:  testl %r10d,%r10d
    jz 7f
    BEGIN
    movq 24(%rax),%rax
    END
    decl %r10d
    jmp 6b
7:  cmpl $2,%r9d
    jne 8f
    BEGIN
    pushq %rax                   // synchronous target frame
    END
8:
    BEGIN
    .byte 0x48,0x8b,0x80
    END
    leal -1(%rdx),%eax
    jmp Lslot

// A lock may update a mutable parent variable but may never replace it
// with a reference to the protected payload. LcaptureTarget emits the read
// and leaves its negative frame displacement in eax for the final store.
LassignCapture:
    movq LAMBDA_FN(%rbp),%rax
    testq %rax,%rax
    jz LmissingHere
    cmpb $2,F_LAMBDA(%rax)
    jne LmissingHere
    NEXT
    callq LcaptureTarget
    pushq %rax
    cmpl $TY_FLOAT,%r12d
    jbe 1f
    movl %r12d,%eax
    callq LlockShareable
1:  pushq %r12
    movl 8(%rsp),%eax
    jmp LassignOperator
LstoreCapture:
    BEGIN
    popq %rdx
    .byte 0x48,0x89,0x82
    END
    EMIT32
    jmp Lstatements

LlambdaCall:
    testl $(RX_CHUNK|RX_LOCKED),FEATURES(%r13)
    jnz _rx_reject
    movq REGIONS(%rbp),%rax
    testq %rax,%rax
    jz 9f
    cmpl $TOK_KW_SCOPE,REG_KIND(%rax)
    jne _rx_reject
9:
    subl $LAMBDA_BASE,%ecx
    cmpl NFNS(%r13),%ecx
    jae _rx_reject
    imull $FN_SIZE,%ecx,%ecx
    pushq %rbx
    leaq FUNCTIONS(%r13,%rcx),%rbx
    REQUIRE(TOK_DOT)
    movq 8(%r14),%rdx
    REQUIRE(TOK_IDENT)
    cmpl $0x6c6c6163,(%rdx)    // call
    jne _rx_reject
    cmpb $0,4(%rdx)
    jne _rx_reject
    REQUIRE(TOK_LPAREN)
    BEGIN
    pushq %rbp
    END
    pushq $0
1:  movl (%rsp),%ecx
    cmpw F_COUNT(%rbx),%cx
    je 3f
    testl %ecx,%ecx
    jz 2f
    REQUIRE(TOK_COMMA)
2:  callq Lexpr
    movl (%rsp),%ecx
    movzwl F_TYPES(%rbx,%rcx,2),%eax
    callq Lconvert
    BEGIN
    pushq %rax
    END
    incl (%rsp)
    jmp 1b
3:  REQUIRE(TOK_RPAREN)
    addq $8,%rsp
    callq LemitCall
    callq LdropArgs
    BEGIN
    addq $8,%rsp
    END
    popq %rbx
    retq
