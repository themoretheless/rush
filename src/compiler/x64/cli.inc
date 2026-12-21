// Darwin cross-target CLI. The host compiler emits assembly into a private
// directory. Clang links it and the system runs the resulting x86_64 Mach-O.
.section __TEXT,__cstring,cstring_literals
.Lxc_template: .asciz "/tmp/rush-x64.XXXXXX"
.Lxc_src:      .asciz "/entry.s"
.Lxc_bin:      .asciz "/entry"
.Lxc_clang:    .asciz "/usr/bin/clang"
.Lxc_arch:     .asciz "-arch"
.Lxc_cpu:      .asciz "x86_64"
.Lxc_output:   .asciz "-o"
.Lxc_status:   .asciz "--status"
.Lxc_bad:      .asciz "rush: unsupported x86_64 option combination\n"
.Lxc_failed:   .asciz "rush: x86_64 compilation or launch failed\n"
.section __TEXT,__const
.Lxc_driver:
    .incbin "src/compiler/x64/driver.s"
    .incbin "src/native/x86_64/print.s"
.Lxc_end:
.text
.p2align 2

// x0 = source, x1 = length, w2 = CLI flags. Return a process status.
// [0,16) varargs, [16,96) saved registers, [96,160) argv,
// [160,208) directory, [208,256) input path, [256,304) executable.
.Lx64_cli:
    sub sp, sp, #304
    stp x29, x30, [sp, #16]
    add x29, sp, #16
    stp x19, x20, [sp, #32]
    stp x21, x22, [sp, #48]
    stp x23, x24, [sp, #64]
    stp x25, x26, [sp, #80]
    mov x19, x0
    mov x20, x1
    mov w21, w2
    mov w9, #0x81c              // target, check, emit, status
    bic w9, w21, w9
    cbnz w9, .Lxc_invalid
    and w9, w21, #24
    cmp w9, #24
    b.eq .Lxc_invalid
    cbz w9, .Lxc_run
    mov w3, #1
    tbz w21, #4, 1f
    mov w3, #-1
1:
    bl _rush_x64_emit_fd
    cbz w0, .Lxc_fail
    mov w22, #0
    b .Lxc_done

.Lxc_run:
    add x23, sp, #160
    add x24, sp, #208
    add x25, sp, #256
    mov x0, x23
    adrp x1, .Lxc_template@PAGE
    add x1, x1, .Lxc_template@PAGEOFF
    bl _strcpy
    mov x0, x23
    bl _mkdtemp
    cbz x0, .Lxc_fail
    mov x0, x24
    mov x1, x23
    bl _strcpy
    adrp x1, .Lxc_src@PAGE
    add x1, x1, .Lxc_src@PAGEOFF
    bl _strcat
    mov x0, x25
    mov x1, x23
    bl _strcpy
    adrp x1, .Lxc_bin@PAGE
    add x1, x1, .Lxc_bin@PAGEOFF
    bl _strcat
    mov w22, #-1
    mov x0, x24
    mov w1, #0xa01              // O_WRONLY | O_CREAT | O_EXCL
    mov w9, #0600
    str x9, [sp]
    bl _open
    tbnz w0, #31, .Lxc_cleanup
    mov w26, w0
    mov x0, x19
    mov x1, x20
    mov w2, w21
    mov w3, w26
    bl _rush_x64_emit_fd
    cbz w0, .Lxc_close
    mov w0, w26
    adrp x1, .Lxc_driver@PAGE
    add x1, x1, .Lxc_driver@PAGEOFF
    adrp x19, .Lxc_end@PAGE
    add x19, x19, .Lxc_end@PAGEOFF
    sub x19, x19, x1
    mov x2, x19
    bl _write
    cmp x0, x19
    b.ne .Lxc_close
    mov w22, #0
.Lxc_close:
    mov w0, w26
    bl _close
    cbz w0, 1f
    mov w22, #-1
1:
    cbnz w22, .Lxc_cleanup
    adrp x9, .Lxc_clang@PAGE
    add x9, x9, .Lxc_clang@PAGEOFF
    adrp x10, .Lxc_arch@PAGE
    add x10, x10, .Lxc_arch@PAGEOFF
    stp x9, x10, [sp, #96]
    adrp x9, .Lxc_cpu@PAGE
    add x9, x9, .Lxc_cpu@PAGEOFF
    stp x9, x24, [sp, #112]
    adrp x9, .Lxc_output@PAGE
    add x9, x9, .Lxc_output@PAGEOFF
    stp x9, x25, [sp, #128]
    str xzr, [sp, #144]
    add x0, sp, #96
    bl _rush_run_argv
    mov w22, w0
    cbnz w22, .Lxc_cleanup
    adrp x9, .Lxc_status@PAGE
    add x9, x9, .Lxc_status@PAGEOFF
    tst w21, #4
    csel x9, x9, xzr, ne
    stp x25, x9, [sp, #96]
    str xzr, [sp, #112]
    add x0, sp, #96
    bl _rush_run_argv
    mov w22, w0
.Lxc_cleanup:
    mov x0, x25
    bl _unlink
    mov x0, x24
    bl _unlink
    mov x0, x23
    bl _rmdir
    tbz w22, #31, .Lxc_done
.Lxc_fail:
    adrp x1, .Lxc_failed@PAGE
    add x1, x1, .Lxc_failed@PAGEOFF
    b .Lxc_report
.Lxc_invalid:
    adrp x1, .Lxc_bad@PAGE
    add x1, x1, .Lxc_bad@PAGEOFF
.Lxc_report:
    mov w0, #2
    bl _rush_write_cstr
    mov w22, #1
.Lxc_done:
    mov w0, w22
    ldp x25, x26, [sp, #80]
    ldp x23, x24, [sp, #64]
    ldp x21, x22, [sp, #48]
    ldp x19, x20, [sp, #32]
    ldp x29, x30, [sp, #16]
    add sp, sp, #304
    ret
