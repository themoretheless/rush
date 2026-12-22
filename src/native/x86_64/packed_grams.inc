// Index one record per call, following kernels/grams.inc. The state table
// contains either just last-end markers or three planes of equal length
// (markers, union masks and packed representative offset/prefix pairs).
.globl _rush_asm_u8_gram_add
_rush_asm_u8_gram_add:
    CHECK(%rdi,1,LbyteError)
    CHECK(%r9,8,LbyteError)
    CHECK(8(%rsp),8,LbyteError)
    CHECK(16(%rsp),8,LbyteError)
    DISJOINT(%rdi,%r9,LbyteError)
    DISJOINT(%rdi,8(%rsp),LbyteError)
    DISJOINT(%rdi,16(%rsp),LbyteError)
    DISJOINT(%r9,8(%rsp),LbyteError)
    DISJOINT(%r9,16(%rsp),LbyteError)
    DISJOINT(8(%rsp),16(%rsp),LbyteError)
    cmpq %rdx,%rsi
    ja LbyteError
    cmpq BUF_LEN_OFF(%rdi),%rdx
    ja LbyteError
    leaq -1(%rcx),%rax
    cmpq $2,%rax
    ja LbyteError
    movq 8(%rsp),%r10
    movq 16(%rsp),%r11
    movq BUF_LEN_OFF(%r9),%rax
    testq %rax,%rax
    jz LbyteError
    cmpq BUF_LEN_OFF(%r10),%rax
    jne LbyteError
    leaq -1(%rax),%r10
    testq %rax,%r10
    jnz LbyteError
    cmpq $1,%rcx
    jne 1f
    cmpq $256,%rax
    jb LbyteError
1:  testq %r8,%r8
    jz 2f
    // Every offset must fit in the upper sixty bits.
    movq %rdx,%r10
    shrq $60,%r10
    jnz LbyteError
    leaq (%rax,%rax,2),%rax
2:  cmpq BUF_LEN_OFF(%r11),%rax
    ja LbyteError
    movq %rdx,%rax
    subq %rsi,%rax
    subq %rcx,%rax
    jb LpackedZero
    incq %rax
    movq %rax,%xmm0            // number of windows
    cmpq $1,%rcx
    je 3f
    callq LpackedCrcProbe
3:  movq 8(%rsp),%r10
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    movq BUF_DATA_OFF(%r10),%r12
    movq BUF_DATA_OFF(%r11),%r13
    movq BUF_LEN_OFF(%r9),%r14
    decq %r14                  // slot mask
    movq %xmm0,%r15
    addq %rsi,%r15             // exclusive window limit
    movq BUF_DATA_OFF(%r9),%r9
    movq BUF_DATA_OFF(%rdi),%rdi
    movq %rcx,%xmm1
    movq %rdi,%xmm2

    // A direct byte index for width one. For wider windows load only
    // the two or three bytes in range, then hash the big-endian key.
.p2align 4
LgramNext:
    movzbl (%rdi,%rsi),%ebx
    movl %ebx,%ebp
    cmpq $1,%rcx
    je LgramSlot
    shll $8,%ebx
    movb 1(%rdi,%rsi),%bl
    cmpq $2,%rcx
    je 1f
    shll $8,%ebx
    movb 2(%rdi,%rsi),%bl
1:  cmpl $2,LpackedCrcMode(%rip)
    jne 2f
    xorl %ebp,%ebp
    crc32q %rbx,%rbp
    jmp 3f
2:  movl %ebx,%eax
    callq LpackedCrcWord
    movl %eax,%ebp
3:  andq %r14,%rbp

LgramSlot:
    testq %r8,%r8
    jz 1f
    leaq 8(%r13,%r14,8),%r11
    orq %r8,(%r11,%rbp,8)     // collisions still contribute to the mask
    leaq 8(%r11,%r14,8),%r11
1:  cmpq $0,(%r12,%rbp,8)
    jne LgramSeen
    movq %rbx,(%r9,%rbp,8)
    testq %r8,%r8
    jz LgramCount
    movq %rdx,%rax
    subq %rsi,%rax
    movl $15,%r10d
    cmpq %r10,%rax
    cmovaq %r10,%rax
    movq %rsi,%r10
    shlq $4,%r10
    orq %r10,%rax
    movq %rax,(%r11,%rbp,8)
    movq %rdx,(%r13,%rbp,8)
    movq $1,(%r12,%rbp,8)
    jmp LgramAdvance
LgramSeen:
    cmpq %rbx,(%r9,%rbp,8)
    jne LgramAdvance
LgramCount:
    cmpq %rdx,(%r13,%rbp,8)
    je 1f
    movq %rdx,(%r13,%rbp,8)
    incq (%r12,%rbp,8)
1:  testq %r8,%r8
    jz LgramAdvance

    // Refine even on repeated hits in one record. A representative
    // must precede this window. Clamp both reads to the record end.
    movq (%r11,%rbp,8),%rax
    movl %eax,%ebx
    andl $15,%ebx
    cmpq %rcx,%rbx
    jbe LgramAdvance
    shrq $4,%rax
    cmpq %rsi,%rax
    ja LgramBad
    movq %rdx,%r10
    subq %rsi,%r10
    cmpq %r10,%rbx
    cmovaq %r10,%rbx
    movq %rcx,%r10
    leaq (%rdi,%rsi),%rcx
    addq %rdi,%rax
2:  cmpq %rbx,%r10
    jae 3f
    movzbl (%rax,%r10),%edi
    cmpb (%rcx,%r10),%dil
    jne 3f
    incq %r10
    jmp 2b
3:  movq %xmm1,%rcx
    movq %xmm2,%rdi
    subq %rdi,%rax
    shlq $4,%rax
    orq %r10,%rax
    movq %rax,(%r11,%rbp,8)

LgramAdvance:
    incq %rsi
    cmpq %r15,%rsi
    jb LgramNext
    movq %xmm0,%rax
    jmp LgramDone
LgramBad:
    movq $-1,%rax
LgramDone:
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    retq
