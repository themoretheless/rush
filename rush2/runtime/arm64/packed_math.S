#include "packed.inc"

// Match the Rush 1 scalar libm ABI, including signed zero and NaN handling.
.macro SCALAR name
FUNC rk_math_\name
#ifdef __ELF__
    b \name
#else
    b _\name
#endif
.endm
SCALAR sin
SCALAR cos
SCALAR tan
SCALAR asin
SCALAR acos
SCALAR atan
SCALAR atan2
SCALAR hypot
SCALAR exp
SCALAR exp2
SCALAR expm1
SCALAR log
SCALAR log2
SCALAR log10
SCALAR log1p
SCALAR pow
SCALAR fmod
SCALAR cbrt
SCALAR sinh
SCALAR cosh
SCALAR tanh
SCALAR floor
SCALAR ceil
SCALAR round
SCALAR trunc
SCALAR erf
