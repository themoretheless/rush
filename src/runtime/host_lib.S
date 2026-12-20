// Optional library bindings for trusted I/O. Paths and required symbols
// are fixed at build time and never supplied by the guest. A library is
// published only after the whole ABI table resolves. Only absolute paths
// are loaded: dlopen resolves a bare name through the current directory,
// which would let whoever controls that directory supply the code.
#include "defs.inc"
.text
.p2align 2
// (path, table of {name,slot}, library handle storage) -> 0 or -ENOENT
.globl _rush_host_library
_rush_host_library:
    ldar x9, [x2]
    cbnz x9, .Llib_ready
    ldrb w9, [x0]
    cmp w9, #'/'
    b.ne .Llib_relative
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    mov x22, x0
    mov x19, x1
    mov x20, x2
    adrp x9, _rush_host_lib_lock@PAGE
    add x9, x9, _rush_host_lib_lock@PAGEOFF
.Llib_spin:
    ldar w10, [x9]
    cbnz w10, .Llib_yield
    ldaxr w10, [x9]
    cbnz w10, .Llib_yield_clrex
    mov w11, #1
    stlxr w12, w11, [x9]
    cbnz w12, .Llib_spin
    b .Llib_locked
.Llib_yield_clrex:
    clrex
.Llib_yield:
    yield
    b .Llib_spin
.Llib_locked:
    ldar x9, [x20]
    cbnz x9, .Llib_unlock_ok
    mov x0, x22
    mov w1, #6                  // RTLD_NOW | RTLD_LOCAL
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
    b .Llib_unlock
.Llib_success:
    stlr x21, [x20]
.Llib_unlock_ok:
    mov x0, #0
.Llib_unlock:
    adrp x9, _rush_host_lib_lock@PAGE
    add x9, x9, _rush_host_lib_lock@PAGEOFF
    stlr wzr, [x9]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
.Llib_ready:
    mov x0, #0
    ret
.Llib_relative:
    mov x0, #-2
    ret

// int64_t _rush_host_library_list(env_name, null_term_paths, table, slot) -> 0 or -ENOENT
// Checks optional environment override first, then tries each fallback path in order.
.globl _rush_host_library_list
_rush_host_library_list:
    ldar x9, [x3]
    cbnz x9, .Llibl_ready
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    mov x19, x1                 // paths
    mov x20, x2                 // table
    mov x21, x3                 // slot
    cbz x0, .Llibl_loop
    bl _getenv
    cbz x0, .Llibl_loop
    ldrb w9, [x0]
    cbz w9, .Llibl_loop
    mov x1, x20
    mov x2, x21
    bl _rush_host_library
    cbz x0, .Llibl_done
.Llibl_loop:
    ldr x0, [x19], #8
    cbz x0, .Llibl_fail
    mov x1, x20
    mov x2, x21
    bl _rush_host_library
    cbz x0, .Llibl_done
    b .Llibl_loop
.Llibl_fail:
    mov x0, #-2
.Llibl_done:
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
.Llibl_ready:
    mov x0, #0
    ret

.data
.p2align 3
_rush_host_lib_lock:
    .quad 0
