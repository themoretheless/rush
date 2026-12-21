// The host selects a trusted OpenSSL 3 image. As on ARM64, resolve the
// complete API before publishing it. libcrypto is a dependency of libssl,
// so dlsym must search the dependency graph of this particular handle.
.const
LtlsEnv: .asciz "RUSH_SSL_DYLIB"
LtlsPath: .asciz RUSH_SSL_DYLIB
LtlsIntel: .asciz "/usr/local/opt/openssl@3/lib/libssl.3.dylib"
.zerofill __DATA,__bss,LtlsOnce,8,3
.zerofill __DATA,__bss,LtlsImage,8,3
.zerofill __DATA,__bss,LtlsGeneration,8,3
.zerofill __DATA,__bss,LtlsHandles,131072,5

#define TLS_SYMBOL(symbol) \
    .section __TEXT,__cstring,cstring_literals ; LtlsSym_ ## symbol: .asciz #symbol ; \
    .zerofill __DATA,__bss,LtlsFn_ ## symbol,8,3 ; \
    .section __DATA_CONST,__const ; .quad LtlsSym_ ## symbol,LtlsFn_ ## symbol
#define TLS_CALL(symbol) callq *LtlsFn_ ## symbol(%rip)
.section __DATA_CONST,__const
.p2align 3
LtlsNames:
    TLS_SYMBOL(TLS_server_method)
    TLS_SYMBOL(TLS_client_method)
    TLS_SYMBOL(SSL_CTX_new)
    TLS_SYMBOL(SSL_CTX_ctrl)
    TLS_SYMBOL(SSL_CTX_set_default_passwd_cb)
    TLS_SYMBOL(SSL_CTX_use_certificate_chain_file)
    TLS_SYMBOL(SSL_CTX_use_PrivateKey_file)
    TLS_SYMBOL(SSL_CTX_check_private_key)
    TLS_SYMBOL(SSL_CTX_set_verify)
    TLS_SYMBOL(SSL_CTX_load_verify_locations)
    TLS_SYMBOL(SSL_CTX_set_default_verify_paths)
    TLS_SYMBOL(SSL_CTX_free)
    TLS_SYMBOL(SSL_new)
    TLS_SYMBOL(SSL_ctrl)
    TLS_SYMBOL(SSL_set_fd)
    TLS_SYMBOL(SSL_set1_host)
    TLS_SYMBOL(SSL_get0_param)
    TLS_SYMBOL(X509_VERIFY_PARAM_set1_ip_asc)
    TLS_SYMBOL(SSL_set_accept_state)
    TLS_SYMBOL(SSL_set_connect_state)
    TLS_SYMBOL(SSL_do_handshake)
    TLS_SYMBOL(SSL_read)
    TLS_SYMBOL(SSL_write)
    TLS_SYMBOL(SSL_pending)
    TLS_SYMBOL(SSL_shutdown)
    TLS_SYMBOL(SSL_get_error)
    TLS_SYMBOL(SSL_free)
    TLS_SYMBOL(SSL_set_alpn_protos)
    TLS_SYMBOL(SSL_CTX_set_alpn_select_cb)
    TLS_SYMBOL(SSL_select_next_proto)
    TLS_SYMBOL(SSL_get0_alpn_selected)
    TLS_SYMBOL(ERR_clear_error)
    TLS_SYMBOL(ERR_peek_last_error)
    TLS_SYMBOL(BIO_new_mem_buf)
    TLS_SYMBOL(BIO_free)
    TLS_SYMBOL(PEM_read_bio_X509)
    TLS_SYMBOL(PEM_read_bio_PrivateKey)
    TLS_SYMBOL(SSL_CTX_use_certificate)
    TLS_SYMBOL(SSL_CTX_use_PrivateKey)
    TLS_SYMBOL(SSL_CTX_get_cert_store)
    TLS_SYMBOL(X509_STORE_add_cert)
    TLS_SYMBOL(X509_free)
    TLS_SYMBOL(EVP_PKEY_free)
    TLS_SYMBOL(SSL_get1_peer_certificate)
    TLS_SYMBOL(i2d_X509)
    TLS_SYMBOL(SSL_get_version)
    TLS_SYMBOL(SSL_get_current_cipher)
    TLS_SYMBOL(SSL_CIPHER_get_name)
    .quad 0
LqSymbols:
    TLS_SYMBOL(OSSL_QUIC_client_method)
    TLS_SYMBOL(OSSL_QUIC_server_method)
    TLS_SYMBOL(SSL_new_listener)
    TLS_SYMBOL(SSL_listen)
    TLS_SYMBOL(SSL_accept_connection)
    TLS_SYMBOL(SSL_set_blocking_mode)
    TLS_SYMBOL(SSL_set_default_stream_mode)
    TLS_SYMBOL(SSL_handle_events)
    TLS_SYMBOL(SSL_get_event_timeout)
    TLS_SYMBOL(SSL_net_read_desired)
    TLS_SYMBOL(SSL_net_write_desired)
    TLS_SYMBOL(SSL_new_stream)
    TLS_SYMBOL(SSL_accept_stream)
    TLS_SYMBOL(SSL_stream_conclude)
    .quad 0
#undef TLS_SYMBOL

.text
LtlsLoad:
    pushq %rbx
    pushq %r12
    pushq %r13
    leaq LtlsEnv(%rip),%rdi
    callq _getenv
    testq %rax,%rax
    jz 1f
    movq %rax,%rdi
    callq LtlsTry
    testq %rax,%rax
    jnz 2f
1:  leaq LtlsPath(%rip),%rdi
    callq LtlsTry
    testq %rax,%rax
    jnz 2f
    leaq LtlsIntel(%rip),%rdi
    callq LtlsTry
2:  movq %rax,LtlsImage(%rip)
    popq %r13
    popq %r12
    popq %rbx
    retq
LtlsTry:
    xorl %eax,%eax
    cmpb $47,(%rdi)
    jne 4f
    subq $8,%rsp
    movl $6,%esi                     // RTLD_NOW | RTLD_LOCAL
    callq _dlopen
    testq %rax,%rax
    jz 3f
    movq %rax,%rbx
    leaq LtlsNames(%rip),%r12
1:  movq (%r12),%rsi
    testq %rsi,%rsi
    movq %rbx,%rax
    jz 3f
    movq %rbx,%rdi
    callq _dlsym
    testq %rax,%rax
    jz 2f
    movq 8(%r12),%r13
    movq %rax,(%r13)
    addq $16,%r12
    jmp 1b
2:  movq %rbx,%rdi
    callq _dlclose
    xorl %eax,%eax
3:  addq $8,%rsp
4:  retq

// Each slot owns its OpenSSL object. Its first word is the positive
// generation, 0 if unused or -1 while being accessed. An exclusive
// borrow prevents both a concurrent free and a second SSL operation.
// Busy handles fail immediately. No table lock spans an I/O operation.
#define TLS_PTR 8
#define TLS_KIND 16
#define TLS_AUX 24
// A negative auxiliary word marks a failed configuration or a fatal
// session error. Such handles can still be released by the guest.
#define TLS_FAILED -1
#define TLS_SESSION 4
#define TLS_SLOT(id,reg) movl id,%ecx ; andl $4095,%ecx ; shll $5,%ecx ; leaq LtlsHandles(%rip),reg ; addq %rcx,reg
// rdi = object, rsi = kind (context mode or session), rdx = frozen/fd
LtlsRegister:
    movl $4096,%r11d
1:  movq LtlsGeneration(%rip),%rax
    leaq 1(%rax),%r8
    testq %r8,%r8
    jle 3f
    lock cmpxchgq %r8,LtlsGeneration(%rip)
    jne 1b
    TLS_SLOT(%r8d,%r9)
    xorl %eax,%eax
    movq $-1,%r10
    lock cmpxchgq %r10,(%r9)
    je 2f
    decl %r11d
    jnz 1b
3:  movq $-24,%rax
    retq
2:  movq %rdi,TLS_PTR(%r9)
    movq %rsi,TLS_KIND(%r9)
    movq %rdx,TLS_AUX(%r9)
    movq %r8,(%r9)
    movq %r8,%rax
    retq

// rdi = guest id. rax = claimed slot or null. Only rax,rcx,r11 clobbered.
LtlsClaim:
    testq %rdi,%rdi
    jle 1f
    TLS_SLOT(%edi,%r11)
    movq %rdi,%rax
    movq $-1,%rcx
    lock cmpxchgq %rcx,(%r11)
    jne 1f
    movq %r11,%rax
    retq
1:  xorl %eax,%eax
    retq

LtlsFree:
    callq LtlsClaim
    testq %rax,%rax
    jz Linvalid
    movq TLS_PTR(%rax),%rdi
    cmpq $TLS_SESSION,TLS_KIND(%rax)
    movq $0,TLS_PTR(%rax)
    movq $0,(%rax)
    pushq %rbp
    jne 1f
    TLS_CALL(SSL_free)
    jmp 2f
1:  TLS_CALL(SSL_CTX_free)
2:  popq %rbp
    xorl %eax,%eax
    retq

#include "tls_context.inc"
#include "tls_pem.inc"
#include "tls_stream.inc"
#include "tls_peer.inc"
#include "io_quic.inc"
#undef TLS_CALL
#undef TLS_SLOT
#undef TLS_SESSION
#undef TLS_FAILED
#undef TLS_AUX
#undef TLS_KIND
#undef TLS_PTR
