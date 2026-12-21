// Token positions are packed in the span table. Never index it from an
// embedded module, a synthesized declaration, or the EOF padding.
Llocation:
    movq SOURCE(%r13),%r8
    movq %r8,R_SOURCE(%rbx)
    movq %r8,R_MARGIN(%rbx)
    movq TOKENS(%r13),%rdi
    movq %r8,%rcx
    subq %rdi,%rcx
    subq $(4*STEP),%rcx
    movq ERR_TOKEN(%r13),%r9
    movq %r9,%r10
    subq %rdi,%r10
    cmpq %rcx,%r10
    ja 9f
    testq $(STEP-1),%r10
    jnz 9f
    shrq $4,%rcx
    incq %rcx
    movq %r8,%rdi
    xorl %eax,%eax
    repne scasb
    decq %rdi
    subq %r8,%rdi
    movq %rdi,%rax
    movq %rdi,%rdx
    cmpl $TOK_EOF,(%r9)
    je 4f
    movq SPANS(%r13),%rsi
    shrq $1,%r10
    movl (%rsi,%r10),%edx
    movl %edx,%eax
    andl $(MAX_SOURCE-1),%eax
    shrl $SOURCE_BITS,%edx
    cmpq %rdi,%rax
    ja 9f
    addq %rax,%rdx
    cmpq %rdi,%rdx
    cmovaq %rdi,%rdx
    // ARM reports the payload of a quoted token, excluding its delimiters.
    cmpb $34,(%r8,%rax)
    jne 4f
    incq %rax
    movq %rax,%rdx
1:  cmpq %rdi,%rdx
    jae 4f
    cmpb $34,(%r8,%rdx)
    je 4f
    cmpb $92,(%r8,%rdx)
    jne 3f
    incq %rdx
    cmpq %rdi,%rdx
    jae 4f
3:  incq %rdx
    jmp 1b
4:  movq %rax,R_START(%rbx)
    movq %rdx,R_END(%rbx)
    leaq (%r8,%rax),%rdi
    movl $1,%ecx
    movl $1,%edx
5:  cmpq %rdi,%r8
    jae 7f
    movzbl (%r8),%eax
    incq %r8
    cmpb $10,%al
    jne 6f
    incl %ecx
    movl $1,%edx
    movq %r8,R_MARGIN(%rbx)
    jmp 5b
6:  andb $192,%al
    cmpb $128,%al
    je 5b
    incl %edx
    jmp 5b
7:  movl %ecx,R_LINE(%rbx)
    movl %edx,R_COLUMN(%rbx)
9:  retq

// Suggestions and type names must refer to a complete interned name.
LvalidName:
    movq NAME_BASE(%r13),%rax
    movq %rsi,%rdx
    subq %rax,%rdx
    cmpq $(NAME_LIMIT*NAME_SIZE),%rdx
    jae 1f
    testl $(NAME_SIZE-1),%edx
    jnz 1f
    shrq $NAME_SHIFT,%rdx
    cmpl NNAMES(%r13),%edx
    jae 1f
    cmpb $0,(NAME_SIZE-1)(%rsi)
    jne 1f
    clc
    retq
1:  stc
    retq
