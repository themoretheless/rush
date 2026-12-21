// Native startup for Rush ARM64 programs. The linker resolves all code,
// string constants and runtime calls. The execution contract is shared
// with JIT programs, without a parser or a writable executable mapping.
#include "defs.inc"
.text
.p2align 2
.globl _main
_main:
    mov w2, #0
    b Laot_start

// Only direct CLI execution selects this linker entry. Consume its
// source operand, keeping it separate from the user's arguments.
.globl _rush_cli_main
_rush_cli_main:
    cmp w0, #2
    b.ge 1f
    mov w0, #1
    ret
1:
    sub w0, w0, #1
    add x1, x1, #8
    mov w2, #1
Laot_start:
    stp x29, x30, [sp, #-(64+PROG_SIZE)]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x1
    sub w0, w0, #1
    add x1, x1, #8
    str w2, [sp, #32]
    bl _rush_io_args
    ldr w2, [sp, #32]
    cbz w2, 4f
    ldr x0, [x19]
    b Laot_set_source
4:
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
    adrp x1, Laot_source@PAGE
    add x1, x1, Laot_source@PAGEOFF
    bl _realpath
    cbnz x0, 6f
5:
    ldr x0, [x19]
6:
    add sp, sp, #4096
Laot_set_source:
    bl _rush_io_set_source

    adrp x19, _rush_aot_program@PAGE
    add x19, x19, _rush_aot_program@PAGEOFF
    ldr x20, [x19, #PROG_BITS_OFF]
    tbnz x20, #3, 1f
    // Older objects ended with --status in word seven. They have no
    // symbol table and no eighth word. Normalize before entering the ABI.
    ldr x20, [x19, #48]
    ldp x9, x10, [x19]
    stp x9, x10, [sp, #64]
    ldp x9, x10, [x19, #16]
    stp x9, x10, [sp, #80]
    ldr x9, [x19, #PROG_MODE_OFF]
    stp x9, xzr, [sp, #96]
    stp xzr, xzr, [sp, #112]
    add x19, sp, #64
1:
    mov x0, x19
    add x1, sp, #32
    bl _rush_asm_exec
    cbnz w0, 2f
    add x0, sp, #32
    mov w1, w20
    bl .Lcli_result
    mov w20, w0
    b 3f
2:
    mov w20, #1
3:
    bl _rush_pool_shutdown
    mov w0, w20
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #(64+PROG_SIZE)
    ret

// Lifetime matches the process. realpath writes into caller-owned storage.
.zerofill __DATA,__bss,Laot_source,1024,3

#include "cli_result.inc"
