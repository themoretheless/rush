// All vector values are private compiler temporaries. Keep the baseline
// at SSE2, including bit counts and the 16-byte comptime keyword scan.
.macro A_fmov d,a
.if \a>=128
    movq (8*(\a))(%r15),%rax
    save \d
.else
    read \a
    movq %rax,(8*(\d))(%r15)
.endif
.endm
.macro A_movi d,n
    movq $(0x0101010101010101*(\n)),%rax
    movq %rax,(8*(\d))(%r15)
    movq %rax,(8*(\d)+8)(%r15)
.endm
.macro A_cmeq d,a,b
    movdqa (8*(\a))(%r15),%xmm0
    pcmpeqb (8*(\b))(%r15),%xmm0
    movdqa %xmm0,(8*(\d))(%r15)
.endm
.macro A_vorr d,a,b
    movdqa (8*(\a))(%r15),%xmm0
    por (8*(\b))(%r15),%xmm0
    movdqa %xmm0,(8*(\d))(%r15)
.endm
.macro A_shrn d,a,n
    movdqa (8*(\a))(%r15),%xmm0
    psrlw $\n,%xmm0
    psllw $(8),%xmm0
    psrlw $(8),%xmm0
    packuswb %xmm0,%xmm0
    movq %xmm0,(8*(\d))(%r15)
.endm
.macro A_cnt d,a
    movq (8*(\a))(%r15),%rax
    movq %rax,%rcx
    shrq $(1),%rcx
    movq $(0x5555555555555555),%rdx
    andq %rdx,%rcx
    subq %rcx,%rax
    movq %rax,%rcx
    shrq $(2),%rcx
    movq $(0x3333333333333333),%rdx
    andq %rdx,%rcx
    andq %rdx,%rax
    addq %rcx,%rax
    movq %rax,%rcx
    shrq $(4),%rcx
    addq %rcx,%rax
    movq $(0x0f0f0f0f0f0f0f0f),%rdx
    andq %rdx,%rax
    movq %rax,(8*(\d))(%r15)
.endm
.macro A_addv d,a
    movq (8*(\a))(%r15),%rax
    movq $(0x0101010101010101),%rcx
    imulq %rcx,%rax
    shrq $(56),%rax
    movq %rax,(8*(\d))(%r15)
.endm
