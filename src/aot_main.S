// Native startup for Rush ARM64 programs. The linker resolves all code,
// string constants and runtime calls. The execution contract is shared
// with JIT programs, without a parser or a writable executable mapping.
#include "defs.inc"
.text
.p2align 2
.globl _main
_main:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x1
    sub w0, w0, #1
    add x1, x1, #8
    bl _rush_io_args
    // Use the actual binary for relative module assets, including PATH
    // invocation and symlinks. The process owns this string until exit.
    sub sp, sp, #4096
    mov w9, #4096
    str w9, [x29, #32]
    mov x0, sp
    add x1, x29, #32
    bl __NSGetExecutablePath
    cbnz w0, 5f
    mov x0, sp
    mov x1, #0
    bl _realpath
    cbnz x0, 6f
5:
    ldr x0, [x19]
6:
    add sp, sp, #4096
    bl _rush_io_set_source

    adrp x19, _rush_aot_program@PAGE
    add x19, x19, _rush_aot_program@PAGEOFF
    mov x0, x19
    add x1, sp, #32
    bl _rush_asm_exec
    mov w20, #1
    cbnz w0, 3f
    ldr x1, [sp, #(32+RES_VAL_OFF)]
    ldr x2, [x19, #48]
    cbz x2, 1f
    cmp x1, #255
    csel w20, w1, w20, ls
    b 3f
1:
    mov w0, #1
    ldr x2, [sp, #(32+RES_TY_OFF)]
    cmp x2, #TY_CLI_PRINTED
    b.eq 4f
    cmp x2, #TY_FLOAT
    b.ne 2f
    fmov d0, x1
    bl _rush_write_f64
    b 4f
2:
    bl _rush_write_i64
4:
    mov w0, #1
    adrp x1, Laot_nl@PAGE
    add x1, x1, Laot_nl@PAGEOFF
    bl _rush_write_cstr
    mov w20, #0
3:
    bl _rush_pool_shutdown
    mov w0, w20
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

.section __TEXT,__cstring,cstring_literals
Laot_nl: .asciz "\n"
