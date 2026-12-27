// The operator % of floats: the remainder of the division rounded towards zero, exact, with the sign of the first number.
// The old unit for floats has an instruction for it; every number of 32 and 64 bits and every remainder fits its registers.
#include "rt.inc"

// fmod(x, y), fmodf(x, y): not a number when x is infinite or y is zero
.macro REMAINDER name, word, move
NAMED \name
    sub rsp, 24
    \move [rsp + 8], xmm1
    fld \word ptr [rsp + 8]
    \move [rsp + 8], xmm0
    fld \word ptr [rsp + 8]
1:  fprem                               // up to 63 bits of the quotient at once
    fnstsw ax
    test ah, 4                          // C2: it is not finished
    jnz 1b
    fstp st(1)
    fstp \word ptr [rsp + 8]
    \move xmm0, [rsp + 8]
    add rsp, 24
    ret
.endm

REMAINDER fmod, qword, vmovsd
REMAINDER fmodf, dword, vmovss
