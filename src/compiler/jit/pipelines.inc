// =========================================================================
// Pipeline Compiler: range_iter(start, end) | map(...) | filter(...) | par_sum()/par_count()/sum()/count()
// =========================================================================
#include "periodic.inc"

#define PIPE_RETS               3232
#include "pipeline_windows.inc"

.section __TEXT,__cstring,cstring_literals
.Ls_pipe_cancel_type: .asciz "CancelToken"
.section __TEXT,__text,regular,pure_instructions
.p2align 2

// Native code dereferences fields at fixed offsets. Require the embedded
// std type, its field layout and the exact recursive parent type.
.Lpipe_cancel_type:
    mov w5, #6
    b .Lpipe_std_type
.Lpipe_tensor_type:
    mov w5, #5
.Lpipe_std_type:
    bic w6, w0, #TY_CONST
    sub w0, w6, #TY_STRUCT_BASE
    ldr x1, [x19, #COMP_NSTRUCTS]
    cmp x0, x1
    b.hs 9f
    add x2, x19, #COMP_STRUCTS_OFF
    add x2, x2, x0, lsl #11
    ldr x3, [x2, #SDEF_BODY_TOK_OFF]
    ldr x4, [x19, #COMP_USER_TOK]
    cmp x3, x4
    b.hs 9f
    ldr w3, [x2, #SDEF_NFIELDS_OFF]
    cmp w3, w5
    b.ne 9f
#define PIPE_FIELD(index, ty) \
    ldr w3, [x2, #(SDEF_FIELDS_OFF + (index)*SFLD_SIZE + SFLD_TY_OFF)] ; \
    bic w3, w3, #TY_CONST ; cmp w3, ty ; b.ne 9f
    cmp w5, #6
    b.eq 1f
    ldr w3, [x2, #SDEF_IS_CONST_OFF]
    cbz w3, 9f
    PIPE_FIELD(0, TY_F64_BUF)
    PIPE_FIELD(1, TY_I64_BUF)
    PIPE_FIELD(2, TY_I64_BUF)
    PIPE_FIELD(3, TY_INT)
    PIPE_FIELD(4, TY_INT)
    ldr w3, [x2, #SDEF_LEN_OFF]
    cmp w3, #6
    b.ne 9f
    ldr x0, [x2, #SDEF_PTR_OFF]
    adrp x1, .Ls_tensor_type@PAGE
    add x1, x1, .Ls_tensor_type@PAGEOFF
    mov x2, #6
    b .Lbytes_eq
1:
    PIPE_FIELD(0, TY_INT)
    PIPE_FIELD(1, TY_INT)
    PIPE_FIELD(2, TY_INT)
    PIPE_FIELD(3, w6)
    PIPE_FIELD(4, TY_INT)
    PIPE_FIELD(5, TY_INT)
#undef PIPE_FIELD
    ldr w3, [x2, #SDEF_LEN_OFF]
    cmp w3, #11
    b.ne 9f
    ldr x0, [x2, #SDEF_PTR_OFF]
    adrp x1, .Ls_pipe_cancel_type@PAGE
    add x1, x1, .Ls_pipe_cancel_type@PAGEOFF
    mov x2, #11
    b .Lbytes_eq
9:  mov w0, #0
    ret

// An outer break/continue would skip the pops of live pipeline operands.
// Nested loops still install their own targets. A return unwinds the frame.
.Lpipe_arg:
    ldr x9, [x19, #COMP_LOOP_PATCH_PTR]
    cbz x9, .Lparse_expr
    stp x9, x30, [sp, #-16]!
    str xzr, [x19, #COMP_LOOP_PATCH_PTR]
    bl .Lparse_expr
    ldp x9, x30, [sp], #16
    str x9, [x19, #COMP_LOOP_PATCH_PTR]
    ret

.Lpipe_bound_type:
    RUSH_ERR ERR_TYPE_MISMATCH
    mov w0, #TY_INT
    b .Lpipe_source_done       // the stage frame has not been allocated yet

.Lparse_pipeline_after_range:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]

    // Only two bare integer literals can be folded at compile time.
    ldr x20, [x19, #COMP_POS]
    ldr x21, [x19, #COMP_MAIN_LEN]
    // Parse start, end and push onto stack
    bl .Lpipe_arg
    bl .Lemit_auto_await
    cbnz w0, .Lpipe_bound_type
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lpipe_arg
    bl .Lemit_auto_await
    cbnz w0, .Lpipe_bound_type
    bl .Lemit_push
    mov w0, #TOK_RPAREN
    bl .Lexpect

    // Layout: [0..255]=saved_regs+state+skip_patches+scratch, [256..575]=stages(320B), [576..2623]=locals(2048B), [2624..3135]=caps(512B), [3200..3231]=ct, [PIPE_RETS..]=the returns of a stage
    sub sp, sp, #PIPE_RETS
    sub sp, sp, #RETS_SIZE
    stp x22, x23, [sp, #0]
    stp x24, x25, [sp, #16]
    stp x26, x27, [sp, #32]
    str x28, [sp, #48]

    ldr x1, [x19, #COMP_POS]
    sub x1, x1, x20
    cmp x1, #4                  // start , end )
    ldr x1, [x19, #COMP_TOKS]
    add x1, x1, x20, lsl #5
    csel x1, x1, xzr, eq
    str x1, [sp, #216]
    str x21, [sp, #224]
    str wzr, [sp, #PIPE_WINDOW]
    str wzr, [sp, #240]         // src_kind = 0 (range_iter)
    str wzr, [sp, #244]         // dst_ty = 0
    str wzr, [sp, #248]         // has_par = 0
    str wzr, [sp, #252]         // dst_cap_slot = 0
    str xzr, [sp, #3200]        // has_cancel = 0
    str wzr, [sp, #3208]        // ct_cap_slot = 0
    mov x0, #-1
    str x0, [sp, #3216]         // ct_exit_patch = -1
    mov x20, #0                 // nstages
    mov x21, #0                 // par_flag (0=seq, 1=par)
    mov x22, #0                 // term_kind (0=sum, 1=count)
    b .Lpipe_stage_loop

.Lparse_pipeline_after_buf:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    mov w20, w0                 // 6 for Tensor, 0 for a typed buffer
    sub sp, sp, #PIPE_RETS
    sub sp, sp, #RETS_SIZE
    stp x22, x23, [sp, #0]
    stp x24, x25, [sp, #16]
    stp x26, x27, [sp, #32]
    str x28, [sp, #48]

    str xzr, [sp, #216]
    str wzr, [sp, #244]
    str wzr, [sp, #248]
    str wzr, [sp, #252]
    str xzr, [sp, #3200]
    str wzr, [sp, #3208]
    mov x0, #-1
    str x0, [sp, #3216]

    str wzr, [sp, #PIPE_WINDOW]
    bl .Lpipe_arg               // w0 = source type
    cbz w20, 5f
    bl .Lpipe_tensor_type
    cbz w0, .Lpipe_err
    b 4f
5:
    bl .Lpipe_buffer_kind
    cbz w0, .Lpipe_type_err
    mov w20, w0
4:
    str w20, [sp, #240]         // src_kind: 1=i64_buf, 2=f64_buf, 3=u8_buf, 4=f32_buf
    mov w0, #TOK_RPAREN
    bl .Lexpect

    cmp w20, #6
    b.eq .Lpipe_descriptor
    // Push buf, start=0, end=buf.len onto JIT stack
    mov w0, #TY_INT
    bl .Lemit_push
    EMIT 0xD2800000             // mov x0, #0
    mov w0, #TY_INT
    bl .Lemit_push
    EMIT 0xF9400BE1             // ldr x1, [sp, #16] (buf)
    EMIT 0xF9400420             // ldr x0, [x1, #8] (buf.len)
    mov w0, #TY_INT
    bl .Lemit_push

    mov x20, #0                 // nstages
    mov x21, #0                 // par_flag
    mov x22, #0                 // term_kind
    b .Lpipe_window_begin

// Check if token x0 is one of the 17 lazy pipeline stage identifiers -> w0 = 1/0
.Lis_pipe_stage_name:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov x20, x0
    adrp x1, .Ls_map@PAGE
    add x1, x1, .Ls_map@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbnz w0, 1f
    mov x0, x20
    adrp x1, .Ls_filter@PAGE
    add x1, x1, .Ls_filter@PAGEOFF
    mov w2, #6
    bl .Ltok_eq
    cbnz w0, 1f
    mov x0, x20
    adrp x1, .Ls_par_sum@PAGE
    add x1, x1, .Ls_par_sum@PAGEOFF
    mov w2, #7
    bl .Ltok_eq
    cbnz w0, 1f
    mov x0, x20
    adrp x1, .Ls_par_count@PAGE
    add x1, x1, .Ls_par_count@PAGEOFF
    mov w2, #9
    bl .Ltok_eq
    cbnz w0, 1f
    mov x0, x20
    adrp x1, .Ls_sum@PAGE
    add x1, x1, .Ls_sum@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbnz w0, 1f
    mov x0, x20
    adrp x1, .Ls_count@PAGE
    add x1, x1, .Ls_count@PAGEOFF
    mov w2, #5
    bl .Ltok_eq
    cbnz w0, 1f
    mov x0, x20
    adrp x1, .Ls_skip@PAGE
    add x1, x1, .Ls_skip@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbnz w0, 1f
    mov x0, x20
    adrp x1, .Ls_take@PAGE
    add x1, x1, .Ls_take@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbnz w0, 1f
    mov x0, x20
    adrp x1, .Ls_any@PAGE
    add x1, x1, .Ls_any@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbnz w0, 1f
    mov x0, x20
    adrp x1, .Ls_first@PAGE
    add x1, x1, .Ls_first@PAGEOFF
    mov w2, #5
    bl .Ltok_eq
    cbnz w0, 1f
    mov x0, x20
    adrp x1, .Ls_min@PAGE
    add x1, x1, .Ls_min@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbnz w0, 1f
    mov x0, x20
    adrp x1, .Ls_max@PAGE
    add x1, x1, .Ls_max@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbnz w0, 1f
    mov x0, x20
    adrp x1, .Ls_all@PAGE
    add x1, x1, .Ls_all@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbnz w0, 1f
    mov x0, x20
    adrp x1, .Ls_par@PAGE
    add x1, x1, .Ls_par@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbnz w0, 1f
    mov x0, x20
    adrp x1, .Ls_cancel@PAGE
    add x1, x1, .Ls_cancel@PAGEOFF
    mov w2, #6
    bl .Ltok_eq
    cbnz w0, 1f
    mov x0, x20
    adrp x1, .Ls_fold@PAGE
    add x1, x1, .Ls_fold@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbnz w0, 1f
    mov x0, x20
    adrp x1, .Ls_collect_into@PAGE
    add x1, x1, .Ls_collect_into@PAGEOFF
    mov w2, #12
    bl .Ltok_eq
    cbnz w0, 1f
    mov w0, #0
    b 2f
1:
    mov w0, #1
2:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Compile a lazy pipeline whose source RushAsmRange* is already live in JIT x0.
// COMP_POS points at the leading TOK_PIPE.
.Lparse_pipeline_after_range_val:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    sub sp, sp, #PIPE_RETS
    sub sp, sp, #RETS_SIZE
    stp x22, x23, [sp, #0]
    stp x24, x25, [sp, #16]
    stp x26, x27, [sp, #32]
    str x28, [sp, #48]

    str xzr, [sp, #216]
    str wzr, [sp, #244]
    str wzr, [sp, #248]
    str wzr, [sp, #252]
    str xzr, [sp, #3200]
    str wzr, [sp, #3208]
    mov x0, #-1
    str x0, [sp, #3216]
    str wzr, [sp, #PIPE_WINDOW]
    mov w20, #5
    str w20, [sp, #240]         // src_kind = 5 (Range)

.Lpipe_descriptor:
    // Both sources keep the original descriptor in capture zero.
    // Compute the exclusive bound once, before any parallel dispatch.
    mov w0, #TY_INT
    bl .Lemit_push
    EMIT 0xD2800000             // mov x0, #0
    mov w0, #TY_INT
    bl .Lemit_push
    EMIT 0xF9400BE0             // ldr x0, [sp, #16] (r)
    cmp w20, #6
    b.ne 1f
    adrp x0, _rush_jit_tensor_count@GOTPAGE
    ldr x0, [x0, _rush_jit_tensor_count@GOTPAGEOFF]
    b 2f
1:  adrp x0, _rush_jit_range_len@GOTPAGE
    ldr x0, [x0, _rush_jit_range_len@GOTPAGEOFF]
2:
    bl .Lemit_pure_call_abs
    mov w0, #TY_INT
    bl .Lemit_push

    mov x20, #0                 // nstages
    mov x21, #0                 // par_flag
    mov x22, #0                 // term_kind

.Lpipe_stage_loop:
    mov w0, #TOK_PIPE
    bl .Lmatch
    cbz w0, .Lpipe_err

    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lpipe_err
    bl .Lcur_tok
    mov x23, x0
    bl .Ladvance
    mov w0, #TOK_LPAREN
    bl .Lexpect

    // Check stage name: map, filter, par_sum, par_count, sum, count
    mov x0, x23
    adrp x1, .Ls_map@PAGE
    add x1, x1, .Ls_map@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, 1f
    mov w24, #1                 // STG_MAP
    b .Lpipe_capture_lambda
1:
    mov x0, x23
    adrp x1, .Ls_filter@PAGE
    add x1, x1, .Ls_filter@PAGEOFF
    mov w2, #6
    bl .Ltok_eq
    cbz w0, 2f
    mov w24, #2                 // STG_FILTER
    b .Lpipe_capture_lambda
2:
    mov x0, x23
    adrp x1, .Ls_par_sum@PAGE
    add x1, x1, .Ls_par_sum@PAGEOFF
    mov w2, #7
    bl .Ltok_eq
    cbz w0, 3f
    mov x21, #1
    mov x22, #0
    b .Lpipe_term
3:
    mov x0, x23
    adrp x1, .Ls_par_count@PAGE
    add x1, x1, .Ls_par_count@PAGEOFF
    mov w2, #9
    bl .Ltok_eq
    cbz w0, 4f
    mov x21, #1
    mov x22, #1
    b .Lpipe_term
4:
    mov x0, x23
    adrp x1, .Ls_sum@PAGE
    add x1, x1, .Ls_sum@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, 5f
    mov x21, #0
    mov x22, #0
    b .Lpipe_term
5:
    mov x0, x23
    adrp x1, .Ls_count@PAGE
    add x1, x1, .Ls_count@PAGEOFF
    mov w2, #5
    bl .Ltok_eq
    cbz w0, 6f
    mov x21, #0
    mov x22, #1
    b .Lpipe_term
6:
    mov x0, x23
    adrp x1, .Ls_skip@PAGE
    add x1, x1, .Ls_skip@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbz w0, 7f
    mov w24, #0                 // 0=skip
    b .Lpipe_skip_take
7:
    mov x0, x23
    adrp x1, .Ls_take@PAGE
    add x1, x1, .Ls_take@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbz w0, 9f
    mov w24, #1                 // 1=take
    b .Lpipe_skip_take
9:
    mov x0, x23
    adrp x1, .Ls_any@PAGE
    add x1, x1, .Ls_any@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, 10f
    mov x21, #0
    mov x22, #2                 // 2=any
    str xzr, [sp, #216]
    b .Lpipe_term
10:
    mov x0, x23
    adrp x1, .Ls_first@PAGE
    add x1, x1, .Ls_first@PAGEOFF
    mov w2, #5
    bl .Ltok_eq
    cbz w0, 11f
    mov x21, #0
    mov x22, #3                 // 3=first
    str xzr, [sp, #216]
    b .Lpipe_term
11:
    mov x0, x23
    adrp x1, .Ls_min@PAGE
    add x1, x1, .Ls_min@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, 12f
    mov x21, #0
    mov x22, #4                 // 4=min
    str xzr, [sp, #216]
    b .Lpipe_term
12:
    mov x0, x23
    adrp x1, .Ls_max@PAGE
    add x1, x1, .Ls_max@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, 13f
    mov x21, #0
    mov x22, #5                 // 5=max
    str xzr, [sp, #216]
    b .Lpipe_term
13:
    mov x0, x23
    adrp x1, .Ls_all@PAGE
    add x1, x1, .Ls_all@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, 14f
    mov x21, #0
    mov x22, #6                 // 6=all
    mov w24, #3                 // STG_ALL
    str xzr, [sp, #216]
    b .Lpipe_capture_lambda
14:
    mov x0, x23
    adrp x1, .Ls_par@PAGE
    add x1, x1, .Ls_par@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, 140f
    // Parse configuration in source order, even for serial terminals.
    // The two 16-byte bound slots each have a spare word. skip/take
    // change only the bounds. A preceding cancel adds one slot above them.
    ldr w0, [sp, #248]
    cbnz w0, .Lpipe_err
    mov w0, #1
    str w0, [sp, #248]
    str xzr, [sp, #216]         // never fold away argument effects
    bl .Lpipe_arg               // threads
    cbnz w0, .Lpipe_type_err
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
    cbnz w0, .Lpipe_err
    bl .Lpipe_arg               // chunk
    cbnz w0, .Lpipe_type_err
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lpipe_err
    EMIT 0xF84107E1             // ldr x1, [sp], #16 (threads)
    ldr x0, [sp, #3200]
    cbnz x0, 141f
    EMIT 0xF90007E1             // str x1, [sp, #8]
    EMIT 0xF9000FE0             // str x0, [sp, #24]
    b .Lpipe_stage_loop
141:
    EMIT 0xF9000FE1             // str x1, [sp, #24]
    EMIT 0xF90017E0             // str x0, [sp, #40]
    b .Lpipe_stage_loop
.Lpipe_type_err:
    RUSH_ERR ERR_TYPE_MISMATCH
    b .Lpipe_err
140:
    mov x0, x23
    adrp x1, .Ls_cancel@PAGE
    add x1, x1, .Ls_cancel@PAGEOFF
    mov w2, #6
    bl .Ltok_eq
    cbz w0, 147f
    // Preserve the order of cancel(expr) and par(expr,expr). The last
    // cancellation token remains active if the stage is repeated.
    str xzr, [sp, #216]
    bl .Lpipe_arg
    bl .Lpipe_cancel_type
    cbz w0, .Lpipe_type_err
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lpipe_err
    ldr x0, [sp, #3200]
    cbnz x0, 142f
    mov x0, #1
    str x0, [sp, #3200]
    mov w0, #TY_INT
    bl .Lemit_push
    b .Lpipe_stage_loop
142:
    EMIT 0xF90003E0             // str x0, [sp] (replace cancellation token)
    b .Lpipe_stage_loop
147:
    mov x0, x23
    adrp x1, .Ls_fold@PAGE
    add x1, x1, .Ls_fold@PAGEOFF
    mov w2, #4
    bl .Ltok_eq
    cbz w0, 1470f
    cmp x20, #8
    b.hs .Lpipe_err
    bl .Lpipe_arg               // init
    cmp w0, #TY_INT
    b.eq 1480f
    cmp w0, #TY_FLOAT
    b.ne .Lpipe_err
1480:
    str w0, [sp, #244]          // init_ty
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
    mov w0, #TOK_LPAREN
    bl .Lexpect
    bl .Lcur_tok
    str x0, [sp, #3224]         // acc_tok
    mov w0, #TOK_IDENT
    bl .Lexpect
    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lcur_tok
    mov x25, x0                 // elem_tok
    mov w0, #TOK_IDENT
    bl .Lexpect
    mov w0, #TOK_RPAREN
    bl .Lexpect
    mov w0, #TOK_FAT_ARROW
    bl .Lexpect
    ldr x26, [x19, #COMP_POS]
    mov x2, #STG_SIZE
    mul x2, x20, x2
    add x3, sp, #256
    add x3, x3, x2
    mov x24, #4                 // STG_FOLD
    str x24, [x3, #STG_KIND_OFF]
    ldr x4, [x25, #TOK_PTR_OFF]
    ldr w5, [x25, #TOK_LEN_OFF]
    ldr x6, [x25, #TOK_VAL_OFF]
    str x4, [x3, #STG_PARAM_PTR_OFF]
    str x5, [x3, #STG_PARAM_LEN_OFF]
    str x6, [x3, #STG_PARAM_HASH_OFF]
    str x26, [x3, #STG_BODY_TOK_OFF]
    add x20, x20, #1
    mov x21, #0
    mov x22, #8                 // 8=fold
    str xzr, [sp, #216]
    mov w27, #1
    b 6f
1470:
    mov x0, x23
    adrp x1, .Ls_collect_into@PAGE
    add x1, x1, .Ls_collect_into@PAGEOFF
    mov w2, #12
    bl .Ltok_eq
    cbz w0, .Lpipe_err
    bl .Lpipe_arg               // dst buf
    cmp w0, #TY_I64_BUF
    b.eq 15f
    cmp w0, #TY_F64_BUF
    b.eq 15f
    cmp w0, #TY_F32_BUF
    b.eq 15f
    cmp w0, #TY_U8_BUF
    b.ne .Lpipe_err
15:
    str w0, [sp, #244]          // dst_ty
    mov w0, #TY_INT
    bl .Lemit_push
    mov x21, #0
    mov x22, #7                 // 7=collect_into
    str xzr, [sp, #216]
    b .Lpipe_term

.Lpipe_skip_take:
    cbnz x20, .Lpipe_err        // must appear before map/filter
    bl .Lpipe_arg
    cbnz w0, .Lpipe_type_err
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lpipe_err
    str xzr, [sp, #216]         // disable literal range folding
    ldr x0, [sp, #3200]
    cbz x0, 7f
    EMIT 0xF84107E3             // ldr x3, [sp], #16 (temporarily lift cancel)
7:
    // Clamp x0 = max(x0, 0): cmp x0, #0; csel x0, x0, xzr, gt
    EMIT 0xF100001F
    EMIT 0x9A9FC000
    // ldr x1, [sp, #0] (end); ldr x2, [sp, #16] (start)
    EMIT 0xF94003E1
    EMIT 0xF9400BE2
    // Adding a nonnegative count may exceed INT64_MAX. Force LT false
    // on overflow so both operations clamp to end, never a negative index.
    EMIT 0xAB000042             // adds x2, x2, x0
    EMIT 0xFA417040             // ccmp x2, x1, #0, vc
    cbnz w24, 8f
    // skip: csel x2, x2, x1, lt; str x2, [sp, #16]
    EMIT 0x9A81B042
    EMIT 0xF9000BE2
    b 9f
8:
    // take: csel x1, x2, x1, lt; str x1, [sp, #0]
    EMIT 0x9A81B041
    EMIT 0xF90003E1
9:
    ldr x0, [sp, #3200]
    cbz x0, .Lpipe_stage_loop
    EMIT 0xF81F0FE3             // str x3, [sp, #-16]! (restore cancel)
    b .Lpipe_stage_loop

.Lpipe_capture_lambda:
    cmp x20, #8
    b.hs .Lpipe_err
    bl .Lcur_tok
    mov x25, x0                 // lambda param tok
    mov w0, #TOK_IDENT
    bl .Lexpect
.Lpipe_lambda_arrow:
    mov w0, #TOK_FAT_ARROW
    bl .Lexpect
    ldr x26, [x19, #COMP_POS]   // body start tok idx

    // Store Stage in [sp, #256..] (offset = x20 * STG_SIZE)
    mov x2, #STG_SIZE
    mul x2, x20, x2
    add x3, sp, #256
    add x3, x3, x2
    str x24, [x3, #STG_KIND_OFF]
    ldr x4, [x25, #TOK_PTR_OFF]
    ldr w5, [x25, #TOK_LEN_OFF]
    ldr x6, [x25, #TOK_VAL_OFF]
    str x4, [x3, #STG_PARAM_PTR_OFF]
    str x5, [x3, #STG_PARAM_LEN_OFF]
    str x6, [x3, #STG_PARAM_HASH_OFF]
    str x26, [x3, #STG_BODY_TOK_OFF]
    add x20, x20, #1

    // Skip tokens until matching ')' of map(...) / filter(...) / all(...)
    mov w27, #1                 // paren depth
6:
    cbnz w27, 9f
    cmp w24, #3
    b.hs .Lpipe_term_after_rparen
    b .Lpipe_stage_loop
9:
    bl .Lpeek_kind
    cbz w0, .Lpipe_err
    cmp w0, #TOK_LPAREN
    b.ne 7f
    add w27, w27, #1
    b 8f
7:
    cmp w0, #TOK_RPAREN
    b.ne 8f
    sub w27, w27, #1
8:
    bl .Ladvance
    b 6b

.Lpipe_term:
    mov w0, #TOK_RPAREN
    bl .Lexpect
.Lpipe_term_after_rparen:
    ldr w0, [sp, #PIPE_WINDOW]
    cbz w0, 1f
    cbnz x21, .Lpipe_err
    ldr w0, [sp, #248]
    cbnz w0, .Lpipe_err
1:
    ldr x2, [x19, #COMP_NSPECS]
    cmp x2, #MAX_SPECS
    b.hs .Lpipe_err

    // Save RushComp state at [sp, #64..127], skip_patches at [sp, #128..191], scratch at [sp, #192..255]
    ldr x2, [x19, #COMP_POS]
    ldr x3, [x19, #COMP_IS_FN]
    stp x2, x3, [sp, #64]
    ldr x2, [x19, #COMP_SCOPE_PTR]
    ldr x3, [x19, #COMP_SCOPE_N]
    stp x2, x3, [sp, #80]
    ldr x2, [x19, #COMP_PARENT_PTR]
    ldr x3, [x19, #COMP_PARENT_N]
    stp x2, x3, [sp, #96]
    ldr x2, [x19, #COMP_CAP_PTR]
    ldr x3, [x19, #COMP_CAP_N]
    stp x2, x3, [sp, #112]
    ldr x2, [x19, #COMP_REG_LOCALS]
    str x2, [sp, #3136]
    str xzr, [x19, #COMP_REG_LOCALS]
    // The stage bodies are compiled into a chunk with its own frame: a
    // return or break inside one must not be recorded against the
    // enclosing function or loop, whose patch lists would then send the
    // branch to an epilogue or loop exit of a different frame.
    add x0, sp, #PIPE_RETS
    bl .Lopen_returns
    ldr x2, [x19, #COMP_LOOP_PATCH_PTR]
    str x2, [sp, #3160]
    ldr x2, [x19, #COMP_LOOP_NPATCH]
    str x2, [sp, #3168]
    ldr x2, [x19, #COMP_LOOP_OUTER_MASK]
    str x2, [sp, #3176]
    str xzr, [x19, #COMP_LOOP_PATCH_PTR]
    str xzr, [x19, #COMP_LOOP_NPATCH]
    str xzr, [x19, #COMP_LOOP_OUTER_MASK]

    // Setup child scope = [sp, #576..2623], caps = [sp, #2624..3135]
    ldp x2, x3, [sp, #80]
    str x2, [x19, #COMP_PARENT_PTR]
    str x3, [x19, #COMP_PARENT_N]
    add x2, sp, #576
    str x2, [x19, #COMP_SCOPE_PTR]
    str xzr, [x19, #COMP_SCOPE_N]
    add x2, sp, #2624
    str x2, [x19, #COMP_CAP_PTR]
    str xzr, [x19, #COMP_CAP_N]
    ldr w0, [sp, #240]
    cbz w0, 1f
    mov w3, #-1
    str w3, [x2, #0]            // cap 0: parent_slot = 0xFFFFFFFF (src data ptr)
    mov x3, #1
    ldr w4, [sp, #PIPE_WINDOW]
    cbz w4, 4f
    mov w4, #-4
    str w4, [x2, #16]           // cap 1: zip data or batch width
    mov x3, #2
4:
    str x3, [x19, #COMP_CAP_N]
1:
    cmp x22, #7
    b.eq 19f
    cmp x22, #8
    b.ne 2f
19:
    ldr x3, [x19, #COMP_CAP_N]
    str w3, [sp, #252]          // dst_cap_slot / init_cap_slot
    lsl x4, x3, #4
    add x4, x2, x4
    mov w5, #-2
    str w5, [x4, #0]            // parent_slot = 0xFFFFFFFE (dst buf / fold init)
    add x3, x3, #1
    str x3, [x19, #COMP_CAP_N]
2:
    ldr x0, [sp, #3200]
    cbz x0, 20f
    ldr x3, [x19, #COMP_CAP_N]
    str w3, [sp, #3208]         // ct_cap_slot
    lsl x4, x3, #4
    add x4, x2, x4
    mov w5, #-3
    str w5, [x4, #0]            // parent_slot = 0xFFFFFFFD (ct ptr)
    add x3, x3, #1
    str x3, [x19, #COMP_CAP_N]
20:
    bl .Lbegin_embedded
    str x0, [sp, #208]
    mov x2, #1
    str x2, [x19, #COMP_IS_FN]

    // Allocate FnSpec slot for chunk_fn
    ldr x23, [x19, #COMP_NSPECS]
    mov x2, #COMP_SPECS_OFF
    add x2, x19, x2
    lsl x3, x23, #5
    add x24, x2, x3
    mov w2, #-1
    str w2, [x24, #FNSPEC_FN_OFF]
    ldr x2, [x19, #COMP_FN_LEN]
    str x2, [x24, #FNSPEC_CODE_OFF]
    add x2, x23, #1
    str x2, [x19, #COMP_NSPECS]

    // Chunk ABI: int64_t chunk_fn(void *x0_env, int64_t x1_start, int64_t x2_end)
    // Register-allocated loop: x20=env, x21=idx, x22=end, x23=acc (int), slot0=elem, slot1=float_acc
    EMIT 0xA9BF7BFD             // stp x29, x30, [sp, #-16]!
    EMIT 0xA9BF53F3             // stp x19, x20, [sp, #-16]!
    EMIT 0xA9BF5BF5             // stp x21, x22, [sp, #-16]!
    EMIT 0xA9BF63F7             // stp x23, x24, [sp, #-16]!
    EMIT 0x910003FD             // mov x29, sp
    EMIT 0xAA0003F4             // mov x20, x0 (env)
    EMIT 0xAA0103F5             // mov x21, x1 (idx)
    EMIT 0xAA0203F6             // mov x22, x2 (end)
    cmp x22, #6
    b.eq 1f
    movz w0, #0xD280, lsl #16
    movk w0, #0x0017            // mov x23, #0 (acc)
    b 2f
1:
    movz w0, #0xD280, lsl #16
    movk w0, #0x0037            // mov x23, #1 (all starts true)
2:
    bl .Lemit
    EMIT 0xD2800018             // mov x24, #0 (seen)
    bl .Lcur_word
    mov x24, x0                 // sub sp placeholder
    EMIT 0xD10043FF

    // Reserve slot 0=elem, slot 1=float_acc (0.0)
    mov x0, #0
    mov w1, #TY_INT
    bl .Ladd_local              // slot 0
    mov x0, #0
    mov w1, #TY_INT
    bl .Ladd_local              // slot 1
    ldr w0, [sp, #PIPE_WINDOW]
    cbz w0, 17f
    cmp w0, #PIPE_BATCH
    b.ne 16f
    mov x0, #0                  // unnameable batch data
    mov w1, #TY_INT
    b 15f
16:
    cmp w0, #2
    ccmp w0, #4, #4, ne
    cset w1, eq                 // TY_FLOAT for f64/f32, TY_INT otherwise
    ldr x0, [sp, #PIPE_ZIP_NAME]
15:
    bl .Ladd_local              // slot 2
17:
    // Zero float_acc slot 1 once before loop: stur xzr, [x29, #-16] = 0xF81F03BF
    EMIT 0xF81F03BF
    cmp x22, #8
    b.ne 18f
    ldr w1, [sp, #252]          // init_cap_slot
    movz w0, #0xF940, lsl #16
    movk w0, #0x0280
    orr w0, w0, w1, lsl #10     // ldr x0, [x20, #(slot*8)]
    bl .Lemit
    EMIT 0xF81F03A0             // stur x0, [x29, #-16]
18:

    // Loop top: cmp x21, x22; b.ge loop_end
    bl .Lcur_word
    mov x25, x0                 // loop_top
    EMIT 0xEB1602BF             // cmp x21, x22
    bl .Lcur_word
    mov x26, x0                 // b.ge loop_end
    EMIT 0x5400000A

    ldr x0, [sp, #3200]
    cbz x0, 21f
    ldr w1, [sp, #3208]
    movz w0, #0xF940, lsl #16
    movk w0, #0x0280
    orr w0, w0, w1, lsl #10     // ldr x0, [x20, #(ct_cap_slot*8)]
    bl .Lemit
    adrp x0, _rush_ct_is_cancelled@GOTPAGE
    ldr x0, [x0, _rush_ct_is_cancelled@GOTPAGEOFF]
    bl .Lemit_pure_call_abs
    EMIT 0xB4000040             // cbz x0, +8
    bl .Lcur_word
    str x0, [sp, #3216]
    EMIT 0x14000000             // b loop_end
21:
    ldr w0, [sp, #PIPE_WINDOW]
    cbz w0, 22f
    cmp w0, #PIPE_BATCH
    b.eq .Lpipe_batch_item
    EMIT 0xF9400689             // ldr x9, [x20, #8] (zip data)
    ldr w0, [sp, #PIPE_WINDOW]
    mov w1, #2
    bl .Lpipe_load_buffer
22:
    ldr w0, [sp, #240]
    cbnz w0, 1f
    // elem (slot 0) = x21: stur x21, [x29, #-8] = 0xF81F83B5
    EMIT 0xF81F83B5
    mov w27, #TY_INT            // cur_ty
    b 4f
1:
    // ldr x9, [x20, #0] = 0xF9400289 (env[0] = buf.data or RushAsmRange*)
    EMIT 0xF9400289
    ldr w0, [sp, #240]
    cmp w0, #6
    b.ne 16f
    EMIT 0xAA0903E0             // mov x0, x9 (Tensor)
    EMIT 0xAA1503E1             // mov x1, x21 (logical index)
    adrp x0, _rush_jit_tensor_at@GOTPAGE
    ldr x0, [x0, _rush_jit_tensor_at@GOTPAGEOFF]
    bl .Lemit_pure_call_abs     // raw f64 bits in x0
    mov w27, #TY_FLOAT
    b 3f
16:
    cmp w0, #5
    b.ne 15f
    // src_kind == 5: elem = r.start + x21 * r.step
    EMIT 0xF9400120             // ldr x0, [x9, #0] (start)
    EMIT 0xF9400921             // ldr x1, [x9, #16] (step)
    EMIT 0x9B0102A0             // madd x0, x21, x1, x0
    mov w27, #TY_INT
    b 3f
15:
    mov w1, #0
    bl .Lpipe_load_buffer
    b 4f
3:
    // stur x0, [x29, #-8] = 0xF81F83A0
    EMIT 0xF81F83A0
4:
.Lpipe_item_ready:
    mov x28, #0                 // n_filter_skips
    mov x0, #-1
    str x0, [sp, #232]          // early_exit_patch = -1

    // Compile each stage s = 0..x20-1
    mov w0, #0
    str w0, [sp, #192]          // stage cursor
.Lpipe_compile_stage:
    ldr w0, [sp, #192]
    cmp w0, w20
    b.hs .Lpipe_accum

    mov x1, #STG_SIZE
    mul x2, x0, x1
    add x3, sp, #256
    add x2, x3, x2              // Stage*

    // Bind stage param name to slot 0 (with cur_ty = w27)
    ldr x3, [x19, #COMP_SCOPE_PTR]
    ldr x4, [x2, #STG_PARAM_HASH_OFF]
    ldr x5, [x2, #STG_PARAM_PTR_OFF]
    ldr w6, [x2, #STG_PARAM_LEN_OFF]
    str x4, [x3, #LOC_HASH_OFF]
    str x5, [x3, #LOC_PTR_OFF]
    str w6, [x3, #LOC_LEN_OFF]
    str w27, [x3, #LOC_TY_OFF]
    cbnz w0, 1f
    ldr w4, [sp, #PIPE_WINDOW]
    cmp w4, #PIPE_BATCH
    b.ne 1f
    ldr w4, [sp, #240]
    mov w5, #(PIPE_VIEW_MARK | LOC_MOVED_BIT)
    orr w5, w5, w4, lsl #4
    str w5, [x3, #LOC_MUT_OFF]
1:

    ldr x4, [x2, #STG_BODY_TOK_OFF]
    str x4, [x19, #COMP_POS]
    ldr x4, [x2, #STG_KIND_OFF]
    str x4, [sp, #200]
    cmp x4, #4                  // STG_FOLD
    b.ne 180f
    ldr x3, [x19, #COMP_SCOPE_PTR]
    add x3, x3, #LOC_SIZE
    ldr x2, [sp, #3224]         // acc_tok
    ldr x4, [x2, #TOK_VAL_OFF]
    ldr x5, [x2, #TOK_PTR_OFF]
    ldr w6, [x2, #TOK_LEN_OFF]
    ldr w7, [sp, #244]          // init_ty
    str x4, [x3, #LOC_HASH_OFF]
    str x5, [x3, #LOC_PTR_OFF]
    str w6, [x3, #LOC_LEN_OFF]
    str w7, [x3, #LOC_TY_OFF]
180:

    // A return in a stage is the value of the stage for this element
    bl .Lreset_returns
    bl .Lpeek_kind
    str w0, [sp, #3144]
    str xzr, [x19, #COMP_BLOCK_END]
    bl .Lparse_body_expr             // w0 = expr_ty
    ldr w9, [sp, #3144]
    cmp w9, #TOK_LBRACE
    ldr x1, [x19, #COMP_BLOCK_END]
    csel x1, x1, xzr, eq
    cmp x1, #-1
    cset x1, eq
    bl .Lsettle_returns
    str w0, [sp, #3144]
    add x0, sp, #PIPE_RETS
    bl .Lland_returns_inside
    ldr w0, [sp, #192]
    cbnz w0, 1f
    ldr w0, [sp, #PIPE_WINDOW]
    cbz w0, 1f
    // Both adapter parameters end here, even for a following fold.
    ldr x3, [x19, #COMP_SCOPE_PTR]
    str wzr, [x3, #LOC_MUT_OFF]
    mov x4, #1
    str x4, [x3, #(2*LOC_SIZE+LOC_HASH_OFF)]
    str wzr, [x3, #(2*LOC_SIZE+LOC_LEN_OFF)]
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.ne 2f
    ldr w0, [sp, #3144]
    cmp w0, #TY_FLOAT
    b.ls 1f
2:  RUSH_ERR ERR_TYPE_MISMATCH
1:
    ldr w3, [sp, #3144]
    ldr x4, [sp, #200]
    cmp x4, #1                  // STG_MAP
    b.ne .Lpipe_stg_not_map

    mov w27, w3                 // update cur_ty
    mov w0, #0
    mov w1, w27
    bl .Lemit_store_local
    b .Lpipe_next_stg

.Lpipe_stg_not_map:
    cmp x4, #3                  // STG_ALL
    b.eq .Lpipe_stg_all
    cmp x4, #4                  // STG_FOLD
    b.eq .Lpipe_stg_fold
    mov w0, w3
    bl .Lcoerce_bool_x0
    bl .Lcur_word
    add x1, sp, #128
    str x0, [x1, x28, lsl #3]
    add x28, x28, #1
    EMIT 0xB4000000             // cbz x0, skip
    b .Lpipe_next_stg

.Lpipe_stg_all:
    mov w0, w3
    bl .Lcoerce_bool_x0
    EMIT 0xB5000060             // cbnz x0, +12
    EMIT 0xD2800017             // mov x23, #0
    bl .Lcur_word
    str x0, [sp, #232]
    EMIT 0x14000000             // b loop_end
    b .Lpipe_next_stg

.Lpipe_stg_fold:
    ldr w1, [sp, #244]          // init_ty
    cmp w3, w1
    b.eq 181f
    cmp w1, #TY_FLOAT
    b.ne 182f
    cbnz w3, 182f
    EMIT 0x9E620000             // scvtf d0, x0
    mov w3, #TY_FLOAT
    b 181f
182:
    mov x0, #-1
    RUSH_REJECT
    b .Lpipe_next_stg
181:
    mov w0, #1
    mov w1, w3
    bl .Lemit_store_local

.Lpipe_next_stg:
    ldr w0, [sp, #192]
    add w0, w0, #1
    str w0, [sp, #192]
    b .Lpipe_compile_stage

.Lpipe_accum:
    cbnz x22, .Lpipe_not_sum
    // SUM: acc += elem (TY_INT or TY_FLOAT)
    cmp w27, #TY_FLOAT
    b.eq .Lpipe_sum_f64
    mov w0, #0
    mov w1, #TY_INT
    bl .Lemit_load_local        // x0 = elem
    EMIT 0x8B0002F7             // add x23, x23, x0
    b .Lpipe_step

.Lpipe_sum_f64:
    mov w0, #1
    mov w1, #TY_FLOAT
    bl .Lemit_load_local        // d0 = float_acc
    EMIT 0x1E604001             // fmov d1, d0 = 0x1E604001
    mov w0, #0
    mov w1, #TY_FLOAT
    bl .Lemit_load_local        // d0 = elem
    EMIT 0x1E602820             // fadd d0, d1, d0
    mov w0, #1
    mov w1, #TY_FLOAT
    bl .Lemit_store_local
    b .Lpipe_step

.Lpipe_not_sum:
    cmp x22, #1
    b.ne .Lpipe_not_count
    EMIT 0x910006F7             // add x23, x23, #1
    b .Lpipe_step

.Lpipe_not_count:
    cmp x22, #2
    b.ne .Lpipe_do_first
    // ANY: x23 = 1; b loop_end
    EMIT 0xD2800037             // mov x23, #1
    bl .Lcur_word
    str x0, [sp, #232]
    EMIT 0x14000000             // b loop_end
    b .Lpipe_step

.Lpipe_do_first:
    cmp x22, #3
    b.ne .Lpipe_do_minmax
    // FIRST: save elem into float_acc (if TY_FLOAT) or x23 (if TY_INT), then b loop_end
    cmp w27, #TY_FLOAT
    b.ne 3f
    mov w0, #0
    mov w1, #TY_FLOAT
    bl .Lemit_load_local
    mov w0, #1
    mov w1, #TY_FLOAT
    bl .Lemit_store_local
    b 4f
3:
    mov w0, #0
    mov w1, #TY_INT
    bl .Lemit_load_local        // x0 = elem
    EMIT 0xAA0003F7             // mov x23, x0
4:
    bl .Lcur_word
    str x0, [sp, #232]
    EMIT 0x14000000             // b loop_end
    b .Lpipe_step

.Lpipe_do_minmax:
    cmp x22, #6
    b.eq .Lpipe_step
    cmp x22, #8
    b.eq .Lpipe_step
    cmp x22, #7
    b.eq .Lpipe_do_collect_into
    cmp w27, #TY_FLOAT
    b.ne .Lpipe_minmax_int
    mov w0, #1
    mov w1, #TY_FLOAT
    bl .Lemit_load_local        // d0 = float_acc
    EMIT 0x1E604001             // fmov d1, d0
    mov w0, #0
    mov w1, #TY_FLOAT
    bl .Lemit_load_local        // d0 = elem
    cmp x22, #4
    b.ne 13f
    movz w0, #0x1E61, lsl #16
    movk w0, #0x7802            // fminnm d2, d0, d1
    b 14f
13:
    movz w0, #0x1E61, lsl #16
    movk w0, #0x6802            // fmaxnm d2, d0, d1
14:
    bl .Lemit
    EMIT 0xF100031F             // cmp x24, #0
    EMIT 0x1E620C00             // fcsel d0, d0, d2, eq
    EMIT 0xD2800038             // mov x24, #1
    mov w0, #1
    mov w1, #TY_FLOAT
    bl .Lemit_store_local
    b .Lpipe_step

.Lpipe_minmax_int:
    mov w0, #0
    mov w1, #TY_INT
    bl .Lemit_load_local        // x0 = elem
    EMIT 0xEB17001F             // cmp x0, x23
    cmp x22, #4
    b.ne 15f
    movz w0, #0x9A97, lsl #16
    movk w0, #0xB001            // csel x1, x0, x23, lt
    b 16f
15:
    movz w0, #0x9A97, lsl #16
    movk w0, #0xC001            // csel x1, x0, x23, gt
16:
    bl .Lemit
    EMIT 0xF100031F             // cmp x24, #0
    EMIT 0x9A810017             // csel x23, x0, x1, eq
    EMIT 0xD2800038             // mov x24, #1
    b .Lpipe_step

.Lpipe_do_collect_into:
    ldr w0, [sp, #244]          // dst_ty
    cmp w27, #TY_FLOAT
    b.ne 17f
    cmp w0, #TY_F64_BUF
    b.eq 19f
    cmp w0, #TY_F32_BUF
    b.eq 19f
    b 18f
17:
    cmp w0, #TY_I64_BUF
    b.eq 19f
    cmp w0, #TY_U8_BUF
    b.eq 19f
18:
    mov x0, #-1
    RUSH_REJECT
    b .Lpipe_step
19:
    ldr w1, [sp, #252]          // dst_cap_slot
    movz w0, #0xF940, lsl #16
    movk w0, #0x0289
    orr w0, w0, w1, lsl #10     // ldr x9, [x20, #(slot*8)]
    bl .Lemit
    EMIT 0xA9402D2A             // ldp x10, x11, [x9, #0]
    EMIT 0xEB0B02FF             // cmp x23, x11
    EMIT 0x54000043             // b.lo +8
    bl .Lcur_word
    str x0, [sp, #232]
    EMIT 0x14000000             // b loop_end
    ldr w1, [sp, #244]
    cmp w1, #TY_F32_BUF
    b.eq 205f
    mov w0, #0
    mov w1, #TY_INT
    bl .Lemit_load_local        // x0 = raw 64-bit elem
    ldr w1, [sp, #244]
    cmp w1, #TY_U8_BUF
    b.ne 20f
    movz w0, #0x3837, lsl #16
    movk w0, #0x6940            // strb w0, [x10, x23]
    b 21f
205:
    EMIT 0xFC5F83A0             // ldur d0, [x29, #-8]
    EMIT 0x1E624000             // fcvt s0, d0
    movz w0, #0xBC37, lsl #16
    movk w0, #0x7940            // str s0, [x10, x23, lsl #2]
    b 21f
20:
    movz w0, #0xF837, lsl #16
    movk w0, #0x7940            // str x0, [x10, x23, lsl #3]
21:
    bl .Lemit
    EMIT 0x910006F7             // add x23, x23, #1

.Lpipe_step:
    bl .Lcur_word
    mov x1, x0                  // loop_step target
    mov x9, #0
1:
    cmp x9, x28
    b.hs 2f
    add x3, sp, #128
    ldr x0, [x3, x9, lsl #3]
    stp x1, x9, [sp, #-16]!
    mov w2, #1                  // imm19
    bl .Lpatch_word
    ldp x1, x9, [sp], #16
    add x9, x9, #1
    b 1b
2:
    // idx += 1 in register x21: add x21, x21, #1
    EMIT 0x910006B5

    // b loop_top
    bl .Lcur_word
    sub x1, x25, x0
    movz w2, #0x03FF, lsl #16
    movk w2, #0xFFFF
    and w1, w1, w2
    movz w0, #0x1400, lsl #16
    orr w0, w0, w1
    bl .Lemit

    // loop_end
    bl .Lcur_word
    mov x1, x0
    mov x0, x26
    mov w2, #1                  // imm19
    bl .Lpatch_word
    ldr x0, [sp, #232]
    tbnz x0, #63, 5f
    mov w2, #0                  // imm26
    bl .Lpatch_word
5:
    ldr x0, [sp, #3216]
    tbnz x0, #63, 50f
    mov w2, #0                  // imm26
    bl .Lpatch_word
50:

    // Return acc in x0 (x23 for int/count/any/all/collect_into, slot 1 for float_acc or fold)
    cmp x22, #8
    b.eq 51f
    cmp x22, #1
    b.eq .Lpipe_ret_reg
    cmp x22, #2
    b.eq .Lpipe_ret_reg
    cmp x22, #6
    b.hs .Lpipe_ret_reg
    cmp w27, #TY_FLOAT
    b.ne .Lpipe_ret_reg
51:
    mov w0, #1
    mov w1, #TY_INT
    bl .Lemit_load_local
    b .Lpipe_chunk_epilogue
.Lpipe_ret_reg:
    EMIT 0xAA1703E0             // mov x0, x23

.Lpipe_chunk_epilogue:
    EMIT 0x910003BF             // mov sp, x29
    EMIT 0xA8C163F7             // ldp x23, x24, [sp], #16
    EMIT 0xA8C15BF5             // ldp x21, x22, [sp], #16
    EMIT 0xA8C153F3             // ldp x19, x20, [sp], #16
    EMIT 0xA8C17BFD             // ldp x29, x30, [sp], #16
    EMIT 0xD65F03C0             // ret

    mov x0, x24
    ldr x1, [sp, #(PIPE_RETS + RETS_SP_WORD)]
    bl .Lpatch_frame

    ldr x0, [sp, #208]
    bl .Lend_embedded

    // Save ncaps
    ldr x25, [x19, #COMP_CAP_N]

    // Restore caller state (preserve caller's pos AFTER terminal ')')
    ldp x2, x3, [sp, #64]
    str x2, [x19, #COMP_POS]
    str x3, [x19, #COMP_IS_FN]
    ldp x2, x3, [sp, #80]
    str x2, [x19, #COMP_SCOPE_PTR]
    str x3, [x19, #COMP_SCOPE_N]
    ldp x2, x3, [sp, #96]
    str x2, [x19, #COMP_PARENT_PTR]
    str x3, [x19, #COMP_PARENT_N]
    ldp x2, x3, [sp, #112]
    str x2, [x19, #COMP_CAP_PTR]
    str x3, [x19, #COMP_CAP_N]
    ldr x2, [sp, #3136]
    str x2, [x19, #COMP_REG_LOCALS]
    add x0, sp, #PIPE_RETS
    bl .Lclose_returns
    ldr x2, [sp, #3160]
    str x2, [x19, #COMP_LOOP_PATCH_PTR]
    ldr x2, [sp, #3168]
    str x2, [x19, #COMP_LOOP_NPATCH]
    ldr x2, [sp, #3176]
    str x2, [x19, #COMP_LOOP_OUTER_MASK]

    // Pop in reverse order: terminal operand, cancellation, bounds.
    cmp x22, #7
    b.lo 1f
    EMIT 0xF84107E6             // ldr x6, [sp], #16 (dst buf / fold init)
1:
    ldr x0, [sp, #3200]
    cbz x0, 2f
    EMIT 0xF84107EA             // ldr x10, [sp], #16 (ct)
2:
    mov x26, #0                 // bytes to release after the call
    cmp x22, #1                 // only sum and count dispatch in parallel
    b.hi 3f
    ldr w0, [sp, #248]
    cbz w0, 3f
    mov x21, #1
    cbnz x25, 5f
    // The periodic reducer can clobber x6/x7 on fallback. With no
    // captures keep both bound slots live across that call.
    mov x26, #32
    EMIT 0xF94003E4             // ldr x4, [sp] (end)
    EMIT 0xF9400BE3             // ldr x3, [sp, #16] (start)
    b 4f
5:
    EMIT 0xA8C11BE4             // ldp x4, x6, [sp], #16 (end, threads)
    EMIT 0xA8C11FE3             // ldp x3, x7, [sp], #16 (start, chunk)
    b 4f
3:
    EMIT 0xF84107E4             // ldr x4, [sp], #16 (end)
    EMIT 0xF84107E3             // ldr x3, [sp], #16 (start)
4:
    ldr w0, [sp, #240]
    cbz w0, 1f
    ldr w0, [sp, #PIPE_WINDOW]
    cbz w0, 2f
    EMIT 0xA8C123E5             // ldp x5, x8, [sp], #16 (source, window)
    ldr w0, [sp, #PIPE_WINDOW]
    cmp w0, #PIPE_BATCH
    b.eq 1f                     // retain descriptor to compute batch tails
    b 3f
2:
    EMIT 0xF84107E5             // ldr x5, [sp], #16 (src buf or range)
    ldr w0, [sp, #240]
    cmp w0, #5
    b.hs 1f                     // Range and Tensor descriptors
3:
    EMIT 0xF94000A5             // ldr x5, [x5, #0] (buf.data)
1:

    mov x28, #-1                // no reduction branch yet
    cbz x25, .Lpipe_no_env
    lsl x26, x25, #3
    add x26, x26, #15
    and x26, x26, #~15
    // sub sp, sp, #x26
    movz w0, #0xD100, lsl #16
    movk w0, #0x03FF
    orr w0, w0, w26, lsl #10
    bl .Lemit
    mov x20, #0
4:
    cmp x20, x25
    b.hs 5f
    add x2, sp, #2624
    lsl x3, x20, #4
    ldr w4, [x2, x3]            // parent_slot
    cmn w4, #1
    b.ne 6f
    // str x5, [sp, #(i*8)] = 0xF90003E5 | (i << 10)
    movz w0, #0xF900, lsl #16
    movk w0, #0x03E5
    orr w0, w0, w20, lsl #10
    bl .Lemit
    b 7f
6:
    cmn w4, #2
    b.ne 8f
    // str x6, [sp, #(i*8)] = 0xF90003E6 | (i << 10)
    movz w0, #0xF900, lsl #16
    movk w0, #0x03E6
    orr w0, w0, w20, lsl #10
    bl .Lemit
    b 7f
8:
    cmn w4, #3
    b.ne 9f
    // str x10, [sp, #(i*8)] = 0xF90003EA | (i << 10)
    movz w0, #0xF900, lsl #16
    movk w0, #0x03EA
    orr w0, w0, w20, lsl #10
    bl .Lemit
    b 7f
9:
    cmn w4, #4
    b.ne 10f
    EMIT 0xF90007E8             // str x8, [sp, #8] (window always cap 1)
    b 7f
10:
    add x2, x2, x3
    ldp w0, w2, [x2]            // slot and type in the parent
    mov w1, #9
    bl .Lemit_load_typed_reg
    // str x9, [sp, #(i*8)] = 0xF90003E9 | (i << 10)
    movz w0, #0xF900, lsl #16
    movk w0, #0x03E9
    orr w0, w0, w20, lsl #10
    bl .Lemit
7:
    add x20, x20, #1
    b 4b
5:
    // mov x2, sp = 0x910003E2
    EMIT 0x910003E2
    b .Lpipe_emit_call
.Lpipe_no_env:
    // The reducer's flags encode sum and count only.
    cmp x22, #1
    b.hi 1f
    add x0, sp, #256
    ldr x1, [sp, #216]
    ldr x2, [sp, #224]
    bl .Lemit_periodic
    cmn x0, #2
    b.eq .Lpipe_ret_int         // folded result is already in JIT x0
    mov x28, x0
    cbz x26, 1f
    EMIT 0xF94007E6             // ldr x6, [sp, #8] (threads)
    EMIT 0xF9400FE7             // ldr x7, [sp, #24] (chunk)
1:
    // mov x2, #0 = 0xD2800002
    EMIT 0xD2800002

.Lpipe_emit_call:
    cbz x21, .Lpipe_call_seq
    // Multi-core: _rush_par_range_exec(x19, adr chunk_fn, x2_env, x3_start, x4_end, x5_kind)
    // mov x0, x19 = 0xAA1303E0
    EMIT 0xAA1303E0
    bl .Lcur_word
    mov x1, x23
    mov w2, #RELOC_ADR_X1
    bl .Ladd_reloc
    EMIT 0x10000001             // adr x1, chunk
    // Compute kind -> x5
    cbz x22, 6f
    mov w5, #PAR_KIND_COUNT
    b 7f
6:
    cmp w27, #TY_FLOAT
    mov w5, #PAR_KIND_SUM_I64
    b.ne 7f
    mov w5, #PAR_KIND_SUM_F64
7:
    movz w0, #0xD280, lsl #16
    movk w0, #0x0005
    orr w0, w0, w5, lsl #5
    bl .Lemit
    ldr w0, [sp, #248]
    cbnz w0, 145f
    adrp x0, _rush_par_range_exec@GOTPAGE
    ldr x0, [x0, _rush_par_range_exec@GOTPAGEOFF]
    b 146f
145:
    adrp x0, _rush_par_range_exec_cfg@GOTPAGE
    ldr x0, [x0, _rush_par_range_exec_cfg@GOTPAGEOFF]
146:
    bl .Lemit_call_abs
    b .Lpipe_post_call

.Lpipe_call_seq:
    // Direct sequential call to chunk_fn(x0_env, x1_start, x2_end)
    // mov x0, x2; mov x1, x3; mov x2, x4
    EMIT 0xAA0203E0
    EMIT 0xAA0303E1
    EMIT 0xAA0403E2
    bl .Lcur_word
    mov x1, x23
    mov w2, #RELOC_BL
    bl .Ladd_reloc
    EMIT 0x94000000             // bl chunk_fn

.Lpipe_post_call:
    tbnz x28, #63, .Lpipe_release_env
    bl .Lcur_word
    mov x1, x0
    mov x0, x28
    mov w2, #1
    bl .Lpatch_word
.Lpipe_release_env:
    cbz x26, 8f
    // add sp, sp, #x26
    movz w0, #0x9100, lsl #16
    movk w0, #0x03FF
    orr w0, w0, w26, lsl #10
    bl .Lemit
8:
    cmp x22, #8
    b.ne 80f
    ldr w0, [sp, #244]
    cmp w0, #TY_FLOAT
    b.ne .Lpipe_ret_int
    EMIT 0x9E670000             // fmov d0, x0
    mov w0, #TY_FLOAT
    b .Lpipe_done
80:
    cmp x22, #1
    b.eq .Lpipe_ret_int
    cmp x22, #2
    b.eq .Lpipe_ret_int
    cmp x22, #6
    b.hs .Lpipe_ret_int
    cmp w27, #TY_FLOAT
    b.ne .Lpipe_ret_int
    // fmov d0, x0 = 0x9E670000
    EMIT 0x9E670000
    mov w0, #TY_FLOAT
    b .Lpipe_done
.Lpipe_ret_int:
    mov w0, #TY_INT
    b .Lpipe_done

.Lpipe_err:
    mov x0, #-1
    RUSH_REJECT
    mov w0, #TY_INT
.Lpipe_done:
    ldr x28, [sp, #48]
    ldp x26, x27, [sp, #32]
    ldp x24, x25, [sp, #16]
    ldp x22, x23, [sp, #0]
    add sp, sp, #PIPE_RETS
    add sp, sp, #RETS_SIZE
.Lpipe_source_done:
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
