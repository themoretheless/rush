// Failure-only paths. The parser has consumed an identifier unless the
// caller explicitly supplies its token. A slot whose declaration does not
// dominate the use differs from a name that was never declared.
LmissingLocal:
    leaq -STEP(%r14),%rdx
    jmp LmissingAt
LmissingHere:
    movq %r14,%rdx
LmissingAt:
    movq 8(%rdx),%r12
    movq %rbp,%rdi
1:  movl NSLOTS(%rdi),%ecx
2:  decl %ecx
    js 3f
    btq %rcx,LIVE(%rdi)
    jc 2b
    movl %ecx,%eax
    shll $4,%eax
    cmpq SLOTS(%rdi,%rax),%r12
    jne 2b
    movl $15,%eax
    jmp Ldiagnose
3:  movq LAMBDA_PARENT(%rdi),%rdi
    testq %rdi,%rdi
    jnz 1b
    jmp LundefinedName

LmissingCall:
    leaq -STEP(%r14),%rdx
LundefinedName:
    movq %rdx,%r14
    callq LsuggestBegin
    testl %r11d,%r11d
    jz 7f
    xorl %r10d,%r10d
1:  cmpl NSLOTS(%rbp),%r10d
    jae 3f
    btq %r10,LIVE(%rbp)
    jnc 2f
    btq %r10,MOVED(%rbp)
    jc 2f
    movl %r10d,%eax
    shll $4,%eax
    movq SLOTS(%rbp,%rax),%rsi
    callq LsuggestCandidate
2:  incl %r10d
    jmp 1b
3:  xorl %r10d,%r10d
    leaq FUNCTIONS(%r13),%rbx
4:  cmpl NFNS(%r13),%r10d
    jae 5f
    callq LsuggestFunction
    addq $FN_SIZE,%rbx
    incl %r10d
    jmp 4b
5:  xorl %r10d,%r10d
    leaq STRUCTS(%r13),%rbx
6:  cmpl NSTRUCTS(%r13),%r10d
    jae 7f
    movq (%rbx),%rsi
    callq LsuggestCandidate
    addq $STRUCT_SIZE,%rbx
    incl %r10d
    jmp 6b
7:  movl $10,%eax
    jmp LdiagnoseHere

// Only fields of the selected receiver are candidates. A miss followed
// by '(' was a failed method lookup, including the delegate fallback.
LunknownField:
    cmpl $TOK_LPAREN,(%r14)
    je LmissingCall
    subq $STEP,%r14
    movq %rdi,%rbx
    callq LsuggestBegin
    testl %r11d,%r11d
    jz LinvalidField
    xorl %r10d,%r10d
1:  cmpl ST_COUNT(%rbx),%r10d
    jae LinvalidField
    callq LsuggestField
    incl %r10d
    jmp 1b
LomittedField:
    subq $STEP,%r14
LinvalidField:
    movl $22,%eax
    jmp LdiagnoseHere
LimmutableAssign:
    addq $(2*STEP),%r14
LimmutablePath:
    movl $12,%eax
    jmp LdiagnoseHere
LregionEscape:
    movq REGIONS(%rbp),%rdx
    movl $30,%eax
    cmpl $TOK_KW_REGION,REG_KIND(%rdx)
    je LerrorPrevious
    testl $TASK_TYPE,%r12d
    jz _rx_reject
    movl $33,%eax
    jmp LerrorPrevious

// A compiler-private key or stack slot need not be a string. Accept only
// an aligned, assigned row of the per-compilation intern table.
LsuggestBegin:
    xorl %r11d,%r11d
    testl $RX_REPORT,FEATURES(%r13)
    jz 1f
    cmpl $TOK_IDENT,(%r14)
    jne 1f
    movq 8(%r14),%r12
    movq %r12,%rsi
    callq LsuggestInterned
    jnc 1f
    cmpb $0,1(%r12)
    je 1f
    movl $3,%r11d
1:  retq
LsuggestInterned:
    movq %rsi,%rax
    subq NAME_BASE(%r13),%rax
    testb $(NAME_SIZE-1),%al
    jnz 1f
    shrq $NAME_SHIFT,%rax
    movl NNAMES(%r13),%ecx
    cmpq %rcx,%rax
    jae 1f
    cmpb $0,32(%rsi)
    jne 1f
    stc
    retq
1:  clc
    retq

// Bounded Levenshtein search over at most 32 bytes per identifier. The
// single row holds the previous and current costs in disjoint prefixes.
// Keep the first best match, preferring locals to functions and types.
LsuggestCandidate:
    cmpl $1,%r11d
    jbe 9f
    cmpq %r12,%rsi
    je 9f
    callq LsuggestInterned
    jnc 9f
    GUARD
    subq $48,%rsp
    xorl %ecx,%ecx
1:  movb %cl,(%rsp,%rcx)
    cmpb $0,(%rsi,%rcx)
    je 2f
    incl %ecx
    jmp 1b
2:  xorl %ecx,%ecx
3:  cmpb $0,(%r12,%rcx)
    je 5f
    movzbl (%rsp),%edi
    incl %ecx
    movb %cl,(%rsp)
    xorl %edx,%edx
4:  cmpb $0,(%rsi,%rdx)
    je 3b
    movb -1(%r12,%rcx),%al
    cmpb (%rsi,%rdx),%al
    setne %al
    movzbl %al,%eax
    addl %edi,%eax
    movzbl (%rsp,%rdx),%r8d
    incl %edx
    movzbl (%rsp,%rdx),%edi
    cmpl %edi,%r8d
    cmoval %edi,%r8d
    incl %r8d
    cmpl %r8d,%eax
    cmoval %r8d,%eax
    movb %al,(%rsp,%rdx)
    jmp 4b
5:  movzbl (%rsp,%rdx),%eax
    addq $48,%rsp
    cmpl %r11d,%eax
    jae 9f
    movl %eax,%r11d
    movq %rsi,ERR_SUGGEST(%r13)
9:  retq
