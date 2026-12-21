// Reserve user names before reading any field. A recursive reference sees
// the same index as its definition. No executable field access is emitted
// until the complete declaration pass has succeeded.
LforwardTypes:
    cmpq TOKENS(%r13),%r14
    jne 9f
    pushq %r14
1:  movl (%r14),%eax
    testl %eax,%eax
    jz 8f
    NEXT
    cmpl $TOK_KW_STRUCT,%eax
    jne 1b
    movq 8(%r14),%rdx
    REQUIRE(TOK_IDENT)
    callq LstdFamily
    testq %rdi,%rdi
    jnz _rx_reject
    callq LstructByName
    testl %eax,%eax
    jnz Lduplicate
    cmpl $TOK_LT,(%r14)
    je 3f
    cmpl $STRUCT_LIMIT,NSTRUCTS(%r13)
    jae _rx_reject
    incl NSTRUCTS(%r13)
    movq %rdx,(%rdi)
    movq %r14,ST_END(%rdi)
    jmp 1b
3:  movq STD_WORK(%r13),%rax
    leaq STD_FAMILIES(%rax),%rdi
    addq $(STD_METHODS-16),%rax
4:  cmpq %rax,%rdi
    jae _rx_reject
    cmpq $0,(%rdi)
    je 5f
    addq $16,%rdi
    jmp 4b
5:  movq %rdx,(%rdi)
    leaq (-2*STEP)(%r14),%rax
    cmpq TOKENS(%r13),%rax
    jbe 6f
    cmpl $TK_READONLY,-STEP(%rax)
    jne 6f
    subq $STEP,%rax
6:  movq %rax,8(%rdi)
    jmp 1b
8:  popq %r14
9:  retq

// rdi = family. Each user family has a field schema in compiler storage.
LfamilySchema:
    subq STD_WORK(%r13),%rdi
    subq $STD_FAMILIES,%rdi
    cmpq $(STD_FAMILY_LIMIT*16),%rdi
    jae _rx_reject
    shrq $4,%rdi
    imull $STRUCT_SIZE,%edi,%edi
    addq STD_WORK(%r13),%rdi
    addq $STD_SCHEMAS,%rdi
    retq
LgenericStruct:
    GUARD
    callq LstdFamily
    testq %rdi,%rdi
    jz _rx_reject
    callq LfamilySchema
    pushq %rdi
    subq $FN_SIZE,%rsp
    movq %rsp,%rbx
    callq LtypeParams
    movl F_NPARAMS(%rbx),%eax
    cmpl $8,%eax
    ja _rx_reject
    addq $FN_SIZE,%rsp
    popq %rbx
    movl %eax,ST_ARITY(%rbx)
    movq TYPE_PARAMS(%rbp),%rax
    subq $(3*STEP),%rax
    pushq %rax
    callq LreadStructFields
    movq $0,TYPE_PARAMS(%rbp)
    popq %rax
    movq %r14,8(%rax)
    jmp LscanFn
