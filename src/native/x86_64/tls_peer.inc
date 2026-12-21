// SSL sessions keep their context alive after the guest drops its handle.
// Callback data is therefore interned as immutable [length, protocol]
// cells that outlive every possible session. Bound the pool as on ARM64.
.zerofill __DATA,__bss,LtlsAlpnLock,4,2
.zerofill __DATA,__bss,LtlsAlpnPool,8192,5
.text
LtlsAlpn:
    movq (%rsi),%rax
    cmpq $30,%rax
    ja Linvalid
    pushq %rbx
    pushq %r12
    pushq %r13
    subq $32,%rsp
    movq %rdi,%r12
    movb %al,(%rsp)
    movq %rsi,%rdi
    leaq 1(%rsp),%rsi
    callq LpackName
    testq %rax,%rax
    jnz LtlsAlpnBad
    movq %r12,%rdi
    callq LtlsClaim
    testq %rax,%rax
    jz LtlsAlpnBad
    movq %rax,%rbx
    cmpq $TLS_SESSION,TLS_KIND(%rbx)
    je LtlsAlpnClient
    cmpq $0,TLS_AUX(%rbx)
    jne LtlsAlpnInvalid
    leaq LtlsAlpnLock(%rip),%rdi
    callq _os_unfair_lock_lock
    leaq LtlsAlpnPool(%rip),%r13
    leaq 8192(%r13),%r8
1:  movq %r13,%rdi
    movq %rsp,%rsi
    movzbl (%rsp),%ecx
    incl %ecx
    cmpb $0,(%r13)
    je 2f
    repe cmpsb
    je 3f
    addq $32,%r13
    cmpq %r8,%r13
    jb 1b
    xorl %r13d,%r13d
    jmp 3f
2:  rep movsb
3:  leaq LtlsAlpnLock(%rip),%rdi
    callq _os_unfair_lock_unlock
    testq %r13,%r13
    jz LtlsAlpnInvalid
    movq TLS_PTR(%rbx),%rdi
    leaq LtlsAlpnSelect(%rip),%rsi
    movq %r13,%rdx
    TLS_CALL(SSL_CTX_set_alpn_select_cb)
    jmp LtlsAlpnOk
LtlsAlpnClient:
    movq TLS_PTR(%rbx),%rdi
    movq %rsp,%rsi
    movzbl (%rsp),%edx
    incl %edx
    TLS_CALL(SSL_set_alpn_protos)
    testl %eax,%eax
    jnz LtlsAlpnInvalid
LtlsAlpnOk:
    xorl %eax,%eax
    jmp 1f
LtlsAlpnInvalid:
    movq $-22,%rax
1:  movq %r12,(%rbx)
    jmp 2f
LtlsAlpnBad:
    movq $-22,%rax
2:  addq $32,%rsp
    popq %r13
    popq %r12
    popq %rbx
    retq
LtlsAlpnSelect:
    movq %rsi,%rdi
    movq %rdx,%rsi
    movq %r9,%rdx
    movl %r8d,%r9d
    movq %rcx,%r8
    movzbl (%rdx),%ecx
    incl %ecx
    pushq %rbp
    TLS_CALL(SSL_select_next_proto)
    popq %rbp
    cmpl $1,%eax                     // OPENSSL_NPN_NEGOTIATED
    setne %al
    movzbl %al,%eax
    addl %eax,%eax                   // OK or ALERT_FATAL
    retq

// The JIT supplies a 1024-byte return area in rcx. Copy under the claim
// so OpenSSL-owned bytes never escape or race SSL_free.
LtlsInfo:
    cmpq $1,%rsi
    ja Lempty
    jmp LtlsText
LtlsProto:
    movl $2,%esi
LtlsText:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %rdi
    subq $16,%rsp
    movq %rcx,%r12
    movq %rsi,%r13
    callq LtlsClaim
    testq %rax,%rax
    jz LtlsTextDone
    movq %rax,%rbx
    cmpq $TLS_SESSION,TLS_KIND(%rbx)
    jne LtlsTextEmpty
    movq TLS_PTR(%rbx),%rdi
    testl %r13d,%r13d
    jz 1f
    cmpl $2,%r13d
    je LtlsSelected
    TLS_CALL(SSL_get_current_cipher)
    testq %rax,%rax
    jz LtlsTextEmpty
    movq %rax,%rdi
    TLS_CALL(SSL_CIPHER_get_name)
    jmp 2f
1:  TLS_CALL(SSL_get_version)
2:  testq %rax,%rax
    jz LtlsTextEmpty
    movq %rax,%r14
    movq %rax,%rdi
    callq _strlen
    movq %r14,%rsi
    jmp LtlsCopyText
LtlsSelected:
    movq %rsp,%rsi
    leaq 8(%rsp),%rdx
    TLS_CALL(SSL_get0_alpn_selected)
    movq (%rsp),%rsi
    movl 8(%rsp),%eax
    testq %rsi,%rsi
    jz LtlsTextEmpty
LtlsCopyText:
    cmpq $1024,%rax
    ja LtlsTextEmpty
    movq %r12,%rdi
    movq %rax,%rcx
    rep movsb
    jmp 1f
LtlsTextEmpty:
    xorl %eax,%eax
1:  movq 16(%rsp),%rcx
    movq %rcx,(%rbx)
LtlsTextDone:
    movq %r12,%rdx
    movl $1,%ecx
    addq $24,%rsp
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    retq

// i2d_X509 first reports its exact encoded byte count. SSL_get1 returns
// an owned reference, so release the slot before encoding the certificate.
LtlsPeerCert:
    testq %rdx,%rdx
    jz Linvalid
    cmpq (%rsi),%rdx
    ja Linvalid
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    movq %rdi,%r12
    movq BUF_DATA(%rsi),%r13
    movq %rdx,%r14
    callq LtlsClaim
    testq %rax,%rax
    jz LtlsPeerBad
    movq %rax,%rbx
    cmpq $TLS_SESSION,TLS_KIND(%rbx)
    je 1f
    movq %r12,(%rbx)
    jmp LtlsPeerBad
1:  movq TLS_PTR(%rbx),%rdi
    TLS_CALL(SSL_get1_peer_certificate)
    movq %r12,(%rbx)
    testq %rax,%rax
    jz LtlsPeerDone
    movq %rax,%rbx
    movq %rax,%rdi
    xorl %esi,%esi
    TLS_CALL(i2d_X509)
    movq $-22,%r15
    testl %eax,%eax
    jle LtlsPeerRelease
    movl %eax,%r12d
    movq $-106,%r15
    cmpq %r14,%r12
    ja LtlsPeerRelease
    subq $16,%rsp
    movq %r13,(%rsp)
    movq %rsp,%rsi
    movq %rbx,%rdi
    TLS_CALL(i2d_X509)
    addq $16,%rsp
    movq $-22,%r15
    cmpl %r12d,%eax
    jne LtlsPeerRelease
    movq %r13,%rdi
    movq %r13,%rsi
    movq %r12,%rcx
    callq Lwiden
    movq %r12,%r15
LtlsPeerRelease:
    movq %rbx,%rdi
    TLS_CALL(X509_free)
    movq %r15,%rax
    jmp LtlsPeerDone
LtlsPeerBad:
    movq $-22,%rax
LtlsPeerDone:
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    retq
