// Compile arithmetic for math.Vec2/3/4. These are still ordinary reference
// structs, so never mutate an operand or read a fourth lane from a Vec3.
// Use exactly the same allocator for literals, expressions and sessions.
.Lemit_struct_alloc:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov w1, w0
    mov w0, #0
    bl .Lemit_mov64
    ldr x1, [x19, #COMP_SESSION]
    cbz x1, 1f
    adrp x0, _rush_region_struct_alloc@GOTPAGE
    ldr x0, [x0, _rush_region_struct_alloc@GOTPAGEOFF]
    b 2f
1:
    adrp x0, _rush_jit_struct_alloc@GOTPAGE
    ldr x0, [x0, _rush_jit_struct_alloc@GOTPAGEOFF]
2:
    ldp x29, x30, [sp], #16
    b .Lemit_local_call

// Use the assembler to encode the instructions, including the scalar tail.
// Binary operands are spilled before allocation, in evaluation order.
.macro VEC_EMIT
    adr x9, Lvo_$0
    ldr w0, [x9]
    bl .Lemit
.endm
Lvo_x1:     ldr x1, [sp], #16
Lvo_x2:     ldr x2, [sp], #16
Lvo_int:    scvtf d1, x2
Lvo_float:  fmov d1, x2
Lvo_dup:    dup v1.2d, v1.d[0]
Lvo_a:      ldr q0, [x1]
Lvo_b:      ldr q1, [x2]
Lvo_out:    str q0, [x0]
Lvo_azw:    ldr q0, [x1, #16]
Lvo_bzw:    ldr q1, [x2, #16]
Lvo_zw:     str q0, [x0, #16]
Lvo_az:     ldr d0, [x1, #16]
Lvo_bz:     ldr d1, [x2, #16]
Lvo_z:      str d0, [x0, #16]
Lvo_pair:
    fadd v0.2d, v0.2d, v1.2d
    fsub v0.2d, v0.2d, v1.2d
    fmul v0.2d, v0.2d, v1.2d
    fdiv v0.2d, v0.2d, v1.2d
    fneg v0.2d, v0.2d
Lvo_tail:
    fadd d0, d0, d1
    fsub d0, d0, d1
    fmul d0, d0, d1
    fdiv d0, d0, d1
    fneg d0, d0

// w0 = add/sub/mul/div/mod/neg, w20 = lhs type, w21 = rhs type.
// Reject the remaining nonnumeric combinations instead of doing integer
// pointer arithmetic. Call only when the math prelude has been loaded.
.Lvector_op:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x22, x23, [sp, #16]
    stp x24, x25, [sp, #32]
    mov w22, w0
    bic w20, w20, #TY_CONST
    bic w21, w21, #TY_CONST
    mov w24, w20
    mov w25, w21
    cmp w22, #5
    b.eq .Lvo_validate
    cmp w22, #2
    b.hs .Lvo_scale
    cmp w20, w21
    b.ne .Lvo_bad
    b .Lvo_validate
.Lvo_scale:
    cmp w22, #3
    b.hi .Lvo_bad
    cmp w21, #TY_FLOAT
    b.ls .Lvo_validate
    cmp w22, #2
    b.ne .Lvo_bad
    cmp w20, #TY_FLOAT
    b.hi .Lvo_bad
    mov w24, w21
    mov w25, w20
.Lvo_validate:
    mov w0, w24
    bl .Lvector_width
    cbz w0, .Lvo_bad
    mov w23, w0
    cmp w22, #5
    csel w0, w20, w21, eq
    bl .Lemit_push
    mov w0, w23
    bl .Lemit_struct_alloc
    cmp w22, #5
    b.ne 1f
    mov w22, #4
    VEC_EMIT x1
    b .Lvo_xy
1:
    cmp w20, #TY_FLOAT
    b.hi 2f
    VEC_EMIT x1
    VEC_EMIT x2
    b 3f
2:
    VEC_EMIT x2
    VEC_EMIT x1
    cmp w22, #2
    b.lo .Lvo_xy
3:
    cbnz w25, 4f
    VEC_EMIT int
    b 5f
4:
    VEC_EMIT float
5:
    VEC_EMIT dup
.Lvo_xy:
    VEC_EMIT a
    cmp w22, #2
    b.hs 1f
    VEC_EMIT b
1:
    adr x9, Lvo_pair
    ldr w0, [x9, x22, lsl #2]
    bl .Lemit
    VEC_EMIT out
    cmp w23, #3
    b.lo .Lvo_done
    b.eq .Lvo_z
    VEC_EMIT azw
    cmp w22, #2
    b.hs 2f
    VEC_EMIT bzw
2:
    adr x9, Lvo_pair
    ldr w0, [x9, x22, lsl #2]
    bl .Lemit
    VEC_EMIT zw
    b .Lvo_done
.Lvo_z:
    VEC_EMIT az
    cmp w22, #2
    b.hs 3f
    VEC_EMIT bz
3:
    adr x9, Lvo_tail
    ldr w0, [x9, x22, lsl #2]
    bl .Lemit
    VEC_EMIT z
    b .Lvo_done
.Lvo_bad:
    RUSH_REJECT
    mov w24, #TY_INT
.Lvo_done:
    mov w0, w24
    mov w1, #0
    ldp x24, x25, [sp, #32]
    ldp x22, x23, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Called only with the math prelude loaded. w0 = type -> width or zero.
.Lvector_width:
    sub w9, w0, #TY_STRUCT_BASE
    ldr x10, [x19, #COMP_NSTRUCTS]
    cmp x9, x10
    b.hs .Lvo_none
    add x10, x19, #COMP_STRUCTS_OFF
    add x10, x10, x9, lsl #11
    ldr w9, [x10, #SDEF_GEN_ID_OFF]
    cbnz w9, .Lvo_none
    ldr w9, [x10, #SDEF_LEN_OFF]
    cmp w9, #4
    b.ne .Lvo_none
    ldr x9, [x10, #SDEF_PTR_OFF]
    ldr w9, [x9]
    movz w11, #0x6556
    movk w11, #0x3263, lsl #16  // "Vec2"
    sub w9, w9, w11
    tst w9, #0xffffff
    b.ne .Lvo_none
    lsr w9, w9, #24
    cmp w9, #2
    b.hi .Lvo_none
    add w0, w9, #2
    ldr w9, [x10, #SDEF_NFIELDS_OFF]
    cmp w0, w9
    b.ne .Lvo_none
    ret
.Lvo_none:
    mov w0, #0
    ret
