// Protected connections through the network framework of the system: it speaks TLS and decides with the certificates that the system trusts.
// The program gets one end of a pair of sockets and reads and writes the open text there, like any other connection; so the server that opens
// connections for a cell can pass such an end on. Between the other end and the framework stand handlers on a serial queue of the connection.
// They run on threads of the system, not on those of the runtime, and never wait.
//
// Nothing here can switch a check off. The framework is opened when the first connection needs it, from its fixed place.
#include "sys.inc"

#ifndef __ELF__

#define SOCKADDR_PORT 2
#define SOCKADDR_AREA 128
#define HOST_AREA 272
#define SHUT_WR 1
#define PIECE 32768                     // bytes that are taken from the program at once
#define TLS_1_2 0x0303

// A connection. Everything but STATE, REFS and ERROR is touched on its queue only
#define LINK_STATE 0                    // 32 bits: 0 = not yet, OPEN, FAILED; the opener sleeps on it
#define LINK_REFS 4                     // 32 bits: the opener, the queue, and each answer of the framework that has to come
#define LINK_ERROR 8                    // minus an error, when it failed
#define LINK_CONNECTION 16
#define LINK_QUEUE 24
#define LINK_FD 32                      // our end of the pair
#define LINK_FROM 40                    // source: the program has written something or closed its end
#define LINK_TO 48                      // source: there is room towards the program
#define LINK_DATA 56                    // what came from the network and did not fit: object, address, bytes
#define LINK_AT 64
#define LINK_LEFT 72
#define LINK_HOST 80                    // text with a zero at its end; only while the connection is made
#define LINK_FROM_RUNS 88               // 32 bits: is the source at work? A sleeping one has to be woken before it can end
#define LINK_TO_RUNS 92
#define LINK_SOURCES 96                 // 32 bits: sources that have not ended
#define LINK_LAST 100                   // 32 bits: nothing more comes from the network
#define LINK_DEAD 104                   // 32 bits: the framework has ended the connection
#define LINK_BYTES 112
#define OPEN 1
#define FAILED 2

// States that the framework tells
#define NW_WAITING 1                    // it would try again when the network changes: for us that is a failure
#define NW_READY 3
#define NW_FAILED 4
#define NW_CANCELLED 5

.section __TEXT,__cstring,cstring_literals
Lframework: .asciz "/System/Library/Frameworks/Network.framework/Network"
Lqueue_name: .asciz "rush.tls"

.section __TEXT,__const
// Functions, then the two objects of the framework that stand behind a pointer
Lnames:
.set count, 0
.macro NAME name, text
.asciz "\text"
.set \name, count * 8
.set count, count + 1
.endm
NAME nw_endpoint, "nw_endpoint_create_address"
NAME nw_parameters, "nw_parameters_create_secure_tcp"
NAME nw_no_proxy, "nw_parameters_set_prefer_no_proxy"
NAME nw_create, "nw_connection_create"
NAME nw_queue, "nw_connection_set_queue"
NAME nw_handler, "nw_connection_set_state_changed_handler"
NAME nw_start, "nw_connection_start"
NAME nw_send, "nw_connection_send"
NAME nw_receive, "nw_connection_receive"
NAME nw_cancel, "nw_connection_cancel"
NAME nw_retain, "nw_retain"
NAME nw_release, "nw_release"
NAME nw_domain, "nw_error_get_error_domain"
NAME nw_code, "nw_error_get_error_code"
NAME nw_options, "nw_tls_copy_sec_protocol_options"
NAME sec_name, "sec_protocol_options_set_tls_server_name"
NAME sec_version, "sec_protocol_options_set_min_tls_protocol_version"
NAME sec_release, "sec_release"
NAME nw_plain, "_nw_parameters_configure_protocol_default_configuration"
NAME nw_context, "_nw_content_context_default_message"
.set NAMES, count

.section __DATA,__const
.p2align 3
Ldescriptor: .quad 0, 40                // of a block: its bytes

.zerofill __DATA,__bss,_rt__tls_calls,NAMES * 8,3
.zerofill __DATA,__bss,_rt__tls_lock,16,3 // the lock; 32 bits behind it: 1 = the framework is open

.macro NETWORK name                     // calls a function of the framework
    adrp x16, _rt__tls_calls@PAGE
    add x16, x16, _rt__tls_calls@PAGEOFF
    ldr x16, [x16, #\name]
    blr x16
.endm

// A block on the stack at \at that calls \function; its owner is the link in \link
.macro BLOCK at, function, link
    adrp x16, __NSConcreteStackBlock@GOTPAGE
    ldr x16, [x16, __NSConcreteStackBlock@GOTPAGEOFF]
    stp x16, xzr, [sp, #\at]
    adrp x16, \function@PAGE
    add x16, x16, \function@PAGEOFF
    adrp x17, Ldescriptor@PAGE
    add x17, x17, Ldescriptor@PAGEOFF
    stp x16, x17, [sp, #(\at + 16)]
    str \link, [sp, #(\at + 32)]
.endm
#define BLOCK_LINK 32

// -> x0 = 0, or minus ERR_TLS: this system has no such framework
LOCAL Lload
    ENTER_6
    ADDRESS x19, _rt__tls_lock
    mov x0, x19
    bl _os_unfair_lock_lock
    ldr w20, [x19, #4]
    cbnz w20, 8f
    ADDRESS x0, Lframework
    mov w1, #1
    bl _dlopen
    cbz x0, 8f
    ADDRESS x20, Lnames
    ADDRESS x21, _rt__tls_calls
    mov w22, #0
1:  mov x0, #-2                         // in everything that is loaded
    mov x1, x20
    bl _dlsym
    cbz x0, 7f
    cmp w22, #(nw_plain / 8)
    b.lo 2f
    ldr x0, [x0]
2:  str x0, [x21], #8
    mov x0, x20
    bl _strlen
    add x20, x20, x0
    add x20, x20, #1
    add w22, w22, #1
    cmp w22, #NAMES
    b.lo 1b
    mov w20, #1
    str w20, [x19, #4]
    b 8f
7:  mov w20, #0
8:  mov x0, x19
    bl _os_unfair_lock_unlock
    cmp w20, #0
    mov x9, #-ERR_TLS
    csel x0, xzr, x9, ne
    LEAVE_6
    ret

// rt_tls_open(host, n, port, addresses, count, deadline) -> descriptor with the open text of a connection to one of the addresses. `host` is
// the name that the certificate must have. ERR_TRUST: the system does not accept it, and then no other address is tried
FUNC rt_tls_open
    FRAME_10 (SOCKADDR_AREA + HOST_AREA)
    mov x20, x2
    mov x21, x3
    mov x22, x4
    mov x23, x5
    // [::1] is written without the brackets in a certificate
    cmp x1, #2
    b.lo 91f
    ldrb w9, [x0]
    cmp w9, #'['
    b.ne 1f
    add x0, x0, #1
    sub x1, x1, #2
1:  cmp x1, #(HOST_AREA - 16)
    b.hs 91f
    add x19, sp, #SOCKADDR_AREA
    mov x9, #0
2:  ldrb w10, [x0, x9]
    cbz w10, 91f
    strb w10, [x19, x9]
    add x9, x9, #1
    cmp x9, x1
    b.lo 2b
    strb wzr, [x19, x9]
    lsr x9, x20, #16
    cbnz x9, 91f
    bl Lload
    cbnz x0, 9f
    mov x24, #-EINVAL
3:  cmp x22, #0
    b.le 8f
    mov x0, x21
    mov x1, sp
    bl _rt__addr_system
    mov x24, x0
    tbnz x0, #63, 4f
    rev16 w9, w20
    strh w9, [sp, #SOCKADDR_PORT]
    // An address that does not answer must not use up the time of the others
    bl _rt_now
    mov x2, x23
    cmp x23, #0
    b.lt 5f
    NUMBER x9, FOREVER
    cmp x23, x9
    b.eq 5f
    subs x9, x23, x0
    csel x9, x9, xzr, gt
    udiv x9, x9, x22
    add x2, x0, x9
5:  mov x0, x19
    mov x1, sp
    bl Lconnect
    mov x24, x0
    tbz x0, #63, 8f
    cmn x0, #ERR_TRUST
    b.eq 8f
    cmn x0, #ECANCELED
    b.eq 8f
4:  add x21, x21, #ADDR_BYTES
    sub x22, x22, #1
    b 3b
8:  mov x0, x24
9:  FRAME_10_END
    ret
91: mov x0, #-EINVAL
    b 9b

// x0 = name of the host, x1 = address of the system, x2 = deadline -> descriptor or minus an error
LOCAL Lconnect
    FRAME_10 64
    mov x20, x0
    mov x21, x1
    mov x22, x2
    mov x23, #-1                        // the end of the program
    mov x0, #1
    mov x1, #LINK_BYTES
    bl _calloc
    cbz x0, 81f
    mov x19, x0
    str x20, [x19, #LINK_HOST]
    mov w9, #2
    stp w9, wzr, [x19, #LINK_SOURCES]
    str w9, [x19, #LINK_REFS]
    mov x0, #1
    mov x1, #1
    mov x2, #0
    add x3, sp, #48
    bl _socketpair
    CHECKED_ONCE
    tbnz x0, #63, 82f
    ldrsw x0, [sp, #48]
    bl _rt__socket_ready
    mov x23, x0
    ldrsw x0, [sp, #52]
    bl _rt__socket_ready
    str x0, [x19, #LINK_FD]
    tbnz x0, #63, 83f
    tbnz x23, #63, 83f
    ADDRESS x0, Lqueue_name
    mov x1, #0
    bl _dispatch_queue_create
    str x0, [x19, #LINK_QUEUE]
    mov x0, x19
    adrp x1, __dispatch_source_type_read@GOTPAGE
    ldr x1, [x1, __dispatch_source_type_read@GOTPAGEOFF]
    ADDRESS x2, Lfrom_program
    bl Lsource
    str x0, [x19, #LINK_FROM]
    mov x0, x19
    adrp x1, __dispatch_source_type_write@GOTPAGE
    ldr x1, [x1, __dispatch_source_type_write@GOTPAGEOFF]
    ADDRESS x2, Lgive
    bl Lsource
    str x0, [x19, #LINK_TO]
    BLOCK 0, Lconfigure, x19
    mov x0, sp
    adrp x1, _rt__tls_calls@PAGE
    add x1, x1, _rt__tls_calls@PAGEOFF
    ldr x1, [x1, #nw_plain]
    NETWORK nw_parameters
    mov x20, x0
    mov w1, #1
    NETWORK nw_no_proxy
    mov x0, x21
    NETWORK nw_endpoint
    mov x21, x0
    mov x1, x20
    NETWORK nw_create
    str x0, [x19, #LINK_CONNECTION]
    mov x24, x0
    mov x0, x20
    NETWORK nw_release
    mov x0, x21
    NETWORK nw_release
    mov x0, x24
    NETWORK nw_retain                   // ours: the other one goes when the connection ends
    mov x0, x24
    ldr x1, [x19, #LINK_QUEUE]
    NETWORK nw_queue
    BLOCK 0, Lstate, x19
    mov x0, x24
    mov x1, sp
    NETWORK nw_handler
    mov x0, x24
    NETWORK nw_start
1:  ldar w9, [x19]
    cbnz w9, 4f
    mov x2, #-1
    NUMBER x9, FOREVER
    cmp x22, x9
    b.eq 2f
    bl _rt_now
    subs x2, x22, x0
    csel x2, x2, xzr, gt
2:  mov x0, x19
    mov x1, #0
    bl _rt_wait
    mov x21, #-ETIMEDOUT
    cmp x0, #1
    b.lo 1b
    b.eq 3f
    mov x21, #-ECANCELED
3:  ldar w9, [x19]
    cbnz w9, 4f
    mov x0, x24
    NETWORK nw_cancel
    b 6f
4:  ldr x21, [x19, #LINK_ERROR]
    cmp w9, #OPEN
    csel x21, x23, x21, eq
6:  mov x0, x24
    NETWORK nw_release
    mov x0, x19
    bl Ldrop
    tbz x21, #63, 9f
    mov x0, x23
    bl _close
9:  mov x0, x21
    FRAME_10_END
    ret
81: mov x0, #-ENOMEM
    FRAME_10_END
    ret
82: mov x21, x0
    b 84f
83: orr x9, x0, x23                     // one of them failed: close the other one
    tst x0, x0
    csel x21, x0, x23, mi
    csel x0, x23, x0, mi
    tbnz x0, #63, 84f
    bl _close
84: mov x0, x19
    bl _free
    b 9b

// x0 = link, x1 = type, x2 = function -> x0 = a sleeping source for our end of the pair
LOCAL Lsource
    ENTER_6
    mov x19, x0
    mov x20, x2
    mov x0, x1
    ldr x1, [x19, #LINK_FD]
    mov x2, #0
    ldr x3, [x19, #LINK_QUEUE]
    bl _dispatch_source_create
    mov x21, x0
    mov x1, x19
    bl _dispatch_set_context
    mov x0, x21
    mov x1, x20
    bl _dispatch_source_set_event_handler_f
    mov x0, x21
    ADDRESS x1, Lsource_ended
    bl _dispatch_source_set_cancel_handler_f
    mov x0, x21
    LEAVE_6
    ret

// x0 = link: gives a reference back, the last one frees the record
LOCAL Ldrop
    add x9, x0, #LINK_REFS
    mov w10, #-1
    ldaddal w10, w10, [x9]
    cmp w10, #1
    b.ne 1f
    b _free
1:  ret

LOCAL Lhold
    add x9, x0, #LINK_REFS
    mov w10, #1
    ldaddal w10, w10, [x9]
    ret

// ---- on the queue of the connection, except the first ---------------------------------------------------------------------------------------

// block(options): what is wanted of TLS. The framework calls it at once
LOCAL Lconfigure
    ENTER_6
    ldr x19, [x0, #BLOCK_LINK]
    mov x0, x1
    NETWORK nw_options
    mov x20, x0
    ldr x1, [x19, #LINK_HOST]
    NETWORK sec_name                    // for the certificate too: the connection goes to an address
    mov x0, x20
    mov w1, #TLS_1_2
    NETWORK sec_version
#ifdef TLS_TEST
    mov x0, x20
    bl _tls_test_options
#endif
    mov x0, x20
    NETWORK sec_release
    LEAVE_6
    ret

// block(state, error)
LOCAL Lstate
    ENTER_6
    ldr x19, [x0, #BLOCK_LINK]
    mov x20, x2
    cmp w1, #NW_READY
    b.eq 3f
    cmp w1, #NW_CANCELLED
    b.eq 5f
    cmp w1, #NW_FAILED
    ccmp w1, #NW_WAITING, #4, ne
    b.ne 9f
    mov x0, x20
    bl Lfault
    bl Lfailed
    ldr x0, [x19, #LINK_CONNECTION]
    NETWORK nw_cancel
9:  LEAVE_6
    ret
3:  ldr w9, [x19]
    cbnz w9, 9b
    mov w9, #OPEN
    stlr w9, [x19]
    mov x0, x19
    mov x1, #1
    bl _rt_wake
    mov w9, #1
    str w9, [x19, #LINK_FROM_RUNS]
    ldr x0, [x19, #LINK_FROM]
    bl _dispatch_resume
    mov x0, x19
    bl Lreceive
    b 9b
5:  mov x0, #-ETIMEDOUT
    bl Lfailed
    mov w9, #1
    str w9, [x19, #LINK_DEAD]
    ldr x0, [x19, #LINK_DATA]
    cbz x0, 6f
    str xzr, [x19, #LINK_DATA]
    bl _dispatch_release
6:  ldr x0, [x19, #LINK_CONNECTION]
    NETWORK nw_release
    ldr x0, [x19, #LINK_FROM]
    bl _dispatch_source_cancel
    ldr x0, [x19, #LINK_TO]
    bl _dispatch_source_cancel
    ldp w20, w21, [x19, #LINK_FROM_RUNS]
    cbnz w20, 7f
    ldr x0, [x19, #LINK_FROM]
    bl _dispatch_resume
7:  cbnz w21, 9b
    ldr x0, [x19, #LINK_TO]
    bl _dispatch_resume
    b 9b

// x0 = minus an error, x19 = link: tells it to the opener when he still waits
LOCAL Lfailed
    ldr w9, [x19]
    cbnz w9, 1f
    str x0, [x19, #LINK_ERROR]
    mov w9, #FAILED
    stlr w9, [x19]
    mov x0, x19
    mov x1, #1
    b _rt_wake
1:  ret

// function(link): a source has ended. Behind the last one nobody uses our end of the pair
LOCAL Lsource_ended
    ENTER_6
    mov x19, x0
    ldr w9, [x19, #LINK_SOURCES]
    subs w9, w9, #1
    str w9, [x19, #LINK_SOURCES]
    b.ne 1f
    ldr x0, [x19, #LINK_FD]
    bl _close
    ldr x0, [x19, #LINK_FROM]
    bl _dispatch_release
    ldr x0, [x19, #LINK_TO]
    bl _dispatch_release
    ldr x0, [x19, #LINK_QUEUE]
    bl _dispatch_release
    mov x0, x19
    bl Ldrop
1:  LEAVE_6
    ret

// function(link): the program has written something. The next piece is taken when the framework has this one
LOCAL Lfrom_program
    ENTER_6
    sub sp, sp, #(PIECE / 4096), lsl #12
    sub sp, sp, #48
    mov x19, x0
    ldr w9, [x19, #LINK_DEAD]
    cbnz w9, 9f
    ldr x0, [x19, #LINK_FD]
    add x1, sp, #48
    mov x2, #PIECE
    bl _read
    cmp x0, #0
    b.gt 1f
    b.eq 2f
    bl ___error
    ldr w9, [x0]
    cmp w9, #EAGAIN
    ccmp w9, #EINTR, #4, ne
    b.eq 9f
    // It has closed its end: what it wrote is with the framework, which ends in good order
2:  bl Lfrom_sleeps
    ldr x0, [x19, #LINK_CONNECTION]
    NETWORK nw_cancel
    b 9f
1:  mov x1, x0
    add x0, sp, #48
    mov x2, #0
    mov x3, #0
    bl _dispatch_data_create
    mov x20, x0
    bl Lfrom_sleeps
    mov x0, x19
    bl Lhold
    BLOCK 0, Lsent, x19
    ldr x0, [x19, #LINK_CONNECTION]
    mov x1, x20
    adrp x2, _rt__tls_calls@PAGE
    add x2, x2, _rt__tls_calls@PAGEOFF
    ldr x2, [x2, #nw_context]
    mov w3, #0
    mov x4, sp
    NETWORK nw_send
    mov x0, x20
    bl _dispatch_release
9:  mov sp, x29
    LEAVE_6
    ret

LOCAL Lfrom_sleeps                      // x19 = link
    str wzr, [x19, #LINK_FROM_RUNS]
    ldr x0, [x19, #LINK_FROM]
    b _dispatch_suspend

// block(error): the framework has taken a piece
LOCAL Lsent
    ENTER_6
    ldr x19, [x0, #BLOCK_LINK]
    ldr w9, [x19, #LINK_DEAD]
    cbnz w9, 2f
    cbnz x1, 1f
    mov w9, #1
    str w9, [x19, #LINK_FROM_RUNS]
    ldr x0, [x19, #LINK_FROM]
    bl _dispatch_resume
    b 2f
1:  ldr x0, [x19, #LINK_CONNECTION]
    NETWORK nw_cancel
2:  mov x0, x19
    bl Ldrop
    LEAVE_6
    ret

// x0 = link: asks for the next bytes from the network
LOCAL Lreceive
    FRAME 48
    mov x19, x0
    bl Lhold
    BLOCK 0, Lreceived, x19
    ldr x0, [x19, #LINK_CONNECTION]
    mov w1, #1
    mov w2, #65536
    mov x3, sp
    NETWORK nw_receive
    FRAME_END
    ret

// block(content, context, is it the last, error)
LOCAL Lreceived
    ENTER_6
    ldr x19, [x0, #BLOCK_LINK]
    ldr w9, [x19, #LINK_DEAD]
    cbnz w9, 9f
    and w9, w3, #0xff
    cmp x4, #0
    csinc w9, w9, wzr, eq
    str w9, [x19, #LINK_LAST]
    str xzr, [x19, #LINK_LEFT]
    cbz x1, 1f
    mov x0, x1
    add x1, x19, #LINK_AT
    add x2, x19, #LINK_LEFT
    bl _dispatch_data_create_map
    str x0, [x19, #LINK_DATA]
1:  mov x0, x19
    bl Lgive
9:  mov x0, x19
    bl Ldrop
    LEAVE_6
    ret

// function(link): passes on to the program what came from the network. When there is no room it goes on when there is, and only then more is
// asked for, so that a slow program slows the other side down
LOCAL Lgive
    ENTER_6
    mov x19, x0
    ldr w9, [x19, #LINK_DEAD]
    cbnz w9, 9f
1:  ldp x1, x2, [x19, #LINK_AT]
    cbz x2, 3f
    ldr x0, [x19, #LINK_FD]
    bl _write
    tbnz x0, #63, 2f
    ldp x1, x2, [x19, #LINK_AT]
    add x1, x1, x0
    sub x2, x2, x0
    stp x1, x2, [x19, #LINK_AT]
    b 1b
2:  bl ___error
    ldr w9, [x0]
    cmp w9, #EINTR
    b.eq 1b
    cmp w9, #EAGAIN
    b.ne 8f
    ldr w9, [x19, #LINK_TO_RUNS]
    cbnz w9, 9f
    mov w9, #1
    str w9, [x19, #LINK_TO_RUNS]
    ldr x0, [x19, #LINK_TO]
    bl _dispatch_resume
    b 9f
3:  ldr x0, [x19, #LINK_DATA]
    cbz x0, 4f
    str xzr, [x19, #LINK_DATA]
    bl _dispatch_release
4:  ldr w9, [x19, #LINK_TO_RUNS]
    cbz w9, 5f
    str wzr, [x19, #LINK_TO_RUNS]
    ldr x0, [x19, #LINK_TO]
    bl _dispatch_suspend
5:  ldr w9, [x19, #LINK_LAST]
    cbnz w9, 6f
    mov x0, x19
    bl Lreceive
    b 9f
6:  ldr x0, [x19, #LINK_FD]
    mov w1, #SHUT_WR
    bl _shutdown
    b 9f
8:  ldr x0, [x19, #LINK_CONNECTION]     // the program has gone
    NETWORK nw_cancel
9:  LEAVE_6
    ret

// x0 = error of the framework, or 0 -> minus an error of this layer
LOCAL Lfault
    ENTER_6
    mov x19, x0
    mov x20, #-ERR_TLS
    cbz x0, 9f
    NETWORK nw_domain
    mov w21, w0
    mov x0, x19
    NETWORK nw_code
    sxtw x0, w0
    cmp w21, #1
    b.eq 1f
    cmp w21, #2
    b.eq 2f
    // Security: -9807 to -9831 and -9843 speak of the certificate, and so does everything of the part that judges it
    neg x9, x0
    NUMBER x10, 9807
    sub x10, x9, x10
    cmp x10, #1
    b.ls 3f
    sub x11, x10, #5                    // 9812 to 9815
    cmp x11, #3
    b.ls 3f
    sub x11, x10, #18                   // 9825 to 9831
    cmp x11, #6
    b.ls 3f
    cmp x10, #36                        // 9843: another name
    b.eq 3f
    NUMBER x10, 60000
    cmp x9, x10
    b.lt 9f
3:  mov x20, #-ERR_TRUST
    b 9f
1:  neg x20, x0
    tbnz x20, #63, 9f
    mov x20, #-ERR_TLS
    b 9f
2:  mov x20, #-ERR_LOOKUP
9:  mov x0, x20
    LEAVE_6
    ret

#endif
