// Mutate an unpublished (not yet used for SSL_new) context only. Keep the
// claim until OpenSSL has finished reading all supplied identity material.
LtlsSetIdentity:
    movq %rcx,%r9
    jmp LtlsConfigure
LtlsSetClientCA:
    xorl %r9d,%r9d
LtlsConfigure:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %rdi
    movq %r9,%r12
    movq %rcx,%r13
    callq LtlsClaim
    testq %rax,%rax
    jz LtlsConfigureBad
    movq %rax,%rbx
    movq $-22,%rax
    cmpq $TLS_SESSION,TLS_KIND(%rbx)
    jae LtlsConfigured
    cmpq $0,TLS_AUX(%rbx)
    jne LtlsConfigured
    movq TLS_PTR(%rbx),%rdi
    movq %r12,%rcx
    callq LtlsPem
    testq %rax,%rax
    jz 2f
    // OpenSSL can have installed a prefix of a certificate chain.
    // Never start a session from a partially configured trust store.
    movq $TLS_FAILED,TLS_AUX(%rbx)
    jmp LtlsConfigured
2:  testq %r12,%r12
    jnz LtlsConfigured
    movq TLS_PTR(%rbx),%rdi
    xorl %edx,%edx
    xorl %esi,%esi
    testq %r13,%r13
    setne %sil
    leal 1(,%rsi,2),%esi             // VERIFY_PEER [| FAIL_IF_NO_PEER_CERT]
    TLS_CALL(SSL_CTX_set_verify)
    xorl %eax,%eax
LtlsConfigured:
    movq (%rsp),%rdi
    movq %rdi,(%rbx)
    jmp 1f
LtlsConfigureBad:
    movq $-22,%rax
1:  addq $8,%rsp
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    retq

// rdi=ctx, rsi=certificates, rdx=size, rcx=key or null, r8=key size.
// One bounded conversion area. Each BIO borrows a packed span only while
// the area is live. Wipe that copy before returning it to the allocator.
LtlsPem:
    leaq -1(%rdx),%rax
    cmpq $1048575,%rax
    ja Linvalid
    cmpq (%rsi),%rdx
    ja Linvalid
    testq %rcx,%rcx
    jz 1f
    leaq -1(%r8),%rax
    cmpq $1048575,%rax
    ja Linvalid
    cmpq (%rcx),%r8
    ja Linvalid
    jmp 2f
1:  xorl %r8d,%r8d
2:  pushq %rbp
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    pushq %rsi
    movq %rdi,%rbx
    movq %rdx,%r12
    movq %r8,%r13
    movq %rcx,%r14
    cmpq %r13,%r12
    movq %r12,%rdi
    cmovbq %r13,%rdi
    IO_TEMP
    movq $-22,%rax
    testq %r15,%r15
    jz LtlsPemDone
    movq (%rbp),%rsi
    movq BUF_DATA(%rsi),%rsi
    movq %r15,%rdi
    movq %r12,%rcx
    callq Lnarrow
    movq %r15,%rdi
    movq %r12,%rsi
    TLS_CALL(BIO_new_mem_buf)
    testq %rax,%rax
    jz LtlsPemBad
    movq %rax,(%rbp)
    movq %rbx,%rdi
    movq %rax,%rsi
    movq %r13,%rdx
    callq LtlsCertificates
    movq %rax,%r12
    movq (%rbp),%rdi
    TLS_CALL(BIO_free)
    testq %r12,%r12
    jnz LtlsPemBad
    testq %r13,%r13
    jz LtlsPemOk
    movq BUF_DATA(%r14),%rsi
    movq %r15,%rdi
    movq %r13,%rcx
    callq Lnarrow
    movq %r15,%rdi
    movq %r13,%rsi
    TLS_CALL(BIO_new_mem_buf)
    testq %rax,%rax
    jz LtlsPemBad
    movq %rax,%r14
    movq %rax,%rdi
    xorl %esi,%esi
    leaq LtlsNoPassword(%rip),%rdx
    xorl %ecx,%ecx
    TLS_CALL(PEM_read_bio_PrivateKey)
    movq %rax,%r12
    movq %r14,%rdi
    TLS_CALL(BIO_free)
    testq %r12,%r12
    jz LtlsPemBad
    movq %rbx,%rdi
    movq %r12,%rsi
    TLS_CALL(SSL_CTX_use_PrivateKey)
    movl %eax,%r14d
    movq %r12,%rdi
    TLS_CALL(EVP_PKEY_free)
    cmpl $1,%r14d
    jne LtlsPemBad
    movq %rbx,%rdi
    TLS_CALL(SSL_CTX_check_private_key)
    cmpl $1,%eax
    jne LtlsPemBad
LtlsPemOk:
    xorl %edx,%edx
    jmp 1f
LtlsPemBad:
    movq $-22,%rdx
1:  movq %r15,%rdi
    movq %r13,%rcx
    xorl %eax,%eax
    rep stosb
    movq %rdx,%rax
LtlsPemDone:
    IO_TEMP_DONE
    addq $8,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    popq %rbp
    retq

// Parse a trust bundle (rdx=0) or an identity chain. For the latter,
// SSL_CTRL_EXTRA_CHAIN_CERT assumes ownership on success. The leaf and
// trust store entries have their own OpenSSL references.
LtlsCertificates:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    movq %rdi,%rbx
    movq %rsi,%r12
    xorl %r13d,%r13d
    xorl %r14d,%r14d
    testq %rdx,%rdx
    jnz LtlsCertNext
    TLS_CALL(SSL_CTX_get_cert_store)
    testq %rax,%rax
    jz LtlsCertBad
    movq %rax,%r13
LtlsCertNext:
    TLS_CALL(ERR_clear_error)
    movq %r12,%rdi
    xorl %esi,%esi
    leaq LtlsNoPassword(%rip),%rdx
    xorl %ecx,%ecx
    TLS_CALL(PEM_read_bio_X509)
    testq %rax,%rax
    jz LtlsCertEnd
    movq %rax,%r15
    movq %rax,%rsi
    movq %r13,%rdi
    testq %r13,%r13
    jz 1f
    TLS_CALL(X509_STORE_add_cert)
    jmp 2f
1:  movq %rbx,%rdi
    testl %r14d,%r14d
    jnz LtlsCertChain
    TLS_CALL(SSL_CTX_use_certificate)
2:  movl %eax,%r14d
    movq %r15,%rdi
    TLS_CALL(X509_free)
    cmpl $1,%r14d
    je LtlsCertNext
    jmp LtlsCertBad
LtlsCertChain:
    movl $14,%esi
    xorl %edx,%edx
    movq %r15,%rcx
    TLS_CALL(SSL_CTX_ctrl)
    testq %rax,%rax
    jnz LtlsCertNext
    movq %r15,%rdi
    TLS_CALL(X509_free)
    jmp LtlsCertBad
LtlsCertEnd:
    // PEM_read_bio_X509 reports ordinary EOF as PEM_R_NO_START_LINE.
    // Decode errors after a valid certificate are still fatal.
    TLS_CALL(ERR_peek_last_error)
    cmpl $((9<<23)|108),%eax        // OpenSSL 3 ERR_PACK(ERR_LIB_PEM,0,108)
    jne LtlsCertBad
    TLS_CALL(ERR_clear_error)
    xorl %eax,%eax
    testl %r14d,%r14d
    jnz 1f
LtlsCertBad:
    movq $-22,%rax
1:  popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    retq
