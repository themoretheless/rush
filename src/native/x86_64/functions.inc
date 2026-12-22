// Index signatures before codegen. Function bodies are materialized on first
// use. The entry is published before parsing its body to support recursion.
#define F_END 16
#define F_ENTRY 24
#define F_COUNT 42
#define F_TYPES 64
#define F_TYPED 40
#define F_RETURN 44
#define F_BODY 56
#define F_NEXT 96
#define F_DECLARED 104
#define F_OWNER 108
#define F_VIS 117
#define F_ID F_DECLARED
#define CALL_TASK 4
#define CALL_BARE 8
LfindFn:
    xorl %r8d,%r8d
LfindMember:
    leaq FUNCTIONS(%r13),%rax
    movl NFNS(%r13),%ecx
1:  testl %ecx,%ecx
    jz 2f
    cmpl %r8d,F_OWNER(%rax)
    jne 4f
    cmpq %rdx,(%rax)
    je 3f
4:  addq $FN_SIZE,%rax
    decl %ecx
    jmp 1b
2:  xorl %eax,%eax
3:  retq
Lindex:
    pushq %r14
    testl $RX_TRAITS,FEATURES(%r13)
    jz 1f
    callq LtraitPrepare
1:  callq LforwardTypes
LscanFn:
    cmpl $TOK_EOF,(%r14)
    je Lindexed
    cmpl $0,OWNER(%r13)
    je 1f
    cmpl $TOK_RBRACE,(%r14)
    jne 2f
    NEXT
    testl $RX_TRAITS,FEATURES(%r13)
    jz 8f
    callq LtraitFinish
8:  movq IMPL(%r13),%rcx
    movq %r14,8(%rcx)
    movl $0,OWNER(%r13)
    jmp LscanFn
2:  cmpl $TOK_KW_FN,(%r14)
    jne LtraitMember
1:  cmpl $TOK_KW_TRAIT,(%r14)
    je LtraitBegin
    cmpl $TOK_KW_IMPL,(%r14)
    jne 3f
    movq %r14,IMPL(%r13)
    NEXT
    cmpl $TOK_LT,(%r14)
    je LgenericImpl
    cmpl $TOK_IDENT,(%r14)
    jne _rx_reject
    cmpl $TOK_KW_FOR,STEP(%r14)
    je LtraitImpl
    cmpl $TOK_LT,STEP(%r14)
    je LtraitImpl
    movq 8(%r14),%rdx
    REQUIRE(TOK_IDENT)
    callq LstructByName
    testl %eax,%eax
    jz _rx_reject
    movl %eax,OWNER(%r13)
    REQUIRE(TOK_LBRACE)
    jmp LscanFn
3:  cmpl $TOK_KW_STRUCT,(%r14)
    je LstructSignature
    cmpl $TOK_KW_ENUM,(%r14)
    je LenumSignature
    cmpl $TOK_KW_FN,(%r14)
    jne 8f
    cmpl $TOK_LPAREN,STEP(%r14)
    je 4f
    jmp Lsignature
8:
    cmpl $TOK_IDENT,(%r14)
    jne 4f
    cmpl $TOK_IDENT,STEP(%r14)
    je LtestableDirective
4:
    NEXT
    jmp LscanFn
Lsignature:
    NEXT
    movq 8(%r14),%rdx
    REQUIRE(TOK_IDENT)
    movl OWNER(%r13),%r8d
    testl %r8d,%r8d
    jnz 1f
    testl $STD_MATH,STD_MASK(%r13)
    jz 1f
    cmpq STD_WORK(%r13),%r14
    jae 1f
    callq LcheckMathName
1:  callq LfindMember
    testq %rax,%rax
    jnz Lduplicate
    callq LreserveFunction
    imull $FN_SIZE,%eax,%eax
    leaq FUNCTIONS(%r13,%rax),%rbx
    movq %rdx,(%rbx)
    leaq (-2*STEP)(%r14),%rax
    movzbl 8(%rax),%ecx
    movb %cl,F_VIS(%rbx)
    movzbl 9(%rax),%ecx
    movb %cl,F_ASYNC(%rbx)
    movl %r8d,F_OWNER(%rbx)
    testl %r8d,%r8d
    jz 9f
    testl $RX_TRAITS,FEATURES(%r13)
    jz 1f
    movq TR_ACTIVE(%r13),%rax
    orq TI_ACTIVE(%r13),%rax
    jz 1f
    callq LtraitMethod
    jmp 9f
1:  callq LmethodParams
9:
    cmpl $TOK_LT,(%r14)
    jne 8f
    callq LtypeParams
8:  REQUIRE(TOK_LPAREN)
    movq %r14,F_PARAMS(%rbx)
    xorl %ecx,%ecx
1:  cmpl $TOK_RPAREN,(%r14)
    je 3f
    cmpl $PARAM_LIMIT,%ecx
    jae _rx_reject
    cmpl $TOK_KW_MUT,(%r14)
    jne 4f
    btsw %cx,F_MUT(%rbx)
    NEXT
4:  REQUIRE(TOK_IDENT)
    callq Lannotation
    cmpl $-1,%eax
    je 2f
    btsw %cx,F_TYPED(%rbx)
    testl $TASK_TYPE,%eax
    jz 9f
    btsw %cx,F_TASKS(%rbx)
9:
    testl $TY_CONST,%eax
    jz 8f
    btsw %cx,F_READONLY(%rbx)
8:  andl $~(TY_CONST|TASK_TYPE),%eax
    movw %ax,F_TYPES(%rbx,%rcx,2)
2:  cmpl $TOK_EQ,(%r14)
    je 7f
    testl %ecx,%ecx
    jz 2f
    cmpl $0,(F_DEFAULTS-4)(%rbx,%rcx,4)
    jne LsyntaxError
    jmp 2f
7:  callq LindexDefault
2:  incl %ecx
    cmpl $TOK_COMMA,(%r14)
    jne 3f
    NEXT
    jmp 1b
3:  REQUIRE(TOK_RPAREN)
    movw %cx,F_COUNT(%rbx)
    movl $-1,%eax
    cmpl $TOK_ARROW,(%r14)
    jne 5f
    NEXT
    movq %r14,F_RESULT_TOKEN(%rbx)
    callq Ltype
5:  movq $0,TYPE_PARAMS(%rbp)
    movl %eax,F_RETURN(%rbx)
    movl %eax,F_DECLARED(%rbx)
    cmpb $0,F_VIRTUAL(%rbx)
    jne LtraitPrototype
LsignatureBody:
    movq %r14,F_BODY(%rbx)
    REQUIRE(TOK_LBRACE)
    movl $1,%ecx
6:  movl (%r14),%eax
    testl %eax,%eax
    jz _rx_reject
    NEXT
    cmpl $TOK_LBRACE,%eax
    jne 7f
    incl %ecx
7:  cmpl $TOK_RBRACE,%eax
    jne 6b
    decl %ecx
    jnz 6b
    movq %r14,F_END(%rbx)
    jmp LscanFn
Lindexed:
    cmpl $0,OWNER(%r13)
    jne _rx_reject
    testl $RX_TRAITS,FEATURES(%r13)
    jz 8f
    callq LtraitShareable
8:
    testl $8192,FEATURES(%r13)
    jz 1f
    callq LvalidateTestables
1:
    popq %r14
    retq
// Validate unused, fully typed user functions once. Unconstrained bodies
// still require a concrete call. Keep dead code out of the execution path.
LcheckBodies:
    pushq %r12
    movl FEATURES(%r13),%ecx
    pushq %rcx
    movl NFNS(%r13),%ecx
    pushq %rcx
    pushq %rax
1:  movl (%rsp),%eax
    cmpl 8(%rsp),%eax
    jae 3f
    incl (%rsp)
    imull $FN_SIZE,%eax,%eax
    leaq FUNCTIONS(%r13,%rax),%rbx
    cmpq $0,F_ENTRY(%rbx)
    jne 1b
    cmpb $0,F_VIRTUAL(%rbx)
    jne 1b
    cmpq $0,F_TPARAMS(%rbx)
    jne 1b
    movzwl F_COUNT(%rbx),%ecx
    movl $1,%eax
    shll %cl,%eax
    decl %eax
    cmpw %ax,F_TYPED(%rbx)
    jne 1b
    movdqu F_TYPES(%rbx),%xmm0
    movdqu %xmm0,F_ACTUAL(%rbx)
    movdqu F_TYPES+16(%rbx),%xmm0
    movdqu %xmm0,F_ACTUAL+16(%rbx)
    callq Lmaterialize
    jmp 1b
3:  addq $16,%rsp
    popq %rcx
    movl %ecx,FEATURES(%r13)
    popq %r12
    retq

LskipFn:
    NEXT
    movq 8(%r14),%rdx
    callq LfindFn
    testq %rax,%rax
    jz _rx_reject
    cmpq %r14,F_END(%rax)
    jbe _rx_reject
    movq F_END(%rax),%r14
    jmp Lstatements

// Internal ABI: arguments are pushed left to right, result bits in rax.
Lcall:
    GUARD
    pushq %rbx
    pushq $0                     // writable argument slots
    pushq $0                     // writable captures in the parent frame
    pushq %rax                   // flags, then 16 word-sized argument IDs
    pushq $0
    pushq $0
    pushq $0
    pushq $0
    pushq $0
    pushq %rax
    movq 8(%r14),%rdx
    REQUIRE(TOK_IDENT)
    pushq %r14
    cmpl $TOK_LT,(%r14)
    jne 8f
    callq LangleCall
    jnc 8f
    popq %rdi
    movq %rdi,(%rsp)
    jmp LresolvedCall
8:  popq %rdi
    movq %rdi,(%rsp)
    cmpl $TOK_LPAREN,(%r14)
    je 6f
    cmpl $1,%eax
    jne _rx_reject
    orl $CALL_BARE,(CALL_FLAGS+8)(%rsp)
    jmp 7f
6:  NEXT
7:  xorl %r8d,%r8d
    cmpl $3,%eax
    jne 1f
    movl %r12d,%r8d
    andl $~TY_CONST,%r8d
1:  callq LfindCallable
    testq %rax,%rax
    jnz 2f
    // As on ARM64 an explicit member takes precedence. Otherwise a
    // method call may pass its receiver as the first free argument.
    cmpl $3,(CALL_FLAGS+8)(%rsp)
    jne LdelegateFallback
    movq (%rsp),%rdx
    movq -8(%rdx),%rdx
    callq LfindFn
    testq %rax,%rax
    jz LdelegateFallback
    callq LstdCheckFunction
2:  movq %rax,%rbx
LresolvedCall:
    popq %rdi
    movl CALL_FLAGS(%rsp),%eax
    andl $3,%eax
    cmpl $2,%eax
    je 8f
    cmpb $0,F_ASYNC(%rbx)
    je 5f
8:  orl $CALL_TASK,CALL_FLAGS(%rsp)
5:  testl $1,%eax
    jz 9f
    // The piped expression precedes the pipe and the function name.
    pushq %r14
    leaq (-2*STEP)(%rdi),%r14
    leaq -STEP(%r14),%rdx
    testl $CALL_TASK,(CALL_FLAGS+8)(%rsp)
    jz 1f
    callq LspawnArg
    popq %r14
    jmp Larg
1:  popq %r14
    jmp LimplicitBorrow
9:  cmpl $TOK_RPAREN,(%r14)
    je LargsDone
Lmore:
    movl (%rsp),%ecx
    // Public calls accept eight explicit arguments. Internal tuples
    // can also carry the receiver and hidden captures.
    cmpl $8,%ecx
    jae LargumentError
    cmpw F_COUNT(%rbx),%cx
    jae _rx_reject
    pushq %r14
    btw %cx,F_TASKS(%rbx)
    jnc 1f
    callq LtaskOperand
    jmp 2f
1:  callq Lexpr
2:
    popq %rdx
    testl $CALL_TASK,CALL_FLAGS(%rsp)
    jz 1f
    callq LspawnArg
    jmp Larg
1:  leaq STEP(%rdx),%rax
    cmpq %rax,%r14
    jne Larg
LimplicitBorrow:
    callq LmutBorrow
Larg:
    movl (%rsp),%ecx
    cmpw F_COUNT(%rbx),%cx
    jae _rx_reject
    btw %cx,F_TASKS(%rbx)
    jnc 6f
    testl $CALL_TASK,CALL_FLAGS(%rsp)
    jnz _rx_reject
    jmp 7f
6:  testl $TASK_TYPE,%r12d
    jz 7f
    callq LwaitTask
7:  movl (%rsp),%ecx
    testl $RX_TRAITS,FEATURES(%r13)
    jz 8f
    callq LtraitArgument
    // Remember which bare generic parameters arrived as owned records.
    // LcheckBorrow erases the caller's qualifier for ordinary reads.
    leal -TY_STRUCT_BASE(%r12),%eax
    cmpl NSTRUCTS(%r13),%eax
    jae 8f
    movzwl F_TYPES(%rbx,%rcx,2),%eax
    subl $PARAM_BASE,%eax
    cmpl $PARAM_LIMIT,%eax
    jae 8f
    btw %cx,F_READONLY(%rbx)
    jc 8f
    btsw %cx,CALL_DYN_TRANSFER(%rsp)
8:  callq LcheckArgType
    movl (%rsp),%ecx
    movw %r12w,8(%rsp,%rcx,2)
    jmp LpushArg

// Shared by ordinary calls and operators with already evaluated operands.
LcheckArgType:
    cmpw F_COUNT(%rbx),%cx
    jae _rx_reject
    btw %cx,F_TASKS(%rbx)
    jc LcheckTaskArg
    callq LcheckBorrow
    btw %cx,F_TYPED(%rbx)
    jnc 1f
    movzwl F_TYPES(%rbx,%rcx,2),%eax
    cmpq $0,F_EXPLICIT(%rbx)
    jne 8f
    cmpq $0,F_TPARAMS(%rbx)
    je 8f
    cmpl $TY_STRUCT_BASE,%eax
    jae 1f
8:  cmpl $TY_FLOAT,%eax
    ja 7f
    cmpl %eax,%r12d
    je 7f
    cmpl $TY_INT,%r12d
    je 7f
    leal 1(%rcx),%edx
    movl %edx,ERR_PARAM(%r13)
    jmp LconversionError
7:  callq Lconvert
1:  cmpl $(TYPE_LIMIT-1),%r12d
    ja _rx_reject
    retq

// A task argument is a handle. Never apply a conversion for its result
// type to the handle itself. Inferred signatures instead validate the
// result type by unification when materializing the specialization.
LcheckTaskArg:
    testl $TASK_TYPE,%r12d
    jz _rx_reject
    andl $~TASK_TYPE,%r12d
    cmpl $(TYPE_LIMIT-1),%r12d
    ja _rx_reject
    cmpw F_TYPES(%rbx,%rcx,2),%r12w
    je 1f
    cmpq $0,F_EXPLICIT(%rbx)
    jne _rx_reject
    cmpq $0,F_TPARAMS(%rbx)
    je _rx_reject
1:  retq

LpushArg:
    BEGIN
    pushq %rax
    END
    incl (%rsp)
    testl $CALL_BARE,CALL_FLAGS(%rsp)
    jnz LcloseArgs
    testl $1,CALL_FLAGS(%rsp)
    jz 3f
    cmpl $1,(%rsp)
    jne 3f
    cmpl $TOK_RPAREN,(%r14)
    je LargsDone
    cmpl $TOK_COMMA,(%r14)
    jne Lmore
3:  cmpl $TOK_COMMA,(%r14)
    jne LargsDone
    NEXT
    jmp Lmore
LargsDone:
    REQUIRE(TOK_RPAREN)
LcloseArgs:
    movl (%rsp),%ecx
    cmpw F_COUNT(%rbx),%cx
    jb LdefaultArg
    popq %rcx
    popq %rdx
    popq %rdi
    popq %r8
    popq %r9
    cmpw F_COUNT(%rbx),%cx
    jne _rx_reject
    popq %rax
    addq $8,%rsp
    movq %rax,(%rsp)
Lspecialize:
    testl $RX_CHUNK,FEATURES(%r13)
    jnz _rx_reject
    // A synchronous helper may borrow a region or mutex value, but its
    // whole call tree must obey the same restrictions. Key the cache on
    // this fact even when an unrestricted body already exists.
    movl FEATURES(%r13),%ecx
    andl $RX_LOCKED,%ecx
    jnz 8f
    movq REGIONS(%rbp),%rax
    testq %rax,%rax
    jz 9f
    cmpl $TOK_KW_SCOPE,REG_KIND(%rax)
    je 9f
    movl $RX_LOCKED,%ecx
8:  // A region cannot reuse a mutex helper compiled with longer-lived
    // storage. Keep its stricter reference-store policy in the cache key.
    cmpl $0,ACTIVE_REGIONS(%r13)
    je 1f
    orl $RX_REGION,%ecx
1:
    movl LOCK_KIND(%r13),%eax
    shll $20,%eax
    orl %eax,%ecx
    testl $CALL_TASK,(%rsp)
    jnz _rx_reject
    cmpw $0,F_TASKS(%rbx)
    jne _rx_reject
    cmpb $0,F_VIRTUAL(%rbx)
    je 9f
    // Dynamic calls can share a lock only through scoped targets.
    // Region-backed values must never enter a virtual method.
    cmpl $0,ACTIVE_REGIONS(%r13)
    jne _rx_reject
    cmpl $0,LOCK_KIND(%r13)
    je _rx_reject
9:  callq LselectFunction
    jnc Ldispatch
    movl FEATURES(%r13),%eax
    andl $RX_LOCKED,%eax
    pushq %rax
    andl $RX_LOCKED,%ecx
    orl %ecx,FEATURES(%r13)
    callq Lmaterialize
    popq %rax
    andl $~RX_LOCKED,FEATURES(%r13)
    orl %eax,FEATURES(%r13)
Ldispatch:
    cmpl $0,F_SCOPED(%rbx)
    je 1f
    // The callback epilogue and the region boundary still enforce a
    // scalar result. Inside a region allow constructors whose arguments
    // cannot carry a reference into the result.
    testl $RX_LOCKED,FEATURES(%r13)
    jnz 1f
    cmpl $TY_FLOAT,F_RETURN(%rbx)
    jbe 1f
    cmpl $TY_STR,F_RETURN(%rbx)
    je 1f
    movzwl F_COUNT(%rbx),%eax
2:  decl %eax
    js 1f
    cmpw $TY_FLOAT,F_ACTUAL(%rbx,%rax,2)
    ja _rx_reject
    jmp 2b
1:
    testl $CALL_TASK,(%rsp)
    jnz LstartTask
    testl $SCRATCH_USES,F_SCRATCH(%rbx)
    jz 1f
    callq LscratchCall
    jmp LpopArgs
1:  cmpw $0,F_COUNT(%rbx)
    jne 2f
    cmpl $0,(%rsp)               // direct call, no receiver or pipeline
    jne 2f
    callq LemitLiteralCall
    jmp LpopArgs
2:  callq LemitCall
LpopArgs:
    callq LdropArgs
    popq %rax
    popq %rbx
    testl $CALL_TASK,%eax
    jnz LtaskResult
    retq
LtaskResult:
    testl $TASK_TYPE,%r12d
    jnz _rx_reject
    orl $TASK_TYPE,%r12d
    retq
LdropArgs:
    movzwl F_COUNT(%rbx),%eax
    shll $3,%eax
    jz 2f
    cmpl $127,%eax
    ja 1f
    BEGIN
    .byte 0x48,0x83,0xc4
    END
    movb %al,(%r15)
    incq %r15
    jmp 2f
1:  BEGIN
    .byte 0x48,0x81,0xc4
    END
    EMIT32
2:  movl F_RETURN(%rbx),%r12d
    cmpl $-1,%r12d
    jne 1f
    // A recursive call used a provisional integer before the body was
    // fully typed. Record that assumption for verification below.
    movl $TY_INT,F_RETURN(%rbx)
    xorl %r12d,%r12d
1:  retq

// Fold only the selected, fully checked function. SCRATCH_SAFE excludes
// provisional recursive entries, lambdas and region or mutex specializations.
LemitLiteralCall:
    testl $RX_DEBUG,FEATURES(%r13)
    jnz LemitCall
    testl $SCRATCH_SAFE,F_SCRATCH(%rbx)
    jz LemitCall
    cmpl $TY_INT,F_RETURN(%rbx)
    jne LemitCall
    cmpl $0,F_OWNER(%rbx)
    jne LemitCall
    cmpq $0,F_TPARAMS(%rbx)
    jne LemitCall
    cmpb $0,F_VIRTUAL(%rbx)
    jne LemitCall

    // LsignatureBody bounded the braces. Require exactly { return [-] INT [;] }.
    movq F_BODY(%rbx),%rdx
    movq F_END(%rbx),%rsi
    movq %rsi,%rcx
    subq %rdx,%rcx
    cmpq $(4*STEP),%rcx
    jb LemitCall
    cmpq $(6*STEP),%rcx
    ja LemitCall
    cmpl $TOK_KW_RETURN,STEP(%rdx)
    jne LemitCall
    cmpl $TOK_SEMI,(-2*STEP)(%rsi)
    jne 1f
    subq $STEP,%rcx
1:  cmpl $TOK_MINUS,(2*STEP)(%rdx)
    je 2f
    cmpq $(4*STEP),%rcx
    jne LemitCall
    cmpl $TOK_INT,(2*STEP)(%rdx)
    jne LemitCall
    movq (2*STEP+8)(%rdx),%rax
    jmp Limm
2:  cmpq $(5*STEP),%rcx
    jne LemitCall
    cmpl $TOK_INT,(3*STEP)(%rdx)
    jne LemitCall
    movq (3*STEP+8)(%rdx),%rax
    negq %rax
    jmp Limm

LemitCall:
    testl $SCRATCH_SAFE,F_SCRATCH(%rbx)
    jnz 1f
    orl $SCRATCH_BLOCKED,FRAME_SCRATCH(%rbp)
1:
    testl $RX_REGION,F_SCOPED(%rbx)
    jz 1f
    callq LpassRegionMark
1:
    testl $RX_DEBUG,FEATURES(%r13)
    jnz LdebugCall
LdirectCall:
    BEGIN
    .byte 0xe8
    END
    movq F_ENTRY(%rbx),%rax
    jmp Lback
// Direct and virtual calls use the same specialization key. A hit
// returns with carry clear. A miss installs the signature in rbx and
// requests materialization from the caller (carry set).
LselectFunction:
    cmpq $0,F_ENTRY(%rbx)
    je 1f
    cmpl F_SCOPED(%rbx),%ecx
    jne 2f
    movzwl (DYN_ARG_MASK+8)(%rsp),%eax
    cmpw F_DYN_TRANSFER(%rbx),%ax
    jne 2f
    cmpq F_ACTUAL+24(%rbx),%r9
    jne 2f
    cmpq F_ACTUAL+16(%rbx),%r8
    jne 2f
    cmpq F_ACTUAL+8(%rbx),%rdi
    jne 2f
    cmpq F_ACTUAL(%rbx),%rdx
    je LcachedFunction
2:  cmpq $0,F_NEXT(%rbx)
    je 3f
    movq F_NEXT(%rbx),%rbx
    jmp LselectFunction
3:  callq LreserveFunction
    imull $FN_SIZE,%eax,%eax
    leaq FUNCTIONS(%r13,%rax),%rax
    pushq %rcx
    pushq %rdi
    movq %rax,%rdi
    movq %rbx,%rsi
    movl $(FN_SIZE/8),%ecx
    rep movsq
    popq %rdi
    popq %rcx
    movq %rax,F_NEXT(%rbx)
    movq %rax,%rbx
    movl F_DECLARED(%rbx),%eax
    movl %eax,F_RETURN(%rbx)
1:  movq %r9,F_ACTUAL+24(%rbx)
    movq %r8,F_ACTUAL+16(%rbx)
    movq %rdi,F_ACTUAL+8(%rbx)
    movq %rdx,F_ACTUAL(%rbx)
    movl %ecx,F_SCOPED(%rbx)
    movzwl (DYN_ARG_MASK+8)(%rsp),%eax
    movw %ax,F_DYN_TRANSFER(%rbx)
    stc
    retq
LcachedFunction:
    clc
    retq

Lmaterialize:
    GUARD
    // A clone must not inherit a proof from another specialization.
    movl $0,F_SCRATCH(%rbx)
    cmpb $0,F_VIRTUAL(%rbx)
    jne LdynThunk
    callq Ljump
    pushq %rax
    movq %r15,F_ENTRY(%rbx)
    pushq %rbp
    pushq %r14
    subq $FRAME_SIZE,%rsp
    movq %rsp,%rbp
    callq Lframe
    testl $RX_DEBUG,FEATURES(%r13)
    jz 8f
    callq LdebugFunction
8:
    cmpb $0,F_LAMBDA(%rbx)
    jne 8f
    // A spawn block synthesizes its parameters just after its descriptor.
    // Retain the lexical parent for diagnostics only. Name lookup still
    // requires a captured argument in this frame.
    leaq FN_SIZE(%rbx),%rax
    cmpq F_PARAMS(%rbx),%rax
    jne 9f
    movq FRAME_SIZE+8(%rbp),%rax
    movq %rax,LAMBDA_PARENT(%rbp)
    jmp 9f
8:
    movq FRAME_SIZE+8(%rbp),%rax
    movq %rax,LAMBDA_PARENT(%rbp)
    movq %rbx,LAMBDA_FN(%rbp)
9:  movl F_OWNER(%rbx),%eax
    movl %eax,FRAME_OWNER(%rbp)
    cmpq $0,F_TPARAMS(%rbx)
    je 7f
    callq LspecializeTypes
7:  movl F_RETURN(%rbx),%eax
    movl %eax,RETTYPE(%rbp)
    movzwl F_DYN_TRANSFER(%rbx),%eax
    movl %eax,FRAME_DYN_TRANSFER(%rbp)
    callq Lprologue
    testl $RX_REGION,F_SCOPED(%rbx)
    jz 8f
    movw $1,FRAME_HAS_MARK(%rbp)
    BEGIN
    pushq %r8                   // REGION_CALL_MARK below the local slots
    END
8:
    movq F_PARAMS(%rbx),%r14
    pushq $0
1:  movl (%rsp),%ecx
    cmpw F_COUNT(%rbx),%cx
    je 4f
    movzwl F_ACTUAL(%rbx,%rcx,2),%r12d
    btw %cx,F_TASKS(%rbx)
    jnc 7f
    orl $TASK_TYPE,%r12d
7:
    btw %cx,F_READONLY(%rbx)
    jnc 8f
    orl $TY_CONST,%r12d
8:  xorl %edx,%edx
    btw %cx,F_MUT(%rbx)
    setc %dl
    cmpl $TOK_KW_MUT,(%r14)
    jne 2f
    NEXT
2:  movq 8(%r14),%rax
    NEXT
    callq Ldeclare
    pushq %rax
    BEGIN
    .byte 0x48,0x8b,0x85
    END
    movzwl F_COUNT(%rbx),%eax
    subl 8(%rsp),%eax
    leal 8(,%rax,8),%eax
    EMIT32
    popq %rax
    callq Lstore
    callq Lannotation
    cmpl $TOK_EQ,(%r14)
    jne 2f
    movq 8(%r14),%r14
2:  incl (%rsp)
    cmpl $TOK_COMMA,(%r14)
    jne 1b
    NEXT
    jmp 1b
4:  addq $8,%rsp
    movq F_BODY(%rbx),%r14
    callq LreduceRecurrence
    pushq %rax
    pushq %rbx
    cmpb $0,F_LAMBDA(%rbx)
    je 1f
    cmpl $TOK_LBRACE,(%r14)
    je 1f
    callq Lexpr
    jmp 2f
1:  callq Lblock
2:  popq %rbx
    cmpb $0,F_LAMBDA(%rbx)
    je 3f
    movq %r14,F_END(%rbx)
3:
    movl RETTYPE(%rbp),%eax
    cmpl $-1,%eax
    jne 5f
    movl %r12d,%eax
5:  cmpl $-1,F_RETURN(%rbx)
    je 8f
    cmpl F_RETURN(%rbx),%eax
    jne _rx_reject
8:  movl %eax,F_RETURN(%rbx)
    cmpl $0,DEAD(%rbp)
    jne 6f
    callq Lconvert
6:  cmpb $2,F_LAMBDA(%rbx)
    jne 1f
    // A mutex callback returns its scalar result in rax and its updated
    // argument in the original stack word. References cannot escape.
    cmpl $TY_FLOAT,F_RETURN(%rbx)
    ja _rx_reject
    cmpw $TY_FLOAT,F_ACTUAL(%rbx)
    ja 1f
    BEGIN
    movq -8(%rbp),%rcx
    movq %rcx,16(%rbp)
    END
1:  popq %rax                   // the reduced recurrence ends here too
    testq %rax,%rax
    jz 1f
    callq Lbind
1:  callq Lepilogue
    movq %r15,%rax
    subq CODE(%r13),%rax
    movl %eax,F_CODE_END(%rbx)
    callq LclassifyScratch
    addq $FRAME_SIZE,%rsp
    popq %r14
    popq %rbp
    popq %rax
    jmp Lbind

// Only register-only unary inline instructions are accepted in the JIT.
// Each entry contains one three-byte unary instruction and its spelling.
// Only integer operands may pass through this interface.
LunaryTable:
#define UNARY(op,name,n,word) op %rax ; .asciz name
#include "inline_unary.inc"
#undef UNARY
LunaryEnd:
Linline:
    testl $RX_TOOLS,FEATURES(%r13)
    jnz _rx_reject
    REQUIRE(TOK_LPAREN)
    movq 8(%r14),%r9
    REQUIRE(TK_STRING)
    leaq LunaryTable(%rip),%rdx
    leaq LunaryEnd(%rip),%r8
1:  cmpq %r8,%rdx
    jae _rx_reject
    leaq 3(%rdx),%rsi
    leaq 8(%r9),%rdi
2:  lodsb
    cmpb (%rdi),%al
    jne 3f
    addq $8,%rdi
    testb %al,%al
    jne 2b
    pushq %rdx
    REQUIRE(TOK_COMMA)
    callq Lexpr
    REQUIRE(TOK_RPAREN)
    testl %r12d,%r12d
    jne _rx_reject
    popq %rsi
    movl $3,%ecx
    jmp Lcopy
3:  testb %al,%al
    je 4f
    lodsb
    jmp 3b
4:  movq %rsi,%rdx
    jmp 1b
