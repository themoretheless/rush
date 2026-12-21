// Input rbx points into a NUL-terminated, padded compiler buffer.
// Return the next non-trivia token as eax and its byte span as rsi,rdx.
// Consume strings and comments atomically so their braces never affect
// a definition or an actual argument.
#define CT_IDENT 256
#define CT_EXPECT(k) callq LctNext ; cmpl $k,%eax ; jne LlexError
LctNext:
    movq %rbx,%xmm4
1:  movq %rbx,%rsi
    movzbl (%rbx),%eax
    testl %eax,%eax
    jz 8f
    incq %rbx
    cmpl $32,%eax
    je 1b
    cmpl $9,%eax
    je 1b
    cmpl $10,%eax
    je 1b
    cmpl $13,%eax
    je 1b
    cmpl $34,%eax
    je 4f
    cmpl $47,%eax
    jne 6f
    cmpb $42,(%rbx)
    je 3f
    cmpb $47,(%rbx)
    jne 8f
2:  cmpb $0,(%rbx)
    je 1b
    incq %rbx
    cmpb $10,-1(%rbx)
    jne 2b
    jmp 1b
3:  incq %rbx
    cmpb $0,(%rbx)
    je LlexError
    cmpw $0x2f2a,(%rbx)
    jne 3b
    addq $2,%rbx
    jmp 1b
4:  cmpb $92,(%rbx)
    jne 5f
    incq %rbx
    cmpb $0,(%rbx)
    je LlexError
    incq %rbx
    jmp 4b
5:  cmpb $0,(%rbx)
    je LlexError
    incq %rbx
    cmpb $34,-1(%rbx)
    jne 4b
    jmp 8f
6:  movl %eax,%edx
    callq Lletter
    movl %edx,%eax
    ja 8f
7:  movq %rbx,%rdi
    callq LidentifierEnd
    ja 9f
    incq %rbx
    jmp 7b
9:  movl $CT_IDENT,%eax
8:  // Charge rescanned bytes including comments, plus one per token.
    movq %xmm4,%rcx
    subq %rbx,%rcx
    decl %ecx
    addl %ecx,CT_BUDGET(%r12)
    js LlexError
    movq %rbx,%rdx
    subq %rsi,%rdx
    retq

// Parse a balanced block. Return the first body byte in r10 and the
// closing brace in rsi. The source cursor stays past the block.
LctBlock:
    CT_EXPECT(123)
    movq %rbx,%r10
    movl $1,%r9d
1:  callq LctNext
    testl %eax,%eax
    jz LlexError
    cmpl $123,%eax
    jne 2f
    incl %r9d
2:  cmpl $125,%eax
    jne 1b
    decl %r9d
    jnz 1b
    retq

// Look up rsi,rdx in the array [r9,r10), stride eax. The returned
// descriptor is in r9 or r9==r10 on a miss. Preserve the query.
LctFind:
    cmpq %r10,%r9
    jae 2f
    cmpq 8(%r9),%rdx
    jne 1f
    movq (%r9),%rdi
    movq %rdx,%rcx
    pushq %rsi
    repe cmpsb
    popq %rsi
    je 2f
1:  addq %rax,%r9
    jmp LctFind
2:  retq
