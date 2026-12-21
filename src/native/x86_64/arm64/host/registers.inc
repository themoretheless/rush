// Assembly-time lowering of the checked-in compiler only. The native
// stack holds exactly the same aligned frames as the AArch64 source.
// r15 points to the private register file. r12d retains NZCV across
// instructions which set flags on x86 but leave them alone on AArch64.
.irp i,0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30
    .set x\i,\i
    .set w\i,\i+32
    .set q\i,128+2*\i
.endr
.set xzr,31
.set wzr,63
.set sp,64
.set d0,q0
.set d5,q5
.set s0,q0
.set imm,65

.macro read reg,wide=rax,narrow=eax
.if (\reg)==sp
    movq %rsp,%\wide
.elseif ((\reg)&31)==31
    xorl %\narrow,%\narrow
.elseif (\reg)<32
    movq 8*(\reg)(%r15),%\wide
.else
    movl 8*((\reg)-32)(%r15),%\narrow
.endif
.endm

.macro save reg
.if (\reg)==sp
    movq %rax,%rsp
.elseif ((\reg)&31)!=31
.if (\reg)>=32
    movl %eax,%eax
.endif
    movq %rax,8*((\reg)&31)(%r15)
.endif
.endm

// Keep a compact copy of x86 status bits. CF is borrow (inverse ARM C).
.macro flags
    seto %al
    lahf
    movl %eax,%r12d
.endm
.macro jump cc,dst
    movl %r12d,%eax
    addb $(127),%al
    sahf
.ifc \cc,eq
    je \dst
    .exitm
.endif
.ifc \cc,ne
    jne \dst
    .exitm
.endif
.ifc \cc,lo
    jb \dst
    .exitm
.endif
.ifc \cc,ls
    jbe \dst
    .exitm
.endif
.ifc \cc,hs
    jae \dst
    .exitm
.endif
.ifc \cc,hi
    ja \dst
    .exitm
.endif
.ifc \cc,gt
    jg \dst
    .exitm
.endif
.ifc \cc,ge
    jge \dst
    .exitm
.endif
.ifc \cc,lt
    jl \dst
    .exitm
.endif
.ifc \cc,le
    jle \dst
    .exitm
.endif
.ifc \cc,mi
    js \dst
    .exitm
.endif
    .error "unsupported AArch64 condition"
.endm

.macro A_b target
    jmp \target
.endm
.macro A_bl target
    leaq 990f(%rip),%rax
    movq %rax,240(%r15)
    jmp \target
990:
.endm
.macro A_blr reg
    read \reg,rcx,ecx
    A_bl *%rcx
.endm
.macro A_br reg
    read \reg
    jmp *%rax
.endm
.macro A_ret
    jmp *240(%r15)
.endm
.macro A_adr reg,sym
    leaq \sym(%rip),%rax
    save \reg
.endm

.macro checkZero reg,jcc,dst
    read \reg
    testq %rax,%rax
    \jcc \dst
.endm
.macro A_cbz reg,dst
    checkZero \reg,jz,\dst
.endm
.macro A_cbnz reg,dst
    checkZero \reg,jnz,\dst
.endm
.macro A_tbz reg,bit,dst
    btq $\bit,8*((\reg)&31)(%r15)
    jnc \dst
.endm
.macro A_tbnz reg,bit,dst
    btq $\bit,8*((\reg)&31)(%r15)
    jc \dst
.endm

.macro A_mov d,a,n=0
.if (\a)==imm
    movq $\n,%rax
.else
    read \a
.endif
    save \d
.endm
.macro A_movk d,n,shift=0
    movw $\n,(8*((\d)&31)+(\shift)/8)(%r15)
.if \d>=32
    movl $(0),(8*((\d)&31)+4)(%r15)
.endif
.endm
.macro A_sxtw d,a
    movslq (8*((\a)&31))(%r15),%rax
    save \d
.endm
.macro A_mvn d,a
    read \a
    notq %rax
    save \d
.endm
.macro A_neg d,a
    read \a
    negq %rax
    save \d
.endm
.macro A_rev d,a
    read \a
.if \a>=32
    bswapl %eax
.else
    bswapq %rax
.endif
    save \d
.endm
