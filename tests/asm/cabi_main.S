// Darwin/arm64 pure-ASM C ABI dylib test suite.
// Replaces the 4 ctypes.CDLL checks from tests/py/test_std.py with zero Python and zero C.
// Usage: rush cabi <librush_asm.dylib> <std_checks.r> <structures.r>

.section __TEXT,__cstring,cstring_literals
.align 2
.Ls_usage:      .asciz "usage: rush cabi <librush_asm.dylib> <std_checks.r> <structures.r>\n"
.Ls_sym_comp:   .asciz "rush_asm_compile"
.Ls_sym_exec:   .asciz "rush_asm_exec"
.Ls_sym_free:   .asciz "rush_asm_free"
.Ls_rb:         .asciz "rb"
.Ls_e_dlopen:   .asciz "dlopen failed\n"
.Ls_e_dlsym:    .asciz "dlsym failed\n"
.Ls_e_open:     .asciz "failed to open input script\n"
.Ls_e_read:     .asciz "failed to read input script\n"
.Ls_e_comp:     .asciz "rush_asm_compile failed\n"
.Ls_e_exec:     .asciz "rush_asm_exec failed or unexpected result\n"
.Ls_e_vis_rej:  .asciz "expected compile failure without test flag (bit 13)\n"
.Ls_e_vis_ok:   .asciz "expected compile success with test flag (8192)\n"
.Ls_e_vis_val:  .asciz "unexpected result with test flag (8192)\n"
.Ls_e_dlclose:  .asciz "dlclose failed\n"
.Ls_ok:         .asciz "C ABI dylib checks passed (4/4)\n"

.section __TEXT,__const
.align 2
.Ls_vis1:
    .ascii "struct C { pub n: int }\n"
    .ascii "impl C { priv fn s(self) -> int { return self.n } pub(test) fn t(self) -> int { return self.s() } }\n"
    .ascii "C{n:41}.t()"
.Ls_vis1_end:
    .byte 0

.Ls_vis2:
    .ascii "testable C\n"
    .ascii "struct C { pub n: int }\n"
    .ascii "impl C { priv fn s(self) -> int { return self.n } }\n"
    .ascii "C{n:99}.s()"
.Ls_vis2_end:
    .byte 0

.text
.p2align 2

.Ldie:
    mov x19, x0
    bl _strlen
    mov x2, x0
    mov x1, x19
    mov w0, #2
    bl _write
    mov w0, #1
    bl _exit

// read_file(path) -> x0 = buf, x1 = len
.Lread_file:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    str x21, [sp, #32]

    adrp x1, .Ls_rb@PAGE
    add x1, x1, .Ls_rb@PAGEOFF
    bl _fopen
    cbz x0, .Lerr_open
    mov x19, x0

    mov w1, #0
    mov w2, #2                     // SEEK_END
    bl _fseek
    mov x0, x19
    bl _ftell
    cmp x0, #0
    b.lt .Lerr_read
    mov x20, x0
    mov x0, x19
    mov w1, #0
    mov w2, #0                     // SEEK_SET
    bl _fseek

    add x0, x20, #1
    bl _malloc
    cbz x0, .Lerr_read
    mov x21, x0

    mov x0, x21
    mov x1, #1
    mov x2, x20
    mov x3, x19
    bl _fread
    cmp x0, x20
    b.ne .Lerr_read

    strb wzr, [x21, x20]
    mov x0, x19
    bl _fclose

    mov x0, x21
    mov x1, x20
    ldr x21, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// run_embedded(path, fn_comp, fn_exec, fn_free)
.Lrun_embedded:
    sub sp, sp, #112
    stp x29, x30, [sp, #0]
    add x29, sp, #0
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    str x25, [sp, #64]

    mov x19, x1
    mov x20, x2
    mov x21, x3

    bl .Lread_file
    mov x22, x0
    mov x23, x1

    mov x0, x22
    mov x1, x23
    mov w2, #0
    blr x19
    cbz x0, .Lerr_comp
    mov x24, x0

    mov w25, #16
.Lemb_loop:
    add x1, sp, #80
    stp xzr, xzr, [x1]
    stp xzr, xzr, [x1, #16]
    mov x0, x24
    blr x20
    cbnz w0, .Lerr_exec
    ldr x9, [sp, #80]
    cbnz x9, .Lerr_exec
    ldr x9, [sp, #88]
    cbnz x9, .Lerr_exec
    ldr x9, [sp, #96]
    cmp x9, #1337
    b.ne .Lerr_exec
    subs w25, w25, #1
    b.ne .Lemb_loop

    mov x0, x24
    blr x21
    mov x0, x22
    bl _free

    ldr x25, [sp, #64]
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp, #0]
    add sp, sp, #112
    ret

// check_vis_flag(src, len, expected, comp, exec, free)
.Lcheck_vis_flag:
    sub sp, sp, #112
    stp x29, x30, [sp, #0]
    add x29, sp, #0
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    str x25, [sp, #64]

    mov x19, x0                    // src
    mov x20, x1                    // len
    mov x21, x2                    // expected
    mov x22, x3                    // comp
    mov x23, x4                    // exec
    mov x24, x5                    // free

    // Must fail without flag 8192
    mov x0, x19
    mov x1, x20
    mov w2, #0
    blr x22
    cbnz x0, .Lerr_vis_rej

    // Must succeed with flag 8192
    mov x0, x19
    mov x1, x20
    mov w2, #8192
    blr x22
    cbz x0, .Lerr_vis_ok
    mov x25, x0

    add x1, sp, #80
    stp xzr, xzr, [x1]
    stp xzr, xzr, [x1, #16]
    mov x0, x25
    blr x23
    cbnz w0, .Lerr_vis_val
    ldr x9, [sp, #80]
    cbnz x9, .Lerr_vis_val
    ldr x9, [sp, #88]
    cbnz x9, .Lerr_vis_val
    ldr x9, [sp, #96]
    cmp x9, x21
    b.ne .Lerr_vis_val

    mov x0, x25
    blr x24

    ldr x25, [sp, #64]
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp, #0]
    add sp, sp, #112
    ret

.Lerr_dlopen:
    adrp x0, .Ls_e_dlopen@PAGE
    add x0, x0, .Ls_e_dlopen@PAGEOFF
    b .Ldie
.Lerr_dlsym:
    adrp x0, .Ls_e_dlsym@PAGE
    add x0, x0, .Ls_e_dlsym@PAGEOFF
    b .Ldie
.Lerr_open:
    adrp x0, .Ls_e_open@PAGE
    add x0, x0, .Ls_e_open@PAGEOFF
    b .Ldie
.Lerr_read:
    adrp x0, .Ls_e_read@PAGE
    add x0, x0, .Ls_e_read@PAGEOFF
    b .Ldie
.Lerr_comp:
    adrp x0, .Ls_e_comp@PAGE
    add x0, x0, .Ls_e_comp@PAGEOFF
    b .Ldie
.Lerr_exec:
    adrp x0, .Ls_e_exec@PAGE
    add x0, x0, .Ls_e_exec@PAGEOFF
    b .Ldie
.Lerr_vis_rej:
    adrp x0, .Ls_e_vis_rej@PAGE
    add x0, x0, .Ls_e_vis_rej@PAGEOFF
    b .Ldie
.Lerr_vis_ok:
    adrp x0, .Ls_e_vis_ok@PAGE
    add x0, x0, .Ls_e_vis_ok@PAGEOFF
    b .Ldie
.Lerr_vis_val:
    adrp x0, .Ls_e_vis_val@PAGE
    add x0, x0, .Ls_e_vis_val@PAGEOFF
    b .Ldie
.Lerr_dlclose:
    adrp x0, .Ls_e_dlclose@PAGE
    add x0, x0, .Ls_e_dlclose@PAGEOFF
    b .Ldie

.globl _main
_main:
    sub sp, sp, #80
    stp x29, x30, [sp, #0]
    add x29, sp, #0
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]

    cmp w0, #4
    b.ge 1f
    adrp x0, .Ls_usage@PAGE
    add x0, x0, .Ls_usage@PAGEOFF
    b .Ldie
1:
    mov x23, x1

    ldr x0, [x23, #8]
    mov w1, #6
    bl _dlopen
    cbz x0, .Lerr_dlopen
    mov x19, x0

    mov x0, x19
    adrp x1, .Ls_sym_comp@PAGE
    add x1, x1, .Ls_sym_comp@PAGEOFF
    bl _dlsym
    cbz x0, .Lerr_dlsym
    mov x20, x0

    mov x0, x19
    adrp x1, .Ls_sym_exec@PAGE
    add x1, x1, .Ls_sym_exec@PAGEOFF
    bl _dlsym
    cbz x0, .Lerr_dlsym
    mov x21, x0

    mov x0, x19
    adrp x1, .Ls_sym_free@PAGE
    add x1, x1, .Ls_sym_free@PAGEOFF
    bl _dlsym
    cbz x0, .Lerr_dlsym
    mov x22, x0

    // Check 1: std_checks.r (16x reuse)
    ldr x0, [x23, #16]
    mov x1, x20
    mov x2, x21
    mov x3, x22
    bl .Lrun_embedded

    // Check 2: structures.r (16x reuse)
    ldr x0, [x23, #24]
    mov x1, x20
    mov x2, x21
    mov x3, x22
    bl .Lrun_embedded

    // Check 3: pub(test) flag 8192 -> 41
    adrp x0, .Ls_vis1@PAGE
    add x0, x0, .Ls_vis1@PAGEOFF
    adrp x1, .Ls_vis1_end@PAGE
    add x1, x1, .Ls_vis1_end@PAGEOFF
    sub x1, x1, x0
    mov x2, #41
    mov x3, x20
    mov x4, x21
    mov x5, x22
    bl .Lcheck_vis_flag

    // Check 4: testable + priv flag 8192 -> 99
    adrp x0, .Ls_vis2@PAGE
    add x0, x0, .Ls_vis2@PAGEOFF
    adrp x1, .Ls_vis2_end@PAGE
    add x1, x1, .Ls_vis2_end@PAGEOFF
    sub x1, x1, x0
    mov x2, #99
    mov x3, x20
    mov x4, x21
    mov x5, x22
    bl .Lcheck_vis_flag

    mov x0, x19
    bl _dlclose
    cbnz w0, .Lerr_dlclose

    adrp x0, .Ls_ok@PAGE
    add x0, x0, .Ls_ok@PAGEOFF
    bl _printf

    mov w0, #0
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp, #0]
    add sp, sp, #80
    ret
