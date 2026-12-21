// A bitmap is an i64 buffer. Bit zero selects the first source element.
// The compiler checks buffer types and lifetimes, including view arguments.
#define BIT_SPAN(map,dst) \
    cmpq %rdi,dst ; je Linvalid ; \
    SPAN(%rdi,%rsi,%rdx,%rax,Linvalid) ; \
    leaq 63(%rdx),%rax ; shrq $6,%rax ; \
    cmpq %rax,(map) ; jb Linvalid ; \
    movq BUF_DATA(%rdi),%rdi ; leaq (%rdi,%rsi,8),%rdi

// io_mask64(source, offset, count, rhs, comparison, bitmap). Select the
// comparison once, build each word high to low and count the selected bits.
// Partial words read exactly the requested elements and have zero padding.
Lmask64:
    BIT_SPAN(%r9,%r9)
    cmpq $14,%r8
    ja Linvalid
    movq BUF_DATA(%r9),%r9
    movq %rdx,%rsi
    xorl %eax,%eax
    movq %rcx,%xmm0
    cmpl $1,%r8d
    je LmaskILt
    cmpl $2,%r8d
    je LmaskIEq
    cmpl $3,%r8d
    je LmaskILe
    cmpl $4,%r8d
    je LmaskIGt
    cmpl $5,%r8d
    je LmaskINe
    cmpl $6,%r8d
    je LmaskIGe
    cmpl $9,%r8d
    je LmaskFLt
    cmpl $10,%r8d
    je LmaskFEq
    cmpl $11,%r8d
    je LmaskFLe
    cmpl $12,%r8d
    je LmaskFGt
    cmpl $13,%r8d
    je LmaskFNe
    cmpl $14,%r8d
    jne Linvalid
    jmp LmaskFGe

// Integer comparisons use signed conditions even at INT64_MIN. In the
// floating mode the SSE2 EQ and NEQ predicates handle unordered pairs.
// Strict and inclusive ordering both use above (swapping operands for LT/LE).
.macro BIT_MASK label, mode, op
\label:
    testq %rsi,%rsi
    jz 3f
1:  movl $(64),%edx
    cmpq %rdx,%rsi
    cmovbq %rsi,%rdx
    movq %rdx,%r11
    xorl %r10d,%r10d
2:  .if \mode == 0
    cmpq %rcx,-8(%rdi,%r11,8)
    \op %r8b
    .elseif \mode == 1
    ucomisd -8(%rdi,%r11,8),%xmm0
    \op %r8b
    .elseif \mode == 2
    movsd -8(%rdi,%r11,8),%xmm1
    ucomisd %xmm0,%xmm1
    \op %r8b
    .else
    movsd -8(%rdi,%r11,8),%xmm1
    \op %xmm0,%xmm1
    movd %xmm1,%r8d
    andl $(1),%r8d
    .endif
    leaq (%r8,%r10,2),%r10
    addq %r8,%rax
    decq %r11
    jnz 2b
    movq %r10,(%r9)
    addq $(8),%r9
    leaq (%rdi,%rdx,8),%rdi
    subq %rdx,%rsi
    jnz 1b
3:  retq
.endm
    BIT_MASK LmaskILt, 0, setl
    BIT_MASK LmaskIEq, 0, sete
    BIT_MASK LmaskILe, 0, setle
    BIT_MASK LmaskIGt, 0, setg
    BIT_MASK LmaskINe, 0, setne
    BIT_MASK LmaskIGe, 0, setge
    BIT_MASK LmaskFLt, 1, seta
    BIT_MASK LmaskFEq, 3, cmpeqsd
    BIT_MASK LmaskFLe, 1, setae
    BIT_MASK LmaskFGt, 2, seta
    BIT_MASK LmaskFNe, 3, cmpneqsd
    BIT_MASK LmaskFGe, 2, setae

// io_compact64(source, offset, count, bitmap, destination). Copy dense
// words in one operation. For sparse words enumerate only set bits.
Lcompact64:
    cmpq %rcx,%r8
    je Linvalid
    BIT_SPAN(%rcx,%r8)
    movq %rdi,%rsi
    movq BUF_DATA(%rcx),%r9
    movq BUF_DATA(%r8),%rdi
    movq (%r8),%r8
    xorl %eax,%eax
    testq %rdx,%rdx
    jz 4f
LcompactWord:
    movq (%r9),%r10
    addq $8,%r9
    cmpq $64,%rdx
    jae 1f
    movq %rdx,%rcx
    movq $-1,%r11
    shlq %cl,%r11
    notq %r11
    andq %r11,%r10
1:  testq %r10,%r10
    jz 2f
    cmpq $-1,%r10
    jne LcompactSparse
    addq $64,%rax
    cmpq %r8,%rax
    ja LcompactShort
    movl $64,%ecx
    rep movsq
    jmp 3f
LcompactSparse:
    cmpq %r8,%rax
    jae LcompactShort
    bsfq %r10,%rcx
    movq (%rsi,%rcx,8),%rcx
    movq %rcx,(%rdi)
    addq $8,%rdi
    incq %rax
    leaq -1(%r10),%r11
    andq %r11,%r10
    jnz LcompactSparse
2:  addq $512,%rsi
3:  subq $64,%rdx
    ja LcompactWord
4:  retq
LcompactShort:
    movq $-34,%rax
    retq
#undef BIT_SPAN
