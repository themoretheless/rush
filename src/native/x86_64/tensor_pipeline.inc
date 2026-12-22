// tensor_iter uses the buffer pipeline's borrow and serial stage planner.
// Slot 3 holds the one evaluated Tensor. No packed copy or index vector is
// built. The generated helper computes the logical bound and element offset
// from the same checked layout, including changes made through a buffer alias.
LtensorPipeline:
    callq LstagePrivate
    callq Lexpr
    REQUIRE(TOK_RPAREN)
    testl $STD_MATH,STD_MASK(%r13)
    jz _rx_reject
    callq LstructLayout
    movq ST_END(%rdi),%rdx
    cmpq STD_WORK(%r13),%rdx
    jb _rx_reject
    cmpl $0,ST_KIND(%rdi)
    jne _rx_reject
    testl $1,ST_READONLY(%rdi)
    jz _rx_reject
    movq (%rdi),%rax
    movabsq $0x726f736e6554,%rdx       // Tensor
    cmpq %rdx,(%rax)
    jne _rx_reject
    cmpl $5,ST_COUNT(%rdi)
    jne _rx_reject
    cmpl $TY_F64_BUF,ST_FIELDS+8(%rdi)
    jne _rx_reject
    cmpl $TY_I64_BUF,ST_FIELDS+24(%rdi)
    jne _rx_reject
    cmpl $TY_I64_BUF,ST_FIELDS+40(%rdi)
    jne _rx_reject
    cmpl $TY_INT,ST_FIELDS+56(%rdi)
    jne _rx_reject
    cmpl $TY_INT,ST_FIELDS+72(%rdi)
    jne _rx_reject
    callq LvalidateReference
    movl $5,%eax
    callq LvalidateShape
    leal 3(%rbx),%eax
    callq Lstore

    // The readonly record fixes all three descriptor addresses. Validate
    // each backing span before use. The helper checks liveness on reentry.
    BEGIN
    movq %rax,%rsi
    movq 8(%rsi),%rax
    END
    movl $TY_F64_BUF,%r12d
    callq LvalidateSpan
    BEGIN
    movq 16(%rsi),%rax
    END
    movl $TY_I64_BUF,%r12d
    callq LvalidateSpan
    BEGIN
    movq 24(%rsi),%rax
    END
    callq LvalidateSpan

    callq Ljump
    pushq %rax
    movq %r15,%r12
    callq LtensorLayout
    popq %rax
    callq Lbind
    BEGIN
    movq %rsi,%rax
    xorl %ecx,%ecx
    .byte 0xe8
    END
    movq %r12,%rax
    callq Lback
    BEGIN
    movq %rcx,%rax
    END
    jmp LpipelineBound

// rdx is the code address retained by the pipeline planner. Relative
// calls move unchanged with the JIT image and the standalone AOT text.
LtensorRead:
    BEGIN
    .byte 0xe8
    END
    movq %rdx,%rax
    callq Lback
    BEGIN
    pushq 8(%rsi)
    END
    movl $TY_F64_BUF,%edx
    callq LcheckedAddress
    callq LreadElement
    movl $TY_FLOAT,%r12d
    jmp LpipelineStages

// An axis may itself be a u8_as_i64 view. Use the ordinary scalar decoder
// so byte aliases are visible without refreshing a separate metadata array.
.macro TENSOR_WORD field, dst, views
    movq \field(%rsi),%rdi
.if \views
    movq BUF_INIT(%rdi),%rdx
    testq %rdx,%rdx
    jz 86f
    pushq %rax
    pushq %rcx
    shlq $(6),%rcx
    leaq (%rdx,%rcx),%rdi
    VIEW_READ
    movq %rax,\dst
    popq %rcx
    popq %rax
    jmp 87f
86:
.endif
    movq BUF_DATA(%rdi),%rdi
    movq (%rdi,%rcx,8),\dst
87:
.endm

// rsi = tensor, eax = logical index. Return rcx = count, rax = physical
// index. A bad layout means no elements on entry, or a zero read in flight.
// With dimensions and absolute strides <= 2^25, eight signed spans and
// the product of two checked dimensions fit comfortably in a signed word.
.macro TENSOR_LAYOUT views
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    movq 16(%rsi),%rdx
    movq (%rdx),%rcx
    leaq -1(%rcx),%rdx
    cmpq $(7),%rdx
    ja 8f
    movq 24(%rsi),%rdx
    cmpq (%rdx),%rcx
    jne 8f
    movq 8(%rsi),%rdx
    movq 32(%rsi),%r12         // physical index
    movq %r12,%r13             // minimum reachable position
    movq %r12,%r14             // maximum reachable position
    cmpq (%rdx),%r12
    jae 8f
    movl $(1),%r15d            // product of extents
1:  decq %rcx
    TENSOR_WORD 16, %r8, \views
    leaq -1(%r8),%rdx
    cmpq $(33554432),%rdx
    jae 8f
    imulq %r8,%r15
    cmpq $(33554432),%r15
    ja 8f
    TENSOR_WORD 24, %rbx, \views
    testq %rbx,%rbx
    jz 8f
    leaq 33554432(%rbx),%rdx
    cmpq $(67108864),%rdx
    ja 8f
    leaq -1(%r8),%rdx
    imulq %rbx,%rdx
    testq %rdx,%rdx
    js 2f
    addq %rdx,%r14
    jmp 3f
2:  addq %rdx,%r13
3:  testq %rcx,%rcx
    jz 4f
    xorl %edx,%edx
    divl %r8d
    imulq %rbx,%rdx
    addq %rdx,%r12
    jmp 1b
4:  cmpq %r8,%rax
    jae 8f
    cmpq 40(%rsi),%r15
    jne 8f
    testq %r13,%r13
    js 8f
    movq 8(%rsi),%rdx
    cmpq (%rdx),%r14
    jae 8f
    imulq %rbx,%rax
    addq %r12,%rax
    movq %r15,%rcx
    jmp 9f
8:  xorl %ecx,%ecx
    movq $(-1),%rax
9:  popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    retq
.endm

LtensorLayout:
    BEGIN
    movq %rax,%rsi
    movq %rcx,%rax
    END
    testl $RX_TRACK,FEATURES(%r13)
    jz 1f
    BEGIN
    movq 8(%rsi),%rdx
    LIVE_SPAN(%rdx)
    movq 16(%rsi),%rdx
    LIVE_SPAN(%rdx)
    movq 24(%rsi),%rdx
    LIVE_SPAN(%rdx)
    END
1:  testl $RX_VIEWS,FEATURES(%r13)
    jnz LtensorLayoutViews
    BEGIN
    TENSOR_LAYOUT 0
    END
    retq
LtensorLayoutViews:
    BEGIN
    TENSOR_LAYOUT 1
    END
    retq
