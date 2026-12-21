// Returns current word offset in active region in x0
.Lcur_word:
    ldr x1, [x19, #COMP_IS_FN]
    cbnz x1, 1f
    ldr x0, [x19, #COMP_MAIN_LEN]
    ret
1:
    ldr x0, [x19, #COMP_FN_LEN]
    ret

// Emit 32-bit ARM64 instruction w0 into active code cursor
.Lemit:
    ldr x1, [x19, #COMP_IS_FN]
    cbnz x1, 1f
    ldr x2, [x19, #COMP_MAIN_LEN]
    cmp x2, #FN_REGION_START_WORD
    b.hs .Lemit_oom
    ldr x3, [x19, #COMP_CODE]
    str w0, [x3, x2, lsl #2]
    add x2, x2, #1
    str x2, [x19, #COMP_MAIN_LEN]
    ret
1:
    ldr x2, [x19, #COMP_FN_LEN]
    cmp x2, #MAX_CODE_WORDS
    b.hs .Lemit_oom
    ldr x3, [x19, #COMP_CODE]
    str w0, [x3, x2, lsl #2]
    add x2, x2, #1
    str x2, [x19, #COMP_FN_LEN]
    ldr x3, [x19, #COMP_FN_HIGH]
    cmp x2, x3
    b.ls 2f
    str x2, [x19, #COMP_FN_HIGH]
2:
    ret

.Lemit_oom:
    mov x0, #-1
    RUSH_REJECT
    ret

// Get last emitted instruction word in w0 (0 if empty)
.Llast_insn:
    ldr x1, [x19, #COMP_IS_FN]
    cbnz x1, 1f
    ldr x2, [x19, #COMP_MAIN_LEN]
    cbz x2, 2f
    sub x2, x2, #1
    ldr x3, [x19, #COMP_CODE]
    ldr w0, [x3, x2, lsl #2]
    ret
1:
    ldr x2, [x19, #COMP_FN_LEN]
    cmp x2, #FN_REGION_START_WORD
    b.ls 2f
    sub x2, x2, #1
    ldr x3, [x19, #COMP_CODE]
    ldr w0, [x3, x2, lsl #2]
    ret
2:
    mov w0, #0
    ret

// Rewind 1 emitted instruction word
.Lunemit_one:
    ldr x1, [x19, #COMP_IS_FN]
    cbnz x1, 1f
    ldr x2, [x19, #COMP_MAIN_LEN]
    cbz x2, 2f
    sub x2, x2, #1
    str x2, [x19, #COMP_MAIN_LEN]
    ret
1:
    ldr x2, [x19, #COMP_FN_LEN]
    cmp x2, #FN_REGION_START_WORD
    b.ls 2f
    sub x2, x2, #1
    str x2, [x19, #COMP_FN_LEN]
2:
    ret

// Reserve branch islands at statement boundaries, never between the
// instructions of a peephole pattern or the two words of an AOT literal.
// The normal path executes one unconditional skip per ~512 KiB. The
// anonymous mapping starts zeroed. Unused slots remain unreachable.
.Lreserve_island:
    ldr x9, [x19, #COMP_IS_FN]
    cbz x9, 9f
    ldr x10, [x19, #COMP_FN_LEN]
    ldr x11, [x19, #COMP_ISLAND_LAST]
    sub x11, x10, x11
    cmp x11, #ISLAND_PERIOD_WORDS
    b.lo 9f
    add x12, x10, #(ISLAND_SLOTS + 1)
    cmp x12, #MAX_CODE_WORDS
    b.hs 9f
    ldr x13, [x19, #COMP_ISLAND_COUNT]
    cmp x13, #32
    b.hs 9f
    add x14, x19, #COMP_ISLANDS
    add x14, x14, x13, lsl #3
    add x11, x10, #1
    stp w11, w12, [x14]
    add x13, x13, #1
    str x13, [x19, #COMP_ISLAND_COUNT]
    str x12, [x19, #COMP_ISLAND_LAST]
    movz w11, #0x1400, lsl #16
    add w11, w11, #(ISLAND_SLOTS + 1)
    ldr x9, [x19, #COMP_CODE]
    str w11, [x9, x10, lsl #2]
    str x12, [x19, #COMP_FN_LEN]
    str x12, [x19, #COMP_FN_HIGH]
9:
    ret

// Patch word x0_word_off with branch delta to x1_target_word; w2_kind: 0=B, 1=imm19(cbz/b.cond), 2=BL, 3=ADR
.Lpatch_word:
    cmp w2, #1
    b.hi 80f
    ldr x8, [x19, #COMP_IS_FN]
    cbnz x8, 81f
    str x1, [x19, #COMP_BR_TARGET_MAIN]
    b 80f
81:
    str x1, [x19, #COMP_BR_TARGET_FN]
80:
    ldr x3, [x19, #COMP_CODE]
    ldr w4, [x3, x0, lsl #2]
    sub x5, x1, x0              // word delta
    cbz w2, .Lpw_b
    cmp w2, #1
    b.eq .Lpw_imm19
    cmp w2, #2
    b.eq .Lpw_bl
    // w2 == 3: ADR byte delta = delta * 4
    lsl x5, x5, #2
    and x6, x5, #3              // immlo
    lsl x6, x6, #29
    asr x7, x5, #2
    mov x8, #0x7FFFF
    and x7, x7, x8
    lsl x7, x7, #5
    movz w8, #0x001F
    and w4, w4, w8              // keep rd
    movz w8, #0x1000, lsl #16
    orr w4, w4, w8
    orr w4, w4, w6
    orr w4, w4, w7
    str w4, [x3, x0, lsl #2]
    ret
.Lpw_b:
    movz w6, #0x03FF, lsl #16
    movk w6, #0xFFFF
    and w5, w5, w6
    movz w7, #0x1400, lsl #16
    orr w4, w7, w5
    str w4, [x3, x0, lsl #2]
    ret
.Lpw_bl:
    movz w6, #0x03FF, lsl #16
    movk w6, #0xFFFF
    and w5, w5, w6
    movz w7, #0x9400, lsl #16
    orr w4, w7, w5
    str w4, [x3, x0, lsl #2]
    ret
.Lpw_imm19:
    sbfx x6, x5, #0, #19
    cmp x6, x5
    b.eq .Lpw_short
    // CBZ, CBNZ and B.cond have a signed 19-bit word displacement.
    // Retarget to a reachable B instruction, which can span the mapping.
    // Never silently truncate a branch when a pool is exhausted.
    ldr x9, [x19, #COMP_ISLAND_COUNT]
    add x10, x19, #COMP_ISLANDS
1:
    cbz x9, 3f
    ldp w11, w12, [x10]
    cmp w11, w12
    b.hs 2f
    sub x5, x11, x0
    sbfx x6, x5, #0, #19
    cmp x6, x5
    b.ne 2f
    sub w6, w1, w11
    and w6, w6, #0x03FFFFFF
    movz w7, #0x1400, lsl #16
    orr w6, w6, w7
    str w6, [x3, x11, lsl #2]
    add w11, w11, #1
    str w11, [x10]
    b .Lpw_short
2:
    add x10, x10, #8
    sub x9, x9, #1
    b 1b
3:
    RUSH_REJECT
    ret
.Lpw_short:
    mov x6, #0x7FFFF
    and x5, x5, x6
    lsl x5, x5, #5
    movz w7, #0xFF00, lsl #16
    movk w7, #0x001F
    and w4, w4, w7
    orr w4, w4, w5
    str w4, [x3, x0, lsl #2]
    ret

// Add FnReloc(x0_patch_word, x1_spec_idx, w2_kind)
.Ladd_reloc:
    ldr x3, [x19, #COMP_NRELOCS]
    cmp x3, #MAX_RELOCS
    b.hs 1f
    mov x4, #COMP_RELOCS_OFF
    add x4, x19, x4
    lsl x5, x3, #5
    add x4, x4, x5
    str x0, [x4, #RELOC_PATCH_OFF]
    str x1, [x4, #RELOC_SPEC_OFF]
    str w2, [x4, #RELOC_KIND_OFF]
    add x3, x3, #1
    str x3, [x19, #COMP_NRELOCS]
    ret
1:
    // Never publish a program with an unpatched call or address.
    mov x3, #-1
    RUSH_REJECT
    ret

// Emit mov xd (w0=reg 0..30), x1 = 64-bit imm
.Lemit_mov64:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    str x22, [sp, #32]
    mov w20, w0
    mov x21, x1

    // If fits unsigned 16-bit (or is 0)
    lsr x2, x21, #16
    cbnz x2, 1f
    movz w0, #0xD280, lsl #16
    and x3, x21, #0xFFFF
    orr w0, w0, w3, lsl #5
    orr w0, w0, w20
    bl .Lemit
    b .Lmov64_done
1:
    // If negative fits movn (-1..-65536)
    mvn x2, x21
    lsr x3, x2, #16
    cbnz x3, 2f
    movz w0, #0x9280, lsl #16
    and x4, x2, #0xFFFF
    orr w0, w0, w4, lsl #5
    orr w0, w0, w20
    bl .Lemit
    b .Lmov64_done
2:
    // movz hw=0
    movz w0, #0xD280, lsl #16
    and x3, x21, #0xFFFF
    orr w0, w0, w3, lsl #5
    orr w0, w0, w20
    bl .Lemit

    // hw=1..3 non-zero chunks
    mov w22, #16
3:
    lsr x3, x21, x22
    and x3, x3, #0xFFFF
    cbz x3, 4f
    movz w0, #0xF280, lsl #16
    lsr w4, w22, #4
    lsl w4, w4, #21
    orr w0, w0, w4
    orr w0, w0, w3, lsl #5
    orr w0, w0, w20
    bl .Lemit
4:
    add w22, w22, #16
    cmp w22, #64
    b.lo 3b
.Lmov64_done:
    ldr x22, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Emit call to absolute runtime address in x0 via x16
.Lemit_call_abs:
    // Session functions have no task group. New runtime helpers must opt in
    // explicitly if safe with a private region in x19.
    ldr x1, [x19, #COMP_SESSION]
    cbnz x1, 1f
    mov x1, #1
    str x1, [x19, #COMP_NEEDS_GROUP]
    b .Lemit_local_call
1:
    mov x1, #-1
    RUSH_REJECT
    ret
.Lemit_local_call:
    // Sticky across every function and chunk, including fallback paths.
    // By default a helper may touch the arena or the current task group.
    mov x1, #1
    str x1, [x19, #COMP_USES_RUNTIME]
.Lemit_pure_call_abs:
    ldr x1, [x19, #COMP_AOT]
    cbnz x1, .Laot_call
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x1, x0
    mov w0, #16
    bl .Lemit_mov64
    // blr x16 = 0xD63F0200
    EMIT 0xD63F0200
    ldp x29, x30, [sp], #16
    ret

// Emit one access to the frame slot of a local: w0 = slot,
// w1 = Rt | SLOT_LOAD (else a store) | SLOT_FP (dRt, else xRt).
// The only code that knows where a slot lives: [x29, #-(slot + 1) * 8],
// addressed through x9 once the offset leaves the ldur/stur range.
// Clobbers x0..x3 like .Lemit.
#define SLOT_LOAD               0x00400000
#define SLOT_FP                 0x04000000
.Lemit_slot_access:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    mov w21, w1
    add w20, w0, #1
    lsl w20, w20, #3            // offset below x29
    cmp w0, #30
    b.hi 1f
    neg w3, w20
    and w3, w3, #0x1FF
    movz w0, #0xF800, lsl #16
    movk w0, #0x03A0            // stur x0, [x29, #simm9]
    orr w0, w0, w21
    orr w0, w0, w3, lsl #12
    bl .Lemit
    b 2f
1:
    movz w0, #0xD100, lsl #16
    movk w0, #0x03A9            // sub x9, x29, #offset
    orr w0, w0, w20, lsl #10
    bl .Lemit
    movz w0, #0xF900, lsl #16
    movk w0, #0x0120            // str x0, [x9]
    orr w0, w0, w21
    bl .Lemit
2:
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Emit local load: w0=slot, w1=ty (TY_FLOAT loads d0, else x0)
.Lemit_load_local:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    mov w20, w0
    mov w21, w1
    ldr x9, [x19, #COMP_REG_LOCALS]
    cbz x9, 0f
    cmp w21, #TY_FLOAT
    b.eq 0f
    cmp w20, #6
    b.hs 0f
    add w2, w20, #21
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E0            // mov x0, x_{21+slot}
    orr w0, w0, w2, lsl #16
    bl .Lemit
    b 2f
0:
    mov w0, w20
    mov w1, #SLOT_LOAD
    cmp w21, #TY_FLOAT
    b.ne 1f
    orr w1, w1, #SLOT_FP
1:
    bl .Lemit_slot_access
2:
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Emit local store from x0 or d0: w0=slot, w1=ty
.Lemit_store_local:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    mov w20, w0
    mov w21, w1
    ldr x9, [x19, #COMP_REG_LOCALS]
    cbz x9, 0f
    cmp w21, #TY_FLOAT
    b.eq 0f
    cmp w20, #6
    b.hs 0f
    add w2, w20, #21
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E0            // mov x_{21+slot}, x0
    orr w0, w0, w2
    bl .Lemit
    b 2f
0:
    mov w0, w20
    mov w1, #0
    cmp w21, #TY_FLOAT
    b.ne 1f
    orr w1, w1, #SLOT_FP
1:
    bl .Lemit_slot_access
2:
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Emit local int/ptr load into x<w1_reg> (w1 in 0..30, w0 = slot). Clobbers x9 only if slot > 30.
.Lemit_load_local_reg:
    mov w2, #TY_INT
// The same for a local of type w2: a float is never in a register
.Lemit_load_typed_reg:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    mov w20, w0
    and w21, w1, #0x1F
    ldr x9, [x19, #COMP_REG_LOCALS]
    cbz x9, 0f
    bic w2, w2, #TY_CONST
    cmp w2, #TY_FLOAT
    b.eq 0f
    cmp w20, #6
    b.hs 0f
    add w2, w20, #21
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03E0            // mov x_{reg}, x_{21+slot}
    orr w0, w0, w2, lsl #16
    orr w0, w0, w21
    bl .Lemit
    b 2f
0:
    mov w0, w20
    orr w1, w21, #SLOT_LOAD
    bl .Lemit_slot_access
2:
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Helper: w0_kind is assign operator (=, +=, -=, *=, /=, %=, &=, |=, ^=, <<=, >>=) -> w0 = 1/0
.Lis_assign_tok:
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

// Helper: w0_kind is statement terminator (NEWLINE, SEMI, RBRACE, EOF) -> w0 = 1/0
.Lis_stmt_end_tok:
    cbz w0, 1f
    cmp w0, #TOK_NEWLINE
    b.eq 1f
    cmp w0, #TOK_SEMI
    b.eq 1f
    cmp w0, #TOK_RBRACE
    b.eq 1f
    mov w0, #0
    ret
1:
    mov w0, #1
    ret

// Helper: w0_kind continues rhs above ==/!= (w1=0) or & (w1=1) -> w0 = 1/0
.Lis_rhs_cont_tok:
    cmp w0, #TOK_LPAREN
    b.eq 1f
    cmp w0, #TOK_LBRACKET
    b.eq 1f
    cmp w0, #TOK_DOT
    b.eq 1f
    cmp w0, #TOK_PIPE
    b.eq 1f
    cmp w0, #TOK_STAR
    b.eq 1f
    cmp w0, #TOK_SLASH
    b.eq 1f
    cmp w0, #TOK_PERCENT
    b.eq 1f
    cmp w0, #TOK_PLUS
    b.eq 1f
    cmp w0, #TOK_MINUS
    b.eq 1f
    cmp w0, #TOK_SHL
    b.eq 1f
    cmp w0, #TOK_SHR
    b.eq 1f
    cmp w0, #TOK_LT
    b.eq 1f
    cmp w0, #TOK_LE
    b.eq 1f
    cmp w0, #TOK_GT
    b.eq 1f
    cmp w0, #TOK_GE
    b.eq 1f
    cmp w0, #TOK_DOTDOT
    b.eq 1f
    cmp w0, #TOK_DOTDOT_EQ
    b.eq 1f
    cbz w1, 2f
    cmp w0, #TOK_EQEQ
    b.eq 1f
    cmp w0, #TOK_NEQ
    b.eq 1f
2:
    mov w0, #0
    ret
1:
    mov w0, #1
    ret

// Scan from (COMP_POS + w0_delta) until statement end; returns w0 = 1 if any assign op appears
.Lhas_assign_before_stmt:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    str x22, [sp, #32]
    mov w20, w0
    mov w22, w0
1:
    mov w0, w20
    bl .Lpeek_at
    cbz x0, 2f
    cmp w20, w22
    b.eq 10f
    ldr w9, [x0, #TOK_EXTRA_OFF]
    cbnz x9, 2f
10:
    ldr w21, [x0, #TOK_KIND_OFF]
    mov w0, w21
    bl .Lis_stmt_end_tok
    cbnz w0, 2f
    mov w0, w21
    bl .Lis_assign_tok
    cbnz w0, 9f
    add w20, w20, #1
    b 1b
2:
    mov w0, #0
    b 8f
9:
    mov w0, #1
8:
    ldr x22, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Starting at COMP_POS == '[', check [non-assign-expr] assign_op imm16 stmt_end.
// Returns w0 = 1 and x1 = imm16, or w0 = 0.
.Lcheck_idx_imm_rhs:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    mov w20, #1
    mov w21, #1
1:
    mov w0, w20
    bl .Lpeek_at
    cbz x0, .Lcir_no
    ldr w2, [x0, #TOK_KIND_OFF]
    cmp w2, #TOK_LBRACKET
    b.ne 2f
    add w21, w21, #1
    b 5f
2:
    cmp w2, #TOK_RBRACKET
    b.ne 3f
    sub w21, w21, #1
    cbz w21, 6f
    b 5f
3:
    mov w0, w2
    bl .Lis_assign_tok
    cbnz w0, .Lcir_no
5:
    add w20, w20, #1
    b 1b
6:
    add w0, w20, #2
    bl .Lpeek_at
    cbz x0, .Lcir_no
    ldr w1, [x0, #TOK_KIND_OFF]
    cmp w1, #TOK_INT
    b.ne .Lcir_no
    ldr x21, [x0, #TOK_VAL_OFF]
    movz x1, #0xFFFF
    cmp x21, x1
    b.hi .Lcir_no
    add w0, w20, #3
    bl .Lpeek_at
    cbz x0, .Lcir_yes
    ldr w0, [x0, #TOK_KIND_OFF]
    bl .Lis_stmt_end_tok
    cbz w0, .Lcir_no
.Lcir_yes:
    mov w0, #1
    mov x1, x21
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
.Lcir_no:
    mov w0, #0
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Emit stack push: w0 = ty (TY_FLOAT pushes d0, else x0)
.Lemit_push:
    cmp w0, #TY_FLOAT
    b.eq 1f
    // str x0, [sp, #-16]! = 0xF81F0FE0
    movz w0, #0xF81F, lsl #16
    movk w0, #0x0FE0
    b .Lemit
1:
    // str d0, [sp, #-16]! = 0xFC1F0FE0
    movz w0, #0xFC1F, lsl #16
    movk w0, #0x0FE0
    b .Lemit

// Binary-operator lhs reload: w0 = POP_LHS_X1 | POP_LHS_D1 | POP_LHS_D2.
//
// A binary operator evaluates its lhs into x0/d0, saves it with .Lemit_push,
// evaluates the rhs into x0/d0 and then needs the lhs back in x1/d1 (d2 for
// the fmadd addend). This emits that reload. When everything emitted since
// the matching push leaves the saved slot alone (only balanced push/pop
// idioms, no call, indirect branch or trap, no other use of sp that could
// reach the slot, no inline asm), the push is rewritten into a move to a
// scratch register and the reload becomes a register move, so the lhs never
// goes through memory. Generated code uses x12..x15 and d16..d19 for nothing
// else. In every other case the plain `ldr x1|d1|d2, [sp], #16` is emitted.
// Clobbers x0..x3 like .Lemit.
#define POP_LHS_X1              0
#define POP_LHS_D1              1
#define POP_LHS_D2              2
#define POP_LHS_SCAN_WORDS      160
.Lemit_pop_lhs:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    mov w20, w0                 // reload kind
    ldr x23, [x19, #COMP_CODE]
    ldr x1, [x19, #COMP_IS_FN]
    cbnz x1, 1f
    ldr x21, [x19, #COMP_MAIN_LEN]
    ldr x22, [x19, #COMP_ASM_END_MAIN]
    b 2f
1:
    ldr x21, [x19, #COMP_FN_LEN]
    ldr x22, [x19, #COMP_ASM_END_FN]
    mov x2, #FN_REGION_START_WORD
    cmp x22, x2
    csel x22, x22, x2, hi
2:
    // x22 = lowest word the push may occupy: past any inline asm and
    // inside the scan window
    subs x2, x21, #POP_LHS_SCAN_WORDS
    csel x2, xzr, x2, lo
    cmp x22, x2
    csel x22, x22, x2, hi
    mov x24, #0                 // pops seen whose push is still ahead
    mov w25, #0                 // scratch registers taken inside the range
    mov x3, x21
.Lpl_scan:
    cmp x3, x22
    b.ls .Lpl_stack
    sub x3, x3, #1
    ldr w1, [x23, x3, lsl #2]
    // push / pop idioms: str|ldr xN|dN, 16 bytes of sp writeback
    and w2, w1, #0xFBFFFFFF     // x and d forms differ in bit 26
    and w2, w2, #0xFFFFFFE0     // any Rt
    movz w0, #0xF81F, lsl #16
    movk w0, #0x0FE0            // str xN, [sp, #-16]!
    cmp w2, w0
    b.eq .Lpl_push
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E0            // ldr xN, [sp], #16
    cmp w2, w0
    b.ne 3f
    add x24, x24, #1
    b .Lpl_scan
3:
    // calls, indirect branches and traps do not keep scratch registers
    lsr w2, w1, #26
    cmp w2, #0x25               // bl
    b.eq .Lpl_stack
    lsr w2, w1, #25
    cmp w2, #0x6B               // br / blr / ret
    b.eq .Lpl_stack
    lsr w2, w1, #24
    cmp w2, #0xD4               // svc / brk / hlt
    b.eq .Lpl_stack
    lsr w2, w1, #16
    cmp w2, #AOT_CALL           // AOT placeholder of a runtime call
    b.eq .Lpl_stack
    // scratch registers claimed by operators nested in the range
    movz w0, #0xAA00, lsl #16
    movk w0, #0x03EC            // mov x12, x0
    sub w2, w1, w0
    cmp w2, #3
    b.hi 4f
    mov w0, #1
    lsl w0, w0, w2
    orr w25, w25, w0
    b .Lpl_scan
4:
    movz w0, #0x1E60, lsl #16
    movk w0, #0x4010            // fmov d16, d0
    sub w2, w1, w0
    cmp w2, #3
    b.hi 5f
    mov w0, #16
    lsl w0, w0, w2
    orr w25, w25, w0
    b .Lpl_scan
5:
    // any other use of sp must stay inside the slots pushed in the range
    tbz w1, #27, 6f             // load/store class: bit 27 set, bit 25 clear
    tbnz w1, #25, 6f
    ubfx w2, w1, #5, #5
    cmp w2, #31
    b.ne .Lpl_scan              // base is not sp
    lsr w2, w1, #24
    and w2, w2, #0xFFFFFFFB
    cmp w2, #0xF9               // ldr|str x|d, [sp, #pimm]
    b.ne .Lpl_stack
    ubfx w2, w1, #10, #12       // pimm / 8
    cmp x2, x24, lsl #1
    b.hs .Lpl_stack             // reaches the lhs slot or beyond
    b .Lpl_scan
6:
    ubfx w2, w1, #24, #5
    cmp w2, #0x11               // add/sub immediate
    b.ne 7f
    ubfx w2, w1, #5, #5
    cmp w2, #31                 // Rn = sp
    b.eq .Lpl_stack
    tbnz w1, #29, .Lpl_scan     // flag-setting form: Rd 31 is xzr
    and w2, w1, #31
    cmp w2, #31                 // Rd = sp
    b.eq .Lpl_stack
    b .Lpl_scan
7:
    cmp w2, #0x0B               // add/sub register
    b.ne 8f
    tbz w1, #21, .Lpl_scan      // shifted form: 31 is xzr
    ubfx w2, w1, #5, #5
    cmp w2, #31
    b.eq .Lpl_stack
    and w2, w1, #31
    cmp w2, #31
    b.eq .Lpl_stack
    b .Lpl_scan
8:
    ubfx w2, w1, #23, #6
    cmp w2, #0x24               // logical immediate: and/orr/eor may write sp
    b.ne .Lpl_scan
    and w2, w1, #31
    cmp w2, #31
    b.ne .Lpl_scan
    ubfx w2, w1, #29, #2
    cmp w2, #3                  // ands: Rd 31 is xzr
    b.eq .Lpl_scan
    b .Lpl_stack
.Lpl_push:
    cbz x24, 9f
    sub x24, x24, #1
    b .Lpl_scan
9:
    // the matching push: it must have saved the register this reload expects
    movz w0, #0xF81F, lsl #16
    movk w0, #0x0FE0            // str x0, [sp, #-16]!
    cbz w20, 10f
    movz w0, #0xFC1F, lsl #16
    movk w0, #0x0FE0            // str d0, [sp, #-16]!
10:
    cmp w1, w0
    b.ne .Lpl_stack
    cbnz w20, .Lpl_fp
    and w0, w25, #0xF
    cmp w0, #0xF
    b.eq .Lpl_stack             // x12..x15 all taken
    mvn w0, w0
    rbit w0, w0
    clz w0, w0
    add w0, w0, #12             // lowest free scratch register
    movz w1, #0xAA00, lsl #16
    movk w1, #0x03E0
    orr w2, w1, w0              // mov xT, x0
    str w2, [x23, x3, lsl #2]
    orr w0, w1, w0, lsl #16
    orr w0, w0, #1              // mov x1, xT
    b .Lpl_emit
.Lpl_fp:
    ubfx w0, w25, #4, #4
    cmp w0, #0xF
    b.eq .Lpl_stack             // d16..d19 all taken
    mvn w0, w0
    rbit w0, w0
    clz w0, w0
    add w0, w0, #16
    movz w1, #0x1E60, lsl #16
    movk w1, #0x4000
    orr w2, w1, w0              // fmov dT, d0
    str w2, [x23, x3, lsl #2]
    orr w0, w1, w0, lsl #5
    orr w0, w0, w20             // fmov d1|d2, dT
    b .Lpl_emit
.Lpl_stack:
    movz w0, #0xF841, lsl #16
    movk w0, #0x07E1            // ldr x1, [sp], #16
    cbz w20, .Lpl_emit
    movz w0, #0xFC41, lsl #16
    movk w0, #0x07E0
    orr w0, w0, w20             // ldr d1|d2, [sp], #16
.Lpl_emit:
    ldp x20, x21, [sp, #16]
    ldp x22, x23, [sp, #32]
    ldp x24, x25, [sp, #48]
    ldp x29, x30, [sp], #64
    b .Lemit

// Emit cbz x0, #0 OR fuse preceding `cset x0, cond` into `b.<inv_cond> #0`.
// Returns x0 = word index to patch with .Lpatch_word(..., w2=1).
.Lemit_cbz_or_fuse_cset:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    bl .Lcur_word
    mov x20, x0
    ldr x1, [x19, #COMP_IS_FN]
    cbnz x1, 1f
    cbz x20, 2f
    ldr x2, [x19, #COMP_BR_TARGET_MAIN]
    cmp x20, x2
    b.eq 2f
    b 3f
1:
    mov x1, #FN_REGION_START_WORD
    cmp x20, x1
    b.ls 2f
    ldr x2, [x19, #COMP_BR_TARGET_FN]
    cmp x20, x2
    b.eq 2f
3:
    sub x1, x20, #1
    ldr x2, [x19, #COMP_CODE]
    ldr w3, [x2, x1, lsl #2]
    movz w4, #0xFFFF, lsl #16
    movk w4, #0x0FFF
    and w4, w3, w4
    movz w5, #0x9A9F, lsl #16
    movk w5, #0x07E0
    cmp w4, w5
    b.ne 2f
    ubfx w3, w3, #12, #4
    movz w4, #0x5400, lsl #16
    orr w4, w4, w3              // b.<inv_cond> #0
    str w4, [x2, x1, lsl #2]
    mov x0, x1
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
2:
    EMIT 0xB4000000             // cbz x0, #0
    mov x0, x20
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Emit `mov x1, x0` OR rewrite preceding `mov x0, xR` into `mov x1, xR`.
.Lemit_mov_x1_x0:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Lcur_word
    ldr x1, [x19, #COMP_IS_FN]
    cbnz x1, 1f
    cbz x0, 2f
    ldr x2, [x19, #COMP_BR_TARGET_MAIN]
    cmp x0, x2
    b.eq 2f
    b 3f
1:
    mov x1, #FN_REGION_START_WORD
    cmp x0, x1
    b.ls 2f
    ldr x2, [x19, #COMP_BR_TARGET_FN]
    cmp x0, x2
    b.eq 2f
3:
    sub x1, x0, #1
    ldr x2, [x19, #COMP_CODE]
    ldr w3, [x2, x1, lsl #2]
    movz w4, #0xFFE0, lsl #16
    movk w4, #0xFFFF
    and w4, w3, w4
    movz w5, #0xAA00, lsl #16
    movk w5, #0x03E0
    cmp w4, w5
    b.ne 2f
    orr w3, w3, #1              // mov x1, xR
    str w3, [x2, x1, lsl #2]
    ldp x29, x30, [sp], #16
    ret
2:
    EMIT 0xAA0003E1             // mov x1, x0
    ldp x29, x30, [sp], #16
    ret

// Shared base JIT prologue: stp x29,x30,[sp,#-80]!; mov x29,sp; stp x19..x26
.Lemit_base_prologue:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    EMIT 0xA9BB7BFD             // stp x29, x30, [sp, #-80]!
    EMIT 0x910003FD             // mov x29, sp
    EMIT 0xA90153F3             // stp x19, x20, [sp, #16]
    EMIT 0xA9025BF5             // stp x21, x22, [sp, #32]
    EMIT 0xA90363F7             // stp x23, x24, [sp, #48]
    EMIT 0xA9046BF9             // stp x25, x26, [sp, #64]
    ldp x29, x30, [sp], #16
    ret

// Shared base JIT epilogue: mov sp,x29; ldp x19..x26; ldp x29,x30,[sp],#80; ret
.Lemit_base_epilogue:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    EMIT 0x910003BF             // mov sp, x29
    EMIT 0xA94153F3             // ldp x19, x20, [sp, #16]
    EMIT 0xA9425BF5             // ldp x21, x22, [sp, #32]
    EMIT 0xA94363F7             // ldp x23, x24, [sp, #48]
    EMIT 0xA9446BF9             // ldp x25, x26, [sp, #64]
    EMIT 0xA8C57BFD             // ldp x29, x30, [sp], #80
    EMIT 0xD65F03C0
    ldp x29, x30, [sp], #16
    ret
