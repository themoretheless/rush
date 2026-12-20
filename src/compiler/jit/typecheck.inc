// Typecheck uncalled concrete user-defined free functions (all params explicitly typed, non-generic, non-method, non-lambda).
// Preserves main's runtime/group/io classification and compiler cursor.
.Lcheck_uncalled_fns:
    stp x29, x30, [sp, #-144]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
    stp x26, x27, [sp, #64]
    str x28, [sp, #80]

    // Save compiler flags/state so uncalled fn checks cannot alter main's EXEC mode or io gate.
    ldr x9, [x19, #COMP_USES_RUNTIME]
    ldr x10, [x19, #COMP_NEEDS_GROUP]
    stp x9, x10, [sp, #96]
    ldr x9, [x19, #COMP_ALLOW_IO]
    ldr x10, [x19, #COMP_POS]
    stp x9, x10, [sp, #112]
    ldr x9, [x19, #COMP_TENV_PTR]
    ldr x10, [x19, #COMP_TENV_N]
    stp x9, x10, [sp, #128]

    mov x9, #1
    str x9, [x19, #COMP_ALLOW_IO]
    str xzr, [x19, #COMP_TENV_PTR]
    str xzr, [x19, #COMP_TENV_N]

    ldr x20, [x19, #COMP_NFNS]
    mov x21, #0                 // fn_idx
    ldr x28, [x19, #COMP_USER_TOK]
.Lcuf_loop:
    cmp x21, x20
    b.hs .Lcuf_done
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lcuf_done

    add x22, x19, #COMP_FNS_OFF
    add x22, x22, x21, lsl #6   // FnDef*

    // Skip embedded stdlib functions.
    ldr x9, [x22, #FNDEF_TOK_OFF]
    cmp x9, x28
    b.lo .Lcuf_next
    // Skip already-specialized functions.
    ldr w10, [x22, #FNDEF_HEAD_OFF]
    cbnz w10, .Lcuf_next
    // Skip generic functions.
    ldr w10, [x22, #FNDEF_NTPARAMS_OFF]
    cbnz w10, .Lcuf_next
    // Skip impl methods.
    ldr w10, [x22, #FNDEF_RECV_SID_OFF]
    cbnz w10, .Lcuf_next
    // Skip anonymous/lambda FnDefs (zero name hash; FNDEF_ASYNC_OFF bit 1 is also FNDEF_PUB_BIT).
    ldr x10, [x22, #FNDEF_HASH_OFF]
    cbz x10, .Lcuf_next

    // Position at '(' right after function name.
    add x9, x9, #1
    str x9, [x19, #COMP_POS]
    mov w0, #TOK_LPAREN
    bl .Lmatch
    cbz w0, .Lcuf_next

    mov x23, #0                 // arg_lo (params 0..3)
    mov x24, #0                 // arg_hi (params 4..7)
    mov w25, #0                 // param_idx
.Lcuf_param:
    bl .Lpeek_kind
    cmp w0, #TOK_RPAREN
    b.eq .Lcuf_check
    cbz w0, .Lcuf_next
    mov w0, #TOK_KW_MUT
    bl .Lmatch
    bl .Lpeek_kind
    cmp w0, #TOK_IDENT
    b.ne .Lcuf_next
    bl .Ladvance
    mov w0, #TOK_COLON
    bl .Lmatch
    cbz w0, .Lcuf_next          // untyped param -> skip polymorphic fn
    cmp w25, #8
    b.hs .Lcuf_next
    bl .Lparse_type
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lcuf_done
    and w26, w0, #0xFFFF
    and w27, w25, #3
    lsl w27, w27, #4
    lsl x9, x26, x27
    tbnz w25, #2, 1f
    orr x23, x23, x9
    b 2f
1:
    orr x24, x24, x9
2:
    mov w0, #TOK_EQ
    bl .Lmatch
    cbz w0, 3f
    bl .Lskip_default_expr
3:
    add w25, w25, #1
    mov w0, #TOK_COMMA
    bl .Lmatch
    b .Lcuf_param

.Lcuf_check:
    mov x0, x21
    mov x1, x23
    mov x2, x24
    bl .Lget_or_compile_spec
    ldr x9, [x19, #COMP_ERR]
    cbnz x9, .Lcuf_done
.Lcuf_next:
    add x21, x21, #1
    b .Lcuf_loop

.Lcuf_done:
    ldp x9, x10, [sp, #128]
    str x9, [x19, #COMP_TENV_PTR]
    str x10, [x19, #COMP_TENV_N]
    ldp x9, x10, [sp, #112]
    str x9, [x19, #COMP_ALLOW_IO]
    str x10, [x19, #COMP_POS]
    ldp x9, x10, [sp, #96]
    str x9, [x19, #COMP_USES_RUNTIME]
    str x10, [x19, #COMP_NEEDS_GROUP]

    ldr x28, [sp, #80]
    ldp x26, x27, [sp, #64]
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #144
    ret
