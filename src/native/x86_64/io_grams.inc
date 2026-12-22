// Index of the short windows of a byte column: the contract of
// src/kernels/grams.inc. A byte takes a widened slot of eight here.
// u8_gram_add(bytes, start, end, width, mask, keys, counts, state)
// rbx: start of the window, rbp: end of the record, r12: bytes, r13: slots,
// r14: keys, r15: counts, r9: state, rcx: width, r10: key, r11: slot.
// On the stack: limit of the starts, number of windows, mask.
LgramAdd:
    DISJOINT(%r9,8(%rsp),LbyteError)
    DISJOINT(%r9,16(%rsp),LbyteError)
    DISJOINT(8(%rsp),16(%rsp),LbyteError)
    movq 8(%rsp),%r10
    movq 16(%rsp),%r11
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $24,%rsp
    cmpq %rdx,%rsi
    ja LgramBad
    cmpq (%rdi),%rdx
    ja LgramBad
    leaq -1(%rcx),%rax
    cmpq $2,%rax
    ja LgramBad
    movq (%r9),%r13
    testq %r13,%r13
    jz LgramBad
    leaq -1(%r13),%rax
    testq %rax,%r13
    jnz LgramBad
    cmpq (%r10),%r13
    jne LgramBad
    cmpq $1,%rcx
    jne 1f
    cmpq $256,%r13
    jb LgramBad
1:  leaq (%r13,%r13,2),%rax
    testq %r8,%r8
    cmovzq %r13,%rax
    cmpq %rax,(%r11)
    jb LgramBad
    movq %rdx,%rax
    subq %rsi,%rax
    subq %rcx,%rax
    jb LgramEmpty
    incq %rax
    movq %rax,8(%rsp)
    addq %rsi,%rax
    movq %rax,(%rsp)
    movq %r8,16(%rsp)
    movq %rsi,%rbx
    movq %rdx,%rbp
    movq BUF_DATA(%rdi),%r12
    movq BUF_DATA(%r9),%r14
    movq BUF_DATA(%r10),%r15
    movq BUF_DATA(%r11),%r9
LgramNext:
    movq (%r12,%rbx,8),%r10
    movq %r10,%r11
    cmpq $1,%rcx
    je LgramSlot
    shlq $8,%r10
    orq 8(%r12,%rbx,8),%r10
    cmpq $2,%rcx
    je 1f
    shlq $8,%r10
    orq 16(%r12,%rbx,8),%r10
1:  movq %r10,%rax                  // hash_i64(key)
    xorl %edx,%edx
    xorl %edi,%edi
    callq LhtChecksum
    leaq -1(%r13),%r11
    andq %rax,%r11
LgramSlot:
    movq 16(%rsp),%rdx
    leaq (%r13,%r11),%rdi           // slot of the union of masks
    testq %rdx,%rdx
    jz 1f
    orq %rdx,(%r9,%rdi,8)
    addq %r13,%rdi                  // slot of the representative
1:  movq (%r15,%r11,8),%rax
    testq %rax,%rax
    jnz LgramSeen
    movq %r10,(%r14,%r11,8)
    testq %rdx,%rdx
    jz LgramCount
    movq %rbp,%rax
    subq %rbx,%rax
    movl $15,%esi
    cmpq %rsi,%rax
    cmovaq %rsi,%rax
    movq %rbx,%rsi
    shlq $4,%rsi
    orq %rsi,%rax
    movq %rax,(%r9,%rdi,8)
    movq $1,(%r15,%r11,8)
    movq %rbp,(%r9,%r11,8)
    jmp LgramAdvance
LgramSeen:
    cmpq (%r14,%r11,8),%r10
    jne LgramAdvance
LgramCount:
    xorl %esi,%esi
    cmpq (%r9,%r11,8),%rbp
    setne %sil
    addq %rsi,%rax
    movq %rbp,(%r9,%r11,8)
    movq %rax,(%r15,%r11,8)
    testq %rdx,%rdx
    jz LgramAdvance
    movq (%r9,%rdi,8),%rax          // refine the common prefix
    movl %eax,%edx
    andl $15,%edx
    cmpq %rcx,%rdx
    jbe LgramAdvance
    shrq $4,%rax
    cmpq %rbx,%rax
    ja LgramBad
    movq %rbp,%rsi
    subq %rbx,%rsi
    cmpq %rsi,%rdx
    cmovaq %rsi,%rdx
    leaq (%r12,%rax,8),%r8
    leaq (%r12,%rbx,8),%r10
    movq %rcx,%r11
2:  cmpq %rdx,%r11
    jae 3f
    movq (%r8,%r11,8),%rsi
    cmpq (%r10,%r11,8),%rsi
    jne 3f
    incq %r11
    jmp 2b
3:  shlq $4,%rax
    orq %r11,%rax
    movq %rax,(%r9,%rdi,8)
LgramAdvance:
    incq %rbx
    cmpq (%rsp),%rbx
    jb LgramNext
    movq 8(%rsp),%rax
    jmp LgramDone
LgramEmpty:
    xorl %eax,%eax
    jmp LgramDone
LgramBad:
    movq $-1,%rax
LgramDone:
    addq $24,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    retq
