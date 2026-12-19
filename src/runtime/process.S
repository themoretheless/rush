// Trusted --io programs only. POSIX child with an explicit argv/envp,
// one full-duplex, nonblocking parent endpoint, no shell, no ambient
// descriptors and no implicit environment inheritance (Darwin arm64).
#include "defs.inc"

.text
.p2align 2
.Lbad:
    mov x0, #-22
    ret
.globl _rush_io_errno
_rush_io_errno:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl ___error
    ldr w0, [x0]
    neg x0, x0
    ldp x29, x30, [sp], #16
    ret

// io_poll(pollfd bytes, count, milliseconds). A record has fd:i32,
// events:i16, revents:i16. Epoch/deadline handling belongs to the caller.
.globl _rush_io_poll
_rush_io_poll:
    cbz x0, .Lbad
    ldr x9, [x0, #BUF_ES_OFF]
    cmp x9, #1
    b.ne .Lbad
    ldr x9, [x0, #BUF_LEN_OFF]
    lsr x9, x9, #3
    cmp x1, x9
    b.hi .Lbad
    cmp x1, #4096
    b.hi .Lbad
    lsr x9, x2, #31
    cbnz x9, .Lbad
    ldr x0, [x0, #BUF_DATA_OFF]
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _poll
    ldp x29, x30, [sp], #16
    tbnz w0, #31, _rush_io_errno
    ret

// Common setup for parent IPC, accepted and outbound stream sockets.
.globl _rush_io_stream_setup
_rush_io_stream_setup:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    str w0, [sp, #32]
    mov w9, #1
    str w9, [sp, #36]
    mov w1, #0xffff                 // SOL_SOCKET
    mov w2, #0x1022                 // SO_NOSIGPIPE
    add x3, sp, #36
    mov w4, #4
    bl _setsockopt
    cbnz w0, 1f
    ldr w0, [sp, #32]
    mov w1, #2                      // F_SETFD
    mov x9, #1
    sub sp, sp, #16
    str x9, [sp]
    bl _fcntl
    add sp, sp, #16
    cbnz w0, 1f
    ldr w0, [sp, #32]
    mov w1, #3                      // F_GETFL
    bl _fcntl
    tbnz w0, #31, 1f
    orr w9, w0, #4                  // O_NONBLOCK
    ldr w0, [sp, #32]
    mov w1, #4                      // F_SETFL
    sub sp, sp, #16
    str x9, [sp]
    bl _fcntl
    add sp, sp, #16
1:
    ldp x29, x30, [sp], #48
    cbnz w0, _rush_io_errno
    ret

// io_spawn(packed:u8_buf, length:int, argc:int) -> (pid << 32) + fd.
// First argc NUL-terminated strings are arguments including argv[0].
// Remaining strings are the complete environment. Reject truncated input.
.globl _rush_io_spawn
_rush_io_spawn:
    cbz x0, .Lbad
    ldr x9, [x0, #BUF_ES_OFF]
    cmp x9, #1
    b.ne .Lbad
    ldr x9, [x0, #BUF_LEN_OFF]
    cmp x1, x9
    b.hi .Lbad
    cbz x1, .Lbad
    cmp x1, #64, lsl #12
    b.hi .Lbad
    cbz x2, .Lbad
    cmp x2, #64
    b.hi .Lbad
    ldr x9, [x0, #BUF_DATA_OFF]
    ldrb w10, [x9]
    cbz w10, .Lbad
    sub sp, sp, #896
    stp x29, x30, [sp, #16]
    add x29, sp, #16
    add x10, x9, x1
    add x11, sp, #80
    mov x12, #0
.Lnext_arg:
    cmp x12, #96
    b.hs .Lbad_vector
    str x9, [x11], #8
.Ladvance:
    ldrb w13, [x9], #1
    cbz w13, .Lterminated
    cmp x9, x10
    b.lo .Ladvance
    b .Lbad_vector
.Lterminated:
    add x12, x12, #1
    cmp x12, x2
    b.ne 1f
    str xzr, [x11], #8
    str x11, [sp, #72]
1:
    cmp x9, x10
    b.lo .Lnext_arg
    cmp x12, x2
    b.lo .Lbad_vector
    str xzr, [x11]
    mov w0, #1                      // AF_UNIX
    mov w1, #1                      // SOCK_STREAM
    mov w2, #0
    add x3, sp, #32
    bl _socketpair
    cbz w0, 2f
    bl _rush_io_errno
    b .Lspawn_return
2:
    ldr w0, [sp, #36]
    mov w1, #2                      // F_SETFD
    mov x9, #1                      // FD_CLOEXEC
    sub sp, sp, #16
    str x9, [sp]
    bl _fcntl
    add sp, sp, #16
    cbnz w0, .Lclose_pair_errno
    ldr w0, [sp, #32]
    bl _rush_io_stream_setup
    cbnz x0, .Lclose_pair
    add x0, sp, #48
    bl _posix_spawnattr_init
    cbnz w0, .Lattr_error
    add x0, sp, #48
    mov w1, #0x4000                 // POSIX_SPAWN_CLOEXEC_DEFAULT
    bl _posix_spawnattr_setflags
    cbnz w0, .Lattr_cleanup
    add x0, sp, #56
    bl _posix_spawn_file_actions_init
    cbnz w0, .Lattr_cleanup
    add x0, sp, #56
    ldr w1, [sp, #36]
    mov w2, #0
    bl _posix_spawn_file_actions_adddup2
    cbnz w0, .Lactions_cleanup
    add x0, sp, #56
    ldr w1, [sp, #36]
    mov w2, #1
    bl _posix_spawn_file_actions_adddup2
    cbnz w0, .Lactions_cleanup
    add x0, sp, #56
    mov w1, #2
    adr x2, .Ldev_null
    mov w3, #1                      // O_WRONLY
    mov w4, #0
    bl _posix_spawn_file_actions_addopen
    cbnz w0, .Lactions_cleanup
    add x0, sp, #40
    ldr x1, [sp, #80]
    add x2, sp, #56
    add x3, sp, #48
    add x4, sp, #80
    ldr x5, [sp, #72]
    bl _posix_spawnp
.Lactions_cleanup:
    str w0, [sp, #64]
    add x0, sp, #56
    bl _posix_spawn_file_actions_destroy
    ldr w0, [sp, #64]
.Lattr_cleanup:
    str w0, [sp, #64]
    add x0, sp, #48
    bl _posix_spawnattr_destroy
    ldr w0, [sp, #64]
    cbnz w0, .Lattr_error
    ldr w0, [sp, #36]
    bl _close
    ldr w0, [sp, #32]
    ldr w9, [sp, #40]
    orr x0, x0, x9, lsl #32
    b .Lspawn_return
.Lattr_error:
    neg x0, x0
    b .Lclose_pair
.Lclose_pair_errno:
    bl _rush_io_errno
.Lclose_pair:
    str x0, [sp, #64]
    ldr w0, [sp, #36]
    bl _close
    ldr w0, [sp, #32]
    bl _close
    ldr x0, [sp, #64]
    b .Lspawn_return
.Lbad_vector:
    mov x0, #-22
.Lspawn_return:
    ldp x29, x30, [sp, #16]
    add sp, sp, #896
    ret
.Ldev_null: .asciz "/dev/null"
.p2align 2

// io_reap(pid, terminate) returns raw wait status, -EAGAIN while running,
// or -errno. Only terminate after waitpid confirms ownership of the child.
.globl _rush_io_reap
_rush_io_reap:
    cbz x0, .Lbad
    lsr x9, x0, #31
    cbnz x9, .Lbad
    cmp x1, #1
    b.hi .Lbad
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp w0, w1, [sp, #16]
    mov w9, #1
    str w9, [sp, #24]
.Lwait:
    ldr w0, [sp, #16]
    add x1, sp, #28
    ldr w2, [sp, #24]               // WNOHANG then blocking after SIGKILL
    bl _waitpid
    cbz w0, .Lrunning
    tbnz w0, #31, .Lwait_error
    ldr w0, [sp, #28]
    b .Lwait_done
.Lwait_error:
    bl _rush_io_errno
    cmn x0, #4                      // EINTR
    b.eq .Lwait
    b .Lwait_done
.Lrunning:
    ldr w9, [sp, #20]
    mov x0, #-35
    cbz w9, .Lwait_done
    ldr w0, [sp, #16]
    mov w1, #9
    bl _kill
    cbz w0, 1f
    bl _rush_io_errno
    cmn x0, #3                      // ESRCH, raced with normal exit
    b.ne .Lwait_done
1:
    str wzr, [sp, #24]
    b .Lwait
.Lwait_done:
    ldp x29, x30, [sp], #48
    ret

// Cryptographic bytes from Darwin without a file descriptor.
.globl _rush_io_random
_rush_io_random:
    cbz x0, .Lbad
    ldr x9, [x0, #BUF_ES_OFF]
    cmp x9, #1
    b.ne .Lbad
    ldr x9, [x0, #BUF_LEN_OFF]
    subs x9, x9, x1
    b.lo .Lbad
    cmp x2, x9
    b.hi .Lbad
    ldr x0, [x0, #BUF_DATA_OFF]
    add x0, x0, x1
    mov x1, x2
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _arc4random_buf
    mov x0, #0
    ldp x29, x30, [sp], #16
    ret
