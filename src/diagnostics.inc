// Diagnostic formatting for humans (`rustc`-style) and AI (`--error-format json` / `--ai`).
// Preserves `line L, column C` and `argument P` substrings for existing CLI tests.

.section __TEXT,__cstring,cstring_literals
.align 2
.Ld_err_pre:    .asciz "error["
.Ld_err_mid:    .asciz "]: "
.Ld_lparen:     .asciz " (line "
.Ld_col:        .asciz ", column "
.Ld_arg:        .asciz ", incompatible type for argument "
.Ld_rparen_nl:  .asciz "), source byte "
.Ld_pipe:       .asciz " | "
.Ld_nl:         .asciz "\n"
.Ld_help_pre:   .asciz " = help: "

.Ld_json_0:     .asciz "{\"code\":\""
.Ld_json_1:     .asciz "\",\"severity\":\"error\",\"line\":"
.Ld_json_2:     .asciz ",\"column\":"
.Ld_json_3:     .asciz ",\"byte_start\":"
.Ld_json_4:     .asciz ",\"byte_end\":"
.Ld_json_5:     .asciz ",\"param\":"
.Ld_json_6:     .asciz ",\"message\":\""
.Ld_json_7:     .asciz "\",\"help\":\""
.Ld_json_8:     .asciz "\"}\n"

.Ld_c_e000: .asciz "E000"
.Ld_m_e000: .asciz "compilation failed"
.Ld_h_e000: .asciz "check syntax, types, and mutability around the highlighted token"

.Ld_c_e001: .asciz "E001"
.Ld_m_e001: .asciz "unexpected token or syntax error"
.Ld_h_e001: .asciz "check delimiters, commas, and statement syntax at this position"

.Ld_c_e010: .asciz "E010"
.Ld_m_e010: .asciz "undefined identifier or symbol"
.Ld_h_e010: .asciz "verify the name is declared in scope and required module is imported with `use`"

.Ld_c_e011: .asciz "E011"
.Ld_m_e011: .asciz "use of moved value"
.Ld_h_e011: .asciz "mutable values move when transferred to `let` or `spawn`; use `scope { ... }` or `par_for` for temporary readonly access"

.Ld_c_e012: .asciz "E012"
.Ld_m_e012: .asciz "cannot mutate immutable (`let` / `readonly`) value"
.Ld_h_e012: .asciz "declare the binding or parameter with `mut` to allow in-place modification"

.Ld_c_e013: .asciz "E013"
.Ld_m_e013: .asciz "cannot access private method, function, or field"
.Ld_h_e013: .asciz "mark it `pub` or `pub(test)`, or unlock with `testable` under `--test`"

.Ld_c_e020: .asciz "E020"
.Ld_m_e020: .asciz "type mismatch"
.Ld_h_e020: .asciz "ensure argument, assignment, and return types match the expected type"

.Ld_c_e021: .asciz "E021"
.Ld_m_e021: .asciz "wrong number of arguments"
.Ld_h_e021: .asciz "check the function signature and pass the exact expected number of arguments"

.Ld_c_e022: .asciz "E022"
.Ld_m_e022: .asciz "unknown or invalid field access"
.Ld_h_e022: .asciz "verify the struct or record defines this field with a compatible type"

.Ld_c_e030: .asciz "E030"
.Ld_m_e030: .asciz "value cannot escape `region` block"
.Ld_h_e030: .asciz "only int/float scalars may leave `region`; allocate output buffers before `region { ... }` and write into them"

.Ld_c_e031: .asciz "E031"
.Ld_m_e031: .asciz "cannot pass the same variable to two `mut` parameters"
.Ld_h_e031: .asciz "use distinct variables for separate `mut` arguments, or mark one parameter readonly"

.Ld_c_e032: .asciz "E032"
.Ld_m_e032: .asciz "unsafe concurrency capture or transfer"
.Ld_h_e032: .asciz "only readonly (`let`), `atomic_i64`, or `chan` values may be shared across `spawn`; use `scope { ... }` or `par_for` to borrow `mut` temporarily"

.Ld_c_e033: .asciz "E033"
.Ld_m_e033: .asciz "unawaited `Task` cannot escape `scope` block"
.Ld_h_e033: .asciz "await the spawned task inside `scope { ... }` or consume it before returning from `scope`"

.section __DATA,__const
.align 3
// Table entries: (u64 code, const char *code_str, const char *msg, const char *help)
.Ldiag_table:
    .quad ERR_SYNTAX,        .Ld_c_e001, .Ld_m_e001, .Ld_h_e001
    .quad ERR_UNDEFINED,     .Ld_c_e010, .Ld_m_e010, .Ld_h_e010
    .quad ERR_USE_AFTER_MOVE,.Ld_c_e011, .Ld_m_e011, .Ld_h_e011
    .quad ERR_IMMUTABLE,     .Ld_c_e012, .Ld_m_e012, .Ld_h_e012
    .quad ERR_PRIVATE,       .Ld_c_e013, .Ld_m_e013, .Ld_h_e013
    .quad ERR_TYPE_MISMATCH, .Ld_c_e020, .Ld_m_e020, .Ld_h_e020
    .quad ERR_ARITY,         .Ld_c_e021, .Ld_m_e021, .Ld_h_e021
    .quad ERR_FIELD,         .Ld_c_e022, .Ld_m_e022, .Ld_h_e022
    .quad ERR_REGION_ESCAPE, .Ld_c_e030, .Ld_m_e030, .Ld_h_e030
    .quad ERR_MUT_ALIAS,     .Ld_c_e031, .Ld_m_e031, .Ld_h_e031
    .quad ERR_CONCURRENCY,   .Ld_c_e032, .Ld_m_e032, .Ld_h_e032
    .quad ERR_SCOPE_ESCAPE,  .Ld_c_e033, .Ld_m_e033, .Ld_h_e033
    .quad -1,                .Ld_c_e000, .Ld_m_e000, .Ld_h_e000

.section __TEXT,__text,regular,pure_instructions
.p2align 2

// Emit w0 copies of byte w1 (' ' or '^') to fd 2
.Ldiag_repeat_char:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    mov w20, w0
    strb w1, [sp, #32]
    cbz w20, 2f
1:
    cmp w20, #256
    b.ls 10f
    mov w20, #256
10:
    mov w0, #2
    add x1, sp, #32
    mov x2, #1
    bl _rush_write_buf
    sub w20, w20, #1
    cbnz w20, 1b
2:
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Called from .Lcmp_jit_err:
// x19 = RushComp*, x20 = src, x21 = src_len, w22 = flags
.Lemit_diagnostic:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x23, x24, [sp, #16]
    stp x25, x26, [sp, #32]
    stp x27, x28, [sp, #48]

    mov w9, #(64 | 16 | 2)
    tst w22, w9
    b.eq .Led_done

    ldr x9, [x19, #COMP_ERR]
    cbz x9, 1f
    sub x9, x9, #1
    str x9, [x19, #COMP_POS]
1:
    bl .Lcur_tok
    ldr x9, [x0, #TOK_PTR_OFF]
    ldr w23, [x0, #TOK_LEN_OFF] // tok_len
    sub x24, x9, x20            // byte_start
    cmp x24, x21
    b.hi .Led_done
    cbnz w23, 10f
    mov w23, #1
10:
    add x9, x24, x23
    cmp x9, x21
    b.ls 11f
    sub x23, x21, x24
11:
    // Compute 1-based line (x25), column (x26), and line_start (x27)
    mov x25, #1
    mov x26, #1
    mov x27, #0
    mov x9, #0
2:
    cmp x9, x24
    b.hs 3f
    ldrb w10, [x20, x9]
    add x9, x9, #1
    cmp w10, #10
    b.ne 20f
    add x25, x25, #1
    mov x26, #1
    mov x27, x9
    b 2b
20:
    and w10, w10, #0xc0
    cmp w10, #0x80
    cinc x26, x26, ne
    b 2b
3:
    // Compute line_end (x28): scan from byte_start until '\n', '\r', or src_len
    mov x28, x24
30:
    cmp x28, x21
    b.hs 31f
    ldrb w10, [x20, x28]
    cmp w10, #10
    b.eq 31f
    cmp w10, #13
    b.eq 31f
    add x28, x28, #1
    b 30b
31:

    // Look up COMP_ERR_CODE in .Ldiag_table -> x11 = entry ptr
    ldr x12, [x19, #COMP_ERR_CODE]
    adrp x11, .Ldiag_table@PAGE
    add x11, x11, .Ldiag_table@PAGEOFF
4:
    ldr x13, [x11]
    cmn x13, #1
    b.eq 40f
    cmp x13, x12
    b.eq 40f
    add x11, x11, #32
    b 4b
40:
    str x11, [sp, #64]          // save diag entry ptr

    tbz w22, #6, .Led_human

    // ---------------- JSON mode for AI (--error-format json / --ai) ----------------
    mov w0, #2
    adrp x1, .Ld_json_0@PAGE
    add x1, x1, .Ld_json_0@PAGEOFF
    bl _rush_write_cstr
    ldr x11, [sp, #64]
    ldr x1, [x11, #8]           // code_str
    mov w0, #2
    bl _rush_write_cstr

    mov w0, #2
    adrp x1, .Ld_json_1@PAGE
    add x1, x1, .Ld_json_1@PAGEOFF
    bl _rush_write_cstr
    mov w0, #2
    mov x1, x25                 // line
    bl _rush_write_u64

    mov w0, #2
    adrp x1, .Ld_json_2@PAGE
    add x1, x1, .Ld_json_2@PAGEOFF
    bl _rush_write_cstr
    mov w0, #2
    mov x1, x26                 // column
    bl _rush_write_u64

    mov w0, #2
    adrp x1, .Ld_json_3@PAGE
    add x1, x1, .Ld_json_3@PAGEOFF
    bl _rush_write_cstr
    mov w0, #2
    mov x1, x24                 // byte_start
    bl _rush_write_u64

    mov w0, #2
    adrp x1, .Ld_json_4@PAGE
    add x1, x1, .Ld_json_4@PAGEOFF
    bl _rush_write_cstr
    mov w0, #2
    add x1, x24, x23            // byte_end
    bl _rush_write_u64

    mov w0, #2
    adrp x1, .Ld_json_5@PAGE
    add x1, x1, .Ld_json_5@PAGEOFF
    bl _rush_write_cstr
    mov w0, #2
    ldr x1, [x19, #COMP_PARAM_ERR]
    bl _rush_write_u64

    mov w0, #2
    adrp x1, .Ld_json_6@PAGE
    add x1, x1, .Ld_json_6@PAGEOFF
    bl _rush_write_cstr
    ldr x11, [sp, #64]
    ldr x1, [x11, #16]          // msg
    mov w0, #2
    bl _rush_write_cstr

    mov w0, #2
    adrp x1, .Ld_json_7@PAGE
    add x1, x1, .Ld_json_7@PAGEOFF
    bl _rush_write_cstr
    ldr x11, [sp, #64]
    ldr x1, [x11, #24]          // help
    mov w0, #2
    bl _rush_write_cstr

    mov w0, #2
    adrp x1, .Ld_json_8@PAGE
    add x1, x1, .Ld_json_8@PAGEOFF
    bl _rush_write_cstr
    b .Led_done

    // ---------------- Human mode (`rustc`-style) ----------------
.Led_human:
    mov w0, #2
    adrp x1, .Ld_err_pre@PAGE
    add x1, x1, .Ld_err_pre@PAGEOFF
    bl _rush_write_cstr
    ldr x11, [sp, #64]
    ldr x1, [x11, #8]           // code_str
    mov w0, #2
    bl _rush_write_cstr
    mov w0, #2
    adrp x1, .Ld_err_mid@PAGE
    add x1, x1, .Ld_err_mid@PAGEOFF
    bl _rush_write_cstr
    ldr x11, [sp, #64]
    ldr x1, [x11, #16]          // msg
    mov w0, #2
    bl _rush_write_cstr

    mov w0, #2
    adrp x1, .Ld_lparen@PAGE
    add x1, x1, .Ld_lparen@PAGEOFF
    bl _rush_write_cstr
    mov w0, #2
    mov x1, x25                 // line
    bl _rush_write_u64
    mov w0, #2
    adrp x1, .Ld_col@PAGE
    add x1, x1, .Ld_col@PAGEOFF
    bl _rush_write_cstr
    mov w0, #2
    mov x1, x26                 // column
    bl _rush_write_u64

    ldr x9, [x19, #COMP_PARAM_ERR]
    cbz x9, 5f
    mov w0, #2
    adrp x1, .Ld_arg@PAGE
    add x1, x1, .Ld_arg@PAGEOFF
    bl _rush_write_cstr
    mov w0, #2
    ldr x1, [x19, #COMP_PARAM_ERR]
    bl _rush_write_u64
5:
    mov w0, #2
    adrp x1, .Ld_rparen_nl@PAGE
    add x1, x1, .Ld_rparen_nl@PAGEOFF
    bl _rush_write_cstr
    mov w0, #2
    mov x1, x24                 // byte_start
    bl _rush_write_u64
    mov w0, #2
    adrp x1, .Ld_nl@PAGE
    add x1, x1, .Ld_nl@PAGEOFF
    bl _rush_write_cstr

    // Compute digit width of line number (x25) -> store at [sp, #72]
    mov x9, x25
    mov x10, #0
    mov x12, #10
6:
    add x10, x10, #1
    udiv x9, x9, x12
    cbnz x9, 6b
    str x10, [sp, #72]

    // Gutter separator line: "<digits spaces> |\n"
    mov w0, w10
    mov w1, #' '
    bl .Ldiag_repeat_char
    mov w0, #2
    adrp x1, .Ld_pipe@PAGE
    add x1, x1, .Ld_pipe@PAGEOFF
    bl _rush_write_cstr
    mov w0, #2
    adrp x1, .Ld_nl@PAGE
    add x1, x1, .Ld_nl@PAGEOFF
    bl _rush_write_cstr

    // Source line: "<line> | <source_line>\n"
    mov w0, #2
    mov x1, x25
    bl _rush_write_u64
    mov w0, #2
    adrp x1, .Ld_pipe@PAGE
    add x1, x1, .Ld_pipe@PAGEOFF
    bl _rush_write_cstr
    sub x2, x28, x27            // line_len
    cbz x2, 60f
    mov w0, #2
    add x1, x20, x27
    bl _rush_write_buf
60:
    mov w0, #2
    adrp x1, .Ld_nl@PAGE
    add x1, x1, .Ld_nl@PAGEOFF
    bl _rush_write_cstr

    // Caret line: "<digits spaces> | <col-1 spaces><carets>\n"
    ldr x0, [sp, #72]
    mov w1, #' '
    bl .Ldiag_repeat_char
    mov w0, #2
    adrp x1, .Ld_pipe@PAGE
    add x1, x1, .Ld_pipe@PAGEOFF
    bl _rush_write_cstr
    sub x0, x26, #1
    mov w1, #' '
    bl .Ldiag_repeat_char

    sub x9, x28, x24            // max carets to end of line
    mov w0, w23
    cmp w0, w9
    b.ls 61f
    mov w0, w9
61:
    cbnz w0, 62f
    mov w0, #1
62:
    mov w1, #'^'
    bl .Ldiag_repeat_char
    mov w0, #2
    adrp x1, .Ld_nl@PAGE
    add x1, x1, .Ld_nl@PAGEOFF
    bl _rush_write_cstr

    // Help hint: "<digits spaces> = help: <help>\n"
    ldr x0, [sp, #72]
    mov w1, #' '
    bl .Ldiag_repeat_char
    mov w0, #2
    adrp x1, .Ld_help_pre@PAGE
    add x1, x1, .Ld_help_pre@PAGEOFF
    bl _rush_write_cstr
    ldr x11, [sp, #64]
    ldr x1, [x11, #24]
    mov w0, #2
    bl _rush_write_cstr
    mov w0, #2
    adrp x1, .Ld_nl@PAGE
    add x1, x1, .Ld_nl@PAGEOFF
    bl _rush_write_cstr

.Led_done:
    ldp x27, x28, [sp, #48]
    ldp x25, x26, [sp, #32]
    ldp x23, x24, [sp, #16]
    ldp x29, x30, [sp], #80
    ret
