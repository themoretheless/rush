// Input f32 values use little-endian bytes in widened u8 slots. Match
// ARM's explicit f32 roundings and its four-lane f64 norm reduction.
.const
.p2align 3
LquantLimit: .double 127.0
LquantHalf:  .double 0.5
LnormFloor:  .quad 0x3c32725dd1d243ac
.text
LunitBad:
    movabsq $0xbff0000000000000,%rax
    retq

// Contract a checked f32 span forward. Overlap is safe only when the
// output starts before the first unread input byte.
LpackI8:
    xorl %r9d,%r9d
    jmp LpackSpans
Lunit8:
    movl $1,%r9d
LpackSpans:
    cmpq $(ARENA_SIZE/32),%r8
    ja LpackBad
    leaq (,%r8,4),%r10
    SPAN(%rdi,%rsi,%r10,%rax,LpackBad)
    SPAN(%rdx,%rcx,%r8,%rax,LpackBad)
    movq BUF_DATA(%rdi),%rdi
    leaq (%rdi,%rsi,8),%rsi
    movq BUF_DATA(%rdx),%rdi
    leaq (%rdi,%rcx,8),%rdi
    cmpq %rsi,%rdi
    jbe 1f
    leaq (%rsi,%r10,8),%rax
    cmpq %rax,%rdi
    jb LpackBad
1:  testl %r9d,%r9d
    jnz LdenseNorm
    cvtsd2ss LquantLimit(%rip),%xmm4
    movq %r8,%rax
    jmp LpackVector
LpackBad:
    testl %r9d,%r9d
    jnz LunitBad
    jmp Linvalid

// Multiply at f32 precision, round ties away from zero, clamp to
// [-127,127]. Add the half in f64 to preserve neighbors of f32 ties.
// NaN maps to zero. Infinities saturate with their original sign.
.macro QUANTIZE
    mulss %xmm4,%xmm0
    movd %xmm0,%ecx
    movl %ecx,%edx
    andl $(0x7fffffff),%edx
    cmpl $(0x7f800000),%edx
    jbe 91f
    xorl %edx,%edx
91: movd %edx,%xmm0
    cvtss2sd %xmm0,%xmm0
    minsd LquantLimit(%rip),%xmm0
    addsd LquantHalf(%rip),%xmm0
    cvttsd2sil %xmm0,%edx
    sarl $(31),%ecx
    xorl %ecx,%edx
    subl %ecx,%edx
    movzbl %dl,%edx
.endm
LpackVector:
    testq %r8,%r8
    jz 2f
1:  LOAD_FLOAT %rsi,%xmm0
    QUANTIZE
    movq %rdx,(%rdi)
    addq $8,%rdi
    decq %r8
    jnz 1b
2:  retq

.macro NORM_INIT
    xorps %xmm2,%xmm2
    subq $(32),%rsp
    movups %xmm2,(%rsp)
    movups %xmm2,16(%rsp)
.endm
.macro NORM_VALUE
    movd %xmm0,%edx
    andl $(0x7fffffff),%edx
    movd %edx,%xmm0
    maxss %xmm0,%xmm2
    cvtss2sd %xmm0,%xmm0
    mulsd %xmm0,%xmm0
.endm
.macro NORM_REDUCE
    movsd (%rsp),%xmm1
    addsd 8(%rsp),%xmm1
    movsd 16(%rsp),%xmm0
    addsd 24(%rsp),%xmm0
    addsd %xmm0,%xmm1
    addq $(32),%rsp
.endm

// xmm1 = sum of squares, xmm2 = largest absolute f32. Return the
// reconstruction scale in rax and quantization multiplier in xmm4.
LunitScale:
    ucomisd LnormFloor(%rip),%xmm1
    jbe 1f
    movd %xmm2,%eax
    cmpl $0x7f800000,%eax
    jae 1f
    sqrtsd %xmm1,%xmm1
    cvtss2sd %xmm2,%xmm2
    movsd LquantLimit(%rip),%xmm4
    mulsd %xmm4,%xmm1
    divsd %xmm2,%xmm4
    divsd %xmm1,%xmm2
    cvtsd2ss %xmm4,%xmm4
    cvtsd2ss %xmm2,%xmm2
    cvtss2sd %xmm2,%xmm2
    movq %xmm2,%rax
    clc
    retq
1:  xorl %eax,%eax
    stc
    retq
LdenseNorm:
    NORM_INIT
    movq %rsi,%r9
    movq %r8,%r10
    cmpq $4,%r10
    jb 3f
1:  xorl %r11d,%r11d
2:  LOAD_FLOAT %r9,%xmm0
    NORM_VALUE
    addsd (%rsp,%r11,8),%xmm0
    movsd %xmm0,(%rsp,%r11,8)
    incl %r11d
    cmpl $4,%r11d
    jb 2b
    subq $4,%r10
    cmpq $4,%r10
    jae 1b
3:  NORM_REDUCE
    testq %r10,%r10
    jz 5f
4:  LOAD_FLOAT %r9,%xmm0
    NORM_VALUE
    addsd %xmm0,%xmm1
    decq %r10
    jnz 4b
5:  callq LunitScale
    jnc LpackVector
    movq %r8,%rcx
    rep stosq
    retq

// f64 input, f32 squares summed in order, separately rounded root,
// reciprocal and final components. No temporary vector is needed.
Lnormalize32:
    cmpq (%rdi),%rcx
    ja Linvalid
    movq (%rsi),%rax
    subq %rdx,%rax
    jb Linvalid
    shrq $2,%rax
    cmpq %rcx,%rax
    jb Linvalid
    movq BUF_DATA(%rdi),%rdi
    movq BUF_DATA(%rsi),%rsi
    leaq (%rsi,%rdx,8),%rsi
    xorps %xmm0,%xmm0
    xorl %eax,%eax
    testq %rcx,%rcx
    jz 4f
1:  movsd (%rdi,%rax,8),%xmm1
    mulsd %xmm1,%xmm1
    cvtsd2ss %xmm1,%xmm1
    addss %xmm1,%xmm0
    incq %rax
    cmpq %rcx,%rax
    jb 1b
    xorps %xmm2,%xmm2
    ucomiss %xmm2,%xmm0
    jbe 2f
    sqrtss %xmm0,%xmm0
    cvtss2sd %xmm0,%xmm0
    movsd LunitDouble(%rip),%xmm2
    divsd %xmm0,%xmm2
    cvtsd2ss %xmm2,%xmm2
    cvtss2sd %xmm2,%xmm2
2:  xorps %xmm3,%xmm3
3:  movsd (%rdi),%xmm0
    mulsd %xmm2,%xmm0
    cvtsd2ss %xmm0,%xmm0
    punpcklbw %xmm3,%xmm0
    punpcklwd %xmm3,%xmm0
    movaps %xmm0,%xmm1
    punpckldq %xmm3,%xmm0
    punpckhdq %xmm3,%xmm1
    movdqu %xmm0,(%rsi)
    movdqu %xmm1,16(%rsi)
    addq $8,%rdi
    addq $32,%rsi
    decq %rcx
    jnz 3b
4:  retq
