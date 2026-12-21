// The caller evaluates both bounds once. Each shard receives the same
// capture frame and a disjoint half-open interval. A mutable chunk borrows
// one private descriptor per shard, never one descriptor per iteration.
LparEach:
    GUARD
    callq LallowConcurrent
    testl $4,FEATURES(%r13)
    jnz _rx_reject
    andl $~RX_LOCAL,FEATURES(%r13)
    orl $2,FEATURES(%r13)
    pushq %rbx
    pushq %rax
    REQUIRE(TOK_LPAREN)
    callq Lexpr
    cmpl $TK_CHUNKS,(%rsp)
    je 1f
    testl %r12d,%r12d
    jnz _rx_reject
    jmp 2f
1:  callq LvalidateBuffer
    cmpl $TY_F32_BUF,%r12d
    ja _rx_reject
    cmpl $TY_STR,%r12d
    je _rx_reject
    // The destination is borrowed before evaluating the width. Starting
    // a task or calling an opaque function here could transfer the owner.
    orl $RX_CHUNK,FEATURES(%r13)
2:  pushq %r12
    BEGIN
    pushq %rax
    END
    REQUIRE(TOK_COMMA)
    callq Lexpr
    testl %r12d,%r12d
    jnz _rx_reject
    BEGIN
    pushq %rax
    END
    REQUIRE(TOK_COMMA)
    callq LnewLambda
    movw $1,F_COUNT(%rbx)
    movq %r14,F_PARAMS(%rbx)
    REQUIRE(TOK_IDENT)
    REQUIRE(TOK_FAT_ARROW)
    popq %rax
    movw %ax,F_ACTUAL(%rbx)
    cmpl $TK_CHUNKS,(%rsp)
    jne 1f
    movw $1,F_MUT(%rbx)
1:  pushq BORROWED(%rbp)
    callq LcompileLambda
    popq BORROWED(%rbp)
    andl $~RX_CHUNK,FEATURES(%r13)
    REQUIRE(TOK_RPAREN)
    callq Ljump
    pushq %rax
    callq Lprologue
    BEGIN
    movq 24(%rbp),%rcx
    movq (%rcx),%rax
    movq %rax,-8(%rbp)
    movq 8(%rcx),%rax
    movq %rax,-16(%rbp)
    END
    cmpl $TK_CHUNKS,8(%rsp)
    jne 1f
    BEGIN
    movl $2,%eax
    END
    callq Lallocate
    BEGIN
    addq $16,%rax
    movq %rax,-24(%rbp)
    END
1:  pushq %r15
    BEGIN
    movq -8(%rbp),%rax
    cmpq -16(%rbp),%rax
    .byte 0x0f,0x8d
    END
    callq Lhole
    pushq %rax
    cmpl $TK_CHUNKS,24(%rsp)
    je 1f
    BEGIN
    pushq 16(%rbp)
    pushq %rax
    END
    jmp 2f
1:  callq LchunkArgument
2:  callq LemitCall
    BEGIN
    addq $16,%rsp
    incq -8(%rbp)
    .byte 0xe9
    END
    movq 8(%rsp),%rax
    callq Lback
    popq %rax
    callq Lbind
    addq $8,%rsp
    xorl %eax,%eax
    callq Lint
    callq Lepilogue
    popq %rax
    callq Lbind
    cmpl $TK_CHUNKS,(%rsp)
    je 1f
    BEGIN
    popq %rsi
    popq %rdi
    movq %rbp,%rcx
    END
    jmp 2f
1:  BEGIN
    // Context: capture frame, chunk width, destination descriptor.
    pushq %rbp
    movq %rsp,%rcx
    xorl %esi,%esi
    movq 8(%rcx),%rdi
    testq %rdi,%rdi
    jle 1f
    movq 16(%rcx),%rax
    movq (%rax),%rax
    testq %rax,%rax
    jz 1f
    decq %rax
    xorl %edx,%edx
    divq %rdi
    leaq 1(%rax),%rsi
1:  xorl %edi,%edi
    END
2:  BEGIN
    movl $PAR_EACH,%r8d
    .byte 0x48,0x8d,0x15
    END
    addq $4,%rax
    callq Lback
    leaq _rx_parallel(%rip),%rax
    callq LhostCall
    callq LcheckHostFault
    popq %rcx
    popq %rbx
    cmpl $TK_CHUNKS,%ecx
    jne 1f
    BEGIN
    addq $24,%rsp
    END
1:  xorl %r12d,%r12d
    retq

LchunkArgument:
    BEGIN
    movq 16(%rbp),%rcx
    pushq (%rcx)
    movq 8(%rcx),%rdx
    imulq %rdx,%rax
    movq 16(%rcx),%rcx
    movq -24(%rbp),%rdi
    movq (%rcx),%rsi
    subq %rax,%rsi
    cmpq %rdx,%rsi
    cmovaq %rdx,%rsi
    movq %rsi,(%rdi)
    movq BUF_DATA(%rcx),%rsi
    leaq (%rsi,%rax,8),%rsi
    movq %rsi,BUF_DATA(%rdi)
    movq BUF_INIT(%rcx),%rdx
    testq %rdx,%rdx
    jz 2f
    shlq $5,%rax
    testb $1,%dl
    jnz 1f
    addq %rax,%rax
1:  addq %rax,%rdx
2:  movq %rdx,BUF_INIT(%rdi)
    pushq %rdi
    END
    retq
