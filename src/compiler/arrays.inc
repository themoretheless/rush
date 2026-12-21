// Typed reference arrays use the high bit of the 16-bit specialization
// type. Primitive buffers remain packed and keep their existing ABI.
//
// A T[] of a readonly structure keeps the structures themselves: nobody can
// change one, so a copy cannot be told from the original except by `==`,
// which compares what it is given and finds two copies different. Reading
// an element gives a structure of its own, storing one copies its words.
#define ARR_MAX_WORDS           16      // larger structures stay behind a reference

// w0 = type of an element -> w0 = words it takes in the array's memory when
// stored by value, 0 when the array holds one word per element. Leaf, uses
// x9..x12.
.Larr_words:
    bic w9, w0, #TY_CONST
    mov w0, #0
    tst w9, #(TY_ARRAY | TY_TASK)
    b.ne 1f
    subs w9, w9, #TY_STRUCT_BASE
    b.lo 1f
    add x10, x19, #COMP_STRUCTS_OFF
    add x10, x10, x9, lsl #11
    ldr w11, [x10, #SDEF_IS_CONST_OFF]
    cbz w11, 1f
    ldr w11, [x10, #SDEF_IS_ENUM_OFF]
    ldr w12, [x10, #SDEF_IS_TUPLE_OFF]
    orr w11, w11, w12
    ldr w12, [x10, #SDEF_IS_RECORD_OFF]
    orr w11, w11, w12
    ldr w12, [x10, #SDEF_IS_MUTEX_OFF]
    orr w11, w11, w12
    ldr w12, [x10, #SDEF_IS_DYN_OFF]
    orr w11, w11, w12
    ldr w12, [x10, #SDEF_IS_DELEGATE_OFF]
    orr w11, w11, w12
    cbnz w11, 1f
    ldr w11, [x10, #SDEF_NFIELDS_OFF]
    cmp w11, #ARR_MAX_WORDS
    csel w0, w11, wzr, ls
1:
    ret

// Emit x<w1> = w0
.Larr_emit_count:
    mov w9, #0xD2800000         // movz
    orr w9, w9, w0, lsl #5
    orr w0, w9, w1
    b .Lemit

// Emit x<w1> = address of element x2 of the data at x1; w0 = words
.Larr_emit_address:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov w20, w1
    lsl w0, w0, #3
    mov w1, #4
    bl .Larr_emit_count
    mov w0, #0x9B040000
    movk w0, #0x0440            // madd xd, x2, x4, x1
    orr w0, w0, w20
    bl .Lemit
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Emit x0 = a structure of its own with the w0 words at x0
.Larr_emit_copy:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov w1, #1
    bl .Larr_emit_count
    adrp x0, _rush_jit_struct_copy@GOTPAGE
    ldr x0, [x0, _rush_jit_struct_copy@GOTPAGEOFF]
    bl .Lemit_local_call
    ldp x29, x30, [sp], #16
    ret

// Emit the read of element x2 (data x1, length x3): x0 = its address, out
// of range the address of the initial element. w0 = words.
.Larr_emit_read:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov w20, w0
    EMIT 0xEB03005F             // cmp x2, x3
    EMIT 0xDA9F3042             // csinv x2, x2, xzr, lo
    mov w0, w20
    mov w1, #0
    bl .Larr_emit_address
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Emit the store of the structure at x0 into element x2 of the data at x1,
// which the caller has found in range. w0 = words.
.Larr_emit_store:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    mov w20, w0
    mov w1, #5
    bl .Larr_emit_address
    mov w21, #0
1:
    mov w0, #0xF9400000
    movk w0, #0x0004            // ldr x4, [x0, #8 * field]
    orr w0, w0, w21, lsl #10
    bl .Lemit
    mov w0, #0xF9000000
    movk w0, #0x00A4            // str x4, [x5, #8 * field]
    orr w0, w0, w21, lsl #10
    bl .Lemit
    add w21, w21, #1
    cmp w21, w20
    b.lo 1b
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Z clear when '.name' follows that is not a call: the field is read where
// the element lies, and no structure has to be made for it
.Larr_field_follows:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Lcur_tok
    ldr w9, [x0, #TOK_KIND_OFF]
    ldr w10, [x0, #(TOK_SIZE + TOK_KIND_OFF)]
    ldr w11, [x0, #(2 * TOK_SIZE + TOK_KIND_OFF)]
    cmp w9, #TOK_DOT
    ccmp w10, #TOK_IDENT, #0, eq
    ccmp w11, #TOK_LPAREN, #4, eq
    ldp x29, x30, [sp], #16
    ret

.Lp_array:
    // A prepared session must not retain per-query struct references.
    ldr x9, [x19, #COMP_SESSION]
    cbnz x9, .Lp_undef
    bl .Lparse_expr
    bl .Lemit_auto_await
    cbnz w0, .Lp_undef
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lcapture_rhs_start
    stp x0, x1, [sp, #-16]!
    bl .Lparse_expr
    mov w22, w0
    ldp x0, x1, [sp], #16
    mov w2, #-1
    bl .Ltry_move_bare_ident
    mov w0, w22
    bl .Lemit_auto_await
    tst w0, #(TY_ARRAY | TY_TASK)
    b.ne .Lp_undef
    bic w9, w0, #TY_CONST
    cbz w9, 1f                  // TY_INT
    cmp w9, #TY_FLOAT
    b.eq 1f
    cmp w9, #TY_STR
    b.eq 1f
    cmp w9, #TY_RANGE
    b.eq 1f
    cmp w9, #TY_STRUCT_BASE
    b.lo .Lp_undef
1:
    orr w21, w9, #TY_ARRAY
    mov w22, w9
    mov w0, #TOK_RPAREN
    bl .Lexpect
    cmp w22, #TY_FLOAT
    b.ne 2f
    EMIT 0x9E660000             // fmov x0, d0
2:
    EMIT 0xF84107E1             // pop length to x1, x0 = initializer
    mov w0, w22
    bl .Larr_words
    cbz w0, 3f
    mov w1, #2
    bl .Larr_emit_count
    adrp x0, _rush_jit_varray_alloc@GOTPAGE
    ldr x0, [x0, _rush_jit_varray_alloc@GOTPAGEOFF]
    b 4f
3:
    adrp x0, _rush_jit_array_alloc@GOTPAGE
    ldr x0, [x0, _rush_jit_array_alloc@GOTPAGEOFF]
4:
    bl .Lemit_local_call
    mov w0, w21
    mov w1, #0
    b .Lp_done

.Lp_array_copy:
    // array_copy(dst: T[], doff: int, src: T[], soff: int, cnt: int) -> int
    bl .Lparse_expr
    bl .Lemit_auto_await
    tbz w0, #15, .Larr_undef
    tbnz w0, #13, .Larr_undef
    tbnz w0, #14, .Larr_undef
    and w21, w0, #0x7FFF
    bic w21, w21, #TY_CONST
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lparse_expr
    bl .Lemit_auto_await
    cmp w0, #TY_INT
    b.ne .Larr_undef
    mov w0, #TY_INT
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lparse_expr
    bl .Lemit_auto_await
    tbz w0, #15, .Larr_undef
    tbnz w0, #14, .Larr_undef
    and w9, w0, #0x7FFF
    bic w9, w9, #TY_CONST
    cmp w9, w21
    b.ne .Larr_undef
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lparse_expr
    bl .Lemit_auto_await
    cmp w0, #TY_INT
    b.ne .Larr_undef
    mov w0, #TY_INT
    bl .Lemit_push
    mov w0, #TOK_COMMA
    bl .Lexpect
    bl .Lparse_expr
    bl .Lemit_auto_await
    cmp w0, #TY_INT
    b.ne .Larr_undef
    mov w0, #TOK_RPAREN
    bl .Lexpect
    EMIT 0xAA0003E4             // mov x4, x0 (cnt)
    EMIT 0xF84107E3             // ldr x3, [sp], #16 (soff)
    EMIT 0xF84107E2             // ldr x2, [sp], #16 (src)
    EMIT 0xF84107E1             // ldr x1, [sp], #16 (doff)
    EMIT 0xF84107E0             // ldr x0, [sp], #16 (dst)
    mov w0, w21
    bl .Larr_words
    cbz w0, 1f
    mov w1, #5
    bl .Larr_emit_count
    adrp x0, _rush_jit_varray_copy@GOTPAGE
    ldr x0, [x0, _rush_jit_varray_copy@GOTPAGEOFF]
    b 2f
1:
    adrp x0, _rush_jit_array_copy@GOTPAGE
    ldr x0, [x0, _rush_jit_array_copy@GOTPAGEOFF]
2:
    bl .Lemit_local_call
    mov w0, #TY_INT
    mov w1, #0
    b .Lp_done
.Larr_undef:
    b .Lp_undef
