// Rush Unified Compiler — x86_64 Target Code Generator (AT&T .s Emitter)
// Runs inside the single `rush-asm` binary using the shared `src/lexer.S` frontend.
// Triggered by: `rush-asm --target=x86_64 --emit-asm [-e '<code...>' | <script.r>]`
// int _rush_x64_emit_asm(const char *x0_src, size_t x1_len, uint32_t w2_flags) -> 1 ok, 0 err

#include "defs.inc"

// State layout (x19 = X64Gen*, 64 KiB via calloc)
#define XG_TOKS                 0
#define XG_TOK_CNT              8
#define XG_POS                  16
#define XG_ERR                  24
#define XG_LBL                  32
#define XG_IS_FN                40
#define XG_CUR_LOOP_END         48
#define XG_NLOCALS              56
#define XG_LOCALS_OFF           64      // 64 * 24 = 1536B: [0]=hash(8), [8]=slot(4), [12]=mut(4), [16]=pad(8)
#define XG_LOC_HASH             0
#define XG_LOC_SLOT             8
#define XG_LOC_MUT              12
#define XG_LOC_SIZE             24
#define XG_MAX_LOCALS           64
#define XG_SIZE                 4096

.section __TEXT,__cstring,cstring_literals
.align 2
.Lx_hdr:
    .asciz "// Rush Unified Compiler — x86_64 Target Assembly\n.text\n.p2align 4\n"
.Lx_entry:
    .asciz ".globl _rush_entry\n_rush_entry:\n    pushq %rbp\n    movq %rsp, %rbp\n    subq $512, %rsp\n"
.Lx_epi:
    .asciz "    movq %rbp, %rsp\n    popq %rbp\n    ret\n"
.Lx_fn_pre:     .asciz "\n.p2align 4\n_rush_fn_"
.Lx_colon_nl:   .asciz ":\n    pushq %rbp\n    movq %rsp, %rbp\n    subq $512, %rsp\n"
.Lx_movq_imm:   .asciz "    movq $"
.Lx_to_rax:     .asciz ", %rax\n"
.Lx_push_rax:   .asciz "    pushq %rax\n"
.Lx_pop_rcx:    .asciz "    popq %rcx\n"
.Lx_pop_rax:    .asciz "    popq %rax\n"
.Lx_add:        .asciz "    addq %rcx, %rax\n"
.Lx_sub:        .asciz "    subq %rax, %rcx\n    movq %rcx, %rax\n"
.Lx_mul:        .asciz "    imulq %rcx, %rax\n"
.Lx_div:        .asciz "    xchgq %rax, %rcx\n    cqo\n    idivq %rcx\n"
.Lx_mod:        .asciz "    xchgq %rax, %rcx\n    cqo\n    idivq %rcx\n    movq %rdx, %rax\n"
.Lx_shl:        .asciz "    movq %rax, %rcx\n    popq %rax\n    shlq %cl, %rax\n"
.Lx_shr:        .asciz "    movq %rax, %rcx\n    popq %rax\n    sarq %cl, %rax\n"
.Lx_and:        .asciz "    andq %rcx, %rax\n"
.Lx_or:         .asciz "    orq %rcx, %rax\n"
.Lx_xor:        .asciz "    xorq %rcx, %rax\n"
.Lx_neg:        .asciz "    negq %rax\n"
.Lx_not:        .asciz "    testq %rax, %rax\n    sete %al\n    movzbq %al, %rax\n"
.Lx_cmp_pre:    .asciz "    cmpq %rax, %rcx\n    "
.Lx_set_post:   .asciz " %al\n    movzbq %al, %rax\n"
.Lx_sete:       .asciz "sete"
.Lx_setne:      .asciz "setne"
.Lx_setl:       .asciz "setl"
.Lx_setle:      .asciz "setle"
.Lx_setg:       .asciz "setg"
.Lx_setge:      .asciz "setge"
.Lx_st_pre:     .asciz "    movq %rax, -"
.Lx_rbp_nl:     .asciz "(%rbp)\n"
.Lx_ld_pre:     .asciz "    movq -"
.Lx_rbp_rax:    .asciz "(%rbp), %rax\n"
.Lx_jz_pre:     .asciz "    testq %rax, %rax\n    je .Lrx_"
.Lx_jmp_pre:    .asciz "    jmp .Lrx_"
.Lx_lbl_pre:    .asciz ".Lrx_"
.Lx_col_nl:     .asciz ":\n"
.Lx_nl:         .asciz "\n"
.Lx_call_pre:   .asciz "    call _rush_fn_"
.Lx_p0:         .asciz "    movq %rdi, -"
.Lx_p1:         .asciz "    movq %rsi, -"
.Lx_p2:         .asciz "    movq %rdx, -"
.Lx_p3:         .asciz "    movq %rcx, -"
.Lx_p4:         .asciz "    movq %r8, -"
.Lx_p5:         .asciz "    movq %r9, -"
.Lx_pop0:       .asciz "    popq %rdi\n"
.Lx_pop1:       .asciz "    popq %rsi\n"
.Lx_pop2:       .asciz "    popq %rdx\n"
.Lx_pop3:       .asciz "    popq %rcx\n"
.Lx_pop4:       .asciz "    popq %r8\n"
.Lx_pop5:       .asciz "    popq %r9\n"
.Lx_indent:     .asciz "    "
.Lx_kw_asm:     .asciz "asm"

.section __TEXT,__text,regular,pure_instructions
.align 2

.Lx_puts:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x1, x0
    mov w0, #1
    bl _rush_write_cstr
    ldp x29, x30, [sp], #16
    ret

.Lx_puti:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x1, x0
    mov w0, #1
    bl _rush_write_i64
    ldp x29, x30, [sp], #16
    ret

.Lx_putbuf:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x2, x1
    mov x1, x0
    mov w0, #1
    bl _rush_write_buf
    ldp x29, x30, [sp], #16
    ret

.Lx_next_lbl:
    ldr x0, [x19, #XG_LBL]
    add x1, x0, #1
    str x1, [x19, #XG_LBL]
    ret

.Lx_emit_lbl:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov x20, x0
    adrp x0, .Lx_lbl_pre@PAGE
    add x0, x0, .Lx_lbl_pre@PAGEOFF
    bl .Lx_puts
    mov x0, x20
    bl .Lx_puti
    adrp x0, .Lx_col_nl@PAGE
    add x0, x0, .Lx_col_nl@PAGEOFF
    bl .Lx_puts
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.Lx_cur_tok:
    ldr x0, [x19, #XG_POS]
    ldr x1, [x19, #XG_TOKS]
    add x0, x1, x0, lsl #5
    ret

.Lx_peek_kind:
    ldr x0, [x19, #XG_POS]
    ldr x1, [x19, #XG_TOKS]
    add x0, x1, x0, lsl #5
    ldr w0, [x0, #TOK_KIND_OFF]
    ret

.Lx_peek_next_kind:
    ldr x0, [x19, #XG_POS]
    ldr x1, [x19, #XG_TOK_CNT]
    add x2, x0, #1
    cmp x2, x1
    b.hs 1f
    ldr x1, [x19, #XG_TOKS]
    add x0, x1, x2, lsl #5
    ldr w0, [x0, #TOK_KIND_OFF]
    ret
1:
    mov w0, #TOK_EOF
    ret

.Lx_adv:
    ldr x0, [x19, #XG_POS]
    ldr x1, [x19, #XG_TOK_CNT]
    cmp x0, x1
    b.hs 1f
    add x0, x0, #1
    str x0, [x19, #XG_POS]
1:
    ret

.Lx_match:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str w0, [sp, #16]
    bl .Lx_peek_kind
    ldr w1, [sp, #16]
    cmp w0, w1
    b.ne 1f
    bl .Lx_adv
    mov w0, #1
    ldp x29, x30, [sp], #32
    ret
1:
    mov w0, #0
    ldp x29, x30, [sp], #32
    ret

.Lx_expect:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Lx_match
    cbnz w0, 1f
    mov x0, #1
    str x0, [x19, #XG_ERR]
1:
    ldp x29, x30, [sp], #16
    ret

.Lx_skip_semis:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
1:
    mov w0, #TOK_SEMI
    bl .Lx_match
    cbnz w0, 1b
    ldp x29, x30, [sp], #16
    ret

.Lx_skip_brace:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov w0, #TOK_LBRACE
    bl .Lx_match
    cbz w0, 9f
    mov w20, #1
1:
    cbz w20, 9f
    bl .Lx_peek_kind
    cbz w0, 9f
    cmp w0, #TOK_LBRACE
    b.ne 2f
    add w20, w20, #1
    b 3f
2:
    cmp w0, #TOK_RBRACE
    b.ne 3f
    sub w20, w20, #1
3:
    bl .Lx_adv
    b 1b
9:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.Lx_skip_paren:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov w0, #TOK_LPAREN
    bl .Lx_match
    cbz w0, 9f
    mov w20, #1
1:
    cbz w20, 9f
    bl .Lx_peek_kind
    cbz w0, 9f
    cmp w0, #TOK_LPAREN
    b.ne 2f
    add w20, w20, #1
    b 3f
2:
    cmp w0, #TOK_RPAREN
    b.ne 3f
    sub w20, w20, #1
3:
    bl .Lx_adv
    b 1b
9:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Find local by hash x0 -> returns entry* or 0
.Lx_find_local:
    ldr x1, [x19, #XG_NLOCALS]
    add x2, x19, #XG_LOCALS_OFF
    mov x3, #0
1:
    cmp x3, x1
    b.hs 2f
    mov x4, #XG_LOC_SIZE
    mul x4, x3, x4
    add x5, x2, x4
    ldr x6, [x5, #XG_LOC_HASH]
    cmp x6, x0
    b.eq 3f
    add x3, x3, #1
    b 1b
2:
    mov x0, #0
    ret
3:
    mov x0, x5
    ret

// Add local (x0=hash, w1=is_mut) -> returns slot in w0
.Lx_add_local:
    ldr x2, [x19, #XG_NLOCALS]
    cmp x2, #XG_MAX_LOCALS
    b.hs 1f
    add x3, x19, #XG_LOCALS_OFF
    mov x4, #XG_LOC_SIZE
    mul x4, x2, x4
    add x5, x3, x4
    str x0, [x5, #XG_LOC_HASH]
    str w2, [x5, #XG_LOC_SLOT]
    str w1, [x5, #XG_LOC_MUT]
    add x6, x2, #1
    str x6, [x19, #XG_NLOCALS]
    mov w0, w2
    ret
1:
    mov x0, #1
    str x0, [x19, #XG_ERR]
    mov w0, #0
    ret

.Lx_emit_store:
    // w0 = slot
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    add w20, w0, #1
    lsl w20, w20, #3
    adrp x0, .Lx_st_pre@PAGE
    add x0, x0, .Lx_st_pre@PAGEOFF
    bl .Lx_puts
    mov w0, w20
    bl .Lx_puti
    adrp x0, .Lx_rbp_nl@PAGE
    add x0, x0, .Lx_rbp_nl@PAGEOFF
    bl .Lx_puts
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.Lx_emit_load:
    // w0 = slot
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    add w20, w0, #1
    lsl w20, w20, #3
    adrp x0, .Lx_ld_pre@PAGE
    add x0, x0, .Lx_ld_pre@PAGEOFF
    bl .Lx_puts
    mov w0, w20
    bl .Lx_puti
    adrp x0, .Lx_rbp_rax@PAGE
    add x0, x0, .Lx_rbp_rax@PAGEOFF
    bl .Lx_puts
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// =========================================================================
// Expression Codegen (result in %rax)
// =========================================================================
.Lx_primary:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    str x22, [sp, #32]

    bl .Lx_peek_kind
    cmp w0, #TOK_INT
    b.ne 1f
    bl .Lx_cur_tok
    ldr x20, [x0, #TOK_VAL_OFF]
    bl .Lx_adv
    adrp x0, .Lx_movq_imm@PAGE
    add x0, x0, .Lx_movq_imm@PAGEOFF
    bl .Lx_puts
    mov x0, x20
    bl .Lx_puti
    adrp x0, .Lx_to_rax@PAGE
    add x0, x0, .Lx_to_rax@PAGEOFF
    bl .Lx_puts
    b .Lx_prim_done
1:
    cmp w0, #TOK_KW_TRUE
    b.ne 2f
    bl .Lx_adv
    adrp x0, .Lx_movq_imm@PAGE
    add x0, x0, .Lx_movq_imm@PAGEOFF
    bl .Lx_puts
    mov x0, #1
    bl .Lx_puti
    adrp x0, .Lx_to_rax@PAGE
    add x0, x0, .Lx_to_rax@PAGEOFF
    bl .Lx_puts
    b .Lx_prim_done
2:
    cmp w0, #TOK_KW_FALSE
    b.ne 3f
    bl .Lx_adv
    adrp x0, .Lx_movq_imm@PAGE
    add x0, x0, .Lx_movq_imm@PAGEOFF
    bl .Lx_puts
    mov x0, #0
    bl .Lx_puti
    adrp x0, .Lx_to_rax@PAGE
    add x0, x0, .Lx_to_rax@PAGEOFF
    bl .Lx_puts
    b .Lx_prim_done
3:
    cmp w0, #TOK_LPAREN
    b.ne 4f
    bl .Lx_adv
    bl .Lx_expr
    mov w0, #TOK_RPAREN
    bl .Lx_expect
    b .Lx_prim_done
4:
    cmp w0, #TOK_IDENT
    b.ne .Lx_prim_err
    bl .Lx_cur_tok
    mov x20, x0                     // ident tok
    bl .Lx_adv
    mov w0, #TOK_LPAREN
    bl .Lx_match
    cbnz w0, .Lx_call

    // Local read
    ldr x0, [x20, #TOK_VAL_OFF]
    bl .Lx_find_local
    cbz x0, .Lx_prim_err
    ldr w0, [x0, #XG_LOC_SLOT]
    bl .Lx_emit_load
    b .Lx_prim_done

.Lx_call:
    // Check inline asm("..." [, in0])
    ldr w0, [x20, #TOK_LEN_OFF]
    cmp w0, #3
    b.ne .Lx_user_call
    ldr x0, [x20, #TOK_PTR_OFF]
    adrp x1, .Lx_kw_asm@PAGE
    add x1, x1, .Lx_kw_asm@PAGEOFF
    mov x2, #3
    bl _memcmp
    cbnz w0, .Lx_user_call

    bl .Lx_cur_tok
    mov x21, x0                     // str tok
    mov w0, #TOK_STRING
    bl .Lx_expect
    mov w0, #TOK_COMMA
    bl .Lx_match
    cbz w0, 41f
    bl .Lx_expr                     // in0 -> %rax
41:
    mov w0, #TOK_RPAREN
    bl .Lx_expect
    adrp x0, .Lx_indent@PAGE
    add x0, x0, .Lx_indent@PAGEOFF
    bl .Lx_puts
    ldr x0, [x21, #TOK_PTR_OFF]
    ldr w1, [x21, #TOK_LEN_OFF]
    bl .Lx_putbuf
    adrp x0, .Lx_nl@PAGE
    add x0, x0, .Lx_nl@PAGEOFF
    bl .Lx_puts
    b .Lx_prim_done

.Lx_user_call:
    mov w21, #0                     // argc
    bl .Lx_peek_kind
    cmp w0, #TOK_RPAREN
    b.eq 52f
51:
    bl .Lx_expr
    adrp x0, .Lx_push_rax@PAGE
    add x0, x0, .Lx_push_rax@PAGEOFF
    bl .Lx_puts
    add w21, w21, #1
    mov w0, #TOK_COMMA
    bl .Lx_match
    cbnz w0, 51b
52:
    mov w0, #TOK_RPAREN
    bl .Lx_expect
    // Pop args in reverse into rdi..r9
53:
    cbz w21, 59f
    sub w21, w21, #1
    cmp w21, #0
    b.ne 54f
    adrp x0, .Lx_pop0@PAGE
    add x0, x0, .Lx_pop0@PAGEOFF
    bl .Lx_puts
    b 53b
54:
    cmp w21, #1
    b.ne 55f
    adrp x0, .Lx_pop1@PAGE
    add x0, x0, .Lx_pop1@PAGEOFF
    bl .Lx_puts
    b 53b
55:
    cmp w21, #2
    b.ne 56f
    adrp x0, .Lx_pop2@PAGE
    add x0, x0, .Lx_pop2@PAGEOFF
    bl .Lx_puts
    b 53b
56:
    cmp w21, #3
    b.ne 57f
    adrp x0, .Lx_pop3@PAGE
    add x0, x0, .Lx_pop3@PAGEOFF
    bl .Lx_puts
    b 53b
57:
    cmp w21, #4
    b.ne 58f
    adrp x0, .Lx_pop4@PAGE
    add x0, x0, .Lx_pop4@PAGEOFF
    bl .Lx_puts
    b 53b
58:
    adrp x0, .Lx_pop5@PAGE
    add x0, x0, .Lx_pop5@PAGEOFF
    bl .Lx_puts
    b 53b
59:
    adrp x0, .Lx_call_pre@PAGE
    add x0, x0, .Lx_call_pre@PAGEOFF
    bl .Lx_puts
    ldr x0, [x20, #TOK_PTR_OFF]
    ldr w1, [x20, #TOK_LEN_OFF]
    bl .Lx_putbuf
    adrp x0, .Lx_nl@PAGE
    add x0, x0, .Lx_nl@PAGEOFF
    bl .Lx_puts
    b .Lx_prim_done

.Lx_prim_err:
    mov x0, #1
    str x0, [x19, #XG_ERR]
.Lx_prim_done:
    ldr x22, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

.Lx_unary:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov w0, #TOK_MINUS
    bl .Lx_match
    cbz w0, 1f
    bl .Lx_unary
    adrp x0, .Lx_neg@PAGE
    add x0, x0, .Lx_neg@PAGEOFF
    bl .Lx_puts
    ldp x29, x30, [sp], #16
    ret
1:
    mov w0, #TOK_BANG
    bl .Lx_match
    cbz w0, 2f
    bl .Lx_unary
    adrp x0, .Lx_not@PAGE
    add x0, x0, .Lx_not@PAGEOFF
    bl .Lx_puts
    ldp x29, x30, [sp], #16
    ret
2:
    ldp x29, x30, [sp], #16
    b .Lx_primary

.Lx_parse_mul:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    bl .Lx_unary
1:
    bl .Lx_peek_kind
    cmp w0, #TOK_STAR
    b.eq 2f
    cmp w0, #TOK_SLASH
    b.eq 2f
    cmp w0, #TOK_PERCENT
    b.eq 2f
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
2:
    mov w20, w0
    bl .Lx_adv
    adrp x0, .Lx_push_rax@PAGE
    add x0, x0, .Lx_push_rax@PAGEOFF
    bl .Lx_puts
    bl .Lx_unary
    adrp x0, .Lx_pop_rcx@PAGE
    add x0, x0, .Lx_pop_rcx@PAGEOFF
    bl .Lx_puts
    cmp w20, #TOK_STAR
    b.ne 3f
    adrp x0, .Lx_mul@PAGE
    add x0, x0, .Lx_mul@PAGEOFF
    bl .Lx_puts
    b 1b
3:
    cmp w20, #TOK_SLASH
    b.ne 4f
    adrp x0, .Lx_div@PAGE
    add x0, x0, .Lx_div@PAGEOFF
    bl .Lx_puts
    b 1b
4:
    adrp x0, .Lx_mod@PAGE
    add x0, x0, .Lx_mod@PAGEOFF
    bl .Lx_puts
    b 1b

.Lx_parse_add:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    bl .Lx_parse_mul
1:
    bl .Lx_peek_kind
    cmp w0, #TOK_PLUS
    b.eq 2f
    cmp w0, #TOK_MINUS
    b.eq 2f
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
2:
    mov w20, w0
    bl .Lx_adv
    adrp x0, .Lx_push_rax@PAGE
    add x0, x0, .Lx_push_rax@PAGEOFF
    bl .Lx_puts
    bl .Lx_parse_mul
    adrp x0, .Lx_pop_rcx@PAGE
    add x0, x0, .Lx_pop_rcx@PAGEOFF
    bl .Lx_puts
    cmp w20, #TOK_PLUS
    b.ne 3f
    adrp x0, .Lx_add@PAGE
    add x0, x0, .Lx_add@PAGEOFF
    bl .Lx_puts
    b 1b
3:
    adrp x0, .Lx_sub@PAGE
    add x0, x0, .Lx_sub@PAGEOFF
    bl .Lx_puts
    b 1b

.Lx_cmp:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    bl .Lx_parse_add
1:
    bl .Lx_peek_kind
    cmp w0, #TOK_EQEQ
    b.eq 2f
    cmp w0, #TOK_NEQ
    b.eq 2f
    cmp w0, #TOK_LT
    b.eq 2f
    cmp w0, #TOK_LE
    b.eq 2f
    cmp w0, #TOK_GT
    b.eq 2f
    cmp w0, #TOK_GE
    b.eq 2f
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
2:
    mov w20, w0
    bl .Lx_adv
    adrp x0, .Lx_push_rax@PAGE
    add x0, x0, .Lx_push_rax@PAGEOFF
    bl .Lx_puts
    bl .Lx_parse_add
    adrp x0, .Lx_pop_rcx@PAGE
    add x0, x0, .Lx_pop_rcx@PAGEOFF
    bl .Lx_puts
    adrp x0, .Lx_cmp_pre@PAGE
    add x0, x0, .Lx_cmp_pre@PAGEOFF
    bl .Lx_puts
    cmp w20, #TOK_EQEQ
    b.ne 3f
    adrp x0, .Lx_sete@PAGE
    add x0, x0, .Lx_sete@PAGEOFF
    b 9f
3:
    cmp w20, #TOK_NEQ
    b.ne 4f
    adrp x0, .Lx_setne@PAGE
    add x0, x0, .Lx_setne@PAGEOFF
    b 9f
4:
    cmp w20, #TOK_LT
    b.ne 5f
    adrp x0, .Lx_setl@PAGE
    add x0, x0, .Lx_setl@PAGEOFF
    b 9f
5:
    cmp w20, #TOK_LE
    b.ne 6f
    adrp x0, .Lx_setle@PAGE
    add x0, x0, .Lx_setle@PAGEOFF
    b 9f
6:
    cmp w20, #TOK_GT
    b.ne 7f
    adrp x0, .Lx_setg@PAGE
    add x0, x0, .Lx_setg@PAGEOFF
    b 9f
7:
    adrp x0, .Lx_setge@PAGE
    add x0, x0, .Lx_setge@PAGEOFF
9:
    bl .Lx_puts
    adrp x0, .Lx_set_post@PAGE
    add x0, x0, .Lx_set_post@PAGEOFF
    bl .Lx_puts
    b 1b

.Lx_expr:
    b .Lx_cmp

// =========================================================================
// Statement Codegen
// =========================================================================
.Lx_stmt:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    str x22, [sp, #32]

    bl .Lx_skip_semis
    bl .Lx_peek_kind

    // Skip fn declarations during main body pass
    cmp w0, #TOK_KW_FN
    b.ne 1f
    bl .Lx_adv
    bl .Lx_adv
    bl .Lx_skip_paren
    mov w0, #TOK_ARROW
    bl .Lx_match
    cbz w0, 10f
    bl .Lx_adv
10:
    bl .Lx_skip_brace
    b .Lx_stmt_done

1:
    // let / mut
    cmp w0, #TOK_KW_LET
    b.eq 11f
    cmp w0, #TOK_KW_MUT
    b.ne 2f
    bl .Lx_adv
    mov w21, #1
    b 12f
11:
    bl .Lx_adv
    mov w0, #TOK_KW_MUT
    bl .Lx_match
    mov w21, w0
12:
    bl .Lx_cur_tok
    mov x20, x0
    mov w0, #TOK_IDENT
    bl .Lx_expect
    mov w0, #TOK_COLON
    bl .Lx_match
    cbz w0, 13f
    bl .Lx_adv
13:
    mov w0, #TOK_EQ
    bl .Lx_expect
    bl .Lx_expr
    ldr x0, [x20, #TOK_VAL_OFF]
    mov w1, w21
    bl .Lx_add_local
    bl .Lx_emit_store
    b .Lx_stmt_done

2:
    // return
    cmp w0, #TOK_KW_RETURN
    b.ne 3f
    bl .Lx_adv
    bl .Lx_expr
    adrp x0, .Lx_epi@PAGE
    add x0, x0, .Lx_epi@PAGEOFF
    bl .Lx_puts
    b .Lx_stmt_done

3:
    // break
    cmp w0, #TOK_KW_BREAK
    b.ne 4f
    bl .Lx_adv
    adrp x0, .Lx_jmp_pre@PAGE
    add x0, x0, .Lx_jmp_pre@PAGEOFF
    bl .Lx_puts
    ldr x0, [x19, #XG_CUR_LOOP_END]
    bl .Lx_puti
    adrp x0, .Lx_nl@PAGE
    add x0, x0, .Lx_nl@PAGEOFF
    bl .Lx_puts
    b .Lx_stmt_done

4:
    // if / else
    cmp w0, #TOK_KW_IF
    b.ne 5f
    bl .Lx_adv
    bl .Lx_expr
    bl .Lx_next_lbl
    mov x20, x0                     // else_lbl
    bl .Lx_next_lbl
    mov x21, x0                     // end_lbl
    adrp x0, .Lx_jz_pre@PAGE
    add x0, x0, .Lx_jz_pre@PAGEOFF
    bl .Lx_puts
    mov x0, x20
    bl .Lx_puti
    adrp x0, .Lx_nl@PAGE
    add x0, x0, .Lx_nl@PAGEOFF
    bl .Lx_puts
    mov w0, #TOK_LBRACE
    bl .Lx_expect
41:
    bl .Lx_skip_semis
    bl .Lx_peek_kind
    cbz w0, 42f
    cmp w0, #TOK_RBRACE
    b.eq 42f
    bl .Lx_stmt
    ldr x0, [x19, #XG_ERR]
    cbnz x0, 42f
    b 41b
42:
    mov w0, #TOK_RBRACE
    bl .Lx_expect
    mov w0, #TOK_KW_ELSE
    bl .Lx_match
    cbz w0, 45f
    adrp x0, .Lx_jmp_pre@PAGE
    add x0, x0, .Lx_jmp_pre@PAGEOFF
    bl .Lx_puts
    mov x0, x21
    bl .Lx_puti
    adrp x0, .Lx_nl@PAGE
    add x0, x0, .Lx_nl@PAGEOFF
    bl .Lx_puts
    mov x0, x20
    bl .Lx_emit_lbl
    mov w0, #TOK_LBRACE
    bl .Lx_expect
43:
    bl .Lx_skip_semis
    bl .Lx_peek_kind
    cbz w0, 44f
    cmp w0, #TOK_RBRACE
    b.eq 44f
    bl .Lx_stmt
    ldr x0, [x19, #XG_ERR]
    cbnz x0, 44f
    b 43b
44:
    mov w0, #TOK_RBRACE
    bl .Lx_expect
    mov x0, x21
    bl .Lx_emit_lbl
    b .Lx_stmt_done
45:
    mov x0, x20
    bl .Lx_emit_lbl
    b .Lx_stmt_done

5:
    // while
    cmp w0, #TOK_KW_WHILE
    b.ne 6f
    bl .Lx_adv
    bl .Lx_next_lbl
    mov x20, x0                     // head_lbl
    bl .Lx_next_lbl
    mov x21, x0                     // end_lbl
    ldr x22, [x19, #XG_CUR_LOOP_END]
    str x21, [x19, #XG_CUR_LOOP_END]
    mov x0, x20
    bl .Lx_emit_lbl
    bl .Lx_expr
    adrp x0, .Lx_jz_pre@PAGE
    add x0, x0, .Lx_jz_pre@PAGEOFF
    bl .Lx_puts
    mov x0, x21
    bl .Lx_puti
    adrp x0, .Lx_nl@PAGE
    add x0, x0, .Lx_nl@PAGEOFF
    bl .Lx_puts
    mov w0, #TOK_LBRACE
    bl .Lx_expect
51:
    bl .Lx_skip_semis
    bl .Lx_peek_kind
    cbz w0, 52f
    cmp w0, #TOK_RBRACE
    b.eq 52f
    bl .Lx_stmt
    ldr x0, [x19, #XG_ERR]
    cbnz x0, 52f
    b 51b
52:
    mov w0, #TOK_RBRACE
    bl .Lx_expect
    adrp x0, .Lx_jmp_pre@PAGE
    add x0, x0, .Lx_jmp_pre@PAGEOFF
    bl .Lx_puts
    mov x0, x20
    bl .Lx_puti
    adrp x0, .Lx_nl@PAGE
    add x0, x0, .Lx_nl@PAGEOFF
    bl .Lx_puts
    mov x0, x21
    bl .Lx_emit_lbl
    str x22, [x19, #XG_CUR_LOOP_END]
    b .Lx_stmt_done

6:
    // Assignment: ident (= | += | -= | *= | /=) expr
    cmp w0, #TOK_IDENT
    b.ne 7f
    bl .Lx_peek_next_kind
    cmp w0, #TOK_EQ
    b.eq 60f
    cmp w0, #TOK_PLUS_EQ
    b.eq 60f
    cmp w0, #TOK_MINUS_EQ
    b.eq 60f
    cmp w0, #TOK_STAR_EQ
    b.eq 60f
    cmp w0, #TOK_SLASH_EQ
    b.ne 7f
60:
    mov w21, w0                     // op
    bl .Lx_cur_tok
    ldr x0, [x0, #TOK_VAL_OFF]
    bl .Lx_find_local
    cbz x0, 69f
    ldr w1, [x0, #XG_LOC_MUT]
    cbz w1, 69f                     // immutable `let` binding!
    mov x20, x0                     // LocalEntry*
    bl .Lx_adv
    bl .Lx_adv
    cmp w21, #TOK_EQ
    b.eq 65f
    ldr w0, [x20, #XG_LOC_SLOT]
    bl .Lx_emit_load
    adrp x0, .Lx_push_rax@PAGE
    add x0, x0, .Lx_push_rax@PAGEOFF
    bl .Lx_puts
    bl .Lx_expr
    adrp x0, .Lx_pop_rcx@PAGE
    add x0, x0, .Lx_pop_rcx@PAGEOFF
    bl .Lx_puts
    cmp w21, #TOK_PLUS_EQ
    b.ne 61f
    adrp x0, .Lx_add@PAGE
    add x0, x0, .Lx_add@PAGEOFF
    bl .Lx_puts
    b 66f
61:
    cmp w21, #TOK_MINUS_EQ
    b.ne 62f
    adrp x0, .Lx_sub@PAGE
    add x0, x0, .Lx_sub@PAGEOFF
    bl .Lx_puts
    b 66f
62:
    cmp w21, #TOK_STAR_EQ
    b.ne 63f
    adrp x0, .Lx_mul@PAGE
    add x0, x0, .Lx_mul@PAGEOFF
    bl .Lx_puts
    b 66f
63:
    adrp x0, .Lx_div@PAGE
    add x0, x0, .Lx_div@PAGEOFF
    bl .Lx_puts
    b 66f
65:
    bl .Lx_expr
66:
    ldr w0, [x20, #XG_LOC_SLOT]
    bl .Lx_emit_store
    b .Lx_stmt_done
69:
    mov x0, #1
    str x0, [x19, #XG_ERR]
    b .Lx_stmt_done

7:
    bl .Lx_expr
.Lx_stmt_done:
    ldr x22, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// =========================================================================
// Public Entry: int _rush_x64_emit_asm(const char *x0_src, size_t x1_len, uint32_t w2_flags)
// Returns 1 on success, 0 on error
// =========================================================================
.globl _rush_x64_emit_asm
_rush_x64_emit_asm:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    str x23, [sp, #48]

    mov x20, x0                     // src
    mov x21, x1                     // len

    mov x0, #1
    mov x1, #XG_SIZE
    bl _calloc
    cbz x0, .Lxg_fail_early
    mov x19, x0

    // Reuse shared lexer from src/lexer.S!
    mov x0, x20
    mov x1, x21
    add x2, x19, #XG_TOKS
    add x3, x19, #XG_TOK_CNT
    bl _rush_lex
    cbnz w0, .Lxg_clean_state

    adrp x0, .Lx_hdr@PAGE
    add x0, x0, .Lx_hdr@PAGEOFF
    bl .Lx_puts

    // Pass 1: emit all top-level `fn` definitions
    str xzr, [x19, #XG_POS]
.Lxg_fn_scan:
    bl .Lx_peek_kind
    cbz w0, .Lxg_main_pass
    cmp w0, #TOK_KW_FN
    b.eq .Lxg_emit_fn
    bl .Lx_adv
    b .Lxg_fn_scan

.Lxg_emit_fn:
    bl .Lx_adv                      // consume 'fn'
    bl .Lx_cur_tok
    mov x22, x0                     // fn name tok
    mov w0, #TOK_IDENT
    bl .Lx_expect
    adrp x0, .Lx_fn_pre@PAGE
    add x0, x0, .Lx_fn_pre@PAGEOFF
    bl .Lx_puts
    ldr x0, [x22, #TOK_PTR_OFF]
    ldr w1, [x22, #TOK_LEN_OFF]
    bl .Lx_putbuf
    adrp x0, .Lx_colon_nl@PAGE
    add x0, x0, .Lx_colon_nl@PAGEOFF
    bl .Lx_puts

    str xzr, [x19, #XG_NLOCALS]
    mov w0, #TOK_LPAREN
    bl .Lx_expect
    mov w23, #0                     // param idx
.Lxg_ploop:
    bl .Lx_peek_kind
    cmp w0, #TOK_RPAREN
    b.eq .Lxg_pdone
    mov w0, #TOK_KW_MUT
    bl .Lx_match
    mov w22, w0
    bl .Lx_cur_tok
    ldr x0, [x0, #TOK_VAL_OFF]
    mov w1, w22
    bl .Lx_add_local
    mov w22, w0                     // slot
    bl .Lx_adv
    mov w0, #TOK_COLON
    bl .Lx_match
    cbz w0, 1f
    bl .Lx_adv
1:
    // Store param reg (w23=0..5) into -(slot+1)*8(%rbp)
    cmp w23, #0
    b.ne 11f
    adrp x0, .Lx_p0@PAGE
    add x0, x0, .Lx_p0@PAGEOFF
    b 19f
11:
    cmp w23, #1
    b.ne 12f
    adrp x0, .Lx_p1@PAGE
    add x0, x0, .Lx_p1@PAGEOFF
    b 19f
12:
    cmp w23, #2
    b.ne 13f
    adrp x0, .Lx_p2@PAGE
    add x0, x0, .Lx_p2@PAGEOFF
    b 19f
13:
    cmp w23, #3
    b.ne 14f
    adrp x0, .Lx_p3@PAGE
    add x0, x0, .Lx_p3@PAGEOFF
    b 19f
14:
    cmp w23, #4
    b.ne 15f
    adrp x0, .Lx_p4@PAGE
    add x0, x0, .Lx_p4@PAGEOFF
    b 19f
15:
    adrp x0, .Lx_p5@PAGE
    add x0, x0, .Lx_p5@PAGEOFF
19:
    bl .Lx_puts
    add w0, w22, #1
    lsl w0, w0, #3
    bl .Lx_puti
    adrp x0, .Lx_rbp_nl@PAGE
    add x0, x0, .Lx_rbp_nl@PAGEOFF
    bl .Lx_puts

    add w23, w23, #1
    mov w0, #TOK_COMMA
    bl .Lx_match
    b .Lxg_ploop

.Lxg_pdone:
    mov w0, #TOK_RPAREN
    bl .Lx_expect
    mov w0, #TOK_ARROW
    bl .Lx_match
    cbz w0, 2f
    bl .Lx_adv
2:
    mov w0, #TOK_LBRACE
    bl .Lx_expect
.Lxg_fn_body:
    bl .Lx_skip_semis
    bl .Lx_peek_kind
    cbz w0, .Lxg_fn_end
    cmp w0, #TOK_RBRACE
    b.eq .Lxg_fn_end
    bl .Lx_stmt
    ldr x0, [x19, #XG_ERR]
    cbnz x0, .Lxg_fn_end
    b .Lxg_fn_body
.Lxg_fn_end:
    mov w0, #TOK_RBRACE
    bl .Lx_expect
    adrp x0, .Lx_epi@PAGE
    add x0, x0, .Lx_epi@PAGEOFF
    bl .Lx_puts
    b .Lxg_fn_scan

    // Pass 2: emit _rush_entry (top-level statements)
.Lxg_main_pass:
    str xzr, [x19, #XG_POS]
    str xzr, [x19, #XG_NLOCALS]
    adrp x0, .Lx_entry@PAGE
    add x0, x0, .Lx_entry@PAGEOFF
    bl .Lx_puts
.Lxg_main_loop:
    bl .Lx_skip_semis
    bl .Lx_peek_kind
    cbz w0, .Lxg_main_done
    bl .Lx_stmt
    ldr x0, [x19, #XG_ERR]
    cbnz x0, .Lxg_main_done
    b .Lxg_main_loop
.Lxg_main_done:
    adrp x0, .Lx_epi@PAGE
    add x0, x0, .Lx_epi@PAGEOFF
    bl .Lx_puts

    ldr x0, [x19, #XG_ERR]
    cmp x0, #0
    cset w22, eq                    // 1 if ok, 0 if err

    ldr x0, [x19, #XG_TOKS]
    bl _free
    mov x0, x19
    bl _free
    mov w0, w22
    b .Lxg_ret

.Lxg_clean_state:
    mov x0, x19
    bl _free
.Lxg_fail_early:
    mov w0, #0
.Lxg_ret:
    ldr x23, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
