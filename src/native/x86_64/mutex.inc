// Shared contract for Mutex<T> annotations and inferred mutex(value).
// Only ordinary records can be cloned, with a bounded walk of their fields.
LmutexType:
    cmpl $TY_FLOAT,%eax
    jbe 1f
    cmpl $TY_I64_BUF,%eax
    jb _rx_reject
    cmpl $TY_U8_BUF,%eax
    jbe 1f
    cmpl $TY_F32_BUF,%eax
    je 1f
    cmpl $TY_STRUCT_BASE,%eax
    jb _rx_reject
    cmpl $(TY_STRUCT_BASE+STRUCT_LIMIT),%eax
    jb 1f
    cmpl $ARRAY_BASE,%eax
    jb _rx_reject
    cmpl $LOCK_TYPES,%eax
    jae _rx_reject
1:  retq

// Give the lock a private copy so borrowed slices cannot bypass it.
LnewMutex:
    testl $(RX_TRACK|RX_LOCKED|4),FEATURES(%r13)
    jnz _rx_reject
    REQUIRE(TOK_LPAREN)
    callq LexprMove
    REQUIRE(TOK_RPAREN)
    movl %r12d,%eax
    callq LmutexType
    cmpl $TY_FLOAT,%eax
    jbe LmutexCell
    cmpl $TY_STRUCT_BASE,%eax
    jb 1f
    movl $-1,%eax
    callq LwalkTemplate
LmutexCell:
    BEGIN
    pushq %rax
    movl $2,%eax
    END
    callq Lallocate
    BEGIN
    popq 8(%rax)
    END
    jmp 2f
1:  callq LvalidateBuffer
    BEGIN
    pushq %rax
    END
    testl $RX_VIEWS,FEATURES(%r13)
    jz 3f
    BEGIN
    movq %rax,%rdi
    END
    callq LrefreshView
3:  BEGIN
    movq (%rsp),%rax
    movq (%rax),%rax
    addq $5,%rax
    END
    callq Lallocate
    BEGIN
    popq %rsi
    movq $2,(%rax)
    leaq 40(%rax),%rcx
    movq %rcx,8(%rax)
    leaq 48(%rax),%rdi
    movq %rdi,24(%rax)
    movq $0,32(%rax)
    movq (%rsi),%rcx
    movq %rcx,40(%rax)
    movq BUF_DATA(%rsi),%rsi
    rep movsq
    END
2:  BEGIN
    movq $0,16(%rax)
    END
    addl $MUTEX_BASE,%r12d
    retq

LmutexMethod:
    GUARD
    testl $RX_CHUNK,FEATURES(%r13)
    jnz _rx_reject
    pushq LOCK_NAME(%r13)
    movq -8(%r14),%rax
    movq %rax,LOCK_NAME(%r13)
    NEXT
    movq 8(%r14),%rdx
    REQUIRE(TOK_IDENT)
    cmpl $0x6b636f6c,(%rdx)       // lock
    jne _rx_reject
    cmpb $0,4(%rdx)
    jne _rx_reject
    REQUIRE(TOK_LPAREN)
    callq LvalidateReference
    BEGIN
    pushq %rax
    END
    pushq %rbx
    callq LnewLambda
    movb $2,F_LAMBDA(%rbx)
    movw $1,F_COUNT(%rbx)
    movw $1,F_MUT(%rbx)
    subl $MUTEX_BASE,%r12d
    movw %r12w,F_ACTUAL(%rbx)
    movq %r14,F_PARAMS(%rbx)
    REQUIRE(TOK_IDENT)
    REQUIRE(TOK_FAT_ARROW)
    movl LOCK_KIND(%r13),%eax
    pushq %rax
    testl %eax,%eax
    jz 1f
    leal 1(%r12),%ecx
    cmpl %eax,%ecx
    jne 2f
    // Only a direct lexical capture can be the same named binding.
    // An ordinary helper owns its parameters even if spelled identically.
    cmpq $0,LAMBDA_FN(%rbp)
    je 1f
    movq LOCK_NAME(%r13),%rdx
    cmpq 16(%rsp),%rdx
    je _rx_reject
    jmp 1f
2:  callq LlockEdge
1:  leal 1(%r12),%eax
    movl %eax,LOCK_KIND(%r13)
    movl FEATURES(%r13),%eax
    andl $RX_LOCKED,%eax
    pushq %rax
    orl $RX_LOCKED,FEATURES(%r13)
    callq LcompileLambda
    popq %rax
    andl $~RX_LOCKED,FEATURES(%r13)
    orl %eax,FEATURES(%r13)
    popq %rax
    movl %eax,LOCK_KIND(%r13)
    movq 8(%rsp),%rdx
    movq %rdx,LOCK_NAME(%r13)
    REQUIRE(TOK_RPAREN)
    // Test before exchanging to avoid bouncing a contended cache line.
    // Install a local fault target so an aborted callback always unlocks.
    pushq %r15
    BEGIN
    movq (%rsp),%rdi
    cmpl $0,16(%rdi)
    jne 2f
    movl $1,%eax
    xchgl %eax,16(%rdi)
    testl %eax,%eax
    .byte 0x0f,0x84
    .long 0
2:
    END
    leaq -4(%r15),%rax
    pushq %rax
    // Distinct variables of the same type may alias. A failed nested
    // try-lock must unwind the owner without waiting on its own lock.
    movzwl F_ACTUAL(%rbx),%eax
    incl %eax
    cmpl LOCK_KIND(%r13),%eax
    jne 8f
    BEGIN
    movq %r11,%rsp
    movq $-1,%rdx
    retq
    END
    jmp 9f
8:  BEGIN
    cmpl $0,ARENA_CANCEL-ARENA_SIZE(%r9)
    je 3f
    movq %r11,%rsp
    movq $-1,%rdx
    retq
3:  movl $TK_MUTEX,%esi
    END
    leaq _rx_channel(%rip),%rax
    callq LhostCall
    BEGIN
    .byte 0xe9
    END
    movq 8(%rsp),%rax
    callq Lback
9:  popq %rax
    callq Lbind
    addq $8,%rsp
    BEGIN
    pushq %r11
    leaq 4f(%rip),%rax
    pushq %rax
    movq %rsp,%r11
    pushq %rbp
    pushq 8(%rdi)
    jmp 5f
4:  popq %r11
    popq %rdi
    movl $0,16(%rdi)
    movq %r11,%rsp
    retq
5:
    END
    callq LemitCall
    BEGIN
    popq %rcx
    addq $16,%rsp
    popq %r11
    popq %rdi
    movq %rcx,8(%rdi)
    movl $0,16(%rdi)
    END
    movl F_RETURN(%rbx),%r12d
    popq %rbx
    addq $8,%rsp
    retq

// Insert outer -> inner into the transitive closure. This runs only
// during compilation. Reject any cycle among blocking acquisitions.
LlockEdge:
    decl %eax
    cmpl %eax,%r12d
    je _rx_reject
    leaq LOCK_GRAPH(%r13),%rdi
    imull $LOCK_STRIDE,%r12d,%edx
    addq %rdi,%rdx
    btl %eax,(%rdx)
    jc _rx_reject
    xorl %ecx,%ecx
1:  cmpl %eax,%ecx
    je 2f
    btl %eax,(%rdi)
    jnc 3f
2:
    .irp part,0,16,32,48
    movdqu \part(%rdx),%xmm0
    movdqu \part(%rdi),%xmm1
    por %xmm0,%xmm1
    movdqu %xmm1,\part(%rdi)
    .endr
    btsl %r12d,(%rdi)
3:  addq $LOCK_STRIDE,%rdi
    incl %ecx
    cmpl $LOCK_TYPES,%ecx
    jb 1b
    retq
