// Test-only type grants are local to this compilation. Resolve names after
// signature indexing, so a grant may precede its structure declaration.
LtestableDirective:
    movq 8(%r14),%rdi
    movabsq $0x656c626174736574,%rax
    cmpq %rax,(%rdi)
    jne 3f
    cmpb $0,8(%rdi)
    jne 3f
    testl $8192,FEATURES(%r13)
    jz LaccessError
    movq STD_WORK(%r13),%rdi
    cmpq %rdi,%r14
    jae _rx_reject
    leaq (STD_RECEIVERS-8)(%rdi),%rcx
    addq $STD_TESTABLE,%rdi
    movq (STEP+8)(%r14),%rax
1:  cmpq %rcx,%rdi
    jae _rx_reject
    cmpq %rax,(%rdi)
    je 2f
    cmpq $0,(%rdi)
    je 2f
    addq $8,%rdi
    jmp 1b
2:  movq %rax,(%rdi)
    movq $TOK_SEMI,(%r14)
    NEXT
    movq $TOK_SEMI,(%r14)
3:  NEXT
    jmp LscanFn
LvalidateTestables:
    movq STD_WORK(%r13),%rsi
    addq $STD_TESTABLE,%rsi
1:  movq (%rsi),%rdx
    testq %rdx,%rdx
    jz 2f
    addq $8,%rsi
    callq LstdFamily
    testq %rdi,%rdi
    jnz 1b
    callq LstructByName
    testl %eax,%eax
    jz _rx_reject
    jmp 1b
2:  retq

// rax = function. Public methods and calls within their owner need no
// grant. A private free function in the embedded tape stays module-local.
LstdCheckFunction:
    movl F_OWNER(%rax),%ecx
    testl %ecx,%ecx
    jnz 1f
    cmpb $0,F_VIS(%rax)
    jne 2f
    cmpq STD_WORK(%r13),%r14
    jae 2f
    movq F_PARAMS(%rax),%rcx
    cmpq STD_WORK(%r13),%rcx
    jae _rx_reject
    retq
1:  cmpb $2,F_VIS(%rax)
    jb 2f
    cmpl FRAME_OWNER(%rbp),%ecx
    je 2f
    testl $8192,FEATURES(%r13)
    jz LaccessError
    cmpb $3,F_VIS(%rax)
    je 2f
    subl $TY_STRUCT_BASE,%ecx
    cmpl NSTRUCTS(%r13),%ecx
    jae _rx_reject
    imull $STRUCT_SIZE,%ecx,%ecx
    leaq STRUCTS(%r13,%rcx),%rdi
    jmp LtestableOwner
2:  retq

// rdi = nominal descriptor, all registers preserved. Generic descriptors
// point to a family entry, ordinary descriptors directly to a name.
LtestableOwner:
    testl $8192,FEATURES(%r13)
    jz _rx_reject
    pushq %rcx
    pushq %rdx
    movq (%rdi),%rdx
    movq %rdx,%rcx
    subq STD_WORK(%r13),%rcx
    subq $STD_FAMILIES,%rcx
    cmpq $(STD_FAMILY_LIMIT*16),%rcx
    jae 1f
    movq (%rdx),%rdx
1:  movq STD_WORK(%r13),%rcx
    addq $STD_TESTABLE,%rcx
2:  cmpq $0,(%rcx)
    je _rx_reject
    cmpq %rdx,(%rcx)
    je 3f
    addq $8,%rcx
    jmp 2b
3:  popq %rdx
    popq %rcx
    retq

// A typo cannot expose private imported names or synthetic keys.
LsuggestField:
    btl %r10d,ST_PRIVATE(%rbx)
    jc 1f
    movl %r10d,%eax
    shll $4,%eax
    movq ST_FIELDS(%rbx,%rax),%rsi
    jmp LsuggestCandidate
1:  retq
LsuggestFunction:
    cmpl $0,F_OWNER(%rbx)
    jne 1f
    cmpb $1,F_VIS(%rbx)
    je 2f
    movq F_PARAMS(%rbx),%rax
    cmpq STD_WORK(%r13),%rax
    jae 1f
2:  movq (%rbx),%rsi
    jmp LsuggestCandidate
1:  retq
