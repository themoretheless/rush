// Static, synchronous API. The host exclusively owns a live session, just as
// it would own a mutable database handle. Each run really invokes query.
//
//   RushSession *rush_asm_session_new(const char *src, size_t len)
//   int rush_asm_session_run(RushSession *s, int64_t arg, int64_t *out)
//   int rush_asm_session_run_str(RushSession *s, const RushAsmStr *key, int64_t *out)
//   void rush_asm_session_free(RushSession *s)
//
// Source contains declarations and two entry points: init() returns the
// state, query(state, arg) returns an integer. Specialize query from the
// actual state type and either a signed integer or an explicit str key.

.section __TEXT,__cstring,cstring_literals
.Ls_session_init:  .asciz "init"
.Ls_session_query: .asciz "query"

.section __TEXT,__text,regular,pure_instructions
.p2align 2
.globl _rush_asm_session_new
_rush_asm_session_new:
    cbz x0, 1f
    cbz x1, 1f
    mov w2, #0
    mov w3, #SESSION_INT
    b .Lcompile
1:
    mov x0, #0
    ret

// w21 = receiver whose header a buffer builtin reads inline. Element
// buffers have that header, and outside a session so do arrays; a session
// key is neither. Anything else would be dereferenced as an address.
.Lcheck_buf_receiver:
    ldr x1, [x19, #COMP_SESSION]
    cbnz x1, 2f
    tbnz w21, #15, 1f
2:
    bic w1, w21, #TY_CONST
    cmp w1, #TY_F32_BUF
    b.eq 1f
    sub w1, w1, #TY_I64_BUF
    cmp w1, #(TY_U8_BUF - TY_I64_BUF)
    b.ls 1f
    RUSH_ERR ERR_TYPE_MISMATCH
1:
    ret

.Lcompile_entries:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov w0, #0
    mov w1, #0
    bl .Lentry_spec
    tbnz x0, #63, 1f
    str x0, [x19, #COMP_INIT_WORD]
    mov w0, #2
    bl .Lentry_spec
    tbnz x0, #63, 1f
    cbnz w1, 1f
    str x0, [x19, #COMP_QUERY_WORD]
    mov w0, #0
    b 2f
1:
    mov w0, #-1
2:
    ldp x29, x30, [sp], #16
    ret

// w0 = entry arity, w1 = argument mask. Return code word and result type.
.Lentry_spec:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    str x24, [sp, #48]
    mov w20, w0
    mov w21, w1
    mov x22, #0
    mov x23, #-1
.Lentry_find:
    ldr x2, [x19, #COMP_NFNS]
    cmp x22, x2
    b.hs .Lentry_found
    add x3, x19, #COMP_FNS_OFF
    add x3, x3, x22, lsl #6
    ldr w9, [x3, #FNDEF_RECV_SID_OFF]
    cbnz w9, 3f
    ldr x3, [x3, #FNDEF_TOK_OFF]
    ldr x0, [x19, #COMP_TOKS]
    add x0, x0, x3, lsl #5
    cbnz w20, 1f
    adrp x1, .Ls_session_init@PAGE
    add x1, x1, .Ls_session_init@PAGEOFF
    mov w2, #4
    b 2f
1:
    adrp x1, .Ls_session_query@PAGE
    add x1, x1, .Ls_session_query@PAGEOFF
    mov w2, #5
2:
    bl .Ltok_eq
    cbz w0, 3f
    tbz x23, #63, .Lentry_bad   // duplicate entry name
    mov x23, x22
3:
    add x22, x22, #1
    b .Lentry_find

.Lentry_found:
    tbnz x23, #63, .Lentry_bad
    add x24, x19, #COMP_FNS_OFF
    add x24, x24, x23, lsl #6
    ldr w2, [x24, #FNDEF_ASYNC_OFF]
    and w2, w2, #1
    cbnz w2, .Lentry_bad
    ldr w2, [x24, #FNDEF_NTPARAMS_OFF]
    cbnz w2, .Lentry_bad
    // Infer the state from init. An unannotated key is int. Only ': str'
    // can change its type, and must then use the matching host entry.
    cbz w20, 1f
    ldr x2, [x24, #FNDEF_TOK_OFF]
    ldr x3, [x19, #COMP_TOK_CNT]
    add x4, x2, #5
    cmp x4, x3
    b.hs .Lentry_bad
    ldr x3, [x19, #COMP_TOKS]
    add x3, x3, x2, lsl #5
    ldr w4, [x3, #(2 * TOK_SIZE)]
    cmp w4, #TOK_KW_MUT
    b.ne 10f
    add x2, x2, #1
    ldr x5, [x19, #COMP_TOK_CNT]
    add x4, x2, #5
    cmp x4, x5
    b.hs .Lentry_bad
    add x3, x3, #TOK_SIZE
10:
    ldr w4, [x3, #(3 * TOK_SIZE)]
    cmp w4, #TOK_COMMA
    b.ne .Lentry_bad
    ldr w4, [x3, #(5 * TOK_SIZE)]
    cmp w4, #TOK_RPAREN
    b.eq 1f
    cmp w4, #TOK_COLON
    b.ne .Lentry_bad
    ldr x4, [x19, #COMP_TOK_CNT]
    add x2, x2, #7
    cmp x2, x4
    b.hs .Lentry_bad
    ldr w4, [x3, #(7 * TOK_SIZE)]
    cmp w4, #TOK_RPAREN
    b.ne .Lentry_bad
    add x0, x3, #(6 * TOK_SIZE)
    ldr w1, [x0, #TOK_KIND_OFF]
    cmp w1, #TOK_IDENT
    b.ne .Lentry_bad
    adrp x1, .Ls_str@PAGE
    add x1, x1, .Ls_str@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, .Lentry_bad
    mov x3, #SESSION_STR
    str x3, [x19, #COMP_SESSION]
    orr w21, w21, #(TY_STR << 16)
1:
    mov w0, w23
    mov w1, w21
    mov x2, #0
    bl .Lget_or_compile_spec
    ldr x2, [x19, #COMP_ERR]
    cbnz x2, .Lentry_bad
    ldr w2, [x24, #FNDEF_NPARAMS_OFF]
    cmp w2, w20
    b.ne .Lentry_bad
    cmp x1, #TY_TASK
    b.hs .Lentry_bad
    mov x2, #COMP_SPECS_OFF
    add x2, x19, x2
    add x2, x2, x0, lsl #5
    ldr x0, [x2, #FNSPEC_CODE_OFF]
    b .Lentry_done
.Lentry_bad:
    mov x0, #-1
.Lentry_done:
    ldr x24, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

#ifndef RUSH_AOT_ONLY
// Called only once, after final relocations, RX and I-cache invalidation.
// x19 = compiler, x23 = session. JIT code preserves both callee-saved regs.
.Lsession_init:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    ldr x9, [x19, #COMP_SESSION]
    str x9, [x23, #SESSION_INPUT]
    ldp x9, x10, [x19, #COMP_INIT_WORD]
    ldr x11, [x23, #PROG_CODE_OFF]
    add x16, x11, x9, lsl #2
    add x10, x11, x10, lsl #2
    str x10, [x23, #SESSION_QUERY]
    add x19, x23, #SESSION_DATA
    mov x0, #0
    blr x16
    str x0, [x23, #SESSION_STATE]
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// The host keeps a length-prefixed, read-only byte string alive until
// return. Do not dereference a key until validating the session type.
.globl _rush_asm_session_run_str
_rush_asm_session_run_str:
    cbz x1, .Lexec_err
    mov x3, #SESSION_STR
    b .Lsession_run

.globl _rush_asm_session_run
_rush_asm_session_run:
    mov x3, #SESSION_INT
.Lsession_run:
    cbz x0, .Lexec_err
    cbz x2, .Lexec_err
    ldr x4, [x0, #SESSION_INPUT]
    cmp x3, x4
    b.ne .Lexec_err
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x20, x2
    add x19, x0, #SESSION_SCRATCH
    ldp x16, x0, [x0, #SESSION_QUERY]
    blr x16
    str x0, [x20]
    ldp x9, x10, [x19, #REGION_USED]
    orr x9, x9, x10
    cbz x9, 1f
    mov x0, x19
    bl _rush_region_reset
1:
    mov w0, #0
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.globl _rush_asm_session_free
_rush_asm_session_free:
    cbz x0, 1f
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x0
    add x0, x19, #SESSION_SCRATCH
    bl _rush_region_destroy
    add x0, x19, #SESSION_DATA
    bl _rush_region_destroy
    mov x0, x19
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    b _rush_asm_free
1:
    ret
#endif
