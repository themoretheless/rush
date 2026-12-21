// Share the scalar catalog with Arm64. The compiler and both native
// backends use the same arity and Darwin symbol for each intrinsic.
.macro RUSH_MATH
    .if $1 == 1
    BUILTIN($0,Lmath_$0,0,TY_FLOAT,1,IO_NUMERIC,0,0,0,0)
    .elseif $1 == 2
    BUILTIN($0,Lmath_$0,0,TY_FLOAT,2,IO_NUMERIC,IO_NUMERIC,0,0,0)
    .else
    .error "invalid scalar arity"
    .endif
.text
Lmath_$0:
    movq %rdi,%xmm0
    .if $1 == 2
    movq %rsi,%xmm1
    .endif
    pushq %rbp
    callq _$0
    popq %rbp
    movq %xmm0,%rax
    retq
.section __DATA,__const
.endm
.section __DATA,__const
.p2align 3
.private_extern _rx_math_table
_rx_math_table:
#include "../../kernels/math_functions.inc"
    .quad 0
.text
