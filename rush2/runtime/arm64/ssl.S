// OpenSSL 3 loaded on demand for client and server TLS connections (std/net.rush).
// Blocking calls run inside rt_block_begin/rt_block_end so other tasks continue on the pool.
#include "sys.inc"

TEXTS
Lenv:
    .asciz "RUSH_SSL_DYLIB"
Lpaths:
#ifdef __ELF__
    .asciz "libssl.so.3"
    .asciz "libssl.so"
#else
    .asciz "/opt/homebrew/opt/openssl@3/lib/libssl.3.dylib"
    .asciz "/usr/local/opt/openssl@3/lib/libssl.3.dylib"
    .asciz "libssl.3.dylib"
#endif
    .byte 0

// Each entry: gives (0 = 32-bit signed, 1 = 64-bit/pointer), then C symbol name
CONSTANTS
Lnames:
.set count, 0
.macro NAME gives, text
.byte \gives
.asciz "\text"
.set count, count + 1
.endm
NAME 1, "TLS_server_method"                 // 0
NAME 1, "TLS_client_method"                 // 1
NAME 1, "SSL_CTX_new"                       // 2
NAME 1, "SSL_CTX_ctrl"                      // 3
NAME 0, "SSL_CTX_use_certificate_chain_file"// 4
NAME 0, "SSL_CTX_use_PrivateKey_file"       // 5
NAME 0, "SSL_CTX_check_private_key"         // 6
NAME 0, "SSL_CTX_set_verify"                // 7
NAME 0, "SSL_CTX_load_verify_locations"     // 8
NAME 0, "SSL_CTX_set_default_verify_paths"  // 9
NAME 0, "SSL_CTX_free"                      // 10
NAME 1, "SSL_new"                           // 11
NAME 1, "SSL_ctrl"                          // 12
NAME 0, "SSL_set_fd"                        // 13
NAME 0, "SSL_set1_host"                     // 14
NAME 1, "SSL_get0_param"                    // 15
NAME 0, "X509_VERIFY_PARAM_set1_ip_asc"     // 16
NAME 0, "SSL_set_accept_state"              // 17
NAME 0, "SSL_set_connect_state"             // 18
NAME 0, "SSL_do_handshake"                  // 19
NAME 0, "SSL_read"                          // 20
NAME 0, "SSL_write"                         // 21
NAME 0, "SSL_pending"                       // 22
NAME 0, "SSL_shutdown"                      // 23
NAME 0, "SSL_get_error"                     // 24
NAME 0, "SSL_free"                          // 25
NAME 0, "ERR_clear_error"                   // 26
.set FUNCTIONS, count

#define SSL_CTX_FREE 10
#define SSL_CTRL 12
#define SSL_READ 20
#define SSL_WRITE 21
#define SSL_SHUTDOWN 23
#define SSL_FREE 25
#define SSL_ERR_CLEAR 26
#define SSL_CTRL_SET_TLSEXT_HOSTNAME 55
#define RTLD_NOW_FLAG 2

#ifdef __ELF__
#define ANY_LIB 0
#else
#define ANY_LIB -2
#endif

ZEROS _rt__ssl_calls, FUNCTIONS * 16, 3     // fn_ptr, gives
ZEROS _rt__ssl_lock, 16, 3                  // lock; word at +4: 1 = loaded

// rt_ssl_load() -> 0 or minus ERR_TLS
FUNC rt_ssl_load
    ENTER_6
    ADDRESS x19, _rt__ssl_lock
    mov x0, x19
    bl _os_unfair_lock_lock
    ldr w20, [x19, #4]
    cbnz w20, 8f
    mov x24, #0
    ADDRESS x0, Lenv
    bl _getenv
    cbz x0, 2f
    ldrb w9, [x0]
    cbz w9, 2f
    mov x1, #RTLD_NOW_FLAG
    bl _dlopen
    mov x24, x0
    cbnz x24, 4f
2:  ADDRESS x21, Lpaths
3:  ldrb w9, [x21]
    cbz w9, 8f
    mov x0, x21
    mov x1, #RTLD_NOW_FLAG
    bl _dlopen
    mov x24, x0
    cbnz x24, 4f
    mov x0, x21
    bl _strlen
    add x21, x21, x0
    add x21, x21, #1
    b 3b
4:  ADDRESS x21, Lnames
    ADDRESS x22, _rt__ssl_calls
    mov w23, #0
5:  mov x0, x24
    add x1, x21, #1
    bl _dlsym
    cbnz x0, 6f
    mov x0, #ANY_LIB
    add x1, x21, #1
    bl _dlsym
    cbz x0, 7f
6:  ldrb w9, [x21], #1
    stp x0, x9, [x22], #16
    mov x0, x21
    bl _strlen
    add x21, x21, x0
    add x21, x21, #1
    add w23, w23, #1
    cmp w23, #FUNCTIONS
    b.lo 5b
    mov w20, #1
    str w20, [x19, #4]
    b 8f
7:  mov w20, #0
8:  mov x0, x19
    bl _os_unfair_lock_unlock
    mov x9, #-ERR_TLS
    cmp w20, #0
    csel x0, xzr, x9, ne
    LEAVE_6
    ret

// rt_ssl(function, a, b, c, d) -> result
FUNC rt_ssl
    ENTER_10
    cmp x0, #FUNCTIONS
    b.hs 9f
    ADDRESS x9, _rt__ssl_calls
    add x9, x9, x0, lsl #4
    ldp x19, x20, [x9]
    cbz x19, 9f
    mov x21, x1
    mov x22, x2
    mov x23, x3
    mov x24, x4
    bl _rt_block_begin
    mov x0, x21
    mov x1, x22
    mov x2, x23
    mov x3, x24
    blr x19
    sxtw x9, w0
    cmp x20, #1
    csel x19, x9, x0, lo
    bl _rt_block_end
    mov x0, x19
    LEAVE_10
    ret
9:  mov x0, #-EINVAL
    LEAVE_10
    ret

// rt_ssl_cstr(function, a0, cstr_ptr, a2) -> rt_ssl(function, a0, cstr_ptr, a2, 0)
FUNC rt_ssl_cstr
    mov x4, #0
    b _rt_ssl

// rt_ssl_sni(ssl, host_cstr) -> SSL_ctrl(ssl, SSL_CTRL_SET_TLSEXT_HOSTNAME, 0, host_cstr)
FUNC rt_ssl_sni
    mov x4, x1
    mov x3, #0
    mov x2, #SSL_CTRL_SET_TLSEXT_HOSTNAME
    mov x1, x0
    mov x0, #SSL_CTRL
    b _rt_ssl

// rt_ssl_read(ssl, to_ptr, n) -> SSL_read(ssl, to_ptr, n)
FUNC rt_ssl_read
    mov x3, x2
    mov x2, x1
    mov x1, x0
    mov x4, #0
    mov x0, #SSL_READ
    b _rt_ssl

// rt_ssl_write(ssl, from_ptr, n) -> SSL_write(ssl, from_ptr, n)
FUNC rt_ssl_write
    mov x3, x2
    mov x2, x1
    mov x1, x0
    mov x4, #0
    mov x0, #SSL_WRITE
    b _rt_ssl

// rt_ssl_wait(fd, want_write, deadline) -> READY_* bits or minus error
FUNC rt_ssl_wait
    cmp x1, #0
    mov x9, #READY_READ
    mov x10, #READY_WRITE
    csel x1, x10, x9, ne
    b _rt__wait_fd

// rt_ssl_free_ssl(ssl) -> 0
FUNC rt_ssl_free_ssl
    ENTER_6
    mov x19, x0
    cbz x19, 1f
    mov x0, #SSL_ERR_CLEAR
    mov x1, #0
    mov x2, #0
    mov x3, #0
    mov x4, #0
    bl _rt_ssl
    mov x0, #SSL_SHUTDOWN
    mov x1, x19
    mov x2, #0
    mov x3, #0
    mov x4, #0
    bl _rt_ssl
    mov x0, #SSL_FREE
    mov x1, x19
    mov x2, #0
    mov x3, #0
    mov x4, #0
    bl _rt_ssl
1:  mov x0, #0
    LEAVE_6
    ret

// rt_ssl_free_ctx(ctx) -> 0
FUNC rt_ssl_free_ctx
    ENTER_6
    cbz x0, 1f
    mov x1, x0
    mov x0, #SSL_CTX_FREE
    mov x2, #0
    mov x3, #0
    mov x4, #0
    bl _rt_ssl
1:  mov x0, #0
    LEAVE_6
    ret
