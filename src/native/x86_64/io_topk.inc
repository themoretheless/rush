// Top k uses the two output buffers as a min-heap. The least valuable
// candidate is at the root, ordered by score, then descending row ID.
// NaNs never enter the heap and an equal score cannot evict an older ID.
Ltop64:
    DISJOINT(%rdi,%r8,Linvalid)
    DISJOINT(%rcx,%r8,Linvalid)
    cmpq (%rdi),%rdx
    ja Linvalid
    cmpq (%rsi),%rdx
    ja Linvalid
    cmpq (%rcx),%r9
    ja Linvalid
    cmpq (%r8),%r9
    ja Linvalid
    testq %r9,%r9
    jz LzeroDot
    movq BUF_DATA(%rdi),%rdi
    movq BUF_DATA(%rsi),%rsi
    movq BUF_DATA(%rcx),%rcx
    movq BUF_DATA(%r8),%r8
    pushq %rbx
    pushq %r12
    xorl %eax,%eax
    xorl %r10d,%r10d
LtopNext:
    cmpq %rdx,%r10
    jae LtopDone
    cmpb $0,(%rsi,%r10,8)
    je LtopSkip
    movsd (%rdi,%r10,8),%xmm0
    cmpq %r9,%rax
    jae LtopTest
    ucomisd %xmm0,%xmm0
    jp LtopSkip
    movq %rax,%r11
    incq %rax
LtopUp:
    testq %r11,%r11
    jz LtopStore
    leaq -1(%r11),%rbx
    shrq $1,%rbx
    movsd (%r8,%rbx,8),%xmm1
    ucomisd %xmm0,%xmm1
    jb LtopStore
    movq (%rcx,%rbx,8),%r12
    movsd %xmm1,(%r8,%r11,8)
    movq %r12,(%rcx,%r11,8)
    movq %rbx,%r11
    jmp LtopUp
LtopTest:
    ucomisd (%r8),%xmm0
    jbe LtopSkip
    xorl %r11d,%r11d
LtopDown:
    leaq 1(,%r11,2),%rbx
    cmpq %rax,%rbx
    jae LtopStore
    movsd (%r8,%rbx,8),%xmm1
    movq (%rcx,%rbx,8),%r12
    incq %rbx
    cmpq %rax,%rbx
    jae LtopLeft
    movsd (%r8,%rbx,8),%xmm2
    ucomisd %xmm1,%xmm2
    ja LtopLeft
    jb LtopRight
    cmpq (%rcx,%rbx,8),%r12
    ja LtopLeft
LtopRight:
    movq (%rcx,%rbx,8),%r12
    movapd %xmm2,%xmm1
    jmp LtopChoose
LtopLeft:
    decq %rbx
LtopChoose:
    ucomisd %xmm1,%xmm0
    jbe LtopStore
    movsd %xmm1,(%r8,%r11,8)
    movq %r12,(%rcx,%r11,8)
    movq %rbx,%r11
    jmp LtopDown
LtopStore:
    movsd %xmm0,(%r8,%r11,8)
    movq %r10,(%rcx,%r11,8)
LtopSkip:
    incq %r10
    jmp LtopNext
LtopDone:
    popq %r12
    popq %rbx
    retq
