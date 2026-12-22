// Lexical limits apply to the original bytes, including separators.
// ARM64's conversion scratch also needs room for the final NUL.
#define LEX_FLOAT_MAX 63
#define LEX_SEPARATOR 95
#define LEX_QUOTE 34
#define LEX_ESCAPE 92
#define LEX_EXPONENT 101

// Lowercase prefix, base and shift for radix-specific accumulation.
// Decimal input has no prefix. Prefix comparison ignores ASCII case.
.macro lex_radices rule
    \rule 'x', 16, 4
    \rule 'b',  2, 1
.endm
