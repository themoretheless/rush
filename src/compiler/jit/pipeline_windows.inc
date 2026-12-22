// Window adapters run once before the scalar stages. They share the
// source operand's unused high word and one additional environment cell.
#define PIPE_WINDOW          3184   // 0 ordinary, 1..4 zip element kind, 5 batch
#define PIPE_ZIP_NAME        3192   // second parameter token
#define PIPE_BATCH           5
#define PIPE_VIEW_MARK       8      // slot 0 LOC_MUT_OFF bit 3, bits 4..6 = kind

.section __TEXT,__cstring,cstring_literals
.Ls_pipe_zip:   .asciz "zip"
.Ls_pipe_batch: .asciz "batch"
.section __TEXT,__text,regular,pure_instructions
.p2align 2

// Map a typed buffer to the source kind shared by buf_iter and zip.
.Lpipe_buffer_kind:
    bic w0, w0, #TY_CONST
    cmp w0, #TY_F32_BUF
    b.eq 1f
    sub w0, w0, #TY_I64_BUF
    cmp w0, #(TY_U8_BUF - TY_I64_BUF)
    csinc w0, wzr, w0, hi
    ret
1:  mov w0, #4
    ret

// Only a leading adapter on a contiguous buffer is valid. The mandatory
// map consumes its parameters before any regular stage may see the result.
.Lpipe_window_begin:
    mov w0, #1
    bl .Lpeek_at
    cbz x0, .Lpipe_stage_loop
    ldr w1, [x0, #TOK_KIND_OFF]
    cmp w1, #TOK_IDENT
    b.ne .Lpipe_stage_loop
    mov x23, x0
    adrp x1, .Ls_pipe_zip@PAGE
    add x1, x1, .Ls_pipe_zip@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbnz w0, 1f
    mov x0, x23
    adrp x1, .Ls_pipe_batch@PAGE
    add x1, x1, .Ls_pipe_batch@PAGEOFF
    mov w2, #5
    bl .Ltok_eq
    cbz w0, .Lpipe_stage_loop
    mov w23, #PIPE_BATCH
    b 2f
1:  mov w23, #0
2:  mov w0, #TOK_PIPE
    bl .Lexpect
    cbnz w0, .Lpipe_err
    bl .Ladvance                // zip or batch
    mov w0, #TOK_LPAREN
    bl .Lexpect
    cbnz w0, .Lpipe_err
    bl .Lpipe_arg
    cbnz w23, 3f
    bl .Lpipe_buffer_kind
    cbz w0, .Lpipe_type_err
    mov w23, w0
    EMIT 0xF94003E1             // ldr x1, [sp] (source length)
    EMIT 0xA9400800             // ldp x0, x2, [x0] (other.data, other.len)
    EMIT 0xEB01005F             // cmp x2, x1
    EMIT 0x9A813041             // csel x1, x2, x1, lo
    b 4f
3:  cbnz w0, .Lpipe_type_err
    // len and a positive width fit in signed 63 bits. Their sum minus
    // one fits in u64. UDIV by zero yields zero groups on AArch64.
    EMIT 0xF100001F             // cmp x0, #0
    EMIT 0x9A9FC000             // csel x0, x0, xzr, gt
    EMIT 0xF94003E1             // ldr x1, [sp] (source length)
    EMIT 0xD1000402             // sub x2, x0, #1
    EMIT 0x8B020021             // add x1, x1, x2
    EMIT 0x9AC00821             // udiv x1, x1, x0
4:  str w23, [sp, #PIPE_WINDOW]
    EMIT 0xF90017E0             // str x0, [sp, #40] (other.data or width)
    EMIT 0xF90003E1             // str x1, [sp] (exclusive end)
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lpipe_err
    mov w0, #TOK_PIPE
    bl .Lexpect
    cbnz w0, .Lpipe_err
    bl .Lcur_tok
    adrp x1, .Ls_map@PAGE
    add x1, x1, .Ls_map@PAGEOFF
    mov w2, #3
    bl .Ltok_eq
    cbz w0, .Lpipe_err
    mov w0, #TOK_IDENT
    bl .Lexpect
    cbnz w0, .Lpipe_err
    mov w0, #TOK_LPAREN
    bl .Lexpect
    cbnz w0, .Lpipe_err
    mov w24, #1                 // STG_MAP
    cmp w23, #PIPE_BATCH
    b.eq .Lpipe_capture_lambda
    mov w0, #TOK_LPAREN
    bl .Lexpect
    cbnz w0, .Lpipe_err
    bl .Lcur_tok
    mov x25, x0
    mov w0, #TOK_IDENT
    bl .Lexpect
    cbnz w0, .Lpipe_err
    mov w0, #TOK_COMMA
    bl .Lexpect
    cbnz w0, .Lpipe_err
    bl .Lcur_tok
    str x0, [sp, #PIPE_ZIP_NAME]
    ldr x1, [x25, #TOK_PTR_OFF]
    ldr w2, [x25, #TOK_LEN_OFF]
    bl .Ltok_eq
    cbnz w0, .Lpipe_err
    mov w0, #TOK_IDENT
    bl .Lexpect
    cbnz w0, .Lpipe_err
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cbnz w0, .Lpipe_err
    b .Lpipe_lambda_arrow

// No descriptor is handed to user code. Store only the length in slot
// zero. The data pointer lives in anonymous slot two and has no name.
.Lpipe_batch_item:
    EMIT 0xA9402A89             // ldp x9, x10, [x20] (source, width)
    EMIT 0xA940312B             // ldp x11, x12, [x9] (data, length)
    EMIT 0x9B0A7EAD             // mul x13, x21, x10 (offset)
    EMIT 0xCB0D018C             // sub x12, x12, x13
    EMIT 0xEB0A019F             // cmp x12, x10
    EMIT 0x9A8A318C             // csel x12, x12, x10, lo
    EMIT 0xF81F83AC             // stur x12, [x29, #-8]
    ldr w0, [sp, #240]
    cmp w0, #3
    b.eq 1f
    b.hi 2f
    EMIT 0x8B0D0D6B             // add x11, x11, x13, lsl #3
    b 3f
1:  EMIT 0x8B0D016B             // add x11, x11, x13
    b 3f
2:  EMIT 0x8B0D096B             // add x11, x11, x13, lsl #2
3:  EMIT 0xF81E83AB             // stur x11, [x29, #-24]
    mov w27, #TY_INT
    b .Lpipe_item_ready

// Only the active chunk may read a batch. Marking it unavailable to
// ordinary lookup also prevents aliases, writes and closure capture.
.Lpipe_view_kind:
    ldr x2, [x19, #COMP_SCOPE_N]
    cmp x2, #3
    b.lo 1f
    ldr x1, [x19, #COMP_SCOPE_PTR]
    ldr w3, [x1, #LOC_MUT_OFF]
    tbz w3, #3, 1f
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Lcur_tok
    ldr w1, [x0, #TOK_KIND_OFF]
    cmp w1, #TOK_IDENT
    b.ne 2f
    ldr x1, [x19, #COMP_SCOPE_PTR]
    mov x2, #1
    bl .Lfind_local_in
    cbz x0, 2f
    ldr w0, [x0, #LOC_MUT_OFF]
    ubfx w0, w0, #4, #3
    ldp x29, x30, [sp], #16
    ret
2:  ldp x29, x30, [sp], #16
1:  mov w0, #0
    ret

// Entry from .Lp_ident_bracket, in the primary parser's frame. A batch
// index must be a scalar. Its unsigned check also excludes negatives.
.Lpipe_view_index:
    mov w21, w0
    bl .Ladvance
    bl .Ladvance
    bl .Lparse_expr
    cbnz w0, .Lp_undef_reject
    mov w0, #TOK_RBRACKET
    bl .Lexpect
    cbnz w0, .Lp_undef_parsed
    EMIT 0xAA0003E2             // mov x2, x0
    EMIT 0xF85E83A1             // ldur x1, [x29, #-24]
    EMIT 0xF85F83A3             // ldur x3, [x29, #-8]
    EMIT 0xEB03005F             // cmp x2, x3
    cmp w21, #2
    b.eq 3f
    cmp w21, #4
    b.eq 4f
    EMIT 0xD2800000             // mov x0, #0
    EMIT 0x54000042             // b.hs +8
    cmp w21, #3
    b.eq 1f
    EMIT 0xF8627820             // ldr x0, [x1, x2, lsl #3]
    b 2f
1:  EMIT 0x38626820             // ldrb w0, [x1, x2]
2:  mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
3:  EMIT 0x9E6703E0             // fmov d0, xzr
    EMIT 0x54000042             // b.hs +8
    EMIT 0xFC627820             // ldr d0, [x1, x2, lsl #3]
    b 5f
4:  EMIT 0x9E6703E0             // fmov d0, xzr
    EMIT 0x54000062             // b.hs +12
    EMIT 0xBC627820             // ldr s0, [x1, x2, lsl #2]
    EMIT 0x1E22C000             // fcvt d0, s0
5:  mov w0, #TY_FLOAT
    mov w1, #0
    b .Lp_done

// w0 = buffer kind, w1 = destination local (0 or 2), x27 = result type.
// Both zip operands and ordinary sources use the same typed load.
.Lpipe_load_buffer:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp w0, w1, [sp, #16]
    cmp w0, #3
    b.eq 1f
    b.hi 2f
    EMIT 0xF8757920             // ldr x0, [x9, x21, lsl #3]
    b 3f
1:  EMIT 0x38756920             // ldrb w0, [x9, x21]
    b 3f
2:  EMIT 0xBC757920             // ldr s0, [x9, x21, lsl #2]
    EMIT 0x1E22C000             // fcvt d0, s0
3:  ldp w0, w1, [sp, #16]
    cmp w0, #2
    ccmp w0, #4, #4, ne
    cset w27, eq
    cmp w0, #4
    movz w0, #0xF81F, lsl #16
    movz w2, #0xFC1F, lsl #16
    csel w0, w2, w0, eq
    movk w0, #0x83A0
    sub w0, w0, w1, lsl #15     // stur x0/d0, [x29, #-8*(slot+1)]
    ldp x29, x30, [sp], #32
    b .Lemit
