// Optional OpenSSL 3 transport. A trusted Rush application holds opaque
// generation-checked handles. No guest integer is used as a host pointer.
// Sessions borrow the socket. The owner closes it after freeing the SSL.
#include "defs.inc"
#include "lazy_imports.inc"
#include "host_lib.inc"
.section __TEXT,__cstring,cstring_literals
.Lssl_env:   .asciz "RUSH_SSL_DYLIB"
.Lssl_path: .asciz RUSH_SSL_DYLIB
.Lssl_path2: .asciz "/usr/local/opt/openssl@3/lib/libssl.3.dylib"
.section __DATA_CONST,__const
.p2align 3
.Lssl_paths:
    .quad .Lssl_path
    .quad .Lssl_path2
    .quad 0
.section __DATA,__bss
.p2align 3
.Lssl_lib: .space 8
.Lssl_next: .space 8
.Lssl_table_mu: .space 4
.p2align 3
.Lssl_table: .space 131072
// ALPN lists given to OpenSSL, see _rush_alpn_intern.
#define ALPN_NAME_MAX           30
#define ALPN_CELL_BYTES         32      // length byte + name, padded
#define ALPN_POOL_CELLS         256
.Lalpn_pool: .space (ALPN_POOL_CELLS * ALPN_CELL_BYTES)
.Lalpn_used: .space 8
.Lalpn_lock: .space 4
.section __DATA_CONST,__const
.p2align 3
.Lssl_symbols:
    HOST_SYMBOL TLS_server_method
    HOST_SYMBOL TLS_client_method
    HOST_SYMBOL SSL_CTX_new
    HOST_SYMBOL SSL_CTX_ctrl
    HOST_SYMBOL SSL_CTX_set_default_passwd_cb
    HOST_SYMBOL SSL_CTX_use_certificate_chain_file
    HOST_SYMBOL SSL_CTX_use_PrivateKey_file
    HOST_SYMBOL SSL_CTX_check_private_key
    HOST_SYMBOL SSL_CTX_set_verify
    HOST_SYMBOL SSL_CTX_load_verify_locations
    HOST_SYMBOL SSL_CTX_set_default_verify_paths
    HOST_SYMBOL SSL_CTX_free
    HOST_SYMBOL SSL_new
    HOST_SYMBOL SSL_ctrl
    HOST_SYMBOL SSL_set_fd
    HOST_SYMBOL SSL_set1_host
    HOST_SYMBOL SSL_get0_param
    HOST_SYMBOL X509_VERIFY_PARAM_set1_ip_asc
    HOST_SYMBOL SSL_set_accept_state
    HOST_SYMBOL SSL_set_connect_state
    HOST_SYMBOL SSL_do_handshake
    HOST_SYMBOL SSL_read
    HOST_SYMBOL SSL_write
    HOST_SYMBOL SSL_pending
    HOST_SYMBOL SSL_shutdown
    HOST_SYMBOL SSL_get_error
    HOST_SYMBOL SSL_free
    HOST_SYMBOL SSL_set_alpn_protos
    HOST_SYMBOL SSL_CTX_set_alpn_select_cb
    HOST_SYMBOL SSL_select_next_proto
    HOST_SYMBOL SSL_get0_alpn_selected
    HOST_SYMBOL ERR_clear_error
    HOST_SYMBOL ERR_peek_last_error
    HOST_SYMBOL BIO_new_mem_buf
    HOST_SYMBOL BIO_free
    HOST_SYMBOL PEM_read_bio_X509
    HOST_SYMBOL PEM_read_bio_PrivateKey
    HOST_SYMBOL SSL_CTX_use_certificate
    HOST_SYMBOL SSL_CTX_use_PrivateKey
    HOST_SYMBOL SSL_CTX_get_cert_store
    HOST_SYMBOL X509_STORE_add_cert
    HOST_SYMBOL X509_free
    HOST_SYMBOL EVP_PKEY_free
    HOST_SYMBOL SSL_get1_peer_certificate
    HOST_SYMBOL i2d_X509
    HOST_SYMBOL SSL_get_version
    HOST_SYMBOL SSL_get_current_cipher
    HOST_SYMBOL SSL_CIPHER_get_name
    .quad 0
.p2align 3
.Ltls_empty_str:
    .quad 0, 0
.text
.p2align 2
.Ltls_resolve:
    adrp x0, .Lssl_env@PAGE
    add x0, x0, .Lssl_env@PAGEOFF
    adrp x1, .Lssl_paths@PAGE
    add x1, x1, .Lssl_paths@PAGEOFF
    adrp x2, .Lssl_symbols@PAGE
    add x2, x2, .Lssl_symbols@PAGEOFF
    adrp x3, .Lssl_lib@PAGE
    add x3, x3, .Lssl_lib@PAGEOFF
    b _rush_host_library_list

// Handle storage (32B slot: [0]=id, [8]=ptr, [16]=kind, [24]=fd of a connection).
// A context has type 0..3, a connection has type 4.
.Ltls_lock:
    adrp x9, .Lssl_table_mu@PAGE
    add x9, x9, .Lssl_table_mu@PAGEOFF
1:
    mov w10, #1
    swpal w10, w11, [x9]
    cbz w11, 2f
    yield
    b 1b
2:
    ret

.Ltls_unlock:
    adrp x9, .Lssl_table_mu@PAGE
    add x9, x9, .Lssl_table_mu@PAGEOFF
    stlr wzr, [x9]
    ret

// .Ltls_register(x0=ptr, x1=kind, x2=fd_or_aux) -> x0=handle or -24
.Ltls_register:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x0, x1, [sp, #16]
    mov x15, x2
    bl .Ltls_lock
    ldp x0, x1, [sp, #16]
    adrp x9, .Lssl_next@PAGE
    add x9, x9, .Lssl_next@PAGEOFF
    ldr x10, [x9]
    adrp x11, .Lssl_table@PAGE
    add x11, x11, .Lssl_table@PAGEOFF
    mov w12, #4096
1:
    add x10, x10, #1
    and x13, x10, #4095
    add x13, x11, x13, lsl #5
    ldr x14, [x13]
    cbz x14, 2f
    subs w12, w12, #1
    b.ne 1b
    bl .Ltls_unlock
    mov x0, #-24
    ldp x29, x30, [sp], #32
    ret
2:
    str x10, [x9]
    str x0, [x13, #8]
    stp x1, x15, [x13, #16]
    stlr x10, [x13]
    mov x14, x10
    bl .Ltls_unlock
    mov x0, x14
    ldp x29, x30, [sp], #32
    ret

.Ltls_alpn_cb:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x6, x3                  // client
    mov w7, w4                  // client_len
    mov x0, x1                  // out
    mov x1, x2                  // outlen
    mov x2, x5                  // server wire buf
    ldrb w3, [x5]
    add w3, w3, #1              // server_len
    mov x4, x6                  // client
    mov w5, w7                  // client_len
    bl Lcall_SSL_select_next_proto
    cmp w0, #1                  // OPENSSL_NPN_NEGOTIATED
    mov w9, #2                  // SSL_TLSEXT_ERR_ALERT_FATAL
    csel w0, wzr, w9, eq        // SSL_TLSEXT_ERR_OK = 0
    ldp x29, x30, [sp], #16
    ret

// const uint8_t *_rush_alpn_intern(const char *x0_name, size_t x1_len)
// -> static wire-format cell [len][name bytes], or 0 when len is not in
//    1..ALPN_NAME_MAX or the pool is full.
// OpenSSL calls the ALPN select callback with this pointer for as long as
// the SSL_CTX lives, and sessions keep their context alive after the Rush
// handle is closed. Cells are therefore static, written once and never
// reused: the callback can never read freed or half-written memory.
.globl _rush_alpn_intern
_rush_alpn_intern:
    sub x9, x1, #1
    cmp x9, #(ALPN_NAME_MAX - 1)
    b.hi .Lai_reject
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    str x23, [sp, #48]
    mov x19, x0                 // name
    mov x20, x1                 // len
    adrp x21, .Lalpn_lock@PAGE
    add x21, x21, .Lalpn_lock@PAGEOFF
1:
    mov w10, #1
    swpal w10, w11, [x21]
    cbz w11, 2f
    yield
    b 1b
2:
    adrp x22, .Lalpn_pool@PAGE
    add x22, x22, .Lalpn_pool@PAGEOFF // cell cursor
    adrp x9, .Lalpn_used@PAGE
    ldr x23, [x9, .Lalpn_used@PAGEOFF] // cells left to compare
.Lai_scan:
    cbz x23, .Lai_claim
    ldrb w9, [x22]
    cmp x9, x20
    b.ne .Lai_next
    add x0, x22, #1
    mov x1, x19
    mov x2, x20
    bl _memcmp
    cbz w0, .Lai_found
.Lai_next:
    add x22, x22, #ALPN_CELL_BYTES
    sub x23, x23, #1
    b .Lai_scan
.Lai_claim:
    adrp x9, .Lalpn_used@PAGE
    ldr x10, [x9, .Lalpn_used@PAGEOFF]
    cmp x10, #ALPN_POOL_CELLS
    b.hs .Lai_full
    add x10, x10, #1
    str x10, [x9, .Lalpn_used@PAGEOFF]
    strb w20, [x22]
    add x0, x22, #1
    mov x1, x19
    mov x2, x20
    bl _memcpy
.Lai_found:
    mov x0, x22
    b .Lai_unlock
.Lai_full:
    mov x0, #0
.Lai_unlock:
    stlr wzr, [x21]
    ldr x23, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
.Lai_reject:
    mov x0, #0
    ret

.Ltls_get:
    cbz x0, .Ltls_null
    adrp x9, .Lssl_table@PAGE
    add x9, x9, .Lssl_table@PAGEOFF
    and x10, x0, #4095
    add x2, x9, x10, lsl #5
    ldar x11, [x2]
    cmp x0, x11
    b.ne .Ltls_null
    ldp x0, x1, [x2, #8]
    ret
.Ltls_null:
    mov x0, #0
    ret

// For contexts only, the auxiliary word is zero before first use, -2
// while configuring and -1 after failure. Positive values freeze the
// configuration and count outstanding SSL_new calls above a base of one.
// No table lock spans an OpenSSL call. w3 = 0 for configure, 1 for start.
.Ltls_context_acquire:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Ltls_lock
    bl .Ltls_get
    cbz x0, 4f
    cmp x1, #4
    b.hs 3f
    ldr x9, [x2, #24]
    cbnz w3, 1f
    cbnz x9, 3f
    mov x9, #-2
    b 2f
1:  tbnz x9, #63, 3f
    cmp x9, #0
    cinc x9, x9, eq
    add x9, x9, #1
2:  str x9, [x2, #24]
    b 4f
3:  mov x0, #0
4:  bl .Ltls_unlock
    ldp x29, x30, [sp], #16
    ret

// x0 = result (preserved), x1 = slot. A failed setter may already have
// installed part of a chain. Permit only disposal of that context.
.Ltls_context_release:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Ltls_lock
    ldr x9, [x1, #24]
    tbnz x9, #63, 1f
    sub x9, x9, #1
    b 2f
1:  cmp x0, #0
    csetm x9, ne
2:  str x9, [x1, #24]
    bl .Ltls_unlock
    ldp x29, x30, [sp], #16
    ret

// Validate nonempty NUL-terminated strings from Rush.
.Ltls_cstr:
    cbz x0, .Ltls_null
    ldr x9, [x0], #8
    cbz x9, .Ltls_null
    cmp x9, #4096
    b.hi .Ltls_null
    mov x10, x0
1:
    ldrb w11, [x10], #1
    cbz w11, .Ltls_null
    subs x9, x9, #1
    b.ne 1b
    ldrb w11, [x10]
    cbnz w11, .Ltls_null
    ret

// io_tls_make(mode, certificate_or_ca, key) -> positive handle, or negative error.
// 0 server, 1 pinned CA bundle, 2 explicit insecure development mode,
// 3 OpenSSL's configured trust store. Never prompt for a password.
.globl _rush_io_tls_make
_rush_io_tls_make:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    mov x19, x0
    mov x20, x1
    mov x21, x2
    mov x22, #0
    cmp x19, #3
    b.hi .Lctx_error
    bl .Ltls_resolve
    cbnz x0, .Lctx_done
    bl Lcall_ERR_clear_error
    cbnz x19, 1f
    bl Lcall_TLS_server_method
    b 2f
1:
    bl Lcall_TLS_client_method
2:
    bl Lcall_SSL_CTX_new
    cbz x0, .Lctx_error
    mov x22, x0
    mov w1, #123                // SSL_CTRL_SET_MIN_PROTO_VERSION
    mov w2, #0x303              // TLS 1.2+
    mov x3, #0
    bl Lcall_SSL_CTX_ctrl
    cbz x0, .Lctx_error
    mov x0, x22
    mov w1, #33                 // SSL_CTRL_MODE
    mov w2, #19                 // partial, movable write, release buffers
    mov x3, #0
    bl Lcall_SSL_CTX_ctrl
    cbnz x19, .Lctx_client
    mov x0, x22
    adr x1, .Ltls_null
    bl Lcall_SSL_CTX_set_default_passwd_cb
    mov x0, x20
    bl .Ltls_cstr
    cbz x0, .Lctx_error
    mov x1, x0
    mov x0, x22
    bl Lcall_SSL_CTX_use_certificate_chain_file
    cmp w0, #1
    b.ne .Lctx_error
    mov x0, x21
    bl .Ltls_cstr
    cbz x0, .Lctx_error
    mov x1, x0
    mov x0, x22
    mov w2, #1                  // SSL_FILETYPE_PEM
    bl Lcall_SSL_CTX_use_PrivateKey_file
    cmp w0, #1
    b.ne .Lctx_error
    mov x0, x22
    bl Lcall_SSL_CTX_check_private_key
    cmp w0, #1
    b.ne .Lctx_error
    b .Lctx_register
.Lctx_client:
    cmp x19, #2
    b.eq .Lctx_register
    mov x0, x22
    mov w1, #1                  // SSL_VERIFY_PEER
    mov x2, #0
    bl Lcall_SSL_CTX_set_verify
    cmp x19, #3
    b.eq .Lctx_default
    mov x0, x20
    bl .Ltls_cstr
    cbz x0, .Lctx_error
    mov x1, x0
    mov x0, x22
    mov x2, #0
    bl Lcall_SSL_CTX_load_verify_locations
    b 3f
.Lctx_default:
    mov x0, x22
    bl Lcall_SSL_CTX_set_default_verify_paths
3:
    cmp w0, #1
    b.ne .Lctx_error
.Lctx_register:
    mov x0, x22
    mov x1, x19
    mov x2, #0
    bl .Ltls_register
    tbz x0, #63, .Lctx_done
.Lctx_error:
    cbz x22, 4f
    mov x0, x22
    bl Lcall_SSL_CTX_free
4:
    mov x0, #-22
.Lctx_done:
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// io_tls_start(context, socket, host) -> session. DNS uses both SNI and
// certificate identity verification. Numeric peers use IP SAN matching.
.globl _rush_io_tls_start
_rush_io_tls_start:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    mov x20, x1
    mov x21, x2
    mov x22, #0
    lsr x9, x20, #31
    cbnz x9, .Lstart_error
    mov w3, #1
    bl .Ltls_context_acquire
    cbz x0, .Lstart_error
    str x2, [sp, #48]
    mov x19, x1
    bl Lcall_SSL_new
    ldr x1, [sp, #48]
    bl .Ltls_context_release
    cbz x0, .Lstart_error
    mov x22, x0
    mov w1, w20
    bl Lcall_SSL_set_fd
    cmp w0, #1
    b.ne .Lstart_error
    mov x0, x22
    cbnz x19, .Lstart_client
    bl Lcall_SSL_set_accept_state
    b .Lstart_register
.Lstart_client:
    bl Lcall_SSL_set_connect_state
    mov x0, x21
    bl .Ltls_cstr
    cbz x0, .Lstart_error
    mov x21, x0
    mov w0, #2
    mov x1, x21
    add x2, sp, #48
    bl _inet_pton
    cmp w0, #1
    b.eq .Lstart_ip
    mov w0, #30
    mov x1, x21
    add x2, sp, #48
    bl _inet_pton
    cmp w0, #1
    b.eq .Lstart_ip
    mov x0, x22
    mov w1, #55                 // SSL_CTRL_SET_TLSEXT_HOSTNAME
    mov x2, #0
    mov x3, x21
    bl Lcall_SSL_ctrl
    cmp x0, #1
    b.ne .Lstart_error
    mov x0, x22
    mov x1, x21
    bl Lcall_SSL_set1_host
    b .Lstart_checked
.Lstart_ip:
    mov x0, x22
    bl Lcall_SSL_get0_param
    cbz x0, .Lstart_error
    mov x1, x21
    bl Lcall_X509_VERIFY_PARAM_set1_ip_asc
.Lstart_checked:
    cmp w0, #1
    b.ne .Lstart_error
.Lstart_register:
    mov x0, x22
    mov w1, #4
    mov x2, x20
    bl .Ltls_register
    tbz x0, #63, .Lstart_done
.Lstart_error:
    cbz x22, 1f
    mov x0, x22
    bl Lcall_SSL_free
1:
    mov x0, #-22
.Lstart_done:
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #80
    ret

// io_tls_step(session, op, data, offset, length)
// 0 handshake, 1 read, 2 write, 3 decrypted bytes pending, 4 shutdown.
// -35 means wait for read, -36 for write, 0 clean EOF or shutdown sent.
.globl _rush_io_tls_step
_rush_io_tls_step:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    mov x19, x1
    cmp x19, #4
    b.hi .Lstep_bad
    cbz x2, .Lstep_bad
    ldr x9, [x2, #BUF_ES_OFF]
    cmp x9, #1
    b.ne .Lstep_bad
    ldr x9, [x2, #BUF_LEN_OFF]
    subs x9, x9, x3
    b.lo .Lstep_bad
    cmp x4, x9
    b.hi .Lstep_bad
    lsr x9, x4, #31
    cbnz x9, .Lstep_bad
    ldr x9, [x2, #BUF_DATA_OFF]
    add x20, x9, x3
    mov x21, x4
    bl .Ltls_get
    cbz x0, .Lstep_bad
    cmp x1, #4
    b.ne .Lstep_bad
    mov x22, x0
    bl Lcall_ERR_clear_error
    mov x0, x22
    cbz x19, .Lstep_handshake
    cmp x19, #3
    b.eq .Lstep_pending
    b.hi .Lstep_shutdown
    cbz x21, .Lstep_bad
    mov x1, x20
    mov w2, w21
    cmp x19, #1
    b.eq .Lstep_read
    bl Lcall_SSL_write
    b .Lstep_result
.Lstep_read:
    bl Lcall_SSL_read
    b .Lstep_result
.Lstep_pending:
    bl Lcall_SSL_pending
    sxtw x0, w0
    b .Lstep_done
.Lstep_shutdown:
    bl Lcall_SSL_shutdown
    cbz w0, .Lstep_done
    b .Lstep_result
.Lstep_handshake:
    bl Lcall_SSL_do_handshake
.Lstep_result:
    cmp w0, #0
    b.gt .Lstep_done
    mov w1, w0
    mov x0, x22
    bl Lcall_SSL_get_error
    cmp w0, #6
    b.eq .Lstep_closed
    cmp w0, #2
    b.eq .Lstep_wait_read
    cmp w0, #3
    b.eq .Lstep_wait_write
    mov x0, #-71
    b .Lstep_done
.Lstep_wait_read:
    mov x0, #-35
    b .Lstep_done
.Lstep_wait_write:
    mov x0, #-36
    b .Lstep_done
.Lstep_closed:
    mov x0, #0
    b .Lstep_done
.Lstep_bad:
    mov x0, #-22
.Lstep_done:
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

.globl _rush_io_tls_free
_rush_io_tls_free:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0
    bl .Ltls_lock
    mov x0, x19
    bl .Ltls_get
    cbz x0, .Lfree_bad
    mov x19, x0                 // ssl_or_ctx
    mov x20, x1                 // kind
    cmp x20, #4
    b.eq 2f
    ldr x15, [x2, #24]
    add x15, x15, #1
    cmp x15, #2                 // idle states -1, 0, 1
    b.hi .Lfree_bad
2:
    stp xzr, xzr, [x2]
    stp xzr, xzr, [x2, #16]
    bl .Ltls_unlock
    cmp x20, #4
    b.ne 1f
    mov x0, x19
    bl Lcall_SSL_free
    b 2f
1:
    mov x0, x19
    bl Lcall_SSL_CTX_free
2:
    mov x0, #0
    b .Lfree_done
.Lfree_bad:
    bl .Ltls_unlock
    mov x0, #-22
.Lfree_done:
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// io_tls_alpn(handle, proto_str) -> 0 or -22
.globl _rush_io_tls_alpn
_rush_io_tls_alpn:
    stp x29, x30, [sp, #-96]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    str x23, [sp, #48]
    mov x19, x0                 // handle
    cbz x1, .Lalpn_bad
    ldr x21, [x1]               // len
    cbz x21, .Lalpn_bad
    cmp x21, #30
    b.hi .Lalpn_bad
    mov x0, x1
    bl .Ltls_cstr
    cbz x0, .Lalpn_bad
    mov x20, x0                 // cstr

    mov x0, x19
    mov w3, #0
    bl .Ltls_context_acquire
    cbz x0, .Lalpn_try_ssl
    mov x19, x0                 // ctx
    mov x23, x2                 // entry*
    mov x0, x20
    mov x1, x21
    bl _rush_alpn_intern
    cbz x0, .Lalpn_ctx_bad
    mov x2, x0
    mov x0, x19
    adrp x1, .Ltls_alpn_cb@PAGE
    add x1, x1, .Ltls_alpn_cb@PAGEOFF
    bl Lcall_SSL_CTX_set_alpn_select_cb
    mov x0, #0
    mov x1, x23
    bl .Ltls_context_release
    b .Lalpn_done

.Lalpn_ctx_bad:
    // ALPN interning failed before mutating SSL_CTX; restore idle state 0.
    mov x0, #0
    mov x1, x23
    bl .Ltls_context_release
    b .Lalpn_bad

.Lalpn_try_ssl:
    mov x0, x19
    bl .Ltls_get
    cbz x0, .Lalpn_bad
    cmp x1, #4
    b.ne .Lalpn_bad
    mov x19, x0                 // ssl
    b .Lalpn_ssl

.Lalpn_ssl:
    add x0, sp, #64
    strb w21, [x0], #1
    mov x1, x20
    mov x2, x21
    bl _memcpy
    mov x0, x19
    add x1, sp, #64
    add w2, w21, #1
    bl Lcall_SSL_set_alpn_protos
    cbnz w0, .Lalpn_bad
    mov x0, #0
    b .Lalpn_done
.Lalpn_bad:
    mov x0, #-22
.Lalpn_done:
    ldr x23, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #96
    ret

// io_tls_proto(session) -> selected ALPN string (or empty "")
.globl _rush_io_tls_proto
_rush_io_tls_proto:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    bl .Ltls_get
    cbz x0, .Lproto_empty
    cmp x1, #4
    b.ne .Lproto_empty
    str xzr, [sp, #32]
    str wzr, [sp, #40]
    add x1, sp, #32
    add x2, sp, #40
    bl Lcall_SSL_get0_alpn_selected
    ldr w20, [sp, #40]
    cbz w20, .Lproto_empty
    ldr x19, [sp, #32]
    cbz x19, .Lproto_empty
    add w0, w20, #9
    bl _rush_io_region_alloc
    cbz x0, .Lproto_empty
    str x20, [x0], #8
    strb wzr, [x0, x20]
    mov x1, x19
    mov x2, x20
    bl _memcpy
    sub x0, x0, #8
    b .Lproto_done
.Lproto_empty:
    adrp x0, .Ltls_empty_str@PAGE
    add x0, x0, .Ltls_empty_str@PAGEOFF
.Lproto_done:
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// io_tls_net(session, op, buf, off, len, timeout_ms) -> bytes/0 or -errno
// op: 0=handshake, 1=read, 2=write (all len bytes), 4=shutdown
.globl _rush_io_tls_net
_rush_io_tls_net:
    stp x29, x30, [sp, #-96]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    stp x25, x26, [sp, #64]
    str x27, [sp, #80]
    mov x19, x0                 // sess
    mov x20, x1                 // op
    mov x21, x2                 // buf
    mov x22, x3                 // off
    mov x23, x4                 // len
    mov x24, x5                 // timeout_ms

    bl .Ltls_get
    cbz x0, .Ltn_bad
    cmp x1, #4
    b.ne .Ltn_bad
    ldr x25, [x2, #24]          // fd
    tbnz x25, #63, .Ltn_bad

    mov x26, #0                 // deadline_ms
    cmp x24, #0
    b.le 0f
    bl _rush_io_now_ms
    add x26, x0, x24
0:
    cmp x20, #2
    b.eq .Ltn_write_init

.Ltn_loop:
    mov x0, x19
    mov x1, x20
    mov x2, x21
    mov x3, x22
    mov x4, x23
    bl _rush_io_tls_step
    cmn x0, #35
    b.eq .Ltn_want_read
    cmn x0, #36
    b.ne .Ltn_done
    mov x1, #2
    b .Ltn_wait
.Ltn_want_read:
    mov x1, #1
.Ltn_wait:
    cbz x24, .Ltn_tmo
    cmp x24, #0
    b.lt 1f
    str x1, [sp, #88]
    bl _rush_io_now_ms
    subs x2, x26, x0
    b.le .Ltn_tmo
    ldr x1, [sp, #88]
    b 2f
1:
    mov x2, #-1
2:
    mov x0, x25
    bl _rush_io_wait
    cbz x0, .Ltn_tmo
    tbnz x0, #63, .Ltn_done
    b .Ltn_loop

.Ltn_write_init:
    tbnz x23, #63, .Ltn_bad
    cbz x23, .Ltn_zero
    mov x27, #0                 // sent
.Ltn_wloop:
    cmp x27, x23
    b.hs .Ltn_wok
    mov x0, x19
    mov x1, #2
    mov x2, x21
    add x3, x22, x27
    sub x4, x23, x27
    bl _rush_io_tls_step
    cmp x0, #0
    b.gt .Ltn_wadv
    cbz x0, .Ltn_epipe
    cmn x0, #35
    b.eq .Ltn_wwr
    cmn x0, #36
    b.ne .Ltn_done
    mov x1, #2
    b .Ltn_wwait
.Ltn_wwr:
    mov x1, #1
.Ltn_wwait:
    cbz x24, .Ltn_tmo
    cmp x24, #0
    b.lt 3f
    str x1, [sp, #88]
    bl _rush_io_now_ms
    subs x2, x26, x0
    b.le .Ltn_tmo
    ldr x1, [sp, #88]
    b 4f
3:
    mov x2, #-1
4:
    mov x0, x25
    bl _rush_io_wait
    cbz x0, .Ltn_tmo
    tbnz x0, #63, .Ltn_done
    b .Ltn_wloop
.Ltn_wadv:
    add x27, x27, x0
    b .Ltn_wloop
.Ltn_wok:
    mov x0, x27
    b .Ltn_done
.Ltn_zero:
    mov x0, #0
    b .Ltn_done
.Ltn_epipe:
    mov x0, #-32
    b .Ltn_done
.Ltn_tmo:
    mov x0, #-ETIMEDOUT
    b .Ltn_done
.Ltn_bad:
    mov x0, #-22
.Ltn_done:
    ldr x27, [sp, #80]
    ldp x25, x26, [sp, #64]
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #96
    ret

// ============================================================================
// In-Memory PEM, mTLS, Peer Certificate & Session Info Builtins
// ============================================================================

// .Ltls_buf_slice(x0=u8_buf, x1=len) -> x0=data_ptr or 0 on invalid
.Ltls_buf_slice:
    cbz x0, .Ltls_null
    cmp x1, #0
    b.le .Ltls_null
    cmp x1, #1048576
    b.hi .Ltls_null
    ldr x9, [x0, #BUF_ES_OFF]
    cmp x9, #1
    b.ne .Ltls_null
    ldr x9, [x0, #BUF_LEN_OFF]
    cmp x1, x9
    b.hi .Ltls_null
    ldr x0, [x0, #BUF_DATA_OFF]
    ret

// Read a single certificate. Only PEM_R_NO_START_LINE is normal EOF.
// Returning -22 on any other parse error prevents accepting a valid
// prefix of a malformed CA bundle or identity chain.
.Ltls_next_certificate:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x0, [sp, #16]
    bl Lcall_ERR_clear_error
    ldr x0, [sp, #16]
    mov x1, #0
    adr x2, .Ltls_null
    mov x3, #0
    bl Lcall_PEM_read_bio_X509
    cbnz x0, 1f
    bl Lcall_ERR_peek_last_error
    mov w9, #108
    movk w9, #(9 << 7), lsl #16  // OpenSSL 3 ERR_PACK(ERR_LIB_PEM,0,108)
    cmp w0, w9
    b.ne 2f
    bl Lcall_ERR_clear_error
    mov x0, #0
1:  ldp x29, x30, [sp], #32
    ret
2:  mov x0, #-22
    b 1b

// .Ltls_load_pem_certs_to_store(x0=ctx, x1=ptr, x2=len) -> 0 or -22
.Ltls_load_pem_certs_to_store:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    str x23, [sp, #48]
    mov x19, x0                 // ctx
    mov x0, x1
    mov w1, w2
    bl Lcall_BIO_new_mem_buf
    cbz x0, .Lpcs_err
    mov x20, x0                 // bio
    mov x0, x19
    bl Lcall_SSL_CTX_get_cert_store
    cbz x0, .Lpcs_free_bio
    mov x21, x0                 // store
    mov w22, #0                 // count
.Lpcs_loop:
    mov x0, x20
    bl .Ltls_next_certificate
    tbnz x0, #63, .Lpcs_free_bio
    cbz x0, .Lpcs_end
    mov x19, x0                 // x509
    mov x0, x21
    mov x1, x19
    bl Lcall_X509_STORE_add_cert
    mov w23, w0
    mov x0, x19
    bl Lcall_X509_free
    cmp w23, #1
    b.ne .Lpcs_free_bio
    add w22, w22, #1
    b .Lpcs_loop
.Lpcs_end:
    mov x0, x20
    bl Lcall_BIO_free
    cbz w22, .Lpcs_err
    mov x0, #0
    b .Lpcs_done
.Lpcs_free_bio:
    mov x0, x20
    bl Lcall_BIO_free
.Lpcs_err:
    mov x0, #-22
.Lpcs_done:
    ldr x23, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// .Ltls_load_pem_identity(x0=ctx, x1=cert_ptr, x2=cert_len, x3=key_ptr, x4=key_len) -> 0 or -22
.Ltls_load_pem_identity:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    mov x19, x0                 // ctx
    mov x21, x3                 // key_ptr
    mov x22, x4                 // key_len
    mov x0, x1
    mov w1, w2
    bl Lcall_BIO_new_mem_buf
    cbz x0, .Lpid_err
    mov x20, x0                 // cert_bio
    // Leaf certificate
    bl .Ltls_next_certificate
    tbnz x0, #63, .Lpid_free_cbio
    cbz x0, .Lpid_free_cbio
    mov x23, x0
    mov x0, x19
    mov x1, x23
    bl Lcall_SSL_CTX_use_certificate
    mov w24, w0
    mov x0, x23
    bl Lcall_X509_free
    cmp w24, #1
    b.ne .Lpid_free_cbio
    // Extra chain certificates
.Lpid_chain:
    mov x0, x20
    bl .Ltls_next_certificate
    tbnz x0, #63, .Lpid_free_cbio
    cbz x0, .Lpid_chain_done
    mov x23, x0
    mov x0, x19
    mov w1, #14                 // SSL_CTRL_EXTRA_CHAIN_CERT
    mov x2, #0
    mov x3, x23
    bl Lcall_SSL_CTX_ctrl
    cbnz x0, .Lpid_chain
    mov x0, x23
    bl Lcall_X509_free
    b .Lpid_free_cbio
.Lpid_chain_done:
    mov x0, x20
    bl Lcall_BIO_free
    // Private key
    mov x0, x21
    mov w1, w22
    bl Lcall_BIO_new_mem_buf
    cbz x0, .Lpid_err
    mov x20, x0                 // key_bio
    mov x1, #0
    adr x2, .Ltls_null
    mov x3, #0
    bl Lcall_PEM_read_bio_PrivateKey
    cbz x0, .Lpid_free_cbio
    mov x23, x0
    mov x0, x19
    mov x1, x23
    bl Lcall_SSL_CTX_use_PrivateKey
    mov w24, w0
    mov x0, x23
    bl Lcall_EVP_PKEY_free
    mov x0, x20
    bl Lcall_BIO_free
    cmp w24, #1
    b.ne .Lpid_err
    mov x0, x19
    bl Lcall_SSL_CTX_check_private_key
    cmp w0, #1
    b.ne .Lpid_err
    mov x0, #0
    b .Lpid_done
.Lpid_free_cbio:
    mov x0, x20
    bl Lcall_BIO_free
.Lpid_err:
    mov x0, #-22
.Lpid_done:
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// io_tls_make_mem(mode, cert_or_ca_buf, cert_len, key_buf, key_len) -> handle or -errno
.globl _rush_io_tls_make_mem
_rush_io_tls_make_mem:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    mov x19, x0                 // mode
    mov x20, x1                 // cert_or_ca_buf
    mov x21, x2                 // cert_len
    mov x22, x3                 // key_buf
    mov x23, x4                 // key_len
    mov x24, #0                 // ctx
    cmp x19, #3
    b.hi .Lmm_err
    bl .Ltls_resolve
    cbnz x0, .Lmm_done
    bl Lcall_ERR_clear_error
    cbnz x19, 1f
    bl Lcall_TLS_server_method
    b 2f
1:
    bl Lcall_TLS_client_method
2:
    bl Lcall_SSL_CTX_new
    cbz x0, .Lmm_err
    mov x24, x0
    mov w1, #123                // SSL_CTRL_SET_MIN_PROTO_VERSION
    mov w2, #0x303              // TLS 1.2+
    mov x3, #0
    bl Lcall_SSL_CTX_ctrl
    cbz x0, .Lmm_err
    mov x0, x24
    mov w1, #33                 // SSL_CTRL_MODE
    mov w2, #19
    mov x3, #0
    bl Lcall_SSL_CTX_ctrl
    cbnz x19, .Lmm_client
    mov x0, x24
    adr x1, .Ltls_null
    bl Lcall_SSL_CTX_set_default_passwd_cb
    mov x0, x20
    mov x1, x21
    bl .Ltls_buf_slice
    cbz x0, .Lmm_err
    mov x20, x0
    mov x0, x22
    mov x1, x23
    bl .Ltls_buf_slice
    cbz x0, .Lmm_err
    mov x3, x0
    mov x0, x24
    mov x1, x20
    mov x2, x21
    mov x4, x23
    bl .Ltls_load_pem_identity
    cbnz x0, .Lmm_err
    b .Lmm_reg
.Lmm_client:
    cmp x19, #2
    b.eq .Lmm_reg
    mov x0, x24
    mov w1, #1                  // SSL_VERIFY_PEER
    mov x2, #0
    bl Lcall_SSL_CTX_set_verify
    cmp x19, #3
    b.eq .Lmm_default
    mov x0, x20
    mov x1, x21
    bl .Ltls_buf_slice
    cbz x0, .Lmm_err
    mov x1, x0
    mov x0, x24
    mov x2, x21
    bl .Ltls_load_pem_certs_to_store
    cbnz x0, .Lmm_err
    b .Lmm_reg
.Lmm_default:
    mov x0, x24
    bl Lcall_SSL_CTX_set_default_verify_paths
    cmp w0, #1
    b.ne .Lmm_err
.Lmm_reg:
    mov x0, x24
    mov x1, x19
    mov x2, #0
    bl .Ltls_register
    tbz x0, #63, .Lmm_done
.Lmm_err:
    cbz x24, 3f
    mov x0, x24
    bl Lcall_SSL_CTX_free
3:
    mov x0, #-22
.Lmm_done:
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// io_tls_set_identity(ctx_handle, cert_buf, cert_len, key_buf, key_len) -> 0 or -22
.globl _rush_io_tls_set_identity
_rush_io_tls_set_identity:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    mov x19, x0
    mov x20, x1
    mov x21, x2
    mov x22, x3
    mov x23, x4
    mov w3, #0
    bl .Ltls_context_acquire
    cbz x0, .Lsi_err
    str x2, [sp, #64]
    mov x24, x0                 // ctx
    mov x0, x20
    mov x1, x21
    bl .Ltls_buf_slice
    cbz x0, .Lsi_bad
    mov x20, x0                 // cert_ptr
    mov x0, x22
    mov x1, x23
    bl .Ltls_buf_slice
    cbz x0, .Lsi_bad
    mov x3, x0                  // key_ptr
    mov x0, x24
    mov x1, x20
    mov x2, x21
    mov x4, x23
    bl .Ltls_load_pem_identity
    b .Lsi_release
.Lsi_bad:
    mov x0, #-22
.Lsi_release:
    ldr x1, [sp, #64]
    bl .Ltls_context_release
    b .Lsi_done
.Lsi_err:
    mov x0, #-22
.Lsi_done:
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #80
    ret

// io_tls_set_client_ca(ctx_handle, ca_buf, ca_len, require_client_cert) -> 0 or -22
.globl _rush_io_tls_set_client_ca
_rush_io_tls_set_client_ca:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    mov x19, x1                 // ca_buf
    mov x20, x2                 // ca_len
    mov x21, x3                 // require
    mov w3, #0
    bl .Ltls_context_acquire
    cbz x0, .Lsc_err
    str x2, [sp, #48]
    mov x22, x0                 // ctx
    mov x0, x19
    mov x1, x20
    bl .Ltls_buf_slice
    cbz x0, .Lsc_bad
    mov x1, x0
    mov x0, x22
    mov x2, x20
    bl .Ltls_load_pem_certs_to_store
    cbnz x0, .Lsc_release
    mov x0, x22
    mov w9, #1                  // SSL_VERIFY_PEER
    mov w10, #3                 // SSL_VERIFY_PEER | SSL_VERIFY_FAIL_IF_NO_PEER_CERT
    cmp x21, #0
    csel w1, w10, w9, ne
    mov x2, #0
    bl Lcall_SSL_CTX_set_verify
    mov x0, #0
    b .Lsc_release
.Lsc_bad:
    mov x0, #-22
.Lsc_release:
    ldr x1, [sp, #48]
    bl .Ltls_context_release
    b .Lsc_done
.Lsc_err:
    mov x0, #-22
.Lsc_done:
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// io_tls_peer_cert(session_handle, out_der_buf, max_len) -> der_len, 0 if none, -106 if small, -22 bad
.globl _rush_io_tls_peer_cert
_rush_io_tls_peer_cert:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    mov x19, x1                 // out_der_buf
    mov x20, x2                 // max_len
    cbz x19, .Lpc_bad
    cmp x20, #0
    b.le .Lpc_bad
    ldr x9, [x19, #BUF_ES_OFF]
    cmp x9, #1
    b.ne .Lpc_bad
    ldr x9, [x19, #BUF_LEN_OFF]
    cmp x20, x9
    b.hi .Lpc_bad
    bl .Ltls_get
    cbz x0, .Lpc_bad
    cmp x1, #4
    b.ne .Lpc_bad
    bl Lcall_SSL_get1_peer_certificate
    cbz x0, .Lpc_none
    mov x21, x0                 // x509
    mov x1, #0
    bl Lcall_i2d_X509
    cmp w0, #0
    b.le .Lpc_free_err
    sxtw x22, w0
    cmp x22, x20
    b.gt .Lpc_free_cap
    ldr x9, [x19, #BUF_DATA_OFF]
    str x9, [sp, #48]
    mov x0, x21
    add x1, sp, #48
    bl Lcall_i2d_X509
    mov w22, w0
    mov x0, x21
    bl Lcall_X509_free
    sxtw x0, w22
    b .Lpc_done
.Lpc_free_cap:
    mov x0, x21
    bl Lcall_X509_free
    mov x0, #-106
    b .Lpc_done
.Lpc_free_err:
    mov x0, x21
    bl Lcall_X509_free
.Lpc_bad:
    mov x0, #-22
    b .Lpc_done
.Lpc_none:
    mov x0, #0
.Lpc_done:
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// io_tls_info(session_handle, kind) -> str (kind: 0=version, 1=cipher)
.globl _rush_io_tls_info
_rush_io_tls_info:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x1                 // kind
    bl .Ltls_get
    cbz x0, .Lti_empty
    cmp x1, #4
    b.ne .Lti_empty
    cbz x19, .Lti_ver
    cmp x19, #1
    b.ne .Lti_empty
    bl Lcall_SSL_get_current_cipher
    cbz x0, .Lti_empty
    bl Lcall_SSL_CIPHER_get_name
    b .Lti_copy
.Lti_ver:
    bl Lcall_SSL_get_version
.Lti_copy:
    cbz x0, .Lti_empty
    mov x19, x0                 // cstr
    bl _strlen
    cbz x0, .Lti_empty
    mov x20, x0                 // len
    add x0, x20, #9
    bl _rush_io_region_alloc
    cbz x0, .Lti_empty
    str x20, [x0], #8
    strb wzr, [x0, x20]
    mov x1, x19
    mov x2, x20
    bl _memcpy
    sub x0, x0, #8
    b .Lti_done
.Lti_empty:
    adrp x0, .Ltls_empty_str@PAGE
    add x0, x0, .Ltls_empty_str@PAGEOFF
.Lti_done:
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
