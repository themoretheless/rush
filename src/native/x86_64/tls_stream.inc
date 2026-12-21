// The caller owns the nonblocking socket. io_tls_step makes one SSL
// call and returns -35/-36 for WANT_READ/WANT_WRITE. io_tls_net waits on
// those transitions with one monotonic deadline across a whole write.
#define TS_ID 0
#define TS_TIMEOUT 8
#define TS_LEFT 16
#define TS_SENT 24
#define TS_COUNT 32
#define TS_POLL 40
#define TS_NET 48
#define TS_FRAME 56
LtlsStep:
    xorl %r9d,%r9d
    xorl %eax,%eax
    jmp LtlsTransfer
LtlsNet:
    movl $1,%eax
LtlsTransfer:
    cmpq $4,%rsi
    ja Linvalid
    cmpq $0x7fffffff,%r8
    ja Linvalid
    SPAN(%rdx,%rcx,%r8,%r11,Linvalid)
    pushq %rbp
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $TS_FRAME,%rsp
    movq %rdi,TS_ID(%rsp)
    movq %r9,TS_TIMEOUT(%rsp)
    movq %r8,TS_LEFT(%rsp)
    movq $0,TS_SENT(%rsp)
    movl %eax,TS_NET(%rsp)
    movq %rsi,%r13
    movq BUF_DATA(%rdx),%r14
    leaq (%r14,%rcx,8),%r14
    callq LtlsClaim
    testq %rax,%rax
    jz LtlsTransferBad
    movq %rax,%r12
    cmpq $TLS_SESSION,TLS_KIND(%r12)
    jne LtlsTransferInvalid
    movq $-71,%rax
    cmpq $TLS_FAILED,TLS_AUX(%r12)
    je LtlsTransferRelease
    movq TLS_PTR(%r12),%rbx
    movl TLS_AUX(%r12),%eax
    movl %eax,TS_POLL(%rsp)
    xorl %edi,%edi
    leal -1(%r13),%eax
    cmpl $1,%eax
    ja LtlsScratch
    testq %r8,%r8
    jnz 1f
    cmpl $2,%r13d
    jne LtlsTransferInvalid
    cmpl $0,TS_NET(%rsp)
    je LtlsTransferInvalid
    xorl %eax,%eax
    jmp LtlsTransferRelease
1:  movl $TEMP_LIMIT,%edi
    cmpq %rdi,%r8
    cmovbq %r8,%rdi
LtlsScratch:
    IO_TEMP
    movq $-12,%rax
    testq %r15,%r15
    jz LtlsTransferDone
    cmpq $0,TS_TIMEOUT(%rbp)
    jle LtlsAttempt
    callq LtlsMillis
    addq %rax,TS_TIMEOUT(%rbp)
    jno LtlsAttempt
    movabsq $0x7fffffffffffffff,%rax
    movq %rax,TS_TIMEOUT(%rbp)
LtlsAttempt:
    TLS_CALL(ERR_clear_error)
    movq %rbx,%rdi
    testl %r13d,%r13d
    jz LtlsHandshake
    cmpl $3,%r13d
    je LtlsPending
    ja LtlsShutdown
    movl $TEMP_LIMIT,%ecx
    cmpq %rcx,TS_LEFT(%rbp)
    cmovbq TS_LEFT(%rbp),%rcx
    movq %rcx,TS_COUNT(%rbp)
    cmpl $1,%r13d
    je LtlsRead
    movq %r15,%rdi
    movq %r14,%rsi
    callq Lnarrow
    movq %rbx,%rdi
    movq %r15,%rsi
    movq TS_COUNT(%rbp),%rdx
    TLS_CALL(SSL_write)
    testl %eax,%eax
    jle LtlsTransferError
    cltq
    cmpq TS_COUNT(%rbp),%rax
    ja LtlsProtocolError
    cmpl $0,TS_NET(%rbp)
    je LtlsTransferDone
    leaq (%r14,%rax,8),%r14
    addq %rax,TS_SENT(%rbp)
    subq %rax,TS_LEFT(%rbp)
    jne LtlsAttempt
    movq TS_SENT(%rbp),%rax
    jmp LtlsTransferDone
LtlsRead:
    movq %r15,%rsi
    movq %rcx,%rdx
    TLS_CALL(SSL_read)
    testl %eax,%eax
    jle LtlsTransferError
    cltq
    cmpq TS_COUNT(%rbp),%rax
    ja LtlsProtocolError
    movq %rax,%rcx
    movq %r14,%rdi
    movq %r15,%rsi
    callq Lwiden
    jmp LtlsTransferDone
LtlsPending:
    TLS_CALL(SSL_pending)
    cltq
    jmp LtlsTransferDone
LtlsShutdown:
    TLS_CALL(SSL_shutdown)
    cltq
    testl %eax,%eax
    jns LtlsTransferDone
    jmp LtlsTransferError
LtlsHandshake:
    TLS_CALL(SSL_do_handshake)
    cltq
    testl %eax,%eax
    jg LtlsTransferDone
LtlsTransferError:
    movl %eax,%esi
    movq %rbx,%rdi
    TLS_CALL(SSL_get_error)
    cmpl $6,%eax
    je LtlsClosed
    cmpl $2,%eax
    je 1f
    cmpl $3,%eax
    jne LtlsProtocolError
    movw $POLLOUT,TS_POLL+4(%rbp)
    movq $-36,%rax
    jmp 2f
1:  movw $POLLIN,TS_POLL+4(%rbp)
    movq $-35,%rax
2:  cmpl $0,TS_NET(%rbp)
    je LtlsTransferDone
LtlsPoll:
    movl $-1,%edx
    cmpq $0,TS_TIMEOUT(%rbp)
    jl 1f
    je LtlsTimedOut
    callq LtlsMillis
    movq TS_TIMEOUT(%rbp),%rcx
    subq %rax,%rcx
    jle LtlsTimedOut
    movl $0x7fffffff,%edx
    cmpq %rdx,%rcx
    cmovbq %rcx,%rdx
1:  leaq TS_POLL(%rbp),%rdi
    movl $1,%esi
    callq _poll
    testl %eax,%eax
    jg LtlsAttempt
    jz LtlsPoll
    callq Lresult32
    cmpq $-4,%rax                    // EINTR
    je LtlsPoll
    jmp LtlsTransferDone
LtlsClosed:
    xorl %eax,%eax
    cmpl $2,%r13d
    jne LtlsTransferDone
    cmpl $0,TS_NET(%rbp)
    je LtlsTransferDone
    movq $-32,%rax
    jmp LtlsTransferDone
LtlsTimedOut:
    movq $-ETIMEDOUT,%rax
    jmp LtlsTransferDone
LtlsProtocolError:
    // Fatal SSL errors terminate the session. Subsequent transfer and
    // shutdown calls must not enter OpenSSL again.
    movq $TLS_FAILED,TLS_AUX(%r12)
    movq $-71,%rax
LtlsTransferDone:
    IO_TEMP_DONE
    jmp LtlsTransferRelease
LtlsTransferInvalid:
    movq $-22,%rax
LtlsTransferRelease:
    movq TS_ID(%rsp),%rdx
    movq %rdx,(%r12)
    jmp 1f
LtlsTransferBad:
    movq $-22,%rax
1:  addq $TS_FRAME,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    popq %rbp
    retq
LtlsMillis:
    pushq %rbp
    callq Lclock
    popq %rbp
    movl $1000000,%ecx
    xorl %edx,%edx
    divq %rcx
    retq
#undef TS_ID
#undef TS_TIMEOUT
#undef TS_LEFT
#undef TS_SENT
#undef TS_COUNT
#undef TS_POLL
#undef TS_NET
#undef TS_FRAME
