// Optional library bindings for trusted I/O. Paths and required symbols
// are fixed at build time and never supplied by the guest. A library is
// published only after the whole ABI table resolves.
#include "defs.inc"
.text
.p2align 2
// (path, table of {name,slot}, library handle storage) -> 0 or -ENOENT
.globl _rush_host_library
_rush_host_library:
    ldr x9, [x2]
    cbnz x9, .Llib_ready
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    str x21, [sp, #32]
    mov x19, x1
    mov x20, x2
    mov w1, #6             // RTLD_NOW | RTLD_LOCAL
    bl _dlopen
    cbz x0, .Llib_fail
    mov x21, x0
.Llib_next:
    ldr x1, [x19]
    cbz x1, .Llib_success
    mov x0, x21
    bl _dlsym
    cbz x0, .Llib_missing
    ldr x9, [x19, #8]
    str x0, [x9]
    add x19, x19, #16
    b .Llib_next
.Llib_missing:
    mov x0, x21
    bl _dlclose
.Llib_fail:
    mov x0, #-2
    b .Llib_done
.Llib_success:
    str x21, [x20]
    mov x0, #0
.Llib_done:
    ldr x21, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
.Llib_ready:
    mov x0, #0
    ret
