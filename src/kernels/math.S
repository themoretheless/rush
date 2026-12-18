// Scalar IEEE binary64 functions use Darwin's floating-point ABI. A tail
// branch preserves the caller's return address, and no runtime is started.
.text
.p2align 2
.macro RUSH_MATH
.globl _rush_math_$0
_rush_math_$0:
    b _$0
.endm
#include "math_functions.inc"
