// Darwin/arm64 pure-ASM regression test for the lifetime of the ordinary JIT arena.
// Replaces tests/py/reload.py with zero Python and zero C.
// Usage: rush reload <path/to/librush_asm.dylib>

.section __TEXT,__cstring,cstring_literals
.align 2
.Ls_usage:      .asciz "usage: rush reload <librush_asm.dylib>\n"
.Ls_sym_comp:   .asciz "rush_asm_compile"
.Ls_sym_exec:   .asciz "rush_asm_exec"
.Ls_sym_free:   .asciz "rush_asm_free"
.Ls_e_dlopen:   .asciz "dlopen failed\n"
.Ls_e_dlsym:    .asciz "dlsym failed\n"
.Ls_e_compile:  .asciz "rush_asm_compile failed\n"
.Ls_e_exec:     .asciz "rush_asm_exec failed or wrong result\n"
.Ls_e_dlclose:  .asciz "dlclose failed\n"
.Ls_e_resident: .asciz "library still resident after dlclose\n"
.Ls_e_rusage:   .asciz "getrusage failed\n"
.Ls_e_leak:     .asciz "unexpected peak memory growth after dlclose\n"
.Ls_summary:    .asciz "40 reloads after warm-up: peak RSS grew by %.2f MiB\n"

.section __TEXT,__const
.align 2
.Ls_prog:
    .ascii "fn touch() -> int {\n"
    .ascii "    mut total = 0\n"
    .ascii "    for i in irange(0, 12) {\n"
    .ascii "        mut a = i64_buf(32764)\n"
    .ascii "        if a[0] != 0 || a[32763] != 0 { return -1 }\n"
    .ascii "        buf_fill(a, i+1)\n"
    .ascii "        total += a[37]\n"
    // A region of its own each time, and one object larger than a chunk
    .ascii "        region {\n"
    .ascii "            mut r = i64_buf(4096 + i)\n"
    .ascii "            if r[i] != 0 { return -2 }\n"
    .ascii "            r[i] = 5\n"
    .ascii "        }\n"
    .ascii "    }\n"
    .ascii "    mut big = i64_buf(1048576)\n"
    .ascii "    if big[1048575] != 0 { return -3 }\n"
    .ascii "    big[1048575] = 1\n"
    .ascii "    return total\n"
    .ascii "}\n"
    .ascii "touch()\n"
.Ls_prog_end:
    .byte 0

.align 3
.Lconst_mib:
    .double 1048576.0

.text
.p2align 2

// Helper: print message in x0 to stderr (fd 2) and exit(1).
.Ldie:
    mov x19, x0
    bl _strlen
    mov x2, x0
    mov x1, x19
    mov w0, #2
    bl _write
    mov w0, #1
    bl _exit

// execute_once(const char *dylib_path)
.Lexecute_once:
    sub sp, sp, #112
    stp x29, x30, [sp, #0]
    add x29, sp, #0
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    str x25, [sp, #64]

    mov x19, x0                    // path

    // dlopen(path, RTLD_NOW | RTLD_LOCAL = 6)
    mov x0, x19
    mov w1, #6
    bl _dlopen
    cbz x0, .Lerr_dlopen
    mov x20, x0                    // handle

    // dlsym rush_asm_compile
    mov x0, x20
    adrp x1, .Ls_sym_comp@PAGE
    add x1, x1, .Ls_sym_comp@PAGEOFF
    bl _dlsym
    cbz x0, .Lerr_dlsym
    mov x21, x0

    // dlsym rush_asm_exec
    mov x0, x20
    adrp x1, .Ls_sym_exec@PAGE
    add x1, x1, .Ls_sym_exec@PAGEOFF
    bl _dlsym
    cbz x0, .Lerr_dlsym
    mov x22, x0

    // dlsym rush_asm_free
    mov x0, x20
    adrp x1, .Ls_sym_free@PAGE
    add x1, x1, .Ls_sym_free@PAGEOFF
    bl _dlsym
    cbz x0, .Lerr_dlsym
    mov x23, x0

    // prog = rush_asm_compile(prog_src, prog_len, 0)
    adrp x0, .Ls_prog@PAGE
    add x0, x0, .Ls_prog@PAGEOFF
    adrp x1, .Ls_prog_end@PAGE
    add x1, x1, .Ls_prog_end@PAGEOFF
    sub x1, x1, x0
    mov w2, #0
    blr x21
    cbz x0, .Lerr_compile
    mov x24, x0                    // prog

    // Execute twice and check result == [0, 0, 78, ...]
    mov w25, #2
.Lexec_loop:
    add x1, sp, #80                // int64_t result[4]
    stp xzr, xzr, [x1]
    stp xzr, xzr, [x1, #16]
    mov x0, x24
    blr x22
    cbnz w0, .Lerr_exec
    ldr x9, [sp, #80]
    cbnz x9, .Lerr_exec
    ldr x9, [sp, #88]
    cbnz x9, .Lerr_exec
    ldr x9, [sp, #96]
    cmp x9, #78
    b.ne .Lerr_exec
    subs w25, w25, #1
    b.ne .Lexec_loop

    // rush_asm_free(prog)
    mov x0, x24
    blr x23

    // dlclose(handle)
    mov x0, x20
    bl _dlclose
    cbnz w0, .Lerr_dlclose

    // dlopen(path, RTLD_NOLOAD | RTLD_NOW = 0x10 | 0x2 = 18) must be NULL
    mov x0, x19
    mov w1, #18
    bl _dlopen
    cbnz x0, .Lerr_resident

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
.Lerr_compile:
    adrp x0, .Ls_e_compile@PAGE
    add x0, x0, .Ls_e_compile@PAGEOFF
    b .Ldie
.Lerr_exec:
    adrp x0, .Ls_e_exec@PAGE
    add x0, x0, .Ls_e_exec@PAGEOFF
    b .Ldie
.Lerr_dlclose:
    adrp x0, .Ls_e_dlclose@PAGE
    add x0, x0, .Ls_e_dlclose@PAGEOFF
    b .Ldie
.Lerr_resident:
    adrp x0, .Ls_e_resident@PAGE
    add x0, x0, .Ls_e_resident@PAGEOFF
    b .Ldie
.Lerr_rusage:
    adrp x0, .Ls_e_rusage@PAGE
    add x0, x0, .Ls_e_rusage@PAGEOFF
    b .Ldie
.Lerr_leak:
    adrp x0, .Ls_e_leak@PAGE
    add x0, x0, .Ls_e_leak@PAGEOFF
    b .Ldie

.globl _main
_main:
    sub sp, sp, #240
    stp x29, x30, [sp, #0]
    add x29, sp, #0
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]

    cmp w0, #2
    b.ge 1f
    adrp x0, .Ls_usage@PAGE
    add x0, x0, .Ls_usage@PAGEOFF
    b .Ldie
1:
    ldr x19, [x1, #8]              // argv[1] = dylib path

    // 5 warm-up reloads
    mov w20, #5
.Lwarm:
    mov x0, x19
    bl .Lexecute_once
    subs w20, w20, #1
    b.ne .Lwarm

    // baseline = rusage.ru_maxrss (offset 32 on Darwin arm64)
    mov w0, #0                     // RUSAGE_SELF
    add x1, sp, #48
    bl _getrusage
    cbnz w0, .Lerr_rusage
    ldr x21, [sp, #80]             // sp + 48 + 32

    // 40 measured reloads
    mov w20, #40
.Lmeas:
    mov x0, x19
    bl .Lexecute_once
    subs w20, w20, #1
    b.ne .Lmeas

    // after = rusage.ru_maxrss
    mov w0, #0
    add x1, sp, #48
    bl _getrusage
    cbnz w0, .Lerr_rusage
    ldr x22, [sp, #80]

    subs x22, x22, x21             // growth in bytes
    csel x22, xzr, x22, mi

    // printf("%.2f MiB", growth / 1048576.0)
    scvtf d0, x22
    adrp x9, .Lconst_mib@PAGE
    ldr d1, [x9, .Lconst_mib@PAGEOFF]
    fdiv d0, d0, d1
    // Darwin arm64 varargs: double passed on stack at [sp]
    str d0, [sp, #208]
    adrp x0, .Ls_summary@PAGE
    add x0, x0, .Ls_summary@PAGEOFF
    // Copy varargs to stack pointer slot for _printf on Apple arm64
    sub sp, sp, #16
    str d0, [sp]
    bl _printf
    add sp, sp, #16

    // Check growth <= 16 MiB (16777216)
    mov x9, #0x01000000
    cmp x22, x9
    b.gt .Lerr_leak

    mov w0, #0
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp, #0]
    add sp, sp, #240
    ret
