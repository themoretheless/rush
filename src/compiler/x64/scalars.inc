// Scalar values travel in general registers as raw bits. A negative type
// distinguishes binary64 from integers (-1) and structure indices (>= 0).
#define XG_F64 -2

.section __TEXT,__cstring,cstring_literals
.Lxf_left:   .asciz "    movq %rcx, %xmm0\n"
.Lxf_right:  .asciz "    movq %rax, %xmm1\n"
.Lxi_left:   .asciz "    cvtsi2sdq %rcx, %xmm0\n"
.Lxi_right:  .asciz "    cvtsi2sdq %rax, %xmm1\n"
.Lxf_neg:    .asciz "    btcq $63, %rax\n"
.Lxf_add:    .asciz "    addsd %xmm1, %xmm0\n"
.Lxf_sub:    .asciz "    subsd %xmm1, %xmm0\n"
.Lxf_mul:    .asciz "    mulsd %xmm1, %xmm0\n"
.Lxf_div:    .asciz "    divsd %xmm1, %xmm0\n"
.Lxf_bits:   .asciz "    movq %xmm0, %rax\n"
.Lxf_return: .asciz "    movq %rax, %xmm0\n"
.Lxf_cmp:    .asciz "    ucomisd %xmm1, %xmm0\n"
.Lxf_eq:     .asciz "    sete %al\n    setnp %cl\n    andb %cl, %al\n"
.Lxf_ne:     .asciz "    setne %al\n    setp %cl\n    orb %cl, %al\n"
.Lxf_lt:     .asciz "    setb %al\n    setnp %cl\n    andb %cl, %al\n"
.Lxf_le:     .asciz "    setbe %al\n    setnp %cl\n    andb %cl, %al\n"
.Lxf_gt:     .asciz "    seta %al\n"
.Lxf_ge:     .asciz "    setae %al\n"
.Lxf_bool:   .asciz "    movzbq %al, %rax\n"
.Lxf_kind:   .asciz ".const\n.globl _rush_entry_is_float\n_rush_entry_is_float: .byte 1\n.text\n"
.Lxi_kind:   .asciz ".const\n.globl _rush_entry_is_float\n_rush_entry_is_float: .byte 0\n.text\n"
.text
.p2align 2
.macro x64_text
    adrp x0, $0@PAGE
    add x0, x0, $0@PAGEOFF
    bl .Lx_puts
.endm

// w20 = operator, x21 = left type, LAST_SID = right type.
// Returns 0 to use the existing integer path, 1 if handled here.
.Lx_scalar_pair:
    ldr x9, [x19, #XG_LAST_SID]
    cmp x9, #XG_F64
    b.eq .Lxf_emit
    cmp x21, #XG_F64
    b.eq .Lxf_emit
    mov w0, #0
    ret
.Lxf_emit:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    cmp x21, #0
    b.ge .Lxf_error
    cmp x9, #0
    b.ge .Lxf_error
    cmp x21, #XG_F64
    b.ne 1f
    x64_text .Lxf_left
    b 2f
1:
    x64_text .Lxi_left
2:
    ldr x9, [x19, #XG_LAST_SID]
    cmp x9, #XG_F64
    b.ne 3f
    x64_text .Lxf_right
    b 4f
3:
    x64_text .Lxi_right
4:
    cmp w20, #TOK_EQEQ
    b.hs .Lxf_compare
    cmp w20, #TOK_PLUS
    b.ne 5f
    x64_text .Lxf_add
    b .Lxf_pack
5:
    cmp w20, #TOK_MINUS
    b.ne 6f
    x64_text .Lxf_sub
    b .Lxf_pack
6:
    cmp w20, #TOK_STAR
    b.ne 7f
    x64_text .Lxf_mul
    b .Lxf_pack
7:
    cmp w20, #TOK_SLASH
    b.ne .Lxf_error
    x64_text .Lxf_div
.Lxf_pack:
    x64_text .Lxf_bits
    mov x9, #XG_F64
    b .Lxf_done
.Lxf_compare:
    x64_text .Lxf_cmp
    cmp w20, #TOK_EQEQ
    b.ne 1f
    x64_text .Lxf_eq
    b .Lxf_widen
1:
    cmp w20, #TOK_NEQ
    b.ne 2f
    x64_text .Lxf_ne
    b .Lxf_widen
2:
    cmp w20, #TOK_LT
    b.ne 3f
    x64_text .Lxf_lt
    b .Lxf_widen
3:
    cmp w20, #TOK_LE
    b.ne 4f
    x64_text .Lxf_le
    b .Lxf_widen
4:
    cmp w20, #TOK_GT
    b.ne 5f
    x64_text .Lxf_gt
    b .Lxf_widen
5:
    cmp w20, #TOK_GE
    b.ne .Lxf_error
    x64_text .Lxf_ge
.Lxf_widen:
    x64_text .Lxf_bool
    mov x9, #-1
.Lxf_done:
    str x9, [x19, #XG_LAST_SID]
    mov w0, #1
    ldp x29, x30, [sp], #16
    ret
.Lxf_error:
    mov x9, #1
    str x9, [x19, #XG_ERR]
    mov x9, #-1
    b .Lxf_done

.section __TEXT,__cstring,cstring_literals
.Lxf_name: .asciz "float"
.Lxf_cast: .asciz "    cvtsi2sdq %rax, %xmm0\n    movq %xmm0, %rax\n"
.text
.p2align 2

// Convert the current expression when initializing or updating a float slot.
.Lx_promote_result:
    ldr x9, [x19, #XG_LAST_SID]
    cmp x9, #-1
    b.ne 1f
    mov x9, #XG_F64
    str x9, [x19, #XG_LAST_SID]
    adrp x0, .Lxf_cast@PAGE
    add x0, x0, .Lxf_cast@PAGEOFF
    b .Lx_puts
1:
    ret

// Preserve inferred argument types until the inline parameter names are bound.
.Lx_store_inline_arg:
    add x9, x19, #XG_LOCALS_OFF
    mov x10, #XG_LOC_SIZE
    madd x9, x0, x10, x9
    ldr x10, [x19, #XG_LAST_SID]
    str x10, [x9, #XG_LOC_SID]
    b .Lx_emit_store
