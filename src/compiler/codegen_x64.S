// Rush Unified Compiler — x86_64 Target Code Generator (AT&T .s Emitter)
// Runs inside the single `build/rush` binary using the shared `src/compiler/lexer.S` frontend.
// Triggered by: `build/rush --target=x86_64 --emit-asm [-e '<code...>' | <script.r>]`
// int _rush_x64_emit_asm(const char *x0_src, size_t x1_len, uint32_t w2_flags) -> 1 ok, 0 err

#include "defs.inc"

// State layout (x19 = X64Gen*, 16 KiB via calloc)
#define XG_TOKS                 0
#define XG_TOK_CNT              8
#define XG_POS                  16
#define XG_ERR                  24
#define XG_LBL                  32
#define XG_RETURN_TYPE          40
#define XG_CUR_LOOP_END         48
#define XG_NLOCALS              56
#define XG_LOCALS_OFF           64      // 64 * 24 = 1536B: [0]=hash(8), [8]=slot(4), [12]=mut(4), [16]=sid(8)
#define XG_LOC_HASH             0
#define XG_LOC_SLOT             8
#define XG_LOC_MUT              12
#define XG_LOC_SID              16
#define XG_LOC_SIZE             24
#define XG_MAX_LOCALS           64
#define XG_LOOP_DEPTH           1600
#define XG_LOOPS_OFF            1608    // 16 * 32 = 512B: [0]=tok(8), [8]=head_lbl(8), [16]=end_lbl(8)
#define XG_LP_TOK               0
#define XG_LP_HEAD              8
#define XG_LP_END               16
#define XG_LP_SIZE              32
#define XG_MAX_LOOPS            16
#define XG_LAST_SID             2120
#define XG_NSTRUCTS             2128
#define XG_STRUCTS_OFF          2136    // 32 * 160 = 5120B (ends at 7256)
#define XG_ST_HASH              0
#define XG_ST_NFIELDS           8
#define XG_ST_FIELDS_OFF        16
#define XG_ST_SIZE              160
#define XG_MAX_STRUCTS          32
#define XG_MAX_FIELDS           16
#define XG_NFNS                 7256
#define XG_FNS_OFF              7264    // 64 * 32 = 2048B (ends at 9312)
#define XG_FN_HASH              0
#define XG_FN_RETSID            8       // i32
#define XG_FN_NPARAMS           12      // u16
#define XG_FN_FLOAT_ARGS        14      // bit per argument
#define XG_FN_PAR_POS           16
#define XG_FN_RET_EXPR_POS      24      // 1-based token idx after `return`, 0 if not inlineable
#define XG_FN_SIZE              32
#define XG_MAX_FNS              64
#define XG_LOC_START            9312
#define XG_INLINE_DEPTH         9320
#define XG_NLAMBDAS             9328
#define XG_LAMBDAS_OFF          9336    // 64 * 32 = 2048B (ends at 11384)
#define XG_BRZ_LBL              11384   // lbl+1 when fusing cmp+jcc, -1 when fused, 0 otherwise
#define XG_LAM_ID               0
#define XG_LAM_POS              8
#define XG_LAM_SIZE             32
#define XG_MAX_LAMBDAS          64
#define XG_STACK_LIMIT          11392   // lowest sp the recursive parser may reach
#define XG_ABORT_FP             11400   // driver frame XG_STACK_GUARD unwinds to
#define XG_ABORT_REGS           11408   // x24..x28 as the driver's caller left them (40 bytes)
#define XG_OUTPUT_FD            11448   // -1 for check only
// Which locals every path has declared, as in the ARM64 front end
// (jit/symbols.inc). A mask bit is a local's index, which is its slot.
#define XG_FLOW_EXIT            11456   // 1 after return/break/continue until the enclosing block ends
#define XG_BLOCK_PRE            11464   // locals declared on every path where the innermost block began
#define XG_BLOCK_END            11472   // locals declared where the latest block ended (all ones: no way out)
#define XG_RETYPED              11480   // locals a `let` gave another type in place since the current else-arm began
#define XG_SHADOWS              11488   // locals that took a name over for another type until their block ends
#define XG_SIZE                 16384

// Opens every routine that closes a recursion cycle driven by the source
// text: .Lx_expr, .Lx_unary, .Lx_stmt, .Lx_skip_type. A new mutually
// recursive routine needs its own guard. Below XG_STACK_LIMIT the emit is
// abandoned as an ordinary error instead of faulting.
.macro XG_STACK_GUARD
    stp x16, x17, [sp, #-16]!
    mov x16, sp
    ldr x17, [x19, #XG_STACK_LIMIT]
    cmp x16, x17
    ldp x16, x17, [sp], #16
    b.lo .Lx_abort
.endm

.section __TEXT,__cstring,cstring_literals
.align 2
.Lx_hdr:
    .asciz "// Rush Unified Compiler — x86_64 Target Assembly\n.text\n.p2align 4\n"
.Lx_entry:
    .asciz ".globl _rush_entry\n_rush_entry:\n    pushq %rbp\n    pushq %rbx\n    pushq %r12\n    pushq %r13\n    pushq %r14\n    pushq %r15\n    movq %rsp, %rbp\n    subq $536, %rsp\n"
.Lx_epi:
    .asciz "    movq %rbp, %rsp\n    popq %r15\n    popq %r14\n    popq %r13\n    popq %r12\n    popq %rbx\n    popq %rbp\n    ret\n"
.Lx_pub:        .asciz "pub"
.Lx_fn_pre:     .asciz "\n.p2align 4\n_rush_fn_"
.Lx_lam_pre:    .asciz "\n.p2align 4\n_rush_lam_"
.Lx_colon_nl:   .asciz ":\n    pushq %rbp\n    pushq %rbx\n    pushq %r12\n    pushq %r13\n    pushq %r14\n    pushq %r15\n    movq %rsp, %rbp\n    subq $536, %rsp\n"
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
.Lx_bnot:       .asciz "    notq %rax\n"
.Lx_not:        .asciz "    testq %rax, %rax\n    sete %al\n    movzbq %al, %rax\n"
.Lx_cmp_pre:    .asciz "    cmpq %rax, %rcx\n"
.Lx_set_post:   .asciz " %al\n    movzbq %al, %rax\n"
.Lx_sete:       .asciz "    sete"
.Lx_setne:      .asciz "    setne"
.Lx_setl:       .asciz "    setl"
.Lx_setle:      .asciz "    setle"
.Lx_setg:       .asciz "    setg"
.Lx_setge:      .asciz "    setge"
.Lx_jne_pre:    .asciz "    jne .Lrx_"
.Lx_je_pre:     .asciz "    je .Lrx_"
.Lx_jge_pre:    .asciz "    jge .Lrx_"
.Lx_jg_pre:     .asciz "    jg .Lrx_"
.Lx_jle_pre:    .asciz "    jle .Lrx_"
.Lx_jl_pre:     .asciz "    jl .Lrx_"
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
.Lx_leaq_lam:   .asciz "    leaq _rush_lam_"
.Lx_rip_add1:   .asciz "(%rip), %rax\n    addq $1, %rax\n"
.Lx_calloc_pre: .asciz "    movq %rsp, -520(%rbp)\n    andq $-16, %rsp\n    movq $"
.Lx_calloc_post:.asciz ", %rdi\n    movq $8, %rsi\n    call _calloc\n    movq -520(%rbp), %rsp\n    pushq %rax\n"
.Lx_st_fld0:    .asciz "    movq (%rsp), %rcx\n    movq %rax, "
.Lx_rcx_nl:     .asciz "(%rcx)\n"
.Lx_ld_fld0:    .asciz "    movq "
.Lx_rax_rax:    .asciz "(%rax), %rax\n"
.Lx_rbp_rcx:    .asciz "(%rbp), %rcx\n"
.Lx_rcx_rax:    .asciz "(%rcx), %rax\n"
.Lx_st_fld_rax: .asciz "    movq %rax, "
.Lx_call_del:   .asciz "    popq %r11\n    andq $-2, %r11\n    callq *%r11\n"
.Lx_call_and2:  .asciz "    andq $-2, %r11\n    callq *%r11\n"
.Lx_ld_r11_pre: .asciz "    movq -"
.Lx_rbp_r11:    .asciz "(%rbp), %r11\n"
.Lx_jnz_pre:    .asciz "    testq %rax, %rax\n    jne .Lrx_"
.Lx_setne_rax:  .asciz "    testq %rax, %rax\n    setne %al\n    movzbq %al, %rax\n"
.Lx_mov0_rax:   .asciz "    movq $0, %rax\n"
.Lx_mov1_rax:   .asciz "    movq $1, %rax\n"
.Lx_reg_rbx:    .asciz "%rbx"
.Lx_reg_r12:    .asciz "%r12"
.Lx_reg_r13:    .asciz "%r13"
.Lx_reg_r14:    .asciz "%r14"
.Lx_reg_r15:    .asciz "%r15"
.Lx_arg_rdi:    .asciz "%rdi"
.Lx_arg_rsi:    .asciz "%rsi"
.Lx_arg_rdx:    .asciz "%rdx"
.Lx_arg_rcx:    .asciz "%rcx"
.Lx_arg_r8:     .asciz "%r8"
.Lx_arg_r9:     .asciz "%r9"
.Lx_mov_pre:    .asciz "    movq "
.Lx_comma_sp:   .asciz ", "
.Lx_comma_rax:  .asciz ", %rax\n"
.Lx_comma_rcx:  .asciz ", %rcx\n"
.Lx_comma_r11:  .asciz ", %r11\n"
.Lx_rax_comma:  .asciz "    movq %rax, "
.Lx_addq_imm:   .asciz "    addq $"
.Lx_subq_imm:   .asciz "    subq $"
.Lx_imul_imm:   .asciz "    imulq $"
.Lx_imul_tail:  .asciz ", %rax, %rax\n"
.Lx_andq_imm:   .asciz "    andq $"
.Lx_cmpq_imm:   .asciz "    cmpq $"
.Lx_cmp_tail:   .asciz ", %rax\n"
.Lx_addq_rax:   .asciz "    addq %rax, "
.Lx_subq_rax:   .asciz "    subq %rax, "
.Lx_addq_pre:   .asciz "    addq "
.Lx_subq_pre:   .asciz "    subq "
.Lx_imulq_pre:  .asciz "    imulq "
.Lx_andq_pre:   .asciz "    andq "
.Lx_cmpq_pre:   .asciz "    cmpq "
.Lx_shlq_imm:   .asciz "    shlq $"
.Lx_sarq_imm:   .asciz "    sarq $"
.Lx_add_rax_rax:.asciz "    addq %rax, %rax\n"
.Lx_lea_mul3:   .asciz "    leaq (%rax,%rax,2), %rax\n"
.Lx_lea_mul5:   .asciz "    leaq (%rax,%rax,4), %rax\n"
.Lx_lea_mul9:   .asciz "    leaq (%rax,%rax,8), %rax\n"

.section __TEXT,__text,regular,pure_instructions
.align 2

#include "x64/scalars.inc"

.Lx_puts:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x1, x0
    ldr w0, [x19, #XG_OUTPUT_FD]
    tbnz w0, #31, .Lx_wrote
    bl _rush_write_cstr
    b .Lx_write_result

.Lx_puti:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x1, x0
    ldr w0, [x19, #XG_OUTPUT_FD]
    tbnz w0, #31, .Lx_wrote
    bl _rush_write_i64
    b .Lx_write_result

.Lx_putbuf:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x2, x1
    mov x1, x0
    ldr w0, [x19, #XG_OUTPUT_FD]
    tbnz w0, #31, .Lx_wrote
    bl _rush_write_buf
.Lx_write_result:
    tbz x0, #63, .Lx_wrote
    mov x9, #1
    str x9, [x19, #XG_ERR]
.Lx_wrote:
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

// After the first error every caller sees end of input. A mismatch consumes
// nothing, so a loop waiting for its closing token would otherwise spin.
.Lx_peek_kind:
    ldr x0, [x19, #XG_ERR]
    cbnz x0, 1f
    ldr x0, [x19, #XG_POS]
    ldr x1, [x19, #XG_TOKS]
    add x0, x1, x0, lsl #5
    ldr w0, [x0, #TOK_KIND_OFF]
    ret
1:
    mov w0, #TOK_EOF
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

// The last token is EOF and the cursor never passes it: every reader
// indexes toks[XG_POS] without a bound of its own.
.Lx_adv:
    ldr x0, [x19, #XG_POS]
    ldr x1, [x19, #XG_TOK_CNT]
    add x0, x0, #1
    cmp x0, x1
    b.hs 1f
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

// Find local by hash x0 for a read -> returns entry* or 0. The newest entry
// of a name wins. One that some path has not declared (LOC_UNDECL_BIT in
// XG_LOC_MUT) cannot be read: that is an error unless the code is unreachable.
.Lx_find_local:
    mov x7, #1
    b 0f
// The same for a declaration or a plain assignment, which read nothing.
.Lx_find_local_any:
    mov x7, #0
0:
    ldr x1, [x19, #XG_NLOCALS]
    add x2, x19, #XG_LOCALS_OFF
    ldr x3, [x19, #XG_LOC_START]
    mov x8, #0
1:
    cmp x3, x1
    b.hs 2f
    mov x4, #XG_LOC_SIZE
    mul x4, x3, x4
    add x5, x2, x4
    ldr x6, [x5, #XG_LOC_HASH]
    cmp x6, x0
    csel x8, x5, x8, eq
    add x3, x3, #1
    b 1b
2:
    mov x0, x8
    cbz x0, 3f
    cbz x7, 3f
    ldr w6, [x0, #XG_LOC_MUT]
    tbz w6, #2, 3f
    ldr x6, [x19, #XG_FLOW_EXIT]
    cbnz x6, 3f
    mov x6, #1
    str x6, [x19, #XG_ERR]
3:
    ret

// Return x0 = bitmask of the locals declared on every path to this point,
// all ones where the point cannot be reached.
.Lx_declared_mask:
    ldr x0, [x19, #XG_FLOW_EXIT]
    cbnz x0, 4f
    ldr x1, [x19, #XG_NLOCALS]
    add x2, x19, #XG_LOCALS_OFF
    ldr x3, [x19, #XG_LOC_START]
    mov x7, #XG_LOC_SIZE
1:
    cmp x3, x1
    b.hs 3f
    madd x5, x3, x7, x2
    ldr x6, [x5, #XG_LOC_HASH]
    cbz x6, 2f                  // reserved or retired
    ldr w6, [x5, #XG_LOC_MUT]
    tbnz w6, #2, 2f
    mov x6, #1
    lsl x6, x6, x3
    orr x0, x0, x6
2:
    add x3, x3, #1
    b 1b
3:
    ret
4:
    mov x0, #-1
    ret

// Undeclare every local outside bitmask x0. One that took a name over for
// another type (XG_SHADOWS) is retired, so the name is its owner's again.
.Lx_undeclare_outside:
    ldr x1, [x19, #XG_NLOCALS]
    add x2, x19, #XG_LOCALS_OFF
    ldr x3, [x19, #XG_LOC_START]
    ldr x4, [x19, #XG_SHADOWS]
    mov x7, #XG_LOC_SIZE
1:
    cmp x3, x1
    b.hs 3f
    lsr x6, x0, x3
    tbnz x6, #0, 2f
    madd x5, x3, x7, x2
    ldr w6, [x5, #XG_LOC_MUT]
    orr w6, w6, #LOC_UNDECL_BIT
    str w6, [x5, #XG_LOC_MUT]
    lsr x6, x4, x3
    tbz x6, #0, 2f
    str xzr, [x5, #XG_LOC_HASH]
    mov x6, #1
    lsl x6, x6, x3
    bic x4, x4, x6
2:
    add x3, x3, #1
    b 1b
3:
    str x4, [x19, #XG_SHADOWS]
    ret

// Declare the locals in bitmask x0.
.Lx_declare_mask:
    ldr x1, [x19, #XG_NLOCALS]
    add x2, x19, #XG_LOCALS_OFF
    ldr x3, [x19, #XG_LOC_START]
    mov x7, #XG_LOC_SIZE
1:
    cmp x3, x1
    b.hs 3f
    lsr x6, x0, x3
    tbz x6, #0, 2f
    madd x5, x3, x7, x2
    ldr w6, [x5, #XG_LOC_MUT]
    bic w6, w6, #LOC_UNDECL_BIT
    str w6, [x5, #XG_LOC_MUT]
2:
    add x3, x3, #1
    b 1b
3:
    ret

// A function, a lambda or the top level starts with nothing declared.
.Lx_flow_reset:
    str xzr, [x19, #XG_FLOW_EXIT]
    str xzr, [x19, #XG_BLOCK_PRE]
    str xzr, [x19, #XG_RETYPED]
    str xzr, [x19, #XG_SHADOWS]
    ret

// Parse `{ stmt* }` that some paths skip. What it declares is undeclared
// again where it ends, and XG_BLOCK_END tells an if/else what its arm had
// declared.
.Lx_block:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    str x22, [sp, #32]
    ldr x21, [x19, #XG_FLOW_EXIT]
    ldr x22, [x19, #XG_BLOCK_PRE]
    bl .Lx_declared_mask
    mov x20, x0                 // declared before the block
    str x20, [x19, #XG_BLOCK_PRE]
    mov w0, #TOK_LBRACE
    bl .Lx_expect
1:
    bl .Lx_skip_semis
    bl .Lx_peek_kind
    cbz w0, 2f
    cmp w0, #TOK_RBRACE
    b.eq 2f
    bl .Lx_stmt
    ldr x0, [x19, #XG_ERR]
    cbnz x0, 2f
    b 1b
2:
    mov w0, #TOK_RBRACE
    bl .Lx_expect
    bl .Lx_declared_mask
    str x0, [x19, #XG_BLOCK_END]
    and x0, x0, x20
    bl .Lx_undeclare_outside
    str x22, [x19, #XG_BLOCK_PRE]
    str x21, [x19, #XG_FLOW_EXIT]
    ldr x22, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Declare a local for `let` (x0 = hash, w1 = is_mut, x2 = sid) -> w0 = slot.
// A name that is already there keeps its slot. With another type, one that
// the code around this block can still read gets a new slot above it until
// the block ends; one that nobody can read changes in place, and an if/else
// must not then take it for declared by both arms.
.Lx_declare_local:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov x20, x0
    mov w21, w1
    mov x22, x2
    mov x23, #0                 // takes the name over
    bl .Lx_find_local_any
    cbz x0, 3f
    add x9, x19, #XG_LOCALS_OFF
    sub x9, x0, x9
    mov x10, #XG_LOC_SIZE
    udiv x9, x9, x10
    mov x11, #1
    lsl x11, x11, x9
    ldr x10, [x0, #XG_LOC_SID]
    cmp x10, x22
    b.eq 2f
    ldr w10, [x0, #XG_LOC_MUT]
    tbnz w10, #2, 1f
    ldr x12, [x19, #XG_BLOCK_PRE]
    mov x23, #1
    tst x12, x11
    b.ne 3f
1:
    ldr x12, [x19, #XG_RETYPED]
    orr x12, x12, x11
    str x12, [x19, #XG_RETYPED]
2:
    str x22, [x0, #XG_LOC_SID]
    str w21, [x0, #XG_LOC_MUT]
    ldr w0, [x0, #XG_LOC_SLOT]
    b 9f
3:
    mov x0, x20
    mov w1, w21
    bl .Lx_add_local
    cbz x1, 9f
    str x22, [x1, #XG_LOC_SID]
    ldr x9, [x19, #XG_SHADOWS]
    mov x10, #1
    lsl x10, x10, x0
    bic x9, x9, x10
    lsl x10, x23, x0
    orr x9, x9, x10
    str x9, [x19, #XG_SHADOWS]
9:
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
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
    mov x7, #-1
    str x7, [x5, #XG_LOC_SID]
    add x6, x2, #1
    str x6, [x19, #XG_NLOCALS]
    mov w0, w2
    mov x1, x5
    ret
1:
    mov x0, #1
    str x0, [x19, #XG_ERR]
    mov w0, #0
    mov x1, #0
    ret

// Find struct index by name hash x0 -> x0 = sid (0..n-1) or -1
.Lx_find_struct:
    ldr x1, [x19, #XG_NSTRUCTS]
    add x2, x19, #XG_STRUCTS_OFF
    mov x3, #0
1:
    cmp x3, x1
    b.hs 2f
    mov x4, #XG_ST_SIZE
    mul x4, x3, x4
    add x5, x2, x4
    ldr x6, [x5, #XG_ST_HASH]
    cmp x6, x0
    b.eq 3f
    add x3, x3, #1
    b 1b
2:
    mov x0, #-1
    ret
3:
    mov x0, x3
    ret

// Find field index inside struct x0 by field hash x1 -> x0 = idx or -1
.Lx_find_struct_field:
    cmp x0, #0
    b.lt 2f
    ldr x2, [x19, #XG_NSTRUCTS]
    cmp x0, x2
    b.hs 2f
    add x3, x19, #XG_STRUCTS_OFF
    mov x4, #XG_ST_SIZE
    mul x4, x0, x4
    add x3, x3, x4
    ldr x5, [x3, #XG_ST_NFIELDS]
    add x3, x3, #XG_ST_FIELDS_OFF
    mov x6, #0
1:
    cmp x6, x5
    b.hs 2f
    ldr x7, [x3, x6, lsl #3]
    cmp x7, x1
    b.eq 3f
    add x6, x6, #1
    b 1b
2:
    mov x0, #-1
    ret
3:
    mov x0, x6
    ret

// Resolve field byte offset: x0 = preferred sid (-1 if unknown), x1 = field hash -> x0 = byte_off or -1
.Lx_resolve_field_offset:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    str x22, [sp, #32]
    mov x20, x0
    mov x21, x1
    cmp x20, #0
    b.lt 1f
    bl .Lx_find_struct_field
    cmp x0, #0
    b.lt 1f
    lsl x0, x0, #3
    b 9f
1:
    ldr x22, [x19, #XG_NSTRUCTS]
    mov x20, #0
2:
    cmp x20, x22
    b.hs 3f
    mov x0, x20
    mov x1, x21
    bl .Lx_find_struct_field
    cmp x0, #0
    b.lt 21f
    lsl x0, x0, #3
    b 9f
21:
    add x20, x20, #1
    b 2b
3:
    mov x0, #-1
9:
    ldr x22, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Find fn entry pointer by fn hash x0 -> x0 = entry* or 0
.Lx_find_fn_entry:
    ldr x1, [x19, #XG_NFNS]
    mov x2, #XG_FNS_OFF
    add x2, x19, x2
    mov x3, #0
1:
    cmp x3, x1
    b.hs 2f
    lsl x4, x3, #5
    add x5, x2, x4
    ldr x6, [x5, #XG_FN_HASH]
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

#include "x64/calls.inc"

// Try inlining a non-recursive single-return fn call after '(' was consumed.
// Inputs: x0 = FnEntry*, w1 = pipe_mode (1 if arg0 is live in %rax, else 0).
// Output: w0 = 1 if inlined (result in %rax, XG_LAST_SID updated), 0 if caller should emit normal call.
.Lx_try_inline_call:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    mov w21, w1                 // pipe_mode
    ldr x9, [x19, #XG_INLINE_DEPTH]
    cbnz x9, .Lx_ti_no
    mov x20, x0                 // FnEntry*
    ldr x9, [x20, #XG_FN_RET_EXPR_POS]
    cbz x9, .Lx_ti_no
    ldrh w22, [x20, #XG_FN_NPARAMS]
    cmp w22, w21
    b.lo .Lx_ti_no
    cmp w22, #4
    b.hi .Lx_ti_no
    ldr x23, [x19, #XG_NLOCALS] // old_nlocals
    uxtw x9, w22
    add x10, x23, x9
    cmp x10, #XG_MAX_LOCALS
    b.hi .Lx_ti_no

    // Reserve slots [old_n .. old_n + nparams - 1] with zero hashes so nested inline calls don't collide
    str x10, [x19, #XG_NLOCALS]
    mov x11, x23
    add x12, x19, #XG_LOCALS_OFF
    mov x13, #XG_LOC_SIZE
1:
    cmp x11, x10
    b.hs 2f
    mul x14, x11, x13
    add x14, x12, x14
    str xzr, [x14, #XG_LOC_HASH]
    add x11, x11, #1
    b 1b
2:
    mov w24, #0                 // idx
    cbz w21, 3f
    mov w0, w23
    bl .Lx_store_inline_arg
    mov w24, #1
3:
    bl .Lx_peek_kind
    cmp w0, #TOK_RPAREN
    b.eq 5f
4:
    bl .Lx_expr
    cmp w24, w22
    b.hs 41f
    add w0, w23, w24
    bl .Lx_store_inline_arg
41:
    add w24, w24, #1
    mov w0, #TOK_COMMA
    bl .Lx_match
    cbnz w0, 4b
5:
    mov w0, #TOK_RPAREN
    bl .Lx_expect
    cmp w24, w22
    b.eq 51f
    mov x9, #1
    str x9, [x19, #XG_ERR]
51:
    // Save caller pos & loc_start; increment inline depth
    ldr x24, [x19, #XG_POS]     // caller_pos
    ldr x25, [x19, #XG_LOC_START] // old_loc_start
    mov x9, #1
    str x9, [x19, #XG_INLINE_DEPTH]

    // Populate callee param metadata into slots [old_n .. old_n + nparams - 1]
    ldr x9, [x20, #XG_FN_PAR_POS]
    str x9, [x19, #XG_POS]
    mov w0, #TOK_LPAREN
    bl .Lx_expect
    mov w21, #0                 // j
6:
    cmp w21, w22
    b.hs 7f
    mov w0, #TOK_KW_MUT
    bl .Lx_match
    bl .Lx_cur_tok
    ldr x9, [x0, #TOK_VAL_OFF]  // param hash
    bl .Lx_adv
    stp x9, xzr, [sp, #-16]!
    mov x0, #-1
    mov w0, #TOK_COLON
    bl .Lx_match
    mov x1, #-1
    cbz w0, 61f
    bl .Lx_skip_type
    mov x1, x0
61:
    ldp x9, xzr, [sp], #16
    uxtw x10, w21
    add x10, x23, x10
    mov x11, #XG_LOC_SIZE
    mul x11, x10, x11
    add x12, x19, #XG_LOCALS_OFF
    add x12, x12, x11
    str x9, [x12, #XG_LOC_HASH]
    str w10, [x12, #XG_LOC_SLOT]
    mov w13, #1
    str w13, [x12, #XG_LOC_MUT]
    cmp x1, #-1
    b.eq .Lx_inferred_arg
    str x1, [x12, #XG_LOC_SID]
.Lx_inferred_arg:
    add w21, w21, #1
    mov w0, #TOK_COMMA
    bl .Lx_match
    b 6b
7:
    str x23, [x19, #XG_LOC_START]
    ldr x9, [x20, #XG_FN_RET_EXPR_POS]
    sub x9, x9, #1
    str x9, [x19, #XG_POS]
    bl .Lx_expr

    str x25, [x19, #XG_LOC_START]
    str x23, [x19, #XG_NLOCALS]
    str x24, [x19, #XG_POS]
    str xzr, [x19, #XG_INLINE_DEPTH]
    ldrsw x0, [x20, #XG_FN_RETSID]
    cmp x0, #XG_F64
    b.ne .Lx_inline_type
    bl .Lx_promote_result
    b 8f
.Lx_inline_type:
    cmp x0, #0
    b.lt 8f
    str x0, [x19, #XG_LAST_SID]
8:
    mov w0, #1
    b .Lx_ti_ret

.Lx_ti_no:
    mov w0, #0
.Lx_ti_ret:
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// Skip optional `< ... >` generic argument list
.Lx_skip_angle:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov w0, #TOK_LT
    bl .Lx_match
    cbz w0, 9f
    mov w20, #1
1:
    cbz w20, 9f
    bl .Lx_peek_kind
    cbz w0, 9f
    cmp w0, #TOK_LT
    b.ne 2f
    add w20, w20, #1
    b 3f
2:
    cmp w0, #TOK_GT
    b.ne 3f
    sub w20, w20, #1
3:
    bl .Lx_adv
    b 1b
9:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Skip type annotation (`fn(...) -> T`, `Ident<...>`, `Ident`), returns x0 = struct_id or -1
.Lx_skip_type:
    XG_STACK_GUARD
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    bl .Lx_peek_kind
    cmp w0, #TOK_KW_FN
    b.ne 1f
    bl .Lx_adv                      // 'fn'
    bl .Lx_skip_paren
    mov w0, #TOK_ARROW
    bl .Lx_match
    cbz w0, 8f
    bl .Lx_skip_type
8:
    mov x0, #-1
    b 9f
1:
    cmp w0, #TOK_IDENT
    b.ne 8b
    bl .Lx_cur_tok
    ldr x20, [x0, #TOK_VAL_OFF]
    ldr w9, [x0, #TOK_LEN_OFF]
    cmp w9, #5
    b.ne .Lx_named_type
    ldr x0, [x0, #TOK_PTR_OFF]
    adrp x1, .Lxf_name@PAGE
    add x1, x1, .Lxf_name@PAGEOFF
    mov w2, #5
    bl _memcmp
    cbnz w0, .Lx_named_type
    bl .Lx_adv
    mov x0, #XG_F64
    b 9f
.Lx_named_type:
    bl .Lx_adv
    bl .Lx_peek_kind
    cmp w0, #TOK_LT
    b.ne 2f
    bl .Lx_skip_angle
    mov x0, #-1
    b 9f
2:
    mov x0, x20
    bl .Lx_find_struct
9:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Non-destructive check at '(' whether this is `(...) => ...` -> w0 = 1/0
.Lx_is_lambda:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    ldr x20, [x19, #XG_POS]
    mov w21, #0
    mov w0, #TOK_LPAREN
    bl .Lx_match
    cbz w0, 9f
    bl .Lx_peek_kind
    cmp w0, #TOK_RPAREN
    b.eq 5f
1:
    mov w0, #TOK_KW_MUT
    bl .Lx_match
    mov w0, #TOK_IDENT
    bl .Lx_match
    cbz w0, 9f
    mov w0, #TOK_COLON
    bl .Lx_match
    cbz w0, 2f
    bl .Lx_skip_type
2:
    mov w0, #TOK_COMMA
    bl .Lx_match
    cbnz w0, 1b
5:
    mov w0, #TOK_RPAREN
    bl .Lx_match
    cbz w0, 9f
    bl .Lx_peek_kind
    cmp w0, #TOK_FAT_ARROW
    cset w21, eq
9:
    str x20, [x19, #XG_POS]
    mov w0, w21
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Skip unparenthesized expression body after `=>`
.Lx_skip_lambda_expr:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov w20, #0                 // bracket depth
1:
    bl .Lx_peek_kind
    cbz w0, 9f
    cbnz w20, 2f
    cmp w0, #TOK_SEMI
    b.eq 9f
    cmp w0, #TOK_COMMA
    b.eq 9f
    cmp w0, #TOK_RPAREN
    b.eq 9f
    cmp w0, #TOK_RBRACE
    b.eq 9f
    cmp w0, #TOK_RBRACKET
    b.eq 9f
    cmp w0, #TOK_PIPE
    b.eq 9f
    mov w1, w0
    bl .Lx_cur_tok
    ldr w9, [x0, #TOK_EXTRA_OFF]
    cbz x9, 2f
    cmp w1, #TOK_PLUS
    b.eq 2f
    cmp w1, #TOK_MINUS
    b.eq 2f
    cmp w1, #TOK_STAR
    b.eq 2f
    cmp w1, #TOK_SLASH
    b.eq 2f
    cmp w1, #TOK_PERCENT
    b.eq 2f
    cmp w1, #TOK_AND
    b.eq 2f
    cmp w1, #TOK_OR
    b.eq 2f
    cmp w1, #TOK_DOT
    b.ne 9f
2:
    bl .Lx_peek_kind
    cmp w0, #TOK_LPAREN
    b.eq 3f
    cmp w0, #TOK_LBRACKET
    b.eq 3f
    cmp w0, #TOK_LBRACE
    b.ne 4f
3:
    add w20, w20, #1
    b 5f
4:
    cmp w0, #TOK_RPAREN
    b.eq 41f
    cmp w0, #TOK_RBRACKET
    b.eq 41f
    cmp w0, #TOK_RBRACE
    b.ne 5f
41:
    sub w20, w20, #1
5:
    bl .Lx_adv
    b 1b
9:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Pop w0 arguments in reverse into %r9..%rdi
.Lx_pop_args:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov w20, w0
1:
    cbz w20, 9f
    sub w20, w20, #1
    cmp w20, #0
    b.ne 2f
    adrp x0, .Lx_pop0@PAGE
    add x0, x0, .Lx_pop0@PAGEOFF
    b 8f
2:
    cmp w20, #1
    b.ne 3f
    adrp x0, .Lx_pop1@PAGE
    add x0, x0, .Lx_pop1@PAGEOFF
    b 8f
3:
    cmp w20, #2
    b.ne 4f
    adrp x0, .Lx_pop2@PAGE
    add x0, x0, .Lx_pop2@PAGEOFF
    b 8f
4:
    cmp w20, #3
    b.ne 5f
    adrp x0, .Lx_pop3@PAGE
    add x0, x0, .Lx_pop3@PAGEOFF
    b 8f
5:
    cmp w20, #4
    b.ne 6f
    adrp x0, .Lx_pop4@PAGE
    add x0, x0, .Lx_pop4@PAGEOFF
    b 8f
6:
    adrp x0, .Lx_pop5@PAGE
    add x0, x0, .Lx_pop5@PAGEOFF
8:
    bl .Lx_puts
    b 1b
9:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Parse comma-separated call arguments up to ')', pushing each, then pop into %rdi..%r9.
// Input: w0 = initial argc (0 for normal call, 1 for pipe where arg0 is already pushed).
.Lx_parse_call_args:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    mov w20, w0
    mov w21, #0
    b .Lx_args_loop

// w0 = pipe mode, w1 = bit mask of parameters requiring float promotion.
.Lx_direct_args:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    mov w20, w0
    mov w21, w1
    cbz w20, .Lx_args_loop
    tbz w21, #0, .Lx_pipe_push
    bl .Lx_promote_result
.Lx_pipe_push:
    x64_text .Lx_push_rax
.Lx_args_loop:
    bl .Lx_peek_kind
    cmp w0, #TOK_RPAREN
    b.eq 2f
1:
    bl .Lx_expr
    lsr w9, w21, w20
    tbz w9, #0, .Lx_arg_push
    bl .Lx_promote_result
.Lx_arg_push:
    adrp x0, .Lx_push_rax@PAGE
    add x0, x0, .Lx_push_rax@PAGEOFF
    bl .Lx_puts
    add w20, w20, #1
    mov w0, #TOK_COMMA
    bl .Lx_match
    cbnz w0, 1b
2:
    mov w0, #TOK_RPAREN
    bl .Lx_expect
    mov w0, w20
    bl .Lx_pop_args
    mov w0, w20
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Parse '(' param_list ')' for fn or lambda, creating locals and storing %rdi..%r9.
.Lx_parse_fn_params:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    str x22, [sp, #32]
    str xzr, [x19, #XG_NLOCALS]
    str xzr, [x19, #XG_LOC_START]
    str xzr, [x19, #XG_INLINE_DEPTH]
    str xzr, [x19, #XG_LOOP_DEPTH]
    bl .Lx_flow_reset
    mov w0, #TOK_LPAREN
    bl .Lx_expect
    mov w20, #0                 // param_idx
1:
    bl .Lx_peek_kind
    cmp w0, #TOK_RPAREN
    b.eq 9f
    cbz w0, 9f                  // truncated list
    mov w0, #TOK_KW_MUT
    bl .Lx_match
    mov w21, w0                 // is_mut
    bl .Lx_cur_tok
    ldr x0, [x0, #TOK_VAL_OFF]
    mov w1, w21
    bl .Lx_add_local
    mov w21, w0                 // slot
    mov x22, x1                 // LocalEntry*
    bl .Lx_adv
    mov w0, #TOK_COLON
    bl .Lx_match
    cbz w0, 2f
    bl .Lx_skip_type
    cbz x22, 2f
    str x0, [x22, #XG_LOC_SID]
2:
    cmp w21, #5
    b.hs 30f
    // Register-backed param slot: movq %arg_reg, %slot_reg
    adrp x0, .Lx_mov_pre@PAGE
    add x0, x0, .Lx_mov_pre@PAGEOFF
    bl .Lx_puts
    mov w0, w20
    bl .Lx_arg_reg_name
    bl .Lx_puts
    adrp x0, .Lx_comma_sp@PAGE
    add x0, x0, .Lx_comma_sp@PAGEOFF
    bl .Lx_puts
    mov w0, w21
    bl .Lx_slot_reg_name
    bl .Lx_puts
    adrp x0, .Lx_nl@PAGE
    add x0, x0, .Lx_nl@PAGEOFF
    bl .Lx_puts
    b 39f
30:
    cmp w20, #0
    b.ne 31f
    adrp x0, .Lx_p0@PAGE
    add x0, x0, .Lx_p0@PAGEOFF
    b 38f
31:
    cmp w20, #1
    b.ne 32f
    adrp x0, .Lx_p1@PAGE
    add x0, x0, .Lx_p1@PAGEOFF
    b 38f
32:
    cmp w20, #2
    b.ne 33f
    adrp x0, .Lx_p2@PAGE
    add x0, x0, .Lx_p2@PAGEOFF
    b 38f
33:
    cmp w20, #3
    b.ne 34f
    adrp x0, .Lx_p3@PAGE
    add x0, x0, .Lx_p3@PAGEOFF
    b 38f
34:
    cmp w20, #4
    b.ne 35f
    adrp x0, .Lx_p4@PAGE
    add x0, x0, .Lx_p4@PAGEOFF
    b 38f
35:
    adrp x0, .Lx_p5@PAGE
    add x0, x0, .Lx_p5@PAGEOFF
38:
    bl .Lx_puts
    add w0, w21, #1
    lsl w0, w0, #3
    bl .Lx_puti
    adrp x0, .Lx_rbp_nl@PAGE
    add x0, x0, .Lx_rbp_nl@PAGEOFF
    bl .Lx_puts
39:
    add w20, w20, #1
    mov w0, #TOK_COMMA
    bl .Lx_match
    b 1b
9:
    mov w0, #TOK_RPAREN
    bl .Lx_expect
    ldr x22, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Return callee-saved register name for slot w0 (0..4), or 0 for stack slots.
.Lx_slot_reg_name:
    cmp w0, #0
    b.ne 1f
    adrp x0, .Lx_reg_rbx@PAGE
    add x0, x0, .Lx_reg_rbx@PAGEOFF
    ret
1:
    cmp w0, #1
    b.ne 2f
    adrp x0, .Lx_reg_r12@PAGE
    add x0, x0, .Lx_reg_r12@PAGEOFF
    ret
2:
    cmp w0, #2
    b.ne 3f
    adrp x0, .Lx_reg_r13@PAGE
    add x0, x0, .Lx_reg_r13@PAGEOFF
    ret
3:
    cmp w0, #3
    b.ne 4f
    adrp x0, .Lx_reg_r14@PAGE
    add x0, x0, .Lx_reg_r14@PAGEOFF
    ret
4:
    cmp w0, #4
    b.ne 5f
    adrp x0, .Lx_reg_r15@PAGE
    add x0, x0, .Lx_reg_r15@PAGEOFF
    ret
5:
    mov x0, #0
    ret

// Return SysV arg register name for param index w0 (0..5).
.Lx_arg_reg_name:
    cmp w0, #0
    b.ne 1f
    adrp x0, .Lx_arg_rdi@PAGE
    add x0, x0, .Lx_arg_rdi@PAGEOFF
    ret
1:
    cmp w0, #1
    b.ne 2f
    adrp x0, .Lx_arg_rsi@PAGE
    add x0, x0, .Lx_arg_rsi@PAGEOFF
    ret
2:
    cmp w0, #2
    b.ne 3f
    adrp x0, .Lx_arg_rdx@PAGE
    add x0, x0, .Lx_arg_rdx@PAGEOFF
    ret
3:
    cmp w0, #3
    b.ne 4f
    adrp x0, .Lx_arg_rcx@PAGE
    add x0, x0, .Lx_arg_rcx@PAGEOFF
    ret
4:
    cmp w0, #4
    b.ne 5f
    adrp x0, .Lx_arg_r8@PAGE
    add x0, x0, .Lx_arg_r8@PAGEOFF
    ret
5:
    adrp x0, .Lx_arg_r9@PAGE
    add x0, x0, .Lx_arg_r9@PAGEOFF
    ret

// Non-destructive check if current token is signed-32-bit TOK_INT without higher-prec trailing ops.
// Input: w0 = prec_level (0=mul, 1=add, 2=bitand, 3=cmp, 4=stmt_end)
// Output: w0 = 1 (x1 = imm) if safe, else w0 = 0.
.Lx_peek_imm32:
    ldr x2, [x19, #XG_POS]
    ldr x3, [x19, #XG_TOK_CNT]
    cmp x2, x3
    b.hs 9f
    ldr x4, [x19, #XG_TOKS]
    add x5, x4, x2, lsl #5
    ldr w6, [x5, #TOK_KIND_OFF]
    cmp w6, #TOK_INT
    b.ne 9f
    ldr x1, [x5, #TOK_VAL_OFF]
    sxtw x7, w1
    cmp x1, x7
    b.ne 9f
    add x2, x2, #1
.Lx_peek_prec_ok:
    cmp x2, x3
    b.hs 8f                     // EOF after operand -> always safe
    add x5, x4, x2, lsl #5
    ldr w6, [x5, #TOK_KIND_OFF]
    ldr w7, [x5, #TOK_EXTRA_OFF]
    cmp w0, #4
    b.ne 1f
    cbz w6, 8f
    cmp w6, #TOK_SEMI
    b.eq 8f
    cmp w6, #TOK_RBRACE
    b.eq 8f
    cbnz x7, 8f
    b 9f
1:
    cmp w0, #1
    b.lo 8f
    cmp w6, #TOK_STAR
    b.eq 9f
    cmp w6, #TOK_SLASH
    b.eq 9f
    cmp w6, #TOK_PERCENT
    b.eq 9f
    cmp w0, #2
    b.lo 8f
    cmp w6, #TOK_PLUS
    b.eq 9f
    cmp w6, #TOK_MINUS
    b.eq 9f
    cmp w6, #TOK_SHL
    b.eq 9f
    cmp w6, #TOK_SHR
    b.eq 9f
    cmp w0, #3
    b.lo 8f
    cmp w6, #TOK_AMP
    b.eq 9f
    cmp w6, #TOK_PIPE
    b.eq 9f
8:
    mov w0, #1
    ret
9:
    mov w0, #0
    ret

// Check if current token is a register-backed local safe at prec_level w0.
// Returns w0 = 1 and x1 = reg_name ptr, else w0 = 0.
.Lx_peek_reg_local:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    mov w20, w0
    ldr x2, [x19, #XG_POS]
    ldr x3, [x19, #XG_TOK_CNT]
    cmp x2, x3
    b.hs 9f
    ldr x4, [x19, #XG_TOKS]
    add x5, x4, x2, lsl #5
    ldr w6, [x5, #TOK_KIND_OFF]
    cmp w6, #TOK_IDENT
    b.ne 9f
    add x21, x2, #1
    cmp x21, x3
    b.hs 1f
    add x6, x4, x21, lsl #5
    ldr w7, [x6, #TOK_KIND_OFF]
    cmp w7, #TOK_DOT
    b.eq 9f
    cmp w7, #TOK_LPAREN
    b.eq 9f
    cmp w7, #TOK_LBRACKET
    b.eq 9f
    cmp w7, #TOK_QUESTION
    b.eq 9f
1:
    ldr x0, [x5, #TOK_VAL_OFF]
    bl .Lx_find_local
    cbz x0, 9f
    ldr x9, [x0, #XG_LOC_SID]
    cmp x9, #XG_F64
    b.eq 9f
    ldr w0, [x0, #XG_LOC_SLOT]
    bl .Lx_slot_reg_name
    cbz x0, 9f
    mov x1, x0
    mov w0, w20
    mov x2, x21
    ldr x3, [x19, #XG_TOK_CNT]
    ldr x4, [x19, #XG_TOKS]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    b .Lx_peek_prec_ok
9:
    mov w0, #0
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Emit condition for `if`/`while` jumping to target_lbl x0 when false.
// Uses XG_BRZ_LBL so trailing top-level comparisons fuse directly into j<inv_cond>.
.Lx_cond_jz:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov x20, x0
    add x1, x0, #1
    str x1, [x19, #XG_BRZ_LBL]
    bl .Lx_expr
    ldr x1, [x19, #XG_BRZ_LBL]
    str xzr, [x19, #XG_BRZ_LBL]
    cmp x1, #-1
    b.eq 1f
    adrp x0, .Lx_jz_pre@PAGE
    add x0, x0, .Lx_jz_pre@PAGEOFF
    bl .Lx_puts
    mov x0, x20
    bl .Lx_puti
    adrp x0, .Lx_nl@PAGE
    add x0, x0, .Lx_nl@PAGEOFF
    bl .Lx_puts
1:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.Lx_emit_store:
    // w0 = slot
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov w20, w0
    bl .Lx_slot_reg_name
    cbz x0, 1f
    mov x20, x0
    adrp x0, .Lx_rax_comma@PAGE
    add x0, x0, .Lx_rax_comma@PAGEOFF
    bl .Lx_puts
    mov x0, x20
    bl .Lx_puts
    adrp x0, .Lx_nl@PAGE
    add x0, x0, .Lx_nl@PAGEOFF
    bl .Lx_puts
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
1:
    add w20, w20, #1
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
    // w0 = slot -> %rax
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov w20, w0
    bl .Lx_slot_reg_name
    cbz x0, 1f
    mov x20, x0
    adrp x0, .Lx_mov_pre@PAGE
    add x0, x0, .Lx_mov_pre@PAGEOFF
    bl .Lx_puts
    mov x0, x20
    bl .Lx_puts
    adrp x0, .Lx_comma_rax@PAGE
    add x0, x0, .Lx_comma_rax@PAGEOFF
    bl .Lx_puts
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
1:
    add w20, w20, #1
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

.Lx_emit_load_rcx:
    // w0 = slot -> %rcx
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov w20, w0
    bl .Lx_slot_reg_name
    cbz x0, 1f
    mov x20, x0
    adrp x0, .Lx_mov_pre@PAGE
    add x0, x0, .Lx_mov_pre@PAGEOFF
    bl .Lx_puts
    mov x0, x20
    bl .Lx_puts
    adrp x0, .Lx_comma_rcx@PAGE
    add x0, x0, .Lx_comma_rcx@PAGEOFF
    bl .Lx_puts
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
1:
    add w20, w20, #1
    lsl w20, w20, #3
    adrp x0, .Lx_ld_pre@PAGE
    add x0, x0, .Lx_ld_pre@PAGEOFF
    bl .Lx_puts
    mov w0, w20
    bl .Lx_puti
    adrp x0, .Lx_rbp_rcx@PAGE
    add x0, x0, .Lx_rbp_rcx@PAGEOFF
    bl .Lx_puts
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.Lx_emit_load_r11:
    // w0 = slot -> %r11
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov w20, w0
    bl .Lx_slot_reg_name
    cbz x0, 1f
    mov x20, x0
    adrp x0, .Lx_mov_pre@PAGE
    add x0, x0, .Lx_mov_pre@PAGEOFF
    bl .Lx_puts
    mov x0, x20
    bl .Lx_puts
    adrp x0, .Lx_comma_r11@PAGE
    add x0, x0, .Lx_comma_r11@PAGEOFF
    bl .Lx_puts
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
1:
    add w20, w20, #1
    lsl w20, w20, #3
    adrp x0, .Lx_ld_r11_pre@PAGE
    add x0, x0, .Lx_ld_r11_pre@PAGEOFF
    bl .Lx_puts
    mov w0, w20
    bl .Lx_puti
    adrp x0, .Lx_rbp_r11@PAGE
    add x0, x0, .Lx_rbp_r11@PAGEOFF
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

    mov x9, #-1
    str x9, [x19, #XG_LAST_SID]

    bl .Lx_peek_kind
    cmp w0, #TOK_FLOAT
    b.ne .Lx_check_int
    mov x9, #XG_F64
    str x9, [x19, #XG_LAST_SID]
    b .Lx_literal_bits
.Lx_check_int:
    cmp w0, #TOK_INT
    b.ne 1f
.Lx_literal_bits:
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
    bl .Lx_is_lambda
    cbz w0, 31f
    ldr x20, [x19, #XG_NLAMBDAS]
    cmp x20, #XG_MAX_LAMBDAS
    b.hs .Lx_prim_err
    ldr x21, [x19, #XG_POS]         // start_pos at '('
    mov x2, #XG_LAMBDAS_OFF
    add x2, x19, x2
    mov x3, #XG_LAM_SIZE
    mul x3, x20, x3
    add x2, x2, x3
    str x20, [x2, #XG_LAM_ID]
    str x21, [x2, #XG_LAM_POS]
    add x3, x20, #1
    str x3, [x19, #XG_NLAMBDAS]
    bl .Lx_skip_paren
    mov w0, #TOK_FAT_ARROW
    bl .Lx_expect
    bl .Lx_peek_kind
    cmp w0, #TOK_LBRACE
    b.ne 30f
    bl .Lx_skip_brace
    b 301f
30:
    bl .Lx_skip_lambda_expr
301:
    adrp x0, .Lx_leaq_lam@PAGE
    add x0, x0, .Lx_leaq_lam@PAGEOFF
    bl .Lx_puts
    mov x0, x20
    bl .Lx_puti
    adrp x0, .Lx_rip_add1@PAGE
    add x0, x0, .Lx_rip_add1@PAGEOFF
    bl .Lx_puts
    mov x9, #-1
    str x9, [x19, #XG_LAST_SID]
    b .Lx_prim_done
31:
    bl .Lx_adv
    bl .Lx_expr
    mov w0, #TOK_RPAREN
    bl .Lx_expect
    b .Lx_prim_done
4:
    cmp w0, #TOK_IDENT
    b.ne .Lx_prim_err
    bl .Lx_cur_tok
    mov x20, x0                 // ident tok
    bl .Lx_adv
    bl .Lx_peek_kind
    cmp w0, #TOK_LBRACE
    b.ne 40f
    ldr x0, [x20, #TOK_VAL_OFF]
    bl .Lx_find_struct
    cmp x0, #0
    b.lt 40f
    // Struct literal: StructName { field: expr, ... }
    mov x21, x0                 // sid
    bl .Lx_adv                      // consume '{'
    add x2, x19, #XG_STRUCTS_OFF
    mov x3, #XG_ST_SIZE
    mul x3, x21, x3
    add x2, x2, x3
    ldr x22, [x2, #XG_ST_NFIELDS]
    cmp x22, #1
    b.hs 401f
    mov x22, #1
401:
    adrp x0, .Lx_calloc_pre@PAGE
    add x0, x0, .Lx_calloc_pre@PAGEOFF
    bl .Lx_puts
    mov x0, x22
    bl .Lx_puti
    adrp x0, .Lx_calloc_post@PAGE
    add x0, x0, .Lx_calloc_post@PAGEOFF
    bl .Lx_puts
402:
    bl .Lx_peek_kind
    cmp w0, #TOK_RBRACE
    b.eq 404f
    cbz w0, .Lx_prim_err
    bl .Lx_cur_tok
    mov x22, x0                 // field tok
    mov w0, #TOK_IDENT
    bl .Lx_expect
    mov w0, #TOK_COLON
    bl .Lx_expect
    mov x0, x21
    ldr x1, [x22, #TOK_VAL_OFF]
    bl .Lx_find_struct_field
    cmp x0, #0
    b.lt .Lx_prim_err
    lsl x22, x0, #3             // field byte offset
    bl .Lx_expr
    adrp x0, .Lx_st_fld0@PAGE
    add x0, x0, .Lx_st_fld0@PAGEOFF
    bl .Lx_puts
    mov x0, x22
    bl .Lx_puti
    adrp x0, .Lx_rcx_nl@PAGE
    add x0, x0, .Lx_rcx_nl@PAGEOFF
    bl .Lx_puts
    mov w0, #TOK_COMMA
    bl .Lx_match
    b 402b
404:
    mov w0, #TOK_RBRACE
    bl .Lx_expect
    adrp x0, .Lx_pop_rax@PAGE
    add x0, x0, .Lx_pop_rax@PAGEOFF
    bl .Lx_puts
    str x21, [x19, #XG_LAST_SID]
    b .Lx_prim_done
40:
    mov w0, #TOK_LPAREN
    bl .Lx_match
    cbnz w0, .Lx_call

    // Local read
    ldr x0, [x20, #TOK_VAL_OFF]
    bl .Lx_find_local
    cbz x0, .Lx_prim_err
    ldr x9, [x0, #XG_LOC_SID]
    str x9, [x19, #XG_LAST_SID]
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
    mov x21, x0                 // str tok
    mov w0, #TOK_STRING
    bl .Lx_expect
    mov w0, #TOK_COMMA
    bl .Lx_match
    cbz w0, 41f
    bl .Lx_expr                 // in0 -> %rax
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
    mov x9, #-1
    str x9, [x19, #XG_LAST_SID]
    b .Lx_prim_done

.Lx_user_call:
    ldr x0, [x20, #TOK_VAL_OFF]
    bl .Lx_find_local
    cbz x0, 50f
    // Indirect call to local delegate variable: cb(args...)
    ldr w0, [x0, #XG_LOC_SLOT]
    bl .Lx_emit_load
    adrp x0, .Lx_push_rax@PAGE
    add x0, x0, .Lx_push_rax@PAGEOFF
    bl .Lx_puts
    mov w0, #0
    bl .Lx_parse_call_args
    adrp x0, .Lx_call_del@PAGE
    add x0, x0, .Lx_call_del@PAGEOFF
    bl .Lx_puts
    mov x9, #-1
    str x9, [x19, #XG_LAST_SID]
    b .Lx_prim_done
50:
    mov w0, #0
    bl .Lx_named_call
    b .Lx_prim_done

.Lx_prim_err:
    mov x0, #1
    str x0, [x19, #XG_ERR]
    b .Lx_prim_ret

.Lx_prim_done:
    // Postfix loop: .field, .field(args...), (args...)
.Lx_post_loop:
    bl .Lx_peek_kind
    cmp w0, #TOK_DOT
    b.ne 7f
    bl .Lx_adv
    bl .Lx_cur_tok
    mov x20, x0                 // field tok
    mov w0, #TOK_IDENT
    bl .Lx_expect
    ldr x0, [x19, #XG_LAST_SID]
    ldr x1, [x20, #TOK_VAL_OFF]
    bl .Lx_resolve_field_offset
    cmp x0, #0
    b.lt .Lx_prim_err
    mov x21, x0
    adrp x0, .Lx_ld_fld0@PAGE
    add x0, x0, .Lx_ld_fld0@PAGEOFF
    bl .Lx_puts
    mov x0, x21
    bl .Lx_puti
    adrp x0, .Lx_rax_rax@PAGE
    add x0, x0, .Lx_rax_rax@PAGEOFF
    bl .Lx_puts
    mov x9, #-1
    str x9, [x19, #XG_LAST_SID]
    mov w0, #TOK_LPAREN
    bl .Lx_match
    cbz w0, .Lx_post_loop
    adrp x0, .Lx_push_rax@PAGE
    add x0, x0, .Lx_push_rax@PAGEOFF
    bl .Lx_puts
    mov w0, #0
    bl .Lx_parse_call_args
    adrp x0, .Lx_call_del@PAGE
    add x0, x0, .Lx_call_del@PAGEOFF
    bl .Lx_puts
    mov x9, #-1
    str x9, [x19, #XG_LAST_SID]
    b .Lx_post_loop
7:
    cmp w0, #TOK_LPAREN
    b.ne .Lx_prim_ret
    bl .Lx_adv
    adrp x0, .Lx_push_rax@PAGE
    add x0, x0, .Lx_push_rax@PAGEOFF
    bl .Lx_puts
    mov w0, #0
    bl .Lx_parse_call_args
    adrp x0, .Lx_call_del@PAGE
    add x0, x0, .Lx_call_del@PAGEOFF
    bl .Lx_puts
    mov x9, #-1
    str x9, [x19, #XG_LAST_SID]
    b .Lx_post_loop

.Lx_prim_ret:
    ldr x22, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

.Lx_unary:
    XG_STACK_GUARD
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov w0, #TOK_MINUS
    bl .Lx_match
    cbz w0, 1f
    bl .Lx_unary
    ldr x9, [x19, #XG_LAST_SID]
    cmp x9, #XG_F64
    b.ne .Lx_int_neg
    x64_text .Lxf_neg
    ldp x29, x30, [sp], #16
    ret
.Lx_int_neg:
    adrp x0, .Lx_neg@PAGE
    add x0, x0, .Lx_neg@PAGEOFF
    bl .Lx_puts
    mov x9, #-1
    str x9, [x19, #XG_LAST_SID]
    ldp x29, x30, [sp], #16
    ret
1:
    mov w0, #TOK_BANG
    bl .Lx_match
    cbz w0, 15f
    bl .Lx_unary
    adrp x0, .Lx_not@PAGE
    add x0, x0, .Lx_not@PAGEOFF
    bl .Lx_puts
    mov x9, #-1
    str x9, [x19, #XG_LAST_SID]
    ldp x29, x30, [sp], #16
    ret
15:
    mov w0, #TOK_TILDE
    bl .Lx_match
    cbz w0, 2f
    bl .Lx_unary
    adrp x0, .Lx_bnot@PAGE
    add x0, x0, .Lx_bnot@PAGEOFF
    bl .Lx_puts
    mov x9, #-1
    str x9, [x19, #XG_LAST_SID]
    ldp x29, x30, [sp], #16
    ret
2:
    ldp x29, x30, [sp], #16
    b .Lx_primary

.Lx_parse_mul:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    bl .Lx_unary
1:
    bl .Lx_peek_kind
    cmp w0, #TOK_STAR
    b.eq 2f
    cmp w0, #TOK_SLASH
    b.eq 2f
    cmp w0, #TOK_PERCENT
    b.eq 2f
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
2:
    mov w20, w0
    bl .Lx_adv
    ldr x9, [x19, #XG_LAST_SID]
    cmp x9, #XG_F64
    b.eq 25f
    cmp w20, #TOK_STAR
    b.ne 25f
    mov w0, #0
    bl .Lx_peek_imm32
    cbz w0, 21f
    mov x21, x1
    bl .Lx_adv
    cbnz x21, 201f
    adrp x0, .Lx_mov0_rax@PAGE
    add x0, x0, .Lx_mov0_rax@PAGEOFF
    bl .Lx_puts
    b 209f
201:
    cmp x21, #1
    b.eq 209f
    cmp x21, #2
    b.ne 202f
    adrp x0, .Lx_add_rax_rax@PAGE
    add x0, x0, .Lx_add_rax_rax@PAGEOFF
    bl .Lx_puts
    b 209f
202:
    cmp x21, #3
    b.ne 203f
    adrp x0, .Lx_lea_mul3@PAGE
    add x0, x0, .Lx_lea_mul3@PAGEOFF
    bl .Lx_puts
    b 209f
203:
    cmp x21, #5
    b.ne 204f
    adrp x0, .Lx_lea_mul5@PAGE
    add x0, x0, .Lx_lea_mul5@PAGEOFF
    bl .Lx_puts
    b 209f
204:
    cmp x21, #9
    b.ne 205f
    adrp x0, .Lx_lea_mul9@PAGE
    add x0, x0, .Lx_lea_mul9@PAGEOFF
    bl .Lx_puts
    b 209f
205:
    cmp x21, #0
    b.le 208f
    sub x5, x21, #1
    tst x21, x5
    b.ne 208f
    rbit x5, x21
    clz x21, x5
    adrp x0, .Lx_shlq_imm@PAGE
    add x0, x0, .Lx_shlq_imm@PAGEOFF
    bl .Lx_puts
    mov x0, x21
    bl .Lx_puti
    adrp x0, .Lx_comma_rax@PAGE
    add x0, x0, .Lx_comma_rax@PAGEOFF
    bl .Lx_puts
    b 209f
208:
    adrp x0, .Lx_imul_imm@PAGE
    add x0, x0, .Lx_imul_imm@PAGEOFF
    bl .Lx_puts
    mov x0, x21
    bl .Lx_puti
    adrp x0, .Lx_imul_tail@PAGE
    add x0, x0, .Lx_imul_tail@PAGEOFF
    bl .Lx_puts
209:
    mov x9, #-1
    str x9, [x19, #XG_LAST_SID]
    b 1b
21:
    mov w0, #0
    bl .Lx_peek_reg_local
    cbz w0, 25f
    mov x21, x1
    bl .Lx_adv
    adrp x0, .Lx_imulq_pre@PAGE
    add x0, x0, .Lx_imulq_pre@PAGEOFF
    bl .Lx_puts
    mov x0, x21
    bl .Lx_puts
    adrp x0, .Lx_comma_rax@PAGE
    add x0, x0, .Lx_comma_rax@PAGEOFF
    bl .Lx_puts
    mov x9, #-1
    str x9, [x19, #XG_LAST_SID]
    b 1b
25:
    ldr x21, [x19, #XG_LAST_SID]
    adrp x0, .Lx_push_rax@PAGE
    add x0, x0, .Lx_push_rax@PAGEOFF
    bl .Lx_puts
    bl .Lx_unary
    adrp x0, .Lx_pop_rcx@PAGE
    add x0, x0, .Lx_pop_rcx@PAGEOFF
    bl .Lx_puts
    bl .Lx_scalar_pair
    cbnz w0, 1b
    mov x9, #-1
    str x9, [x19, #XG_LAST_SID]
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
    stp x20, x21, [sp, #16]
    bl .Lx_parse_mul
1:
    bl .Lx_peek_kind
    cmp w0, #TOK_PLUS
    b.eq 2f
    cmp w0, #TOK_MINUS
    b.eq 2f
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
2:
    mov w20, w0
    bl .Lx_adv
    ldr x9, [x19, #XG_LAST_SID]
    cmp x9, #XG_F64
    b.eq 25f
    mov w0, #1
    bl .Lx_peek_imm32
    cbz w0, 23f
    mov x21, x1
    bl .Lx_adv
    cmp w20, #TOK_PLUS
    b.ne 21f
    adrp x0, .Lx_addq_imm@PAGE
    add x0, x0, .Lx_addq_imm@PAGEOFF
    b 22f
21:
    adrp x0, .Lx_subq_imm@PAGE
    add x0, x0, .Lx_subq_imm@PAGEOFF
22:
    bl .Lx_puts
    mov x0, x21
    bl .Lx_puti
    adrp x0, .Lx_to_rax@PAGE
    add x0, x0, .Lx_to_rax@PAGEOFF
    bl .Lx_puts
    mov x9, #-1
    str x9, [x19, #XG_LAST_SID]
    b 1b
23:
    mov w0, #1
    bl .Lx_peek_reg_local
    cbz w0, 25f
    mov x21, x1
    bl .Lx_adv
    cmp w20, #TOK_PLUS
    b.ne 24f
    adrp x0, .Lx_addq_pre@PAGE
    add x0, x0, .Lx_addq_pre@PAGEOFF
    b 245f
24:
    adrp x0, .Lx_subq_pre@PAGE
    add x0, x0, .Lx_subq_pre@PAGEOFF
245:
    bl .Lx_puts
    mov x0, x21
    bl .Lx_puts
    adrp x0, .Lx_comma_rax@PAGE
    add x0, x0, .Lx_comma_rax@PAGEOFF
    bl .Lx_puts
    mov x9, #-1
    str x9, [x19, #XG_LAST_SID]
    b 1b
25:
    ldr x21, [x19, #XG_LAST_SID]
    adrp x0, .Lx_push_rax@PAGE
    add x0, x0, .Lx_push_rax@PAGEOFF
    bl .Lx_puts
    bl .Lx_parse_mul
    adrp x0, .Lx_pop_rcx@PAGE
    add x0, x0, .Lx_pop_rcx@PAGEOFF
    bl .Lx_puts
    bl .Lx_scalar_pair
    cbnz w0, 1b
    mov x9, #-1
    str x9, [x19, #XG_LAST_SID]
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

// Shifts and '&' take integers: a float here is an error, not its bits
.Lx_int_only:
    ldr x9, [x19, #XG_LAST_SID]
    cmp x9, #XG_F64
    b.ne 1f
    mov x9, #1
    str x9, [x19, #XG_ERR]
1:
    ret

.Lx_parse_shift:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    bl .Lx_parse_add
1:
    bl .Lx_peek_kind
    cmp w0, #TOK_SHL
    b.eq 2f
    cmp w0, #TOK_SHR
    b.eq 2f
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
2:
    mov w20, w0
    bl .Lx_int_only
    bl .Lx_adv
    mov w0, #2
    bl .Lx_peek_imm32
    cbz w0, 25f
    cmp x1, #63
    b.hi 25f
    mov x21, x1
    bl .Lx_adv
    cbz x21, 24f
    cmp w20, #TOK_SHL
    b.ne 21f
    adrp x0, .Lx_shlq_imm@PAGE
    add x0, x0, .Lx_shlq_imm@PAGEOFF
    b 22f
21:
    adrp x0, .Lx_sarq_imm@PAGE
    add x0, x0, .Lx_sarq_imm@PAGEOFF
22:
    bl .Lx_puts
    mov x0, x21
    bl .Lx_puti
    adrp x0, .Lx_comma_rax@PAGE
    add x0, x0, .Lx_comma_rax@PAGEOFF
    bl .Lx_puts
24:
    mov x9, #-1
    str x9, [x19, #XG_LAST_SID]
    b 1b
25:
    adrp x0, .Lx_push_rax@PAGE
    add x0, x0, .Lx_push_rax@PAGEOFF
    bl .Lx_puts
    bl .Lx_parse_add
    bl .Lx_int_only
    mov x9, #-1
    str x9, [x19, #XG_LAST_SID]
    cmp w20, #TOK_SHL
    b.ne 3f
    adrp x0, .Lx_shl@PAGE
    add x0, x0, .Lx_shl@PAGEOFF
    bl .Lx_puts
    b 1b
3:
    adrp x0, .Lx_shr@PAGE
    add x0, x0, .Lx_shr@PAGEOFF
    bl .Lx_puts
    b 1b

.Lx_parse_bitand:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    bl .Lx_parse_shift
1:
    mov w0, #TOK_AMP
    bl .Lx_match
    cbz w0, 9f
    bl .Lx_int_only
    mov w0, #2
    bl .Lx_peek_imm32
    cbz w0, 15f
    mov x20, x1
    bl .Lx_adv
    adrp x0, .Lx_andq_imm@PAGE
    add x0, x0, .Lx_andq_imm@PAGEOFF
    bl .Lx_puts
    mov x0, x20
    bl .Lx_puti
    adrp x0, .Lx_to_rax@PAGE
    add x0, x0, .Lx_to_rax@PAGEOFF
    bl .Lx_puts
    mov x9, #-1
    str x9, [x19, #XG_LAST_SID]
    b 1b
15:
    mov w0, #2
    bl .Lx_peek_reg_local
    cbz w0, 2f
    mov x20, x1
    bl .Lx_adv
    adrp x0, .Lx_andq_pre@PAGE
    add x0, x0, .Lx_andq_pre@PAGEOFF
    bl .Lx_puts
    mov x0, x20
    bl .Lx_puts
    adrp x0, .Lx_comma_rax@PAGE
    add x0, x0, .Lx_comma_rax@PAGEOFF
    bl .Lx_puts
    mov x9, #-1
    str x9, [x19, #XG_LAST_SID]
    b 1b
2:
    adrp x0, .Lx_push_rax@PAGE
    add x0, x0, .Lx_push_rax@PAGEOFF
    bl .Lx_puts
    bl .Lx_parse_shift
    bl .Lx_int_only
    adrp x0, .Lx_pop_rcx@PAGE
    add x0, x0, .Lx_pop_rcx@PAGEOFF
    bl .Lx_puts
    adrp x0, .Lx_and@PAGE
    add x0, x0, .Lx_and@PAGEOFF
    bl .Lx_puts
    mov x9, #-1
    str x9, [x19, #XG_LAST_SID]
    b 1b
9:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.Lx_parse_pipe:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    bl .Lx_parse_bitand
1:
    mov w0, #TOK_PIPE
    bl .Lx_match
    cbz w0, 9f
    bl .Lx_cur_tok
    mov x20, x0                 // pipe target ident
    mov w0, #TOK_IDENT
    bl .Lx_expect
    mov w0, #TOK_LPAREN
    bl .Lx_match
    cbnz w0, .Lx_pipe_args
    mov w0, #2                  // bare scalar conversion
    bl .Lx_named_call
    b 1b
.Lx_pipe_args:
    ldr x0, [x20, #TOK_VAL_OFF]
    bl .Lx_find_local
    cbz x0, 2f
    adrp x0, .Lx_push_rax@PAGE
    add x0, x0, .Lx_push_rax@PAGEOFF
    bl .Lx_puts
    mov w0, #1
    bl .Lx_parse_call_args
    ldr x0, [x20, #TOK_VAL_OFF]
    bl .Lx_find_local
    ldr w0, [x0, #XG_LOC_SLOT]
    bl .Lx_emit_load_r11
    adrp x0, .Lx_call_and2@PAGE
    add x0, x0, .Lx_call_and2@PAGEOFF
    bl .Lx_puts
    mov x9, #-1
    str x9, [x19, #XG_LAST_SID]
    b 1b
2:
    mov w0, #1
    bl .Lx_named_call
    b 1b
9:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.Lx_cmp:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    bl .Lx_parse_pipe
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
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
2:
    mov w20, w0
    bl .Lx_adv
    ldr x9, [x19, #XG_LAST_SID]
    cmp x9, #XG_F64
    b.eq 25f
    mov w0, #3
    bl .Lx_peek_imm32
    cbz w0, 24f
    mov x21, x1
    bl .Lx_adv
    adrp x0, .Lx_cmpq_imm@PAGE
    add x0, x0, .Lx_cmpq_imm@PAGEOFF
    bl .Lx_puts
    mov x0, x21
    bl .Lx_puti
    adrp x0, .Lx_cmp_tail@PAGE
    add x0, x0, .Lx_cmp_tail@PAGEOFF
    bl .Lx_puts
    b 26f
24:
    mov w0, #3
    bl .Lx_peek_reg_local
    cbz w0, 25f
    mov x21, x1
    bl .Lx_adv
    adrp x0, .Lx_cmpq_pre@PAGE
    add x0, x0, .Lx_cmpq_pre@PAGEOFF
    bl .Lx_puts
    mov x0, x21
    bl .Lx_puts
    adrp x0, .Lx_comma_rax@PAGE
    add x0, x0, .Lx_comma_rax@PAGEOFF
    bl .Lx_puts
    b 26f
25:
    ldr x21, [x19, #XG_LAST_SID]
    adrp x0, .Lx_push_rax@PAGE
    add x0, x0, .Lx_push_rax@PAGEOFF
    bl .Lx_puts
    bl .Lx_parse_pipe
    adrp x0, .Lx_pop_rcx@PAGE
    add x0, x0, .Lx_pop_rcx@PAGEOFF
    bl .Lx_puts
    bl .Lx_scalar_pair
    cbnz w0, 1b
    adrp x0, .Lx_cmp_pre@PAGE
    add x0, x0, .Lx_cmp_pre@PAGEOFF
    bl .Lx_puts
26:
    mov x9, #-1
    str x9, [x19, #XG_LAST_SID]
    ldr x21, [x19, #XG_BRZ_LBL]
    cmp x21, #0
    b.le 29f
    bl .Lx_peek_kind
    cmp w0, #TOK_LBRACE
    b.ne 29f
    mov x9, #-1
    str x9, [x19, #XG_BRZ_LBL]
    sub x21, x21, #1
    cmp w20, #TOK_EQEQ
    b.ne 261f
    adrp x0, .Lx_jne_pre@PAGE
    add x0, x0, .Lx_jne_pre@PAGEOFF
    b 28f
261:
    cmp w20, #TOK_NEQ
    b.ne 262f
    adrp x0, .Lx_je_pre@PAGE
    add x0, x0, .Lx_je_pre@PAGEOFF
    b 28f
262:
    cmp w20, #TOK_LT
    b.ne 263f
    adrp x0, .Lx_jge_pre@PAGE
    add x0, x0, .Lx_jge_pre@PAGEOFF
    b 28f
263:
    cmp w20, #TOK_LE
    b.ne 264f
    adrp x0, .Lx_jg_pre@PAGE
    add x0, x0, .Lx_jg_pre@PAGEOFF
    b 28f
264:
    cmp w20, #TOK_GT
    b.ne 265f
    adrp x0, .Lx_jle_pre@PAGE
    add x0, x0, .Lx_jle_pre@PAGEOFF
    b 28f
265:
    adrp x0, .Lx_jl_pre@PAGE
    add x0, x0, .Lx_jl_pre@PAGEOFF
28:
    bl .Lx_puts
    mov x0, x21
    bl .Lx_puti
    adrp x0, .Lx_nl@PAGE
    add x0, x0, .Lx_nl@PAGEOFF
    bl .Lx_puts
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
29:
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

.Lx_logic_and:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    bl .Lx_cmp
1:
    mov w0, #TOK_AND
    bl .Lx_match
    cbz w0, 9f
    str xzr, [x19, #XG_BRZ_LBL]
    bl .Lx_next_lbl
    mov x20, x0                 // false_lbl
    bl .Lx_next_lbl
    mov x21, x0                 // end_lbl
    adrp x0, .Lx_jz_pre@PAGE
    add x0, x0, .Lx_jz_pre@PAGEOFF
    bl .Lx_puts
    mov x0, x20
    bl .Lx_puti
    adrp x0, .Lx_nl@PAGE
    add x0, x0, .Lx_nl@PAGEOFF
    bl .Lx_puts
    bl .Lx_cmp
    adrp x0, .Lx_setne_rax@PAGE
    add x0, x0, .Lx_setne_rax@PAGEOFF
    bl .Lx_puts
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
    adrp x0, .Lx_mov0_rax@PAGE
    add x0, x0, .Lx_mov0_rax@PAGEOFF
    bl .Lx_puts
    mov x0, x21
    bl .Lx_emit_lbl
    mov x9, #-1
    str x9, [x19, #XG_LAST_SID]
    b 1b
9:
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.Lx_logic_or:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    bl .Lx_logic_and
1:
    mov w0, #TOK_OR
    bl .Lx_match
    cbz w0, 9f
    str xzr, [x19, #XG_BRZ_LBL]
    bl .Lx_next_lbl
    mov x20, x0                 // true_lbl
    bl .Lx_next_lbl
    mov x21, x0                 // end_lbl
    adrp x0, .Lx_jnz_pre@PAGE
    add x0, x0, .Lx_jnz_pre@PAGEOFF
    bl .Lx_puts
    mov x0, x20
    bl .Lx_puti
    adrp x0, .Lx_nl@PAGE
    add x0, x0, .Lx_nl@PAGEOFF
    bl .Lx_puts
    bl .Lx_logic_and
    adrp x0, .Lx_setne_rax@PAGE
    add x0, x0, .Lx_setne_rax@PAGEOFF
    bl .Lx_puts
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
    adrp x0, .Lx_mov1_rax@PAGE
    add x0, x0, .Lx_mov1_rax@PAGEOFF
    bl .Lx_puts
    mov x0, x21
    bl .Lx_emit_lbl
    mov x9, #-1
    str x9, [x19, #XG_LAST_SID]
    b 1b
9:
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.Lx_expr:
    XG_STACK_GUARD
    b .Lx_logic_or

// x0 = label_tok or 0, w1 = 0 (while) or 1 (loop)
.Lx_parse_while:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    str x24, [sp, #48]
    mov x22, x0                 // label_tok
    mov w24, w1                 // is_loop
    ldr x23, [x19, #XG_LOOP_DEPTH]
    cmp x23, #XG_MAX_LOOPS
    b.hs 9f
    bl .Lx_next_lbl
    mov x20, x0                 // head_lbl
    bl .Lx_next_lbl
    mov x21, x0                 // end_lbl
    add x9, x19, #XG_LOOPS_OFF
    add x9, x9, x23, lsl #5
    str x22, [x9, #XG_LP_TOK]
    str x20, [x9, #XG_LP_HEAD]
    str x21, [x9, #XG_LP_END]
    add x23, x23, #1
    str x23, [x19, #XG_LOOP_DEPTH]
    bl .Lx_adv                      // consume 'while' or 'loop'
    mov x0, x20
    bl .Lx_emit_lbl
    cbnz w24, 1f
    mov x0, x21
    bl .Lx_cond_jz
1:
    bl .Lx_block                // a zero-trip loop skips it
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
    ldr x23, [x19, #XG_LOOP_DEPTH]
    sub x23, x23, #1
    str x23, [x19, #XG_LOOP_DEPTH]
    b 0f
9:
    mov x0, #1
    str x0, [x19, #XG_ERR]
0:
    ldr x24, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// w0 = 0 (break) or 1 (continue)
.Lx_loop_jump:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    mov w20, w0                 // is_continue
    bl .Lx_adv                      // consume 'break' or 'continue'
    mov x21, #0                 // label_tok
    bl .Lx_peek_kind
    cmp w0, #TOK_IDENT
    b.ne 1f
    bl .Lx_cur_tok
    ldr w9, [x0, #TOK_EXTRA_OFF]
    cbnz x9, 1f
    mov x21, x0
    bl .Lx_adv
1:
    ldr x22, [x19, #XG_LOOP_DEPTH]
    cbz x22, 8f
    sub x22, x22, #1
    cbz x21, 5f
    ldr w23, [x21, #TOK_LEN_OFF]
    ldr x12, [x21, #TOK_VAL_OFF]
2:
    add x9, x19, #XG_LOOPS_OFF
    add x9, x9, x22, lsl #5
    ldr x10, [x9, #XG_LP_TOK]
    cbz x10, 3f
    ldr w11, [x10, #TOK_LEN_OFF]
    cmp w11, w23
    b.ne 3f
    ldr x11, [x10, #TOK_VAL_OFF]
    cmp x11, x12
    b.ne 3f
    stp x12, x9, [sp, #-16]!
    ldr x0, [x10, #TOK_PTR_OFF]
    ldr x1, [x21, #TOK_PTR_OFF]
    uxtw x2, w23
    bl _memcmp
    ldp x12, x9, [sp], #16
    cbz w0, 6f
3:
    cbz x22, 8f
    sub x22, x22, #1
    b 2b
5:
    add x9, x19, #XG_LOOPS_OFF
    add x9, x9, x22, lsl #5
6:
    cbnz w20, 7f
    ldr x22, [x9, #XG_LP_END]
    b 4f
7:
    ldr x22, [x9, #XG_LP_HEAD]
4:
    adrp x0, .Lx_jmp_pre@PAGE
    add x0, x0, .Lx_jmp_pre@PAGEOFF
    bl .Lx_puts
    mov x0, x22
    bl .Lx_puti
    adrp x0, .Lx_nl@PAGE
    add x0, x0, .Lx_nl@PAGEOFF
    bl .Lx_puts
    b 9f
8:
    mov x0, #1
    str x0, [x19, #XG_ERR]
9:
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Return w0 = 1 if w0 is an assignment/compound-assignment token, else 0.
.Lx_is_assign_op:
    cmp w0, #TOK_EQ
    b.eq 1f
    cmp w0, #TOK_PLUS_EQ
    b.eq 1f
    cmp w0, #TOK_MINUS_EQ
    b.eq 1f
    cmp w0, #TOK_STAR_EQ
    b.eq 1f
    cmp w0, #TOK_SLASH_EQ
    b.eq 1f
    cmp w0, #TOK_PERCENT_EQ
    b.eq 1f
    cmp w0, #TOK_AMP_EQ
    b.eq 1f
    cmp w0, #TOK_PIPE_EQ
    b.eq 1f
    cmp w0, #TOK_CARET_EQ
    b.eq 1f
    cmp w0, #TOK_SHL_EQ
    b.eq 1f
    cmp w0, #TOK_SHR_EQ
    b.eq 1f
    mov w0, #0
    ret
1:
    mov w0, #1
    ret

// Emit compound-assignment ALU op after lhs has been pushed and rhs is in %rax.
// Input: w0 = compound assignment token
.Lx_emit_compound_op:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    cmp w0, #TOK_SHL_EQ
    b.ne 1f
    adrp x0, .Lx_shl@PAGE
    add x0, x0, .Lx_shl@PAGEOFF
    b 9f
1:
    cmp w0, #TOK_SHR_EQ
    b.ne 2f
    adrp x0, .Lx_shr@PAGE
    add x0, x0, .Lx_shr@PAGEOFF
    b 9f
2:
    stp x0, xzr, [sp, #-16]!
    adrp x0, .Lx_pop_rcx@PAGE
    add x0, x0, .Lx_pop_rcx@PAGEOFF
    bl .Lx_puts
    ldp x0, xzr, [sp], #16
    cmp w0, #TOK_PLUS_EQ
    b.ne 3f
    adrp x0, .Lx_add@PAGE
    add x0, x0, .Lx_add@PAGEOFF
    b 9f
3:
    cmp w0, #TOK_MINUS_EQ
    b.ne 4f
    adrp x0, .Lx_sub@PAGE
    add x0, x0, .Lx_sub@PAGEOFF
    b 9f
4:
    cmp w0, #TOK_STAR_EQ
    b.ne 5f
    adrp x0, .Lx_mul@PAGE
    add x0, x0, .Lx_mul@PAGEOFF
    b 9f
5:
    cmp w0, #TOK_SLASH_EQ
    b.ne 6f
    adrp x0, .Lx_div@PAGE
    add x0, x0, .Lx_div@PAGEOFF
    b 9f
6:
    cmp w0, #TOK_PERCENT_EQ
    b.ne 7f
    adrp x0, .Lx_mod@PAGE
    add x0, x0, .Lx_mod@PAGEOFF
    b 9f
7:
    cmp w0, #TOK_AMP_EQ
    b.ne 8f
    adrp x0, .Lx_and@PAGE
    add x0, x0, .Lx_and@PAGEOFF
    b 9f
8:
    cmp w0, #TOK_PIPE_EQ
    b.ne 81f
    adrp x0, .Lx_or@PAGE
    add x0, x0, .Lx_or@PAGEOFF
    b 9f
81:
    adrp x0, .Lx_xor@PAGE
    add x0, x0, .Lx_xor@PAGEOFF
9:
    bl .Lx_puts
    ldp x29, x30, [sp], #16
    ret

// =========================================================================
// Statement Codegen
// =========================================================================
.Lx_stmt:
    XG_STACK_GUARD
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]

    bl .Lx_skip_semis
    bl .Lx_peek_kind

    // Skip struct declarations during fn/main body passes
    cmp w0, #TOK_KW_STRUCT
    b.ne 0f
    bl .Lx_adv
    bl .Lx_adv
    bl .Lx_skip_brace
    b .Lx_stmt_done

0:
    // Skip fn declarations during main body pass
    cmp w0, #TOK_KW_FN
    b.ne 1f
    bl .Lx_adv
    bl .Lx_adv
    bl .Lx_skip_paren
    mov w0, #TOK_ARROW
    bl .Lx_match
    cbz w0, 10f
    bl .Lx_skip_type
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
    mov x22, #-1                // decl_sid
    mov w0, #TOK_COLON
    bl .Lx_match
    cbz w0, 13f
    bl .Lx_skip_type
    mov x22, x0
13:
    mov w0, #TOK_EQ
    bl .Lx_expect
    bl .Lx_expr
    cmp x22, #XG_F64
    b.ne .Lx_bind_type
    bl .Lx_promote_result
.Lx_bind_type:
    ldr x9, [x19, #XG_LAST_SID]
    cmp x9, #-1
    csel x22, x9, x22, ne
    ldr x0, [x20, #TOK_VAL_OFF]
    mov w1, w21
    mov x2, x22
    bl .Lx_declare_local
    bl .Lx_emit_store
    b .Lx_stmt_done

2:
    // return
    cmp w0, #TOK_KW_RETURN
    b.ne 3f
    bl .Lx_adv
    bl .Lx_expr
    ldr x9, [x19, #XG_RETURN_TYPE]
    cmp x9, #XG_F64
    b.ne .Lx_return_ready
    bl .Lx_promote_result
.Lx_return_ready:
    adrp x0, .Lx_epi@PAGE
    add x0, x0, .Lx_epi@PAGEOFF
    bl .Lx_puts
    b .Lx_stmt_exit

3:
    // break [label]
    cmp w0, #TOK_KW_BREAK
    b.ne 35f
    mov w0, #0
    bl .Lx_loop_jump
    b .Lx_stmt_exit
35:
    // continue [label]
    cmp w0, #TOK_KW_CONTINUE
    b.ne 4f
    mov w0, #1
    bl .Lx_loop_jump
    b .Lx_stmt_exit

4:
    // if / else
    cmp w0, #TOK_KW_IF
    b.ne 5f
    bl .Lx_adv
    bl .Lx_next_lbl
    mov x20, x0                 // else_lbl
    bl .Lx_next_lbl
    mov x21, x0                 // end_lbl
    mov x0, x20
    bl .Lx_cond_jz
    bl .Lx_block
    ldr x22, [x19, #XG_BLOCK_END] // then_declared
    mov w0, #TOK_KW_ELSE
    bl .Lx_match
    cbz w0, 45f
    ldr x23, [x19, #XG_RETYPED] // retyped before the else-arm
    str xzr, [x19, #XG_RETYPED]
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
    bl .Lx_block
    // What both arms declared is declared from here on. An arm that cannot
    // fall through declares everything; a local the else-arm gave another
    // type is not the one the then-arm left.
    ldr x10, [x19, #XG_RETYPED]
    orr x9, x23, x10
    str x9, [x19, #XG_RETYPED]
    ldr x0, [x19, #XG_BLOCK_END]
    cmn x22, #1
    b.eq 43f
    and x0, x0, x22
    bic x0, x0, x10
43:
    cmn x0, #1
    b.ne 44f
    mov x9, #1
    str x9, [x19, #XG_FLOW_EXIT]
    b 46f
44:
    bl .Lx_declare_mask
46:
    mov x0, x21
    bl .Lx_emit_lbl
    b .Lx_stmt_done
45:
    mov x0, x20
    bl .Lx_emit_lbl
    b .Lx_stmt_done

5:
    // while / loop
    cmp w0, #TOK_KW_WHILE
    b.ne 55f
    mov x0, #0
    mov w1, #0
    bl .Lx_parse_while
    b .Lx_stmt_done
55:
    cmp w0, #TOK_KW_LOOP
    b.ne 6f
    mov x0, #0
    mov w1, #1
    bl .Lx_parse_while
    b .Lx_stmt_done

6:
    // Assignment, field assignment, or labeled loop
    cmp w0, #TOK_IDENT
    b.ne 7f
    bl .Lx_peek_next_kind
    cmp w0, #TOK_COLON
    b.eq 68f
    cmp w0, #TOK_DOT
    b.eq 67f
    mov w21, w0
    bl .Lx_is_assign_op
    cbz w0, 7f
60:
    bl .Lx_cur_tok
    ldr x0, [x0, #TOK_VAL_OFF]
    bl .Lx_find_local_any
    cbz x0, 69f
    ldr w1, [x0, #XG_LOC_MUT]
    tbz w1, #0, 69f             // immutable `let` binding!
    mov x20, x0                 // LocalEntry*
    bl .Lx_adv
    bl .Lx_adv
    cmp w21, #TOK_EQ
    b.eq 65f
    ldr w9, [x20, #XG_LOC_MUT]
    tbz w9, #2, .Lx_compound_declared
    ldr x9, [x19, #XG_FLOW_EXIT]
    cbz x9, 69f                 // a compound op reads the old value
.Lx_compound_declared:
    ldr x9, [x20, #XG_LOC_SID]
    cmp x9, #XG_F64
    b.ne .Lx_int_update
    cmp w21, #TOK_PLUS_EQ
    b.lo 69f
    cmp w21, #TOK_SLASH_EQ
    b.hi 69f
    ldr w0, [x20, #XG_LOC_SLOT]
    bl .Lx_emit_load
    x64_text .Lx_push_rax
    bl .Lx_expr
    x64_text .Lx_pop_rcx
    stp x20, x21, [sp, #-16]!
    sub w20, w21, #(TOK_PLUS_EQ - TOK_PLUS)
    mov x21, #XG_F64
    bl .Lx_scalar_pair
    ldp x20, x21, [sp], #16
    b 66f
.Lx_int_update:
    // Register-backed var += / -= fast paths (0 stack ops)
    cmp w21, #TOK_PLUS_EQ
    b.eq 610f
    cmp w21, #TOK_MINUS_EQ
    b.ne 619f
610:
    ldr w0, [x20, #XG_LOC_SLOT]
    bl .Lx_slot_reg_name
    cbz x0, 619f
    mov x22, x0                 // reg_name
    mov w0, #4
    bl .Lx_peek_imm32
    cbz w0, 615f
    mov x23, x1
    bl .Lx_adv
    cmp w21, #TOK_PLUS_EQ
    b.ne 611f
    adrp x0, .Lx_addq_imm@PAGE
    add x0, x0, .Lx_addq_imm@PAGEOFF
    b 612f
611:
    adrp x0, .Lx_subq_imm@PAGE
    add x0, x0, .Lx_subq_imm@PAGEOFF
612:
    bl .Lx_puts
    mov x0, x23
    bl .Lx_puti
    adrp x0, .Lx_comma_sp@PAGE
    add x0, x0, .Lx_comma_sp@PAGEOFF
    bl .Lx_puts
    mov x0, x22
    bl .Lx_puts
    adrp x0, .Lx_nl@PAGE
    add x0, x0, .Lx_nl@PAGEOFF
    bl .Lx_puts
    b .Lx_stmt_done
615:
    bl .Lx_expr
    ldr x9, [x19, #XG_LAST_SID]
    cmp x9, #XG_F64
    b.eq 69f
    cmp w21, #TOK_PLUS_EQ
    b.ne 616f
    adrp x0, .Lx_addq_rax@PAGE
    add x0, x0, .Lx_addq_rax@PAGEOFF
    b 617f
616:
    adrp x0, .Lx_subq_rax@PAGE
    add x0, x0, .Lx_subq_rax@PAGEOFF
617:
    bl .Lx_puts
    mov x0, x22
    bl .Lx_puts
    adrp x0, .Lx_nl@PAGE
    add x0, x0, .Lx_nl@PAGEOFF
    bl .Lx_puts
    b .Lx_stmt_done
619:
    ldr w0, [x20, #XG_LOC_SLOT]
    bl .Lx_emit_load
    adrp x0, .Lx_push_rax@PAGE
    add x0, x0, .Lx_push_rax@PAGEOFF
    bl .Lx_puts
    bl .Lx_expr
    ldr x9, [x19, #XG_LAST_SID]
    cmp x9, #XG_F64
    b.eq 69f
    mov w0, w21
    bl .Lx_emit_compound_op
    b 66f
65:
    bl .Lx_expr
    // A number keeps its declared type on every path: an int converts for
    // a float variable, a float does not fit an int one.
    ldr x9, [x20, #XG_LOC_SID]
    cmp x9, #0
    b.ge 66f
    cmp x9, #XG_F64
    b.ne 650f
    bl .Lx_promote_result
    ldr x9, [x19, #XG_LAST_SID]
    cmp x9, #XG_F64
    b.ne 69f
    b 66f
650:
    ldr x9, [x19, #XG_LAST_SID]
    cmp x9, #XG_F64
    b.eq 69f
    str x9, [x20, #XG_LOC_SID]
66:
    ldr w9, [x20, #XG_LOC_MUT]  // assigned on every path through this block
    bic w9, w9, #LOC_UNDECL_BIT
    str w9, [x20, #XG_LOC_MUT]
    ldr w0, [x20, #XG_LOC_SLOT]
    bl .Lx_emit_store
    b .Lx_stmt_done

67:
    // Look ahead for `ident.field (= | op=) expr`
    ldr x25, [x19, #XG_POS]
    bl .Lx_cur_tok
    mov x20, x0                 // var tok
    bl .Lx_adv                  // consume var
    bl .Lx_adv                      // consume '.'
    bl .Lx_peek_kind
    cmp w0, #TOK_IDENT
    b.ne 679f
    bl .Lx_cur_tok
    mov x22, x0                 // field tok
    bl .Lx_adv                  // consume field
    bl .Lx_peek_kind
    mov w21, w0                 // op
    bl .Lx_is_assign_op
    cbz w0, 679f

    ldr x0, [x20, #TOK_VAL_OFF]
    bl .Lx_find_local
    cbz x0, 69f
    ldr w1, [x0, #XG_LOC_MUT]
    tbz w1, #0, 69f
    ldr w23, [x0, #XG_LOC_SLOT] // var slot
    ldr x0, [x0, #XG_LOC_SID]   // preferred sid
    ldr x1, [x22, #TOK_VAL_OFF] // field hash
    bl .Lx_resolve_field_offset
    cmp x0, #0
    b.lt 69f
    mov x24, x0                 // byte offset
    bl .Lx_adv                  // consume assign op
    cmp w21, #TOK_EQ
    b.eq 671f
    // Load current field into %rax and push
    mov w0, w23
    bl .Lx_emit_load_rcx
    adrp x0, .Lx_ld_fld0@PAGE
    add x0, x0, .Lx_ld_fld0@PAGEOFF
    bl .Lx_puts
    mov x0, x24
    bl .Lx_puti
    adrp x0, .Lx_rcx_rax@PAGE
    add x0, x0, .Lx_rcx_rax@PAGEOFF
    bl .Lx_puts
    adrp x0, .Lx_push_rax@PAGE
    add x0, x0, .Lx_push_rax@PAGEOFF
    bl .Lx_puts
    bl .Lx_expr
    mov w0, w21
    bl .Lx_emit_compound_op
    b 672f
671:
    bl .Lx_expr
672:
    mov w0, w23
    bl .Lx_emit_load_rcx
    adrp x0, .Lx_st_fld_rax@PAGE
    add x0, x0, .Lx_st_fld_rax@PAGEOFF
    bl .Lx_puts
    mov x0, x24
    bl .Lx_puti
    adrp x0, .Lx_rcx_nl@PAGE
    add x0, x0, .Lx_rcx_nl@PAGEOFF
    bl .Lx_puts
    b .Lx_stmt_done

679:
    str x25, [x19, #XG_POS]
    b 7f

68:
    bl .Lx_cur_tok
    mov x20, x0
    bl .Lx_adv                  // consume label ident
    bl .Lx_adv                      // consume ':'
    bl .Lx_peek_kind
    cmp w0, #TOK_KW_WHILE
    b.ne 681f
    mov x0, x20
    mov w1, #0
    bl .Lx_parse_while
    b .Lx_stmt_done
681:
    cmp w0, #TOK_KW_LOOP
    b.ne 69f
    mov x0, x20
    mov w1, #1
    bl .Lx_parse_while
    b .Lx_stmt_done
69:
    mov x0, #1
    str x0, [x19, #XG_ERR]
    b .Lx_stmt_done

7:
    bl .Lx_expr
    b .Lx_stmt_done
// The rest of the block cannot be reached: return, break, continue.
.Lx_stmt_exit:
    mov x9, #1
    str x9, [x19, #XG_FLOW_EXIT]
.Lx_stmt_done:
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// =========================================================================
// Public Entry: int _rush_x64_emit_asm(const char *x0_src, size_t x1_len, uint32_t w2_flags)
// Returns 1 on success, 0 on error
// =========================================================================
.globl _rush_x64_emit_asm
_rush_x64_emit_asm:
    mov w3, #1
.private_extern _rush_x64_emit_fd
_rush_x64_emit_fd:
    // Keep the descriptor per invocation. Never redirect process stdout.
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    str x23, [sp, #48]

    str w3, [sp, #56]
    mov x20, x0                 // src
    mov x21, x1                 // len

    mov x0, #1
    mov x1, #XG_SIZE
    bl _calloc
    cbz x0, .Lxg_fail_early
    mov x19, x0
    ldr w9, [sp, #56]
    str w9, [x19, #XG_OUTPUT_FD]
    mov x9, #-1
    str x9, [x19, #XG_LAST_SID]

    // Reuse shared lexer from src/compiler/lexer.S!
    mov x0, x20
    mov x1, x21
    add x2, x19, #XG_TOKS
    add x3, x19, #XG_TOK_CNT
    bl _rush_lex
    cbnz w0, .Lxg_clean_state

    // Arm XG_STACK_GUARD: this frame is what .Lx_abort unwinds to.
    str x29, [x19, #XG_ABORT_FP]
    mov x9, #XG_ABORT_REGS
    add x9, x19, x9
    stp x24, x25, [x9]
    stp x26, x27, [x9, #16]
    str x28, [x9, #32]
    bl _rush_stack_limit
    str x0, [x19, #XG_STACK_LIMIT]

    adrp x0, .Lx_hdr@PAGE
    add x0, x0, .Lx_hdr@PAGEOFF
    bl .Lx_puts

    // Pass 0a: register all `struct Name { field: Type, ... }` definitions
    str xzr, [x19, #XG_POS]
.Lxg_st_scan:
    bl .Lx_peek_kind
    cbz w0, .Lxg_fn_sig_pass
    cmp w0, #TOK_KW_STRUCT
    b.eq .Lxg_reg_struct
    cmp w0, #TOK_LBRACE
    b.ne 01f
    bl .Lx_skip_brace
    b .Lxg_st_scan
01:
    bl .Lx_adv
    b .Lxg_st_scan

.Lxg_reg_struct:
    bl .Lx_adv                      // 'struct'
    bl .Lx_cur_tok
    ldr x20, [x0, #TOK_VAL_OFF] // struct name hash
    mov w0, #TOK_IDENT
    bl .Lx_expect
    bl .Lx_skip_angle
    mov w0, #TOK_LBRACE
    bl .Lx_expect
    ldr x21, [x19, #XG_NSTRUCTS]
    cmp x21, #XG_MAX_STRUCTS
    b.hs 02f
    add x22, x19, #XG_STRUCTS_OFF
    mov x9, #XG_ST_SIZE
    mul x9, x21, x9
    add x22, x22, x9            // Struct entry*
    str x20, [x22, #XG_ST_HASH]
    str xzr, [x22, #XG_ST_NFIELDS]
    add x9, x21, #1
    str x9, [x19, #XG_NSTRUCTS]
    b 03f
02:
    mov x22, #0
03:
    bl .Lx_skip_semis
    bl .Lx_peek_kind
    cmp w0, #TOK_RBRACE
    b.eq 05f
    cbz w0, 05f
    bl .Lx_cur_tok
    ldr x20, [x0, #TOK_VAL_OFF] // field hash
    mov w0, #TOK_IDENT
    bl .Lx_expect
    mov w0, #TOK_COLON
    bl .Lx_expect
    bl .Lx_skip_type
    cbz x22, 04f
    ldr x9, [x22, #XG_ST_NFIELDS]
    cmp x9, #XG_MAX_FIELDS
    b.hs 04f
    add x10, x22, #XG_ST_FIELDS_OFF
    str x20, [x10, x9, lsl #3]
    add x9, x9, #1
    str x9, [x22, #XG_ST_NFIELDS]
04:
    mov w0, #TOK_COMMA
    bl .Lx_match
    b 03b
05:
    mov w0, #TOK_RBRACE
    bl .Lx_expect
    b .Lxg_st_scan

    // Pass 0b: register all top-level `fn name(...) -> RetType` return structs
.Lxg_fn_sig_pass:
    str xzr, [x19, #XG_POS]
.Lxg_fs_loop:
    bl .Lx_peek_kind
    cbz w0, .Lxg_fn_pass
    cmp w0, #TOK_KW_FN
    b.eq .Lxg_reg_fn
    cmp w0, #TOK_LBRACE
    b.ne 06f
    bl .Lx_skip_brace
    b .Lxg_fs_loop
06:
    bl .Lx_adv
    b .Lxg_fs_loop

.Lxg_reg_fn:
    bl .Lx_adv                      // 'fn'
    bl .Lx_cur_tok
    ldr x20, [x0, #TOK_VAL_OFF] // fn hash
    mov w0, #TOK_IDENT
    bl .Lx_expect
    ldr x9, [x19, #XG_POS]          // par_pos at '('
    stp x9, xzr, [sp, #-16]!    // save par_pos
    mov w0, #TOK_LPAREN
    bl .Lx_expect
    mov w22, #0                 // nparams
    mov w23, #1                 // inlineable_params
061:
    bl .Lx_peek_kind
    cmp w0, #TOK_RPAREN
    b.eq 063f
    cbz w0, 063f
    mov w0, #TOK_KW_MUT
    bl .Lx_match
    mov w0, #TOK_IDENT
    bl .Lx_match
    cbnz w0, 062f
    mov w23, #0
062:
    mov w0, #TOK_COLON
    bl .Lx_match
    cbz w0, 0621f
    bl .Lx_skip_type
    cmp x0, #XG_F64
    b.ne 0621f
    // Typed float calls go through the shared argument conversion path.
    mov w23, #0
    mov w9, #1
    lsl w9, w9, w22
    ldr w10, [sp, #8]
    orr w10, w10, w9
    str w10, [sp, #8]
0621:
    add w22, w22, #1
    mov w0, #TOK_COMMA
    bl .Lx_match
    cbnz w0, 061b
063:
    mov w0, #TOK_RPAREN
    bl .Lx_expect
    cmp w22, #4
    b.ls 064f
    mov w23, #0
064:
    mov x21, #-1                // ret_sid
    mov w0, #TOK_ARROW
    bl .Lx_match
    cbz w0, 07f
    bl .Lx_skip_type
    mov x21, x0
07:
    // Inspect body for single `{ return <expr> }`
    stp x22, x23, [sp, #-16]!
    ldr x9, [x19, #XG_POS]      // lbrace_pos
    stp x9, xzr, [sp, #-16]!
    mov x22, #0                 // ret_expr_pos_plus1 (0 = not inlineable)
    cbz w23, 79f
    mov w0, #TOK_LBRACE
    bl .Lx_match
    cbz w0, 79f
    bl .Lx_skip_semis
    mov w0, #TOK_KW_RETURN
    bl .Lx_match
    cbz w0, 79f
    ldr x23, [x19, #XG_POS]     // expr_pos
    mov w9, #0                  // paren depth
71:
    bl .Lx_peek_kind
    cbz w0, 79f
    cmp w0, #TOK_LBRACE
    b.eq 79f
    cmp w0, #TOK_KW_IF
    b.eq 79f
    cmp w0, #TOK_KW_WHILE
    b.eq 79f
    cmp w0, #TOK_KW_LOOP
    b.eq 79f
    cmp w0, #TOK_KW_RETURN
    b.eq 79f
    cmp w0, #TOK_IDENT
    b.ne 72f
    stp x9, xzr, [sp, #-16]!
    bl .Lx_cur_tok
    ldr x10, [x0, #TOK_VAL_OFF]
    ldp x9, xzr, [sp], #16
    cmp x10, x20                // reject direct recursion
    b.eq 79f
72:
    cbnz w9, 74f
    cmp w0, #TOK_RBRACE
    b.eq 77f
    cmp w0, #TOK_SEMI
    b.ne 74f
    bl .Lx_skip_semis
    bl .Lx_peek_kind
    cmp w0, #TOK_RBRACE
    b.eq 77f
    b 79f
74:
    cmp w0, #TOK_LPAREN
    b.ne 75f
    add w9, w9, #1
    b 76f
75:
    cmp w0, #TOK_RPAREN
    b.ne 76f
    sub w9, w9, #1
76:
    stp x9, xzr, [sp, #-16]!
    bl .Lx_adv
    ldp x9, xzr, [sp], #16
    b 71b
77:
    add x22, x23, #1            // ret_expr_pos + 1
79:
    mov x10, x22                // ret_expr_pos_plus1
    ldp x9, xzr, [sp], #16      // restore lbrace_pos
    str x9, [x19, #XG_POS]
    stp x10, xzr, [sp, #-16]!
    bl .Lx_skip_brace
    ldp x10, xzr, [sp], #16     // ret_expr_pos_plus1
    ldp x22, x23, [sp], #16     // nparams in w22
    ldp x11, x14, [sp], #16     // par_pos in x11
    ldr x9, [x19, #XG_NFNS]
    cmp x9, #XG_MAX_FNS
    b.hs .Lxg_fs_loop
    mov x12, #XG_FNS_OFF
    add x12, x19, x12
    lsl x13, x9, #5
    add x12, x12, x13
    str x20, [x12, #XG_FN_HASH]
    str w21, [x12, #XG_FN_RETSID]
    strh w22, [x12, #XG_FN_NPARAMS]
    strh w14, [x12, #XG_FN_FLOAT_ARGS]
    str x11, [x12, #XG_FN_PAR_POS]
    str x10, [x12, #XG_FN_RET_EXPR_POS]
    add x9, x9, #1
    str x9, [x19, #XG_NFNS]
    b .Lxg_fs_loop

    // Pass 1: emit all top-level `fn` definitions
.Lxg_fn_pass:
    str xzr, [x19, #XG_POS]
.Lxg_fn_scan:
    bl .Lx_peek_kind
    cbz w0, .Lxg_main_pass
    cmp w0, #TOK_KW_STRUCT
    b.ne 10f
    bl .Lx_adv
    bl .Lx_adv
    bl .Lx_skip_brace
    b .Lxg_fn_scan
10:
    cmp w0, #TOK_KW_FN
    b.eq .Lxg_emit_fn
    bl .Lx_adv
    b .Lxg_fn_scan

.Lxg_emit_fn:
    bl .Lx_adv                      // consume 'fn'
    bl .Lx_cur_tok
    mov x22, x0                 // fn name tok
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

    mov x9, #-1
    str x9, [x19, #XG_RETURN_TYPE]
    bl .Lx_parse_fn_params
    mov w0, #TOK_ARROW
    bl .Lx_match
    cbz w0, 2f
    bl .Lx_skip_type
    str x0, [x19, #XG_RETURN_TYPE]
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
    mov x9, #-1
    str x9, [x19, #XG_RETURN_TYPE]
    str x9, [x19, #XG_LAST_SID]
    str xzr, [x19, #XG_POS]
    str xzr, [x19, #XG_NLOCALS]
    str xzr, [x19, #XG_LOC_START]
    str xzr, [x19, #XG_INLINE_DEPTH]
    str xzr, [x19, #XG_LOOP_DEPTH]
    bl .Lx_flow_reset
    adrp x0, .Lx_entry@PAGE
    add x0, x0, .Lx_entry@PAGEOFF
    bl .Lx_puts
.Lxg_main_loop:
    bl .Lx_skip_semis
    bl .Lx_peek_kind
    cbz w0, .Lxg_main_done
    // Both declaration passes already start at 'fn'. In the main pass
    // only a top-level 'pub fn' has a visibility prefix. Do not consume
    // an ordinary identifier named pub or read beyond its spelling.
    cmp w0, #TOK_IDENT
    b.ne .Lxg_main_stmt
    bl .Lx_peek_next_kind
    cmp w0, #TOK_KW_FN
    b.ne .Lxg_main_stmt
    bl .Lx_cur_tok
    ldr w9, [x0, #TOK_LEN_OFF]
    cmp w9, #3
    b.ne .Lxg_main_stmt
    ldr x0, [x0, #TOK_PTR_OFF]
    adrp x1, .Lx_pub@PAGE
    add x1, x1, .Lx_pub@PAGEOFF
    mov w2, #3
    bl _memcmp
    cbnz w0, .Lxg_main_stmt
    bl .Lx_adv
.Lxg_main_stmt:
    bl .Lx_stmt
    ldr x0, [x19, #XG_ERR]
    cbnz x0, .Lxg_main_done
    b .Lxg_main_loop
.Lxg_main_done:
    ldr x9, [x19, #XG_LAST_SID]
    cmp x9, #XG_F64
    b.ne .Lxg_int_result
    x64_text .Lxf_return
    x64_text .Lxf_kind
    b .Lxg_entry_ret
.Lxg_int_result:
    x64_text .Lxi_kind
.Lxg_entry_ret:
    adrp x0, .Lx_epi@PAGE
    add x0, x0, .Lx_epi@PAGEOFF
    bl .Lx_puts

    // Pass 3: emit all queued zero-alloc lambdas `_rush_lam_<id>`
    mov x20, #0
.Lxg_lam_loop:
    ldr x21, [x19, #XG_NLAMBDAS]
    cmp x20, x21
    b.hs .Lxg_finish
    ldr x0, [x19, #XG_ERR]
    cbnz x0, .Lxg_finish
    mov x2, #XG_LAMBDAS_OFF
    add x2, x19, x2
    mov x3, #XG_LAM_SIZE
    mul x3, x20, x3
    add x22, x2, x3
    ldr x21, [x22, #XG_LAM_ID]
    ldr x22, [x22, #XG_LAM_POS]
    adrp x0, .Lx_lam_pre@PAGE
    add x0, x0, .Lx_lam_pre@PAGEOFF
    bl .Lx_puts
    mov x0, x21
    bl .Lx_puti
    adrp x0, .Lx_colon_nl@PAGE
    add x0, x0, .Lx_colon_nl@PAGEOFF
    bl .Lx_puts
    str x22, [x19, #XG_POS]
    bl .Lx_parse_fn_params
    mov w0, #TOK_FAT_ARROW
    bl .Lx_expect
    mov x9, #-1
    str x9, [x19, #XG_LAST_SID]
    mov w0, #TOK_LBRACE
    bl .Lx_match
    cbz w0, .Lxg_lam_expr
.Lxg_lam_blk:
    bl .Lx_skip_semis
    bl .Lx_peek_kind
    cbz w0, .Lxg_lam_blk_end
    cmp w0, #TOK_RBRACE
    b.eq .Lxg_lam_blk_end
    bl .Lx_stmt
    ldr x0, [x19, #XG_ERR]
    cbnz x0, .Lxg_lam_blk_end
    b .Lxg_lam_blk
.Lxg_lam_blk_end:
    mov w0, #TOK_RBRACE
    bl .Lx_expect
    b .Lxg_lam_epi
.Lxg_lam_expr:
    bl .Lx_expr
.Lxg_lam_epi:
    adrp x0, .Lx_epi@PAGE
    add x0, x0, .Lx_epi@PAGEOFF
    bl .Lx_puts
    add x20, x20, #1
    b .Lxg_lam_loop

// Target of XG_STACK_GUARD. The frames between the faulting routine and the
// driver own nothing: the token array and the X64Gen are released below.
.Lx_abort:
    mov x0, #1
    str x0, [x19, #XG_ERR]
    mov x9, #XG_ABORT_REGS
    add x9, x19, x9
    ldp x24, x25, [x9]
    ldp x26, x27, [x9, #16]
    ldr x28, [x9, #32]
    ldr x29, [x19, #XG_ABORT_FP]
    mov sp, x29
.Lxg_finish:
    ldr x0, [x19, #XG_ERR]
    cmp x0, #0
    cset w22, eq                // 1 if ok, 0 if err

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
