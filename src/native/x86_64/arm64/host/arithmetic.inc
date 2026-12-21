// The last source is a register (optionally shifted) or an immediate.
// Negative shift counts encode logical right shifts in the listing.
.macro operand src,n=0,shift=0
.if (\src)==imm
    movq $((\n)<<(\shift)),%rcx
.else
    read \src,rcx,ecx
.if (\n)==-64
    movzwl %cx,%ecx
.elseif (\n)<0
    shrq $-(\n),%rcx
.elseif (\n)>0
    shlq $\n,%rcx
.endif
.endif
.endm
.macro binary op,d,a,b,n=0,s=0,invert=0
    read \a
    operand \b,\n,\s
.if \invert
    notq %rcx
.endif
.if ((\d)>=32) && ((\d)<64)
    \op\()l %ecx,%eax
.else
    \op\()q %rcx,%rax
.endif
    save \d
.endm

.macro A_add d,a,b,n=0,s=0
    binary add,\d,\a,\b,\n,\s
.endm
.macro A_sub d,a,b,n=0,s=0
    binary sub,\d,\a,\b,\n,\s
.endm
.macro A_and d,a,b,n=0,s=0
    binary and,\d,\a,\b,\n,\s
.endm
.macro A_bic d,a,b
    binary and,\d,\a,\b,0,0,1
.endm
.macro A_orr d,a,b,n=0,s=0
    binary or,\d,\a,\b,\n,\s
.endm
.macro A_orn d,a,b
    binary or,\d,\a,\b,0,0,1
.endm
.macro A_eor d,a,b,n=0
    binary xor,\d,\a,\b,\n
.endm
.macro A_adds d,a,b
    A_add \d,\a,\b
    cmc
    flags
.endm
.macro A_subs d,a,b,n=0,s=0
    A_sub \d,\a,\b,\n,\s
    flags
.endm
.macro A_ands d,a,b,n=0
    A_and \d,\a,\b,\n
    stc
    flags
.endm
.macro A_bics d,a,b
    A_bic \d,\a,\b
    stc
    flags
.endm

.macro comparison op,a,b,n=0,s=0
    read \a
    operand \b,\n,\s
.if ((\a)>=32) && ((\a)<64)
    \op\()l %ecx,%eax
.else
    \op\()q %rcx,%rax
.endif
.endm
.macro A_tst a,b,n=0
    comparison test,\a,\b,\n
    stc
    flags
.endm
.macro A_cmp a,b,n=0,s=0
    comparison cmp,\a,\b,\n,\s
    flags
.endm
.macro A_cmn a,b,n
    comparison add,\a,\b,\n
    cmc
    flags
.endm

// In the listing the imm marker precedes either the second operand
// or the fallback NZCV. The final two operands are always NZCV and cc.
.macro A_ccmp a,b,value,nzcv,cc
    jump \cc,991f
    fakeFlags \nzcv
    jmp 992f
991:
.if (\b)==imm
    A_cmp \a,imm,\value
.else
    A_cmp \a,\b
.endif
992:
.endm
.macro fakeFlags v
    movl $((((\v)&8)<<12)|(((\v)&4)<<12)|((((\v)^2)&2)<<7)|((\v)&1)),%r12d
.endm

.macro select d,a,b,cc,op=0
    jump \cc,991f
    read \b
.if \op
    incq %rax
.endif
    jmp 992f
991: read \a
992: save \d
.endm
.macro A_csel d,a,b,cc
    select \d,\a,\b,\cc
.endm
.macro A_csinc d,a,b,cc
    select \d,\a,\b,\cc,1
.endm
.macro A_cset d,cc,n=1
    jump \cc,991f
    xorl %eax,%eax
    jmp 992f
991: movq $\n,%rax
992: save \d
.endm
.macro A_csetm d,cc
    A_cset \d,\cc,-1
.endm
.macro unaryIf op,d,a,cc
    read \a,rcx,ecx
    jump \cc,991f
    jmp 992f
991: \op %rcx
992: movq %rcx,%rax
    save \d
.endm
.macro A_cinc d,a,cc
    unaryIf incq,\d,\a,\cc
.endm
.macro A_cneg d,a,cc
    unaryIf negq,\d,\a,\cc
.endm
.macro A_cinv d,a,cc
    unaryIf notq,\d,\a,\cc
.endm

.macro A_mul d,a,b
    binary imul,\d,\a,\b
.endm
.macro A_umull d,a,b
    A_mul \d,\a,\b
.endm
.macro A_umulh d,a,b
    read \a
    read \b,rcx,ecx
    mulq %rcx
    movq %rdx,%rax
    save \d
.endm
.macro A_madd d,a,b,c
    read \a
    read \b,rcx,ecx
    imulq %rcx,%rax
    read \c,rcx,ecx
    addq %rcx,%rax
    save \d
.endm
.macro A_msub d,a,b,c
    read \a
    read \b,rcx,ecx
    imulq %rax,%rcx
    read \c
    subq %rcx,%rax
    save \d
.endm
.macro A_udiv d,a,b
    read \b,rcx,ecx
    xorl %eax,%eax
    testq %rcx,%rcx
    jz 991f
    read \a
    xorl %edx,%edx
    divq %rcx
991: save \d
.endm
.macro A_sdiv d,a,b
    read \b,rcx,ecx
    xorl %eax,%eax
    testq %rcx,%rcx
    jz 992f
    read \a
.if \d>=32
    movslq %eax,%rax
    movslq %ecx,%rcx
.endif
    cmpq $-1,%rcx
    jne 991f
    negq %rax
    jmp 992f
991: cqto
    idivq %rcx
992: save \d
.endm
