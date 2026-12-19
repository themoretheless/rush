// Nonblocking TCP for trusted --io applications (Darwin arm64).
// The caller owns the poll loop, deadlines, limits, and protocol state.
#include "defs.inc"
#define SOL_SOCKET 0xffff
#define SO_REUSEADDR 4
#define SO_ERROR 0x1007
#define TCP_NODELAY 1
#define IPPROTO_TCP 6
#define AI_NUMERICHOST 4
#define SOCK_STREAM 1

.text
.p2align 2
.Lbad_socket:
    mov x0, #-22
    ret

// io_ip_bytes(host, dst) -> 4 or 16 bytes in network order, or -EINVAL.
// No resolver. Accept only complete numeric literals, including mapped IPv6.
.globl _rush_io_ip_bytes
_rush_io_ip_bytes:
    cbz x0, .Lbad_socket
    cbz x1, .Lbad_socket
    ldr x9, [x1, #BUF_ES_OFF]
    cmp x9, #1
    b.ne .Lbad_socket
    ldr x9, [x1, #BUF_LEN_OFF]
    cmp x9, #16
    b.lo .Lbad_socket
    ldr x9, [x0], #8
    cbz x9, .Lbad_socket
    cmp x9, #45
    b.hi .Lbad_socket
    mov x10, #0
1:
    ldrb w11, [x0, x10]
    cbz w11, .Lbad_socket
    add x10, x10, #1
    cmp x10, x9
    b.lo 1b
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    ldr x2, [x1, #BUF_DATA_OFF]
    mov x1, x0
    stp x1, x2, [sp, #16]
    mov w0, #2                     // AF_INET
    bl _inet_pton
    cmp w0, #1
    mov x0, #4
    b.eq 2f
    ldp x1, x2, [sp, #16]
    mov w0, #30                    // AF_INET6
    bl _inet_pton
    cmp w0, #1
    mov x9, #16
    mov x0, #-22
    csel x0, x9, x0, eq
2:
    ldp x29, x30, [sp], #32
    ret

// io_listen(numeric_host, port, backlog) -> fd. No name resolution for
// listeners. In particular a loopback bind cannot be redirected by DNS.
.globl _rush_io_listen
_rush_io_listen:
    cbz x2, .Lbad_socket
    cmp x2, #4096
    b.hi .Lbad_socket
    b .Laddr

// io_dial(host, port) -> fd. Poll for writability then inspect SO_ERROR.
.globl _rush_io_dial
_rush_io_dial:
    cbz x1, .Lbad_socket
    mov x2, #0
.Laddr:
    cbz x0, .Lbad_socket
    ldr x9, [x0], #8
    cbz x9, .Lbad_socket
    cmp x9, #1024
    b.hi .Lbad_socket
    lsr x10, x1, #16
    cbnz x10, .Lbad_socket
    mov x10, x0
1:
    ldrb w11, [x10], #1
    cbz w11, .Lbad_socket
    subs x9, x9, #1
    b.ne 1b
    stp x29, x30, [sp, #-144]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    mov w19, w2
    rev16 w20, w1
    stp xzr, xzr, [sp, #64]         // struct addrinfo hints
    stp xzr, xzr, [sp, #80]
    stp xzr, xzr, [sp, #96]
    mov w10, #AI_NUMERICHOST
    cmp w19, #0
    csel w10, wzr, w10, eq
    str w10, [sp, #64]
    mov w10, #SOCK_STREAM
    str w10, [sp, #72]
    mov w10, #IPPROTO_TCP
    str w10, [sp, #76]
    mov x1, #0
    add x2, sp, #64
    add x3, sp, #112
    bl _getaddrinfo
    mov x23, #-65                   // EHOSTUNREACH
    cbnz w0, .Laddr_done
    ldr x21, [sp, #112]
.Laddr_next:
    cbz x21, .Laddr_free
    ldr w0, [x21, #4]              // ai_family
    cmp w0, #2                      // AF_INET
    b.eq 1f
    cmp w0, #30                     // AF_INET6
    b.ne .Laddr_advance
1:
    ldr x24, [x21, #32]            // ai_addr
    strh w20, [x24, #2]
    mov w1, #SOCK_STREAM
    mov w2, #IPPROTO_TCP
    bl _socket
    tbnz w0, #31, .Laddr_errno
    mov w22, w0
    bl _rush_io_stream_setup
    cbnz x0, .Laddr_close
    cbz w19, .Laddr_connect
    mov w0, w22
    mov w1, #SOL_SOCKET
    mov w2, #SO_REUSEADDR
    bl .Lenable_flag
    cbnz w0, .Laddr_failed
    mov w0, w22
    mov x1, x24
    ldr w2, [x21, #16]
    bl _bind
    cbnz w0, .Laddr_failed
    mov w0, w22
    mov w1, w19
    bl _listen
    cbnz w0, .Laddr_failed
    b .Laddr_ok
.Laddr_connect:
    mov w0, w22
    mov w1, #IPPROTO_TCP
    mov w2, #TCP_NODELAY
    bl .Lenable_flag
    cbnz w0, .Laddr_failed
    mov w0, w22
    mov x1, x24
    ldr w2, [x21, #16]
    bl _connect
    cbz w0, .Laddr_ok
    bl _rush_io_errno
    cmn x0, #EINPROGRESS
    b.ne .Laddr_close
.Laddr_ok:
    mov w23, w22
    b .Laddr_free
.Laddr_failed:
    bl _rush_io_errno
.Laddr_close:
    mov x23, x0
    mov w0, w22
    bl _close
    b .Laddr_advance
.Laddr_errno:
    bl _rush_io_errno
    mov x23, x0
.Laddr_advance:
    ldr x21, [x21, #40]
    b .Laddr_next
.Laddr_free:
    ldr x0, [sp, #112]
    bl _freeaddrinfo
.Laddr_done:
    mov x0, x23
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #144
    ret

.Lenable_flag:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    mov w9, #1
    str w9, [sp, #16]
    add x3, sp, #16
    mov w4, #4
    bl _setsockopt
    ldp x29, x30, [sp], #32
    ret

.globl _rush_io_accept
_rush_io_accept:
    lsr x9, x0, #31
    cbnz x9, .Lbad_socket
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str w0, [sp, #16]
.Laccept_retry:
    ldr w0, [sp, #16]
    mov x1, #0
    mov x2, #0
    bl _accept
    tbnz w0, #31, .Laccept_error
    str w0, [sp, #16]
    bl _rush_io_stream_setup
    cbnz x0, .Laccept_close
    ldr w0, [sp, #16]
    mov w1, #IPPROTO_TCP
    mov w2, #TCP_NODELAY
    bl .Lenable_flag
    cbnz w0, .Laccept_setup_error
    ldr w0, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
.Laccept_error:
    bl _rush_io_errno
    cmn x0, #4
    b.eq .Laccept_retry
    ldp x29, x30, [sp], #32
    ret
.Laccept_setup_error:
    bl _rush_io_errno
.Laccept_close:
    str x0, [sp, #24]
    ldr w0, [sp, #16]
    bl _close
    ldr x0, [sp, #24]
    ldp x29, x30, [sp], #32
    ret

// io_socket(fd, 0=SO_ERROR as negative errno, 1=local port)
.globl _rush_io_socket
_rush_io_socket:
    lsr x9, x0, #31
    cbnz x9, .Lbad_socket
    cmp x1, #1
    b.hi .Lbad_socket
    stp x29, x30, [sp, #-160]!
    mov x29, sp
    cbnz x1, .Lport
    mov w1, #SOL_SOCKET
    mov w2, #SO_ERROR
    add x3, sp, #16
    add x4, sp, #20
    mov w9, #4
    str w9, [x4]
    bl _getsockopt
    cbnz w0, .Lopt_errno
    ldr w0, [sp, #16]
    neg x0, x0
    ldp x29, x30, [sp], #160
    ret
.Lport:
    add x1, sp, #32
    add x2, sp, #16
    mov w9, #128
    str w9, [x2]
    bl _getsockname
    cbnz w0, .Lopt_errno
    ldr w9, [sp, #16]
    cmp w9, #4
    b.lo .Lport_bad
    ldrb w10, [sp, #33]
    cmp w10, #2                     // AF_INET
    b.eq 1f
    cmp w10, #30                    // AF_INET6
    b.ne .Lport_bad
1:
    ldrh w0, [sp, #34]
    rev16 w0, w0
    ldp x29, x30, [sp], #160
    ret
.Lport_bad:
    ldp x29, x30, [sp], #160
    b .Lbad_socket
.Lopt_errno:
    ldp x29, x30, [sp], #160
    b _rush_io_errno

.globl _rush_io_shutdown
_rush_io_shutdown:
    lsr x9, x0, #31
    cbnz x9, .Lbad_socket
    cmp x1, #2
    b.hi .Lbad_socket
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _shutdown
    ldp x29, x30, [sp], #16
    cbz w0, 1f
    b _rush_io_errno
1:
    ret
