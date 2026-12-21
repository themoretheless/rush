// Context mode and verification rules are the same as for io_tls_make.
// The ALPN cell belongs to this context and outlives all its listeners.
LqContext:
    cmpq $3,%rdi
    ja Linvalid
    movq (%rcx),%rax
    decq %rax
    cmpq $29,%rax
    ja Linvalid
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    movq %rdi,%r12
    movq %rsi,%r13
    movq %rdx,%r14
    movq %rcx,%r15
    leaq LqOnce(%rip),%rdi
    xorl %esi,%esi
    leaq LqLoad(%rip),%rdx
    callq _dispatch_once_f
    movq $-2,%rax
    cmpl $0,LqAvailable(%rip)
    je LqReturn
    xorl %edi,%edi
    movl %r12d,%esi
    callq LqReserve
    movq %rax,%rbx
    testq %rax,%rax
    jz LqFull
    movq (%r15),%rax
    cmpq $30,%rax
    ja LqInvalid
    movb %al,QU_ALPN(%rbx)
    movq %r15,%rdi
    leaq QU_ALPN+1(%rbx),%rsi
    callq LpackName
    testq %rax,%rax
    jnz LqInvalid
    TLS_CALL(ERR_clear_error)
    testl %r12d,%r12d
    jnz 1f
    TLS_CALL(OSSL_QUIC_server_method)
    jmp 2f
1:  TLS_CALL(OSSL_QUIC_client_method)
2:  testq %rax,%rax
    jz LqInvalid
    movq %rax,%rdi
    TLS_CALL(SSL_CTX_new)
    movq %rax,QU_PTR(%rbx)
    testq %rax,%rax
    jz LqInvalid
    movq %rax,%rdi
    testl %r12d,%r12d
    jnz LqTrust
    leaq LtlsNoPassword(%rip),%rsi
    TLS_CALL(SSL_CTX_set_default_passwd_cb)
    movq QU_PTR(%rbx),%rdi
    movq %r13,%rsi
    xorl %edx,%edx
    callq LtlsLoadFile
    cmpl $1,%eax
    jne LqInvalid
    movq QU_PTR(%rbx),%rdi
    movq %r14,%rsi
    movl $1,%edx
    callq LtlsLoadFile
    cmpl $1,%eax
    jne LqInvalid
    movq QU_PTR(%rbx),%rdi
    TLS_CALL(SSL_CTX_check_private_key)
    cmpl $1,%eax
    jne LqInvalid
    movq QU_PTR(%rbx),%rdi
    leaq LtlsAlpnSelect(%rip),%rsi
    leaq QU_ALPN(%rbx),%rdx
    TLS_CALL(SSL_CTX_set_alpn_select_cb)
    jmp LqReady
LqTrust:
    cmpl $2,%r12d
    je LqReady
    movl $1,%esi
    xorl %edx,%edx
    TLS_CALL(SSL_CTX_set_verify)
    movq QU_PTR(%rbx),%rdi
    cmpl $3,%r12d
    je 1f
    movq %r13,%rsi
    movl $2,%edx
    callq LtlsLoadFile
    jmp 2f
1:  TLS_CALL(SSL_CTX_set_default_verify_paths)
2:  cmpl $1,%eax
    jne LqInvalid
LqReady:
    callq LqPublish
    jmp LqReturn
LqFull:
    movq $-24,%rax
    jmp LqReturn
LqInvalid:
    movq $-22,%rax
LqDiscard:
    movq %rbx,%rdi
    callq LqDrop
LqReturn:
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    retq
