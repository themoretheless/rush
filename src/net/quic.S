// OpenSSL 3.5 non-blocking QUIC transport (RFC 9000) integrated with M:N fibers & kqueue.
// Handle slots are 64 bytes:
//   [0]=id, [8]=ssl_or_ctx, [16]=kind(u32), [20]=lock(u32), [24]=fd(i64),
//   [32]=aux(alpn_buf or driver_entry*), [40]=poller_busy(u32), [44]=owns_fd(u32)
#include "defs.inc"
#include "host_lib.inc"

#define Q_CAP                   1024
#define Q_MASK                  1023
#define Q_SLOT_SHIFT            6

#define Q_ID_OFF                0
#define Q_PTR_OFF               8
#define Q_KIND_OFF              16
#define Q_LOCK_OFF              20
#define Q_FD_OFF                24
#define Q_AUX_OFF               32
#define Q_BUSY_OFF              40
#define Q_OWNFD_OFF             44

#define Q_AF_INET               2
#define Q_AF_INET6              30
#define Q_SOCK_DGRAM            2
#define Q_IPPROTO_UDP           17
#define Q_SOL_SOCKET            0xffff
#define Q_SO_REUSEADDR          4
#define Q_AI_NUMERICHOST        4

.section __TEXT,__cstring,cstring_literals
.Lqssl_env:   .asciz "RUSH_SSL_DYLIB"
.Lqssl_path: .asciz RUSH_SSL_DYLIB
.Lqssl_path2: .asciz "/usr/local/opt/openssl@3/lib/libssl.3.dylib"
.Lqssl_path3: .asciz "libssl.3.dylib"
.section __DATA_CONST,__const
.p2align 3
.Lqssl_paths:
    .quad .Lqssl_path
    .quad .Lqssl_path2
    .quad .Lqssl_path3
    .quad 0

.section __DATA,__bss
.p2align 3
.Lq_lib:       .space 8
.Lq_next:      .space 8
.Lq_table_mu:  .space 4
.p2align 6
.Lq_table:     .space (Q_CAP * 64)

.section __DATA_CONST,__const
.p2align 3
.Lq_symbols:
    HOST_SYMBOL OSSL_QUIC_client_method
    HOST_SYMBOL OSSL_QUIC_server_method
    HOST_SYMBOL SSL_CTX_new
    HOST_SYMBOL SSL_CTX_use_certificate_chain_file
    HOST_SYMBOL SSL_CTX_use_PrivateKey_file
    HOST_SYMBOL SSL_CTX_check_private_key
    HOST_SYMBOL SSL_CTX_set_verify
    HOST_SYMBOL SSL_CTX_load_verify_locations
    HOST_SYMBOL SSL_CTX_set_default_verify_paths
    HOST_SYMBOL SSL_CTX_set_alpn_select_cb
    HOST_SYMBOL SSL_CTX_set_default_passwd_cb
    HOST_SYMBOL SSL_CTX_free
    HOST_SYMBOL SSL_select_next_proto
    HOST_SYMBOL SSL_new
    HOST_SYMBOL SSL_new_listener
    HOST_SYMBOL SSL_listen
    HOST_SYMBOL SSL_accept_connection
    HOST_SYMBOL SSL_set_fd
    HOST_SYMBOL SSL_set_blocking_mode
    HOST_SYMBOL SSL_set_default_stream_mode
    HOST_SYMBOL SSL_set_alpn_protos
    HOST_SYMBOL SSL_ctrl
    HOST_SYMBOL SSL_set1_host
    HOST_SYMBOL SSL_get0_param
    HOST_SYMBOL X509_VERIFY_PARAM_set1_ip_asc
    HOST_SYMBOL SSL_do_handshake
    HOST_SYMBOL SSL_handle_events
    HOST_SYMBOL SSL_get_event_timeout
    HOST_SYMBOL SSL_net_read_desired
    HOST_SYMBOL SSL_net_write_desired
    HOST_SYMBOL SSL_new_stream
    HOST_SYMBOL SSL_accept_stream
    HOST_SYMBOL SSL_stream_conclude
    HOST_SYMBOL SSL_read
    HOST_SYMBOL SSL_write
    HOST_SYMBOL SSL_get_error
    HOST_SYMBOL SSL_free
    HOST_SYMBOL ERR_clear_error
    .quad 0

.text
.p2align 2

.Lq_resolve:
    adrp x0, .Lqssl_env@PAGE
    add x0, x0, .Lqssl_env@PAGEOFF
    adrp x1, .Lqssl_paths@PAGE
    add x1, x1, .Lqssl_paths@PAGEOFF
    adrp x2, .Lq_symbols@PAGE
    add x2, x2, .Lq_symbols@PAGEOFF
    adrp x3, .Lq_lib@PAGE
    add x3, x3, .Lq_lib@PAGEOFF
    b _rush_host_library_list

.Lq_tbl_lock:
    adrp x9, .Lq_table_mu@PAGE
    add x9, x9, .Lq_table_mu@PAGEOFF
1:
    mov w10, #1
    swpal w10, w11, [x9]
    cbz w11, 2f
    yield
    b 1b
2:
    ret

.Lq_tbl_unlock:
    adrp x9, .Lq_table_mu@PAGE
    add x9, x9, .Lq_table_mu@PAGEOFF
    stlr wzr, [x9]
    ret

// .Lq_register(x0=ptr, w1=kind, x2=fd, x3=aux, w4=owns_fd) -> x0=handle or -24, x1=entry*
.Lq_register:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x0, x1, [sp, #16]
    stp x2, x3, [sp, #32]
    mov w15, w4
    bl .Lq_tbl_lock
    ldp x0, x1, [sp, #16]
    ldp x2, x3, [sp, #32]
    adrp x9, .Lq_next@PAGE
    add x9, x9, .Lq_next@PAGEOFF
    ldr x10, [x9]
    adrp x11, .Lq_table@PAGE
    add x11, x11, .Lq_table@PAGEOFF
    mov w12, #Q_CAP
1:
    add x10, x10, #1
    and x13, x10, #Q_MASK
    add x13, x11, x13, lsl #Q_SLOT_SHIFT
    ldr x14, [x13, #Q_ID_OFF]
    cbz x14, 2f
    subs w12, w12, #1
    b.ne 1b
    bl .Lq_tbl_unlock
    mov x0, #-24
    mov x1, #0
    ldp x29, x30, [sp], #48
    ret
2:
    str x10, [x9]
    str x0, [x13, #Q_PTR_OFF]
    str w1, [x13, #Q_KIND_OFF]
    str wzr, [x13, #Q_LOCK_OFF]
    str x2, [x13, #Q_FD_OFF]
    str x3, [x13, #Q_AUX_OFF]
    str wzr, [x13, #Q_BUSY_OFF]
    str w15, [x13, #Q_OWNFD_OFF]
    stlr x10, [x13, #Q_ID_OFF]
    mov x14, x10
    mov x15, x13
    bl .Lq_tbl_unlock
    mov x0, x14
    mov x1, x15
    ldp x29, x30, [sp], #48
    ret

// .Lq_get(x0=handle) -> x0=ptr or 0, w1=kind, x2=entry*
.Lq_get:
    cbz x0, 1f
    adrp x9, .Lq_table@PAGE
    add x9, x9, .Lq_table@PAGEOFF
    and x10, x0, #Q_MASK
    add x2, x9, x10, lsl #Q_SLOT_SHIFT
    add x9, x2, #Q_ID_OFF
    ldar x11, [x9]
    cmp x0, x11
    b.ne 1f
    ldr x0, [x2, #Q_PTR_OFF]
    ldr w1, [x2, #Q_KIND_OFF]
    ret
1:
    mov x0, #0
    ret

// .Lq_driver(x0=entry*) -> x0=driver_entry* (listener for server conn/streams, conn for client conn/streams)
.Lq_driver:
    ldr w9, [x0, #Q_KIND_OFF]
    cmp w9, #6
    b.hs 1f
    ret
1:
    ldr x10, [x0, #Q_AUX_OFF]
    cbz x10, 2f
    mov x0, x10
2:
    ret

.Lq_entry_lock:
    add x9, x0, #Q_LOCK_OFF
1:
    mov w10, #1
    swpal w10, w11, [x9]
    cbz w11, 2f
    yield
    b 1b
2:
    ret

.Lq_entry_unlock:
    add x9, x0, #Q_LOCK_OFF
    stlr wzr, [x9]
    ret

.Lq_cstr:
    cbz x0, 2f
    ldr x9, [x0], #8
    cbz x9, 2f
    cmp x9, #4096
    b.hi 2f
    mov x10, x0
1:
    ldrb w11, [x10], #1
    cbz w11, 2f
    subs x9, x9, #1
    b.ne 1b
    ldrb w11, [x10]
    cbnz w11, 2f
    ret
2:
    mov x0, #0
    ret

.Lq_null:
    mov x0, #0
    ret

.Lq_alpn_cb:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x6, x3
    mov w7, w4
    mov x0, x1
    mov x1, x2
    mov x2, x5
    ldrb w3, [x5]
    add w3, w3, #1
    mov x4, x6
    mov w5, w7
    bl Lcall_SSL_select_next_proto
    cmp w0, #1
    mov w9, #2
    csel w0, wzr, w9, eq
    ldp x29, x30, [sp], #16
    ret

.Lq_enable_flag:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    mov w9, #1
    str w9, [sp, #16]
    add x3, sp, #16
    mov w4, #4
    bl _setsockopt
    ldp x29, x30, [sp], #32
    ret

// Wait non-blockingly for QUIC driver state (called with driver LOCKED; returns with driver UNLOCKED).
// .Lq_wait(x0=driver_entry*, x1=rem_ms) -> 0 ok or -60 (-ETIMEDOUT) or -errno
.Lq_wait:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    mov x19, x0                 // driver_entry
    mov x20, x1                 // rem_ms
    ldr x21, [x19, #Q_PTR_OFF]  // driver_ssl

    cbz x20, .Lqw_unlock_tmo
    mov x0, x21
    bl Lcall_SSL_net_read_desired
    mov w22, w0                 // rd
    mov x0, x21
    bl Lcall_SSL_net_write_desired
    // wd in w0 -> save wait event: 2 iff wd && !rd else 1
    mov w9, #1
    mov w10, #2
    cbz w22, 1f
    b 2f
1:
    cbnz w0, 3f
2:
    mov w10, #1
3:
    mov w22, w10                // events (1 or 2)

    mov x0, x21
    add x1, sp, #48             // timeval (16B)
    add x2, sp, #64             // is_inf (4B)
    str xzr, [sp, #48]
    str xzr, [sp, #56]
    mov w9, #1
    str w9, [sp, #64]
    bl Lcall_SSL_get_event_timeout

    ldr w10, [sp, #64]
    cbnz w10, 5f                // is_inf != 0 -> keep rem_ms
    ldr x11, [sp, #48]          // tv_sec (64-bit)
    ldrsw x12, [sp, #56]        // tv_usec (32-bit signed suseconds_t on Darwin)
    mov x13, #1000
    mul x11, x11, x13
    sdiv x12, x12, x13
    add x11, x11, x12
    cmp x11, #1
    mov x12, #1
    csel x11, x12, x11, lt
    cmp x20, #0
    b.lt 41f
    cmp x11, x20
    csel x20, x11, x20, lt
    b 5f
41:
    mov x20, x11
5:
    mov x0, x19
    bl .Lq_entry_unlock

    // Claim poller_busy so only one fiber polls this UDP fd at a time
    add x9, x19, #Q_BUSY_OFF
    mov w10, #1
    swpal w10, w11, [x9]
    cbnz w11, .Lqw_yield

    ldr x0, [x19, #Q_FD_OFF]
    mov x1, x22
    mov x2, x20
    bl _rush_io_wait
    mov x21, x0
    add x9, x19, #Q_BUSY_OFF
    stlr wzr, [x9]
    tbnz x21, #63, .Lqw_err
    mov x0, #0
    b .Lqw_ret

.Lqw_yield:
    mov x0, #1
    bl _rush_io_sleep
    mov x0, #0
    b .Lqw_ret

.Lqw_unlock_tmo:
    mov x0, x19
    bl .Lq_entry_unlock
    mov x0, #-ETIMEDOUT
    b .Lqw_ret
.Lqw_err:
    mov x0, x21
.Lqw_ret:
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #80
    ret

// Compute remaining timeout: returns x0 = rem_ms (>0 or -1) or 0 if expired.
.Lq_rem_ms:
    cmp x0, #0
    b.le 1f
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x1, [sp, #16]
    bl _rush_io_now_ms
    ldr x1, [sp, #16]
    subs x0, x1, x0
    cmp x0, #0
    csel x0, xzr, x0, le
    ldp x29, x30, [sp], #32
    ret
1:
    cmp x0, #0
    csel x0, xzr, x0, eq
    ret

// io_quic_ctx(mode, cert_or_ca, key, alpn) -> handle or -errno
// mode: 0=server, 1=client CA file, 2=client dev insecure, 3=client default trust store
.globl _rush_io_quic_ctx
_rush_io_quic_ctx:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    mov x19, x0                 // mode
    mov x20, x1                 // cert/ca
    mov x21, x2                 // key
    mov x22, #0                 // ctx
    mov x24, #0                 // alpn_buf
    cmp x19, #3
    b.hi .Lqc_bad

    cbz x3, .Lqc_bad
    ldr x9, [x3]                // alpn len
    cbz x9, .Lqc_bad
    cmp x9, #30
    b.hi .Lqc_bad
    mov x0, x3
    str x9, [sp, #64]
    bl .Lq_cstr
    cbz x0, .Lqc_bad
    mov x23, x0                 // alpn cstr
    mov x0, #32
    bl _malloc
    cbz x0, .Lqc_bad
    mov x24, x0
    ldr x9, [sp, #64]
    strb w9, [x24]
    add x0, x24, #1
    mov x1, x23
    mov x2, x9
    bl _memcpy

    bl .Lq_resolve
    cbnz x0, .Lqc_err_free
    bl Lcall_ERR_clear_error
    cbnz x19, 1f
    bl Lcall_OSSL_QUIC_server_method
    b 2f
1:
    bl Lcall_OSSL_QUIC_client_method
2:
    cbz x0, .Lqc_bad
    bl Lcall_SSL_CTX_new
    cbz x0, .Lqc_bad
    mov x22, x0

    cbnz x19, .Lqc_client
    mov x0, x22
    adr x1, .Lq_null
    bl Lcall_SSL_CTX_set_default_passwd_cb
    mov x0, x20
    bl .Lq_cstr
    cbz x0, .Lqc_bad
    mov x1, x0
    mov x0, x22
    bl Lcall_SSL_CTX_use_certificate_chain_file
    cmp w0, #1
    b.ne .Lqc_bad
    mov x0, x21
    bl .Lq_cstr
    cbz x0, .Lqc_bad
    mov x1, x0
    mov x0, x22
    mov w2, #1
    bl Lcall_SSL_CTX_use_PrivateKey_file
    cmp w0, #1
    b.ne .Lqc_bad
    mov x0, x22
    bl Lcall_SSL_CTX_check_private_key
    cmp w0, #1
    b.ne .Lqc_bad
    mov x0, x22
    adrp x1, .Lq_alpn_cb@PAGE
    add x1, x1, .Lq_alpn_cb@PAGEOFF
    mov x2, x24
    bl Lcall_SSL_CTX_set_alpn_select_cb
    b .Lqc_reg

.Lqc_client:
    cmp x19, #2
    b.eq .Lqc_reg
    mov x0, x22
    mov w1, #1                  // SSL_VERIFY_PEER
    mov x2, #0
    bl Lcall_SSL_CTX_set_verify
    cmp x19, #3
    b.eq .Lqc_def
    mov x0, x20
    bl .Lq_cstr
    cbz x0, .Lqc_bad
    mov x1, x0
    mov x0, x22
    mov x2, #0
    bl Lcall_SSL_CTX_load_verify_locations
    b 3f
.Lqc_def:
    mov x0, x22
    bl Lcall_SSL_CTX_set_default_verify_paths
3:
    cmp w0, #1
    b.ne .Lqc_bad

.Lqc_reg:
    mov x0, x22
    mov w1, w19
    mov x2, #-1
    mov x3, x24
    mov w4, #1
    bl .Lq_register
    tbz x0, #63, .Lqc_done
.Lqc_bad:
    mov x0, #-22
.Lqc_err_free:
    str x0, [sp, #64]
    cbz x22, 4f
    mov x0, x22
    bl Lcall_SSL_CTX_free
4:
    cbz x24, 5f
    mov x0, x24
    bl _free
5:
    ldr x0, [sp, #64]
.Lqc_done:
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #80
    ret

// io_quic_listen(ctx, numeric_host, port) -> listener handle or -errno
.globl _rush_io_quic_listen
_rush_io_quic_listen:
    lsr x9, x2, #16
    cbnz x9, .Lql_ret_bad
    stp x29, x30, [sp, #-144]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    str x1, [sp, #120]          // host_str
    rev16 w20, w2               // sin_port

    bl .Lq_get
    cbz x0, .Lql_bad
    cbnz w1, .Lql_bad           // mode must be 0 (server)
    mov x19, x0                 // ctx

    ldr x0, [sp, #120]
    bl .Lq_cstr
    cbz x0, .Lql_bad
    stp xzr, xzr, [sp, #64]     // addrinfo hints
    stp xzr, xzr, [sp, #80]
    stp xzr, xzr, [sp, #96]
    mov w9, #Q_AI_NUMERICHOST
    str w9, [sp, #64]
    mov w9, #Q_SOCK_DGRAM
    str w9, [sp, #72]
    mov w9, #Q_IPPROTO_UDP
    str w9, [sp, #76]
    mov x1, #0
    add x2, sp, #64
    add x3, sp, #112
    bl _getaddrinfo
    mov x23, #-65
    cbnz w0, .Lql_err
    ldr x21, [sp, #112]
.Lql_ai_loop:
    cbz x21, .Lql_free_ai
    ldr w0, [x21, #4]
    cmp w0, #Q_AF_INET
    b.eq 1f
    cmp w0, #Q_AF_INET6
    b.ne .Lql_ai_next
1:
    ldr x24, [x21, #32]
    strh w20, [x24, #2]
    mov w1, #Q_SOCK_DGRAM
    mov w2, #Q_IPPROTO_UDP
    bl _socket
    tbnz w0, #31, .Lql_ai_errno
    mov w22, w0                 // fd
    bl _rush_io_stream_setup
    cbnz x0, .Lql_close_fd
    mov w0, w22
    mov w1, #Q_SOL_SOCKET
    mov w2, #Q_SO_REUSEADDR
    bl .Lq_enable_flag
    cbnz w0, .Lql_fd_errno
    mov w0, w22
    mov x1, x24
    ldr w2, [x21, #16]
    bl _bind
    cbnz w0, .Lql_fd_errno

    mov x0, x19
    mov x1, #0
    bl Lcall_SSL_new_listener
    cbz x0, .Lql_ssl_err
    mov x24, x0                 // listener SSL*
    mov w1, w22
    bl Lcall_SSL_set_fd
    cmp w0, #1
    b.ne .Lql_free_listener
    mov x0, x24
    mov w1, #0
    bl Lcall_SSL_set_blocking_mode
    cmp w0, #1
    b.ne .Lql_free_listener
    mov x0, x24
    bl Lcall_SSL_listen
    cmp w0, #1
    b.ne .Lql_free_listener

    mov x0, x24
    mov w1, #4                  // kind = listener
    mov x2, x22                 // fd
    mov x3, #0
    mov w4, #1                  // owns_fd
    bl .Lq_register
    mov x23, x0
    tbz x23, #63, .Lql_free_ai
    mov x0, x24
    bl Lcall_SSL_free
    mov w0, w22
    bl _close
    b .Lql_free_ai

.Lql_free_listener:
    mov x0, x24
    bl Lcall_SSL_free
.Lql_ssl_err:
    mov x23, #-22
    b .Lql_close_fd2
.Lql_fd_errno:
    bl _rush_io_errno
.Lql_close_fd:
    mov x23, x0
.Lql_close_fd2:
    mov w0, w22
    bl _close
    b .Lql_ai_next
.Lql_ai_errno:
    bl _rush_io_errno
    mov x23, x0
.Lql_ai_next:
    ldr x21, [x21, #40]
    b .Lql_ai_loop
.Lql_free_ai:
    ldr x0, [sp, #112]
    bl _freeaddrinfo
    b .Lql_err
.Lql_bad:
    mov x23, #-22
.Lql_err:
    mov x0, x23
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #144
    ret
.Lql_ret_bad:
    mov x0, #-22
    ret

// io_quic_port(listener) -> port or -errno
.globl _rush_io_quic_port
_rush_io_quic_port:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Lq_get
    cbz x0, 1f
    cmp w1, #4
    b.ne 1f
    ldr x0, [x2, #Q_FD_OFF]
    mov x1, #1
    ldp x29, x30, [sp], #16
    b _rush_io_socket
1:
    mov x0, #-22
    ldp x29, x30, [sp], #16
    ret

// io_quic_accept(listener, timeout_ms) -> conn handle or -errno
.globl _rush_io_quic_accept
_rush_io_quic_accept:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    str x23, [sp, #48]
    mov x19, x1                 // timeout_ms
    bl .Lq_get
    cbz x0, .Lqa_bad
    cmp w1, #4
    b.ne .Lqa_bad
    mov x20, x0                 // listener SSL*
    mov x21, x2                 // listener entry*
    mov x22, #0
    cmp x19, #0
    b.le .Lqa_loop
    bl _rush_io_now_ms
    add x22, x0, x19            // deadline_ms
.Lqa_loop:
    mov x0, x21
    bl .Lq_entry_lock
    mov x0, x20
    bl Lcall_SSL_handle_events
    mov x0, x20
    mov x1, #1                  // SSL_ACCEPT_CONNECTION_NO_BLOCK
    bl Lcall_SSL_accept_connection
    cbnz x0, .Lqa_got
    mov x0, x19
    mov x1, x22
    bl .Lq_rem_ms
    mov x1, x0
    mov x0, x21
    bl .Lq_wait
    cbz x0, .Lqa_loop
    b .Lqa_done
.Lqa_got:
    mov x23, x0                 // conn SSL*
    mov w1, #0
    bl Lcall_SSL_set_blocking_mode
    mov x0, x23
    mov w1, #0                  // SSL_DEFAULT_STREAM_MODE_NONE
    bl Lcall_SSL_set_default_stream_mode
    b .Lqa_hs_in
.Lqa_hs_loop:
    mov x0, x21
    bl .Lq_entry_lock
.Lqa_hs_in:
    bl Lcall_ERR_clear_error
    mov x0, x20
    bl Lcall_SSL_handle_events
    mov x0, x23
    bl Lcall_SSL_do_handshake
    cmp w0, #1
    b.eq .Lqa_hs_done
    mov w1, w0
    mov x0, x23
    bl Lcall_SSL_get_error
    cmp w0, #2
    b.eq .Lqa_hs_wait
    cmp w0, #3
    b.eq .Lqa_hs_wait
    mov x0, x21
    bl .Lq_entry_unlock
    mov x0, #-71
    b .Lqa_hs_free
.Lqa_hs_wait:
    mov x0, x19
    mov x1, x22
    bl .Lq_rem_ms
    mov x1, x0
    mov x0, x21
    bl .Lq_wait
    cbz x0, .Lqa_hs_loop
.Lqa_hs_free:
    str x0, [sp, #56]
    mov x0, x23
    bl Lcall_SSL_free
    ldr x0, [sp, #56]
    b .Lqa_done
.Lqa_hs_done:
    mov x0, x21
    bl .Lq_entry_unlock
    mov x0, x23
    mov w1, #6                  // server conn
    ldr x2, [x21, #Q_FD_OFF]
    mov x3, x21                 // aux = listener_entry*
    mov w4, #0                  // owns_fd = 0
    bl .Lq_register
    tbnz x0, #63, .Lqa_reg_err
    b .Lqa_done
.Lqa_reg_err:
    str x0, [sp, #56]
    mov x0, x23
    bl Lcall_SSL_free
    ldr x0, [sp, #56]
    b .Lqa_done
.Lqa_bad:
    mov x0, #-22
.Lqa_done:
    ldr x23, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// io_quic_dial(ctx, host, port, timeout_ms) -> conn handle or -errno
.globl _rush_io_quic_dial
_rush_io_quic_dial:
    cbz x2, .Lqd_ret_bad
    lsr x9, x2, #16
    cbnz x9, .Lqd_ret_bad
    stp x29, x30, [sp, #-192]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    stp x25, x26, [sp, #64]
    stp x27, x28, [sp, #80]
    str x1, [sp, #168]          // host_str
    str x3, [sp, #176]          // timeout_ms
    rev16 w20, w2               // sin_port

    bl .Lq_get
    cbz x0, .Lqd_bad
    cbz w1, .Lqd_bad            // ctx must be client mode 1..3
    cmp w1, #4
    b.hs .Lqd_bad
    mov x19, x0                 // ctx
    ldr x25, [x2, #Q_AUX_OFF]   // alpn wire buf

    ldr x0, [sp, #168]
    bl .Lq_cstr
    cbz x0, .Lqd_bad
    mov x26, x0                 // host cstr
    stp xzr, xzr, [sp, #96]
    stp xzr, xzr, [sp, #112]
    stp xzr, xzr, [sp, #128]
    mov w9, #Q_SOCK_DGRAM
    str w9, [sp, #104]
    mov w9, #Q_IPPROTO_UDP
    str w9, [sp, #108]
    mov x1, #0
    add x2, sp, #96
    add x3, sp, #144
    bl _getaddrinfo
    mov x23, #-65
    cbnz w0, .Lqd_err
    ldr x21, [sp, #144]
.Lqd_ai_loop:
    cbz x21, .Lqd_free_ai
    ldr w0, [x21, #4]
    cmp w0, #Q_AF_INET
    b.eq 1f
    cmp w0, #Q_AF_INET6
    b.ne .Lqd_ai_next
1:
    ldr x24, [x21, #32]
    strh w20, [x24, #2]
    mov w1, #Q_SOCK_DGRAM
    mov w2, #Q_IPPROTO_UDP
    bl _socket
    tbnz w0, #31, .Lqd_ai_errno
    mov w22, w0                 // fd
    bl _rush_io_stream_setup
    cbnz x0, .Lqd_close_fd
    mov w0, w22
    mov x1, x24
    ldr w2, [x21, #16]
    bl _connect
    cbz w0, .Lqd_sock_ok
    bl _rush_io_errno
    cmn x0, #EINPROGRESS
    b.ne .Lqd_close_fd
.Lqd_sock_ok:
    mov x0, x19
    bl Lcall_SSL_new
    cbz x0, .Lqd_ssl_err
    mov x27, x0                 // conn SSL*
    mov w1, w22
    bl Lcall_SSL_set_fd
    cmp w0, #1
    b.ne .Lqd_free_conn
    mov x0, x27
    mov w1, #0
    bl Lcall_SSL_set_blocking_mode
    cmp w0, #1
    b.ne .Lqd_free_conn
    mov x0, x27
    mov w1, #0
    bl Lcall_SSL_set_default_stream_mode
    cmp w0, #1
    b.ne .Lqd_free_conn
    cbz x25, 2f
    mov x0, x27
    mov x1, x25
    ldrb w2, [x25]
    add w2, w2, #1
    bl Lcall_SSL_set_alpn_protos
    cbnz w0, .Lqd_free_conn
2:
    // SNI & hostname / IP verification matching tls.S
    mov w0, #Q_AF_INET
    mov x1, x26
    add x2, sp, #152
    bl _inet_pton
    cmp w0, #1
    b.eq 3f
    mov w0, #Q_AF_INET6
    mov x1, x26
    add x2, sp, #152
    bl _inet_pton
    cmp w0, #1
    b.eq 3f
    mov x0, x27
    mov w1, #55                 // SSL_CTRL_SET_TLSEXT_HOSTNAME
    mov x2, #0
    mov x3, x26
    bl Lcall_SSL_ctrl
    cmp x0, #1
    b.ne .Lqd_free_conn
    mov x0, x27
    mov x1, x26
    bl Lcall_SSL_set1_host
    b 4f
3:
    mov x0, x27
    bl Lcall_SSL_get0_param
    cbz x0, .Lqd_free_conn
    mov x1, x26
    bl Lcall_X509_VERIFY_PARAM_set1_ip_asc
4:
    cmp w0, #1
    b.ne .Lqd_free_conn

    mov x0, x27
    mov w1, #5                  // client conn
    mov x2, x22                 // fd
    mov x3, #0
    mov w4, #1                  // owns_fd = 1
    bl .Lq_register
    tbz x0, #63, .Lqd_hs_start
    mov x23, x0
    b .Lqd_free_conn

.Lqd_hs_start:
    mov x23, x0                 // handle
    mov x28, x1                 // entry*
    ldr x0, [sp, #144]
    bl _freeaddrinfo

    ldr x19, [sp, #176]         // timeout_ms
    mov x20, #0
    cmp x19, #0
    b.le .Lqd_hs_loop
    bl _rush_io_now_ms
    add x20, x0, x19
.Lqd_hs_loop:
    mov x0, x28
    bl .Lq_entry_lock
    bl Lcall_ERR_clear_error
    mov x0, x27
    bl Lcall_SSL_handle_events
    mov x0, x27
    bl Lcall_SSL_do_handshake
    cmp w0, #1
    b.eq .Lqd_hs_ok
    mov w1, w0
    mov x0, x27
    bl Lcall_SSL_get_error
    cmp w0, #2
    b.eq .Lqd_hs_wait
    cmp w0, #3
    b.eq .Lqd_hs_wait
    mov x0, x28
    bl .Lq_entry_unlock
    mov x24, #-71
    b .Lqd_hs_fail
.Lqd_hs_wait:
    mov x0, x19
    mov x1, x20
    bl .Lq_rem_ms
    mov x1, x0
    mov x0, x28
    bl .Lq_wait
    cbz x0, .Lqd_hs_loop
    mov x24, x0
.Lqd_hs_fail:
    mov x0, x23
    bl _rush_io_quic_close
    mov x23, x24
    b .Lqd_err
.Lqd_hs_ok:
    mov x0, x28
    bl .Lq_entry_unlock
    b .Lqd_err

.Lqd_free_conn:
    mov x0, x27
    bl Lcall_SSL_free
.Lqd_ssl_err:
    mov x23, #-22
    b .Lqd_close_fd2
.Lqd_close_fd:
    mov x23, x0
.Lqd_close_fd2:
    mov w0, w22
    bl _close
    b .Lqd_ai_next
.Lqd_ai_errno:
    bl _rush_io_errno
    mov x23, x0
.Lqd_ai_next:
    ldr x21, [x21, #40]
    b .Lqd_ai_loop
.Lqd_free_ai:
    ldr x0, [sp, #144]
    bl _freeaddrinfo
    b .Lqd_err
.Lqd_bad:
    mov x23, #-22
.Lqd_err:
    mov x0, x23
    ldp x27, x28, [sp, #80]
    ldp x25, x26, [sp, #64]
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #192
    ret
.Lqd_ret_bad:
    mov x0, #-22
    ret

// io_quic_stream(conn, uni) -> stream handle or -errno
.globl _rush_io_quic_stream
_rush_io_quic_stream:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    cmp x1, #1
    b.hi .Lqs_bad
    mov w19, w1                 // uni
    bl .Lq_get
    cbz x0, .Lqs_bad
    cmp w1, #5
    b.eq 1f
    cmp w1, #6
    b.ne .Lqs_bad
1:
    mov x20, x0                 // conn SSL*
    mov x21, x2                 // conn entry*
    mov x0, x21
    bl .Lq_driver
    mov x22, x0                 // driver entry*
    bl .Lq_entry_lock
    mov x0, x20
    bl Lcall_SSL_handle_events
    mov x0, x20
    mov w1, w19                 // SSL_STREAM_FLAG_UNI = 1
    bl Lcall_SSL_new_stream
    mov x19, x0
    mov x0, x22
    bl .Lq_entry_unlock
    cbz x19, .Lqs_bad
    mov x0, x19
    mov w1, #7                  // stream
    ldr x2, [x22, #Q_FD_OFF]
    mov x3, x22                 // aux = driver_entry*
    mov w4, #0                  // owns_fd = 0
    bl .Lq_register
    tbnz x0, #63, .Lqs_reg_err
    b .Lqs_done
.Lqs_reg_err:
    str x0, [sp, #48]
    mov x0, x19
    bl Lcall_SSL_free
    ldr x0, [sp, #48]
    b .Lqs_done
.Lqs_bad:
    mov x0, #-22
.Lqs_done:
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// io_quic_accept_stream(conn, timeout_ms) -> stream handle or -errno
.globl _rush_io_quic_accept_stream
_rush_io_quic_accept_stream:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    str x23, [sp, #48]
    mov x19, x1                 // timeout_ms
    bl .Lq_get
    cbz x0, .Lqas_bad
    cmp w1, #5
    b.eq 1f
    cmp w1, #6
    b.ne .Lqas_bad
1:
    mov x20, x0                 // conn SSL*
    mov x0, x2
    bl .Lq_driver
    mov x21, x0                 // driver_entry*
    mov x22, #0
    cmp x19, #0
    b.le .Lqas_loop
    bl _rush_io_now_ms
    add x22, x0, x19
.Lqas_loop:
    mov x0, x21
    bl .Lq_entry_lock
    ldr x0, [x21, #Q_PTR_OFF]
    bl Lcall_SSL_handle_events
    mov x0, x20
    mov x1, #1                  // SSL_ACCEPT_STREAM_NO_BLOCK
    bl Lcall_SSL_accept_stream
    cbnz x0, .Lqas_got
    mov x0, x19
    mov x1, x22
    bl .Lq_rem_ms
    mov x1, x0
    mov x0, x21
    bl .Lq_wait
    cbz x0, .Lqas_loop
    b .Lqas_done
.Lqas_got:
    mov x23, x0
    mov x0, x21
    bl .Lq_entry_unlock
    mov x0, x23
    mov w1, #7                  // stream
    ldr x2, [x21, #Q_FD_OFF]
    mov x3, x21                 // aux = driver_entry*
    mov w4, #0
    bl .Lq_register
    tbnz x0, #63, .Lqas_reg_err
    b .Lqas_done
.Lqas_reg_err:
    str x0, [sp, #56]
    mov x0, x23
    bl Lcall_SSL_free
    ldr x0, [sp, #56]
    b .Lqas_done
.Lqas_bad:
    mov x0, #-22
.Lqas_done:
    ldr x23, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// io_quic_read(stream, buf, off, len, timeout_ms) -> bytes read, 0 on FIN, or -errno
.globl _rush_io_quic_read
_rush_io_quic_read:
    cbz x1, .Lqrd_ret_bad
    ldr x9, [x1, #BUF_ES_OFF]
    cmp x9, #1
    b.ne .Lqrd_ret_bad
    ldr x9, [x1, #BUF_LEN_OFF]
    subs x9, x9, x2
    b.lo .Lqrd_ret_bad
    cmp x3, x9
    b.hi .Lqrd_ret_bad
    cbz x3, .Lqrd_ret_bad
    lsr x9, x3, #31
    cbnz x9, .Lqrd_ret_bad

    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    str x25, [sp, #64]
    ldr x9, [x1, #BUF_DATA_OFF]
    add x21, x9, x2             // dst ptr
    mov x22, x3                 // len
    mov x23, x4                 // timeout_ms

    bl .Lq_get
    cbz x0, .Lqrd_bad
    cmp w1, #7
    b.ne .Lqrd_bad
    mov x19, x0                 // stream SSL*
    mov x0, x2
    bl .Lq_driver
    mov x20, x0                 // driver_entry*

    mov x24, #0
    cmp x23, #0
    b.le .Lqrd_loop
    bl _rush_io_now_ms
    add x24, x0, x23
.Lqrd_loop:
    mov x0, x20
    bl .Lq_entry_lock
    bl Lcall_ERR_clear_error
    ldr x0, [x20, #Q_PTR_OFF]
    bl Lcall_SSL_handle_events
    mov x0, x19
    mov x1, x21
    mov w2, w22
    bl Lcall_SSL_read
    cmp w0, #0
    b.gt .Lqrd_ok
    mov w1, w0
    mov x0, x19
    bl Lcall_SSL_get_error
    cmp w0, #6                  // SSL_ERROR_ZERO_RETURN
    b.eq .Lqrd_eof
    cmp w0, #2                  // WANT_READ
    b.eq .Lqrd_wait
    cmp w0, #3                  // WANT_WRITE
    b.eq .Lqrd_wait
    mov x25, #-71
    mov x0, x20
    bl .Lq_entry_unlock
    mov x0, x25
    b .Lqrd_done
.Lqrd_wait:
    mov x0, x23
    mov x1, x24
    bl .Lq_rem_ms
    mov x1, x0
    mov x0, x20
    bl .Lq_wait
    cbz x0, .Lqrd_loop
    b .Lqrd_done
.Lqrd_eof:
    mov x25, #0
    b .Lqrd_unlock_ret
.Lqrd_ok:
    sxtw x25, w0
.Lqrd_unlock_ret:
    mov x0, x20
    bl .Lq_entry_unlock
    mov x0, x25
    b .Lqrd_done
.Lqrd_bad:
    mov x0, #-22
.Lqrd_done:
    ldr x25, [sp, #64]
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #80
    ret
.Lqrd_ret_bad:
    mov x0, #-22
    ret

// io_quic_write(stream, buf, off, len, fin, timeout_ms) -> bytes written or -errno
.globl _rush_io_quic_write
_rush_io_quic_write:
    cbz x1, .Lqwr_ret_bad
    ldr x9, [x1, #BUF_ES_OFF]
    cmp x9, #1
    b.ne .Lqwr_ret_bad
    ldr x9, [x1, #BUF_LEN_OFF]
    subs x9, x9, x2
    b.lo .Lqwr_ret_bad
    cmp x3, x9
    b.hi .Lqwr_ret_bad
    lsr x9, x3, #31
    cbnz x9, .Lqwr_ret_bad

    stp x29, x30, [sp, #-96]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    stp x25, x26, [sp, #64]
    str x27, [sp, #80]
    ldr x9, [x1, #BUF_DATA_OFF]
    add x21, x9, x2             // src ptr
    mov x22, x3                 // len
    mov w27, w4                 // fin
    mov x23, x5                 // timeout_ms

    bl .Lq_get
    cbz x0, .Lqwr_bad
    cmp w1, #7
    b.ne .Lqwr_bad
    mov x19, x0                 // stream SSL*
    mov x0, x2
    bl .Lq_driver
    mov x20, x0                 // driver_entry*

    mov x24, #0                 // deadline_ms
    mov x25, #0                 // sent
    cmp x23, #0
    b.le .Lqwr_loop
    bl _rush_io_now_ms
    add x24, x0, x23
.Lqwr_loop:
    cmp x25, x22
    b.hs .Lqwr_conclude
    mov x0, x20
    bl .Lq_entry_lock
    bl Lcall_ERR_clear_error
    ldr x0, [x20, #Q_PTR_OFF]
    bl Lcall_SSL_handle_events
    mov x0, x19
    add x1, x21, x25
    sub w2, w22, w25
    bl Lcall_SSL_write
    cmp w0, #0
    b.gt .Lqwr_adv
    mov w1, w0
    mov x0, x19
    bl Lcall_SSL_get_error
    cmp w0, #2
    b.eq .Lqwr_wait
    cmp w0, #3
    b.eq .Lqwr_wait
    mov x0, x20
    bl .Lq_entry_unlock
    mov x0, #-71
    b .Lqwr_done
.Lqwr_wait:
    mov x0, x23
    mov x1, x24
    bl .Lq_rem_ms
    mov x1, x0
    mov x0, x20
    bl .Lq_wait
    cbz x0, .Lqwr_loop
    b .Lqwr_done
.Lqwr_adv:
    sxtw x9, w0
    add x25, x25, x9
    mov x0, x20
    bl .Lq_entry_unlock
    b .Lqwr_loop

.Lqwr_conclude:
    cbz w27, .Lqwr_ok
    mov x0, x20
    bl .Lq_entry_lock
    mov x0, x19
    mov w1, #0
    bl Lcall_SSL_stream_conclude
    cbz w0, .Lqwr_conclude_err
    ldr x0, [x20, #Q_PTR_OFF]
    bl Lcall_SSL_handle_events
    mov x0, x20
    bl .Lq_entry_unlock
.Lqwr_ok:
    mov x0, x25
    b .Lqwr_done
.Lqwr_conclude_err:
    mov x0, x20
    bl .Lq_entry_unlock
    mov x0, #-5
    b .Lqwr_done
.Lqwr_bad:
    mov x0, #-22
.Lqwr_done:
    ldr x27, [sp, #80]
    ldp x25, x26, [sp, #64]
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #96
    ret
.Lqwr_ret_bad:
    mov x0, #-22
    ret

// io_quic_close(handle) -> 0 or -22
.globl _rush_io_quic_close
_rush_io_quic_close:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    mov x19, x0
    bl .Lq_tbl_lock
    mov x0, x19
    bl .Lq_get
    cbz x0, .Lqc_notfound
    mov x19, x0                 // ssl_or_ctx
    mov w20, w1                 // kind
    ldr x21, [x2, #Q_FD_OFF]
    ldr x22, [x2, #Q_AUX_OFF]
    ldr w9, [x2, #Q_OWNFD_OFF]
    str w9, [sp, #48]
    add x9, x2, #Q_ID_OFF
    stlr xzr, [x9]
    str xzr, [x2, #Q_PTR_OFF]
    str wzr, [x2, #Q_KIND_OFF]
    bl .Lq_tbl_unlock

    cmp w20, #4
    b.hs .Lqc_ssl
    cbz x22, 1f
    mov x0, x22
    bl _free
1:
    mov x0, x19
    bl Lcall_SSL_CTX_free
    b .Lqc_ok
.Lqc_ssl:
    mov x0, x19
    bl Lcall_SSL_free
    ldr w9, [sp, #48]
    cbz w9, .Lqc_ok
    tbnz x21, #63, .Lqc_ok
    mov x0, x21
    bl _close
.Lqc_ok:
    mov x0, #0
    b .Lqc_end
.Lqc_notfound:
    bl .Lq_tbl_unlock
    mov x0, #-22
.Lqc_end:
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

