// The routines behind compiler/host1.r. A buffer of Rush 1 (and of the checked C
// build) is a pointer to { data, length, element size }.
.subsections_via_symbols
.text

// x0 = buffer -> address of its first element
.p2align 4
.globl _rt_ext_0001
_rt_ext_0001:
    ldr x0, [x0]
    ret

// x0 = buffer, x1 = i64_buf { address, number of elements }: exchanges them with what the buffer shows
.p2align 4
.globl _rt_ext_0101
_rt_ext_0101:
    ldr x9, [x1]
    ldp x2, x3, [x9]
    ldp x4, x5, [x0]
    stp x2, x3, [x0]
    stp x4, x5, [x9]
    ret

// x0 = i64_buf { address, 8 arguments, 3 results }
.p2align 4
.globl _rt_ext_0002
_rt_ext_0002:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    ldr x19, [x0]
    ldp x16, x0, [x19]
    ldp x1, x2, [x19, #16]
    ldp x3, x4, [x19, #32]
    ldp x5, x6, [x19, #48]
    ldr x7, [x19, #64]
    blr x16
    stp x0, x1, [x19, #72]
    str d0, [x19, #88]
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// x0 = u8_buf with a name -> address of the C function
.p2align 4
.globl _rt_ext_0003
_rt_ext_0003:
    ldr x1, [x0]
    mov x0, #-2                         // RTLD_DEFAULT
    b _dlsym

// x0 = i64_buf { to, from, bytes }
.p2align 4
.globl _rt_ext_0004
_rt_ext_0004:
    ldr x9, [x0]
    ldp x0, x1, [x9]
    ldr x2, [x9, #16]
    b _memmove

// One operation on floating point numbers given as bits, see host_float in compiler/host1.r.
// x0 = i64_buf { operation, a, b, c, address } -> bits of the result, an integer or the outcome of a comparison
.p2align 4
.globl _rt_ext_0005
_rt_ext_0005:
    ldr x9, [x0]
    ldp x10, x1, [x9]
    ldp x2, x3, [x9, #16]
    fmov d0, x1
    fmov d1, x2
    fmov d2, x3
    cmp x10, #54
    b.hi Lno_operation
    b.eq Lcall
    adr x11, Loperations
    add x11, x11, x10, lsl #3
    br x11

// Every row is two instructions. Pairs stand for f32 and f64
.macro UNARY name
    \name s0, s0
    b Lresult32
    \name d0, d0
    b Lresult64
.endm
.macro BINARY name
    \name s0, s0, s1
    b Lresult32
    \name d0, d0, d1
    b Lresult64
.endm
.macro TERNARY name
    \name s0, s0, s1, s2
    b Lresult32
    \name d0, d0, d1, d2
    b Lresult64
.endm
.macro FROM_INTEGER name, source
    \name s0, \source
    b Lresult32
    \name d0, \source
    b Lresult64
.endm
.macro TO_INTEGER name, result
    \name \result, s0
    ret
    \name \result, d0
    ret
.endm

.p2align 3
Loperations:
    BINARY fadd                         // 0, 1
    BINARY fsub
    BINARY fmul                         // 4, 5
    BINARY fdiv
    BINARY fminnm                       // 8, 9
    BINARY fmaxnm
    UNARY fneg                          // 12, 13
    UNARY fabs
    UNARY fsqrt                         // 16, 17
    UNARY frintm
    UNARY frintp                        // 20, 21
    UNARY frintz
    UNARY frintn                        // 24, 25
    TERNARY fmadd                       // a * b + c
    TERNARY fnmsub                      // 28, 29: a * b - c
    TERNARY fmsub                       // c - a * b
    FROM_INTEGER scvtf, w1              // 32, 33
    FROM_INTEGER scvtf, x1
    FROM_INTEGER ucvtf, w1              // 36, 37
    FROM_INTEGER ucvtf, x1
    TO_INTEGER fcvtzs, w0               // 40, 41
    TO_INTEGER fcvtzs, x0
    TO_INTEGER fcvtzu, w0               // 44, 45
    TO_INTEGER fcvtzu, x0
    fcvt d0, s0                         // 48
    b Lresult64
    fcvt s0, d0                         // 49
    b Lresult32
    fcmp s0, s1                         // 50
    b Lcompared
    fcmp d0, d1                         // 51
    b Lcompared
    fcvt s0, h0                         // 52
    b Lresult32
    fcvt h0, s0                         // 53
    b Lresult32

Lresult32:
    fmov w0, s0
    ret
Lresult64:
    fmov x0, d0
    ret

// 0 = equal, 1 = less, 2 = greater, 3 = not ordered
Lcompared:
    mov w1, #1
    mov w2, #2
    mov w3, #3
    csel w0, w1, wzr, mi
    csel w0, w2, w0, gt
    csel w0, w3, w0, vs
    ret

// 54: a C function with one or two floating point arguments
Lcall:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    ldr x16, [x9, #32]
    blr x16
    fmov x0, d0
    ldp x29, x30, [sp], #16
    ret

Lno_operation:
    mov x0, #0
    ret
