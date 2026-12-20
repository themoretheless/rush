// Rush Pure ARM64 ASM CLI Entry Point
// Usage:
//   rush --version | --isa
//   rush [--disasm] [--threads N] -e '<code...>'
//   rush [--disasm] [--threads N] [--io] [--status] [--check | --emit-asm] <script.r> [-- args...]

#include "defs.inc"

.section __TEXT,__cstring,cstring_literals
.align 2
.Ls_flag_v_short:   .asciz "-V"
.Ls_flag_version:   .asciz "--version"
.Ls_version:
    .ascii "rush "
    .ascii RUSH_VERSION
    .asciz "\n"
.Ls_flag_check:     .asciz "--check"
.Ls_flag_emit:      .asciz "--emit-asm"
.Ls_flag_io:        .asciz "--io"
.Ls_flag_status:    .asciz "--status"
.Ls_flag_args:      .asciz "--"
.Ls_flag_isa:       .asciz "--isa"
.Ls_flag_disasm:    .asciz "--disasm"
.Ls_flag_threads:   .asciz "--threads"
.Ls_flag_errfmt:    .asciz "--error-format"
.Ls_flag_explain:   .asciz "--explain"
.Ls_flag_ai:        .asciz "--ai"
.Ls_flag_inspect:   .asciz "--inspect-json"
.Ls_flag_debug:     .asciz "--debug"
.Ls_flag_debug_json: .asciz "--debug-json"
.Ls_flag_code_mode: .asciz "--code-mode"
.Ls_flag_timeout_ms: .asciz "--timeout-ms"
.Ls_flag_test:       .asciz "--test"
.Ls_cm_ok_pre:      .asciz "{\"ok\":true,\"result\":"
.Ls_cm_ok_post:     .asciz "}"
.Ls_flag_target_x64: .asciz "--target=x86_64"
.Ls_target_prefix: .asciz "--target="
.Ls_flag_target_arm: .asciz "--target=arm64"
.Ls_val_json:       .asciz "json"
.Ls_val_human:      .asciz "human"
.Ls_flag_e:         .asciz "-e"
.Ls_dash:           .asciz "-"
.Ls_flag_h:         .asciz "-h"
.Ls_flag_help:      .asciz "--help"

.Ls_self_rush:        .asciz "rush"
.Ls_sub_libexec:      .asciz "libexec/"
.Ls_sub_up_lib_rush:  .asciz "../libexec/rush/"
.Ls_sub_up_libexec:   .asciz "../libexec/"
.Ls_usage:
    .asciz "Usage:\n  rush -V | --version\n  rush -h | --help\n  rush --isa\n  rush --target=arm64|--target=x86_64 [--check | --emit-asm] [-e <expr> | <script.r>]\n  rush --explain <CODE>\n  rush <tool> [args...]  (pkg, mcp, doctor, hub, test, bench, ...)\n  rush [--disasm] [--threads N] [--code-mode] [--timeout-ms MS] [--test] -e '<expr>'\n  rush [--disasm] [--threads N] [--code-mode] [--timeout-ms MS] [--test] [--io] [--status] [--debug | --debug-json] [--check | --emit-asm] <script.r | -> [-- args...]\n"
.Ls_err_read:       .asciz "rush-asm: failed to read file\n"
.Ls_err_check:      .asciz "rush-asm: compilation failed\n"
.Ls_err_eval:       .asciz "rush-asm: compile/runtime error\n"
.Ls_nl:             .asciz "\n"

.section __TEXT,__text,regular,pure_instructions
.align 2

// int _main(int x0_argc, char **x1_argv)
.globl _main
_main:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    stp x25, x26, [sp, #64]

    mov w19, w0                 // argc
    mov x20, x1                 // argv
    mov w21, #0                 // flags (bit 0 = --disasm)
    mov x22, #0                 // -e inline code ptr
    mov x23, #0                 // file path ptr
    mov w24, #0                 // show isa flag

    cmp w19, #2
    b.lt .Lusage

    cmp w19, #2
    b.ne 1f
    ldr x0, [x20, #8]
    adrp x1, .Ls_flag_version@PAGE
    add x1, x1, .Ls_flag_version@PAGEOFF
    bl _strcmp
    cbz w0, 10f
    ldr x0, [x20, #8]
    adrp x1, .Ls_flag_v_short@PAGE
    add x1, x1, .Ls_flag_v_short@PAGEOFF
    bl _strcmp
    cbnz w0, 1f
10:
    mov w0, #1
    adrp x1, .Ls_version@PAGE
    add x1, x1, .Ls_version@PAGEOFF
    bl _rush_write_cstr
    mov w0, #0
    b .Lexit
1:
    // Dispatch `rush <tool> [args...]` to `libexec/<tool>` relative to running `rush`.
    ldr x0, [x20, #8]
    add x1, x20, #8
    bl .Ltry_subcmd

    mov w25, #1                 // i = 1
.Larg_loop:
    cmp w25, w19
    b.hs .Largs_done
    ldr x26, [x20, w25, uxtw #3]

    mov x0, x26
    adrp x1, .Ls_flag_check@PAGE
    add x1, x1, .Ls_flag_check@PAGEOFF
    bl _strcmp
    cbnz w0, 1f
    orr w21, w21, #16
    b .Larg_next
1:
    mov x0, x26
    adrp x1, .Ls_flag_emit@PAGE
    add x1, x1, .Ls_flag_emit@PAGEOFF
    bl _strcmp
    cbnz w0, 1f
    orr w21, w21, #8
    b .Larg_next
1:
    mov x0, x26
    adrp x1, .Ls_flag_io@PAGE
    add x1, x1, .Ls_flag_io@PAGEOFF
    bl _strcmp
    cbnz w0, 1f
    orr w21, w21, #2
    b .Larg_next
1:
    mov x0, x26
    adrp x1, .Ls_flag_status@PAGE
    add x1, x1, .Ls_flag_status@PAGEOFF
    bl _strcmp
    cbnz w0, 1f
    orr w21, w21, #4
    b .Larg_next
1:
    mov x0, x26
    adrp x1, .Ls_flag_args@PAGE
    add x1, x1, .Ls_flag_args@PAGEOFF
    bl _strcmp
    cbnz w0, 1f
    add w25, w25, #1
    sub w0, w19, w25
    add x1, x20, w25, uxtw #3
    bl _rush_io_args
    b .Largs_done
1:
    mov x0, x26
    adrp x1, .Ls_flag_isa@PAGE
    add x1, x1, .Ls_flag_isa@PAGEOFF
    bl _strcmp
    cbnz w0, 1f
    mov w24, #1
    b .Larg_next
1:
    mov x0, x26
    adrp x1, .Ls_flag_disasm@PAGE
    add x1, x1, .Ls_flag_disasm@PAGEOFF
    bl _strcmp
    cbnz w0, 1f
    orr w21, w21, #1
    b .Larg_next
1:
    mov x0, x26
    adrp x1, .Ls_flag_target_x64@PAGE
    add x1, x1, .Ls_flag_target_x64@PAGEOFF
    bl _strcmp
    cbnz w0, 1f
    orr w21, w21, #2048
    b .Larg_next
1:
    mov x0, x26
    adrp x1, .Ls_flag_target_arm@PAGE
    add x1, x1, .Ls_flag_target_arm@PAGEOFF
    bl _strcmp
    cbnz w0, 2f
    bic w21, w21, #2048
    b .Larg_next
2:
    // Reject unknown targets before positional argument handling.
    mov x0, x26
    adrp x1, .Ls_target_prefix@PAGE
    add x1, x1, .Ls_target_prefix@PAGEOFF
    mov w2, #9
    bl _strncmp
    cbz w0, .Lusage
    mov x0, x26
    adrp x1, .Ls_flag_h@PAGE
    add x1, x1, .Ls_flag_h@PAGEOFF
    bl _strcmp
    cbz w0, .Lhelp
    mov x0, x26
    adrp x1, .Ls_flag_help@PAGE
    add x1, x1, .Ls_flag_help@PAGEOFF
    bl _strcmp
    cbz w0, .Lhelp

    mov x0, x26
    adrp x1, .Ls_flag_threads@PAGE
    add x1, x1, .Ls_flag_threads@PAGEOFF
    bl _strcmp
    cbnz w0, 3f
    add w25, w25, #1
    cmp w25, w19
    b.hs .Lusage
    ldr x0, [x20, w25, uxtw #3]
    bl _atoi
    bl _rush_set_threads
    b .Larg_next
3:
    mov x0, x26
    adrp x1, .Ls_flag_e@PAGE
    add x1, x1, .Ls_flag_e@PAGEOFF
    bl _strcmp
    cbnz w0, 4f
    add w25, w25, #1
    cmp w25, w19
    b.hs .Lusage
    ldr x22, [x20, w25, uxtw #3]
    b .Larg_next
4:
    mov x0, x26
    adrp x1, .Ls_flag_ai@PAGE
    add x1, x1, .Ls_flag_ai@PAGEOFF
    bl _strcmp
    cbnz w0, 5f
    orr w21, w21, #64
    b .Larg_next
5:
    mov x0, x26
    adrp x1, .Ls_flag_inspect@PAGE
    add x1, x1, .Ls_flag_inspect@PAGEOFF
    bl _strcmp
    cbnz w0, 50f
    orr w21, w21, #128
    orr w21, w21, #16
    b .Larg_next
50:
    mov x0, x26
    adrp x1, .Ls_flag_explain@PAGE
    add x1, x1, .Ls_flag_explain@PAGEOFF
    bl _strcmp
    cbnz w0, 519f
    add w25, w25, #1
    cmp w25, w19
    b.hs .Lusage
    ldr x0, [x20, w25, uxtw #3]
    bl _rush_explain_code
    b .Lexit
519:
    mov x0, x26
    adrp x1, .Ls_flag_errfmt@PAGE
    add x1, x1, .Ls_flag_errfmt@PAGEOFF
    bl _strcmp
    cbnz w0, 52f
    add w25, w25, #1
    cmp w25, w19
    b.hs .Lusage
    ldr x0, [x20, w25, uxtw #3]
    adrp x1, .Ls_val_json@PAGE
    add x1, x1, .Ls_val_json@PAGEOFF
    bl _strcmp
    cbnz w0, 51f
    orr w21, w21, #64
    b .Larg_next
51:
    ldr x0, [x20, w25, uxtw #3]
    adrp x1, .Ls_val_human@PAGE
    add x1, x1, .Ls_val_human@PAGEOFF
    bl _strcmp
    cbnz w0, .Lusage
    bic w21, w21, #64
    b .Larg_next
52:
    mov x0, x26
    adrp x1, .Ls_flag_debug@PAGE
    add x1, x1, .Ls_flag_debug@PAGEOFF
    bl _strcmp
    cbnz w0, 53f
    orr w21, w21, #256
    b .Larg_next
53:
    mov x0, x26
    adrp x1, .Ls_flag_debug_json@PAGE
    add x1, x1, .Ls_flag_debug_json@PAGEOFF
    bl _strcmp
    cbnz w0, 54f
    orr w21, w21, #768
    b .Larg_next
54:
    mov x0, x26
    adrp x1, .Ls_flag_code_mode@PAGE
    add x1, x1, .Ls_flag_code_mode@PAGEOFF
    bl _strcmp
    cbnz w0, 55f
    orr w21, w21, #4096
    orr w21, w21, #64
    b .Larg_next
55:
    mov x0, x26
    adrp x1, .Ls_flag_timeout_ms@PAGE
    add x1, x1, .Ls_flag_timeout_ms@PAGEOFF
    bl _strcmp
    cbnz w0, 6f
    add w25, w25, #1
    cmp w25, w19
    b.hs .Lusage
    ldr x0, [x20, w25, uxtw #3]
    bl _atoi
    sxtw x0, w0
    orr w21, w21, #0x40000000   // CLI-only flag for child execution
    bl _rush_set_timeout_ms
    b .Larg_next
6:
    mov x0, x26
    adrp x1, .Ls_flag_test@PAGE
    add x1, x1, .Ls_flag_test@PAGEOFF
    bl _strcmp
    cbnz w0, 61f
    orr w21, w21, #8192
    b .Larg_next
61:
    mov x23, x26
.Larg_next:
    add w25, w25, #1
    b .Larg_loop

.Largs_done:
    tbz w21, #12, 1f
    bic w21, w21, #2            // --code-mode always forces sandboxed no-I/O execution
1:
    cbz w24, .Lrun_code
    bl _rush_isa_report
    cbnz x22, .Lrun_code
    cbnz x23, .Lrun_code
    mov w0, #0
    b .Lexit

.Lrun_code:
    ubfx w0, w21, #6, #1
    bl _rush_set_ai_mode
    mov x25, #0                 // need_free_src = 0
    cbz x22, .Lfrom_file
    mov x0, x22
    bl _strlen
    mov x24, x0                 // src_len
    b .Ldo_eval

.Lfrom_file:
    cbz x23, .Lusage
    mov x0, x23
    bl _rush_io_set_source
    sub sp, sp, #16
    mov x0, x23
    adrp x1, .Ls_dash@PAGE
    add x1, x1, .Ls_dash@PAGEOFF
    bl _strcmp
    cbnz w0, .Lread_path
    mov x0, sp
    bl _rush_read_stdin
    b .Lread_done
.Lread_path:
    mov x0, x23
    mov x1, sp
    bl _rush_read_file
.Lread_done:
    ldr x24, [sp], #16
    cbz x0, .Lerr_read
    mov x22, x0
    mov x25, #1                 // need_free_src = 1

.Ldo_eval:
    tbz w21, #11, .Lnative_eval
    mov x0, x22
    mov x1, x24
    mov w2, w21
    bl .Lx64_cli
    mov w26, w0
    cbz x25, .Lx64_exit
    mov x0, x22
    bl _free
.Lx64_exit:
    mov w0, w26
    b .Lexit
.Lnative_eval:
    bic w21, w21, #0x40000000
    tbz w21, #4, .Lmaybe_emit
    tbnz w21, #3, .Lusage
    mov x0, x22
    mov x1, x24
    mov w2, w21
    bl _rush_asm_compile
    cmp x0, #0
    cset w26, eq
    bl _rush_asm_free
    cbz x25, 9f
    mov x0, x22
    bl _free
9:
    cbz w26, 8f
    tbnz w21, #6, 8f
    mov w0, #2
    adrp x1, .Ls_err_check@PAGE
    add x1, x1, .Ls_err_check@PAGEOFF
    bl _rush_write_cstr
8:
    mov w0, w26
    b .Lexit
.Lmaybe_emit:
    tbz w21, #3, 1f
    mov x0, x22
    mov x1, x24
    orr w2, w21, #32            // CLI may print vectors before releasing the arena
    bl _rush_asm_emit
    cmp w0, #0
    cset w26, eq
    cbz x25, 2f
    mov x0, x22
    bl _free
2:
    mov w0, w26
    b .Lexit
1:
    tbz w21, #8, 10f
    mov x0, x23
    mov x1, x22
    mov x2, x24
    mov w3, w21
    bl _rush_dbg_init
10:
    sub sp, sp, #RES_SIZE
    mov x0, x22
    mov x1, x24
    orr w2, w21, #32
    mov x3, sp
    bl _rush_asm_eval
    mov w26, w0

    cbz x25, 1f
    mov x0, x22
    bl _free
1:
    cbnz w26, .Lerr_eval_sp

    tbz w21, #2, .Lprint_result
    ldr x26, [sp, #RES_VAL_OFF]
    add sp, sp, #RES_SIZE
    tbz w21, #8, 11f
    bl _rush_dbg_finish
11:
    bl _rush_pool_shutdown
    cmp x26, #255
    mov w0, #1
    csel w0, w26, w0, ls
    b .Lexit
.Lprint_result:
    ldr x0, [sp, #RES_TY_OFF]
    cmp x0, #TY_CLI_PRINTED
    b.eq .Lprt_nl
    tbnz w21, #12, .Lprt_cm_scalar
    cmp x0, #TY_FLOAT
    b.ne .Lprt_int
    ldr d0, [sp, #RES_VAL_OFF]
    mov w0, #1
    bl _rush_write_f64
    b .Lprt_nl
.Lprt_int:
    ldr x1, [sp, #RES_VAL_OFF]
    mov w0, #1
    bl _rush_write_i64
    b .Lprt_nl
.Lprt_cm_scalar:
    mov w0, #1
    adrp x1, .Ls_cm_ok_pre@PAGE
    add x1, x1, .Ls_cm_ok_pre@PAGEOFF
    bl _rush_write_cstr
    ldr x0, [sp, #RES_TY_OFF]
    cmp x0, #TY_FLOAT
    b.ne 1f
    ldr d0, [sp, #RES_VAL_OFF]
    mov w0, #1
    bl _rush_write_f64
    b 2f
1:
    ldr x1, [sp, #RES_VAL_OFF]
    mov w0, #1
    bl _rush_write_i64
2:
    mov w0, #1
    adrp x1, .Ls_cm_ok_post@PAGE
    add x1, x1, .Ls_cm_ok_post@PAGEOFF
    bl _rush_write_cstr
.Lprt_nl:
    mov w0, #1
    adrp x1, .Ls_nl@PAGE
    add x1, x1, .Ls_nl@PAGEOFF
    bl _rush_write_cstr
    add sp, sp, #RES_SIZE

    tbz w21, #8, 12f
    bl _rush_dbg_finish
12:
    bl _rush_pool_shutdown
    mov w0, #0
    b .Lexit

.Lerr_read:
    mov w0, #2
    adrp x1, .Ls_err_read@PAGE
    add x1, x1, .Ls_err_read@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    b .Lexit

.Lerr_eval_sp:
    add sp, sp, #RES_SIZE
    tbnz w21, #6, 1f
    mov w0, #2
    adrp x1, .Ls_err_eval@PAGE
    add x1, x1, .Ls_err_eval@PAGEOFF
    bl _rush_write_cstr
1:
    tbz w21, #8, 13f
    bl _rush_dbg_finish
13:
    bl _rush_pool_shutdown
    mov w0, #1
    b .Lexit

.Lhelp:
    mov w0, #1
    adrp x1, .Ls_usage@PAGE
    add x1, x1, .Ls_usage@PAGEOFF
    bl _rush_write_cstr
    mov w0, #0
    b .Lexit

.Lusage:
    mov w0, #1
    adrp x1, .Ls_usage@PAGE
    add x1, x1, .Ls_usage@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1

.Lexit:
    ldp x25, x26, [sp, #64]
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #80
    ret

// Try dispatching `rush <tool> [args...]` to `libexec/<tool>` relative to `realpath(rush)`.
// Lookup order (relative to `<exe_dir>/`):
//   1. `libexec/<tool>`         (local build: build/rush -> build/libexec/<tool>)
//   2. `../libexec/rush/<tool>` (FHS prefix: /usr/local/bin/rush -> /usr/local/libexec/rush/<tool>)
//   3. `../libexec/<tool>`      (standalone kit: <kit>/bin/rush -> <kit>/libexec/<tool>)
// x0 = argv[1] (subcommand name), x1 = &argv[1] (argv vector for execv).
// Returns cleanly if argv[1] is not an executable tool in those locations.
.Ltry_subcmd:
    cbz x0, .Lsub_ret
    ldrb w9, [x0]
    cbz w9, .Lsub_ret
    cmp w9, #45                 // '-'
    b.eq .Lsub_ret

    // Reject names containing '/' or '.', or longer than 64 bytes.
    mov x10, x0
    mov x11, #0
.Lsub_scan:
    ldrb w9, [x10], #1
    cbz w9, .Lsub_scan_done
    cmp w9, #47                 // '/'
    b.eq .Lsub_ret
    cmp w9, #46                 // '.'
    b.eq .Lsub_ret
    add x11, x11, #1
    cmp x11, #64
    b.hi .Lsub_ret
    b .Lsub_scan
.Lsub_scan_done:
    cbz x11, .Lsub_ret

    // Save frame: callee-saved regs (64 B) + exe_buf[1024] + real_buf[1024] + stat_buf[160] + size[4]
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    sub sp, sp, #2240

    mov x19, x0                 // subcmd name
    mov x20, x1                 // &argv[1]
    mov x21, x11                // subcmd len

    // Guard against self-exec loop (`rush rush`).
    mov x0, x19
    adrp x1, .Ls_self_rush@PAGE
    add x1, x1, .Ls_self_rush@PAGEOFF
    bl _strcmp
    cbz w0, .Lsub_done

    // Resolve realpath of running `rush` binary.
    mov w9, #1024
    str w9, [sp, #2208]
    mov x0, sp                  // exe_buf
    add x1, sp, #2208           // &size
    bl __NSGetExecutablePath
    cbnz w0, .Lsub_done

    mov x0, sp                  // exe_buf
    add x1, sp, #1024           // real_buf
    bl _realpath
    cbz x0, .Lsub_done

    // Locate last '/' in real_buf and compute dir prefix length (including trailing '/').
    add x0, sp, #1024
    mov w1, #47                 // '/'
    bl _strrchr
    cbz x0, .Lsub_done
    add x22, x0, #1             // dir_end
    add x9, sp, #1024           // real_buf base
    sub x23, x22, x9            // dir_prefix_len
    mov x24, #0                 // candidate index (0..2)

.Lsub_try_loop:
    cmp x24, #0
    b.ne 1f
    adrp x9, .Ls_sub_libexec@PAGE
    add x9, x9, .Ls_sub_libexec@PAGEOFF
    mov x10, #8                 // strlen("libexec/")
    b 3f
1:
    cmp x24, #1
    b.ne 2f
    adrp x9, .Ls_sub_up_lib_rush@PAGE
    add x9, x9, .Ls_sub_up_lib_rush@PAGEOFF
    mov x10, #16                // strlen("../libexec/rush/")
    b 3f
2:
    adrp x9, .Ls_sub_up_libexec@PAGE
    add x9, x9, .Ls_sub_up_libexec@PAGEOFF
    mov x10, #11                // strlen("../libexec/")
3:
    add x11, x23, x10
    add x11, x11, x21
    add x11, x11, #1
    cmp x11, #1024
    b.hi .Lsub_next_cand

    // Append prefix and `<subcmd>\0` at real_buf + dir_prefix_len.
    str x10, [sp, #2216]        // save prefix_len across _memcpy
    mov x0, x22
    mov x1, x9
    mov x2, x10
    bl _memcpy

    ldr x10, [sp, #2216]
    add x0, x22, x10
    mov x1, x19
    add x2, x21, #1             // copy NUL too
    bl _memcpy

    // Must exist, be a regular file (S_IFREG), and be executable (X_OK).
    add x0, sp, #1024
    add x1, sp, #2048           // stat_buf
    bl _stat
    cbnz w0, .Lsub_next_cand
    ldrh w9, [sp, #2052]        // st_mode at offset 4 on Darwin arm64
    and w9, w9, #0xF000
    cmp w9, #0x8000             // S_IFREG
    b.ne .Lsub_next_cand

    add x0, sp, #1024
    mov w1, #1                  // X_OK
    bl _access
    cbnz w0, .Lsub_next_cand

    add x0, sp, #1024
    mov x1, x20
    bl _execv

.Lsub_next_cand:
    add x24, x24, #1
    cmp x24, #3
    b.lo .Lsub_try_loop

.Lsub_done:
    add sp, sp, #2240
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
.Lsub_ret:
    ret

#include "x64/cli.inc"
