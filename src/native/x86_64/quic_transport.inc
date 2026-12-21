// The driver lock is held on entry only. Bound a readiness wait by
// both the caller's absolute deadline and the next QUIC protocol timer.
LqWait:
    pushq %r12
    pushq %r13
    pushq %r15
    subq $32,%rsp
    movq %r14,%rax
    callq Lremaining
    movq %rax,%r12
    testq %rax,%rax
    jz 7f
    movq QU_DRIVER(%rbx),%r13
    movq QU_PTR(%r13),%rdi
    TLS_CALL(SSL_net_read_desired)
    movl $1,%r15d
    testl %eax,%eax
    jnz 1f
    movq QU_PTR(%r13),%rdi
    TLS_CALL(SSL_net_write_desired)
    testl %eax,%eax
    jz 1f
    incl %r15d
1:  movq QU_PTR(%r13),%rdi
    movq %rsp,%rsi
    leaq 16(%rsp),%rdx
    TLS_CALL(SSL_get_event_timeout)
    testl %eax,%eax
    jz 4f
    cmpl $0,16(%rsp)
    jne 4f
    movq (%rsp),%rcx
    cmpq $2147482,%rcx
    ja 4f
    imulq $1000,%rcx,%rcx
    movl 8(%rsp),%eax
    addl $999,%eax
    xorl %edx,%edx
    movl $1000,%esi
    divl %esi
    addq %rcx,%rax
    jnz 2f
    incl %eax
2:  cmpq %rax,%r12
    cmovaq %rax,%r12
4:  // A sibling stream can consume UDP readiness while delivering our
    // bytes to OpenSSL. Recheck shared drivers even without another packet.
    cmpl $1,QU_REFS(%r13)
    jbe 5f
    movl $25,%eax
    cmpq %rax,%r12
    cmovaq %rax,%r12
5:  callq LqUnlock
    movl QU_FD(%r13),%edi
    movl %r15d,%esi
    movq %r12,%rdx
    callq LwaitIO
    testq %rax,%rax
    js 8f
    xorl %eax,%eax
    jmp 8f
7:  callq LqUnlock
    movq $-ETIMEDOUT,%rax
8:  addq $32,%rsp
    popq %r15
    popq %r13
    popq %r12
    retq

// rbx owns the connection, r14 is its deadline. Use the same handshake
// for a newly connected UDP client and an accepted server connection.
LqHandshake:
    pushq %rbp
1:  callq LqPump
    movq QU_PTR(%rbx),%rdi
    TLS_CALL(SSL_do_handshake)
    cmpl $1,%eax
    je 3f
    movl %eax,%esi
    movq QU_PTR(%rbx),%rdi
    TLS_CALL(SSL_get_error)
    subl $2,%eax                 // SSL_ERROR_WANT_READ or WANT_WRITE
    cmpl $1,%eax
    ja 2f
    callq LqWait
    testq %rax,%rax
    jz 1b
    jmp 4f
2:  callq LqUnlock
    movq $-71,%rax
    jmp 4f
3:  callq LqUnlock
    xorl %eax,%eax
4:  popq %rbp
    retq

LqPort:
    pushq %rbx
    callq LqClaim
    testq %rax,%rax
    jz 1f
    movq %rax,%rbx
    movq $-22,%rax
    cmpl $QU_LISTENER,QU_KIND(%rbx)
    jne 2f
    movl QU_FD(%rbx),%edi
    movl $1,%esi
    callq Lsocket
2:  movq %rbx,%rdi
    popq %rbx
    jmp LqDrop
1:  popq %rbx
    jmp Linvalid

// OpenSSL's listener owns a UDP socket. Accepted connections and all
// streams retain the listener as driver until the last child closes.
LqListen:
    xorl %ecx,%ecx
    movl $QU_LISTENER,%eax
    jmp LqCreate
LqDial:
    testq %rdx,%rdx
    jz Linvalid
    movl $QU_CLIENT,%eax
LqCreate:
    cmpq $65535,%rdx
    ja Linvalid
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    movl %eax,%r13d
    movq %rsi,%r15
    movq %rdx,%rbx
    movq %rcx,%r14
    callq LqClaim
    testq %rax,%rax
    jz LqNotFound
    movq %rax,%r12
    movl QU_KIND(%rax),%eax
    cmpl $3,%eax
    ja LqParentError
    testl %eax,%eax
    setne %al
    addl $QU_LISTENER,%eax
    cmpl %eax,%r13d
    jne LqParentError
    movq %rbx,%rsi
    movq %r15,%rdi
    movl $NET_UDP_LISTEN,%edx
    cmpl $QU_LISTENER,%r13d
    je 1f
    movl $NET_UDP_DIAL,%edx
1:  callq LnetAddress
    testq %rax,%rax
    js LqDropParent
    movq %rax,%rbx
    movq %r12,%rdi
    movl %r13d,%esi
    callq LqReserve
    testq %rax,%rax
    jnz 2f
    movl %ebx,%edi
    callq _close
    jmp LqParentFull
2:  movl %ebx,QU_FD(%rax)
    movq %rax,%rbx
    TLS_CALL(ERR_clear_error)
    movq QU_PTR(%r12),%rdi
    cmpl $QU_LISTENER,%r13d
    jne 3f
    xorl %esi,%esi
    TLS_CALL(SSL_new_listener)
    jmp 4f
3:  TLS_CALL(SSL_new)
4:  movq %rax,QU_PTR(%rbx)
    testq %rax,%rax
    jz LqInvalid
    movq %rax,%rdi
    movl QU_FD(%rbx),%esi
    TLS_CALL(SSL_set_fd)
    cmpl $1,%eax
    jne LqInvalid
    callq LqNonblock
    cmpl $1,%eax
    jne LqInvalid
    cmpl $QU_CLIENT,%r13d
    je LqClient
    movq QU_PTR(%rbx),%rdi
    TLS_CALL(SSL_listen)
    cmpl $1,%eax
    jne LqInvalid
    jmp LqReady

LqNonblock:
    movq QU_PTR(%rbx),%rdi
    xorl %esi,%esi
    jmp *LtlsFn_SSL_set_blocking_mode(%rip)
LqNoDefaultStream:
    movq QU_PTR(%rbx),%rdi
    xorl %esi,%esi
    jmp *LtlsFn_SSL_set_default_stream_mode(%rip)
LqClient:
    callq LqNoDefaultStream
    cmpl $1,%eax
    jne LqInvalid
    movq QU_PTR(%rbx),%rdi
    leaq QU_ALPN(%r12),%rsi
    movzbl (%rsi),%edx
    incl %edx
    TLS_CALL(SSL_set_alpn_protos)
    testl %eax,%eax
    jnz LqInvalid
    // The address parser already checked the host length. Include
    // a terminator and a separate 16-byte numeric address scratch span.
    subq $1056,%rsp
    movq (%r15),%rax
    cmpq $1024,%rax
    ja 3f
    movq %r15,%rdi
    movq %rsp,%rsi
    callq LpackName
    testq %rax,%rax
    jnz 3f
    movq %rsp,%rsi
    leaq 1040(%rsp),%rdx
    callq LnumericIp
    movq QU_PTR(%rbx),%rdi
    testq %rax,%rax
    jz 1f
    movl $55,%esi                // SSL_CTRL_SET_TLSEXT_HOSTNAME
    xorl %edx,%edx
    movq %rsp,%rcx
    TLS_CALL(SSL_ctrl)
    cmpq $1,%rax
    jne 3f
    movq QU_PTR(%rbx),%rdi
    movq %rsp,%rsi
    TLS_CALL(SSL_set1_host)
    jmp 2f
1:  TLS_CALL(SSL_get0_param)
    testq %rax,%rax
    jz 3f
    movq %rax,%rdi
    movq %rsp,%rsi
    TLS_CALL(X509_VERIFY_PARAM_set1_ip_asc)
2:  cmpl $1,%eax
    jne 3f
    addq $1056,%rsp
    movq %r14,%rax
    callq Ldeadline
    movq %rax,%r14
    callq LqHandshake
    testq %rax,%rax
    jnz LqDiscard
    jmp LqReady
3:  addq $1056,%rsp
    jmp LqInvalid
LqNotFound:
    movq $-22,%rax
    jmp LqReturn
LqParentError:
    movq $-22,%rax
    jmp LqDropParent
LqParentFull:
    movq $-24,%rax
LqDropParent:
    movq %r12,%rdi
    callq LqDrop
    jmp LqReturn
