// Context constructors share protocol and verification policy. Mode 0
// serves a certificate, 1 pins a CA bundle, 2 explicitly opts out of
// verification for development, 3 uses the OpenSSL trust store.
LtlsMake:
    movq %rdx,%rcx
    xorl %edx,%edx
    xorl %r8d,%r8d
    xorl %r9d,%r9d
    jmp LtlsContext
LtlsMakeMem:
    movl $1,%r9d
LtlsContext:
    cmpq $3,%rdi
    ja Linvalid
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    pushq %r10
    pushq %r9
    pushq %rdx
    pushq %r8
    movq %rdi,%r12
    movq %rsi,%r13
    movq %rcx,%r14
    leaq LtlsOnce(%rip),%rdi
    xorl %esi,%esi
    leaq LtlsLoad(%rip),%rdx
    callq _dispatch_once_f
    movq $-2,%rax
    cmpq $0,LtlsImage(%rip)
    je LtlsContextDone
    TLS_CALL(ERR_clear_error)
    testq %r12,%r12
    jnz 1f
    TLS_CALL(TLS_server_method)
    jmp 2f
1:  TLS_CALL(TLS_client_method)
2:  movq %rax,%rdi
    TLS_CALL(SSL_CTX_new)
    movq %rax,%rbx
    testq %rax,%rax
    jz LtlsContextError
    movq %rbx,%rdi
    movl $123,%esi                   // SSL_CTRL_SET_MIN_PROTO_VERSION
    movl $0x303,%edx                 // TLS 1.2 or newer
    xorl %ecx,%ecx
    TLS_CALL(SSL_CTX_ctrl)
    testq %rax,%rax
    jz LtlsContextError
    movq %rbx,%rdi
    movl $33,%esi                    // SSL_CTRL_MODE
    movl $19,%edx                    // partial, movable, release buffers
    xorl %ecx,%ecx
    TLS_CALL(SSL_CTX_ctrl)
    movq %rbx,%rdi
    testq %r12,%r12
    jnz LtlsClient
    leaq LtlsNoPassword(%rip),%rsi
    TLS_CALL(SSL_CTX_set_default_passwd_cb)
    cmpq $0,16(%rsp)
    jne LtlsContextPem
    movq %rbx,%rdi
    movq %r13,%rsi
    xorl %edx,%edx
    callq LtlsLoadFile
    cmpl $1,%eax
    jne LtlsContextError
    movq %rbx,%rdi
    movq %r14,%rsi
    movl $1,%edx
    callq LtlsLoadFile
    cmpl $1,%eax
    jne LtlsContextError
    movq %rbx,%rdi
    TLS_CALL(SSL_CTX_check_private_key)
    jmp LtlsVerifyResult
LtlsClient:
    cmpq $2,%r12
    je LtlsPublish
    movl $1,%esi                     // SSL_VERIFY_PEER
    xorl %edx,%edx
    TLS_CALL(SSL_CTX_set_verify)
    movq %rbx,%rdi
    cmpq $3,%r12
    je 1f
    xorl %r14d,%r14d                 // NULL key selects trust store
    cmpq $0,16(%rsp)
    jne LtlsContextPem
    movq %r13,%rsi
    movl $2,%edx
    callq LtlsLoadFile
    jmp LtlsVerifyResult
1:  TLS_CALL(SSL_CTX_set_default_verify_paths)
LtlsVerifyResult:
    cmpl $1,%eax
    jne LtlsContextError
    jmp LtlsPublish
LtlsContextPem:
    movq %rbx,%rdi
    movq %r13,%rsi
    movq 8(%rsp),%rdx
    movq %r14,%rcx
    movq (%rsp),%r8
    movq 24(%rsp),%r10
    callq LtlsPem
    testq %rax,%rax
    jnz LtlsContextError
LtlsPublish:
    movq %rbx,%rdi
    movq %r12,%rsi
    xorl %edx,%edx
    callq LtlsRegister
    testq %rax,%rax
    jns LtlsContextDone
LtlsContextError:
    testq %rbx,%rbx
    jz 1f
    movq %rbx,%rdi
    TLS_CALL(SSL_CTX_free)
1:  movq $-22,%rax
LtlsContextDone:
    addq $32,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    retq

// Pack one validated string at a time. The callback also rejects any
// attempt to prompt for a passphrase on stdin.
LtlsLoadFile:
    movq (%rsi),%rax
    cmpq $4096,%rax
    ja LtlsNoPassword
    pushq %rdi
    pushq %rdx
    subq $4104,%rsp
    movq %rsi,%rdi
    movq %rsp,%rsi
    callq LpackName
    testq %rax,%rax
    jnz 3f
    movq 4112(%rsp),%rdi
    movq %rsp,%rsi
    movq 4104(%rsp),%rdx
    testq %rdx,%rdx
    jnz 1f
    TLS_CALL(SSL_CTX_use_certificate_chain_file)
    jmp 3f
1:  cmpl $1,%edx                     // SSL_FILETYPE_PEM
    jne 2f
    TLS_CALL(SSL_CTX_use_PrivateKey_file)
    jmp 3f
2:  xorl %edx,%edx
    TLS_CALL(SSL_CTX_load_verify_locations)
3:  addq $4120,%rsp
    retq
LtlsNoPassword:
    xorl %eax,%eax
    retq

// SSL_new takes its own reference. Freeze context settings once that
// reference exists. Closing the guest context need not stop its sessions.
LtlsStart:
    cmpq $0x7fffffff,%rsi
    ja Linvalid
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $4128,%rsp
    movq %rdi,%r15
    movq %rsi,%r12
    movq %rdx,%r13
    callq LtlsClaim
    testq %rax,%rax
    jz LtlsStartBad
    movq TLS_KIND(%rax),%r14
    cmpq $TLS_SESSION,%r14
    jae 4f
    cmpq $TLS_FAILED,TLS_AUX(%rax)
    jne 1f
4:  movq %r15,(%rax)
    jmp LtlsStartBad
1:  movq %rax,%rbx
    movq TLS_PTR(%rbx),%rdi
    TLS_CALL(SSL_new)
    testq %rax,%rax
    jz 2f
    movq $1,TLS_AUX(%rbx)
2:  movq %r15,(%rbx)
    movq %rax,%rbx
    testq %rax,%rax
    jz LtlsStartBad
    movq %rax,%rdi
    movl %r12d,%esi
    TLS_CALL(SSL_set_fd)
    cmpl $1,%eax
    jne LtlsStartError
    movq %rbx,%rdi
    testq %r14,%r14
    jnz 3f
    TLS_CALL(SSL_set_accept_state)
    jmp LtlsStartReady
3:  TLS_CALL(SSL_set_connect_state)
    movq (%r13),%rax
    cmpq $4096,%rax
    ja LtlsStartError
    movq %r13,%rdi
    movq %rsp,%rsi
    callq LpackName
    testq %rax,%rax
    jnz LtlsStartError
    movq %rsp,%rsi
    leaq 4112(%rsp),%rdx
    callq LnumericIp
    testq %rax,%rax
    movq %rbx,%rdi
    jz LtlsStartIp
    movl $55,%esi                    // SSL_CTRL_SET_TLSEXT_HOSTNAME
    xorl %edx,%edx
    movq %rsp,%rcx
    TLS_CALL(SSL_ctrl)
    cmpq $1,%rax
    jne LtlsStartError
    movq %rbx,%rdi
    movq %rsp,%rsi
    TLS_CALL(SSL_set1_host)
    jmp LtlsStartCheck
LtlsStartIp:
    TLS_CALL(SSL_get0_param)
    testq %rax,%rax
    jz LtlsStartError
    movq %rax,%rdi
    movq %rsp,%rsi
    TLS_CALL(X509_VERIFY_PARAM_set1_ip_asc)
LtlsStartCheck:
    cmpl $1,%eax
    jne LtlsStartError
LtlsStartReady:
    movq %rbx,%rdi
    movl $TLS_SESSION,%esi
    movq %r12,%rdx
    callq LtlsRegister
    testq %rax,%rax
    jns LtlsStartDone
LtlsStartError:
    movq %rbx,%rdi
    TLS_CALL(SSL_free)
LtlsStartBad:
    movq $-22,%rax
LtlsStartDone:
    addq $4128,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    retq
