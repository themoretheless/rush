// Precedence climbing. eax = minimum binding power. Left operands live
// on the generated stack, independent of the compiler's recursion stack.
#define AWAIT_BP 12
Lexpr:
    movl $1,%eax
Lprec:
    GUARD
    incl DEPTH(%r13)
    cmpl $MAX_DEPTH,DEPTH(%r13)
    ja LdepthError
    pushq %rbx
    movl %eax,%ebx
    callq Lprimary
Lpostfix:
    // Once the awaited call has yielded a task, resume any remaining
    // projections on the result, for example await get().field.
    cmpl $AWAIT_BP,%ebx
    jne 4f
    testl $TASK_TYPE,%r12d
    jnz LexprDone
4:
    cmpl $TOK_DOT,(%r14)
    jne 1f
    callq LawaitValue
    cmpl $TY_RANGE,%r12d
    jne 7f
    callq LrangeMember
    jmp Lpostfix
7:  leal -MUTEX_BASE(%r12),%eax
    cmpl $(TYPE_LIMIT-MUTEX_BASE),%eax
    jae 6f
    callq LmutexMethod
    jmp Lpostfix
6:  movl 8(%r14),%eax
    cmpl $TK_SEND,%eax
    jb 3f
    cmpl $TY_CHAN,%r12d
    je 8f
    cmpl $TY_ATOMIC_I64,%r12d
    jne 3f
8:
    callq LsyncMethod
    jmp Lpostfix
3:  cmpl $TY_ATOMIC_I64,%r12d
    jne 5f
    cmpl $TOK_IDENT,STEP(%r14)
    jne _rx_reject
    callq LatomicMethod
    jmp Lpostfix
5:  cmpl $TOK_LPAREN,(2*STEP)(%r14)
    jne 2f
    NEXT
    movl $3,%eax
    callq Lcall
    jmp Lpostfix
2:  callq LfieldAddress
    callq LreadElement
    jmp Lpostfix
1:  cmpl $TOK_KW_IS,(%r14)
    je LdynamicIs
    cmpl $TOK_KW_AS,(%r14)
    je LdynamicAs
    cmpl $TOK_QUESTION,(%r14)
    je LtryPayload
    cmpl $TOK_LPAREN,(%r14)
    je LdelegatePostfix
    cmpl $TOK_LBRACKET,(%r14)
    jne LoperandDone
    callq LawaitValue
    callq LindexValue
    jmp Lpostfix
LoperandDone:
    movq $0,PRODUCT_END(%r13)   // a product in parentheses is a value
LnextOp:
    movl 4(%r14),%eax
    testl %eax,%eax
    jz LrangeCheck
    cmpl %ebx,%eax
    jb LexprDone
    movl (%r14),%edx
    NEXT
    cmpl $TOK_PIPE,%edx
    je Lpipe
    testl $TASK_TYPE,%r12d
    jz 1f
    pushq %rax
    pushq %rdx
    callq LwaitTask
    popq %rdx
    popq %rax
1:
    cmpl $TOK_AND,%edx
    je Lshort
    cmpl $TOK_OR,%edx
    je Lshort
    pushq %rdx
    pushq %r12
    BEGIN
    pushq %rax
    END
    incl %eax
    callq Lprec
    callq LawaitValue
    popq %rdx
    popq %rax
    callq LfuseProduct
    jnc LnextOp
    callq Lbinary
    jmp LnextOp
Lshort:
    pushq %rax
    callq Ltruth
    cmpl $TOK_AND,%edx
    jne 1f
    BEGIN
    testq %rax,%rax
    .byte 0x0f,0x84
    END
    jmp 2f
1:  BEGIN
    testq %rax,%rax
    .byte 0x0f,0x85
    END
2:  callq Lhole
    xchgq %rax,(%rsp)
    incl %eax
    callq Lprec
    callq LawaitValue
    popq %rax
    callq Lbind
    callq Ltruth
    jmp LnextOp
Lpipe:
    cmpl $TY_RANGE,%r12d
    jne 4f
    subq $STEP,%r14
    callq LrangePipeline
    jmp LnextOp
4:
    cmpl $TOK_KW_AWAIT,(%r14)
    jne 3f
    NEXT
    testl $TASK_TYPE,%r12d
    jz _rx_reject
    callq LwaitTask
    jmp LnextOp
3:  cmpl $TOK_DOT,(%r14)
    je Lpostfix
    cmpl $TOK_LBRACKET,(%r14)
    je Lpostfix
    cmpl $TOK_IDENT,(%r14)
    jne 1f
    movl $1,%eax
    callq Lcall
    jmp Lpostfix
1:  movl (%r14),%eax
    NEXT
    cmpl $TOK_LPAREN,(%r14)
    jne 2f
    NEXT
    REQUIRE(TOK_RPAREN)
2:  pushq %rax
    callq LawaitValue
    popq %rax
    callq Lcast
    jmp LnextOp
LexprDone:
    decl DEPTH(%r13)
    popq %rbx
    retq

Lprimary:
    GUARD
    movl (%r14),%eax
    cmpl $TOK_DOTDOT,%eax
    je LrangeOpen
    cmpl $TOK_DOTDOT_EQ,%eax
    je LrangeOpen
    cmpl $TOK_CARET,%eax
    je LrangeRelative
    cmpl $TOK_IDENT,%eax
    je Lident
    cmpl $TOK_KW_IF,%eax
    je LifExpression
    cmpl $TOK_KW_DYN,%eax
    je LdynLiteral
    NEXT
    cmpl $TOK_KW_REGION,%eax
    je Lregion
    cmpl $TOK_KW_SCOPE,%eax
    je Lscope
    cmpl $TOK_KW_MATCH,%eax
    je Lmatch
    cmpl $TOK_LBRACE,%eax
    je LrecordLiteral
    cmpl $TOK_KW_SPAWN,%eax
    je Lspawn
    cmpl $TOK_KW_AWAIT,%eax
    je Lawait
    cmpl $TOK_INT,%eax
    je Lliteral
    cmpl $TOK_FLOAT,%eax
    je Lliteral
    cmpl $TOK_KW_TRUE,%eax
    je Lboolean
    cmpl $TOK_KW_FALSE,%eax
    je Lboolean
    cmpl $TOK_LPAREN,%eax
    je LdelegateOrGroup
    cmpl $TOK_MINUS,%eax
    je Lneg
    cmpl $TOK_TILDE,%eax
    je Lnot
    cmpl $TOK_BANG,%eax
    je Lbang
    cmpl $TK_STRING,%eax
    je LstringValue
    cmpl $TK_LEN,%eax
    je Llength
    cmpl $TK_TOOL,%eax
    je Ltool
    cmpl $TK_MUTEX,%eax
    je LnewMutex
    cmpl $TK_PAR_FOR,%eax
    jae LparEach
    cmpl $TK_CHANNEL,%eax
    jae Lsync
    cmpl $TK_RANGE_ITER,%eax
    je Lpipeline
    cmpl $TK_ARRAY,%eax
    je Larray
    cmpl $TK_I64,%eax
    jae Lbuffer
    cmpl $TK_ASM,%eax
    je Linline
    cmpl $TK_INT_CAST,%eax
    jb _rx_reject
    cmpl $TK_SQRT,%eax
    ja _rx_reject
    pushq %rax
    REQUIRE(TOK_LPAREN)
    callq Lgroup
    callq LawaitValue
    popq %rax
    cmpl $TK_SQRT,%eax
    je Lsqrt
    cmpl $TK_ABS,%eax
    je Labs
Lcast:
    cmpl $TY_FLOAT,%r12d
    ja _rx_reject
    cmpl $TK_FLOAT_CAST,%eax
    je Lpromote
    cmpl $TK_INT_CAST,%eax
    jne _rx_reject
    testl %r12d,%r12d
    jz 1f
    // Out of range saturates and NaN is zero, as fcvtzs has it on ARM64.
    // The instruction answers both with the least integer.
    BEGIN
    movq %rax,%rcx
    movq %rax,%xmm0
    cvttsd2siq %xmm0,%rax
    cmpq $1,%rax
    jno 6f
    ucomisd %xmm0,%xmm0
    jnp 5f
    xorl %eax,%eax
    jmp 6f
5:  sarq $63,%rcx
    decq %rax
    subq %rcx,%rax
6:
    END
    xorl %r12d,%r12d
1:  retq
Lawait:
    // Include a method receiver and its postfix call in the operand.
    // Binary powers stop at 9, and a right operand may request 10.
    movl $AWAIT_BP,%eax
    callq Lprec
LawaitValue:
    testl $TASK_TYPE,%r12d
    jnz LwaitTask
    retq
Lgroup:
    pushq %r14
    callq Lexpr
    popq %rdx
    cmpl $TOK_COMMA,(%r14)
    jne 1f
    callq LmoveBare
    jmp LtupleLiteral
1:  cmpl $TOK_EQ,(%r14)
    je LtypeError
    REQUIRE(TOK_RPAREN)
    retq
Lident:
    movq 8(%r14),%rdx
    cmpl $0x6b736174,(%rdx)
    jne 1f
    cmpl $TOK_LPAREN,STEP(%r14)
    jne 1f
    movabsq $0x656361725f,%rax
    cmpq %rax,4(%rdx)
    je LtaskRace
    cmpq $0x6c6c615f,4(%rdx)
    je LtaskAll
1:
    cmpl $TOK_LT,STEP(%r14)
    je 5f
    cmpl $0x65707974,(%rdx)
    jne 4f
5:  callq LreflectLookup
    jnc 4f
    retq
4:
    testl $RX_VIEWS,FEATURES(%r13)
    jz 8f
    callq LviewLookup
    jnc 8f
    retq
8:
    callq LdiagnosticLookup
    jnc 6f
    retq
6:
    movabsq $0x706e695f6c6f6f74,%rax
    cmpq %rax,(%rdx)
    jne 7f
    cmpl $0x7475,8(%rdx)
    je LtoolInput
7:
    callq LstdLookup
    jnc 8f
    retq
8:  movq 8(%r14),%rdx
    callq LenumLookup
    testl %eax,%eax
    jnz LenumCtor
    callq LioLookup
    jnc 1f
    retq
1:
    cmpl $TOK_LBRACE,STEP(%r14)
    jne 2f
    movq 8(%r14),%rdx
    callq LstructByName
    testl %eax,%eax
    jnz LstructLiteral
2:    cmpl $TOK_LPAREN,STEP(%r14)
    jne 1f
    xorl %eax,%eax
    jmp Lcall
1:  movq 8(%r14),%rax
    NEXT
    callq LlookupValue
    testl %eax,%eax
    js 2f
    movl SLOTS+TYPE(%rbp,%rdx),%ecx
    testl %ecx,%ecx
    js LbatchIndex
    cmpl $LAMBDA_BASE,%ecx
    jae LlambdaCall
    callq Lload
    cmpl $TOK_PIPE,(%r14)
    jne LawaitValue
    cmpl $TOK_KW_AWAIT,STEP(%r14)
    jne LawaitValue
    retq
2:
    cmpq $0,LAMBDA_FN(%rbp)
    jne LlambdaCapture
    cmpl $0,DEAD(%rbp)
    je LmissingLocal
    xorl %eax,%eax
    jmp Lint
Lliteral:
    leal -1(%rax),%r12d
    movq -8(%r14),%rax
    jmp Limm
Lboolean:
    cmpl $TOK_KW_TRUE,%eax
    sete %al
    movzbl %al,%eax
Lint:
    xorl %r12d,%r12d
Limm:
    // mov eax,imm32 zero-extends without changing runtime flags.
    movl %eax,%ecx
    cmpq %rax,%rcx
    jne 1f
    BEGIN
    .byte 0xb8
    END
    EMIT32
    retq
1:  BEGIN
    .byte 0x48,0xb8
    END
    movq %rax,(%r15)
    addq $8,%r15
    retq
Lneg:
    movl $11,%eax
    callq Lprec
    callq LawaitValue
    cmpl $TY_FLOAT,%r12d
    ja LnominalNegate
    testl %r12d,%r12d
    jnz 1f
    BEGIN
    negq %rax
    END
    retq
1:  BEGIN
    btcq $63,%rax
    END
    retq
Lnot:
    movl $11,%eax
    callq Lprec
    callq LawaitValue
    cmpl $TY_FLOAT,%r12d
    ja _rx_reject
    testl %r12d,%r12d
    jnz _rx_reject
    BEGIN
    notq %rax
    END
    retq
Lbang:
    movl $11,%eax
    callq Lprec
    callq LawaitValue
    cmpl $TY_FLOAT,%r12d
    ja _rx_reject
    callq Ltruth
    BEGIN
    xorq $1,%rax
    END
    retq
Ltruth:
    testl %r12d,%r12d
    jz 1f
    BEGIN
    btrq $63,%rax
    END
1:  BEGIN
    testq %rax,%rax
    setne %al
    movzbl %al,%eax
    END
    xorl %r12d,%r12d
    retq
Lsqrt:
    callq Lpromote
    BEGIN
    movq %rax,%xmm0
    sqrtsd %xmm0,%xmm0
    movq %xmm0,%rax
    END
    retq
Labs:
    cmpl $TY_FLOAT,%r12d
    ja _rx_reject
    testl %r12d,%r12d
    jnz 1f
    BEGIN
    cqto
    xorq %rdx,%rax
    subq %rdx,%rax
    END
    retq
1:  BEGIN
    btrq $63,%rax
    END
    retq

#include "suggestions.inc"
