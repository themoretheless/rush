// Evaluate fields exactly once in caller order. The declaration schema
// supplies field positions; unification uses a private substitution frame.
// Once all variables are bound the normal nominal cache owns the layout.
#define INFER_SCHEMA (FRAME_SIZE+FN_SIZE)
#define INFER_FAMILY (INFER_SCHEMA+8)
#define INFER_MASK (INFER_FAMILY+8)
#define INFER_SIZE (INFER_MASK+8)
LinferLiteral:
    callq LstdFamily
    testq %rdi,%rdi
    jz LstringLookup
    cmpq STD_WORK(%r13),%r14
    jae LstringLookup
    cmpl $TOK_DOTDOT,(2*STEP)(%r14)
    je LinferSpread
    GUARD
    pushq %rbx
    subq $INFER_SIZE,%rsp
    movq %rsp,%rbx
    movq %rdi,INFER_FAMILY(%rbx)
    movq $0,INFER_MASK(%rbx)
    callq LfamilySchema
    movq %rdi,INFER_SCHEMA(%rbx)
    movl ST_ARITY(%rdi),%eax
    testl %eax,%eax
    jz _rx_reject
    movl %eax,(FRAME_SIZE+F_NPARAMS)(%rbx)
    movl ST_COUNT(%rdi),%eax
    callq Limm
    callq Lallocate
    BEGIN
    pushq %rax
    END
    leaq SUBSTITUTIONS(%rbx),%rdi
    movl $-1,%eax
    movl $PARAM_LIMIT,%ecx
    rep stosl
    addq $(2*STEP),%r14
LinferField:
    cmpl $TOK_RBRACE,(%r14)
    je LinferFinish
    movq 8(%r14),%rax
    REQUIRE(TOK_IDENT)
    movq INFER_SCHEMA(%rbx),%rdi
    xorl %ecx,%ecx
1:  cmpl ST_COUNT(%rdi),%ecx
    jae _rx_reject
    movl %ecx,%edx
    shll $4,%edx
    cmpq ST_FIELDS(%rdi,%rdx),%rax
    je 2f
    incl %ecx
    jmp 1b
2:  btsq %rcx,INFER_MASK(%rbx)
    pushq %rcx
    movl ST_FIELDS+8(%rdi,%rdx),%ecx
    pushq %rcx
    cmpl $TOK_COLON,(%r14)
    jne 3f
    NEXT
    callq LexprMove
    jmp 4f
3:  callq Llookup
    testl %eax,%eax
    js LmissingLocal
    callq Lload
    leaq -STEP(%r14),%rdx
    callq LmoveBare
4:  popq %rax
    testl $TASK_TYPE,%eax
    jnz 5f
    pushq %rax
    callq LawaitValue
    popq %rax
5:  cmpl $TY_FLOAT,%eax
    ja 6f
    callq Lconvert
    jmp 7f
6:  movl %r12d,%edx
    pushq %rbp
    pushq %rbx
    movq %rbx,%rbp
    addq $FRAME_SIZE,%rbx
    callq Lunify
    popq %rbx
    popq %rbp
7:  popq %rax
    callq LstoreFixedSlot
    cmpl $TOK_COMMA,(%r14)
    jne LinferFinish
    NEXT
    jmp LinferField
LinferFinish:
    REQUIRE(TOK_RBRACE)
    movq INFER_FAMILY(%rbx),%rsi
    movl (FRAME_SIZE+F_NPARAMS)(%rbx),%ecx
    leaq SUBSTITUTIONS(%rbx),%rdx
    xorl %edi,%edi
1:  cmpl $(TYPE_LIMIT-1),(%rdx,%rdi,4)
    ja _rx_reject
    incl %edi
    cmpl %ecx,%edi
    jb 1b
    callq LinternNominal
    movq INFER_MASK(%rbx),%rdx
    addq $INFER_SIZE,%rsp
    popq %rbx
    movl %eax,%r12d
    BEGIN
    popq %rax
    END
    callq LcheckMissingFields
    stc
    retq
LinferSpread:
    cmpl $TOK_IDENT,(3*STEP)(%r14)
    jne _rx_reject
    pushq %rdi
    movq (3*STEP+8)(%r14),%rax
    callq Llookup
    testl %eax,%eax
    js _rx_reject
    movl SLOTS+TYPE(%rbp,%rdx),%r12d
    callq LstructLayout
    popq %rax
    cmpq %rax,(%rdi)
    jne _rx_reject
    movl %r12d,%eax
    andl $~TY_CONST,%eax
    jmp LnominalLiteral
