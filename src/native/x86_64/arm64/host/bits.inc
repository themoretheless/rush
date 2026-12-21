.macro shift op,d,a,b,n=0
    read \a
    operand \b,\n
.if \d>=32
    \op\()l %cl,%eax
.else
    \op\()q %cl,%rax
.endif
    save \d
.endm
.macro A_lsl d,a,b,n=0
    shift shl,\d,\a,\b,\n
.endm
.macro A_lsr d,a,b,n=0
    shift shr,\d,\a,\b,\n
.endm
.macro A_asr d,a,b,n=0
    shift sar,\d,\a,\b,\n
.endm
.macro A_ror d,a,b,n=0
    shift ror,\d,\a,\b,\n
.endm
.macro A_ubfx d,a,start,width
    read \a
    shlq $(64-(\start)-(\width)),%rax
    shrq $(64-(\width)),%rax
    save \d
.endm
.macro A_sbfx d,a,start,width
    read \a
    shlq $(64-(\start)-(\width)),%rax
    sarq $(64-(\width)),%rax
    save \d
.endm
.macro insert d,a,src,dst,width
    read \a,rcx,ecx
    read \d
    movq $(((1<<(\width))-1)<<(\dst)),%rdx
    shrq $\src,%rcx
    shlq $\dst,%rcx
    xorq %rax,%rcx
    andq %rdx,%rcx
    xorq %rcx,%rax
    save \d
.endm
.macro A_bfi d,a,start,width
    insert \d,\a,0,\start,\width
.endm
.macro A_bfxil d,a,start,width
    insert \d,\a,\start,0,\width
.endm
.macro A_clz d,a
    read \a
    movq $-1,%rcx
    bsrq %rax,%rax
    cmovzq %rcx,%rax
    notq %rax
.if \d>=32
    addq $(32),%rax
.else
    addq $(64),%rax
.endif
    save \d
.endm
.macro reverseStep mask,n
    movq $\mask,%rdx
    movq %rax,%rcx
    andq %rdx,%rax
    shrq $\n,%rcx
    andq %rdx,%rcx
    shlq $\n,%rax
    orq %rcx,%rax
.endm
.macro A_rbit d,a
    read \a
    reverseStep 0x5555555555555555,1
    reverseStep 0x3333333333333333,2
    reverseStep 0x0f0f0f0f0f0f0f0f,4
.if \d>=32
    bswapl %eax
.else
    bswapq %rax
.endif
    save \d
.endm

// Use the same portable CRC32C primitive for the lexer and loop IR.
.macro A_crc32cx d,a,b
    read \a
    read \b,rdx,edx
    movl $(8),%ecx
    callq LcrcBytes
    save \d
.endm
