// Synchronous child for trusted --io programs. Pass actual argv bytes, no
// shell. Unlike io_spawn (an isolated duplex stream), preserve the console
// and environment. Only descriptors 0..2 are visible after exec.
#include "defs.inc"
#include "lazy_imports.inc"
.text
.p2align 2
.globl _rush_io_run
_rush_io_run:
    cbz x0, Lrun_bad
    ldr x9, [x0, #BUF_ES_OFF]
    cmp x9, #1
    b.ne Lrun_bad
    ldr x9, [x0, #BUF_LEN_OFF]
    cmp x1, x9
    b.hi Lrun_bad
    cbz x1, Lrun_bad
    cmp x1, #64, lsl #12
    b.hi Lrun_bad
    add x9, x2, #1
    lsr x9, x9, #31
    cbnz x9, Lrun_bad
    add x9, x3, #1
    lsr x9, x9, #31
    cbnz x9, Lrun_bad
    ldr x9, [x0, #BUF_DATA_OFF]
    ldrb w10, [x9]
    cbz w10, Lrun_bad
    // 256 arguments, one terminating pointer. Use a bounded stack frame.
    sub sp, sp, #2144
    stp x29, x30, [sp]
    mov x29, sp
    stp x2, x3, [sp, #16]
    add x10, x9, x1
    add x11, sp, #80
    mov w12, #256
1:
    cbz w12, Lrun_malformed
    sub w12, w12, #1
    str x9, [x11], #8
2:
    cmp x9, x10
    b.hs Lrun_malformed
    ldrb w13, [x9], #1
    cbnz w13, 2b
    cmp x9, x10
    b.lo 1b
    str xzr, [x11]
    b Lrun_spawn

// Internal CLI commands use a null-terminated argv with inherited stdio.
// Share the same descriptor isolation, environment and wait-status handling.
.private_extern _rush_run_argv
_rush_run_argv:
    sub sp, sp, #2144
    stp x29, x30, [sp]
    mov x29, sp
    mov x9, #-1
    stp x9, x9, [sp, #16]
    add x10, sp, #80
    mov w11, #257
3:
    cbz w11, Lrun_malformed
    sub w11, w11, #1
    ldr x9, [x0], #8
    str x9, [x10], #8
    cbnz x9, 3b
Lrun_spawn:
    add x0, sp, #32
    bl _posix_spawnattr_init
    cbnz w0, Lrun_error
    add x0, sp, #32
    mov w1, #0x4000             // POSIX_SPAWN_CLOEXEC_DEFAULT
    bl _posix_spawnattr_setflags
    cbnz w0, Lrun_attr
    add x0, sp, #40
    bl _posix_spawn_file_actions_init
    cbnz w0, Lrun_attr
    mov w1, #0
    add x0, sp, #40
    bl _posix_spawn_file_actions_addinherit_np
    cbnz w0, Lrun_actions
    ldr w1, [sp, #16]
    mov w2, #1
    bl Lrun_redirect
    cbnz w0, Lrun_actions
    ldr w1, [sp, #24]
    mov w2, #2
    bl Lrun_redirect
    cbnz w0, Lrun_actions
    bl __NSGetEnviron
    ldr x5, [x0]
    add x0, sp, #48
    ldr x1, [sp, #80]
    add x2, sp, #40
    add x3, sp, #32
    add x4, sp, #80
    bl _posix_spawn
Lrun_actions:
    str w0, [sp, #56]
    add x0, sp, #40
    bl _posix_spawn_file_actions_destroy
    ldr w0, [sp, #56]
Lrun_attr:
    str w0, [sp, #56]
    add x0, sp, #32
    bl _posix_spawnattr_destroy
    ldr w0, [sp, #56]
    cbnz w0, Lrun_error
Lrun_wait:
    ldr w0, [sp, #48]
    add x1, sp, #52
    mov w2, #0
    bl _waitpid
    tbnz w0, #31, Lrun_wait_error
    ldr w9, [sp, #52]
    and w10, w9, #127
    ubfx w0, w9, #8, #8
    cbz w10, Lrun_done
    add w0, w10, #128
    b Lrun_done
Lrun_wait_error:
    bl _rush_io_errno
    cmn x0, #4
    b.eq Lrun_wait
    b Lrun_done
Lrun_malformed:
    mov w0, #22
Lrun_error:
    neg x0, x0
Lrun_done:
    ldp x29, x30, [sp]
    add sp, sp, #2144
    ret
Lrun_bad:
    mov x0, #-22
    ret
Lrun_redirect:
    add x0, sp, #40
    cmn w1, #1
    b.eq 1f
    b _posix_spawn_file_actions_adddup2
1:
    mov w1, w2
    b _posix_spawn_file_actions_addinherit_np
