// =========================================================================
// Floating-point compound assignment
// =========================================================================
// d0 = d1 op d0. Shared by the three assignment targets.
.Lemit_float_compound:
    cmp w21, #TOK_PLUS_EQ
    b.ne 5f
    movz w0, #0x1E60, lsl #16
    movk w0, #0x2820
    b 8f
5:
    cmp w21, #TOK_MINUS_EQ
    b.ne 6f
    movz w0, #0x1E60, lsl #16
    movk w0, #0x3820
    b 8f
6:
    cmp w21, #TOK_STAR_EQ
    b.ne 7f
    movz w0, #0x1E60, lsl #16
    movk w0, #0x0820
    b 8f
7:
    cmp w21, #TOK_SLASH_EQ
    b.ne 9f
    movz w0, #0x1E60, lsl #16
    movk w0, #0x1820
8:
    b .Lemit
9:
    RUSH_ERR ERR_TYPE_MISMATCH
    ret
