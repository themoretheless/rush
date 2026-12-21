// A first-class slice normalizes to (rsi source, rdi first, r8 stride,
// rax count). Resolve from-end and open endpoints only after evaluating
// both operands. Unit stride shares the ordinary contiguous slice path.
LsliceFromRange:
    REQUIRE(TOK_RBRACKET)
    callq LrangeValidate
    popq %r12
    cmpl $TY_STR,%r12d
    je 1f
    callq LcheckTopSpan
1:  BEGIN
    popq %rsi
    movq %rax,%rcx
    movq RX_STEP(%rcx),%r8
    movq RX_START(%rcx),%rdi
    cmpq $0,(%rsi)
    je 90f
    testb $RX_DEFERRED,RX_FLAGS(%rcx)
    jz 20f
    testb $RNG_FROM_END_START,RX_FLAGS(%rcx)
    jz 1f
    negq %rdi
    addq (%rsi),%rdi
1:  movq (%rsi),%rax
    testb $RNG_OPEN_END,RX_FLAGS(%rcx)
    jnz 4f
    movq RX_END(%rcx),%rax
    testb $RNG_FROM_END_END,RX_FLAGS(%rcx)
    jz 2f
    negq %rax
    addq (%rsi),%rax
2:  testb $RNG_INCL_BIT,RX_FLAGS(%rcx)
    jz 4f
    leaq 1(%rax),%rdx
    testq %rdx,%rdx
    cmovnsq %rdx,%rax
4:  xorl %edx,%edx
    testq %rdi,%rdi
    cmovsq %rdx,%rdi
    cmpq (%rsi),%rax
    cmovgq (%rsi),%rax
    cmpq %rdi,%rax
    jle 90f
    // First choose the anchored progression, then reverse if requested.
    decq %rax
    movq %rax,%rdx
    subq %rdi,%rax
    testq %r8,%r8
    jns 5f
    movq %rdx,%rdi
    negq %r8
    xorl %edx,%edx
    divq %r8
    negq %r8
    jmp 6f
5:  xorl %edx,%edx
    divq %r8
6:  testb $RNG_REV_BIT,RX_FLAGS(%rcx)
    jz 7f
    movq %rax,%rdx
    imulq %r8,%rdx
    addq %rdx,%rdi
    negq %r8
7:  incq %rax
    jmp 99f

    // A closed span keeps the original stride phase when clipped.
    // Skip whole out-of-bounds steps, then cap by the space remaining.
20: movq RX_RLEN(%rcx),%rcx
    testq %rcx,%rcx
    jz 90f
    testq %r8,%r8
    js 30f
    testq %rdi,%rdi
    jns 21f
    movq %rdi,%rax
    notq %rax
    xorl %edx,%edx
    divq %r8
    incq %rax
    subq %rax,%rcx
    jbe 90f
    imulq %r8,%rax
    addq %rax,%rdi
21: cmpq (%rsi),%rdi
    jae 90f
    movq (%rsi),%rax
    subq %rdi,%rax
    decq %rax
    xorl %edx,%edx
    divq %r8
    jmp 40f
30: negq %r8
    cmpq (%rsi),%rdi
    jl 31f
    movq %rdi,%rax
    subq (%rsi),%rax
    xorl %edx,%edx
    divq %r8
    incq %rax
    subq %rax,%rcx
    jbe 90f
    imulq %r8,%rax
    subq %rax,%rdi
31: testq %rdi,%rdi
    js 90f
    movq %rdi,%rax
    xorl %edx,%edx
    divq %r8
    negq %r8
40: incq %rax
    cmpq %rcx,%rax
    cmovaq %rcx,%rax
    jmp 99f
90: xorl %eax,%eax
    xorl %edi,%edi
99: cmpq $1,%r8
    .byte 0x0f,0x85
    END
    callq Lhole
    pushq %rax
    callq LsliceResult
    callq Ljump
    xchgq %rax,(%rsp)
    callq Lbind
    callq LstrideCopy
    popq %rax
    jmp Lbind

// Stepped values require independent storage. Reuse the buffer lease
// policy and refresh packed views before copying their widened elements.
LstrideCopy:
    BEGIN
    pushq %rsi
    pushq %rdi
    pushq %r8
    END
    cmpl $TY_STR,%r12d
    jne 1f
    callq Lallocate
    BEGIN
    popq %r8
    popq %rdi
    popq %rsi
    leaq 8(%rax),%rdx
    leaq 8(%rsi),%rcx
    END
    jmp LstrideRead
1:  pushq %r12
    andl $~TY_CONST,%r12d
    cmpl $ARRAY_BASE,%r12d
    jae 2f
    testl $RX_VIEWS,FEATURES(%r13)
    jz 2f
    BEGIN
    pushq %rax
    movq %rsi,%rdi
    END
    callq LrefreshView
    BEGIN
    popq %rax
    END
2:  testl $RX_TRACK,FEATURES(%r13)
    jz 3f
    cmpl $ARRAY_BASE,%r12d
    jae 4f
    callq LtrackedTyped
    jmp 5f
4:  movl $LEASE_ARRAY,%eax
    callq LtrackedAlloc
    jmp 5f
3:  callq LallocateBuffer
5:  BEGIN
    popq %r8
    popq %rdi
    popq %rsi
    movq BUF_DATA(%rax),%rdx
    movq BUF_DATA(%rsi),%rcx
    END
    cmpl $ARRAY_BASE,%r12d
    popq %r12
    jb LstrideRead
    BEGIN
    pushq BUF_INIT(%rsi)
    popq BUF_INIT(%rax)
    END
LstrideRead:
    BEGIN
    pushq %rax
    pushq (%rsi)
    movq (%rax),%rsi
    testq %rsi,%rsi
    jz 3f
1:  cmpq (%rsp),%rdi
    jb 2f
    movq %r11,%rsp
    movq $-1,%rdx
    retq
2:  movq (%rcx,%rdi,8),%rax
    movq %rax,(%rdx)
    addq %r8,%rdi
    addq $8,%rdx
    decq %rsi
    jnz 1b
3:  addq $8,%rsp
    popq %rax
    END
    retq
