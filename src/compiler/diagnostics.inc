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
.Ld_json_tok:   .asciz "\",\"token\":\""
.Ld_json_sug:   .asciz "\",\"suggestion\":\""
.Ld_json_exp:   .asciz "\",\"expected\":\""
.Ld_json_got:   .asciz "\",\"got\":\""
.Ld_json_8:     .asciz "\"}\n"
.Ld_sug_pre:    .asciz " = help: did you mean `"
.Ld_sug_post:   .asciz "`?\n"
.Ld_note_exp:   .asciz " = note: expected `"
.Ld_note_got:   .asciz "`, found `"
.Ld_note_end:   .asciz "`\n"
.Ld_ty_int:     .asciz "int"
.Ld_ty_float:   .asciz "float"
.Ld_ty_atomic:  .asciz "AtomicI64"
.Ld_ty_chan:    .asciz "chan"
.Ld_ty_i64buf:  .asciz "i64_buf"
.Ld_ty_f64buf:  .asciz "f64_buf"
.Ld_ty_u8buf:   .asciz "u8_buf"
.Ld_ty_str:     .asciz "str"
.Ld_ty_f32buf:  .asciz "f32_buf"
.Ld_ty_range:   .asciz "range"
.Ld_ty_unk:     .asciz "unknown"
.Ld_ty_task:    .asciz "Task<"
.Ld_ty_gt:      .asciz ">"
.Ld_ty_ro:      .asciz "readonly "
.Ld_ty_arr:     .asciz "[]"
.Ld_exp_pre:    .asciz "  = help: "
.Ld_exp_unk:    .asciz "rush: unknown error code\n"
.Ld_hex_digits: .asciz "0123456789abcdef"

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

.Ld_c_e014: .asciz "E014"
.Ld_m_e014: .asciz "duplicate function or type definition"
.Ld_h_e014: .asciz "rename one of the declarations so each top-level fn, struct, or enum has a unique name"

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
    .quad ERR_DUPLICATE,     .Ld_c_e014, .Ld_m_e014, .Ld_h_e014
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

// Emit w0 copies of byte w1 (' ' or '^') to fd 2 (buffered single write)
// Write human-readable Rush type name for w0 (x19 = RushComp*) to fd 2.
.Ldiag_write_type:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov w20, w0
    tbz w20, #14, .Ldwt_ro
    mov w0, #2
    adrp x1, .Ld_ty_task@PAGE
    add x1, x1, .Ld_ty_task@PAGEOFF
    bl _rush_write_cstr
    bic w0, w20, #TY_TASK
    bl .Ldiag_write_type
    mov w0, #2
    adrp x1, .Ld_ty_gt@PAGE
    add x1, x1, .Ld_ty_gt@PAGEOFF
    bl _rush_write_cstr
    b .Ldwt_done
.Ldwt_ro:
    tbz w20, #13, .Ldwt_arr
    mov w0, #2
    adrp x1, .Ld_ty_ro@PAGE
    add x1, x1, .Ld_ty_ro@PAGEOFF
    bl _rush_write_cstr
    bic w0, w20, #TY_CONST
    bl .Ldiag_write_type
    b .Ldwt_done
.Ldwt_arr:
    tbz w20, #15, .Ldwt_base
    bic w0, w20, #TY_ARRAY
    bl .Ldiag_write_type
    mov w0, #2
    adrp x1, .Ld_ty_arr@PAGE
    add x1, x1, .Ld_ty_arr@PAGEOFF
    bl _rush_write_cstr
    b .Ldwt_done
.Ldwt_base:
    cmp w20, #TY_STRUCT_BASE
    b.hs .Ldwt_struct
    cmp w20, #0
    b.ne 1f
    adrp x1, .Ld_ty_int@PAGE
    add x1, x1, .Ld_ty_int@PAGEOFF
    b .Ldwt_cstr
1:
    cmp w20, #1
    b.ne 2f
    adrp x1, .Ld_ty_float@PAGE
    add x1, x1, .Ld_ty_float@PAGEOFF
    b .Ldwt_cstr
2:
    cmp w20, #3
    b.ne 3f
    adrp x1, .Ld_ty_atomic@PAGE
    add x1, x1, .Ld_ty_atomic@PAGEOFF
    b .Ldwt_cstr
3:
    cmp w20, #4
    b.ne 4f
    adrp x1, .Ld_ty_chan@PAGE
    add x1, x1, .Ld_ty_chan@PAGEOFF
    b .Ldwt_cstr
4:
    cmp w20, #5
    b.ne 5f
    adrp x1, .Ld_ty_i64buf@PAGE
    add x1, x1, .Ld_ty_i64buf@PAGEOFF
    b .Ldwt_cstr
5:
    cmp w20, #6
    b.ne 6f
    adrp x1, .Ld_ty_f64buf@PAGE
    add x1, x1, .Ld_ty_f64buf@PAGEOFF
    b .Ldwt_cstr
6:
    cmp w20, #7
    b.ne 7f
    adrp x1, .Ld_ty_u8buf@PAGE
    add x1, x1, .Ld_ty_u8buf@PAGEOFF
    b .Ldwt_cstr
7:
    cmp w20, #8
    b.ne 8f
    adrp x1, .Ld_ty_str@PAGE
    add x1, x1, .Ld_ty_str@PAGEOFF
    b .Ldwt_cstr
8:
    cmp w20, #10
    b.ne 9f
    adrp x1, .Ld_ty_f32buf@PAGE
    add x1, x1, .Ld_ty_f32buf@PAGEOFF
    b .Ldwt_cstr
9:
    cmp w20, #11
    b.ne 10f
    adrp x1, .Ld_ty_range@PAGE
    add x1, x1, .Ld_ty_range@PAGEOFF
    b .Ldwt_cstr
10:
    adrp x1, .Ld_ty_unk@PAGE
    add x1, x1, .Ld_ty_unk@PAGEOFF
.Ldwt_cstr:
    mov w0, #2
    bl _rush_write_cstr
    b .Ldwt_done
.Ldwt_struct:
    sub w9, w20, #TY_STRUCT_BASE
    ldr x10, [x19, #COMP_NSTRUCTS]
    cmp x9, x10
    b.hs 10b
    mov x10, #COMP_STRUCTS_OFF
    add x10, x19, x10
    add x10, x10, x9, lsl #11
    ldr x1, [x10, #SDEF_PTR_OFF]
    ldr w2, [x10, #SDEF_LEN_OFF]
    cbz x1, 10b
    cbz w2, 10b
    mov w0, #2
    bl _rush_write_buf
.Ldwt_done:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.Ldiag_repeat_char:
    cbz w0, .Ldr_ret
    stp x29, x30, [sp, #-288]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    cmp w0, #256
    mov w20, #256
    csel w20, w0, w20, ls
    add x21, sp, #32
    mov x9, #0
1:
    strb w1, [x21, x9]
    add x9, x9, #1
    cmp w9, w20
    b.lo 1b
    mov w0, #2
    mov x1, x21
    mov x2, x20
    bl _rush_write_buf
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #288
.Ldr_ret:
    ret

// Write JSON-escaped slice (x0=ptr, x1=len, capped at 128 bytes) to fd 2.
.Ldiag_write_json_escaped:
    cbz x0, .Lwje_ret
    cbz x1, .Lwje_ret
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    sub sp, sp, #800
    cmp x1, #128
    mov x19, #128
    csel x19, x1, x19, ls       // input len (<=128)
    mov x20, x0                 // input ptr
    mov x21, sp                 // output buf (max 128 * 6 = 768 bytes <= 800)
    mov x22, #0                 // out len
    mov x23, #0                 // i
    adrp x24, .Ld_hex_digits@PAGE
    add x24, x24, .Ld_hex_digits@PAGEOFF
.Lwje_loop:
    cmp x23, x19
    b.hs .Lwje_flush
    ldrb w9, [x20, x23]
    add x23, x23, #1
    cmp w9, #34                 // '"'
    b.eq .Lwje_esc_q
    cmp w9, #92                 // '\\'
    b.eq .Lwje_esc_bs
    cmp w9, #10                 // '\n'
    b.eq .Lwje_esc_n
    cmp w9, #13                 // '\r'
    b.eq .Lwje_esc_r
    cmp w9, #9                  // '\t'
    b.eq .Lwje_esc_t
    cmp w9, #32
    b.lo .Lwje_esc_ctrl
    strb w9, [x21, x22]
    add x22, x22, #1
    b .Lwje_check_flush
.Lwje_esc_q:
    mov w10, #92
    strb w10, [x21, x22]
    add x22, x22, #1
    mov w10, #34
    strb w10, [x21, x22]
    add x22, x22, #1
    b .Lwje_check_flush
.Lwje_esc_bs:
    mov w10, #92
    strb w10, [x21, x22]
    add x22, x22, #1
    strb w10, [x21, x22]
    add x22, x22, #1
    b .Lwje_check_flush
.Lwje_esc_n:
    mov w10, #92
    strb w10, [x21, x22]
    add x22, x22, #1
    mov w10, #110               // 'n'
    strb w10, [x21, x22]
    add x22, x22, #1
    b .Lwje_check_flush
.Lwje_esc_r:
    mov w10, #92
    strb w10, [x21, x22]
    add x22, x22, #1
    mov w10, #114               // 'r'
    strb w10, [x21, x22]
    add x22, x22, #1
    b .Lwje_check_flush
.Lwje_esc_t:
    mov w10, #92
    strb w10, [x21, x22]
    add x22, x22, #1
    mov w10, #116               // 't'
    strb w10, [x21, x22]
    add x22, x22, #1
    b .Lwje_check_flush
.Lwje_esc_ctrl:
    mov w10, #92                // '\\'
    strb w10, [x21, x22]
    add x22, x22, #1
    mov w10, #117               // 'u'
    strb w10, [x21, x22]
    add x22, x22, #1
    mov w10, #48                // '0'
    strb w10, [x21, x22]
    add x22, x22, #1
    strb w10, [x21, x22]
    add x22, x22, #1
    lsr w10, w9, #4
    and w10, w10, #15
    ldrb w10, [x24, x10]
    strb w10, [x21, x22]
    add x22, x22, #1
    and w10, w9, #15
    ldrb w10, [x24, x10]
    strb w10, [x21, x22]
    add x22, x22, #1
.Lwje_check_flush:
    cmp x22, #700
    b.lo .Lwje_loop
    mov w0, #2
    mov x1, x21
    mov x2, x22
    bl _rush_write_buf
    mov x22, #0
    b .Lwje_loop
.Lwje_flush:
    cbz x22, .Lwje_done
    mov w0, #2
    mov x1, x21
    mov x2, x22
    bl _rush_write_buf
.Lwje_done:
    add sp, sp, #800
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
.Lwje_ret:
    ret

// int _rush_explain_code(const char *x0_code) -> 0 found, 1 unknown
.globl _rush_explain_code
_rush_explain_code:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    cbz x0, .Lexp_miss
    mov x19, x0
    adrp x20, .Ldiag_table@PAGE
    add x20, x20, .Ldiag_table@PAGEOFF
.Lexp_loop:
    mov x0, x19
    ldr x1, [x20, #8]
    bl _strcmp
    cbz w0, .Lexp_hit
    ldr x9, [x20]
    cmn x9, #1
    b.eq .Lexp_miss
    add x20, x20, #32
    b .Lexp_loop
.Lexp_hit:
    mov w0, #1
    adrp x1, .Ld_err_pre@PAGE
    add x1, x1, .Ld_err_pre@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    ldr x1, [x20, #8]
    bl _rush_write_cstr
    mov w0, #1
    adrp x1, .Ld_err_mid@PAGE
    add x1, x1, .Ld_err_mid@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    ldr x1, [x20, #16]
    bl _rush_write_cstr
    mov w0, #1
    adrp x1, .Ld_nl@PAGE
    add x1, x1, .Ld_nl@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    adrp x1, .Ld_exp_pre@PAGE
    add x1, x1, .Ld_exp_pre@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
    ldr x1, [x20, #24]
    bl _rush_write_cstr
    mov w0, #1
    adrp x1, .Ld_nl@PAGE
    add x1, x1, .Ld_nl@PAGEOFF
    bl _rush_write_cstr
    mov w0, #0
    b .Lexp_done
.Lexp_miss:
    mov w0, #2
    adrp x1, .Ld_exp_unk@PAGE
    add x1, x1, .Ld_exp_unk@PAGEOFF
    bl _rush_write_cstr
    mov w0, #1
.Lexp_done:
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Bounded Levenshtein distance (returns 0..3; 3 means > 2).
// x0=a_ptr, x1=a_len, x2=b_ptr, x3=b_len -> w0
.Ldiag_levenshtein:
    cbz x1, .Llev_far
    cbz x3, .Llev_far
    cmp x1, #32
    b.hi .Llev_far
    cmp x3, #32
    b.hi .Llev_far
    subs x9, x1, x3
    cneg x9, x9, mi
    cmp x9, #2
    b.hi .Llev_far
    stp x29, x30, [sp, #-144]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    mov x19, x0                 // a_ptr
    mov x20, x1                 // a_len
    mov x21, x2                 // b_ptr
    mov x22, x3                 // b_len
    // prev at [sp, #48..81], cur at [sp, #96..129]
    add x9, sp, #48
    mov x10, #0
1:
    strb w10, [x9, x10]
    add x10, x10, #1
    cmp x10, x22
    b.ls 1b

    mov x11, #1                 // i = 1..a_len
.Llev_outer:
    cmp x11, x20
    b.hi .Llev_end
    add x9, sp, #48             // prev
    add x10, sp, #96            // cur
    strb w11, [x10]
    mov w16, w11                // row_min = i
    sub x12, x11, #1
    ldrb w13, [x19, x12]        // a[i-1]
    mov x14, #1                 // j = 1..b_len
.Llev_inner:
    cmp x14, x22
    b.hi .Llev_row_done
    sub x15, x14, #1
    ldrb w17, [x21, x15]        // b[j-1]
    cmp w13, w17
    cset w17, ne                // cost = (a != b)
    ldrb w12, [x9, x15]         // prev[j-1]
    add w12, w12, w17           // sub = prev[j-1] + cost
    ldrb w17, [x9, x14]         // prev[j]
    add w17, w17, #1            // del = prev[j] + 1
    cmp w17, w12
    csel w12, w17, w12, lo
    ldrb w17, [x10, x15]        // cur[j-1]
    add w17, w17, #1            // ins = cur[j-1] + 1
    cmp w17, w12
    csel w12, w17, w12, lo
    strb w12, [x10, x14]
    cmp w12, w16
    csel w16, w12, w16, lo
    add x14, x14, #1
    b .Llev_inner
.Llev_row_done:
    cmp w16, #2
    b.hi .Llev_early_far
    // Copy cur -> prev
    mov x14, #0
2:
    ldrb w12, [x10, x14]
    strb w12, [x9, x14]
    add x14, x14, #1
    cmp x14, x22
    b.ls 2b
    add x11, x11, #1
    b .Llev_outer
.Llev_end:
    add x9, sp, #48
    ldrb w0, [x9, x22]
    cmp w0, #3
    mov w1, #3
    csel w0, w0, w1, lo
    b .Llev_pop
.Llev_early_far:
    mov w0, #3
.Llev_pop:
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #144
    ret
.Llev_far:
    mov w0, #3
    ret

// Find closest symbol within edit distance 1..2 for E010.
// x19=RushComp*, x0=tok_ptr, x1=tok_len -> (x0=best_ptr or 0, x1=best_len)
.Ldiag_find_suggestion:
    cmp x1, #2
    b.lo .Lsug_none
    cmp x1, #32
    b.hi .Lsug_none
    ldrb w9, [x0]
    cmp w9, #'_'
    b.eq 1f
    orr w9, w9, #0x20
    sub w9, w9, #'a'
    cmp w9, #26
    b.hs .Lsug_none
1:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    stp x26, x27, [sp, #64]
    mov x20, x0                 // target_ptr
    mov x21, x1                 // target_len
    mov x22, #0                 // best_ptr
    mov x23, #0                 // best_len
    mov w24, #3                 // best_dist

    // 1. Scan current scope locals
    ldr x25, [x19, #COMP_SCOPE_PTR]
    cbz x25, .Lsug_fns
    ldr x26, [x19, #COMP_SCOPE_N]
    cmp x26, #MAX_LOCALS
    mov x9, #MAX_LOCALS
    csel x26, x26, x9, ls
    mov x27, #0
.Lsug_loc_loop:
    cmp x27, x26
    b.hs .Lsug_fns
    add x9, x25, x27, lsl #5
    ldr x2, [x9, #LOC_PTR_OFF]
    ldr w3, [x9, #LOC_LEN_OFF]
    cbz x2, .Lsug_loc_next
    mov x0, x20
    mov x1, x21
    bl .Ldiag_levenshtein
    cbz w0, .Lsug_loc_next
    cmp w0, w24
    b.hs .Lsug_loc_next
    mov w24, w0
    add x9, x25, x27, lsl #5
    ldr x22, [x9, #LOC_PTR_OFF]
    ldr w23, [x9, #LOC_LEN_OFF]
    cmp w24, #1
    b.eq .Lsug_done
.Lsug_loc_next:
    add x27, x27, #1
    b .Lsug_loc_loop

.Lsug_fns:
    // 2. Scan functions
    add x25, x19, #COMP_FNS_OFF
    ldr x26, [x19, #COMP_NFNS]
    cmp x26, #MAX_FNS
    mov x9, #MAX_FNS
    csel x26, x26, x9, ls
    mov x27, #0
.Lsug_fn_loop:
    cmp x27, x26
    b.hs .Lsug_structs
    add x9, x25, x27, lsl #6
    ldr x2, [x9, #FNDEF_PTR_OFF]
    ldr w3, [x9, #FNDEF_LEN_OFF]
    cbz x2, .Lsug_fn_next
    mov x0, x20
    mov x1, x21
    bl .Ldiag_levenshtein
    cbz w0, .Lsug_fn_next
    cmp w0, w24
    b.hs .Lsug_fn_next
    mov w24, w0
    add x9, x25, x27, lsl #6
    ldr x22, [x9, #FNDEF_PTR_OFF]
    ldr w23, [x9, #FNDEF_LEN_OFF]
    cmp w24, #1
    b.eq .Lsug_done
.Lsug_fn_next:
    add x27, x27, #1
    b .Lsug_fn_loop

.Lsug_structs:
    // 3. Scan structs/enums
    add x25, x19, #COMP_STRUCTS_OFF
    ldr x26, [x19, #COMP_NSTRUCTS]
    cmp x26, #MAX_STRUCTS
    mov x9, #MAX_STRUCTS
    csel x26, x26, x9, ls
    mov x27, #0
.Lsug_st_loop:
    cmp x27, x26
    b.hs .Lsug_done
    add x9, x25, x27, lsl #11
    ldr x2, [x9, #SDEF_PTR_OFF]
    ldr w3, [x9, #SDEF_LEN_OFF]
    cbz x2, .Lsug_st_next
    mov x0, x20
    mov x1, x21
    bl .Ldiag_levenshtein
    cbz w0, .Lsug_st_next
    cmp w0, w24
    b.hs .Lsug_st_next
    mov w24, w0
    add x9, x25, x27, lsl #11
    ldr x22, [x9, #SDEF_PTR_OFF]
    ldr w23, [x9, #SDEF_LEN_OFF]
    cmp w24, #1
    b.eq .Lsug_done
.Lsug_st_next:
    add x27, x27, #1
    b .Lsug_st_loop

.Lsug_done:
    mov x0, x22
    mov x1, x23
    ldp x26, x27, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #80
    ret
.Lsug_none:
    mov x0, #0
    mov x1, #0
    ret

// Find closest struct field name within edit distance 1..2 for E022.
// x19=RushComp*, x0=tok_ptr, x1=tok_len -> (x0=best_ptr or 0, x1=best_len)
.Ldiag_find_field_suggestion:
    cmp x1, #2
    b.lo .Lfsug_none
    cmp x1, #32
    b.hi .Lfsug_none
    stp x29, x30, [sp, #-96]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    stp x26, x27, [sp, #64]
    str x28, [sp, #80]
    mov x20, x0                 // target_ptr
    mov x21, x1                 // target_len
    mov x22, #0                 // best_ptr
    mov x23, #0                 // best_len
    mov w24, #3                 // best_dist
    mov x25, #COMP_STRUCTS_OFF
    add x25, x19, x25
    ldr x26, [x19, #COMP_NSTRUCTS]
    cmp x26, #MAX_STRUCTS
    mov x9, #MAX_STRUCTS
    csel x26, x26, x9, ls
    mov x27, #0                 // struct idx
.Lfsug_s_loop:
    cmp x27, x26
    b.hs .Lfsug_done
    add x28, x25, x27, lsl #11  // StructDef*
    ldr w9, [x28, #SDEF_NFIELDS_OFF]
    cmp w9, #MAX_SFIELDS
    mov w10, #MAX_SFIELDS
    csel w9, w9, w10, ls
    add x28, x28, #SDEF_FIELDS_OFF
    mov x11, #0                 // field idx
.Lfsug_f_loop:
    cmp x11, x9
    b.hs .Lfsug_s_next
    add x12, x28, x11, lsl #5   // SFLD_SIZE = 32
    ldr x2, [x12, #SFLD_PTR_OFF]
    ldr w3, [x12, #SFLD_LEN_OFF]
    cbz x2, .Lfsug_f_next
    stp x9, x11, [sp, #-16]!
    mov x0, x20
    mov x1, x21
    bl .Ldiag_levenshtein
    ldp x9, x11, [sp], #16
    cbz w0, .Lfsug_f_next
    cmp w0, w24
    b.hs .Lfsug_f_next
    mov w24, w0
    add x12, x28, x11, lsl #5
    ldr x22, [x12, #SFLD_PTR_OFF]
    ldr w23, [x12, #SFLD_LEN_OFF]
    cmp w24, #1
    b.eq .Lfsug_done
.Lfsug_f_next:
    add x11, x11, #1
    b .Lfsug_f_loop
.Lfsug_s_next:
    add x27, x27, #1
    b .Lfsug_s_loop
.Lfsug_done:
    mov x0, x22
    mov x1, x23
    ldr x28, [sp, #80]
    ldp x26, x27, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #96
    ret
.Lfsug_none:
    mov x0, #0
    mov x1, #0
    ret

// Called from .Lcmp_jit_err:
// x19 = RushComp*, x20 = src, x21 = src_len, w22 = flags
.Lemit_diagnostic:
    stp x29, x30, [sp, #-112]!
    mov x29, sp
    stp x23, x24, [sp, #16]
    stp x25, x26, [sp, #32]
    stp x27, x28, [sp, #48]

    mov w9, #(64 | 32 | 16 | 2)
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
    str xzr, [sp, #80]          // sug_ptr = 0
    str xzr, [sp, #88]          // sug_len = 0
    cmp x12, #ERR_UNDEFINED
    b.ne 410f
    add x0, x20, x24
    mov x1, x23
    bl .Ldiag_find_suggestion
    stp x0, x1, [sp, #80]
    b 41f
410:
    cmp x12, #ERR_FIELD
    b.ne 41f
    add x0, x20, x24
    mov x1, x23
    bl .Ldiag_find_field_suggestion
    stp x0, x1, [sp, #80]
41:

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
    adrp x1, .Ld_json_tok@PAGE
    add x1, x1, .Ld_json_tok@PAGEOFF
    bl _rush_write_cstr
    add x0, x20, x24
    mov x1, x23
    bl .Ldiag_write_json_escaped

    ldp x0, x1, [sp, #80]
    cbz x0, 42f
    mov w0, #2
    adrp x1, .Ld_json_sug@PAGE
    add x1, x1, .Ld_json_sug@PAGEOFF
    bl _rush_write_cstr
    ldp x0, x1, [sp, #80]
    bl .Ldiag_write_json_escaped
42:
    ldr x9, [x19, #COMP_ERR_EXP_TY]
    ldr x10, [x19, #COMP_ERR_ACT_TY]
    cbz x9, 43f
    cbz x10, 43f
    mov w0, #2
    adrp x1, .Ld_json_exp@PAGE
    add x1, x1, .Ld_json_exp@PAGEOFF
    bl _rush_write_cstr
    ldr x9, [x19, #COMP_ERR_EXP_TY]
    sub w0, w9, #1
    bl .Ldiag_write_type
    mov w0, #2
    adrp x1, .Ld_json_got@PAGE
    add x1, x1, .Ld_json_got@PAGEOFF
    bl _rush_write_cstr
    ldr x10, [x19, #COMP_ERR_ACT_TY]
    sub w0, w10, #1
    bl .Ldiag_write_type
43:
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

    // Note expected/actual types when recorded for E020.
    ldr x9, [x19, #COMP_ERR_EXP_TY]
    ldr x10, [x19, #COMP_ERR_ACT_TY]
    cbz x9, 63f
    cbz x10, 63f
    ldr x0, [sp, #72]
    mov w1, #' '
    bl .Ldiag_repeat_char
    mov w0, #2
    adrp x1, .Ld_note_exp@PAGE
    add x1, x1, .Ld_note_exp@PAGEOFF
    bl _rush_write_cstr
    ldr x9, [x19, #COMP_ERR_EXP_TY]
    sub w0, w9, #1
    bl .Ldiag_write_type
    mov w0, #2
    adrp x1, .Ld_note_got@PAGE
    add x1, x1, .Ld_note_got@PAGEOFF
    bl _rush_write_cstr
    ldr x10, [x19, #COMP_ERR_ACT_TY]
    sub w0, w10, #1
    bl .Ldiag_write_type
    mov w0, #2
    adrp x1, .Ld_note_end@PAGE
    add x1, x1, .Ld_note_end@PAGEOFF
    bl _rush_write_cstr
63:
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

    ldp x0, x1, [sp, #80]
    cbz x0, .Led_done
    ldr x0, [sp, #72]
    mov w1, #' '
    bl .Ldiag_repeat_char
    mov w0, #2
    adrp x1, .Ld_sug_pre@PAGE
    add x1, x1, .Ld_sug_pre@PAGEOFF
    bl _rush_write_cstr
    mov w0, #2
    ldp x1, x2, [sp, #80]
    bl _rush_write_buf
    mov w0, #2
    adrp x1, .Ld_sug_post@PAGE
    add x1, x1, .Ld_sug_post@PAGEOFF
    bl _rush_write_cstr

.Led_done:
    ldp x27, x28, [sp, #48]
    ldp x25, x26, [sp, #32]
    ldp x23, x24, [sp, #16]
    ldp x29, x30, [sp], #112
    ret
