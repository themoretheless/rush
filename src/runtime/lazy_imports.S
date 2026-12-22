// The functions of lazy_imports.inc: each is a jump through a slot that is
// filled on the first call. Arguments pass through untouched, also those of
// a variadic function on the stack.
.section __TEXT,__cstring,cstring_literals
.Llazy_system: .asciz "/usr/lib/libSystem.B.dylib"
.text
// x17 = slot: address, then name. Any thread may get here first; all of them
// store the same address.
.p2align 2
.private_extern _rush_lazy_resolve
_rush_lazy_resolve:
    stp x29, x30, [sp, #-224]!
    mov x29, sp
    stp x0, x1, [sp, #16]
    stp x2, x3, [sp, #32]
    stp x4, x5, [sp, #48]
    stp x6, x7, [sp, #64]
    stp x8, x17, [sp, #80]
    stp q0, q1, [sp, #96]
    stp q2, q3, [sp, #128]
    stp q4, q5, [sp, #160]
    stp q6, q7, [sp, #192]
    // Only the system's own function will do, not one of the same name in the
    // program this library is part of
    adrp x0, .Llazy_system@PAGE
    add x0, x0, .Llazy_system@PAGEOFF
    mov w1, #0x11               // RTLD_LAZY | RTLD_NOLOAD
    bl _dlopen
    cbz x0, 1f
    ldr x9, [sp, #88]
    ldr x1, [x9, #8]
    bl _dlsym
    cbz x0, 1f
    mov x16, x0
    ldp q6, q7, [sp, #192]
    ldp q4, q5, [sp, #160]
    ldp q2, q3, [sp, #128]
    ldp q0, q1, [sp, #96]
    ldp x8, x17, [sp, #80]
    str x16, [x17]
    ldp x6, x7, [sp, #64]
    ldp x4, x5, [sp, #48]
    ldp x2, x3, [sp, #32]
    ldp x0, x1, [sp, #16]
    ldp x29, x30, [sp], #224
    br x16
1:
    bl _abort

.macro LAZY name
.section __TEXT,__cstring,cstring_literals
.Llazy_name_\name: .asciz "\name"
.data
.p2align 3
.Llazy_slot_\name: .quad 0, .Llazy_name_\name
.text
.p2align 2
.private_extern _rush_lazy_\name
_rush_lazy_\name:
    adrp x17, .Llazy_slot_\name@PAGE
    add x17, x17, .Llazy_slot_\name@PAGEOFF
    ldr x16, [x17]
    cbz x16, _rush_lazy_resolve
    br x16
.endm

LAZY accept
LAZY bind
LAZY connect
LAZY freeaddrinfo
LAZY getaddrinfo
LAZY getsockname
LAZY getsockopt
LAZY inet_pton
LAZY kevent
LAZY kqueue
LAZY listen
LAZY poll
LAZY setsockopt
LAZY shutdown
LAZY socket
LAZY socketpair
LAZY execv
LAZY kill
LAZY posix_spawn
LAZY posix_spawn_file_actions_adddup2
LAZY posix_spawn_file_actions_addinherit_np
LAZY posix_spawn_file_actions_addopen
LAZY posix_spawn_file_actions_destroy
LAZY posix_spawn_file_actions_init
LAZY posix_spawnattr_destroy
LAZY posix_spawnattr_init
LAZY posix_spawnattr_setflags
LAZY posix_spawnp
LAZY setitimer
LAZY waitpid
LAZY closedir
LAZY fdopendir
LAZY fsync
LAZY ftruncate
LAZY lstat
LAZY mkdir
LAZY mkdtemp
LAZY pread
LAZY readdir
LAZY rename
LAZY rmdir
LAZY strtof
LAZY unlink
LAZY CCHmac
LAZY CC_SHA256
