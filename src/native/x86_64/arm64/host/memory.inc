// Memory operands share one addressing mode. The listing marks pre- and
// post-index writeback explicitly so base and destination cannot be confused.
.set pre,1
.set post,2
.macro address base,index=imm,off=0,wb=0
    read \base,rdx,edx
.if (\index)==imm
.if (\off)!=0
    leaq (\off)(%rdx),%rdx
.endif
.else
    read \index,rcx,ecx
    leaq (%rdx,%rcx,(1<<(\off))),%rdx
.endif
.if (\wb)==pre
    movq %rdx,%rax
    save \base
.endif
.endm
.macro update base,wb,n
.if (\wb)==post
    leaq (\n)(%rdx),%rax
    save \base
.endif
.endm

.macro access store,reg,size=0,offset=0
.if (\reg)>=128
.if \store
    movdqu (8*(\reg))(%r15),%xmm0
    movdqu %xmm0,\offset(%rdx)
.else
    movdqu \offset(%rdx),%xmm0
    movdqu %xmm0,(8*(\reg))(%r15)
.endif
.elseif \store
    read \reg
.if (\size)==1
    movb %al,\offset(%rdx)
.elseif (\size)==2
    movw %ax,\offset(%rdx)
.elseif (\reg)>=32
    movl %eax,\offset(%rdx)
.else
    movq %rax,\offset(%rdx)
.endif
.else
.if (\size)==1
    movzbl \offset(%rdx),%eax
.elseif (\size)==2
    movzwl \offset(%rdx),%eax
.elseif (\size)==4
    movslq \offset(%rdx),%rax
.elseif (\reg)>=32
    movl \offset(%rdx),%eax
.else
    movq \offset(%rdx),%rax
.endif
    save \reg
.endif
.endm

.macro memop name,store,size
.macro A_\name reg,base,index=imm,off=0,wb=0,n=0
    address \base,\index,\off,\wb
    access \store,\reg,\size
    update \base,\wb,\n
.endm
.endm
memop ldr,0,0
memop ldur,0,0
memop ldrb,0,1
memop ldrh,0,2
memop ldrsw,0,4
memop str,1,0
memop strb,1,1
memop strh,1,2

.macro pair store,a,b,base,index,off,wb,n
    address \base,\index,\off,\wb
    access \store,\a
.if (\a)>=128
    access \store,\b,0,16
.elseif (\a)>=32
    access \store,\b,0,4
.else
    access \store,\b,0,8
.endif
    update \base,\wb,\n
.endm
.macro A_ldp a,b,base,index=imm,off=0,wb=0,n=0
    pair 0,\a,\b,\base,\index,\off,\wb,\n
.endm
.macro A_stp a,b,base,index=imm,off=0,wb=0,n=0
    pair 1,\a,\b,\base,\index,\off,\wb,\n
.endm

// The static compiler has a single CLI owner. Retain compare/exchange
// semantics for the source module and workspace caches.
.macro A_ldar reg,base
    A_ldr \reg,\base
.endm
.macro A_stlr reg,base
    A_str \reg,\base
.endm
.macro A_ldaxr reg,base
    A_ldr \reg,\base
    movq %rax,%r13
.endm
.macro A_stlxr status,value,base
    read \base,rdx,edx
    read \value,rcx,ecx
    movq %r13,%rax
.if \value>=32
    lock cmpxchgl %ecx,(%rdx)
.else
    lock cmpxchgq %rcx,(%rdx)
.endif
    setne %al
    movzbl %al,%eax
    save \status
.endm
.macro A_swpal src,d,base
    read \base,rdx,edx
    read \src
.if \src>=32
    xchgl %eax,(%rdx)
.else
    xchgq %rax,(%rdx)
.endif
    save \d
.endm
.macro A_clrex
    xorl %r13d,%r13d
.endm
.macro A_yield
    pause
.endm
