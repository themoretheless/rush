// Shared compiler diagnostic labels, JSON keys and error catalogue.
.section __TEXT,__cstring,cstring_literals
.p2align 2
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

.Ld_c_e000: .asciz "E000"
.Ld_m_e000: .asciz "compilation failed"
.Ld_h_e000: .asciz "check syntax, types, and mutability around the highlighted token"

.Ld_c_e001: .asciz "E001"
.Ld_m_e001: .asciz "unexpected token or syntax error"
.Ld_h_e001: .asciz "check delimiters, commas, and statement syntax at this position"

.Ld_c_e002: .asciz "E002"
.Ld_m_e002: .asciz "nesting too deep"
.Ld_h_e002: .asciz "split the expression, type, or block into smaller named pieces"

.Ld_c_e003: .asciz "E003"
.Ld_m_e003: .asciz "numeric unit suffixes (like 90deg) are not supported"
.Ld_h_e003: .asciz "use explicit conversion calls instead (e.g. radians(90.0) from std/math)"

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

.Ld_c_e015: .asciz "E015"
.Ld_m_e015: .asciz "variable is not declared on every path to this use"
.Ld_h_e015: .asciz "declare it before the branch or loop, or in every branch; a `let` of another type inside a branch or loop names a new variable there"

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
.p2align 3
// Table entries: (u64 code, const char *code_str, const char *msg, const char *help)
.Ldiag_table:
    .quad ERR_SYNTAX,        .Ld_c_e001, .Ld_m_e001, .Ld_h_e001
    .quad ERR_NESTING,       .Ld_c_e002, .Ld_m_e002, .Ld_h_e002
    .quad ERR_NUM_SUFFIX,    .Ld_c_e003, .Ld_m_e003, .Ld_h_e003
    .quad ERR_UNDEFINED,     .Ld_c_e010, .Ld_m_e010, .Ld_h_e010
    .quad ERR_USE_AFTER_MOVE,.Ld_c_e011, .Ld_m_e011, .Ld_h_e011
    .quad ERR_IMMUTABLE,     .Ld_c_e012, .Ld_m_e012, .Ld_h_e012
    .quad ERR_PRIVATE,       .Ld_c_e013, .Ld_m_e013, .Ld_h_e013
    .quad ERR_DUPLICATE,     .Ld_c_e014, .Ld_m_e014, .Ld_h_e014
    .quad ERR_UNDECLARED,    .Ld_c_e015, .Ld_m_e015, .Ld_h_e015
    .quad ERR_TYPE_MISMATCH, .Ld_c_e020, .Ld_m_e020, .Ld_h_e020
    .quad ERR_ARITY,         .Ld_c_e021, .Ld_m_e021, .Ld_h_e021
    .quad ERR_FIELD,         .Ld_c_e022, .Ld_m_e022, .Ld_h_e022
    .quad ERR_REGION_ESCAPE, .Ld_c_e030, .Ld_m_e030, .Ld_h_e030
    .quad ERR_MUT_ALIAS,     .Ld_c_e031, .Ld_m_e031, .Ld_h_e031
    .quad ERR_CONCURRENCY,   .Ld_c_e032, .Ld_m_e032, .Ld_h_e032
    .quad ERR_SCOPE_ESCAPE,  .Ld_c_e033, .Ld_m_e033, .Ld_h_e033
    .quad -1,                .Ld_c_e000, .Ld_m_e000, .Ld_h_e000
