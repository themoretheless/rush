Lramp64:
    SPAN(%rdi,%rsi,%rdx,%rax,Linvalid)
    testq %r9,%r9
    js Linvalid
    movq BUF_DATA(%rdi),%rdi
    leaq (%rdi,%rsi,8),%rdi
    movq %rdx,%rax
    testq %rdx,%rdx
    jz 2f
    movq %rcx,%rsi
    movq %r9,%r10
1:  movq %rcx,(%rdi)
    addq $8,%rdi
    addq %r8,%rcx
    decq %r10
    cmovzq %rsi,%rcx
    cmovzq %r9,%r10
    decq %rdx
    jnz 1b
2:  retq

// Each descriptor is (byte offset << 32) | byte count. r9 and r10
// own the two byte buffers, r11 is the next destination offset. A
// failed span leaves the preceding output intact, as on ARM64.
LcopySpan:
    movq (%rdx),%rsi
    addq $8,%rdx
    movl %esi,%ecx
    shrq $32,%rsi
    leaq (%rsi,%rcx),%rax
    cmpq (%r9),%rax
    ja 1f
    leaq (%r11,%rcx),%rax
    cmpq (%r10),%rax
    ja 1f
    movq BUF_DATA(%r9),%rdi
    leaq (%rdi,%rsi,8),%rsi
    movq BUF_DATA(%r10),%rdi
    leaq (%rdi,%r11,8),%rdi
    rep movsq
    clc
    retq
1:  stc
    retq
Lconcat8:
    DISJOINT(%rdi,%rdx,Linvalid)
    cmpq (%rdi),%rsi
    ja Linvalid
    movq %rdi,%r10
    movq %rdx,%r9
    movq %rsi,%r11
    movq BUF_DATA(%rcx),%rdx
    movq (%rcx),%r8
    testq %r8,%r8
    jz 2f
1:  callq LcopySpan
    jc Linvalid
    movq %rax,%r11
    decq %r8
    jnz 1b
2:  movq %r11,%rax
    retq

// Gather the prefix once, followed by stride consecutive descriptors
// per requested row. Guard both output tables before the first store.
// stride < 2^31 and count <= ARENA_SIZE/8 bound their product.
Lgather8:
    DISJOINT(%rdi,%r9,Linvalid)
    DISJOINT(%rsi,8(%rsp),Linvalid)
    DISJOINT(%rsi,16(%rsp),Linvalid)
    DISJOINT(%rdx,8(%rsp),Linvalid)
    DISJOINT(%rdx,16(%rsp),Linvalid)
    DISJOINT(8(%rsp),16(%rsp),Linvalid)
    SPAN(%rdx,%rcx,%r8,%rax,Linvalid)
    cmpq $2,(%rsi)
    jb Linvalid
    movq 8(%rsp),%r10
    movq 16(%rsp),%r11
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    movq %r8,%rbx
    movq BUF_DATA(%rdx),%r15
    leaq (%r15,%rcx,8),%r15
    movq BUF_DATA(%rsi),%rdx
    movq (%rdx),%rax
    testq %rax,%rax
    js LgatherInvalid
    movl %eax,%ebp
    testl %ebp,%ebp
    jle LgatherInvalid
    shrq $32,%rax
    movq %rax,%xmm0
    movq 8(%rdx),%r8
    addq $16,%rdx
    movq (%rsi),%rax
    subq $2,%rax
    subq %r8,%rax
    jb LgatherInvalid
    leaq (%rdx,%r8,8),%r14
    movq %rdx,%rsi
    xorl %edx,%edx
    divq %rbp
    movq %rax,%xmm1
    movq %rsi,%rdx
    movq %rbp,%rax
    imulq %rbx,%rax
    addq %r8,%rax
    cmpq (%r10),%rax
    ja LgatherInvalid
    cmpq (%r11),%rax
    ja LgatherInvalid
    movq BUF_DATA(%r10),%r12
    movq BUF_DATA(%r11),%r13
    movq %r9,%r10
    movq %rdi,%r9
    xorl %r11d,%r11d
    testq %r8,%r8
    jnz LgatherItem
LgatherRow:
    testq %rbx,%rbx
    jz LgatherDone
    movq (%r15),%rax
    addq $8,%r15
    movq %xmm0,%rcx
    subq %rcx,%rax
    movq %xmm1,%rcx
    cmpq %rcx,%rax
    jae LgatherInvalid
    imulq %rbp,%rax
    leaq (%r14,%rax,8),%rdx
    movq %rbp,%r8
    decq %rbx
LgatherItem:
    callq LcopySpan
    jc LgatherInvalid
    movq %r11,(%r12)
    movq %rax,%rcx
    subq %r11,%rcx
    movq %rcx,(%r13)
    addq $8,%r12
    addq $8,%r13
    movq %rax,%r11
    decq %r8
    jnz LgatherItem
    jmp LgatherRow
LgatherInvalid:
    movq $-22,%r11
LgatherDone:
    movq %r11,%rax
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    retq

// ASCII whitespace splits words. Non-ASCII input requests the Unicode
// fallback. A leading one distinguishes short keys with embedded NUL.
.macro ASCII_NEXT delim
    movzbl (%rdi),%ecx
    addq $8,%rdi
    testb %cl,%cl
    js LbyteError
    cmpb $(32),%cl
    je \delim
    leal -9(%rcx),%eax
    cmpl $(4),%eax
    jbe \delim
    leal -65(%rcx),%eax
    cmpl $(25),%eax
    ja 91f
    addl $(32),%ecx
91:
.endm
Ltoken8:
    SPAN(%rdi,%rsi,%rdx,%rax,Linvalid)
    movq (%rcx),%r8
    testq %r8,%r8
    jz Linvalid
    movq BUF_DATA(%rcx),%r9
    movq BUF_DATA(%rdi),%rdi
    leaq (%rdi,%rsi,8),%rdi
1:  xorl %esi,%esi
2:  testq %rdx,%rdx
    jz 5f
    decq %rdx
    ASCII_NEXT 4f
    cmpq %r8,%rsi
    jae 3f
    cmpb (%r9,%rsi,8),%cl
    jne 3f
    incq %rsi
    jmp 2b
3:  movq $-1,%rsi
    jmp 2b
4:  cmpq %r8,%rsi
    jne 1b
5:  xorl %eax,%eax
    cmpq %r8,%rsi
    sete %al
    retq
Lwords8:
    SPAN(%rdi,%rsi,%rdx,%rax,Linvalid)
    movq (%rcx),%r8
    movq BUF_DATA(%rcx),%r9
    movq BUF_DATA(%rdi),%rdi
    leaq (%rdi,%rsi,8),%rdi
    xorl %r10d,%r10d
1:  movl $1,%r11d
    xorl %esi,%esi
2:  testq %rdx,%rdx
    jz 3f
    decq %rdx
    ASCII_NEXT 3f
    shlq $8,%r11
    orq %rcx,%r11
    incq %rsi
    jmp 2b
3:  decq %rsi
    cmpq $6,%rsi
    ja 4f
    cmpq %r8,%r10
    jae Linvalid
    movq %r11,(%r9,%r10,8)
    incq %r10
4:  testq %rdx,%rdx
    jnz 1b
    movq %r10,%rax
    retq

// Gather accepts a mutable index buffer as the destination. Each index
// is consumed before its corresponding slot is replaced.
LbufGather:
    DISJOINT(%rdi,%rsi,LbyteError)
    cmpq (%rdi),%rcx
    ja LbyteError
    cmpq (%rdx),%rcx
    ja LbyteError
    movq (%rsi),%r8
    movq BUF_DATA(%rsi),%rsi
    movq BUF_DATA(%rdi),%rdi
    movq BUF_DATA(%rdx),%rdx
    xorl %eax,%eax
1:  cmpq %rcx,%rax
    jae 2f
    movq (%rdx,%rax,8),%r9
    cmpq %r8,%r9
    jae LbyteError
    movq (%rsi,%r9,8),%r9
    movq %r9,(%rdi,%rax,8)
    incq %rax
    jmp 1b
2:  retq

LfilterGt:
    movq (%rdi),%r8
    cmpq (%rdx),%r8
    ja LbyteError
    movq BUF_DATA(%rdi),%rdi
    movq BUF_DATA(%rdx),%rdx
    movq %rsi,%xmm0
    xorl %eax,%eax
    xorl %ecx,%ecx
1:  cmpq %r8,%rcx
    jae 3f
    movsd (%rdi,%rcx,8),%xmm1
    ucomisd %xmm0,%xmm1
    jbe 2f
    movq %rcx,(%rdx,%rax,8)
    incq %rax
2:  incq %rcx
    jmp 1b
3:  retq
