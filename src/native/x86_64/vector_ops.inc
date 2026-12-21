// The ARM math prelude defines arithmetic for its three float vectors.
// Only those embedded nominal declarations qualify. Never promote a
// user-defined namesake, a tuple, a generic family or a different shape.
LmathVector:
    testl $STD_MATH,STD_MASK(%r13)
    jz _rx_reject
    movq (%rdi),%rax
    cmpq STD_WORK(%r13),%rax
    jae _rx_reject
    movq ST_END(%rdi),%rcx
    cmpq STD_WORK(%r13),%rcx
    jb _rx_reject
    cmpb $0,4(%rax)
    jne _rx_reject
    movl (%rax),%eax
    subl $0x32636556,%eax              // Vec2
    testl $0xffffff,%eax
    jnz _rx_reject
    shrl $24,%eax
    cmpl $2,%eax
    ja _rx_reject
    addl $2,%eax
    cmpl ST_COUNT(%rdi),%eax
    jne _rx_reject
    pushq %rax
    andl $~TY_CONST,%edx
    pushq %rdx
    cmpl $6,%ebx
    je LvectorNeg
    cmpl $2,%ebx
    jae LvectorScale
    andl $~TY_CONST,%r12d
    cmpl %r12d,%edx
    jne _rx_reject
    callq LvalidateReference
    movl 8(%rsp),%eax
    callq LvalidateShape
    BEGIN
    xchgq (%rsp),%rax
    END
    jmp LvectorLeft
LvectorScale:
    cmpl $4,%ebx                      // remainder is not defined
    je _rx_reject
    callq Lpromote
    BEGIN
    movq %rax,%xmm1
    unpcklpd %xmm1,%xmm1
    popq %rax
    END
    jmp LvectorLeft
LvectorNeg:
    BEGIN
    pcmpeqd %xmm1,%xmm1
    psllq $63,%xmm1
    END
LvectorLeft:
    popq %r12
    callq LvalidateReference
    movl (%rsp),%eax
    callq LvalidateShape
    BEGIN
    pushq %rax
    END
    movl (%rsp),%eax
    callq Limm
    callq Lallocate
    BEGIN
    popq %rsi
    END
    cmpl $2,%ebx
    jae 1f
    BEGIN
    popq %rdi
    END
1:  BEGIN
    movupd 8(%rsi),%xmm0
    END
    cmpl $2,%ebx
    jae 2f
    BEGIN
    movupd 8(%rdi),%xmm1
    END
2:  callq LvectorPair
    BEGIN
    movupd %xmm0,8(%rax)
    END
    popq %rcx
    cmpl $2,%ecx
    je 5f
    cmpl $3,%ecx
    je 3f
    BEGIN
    movupd 24(%rsi),%xmm0
    END
    cmpl $2,%ebx
    jae 1f
    BEGIN
    movupd 24(%rdi),%xmm1
    END
1:  callq LvectorPair
    BEGIN
    movupd %xmm0,24(%rax)
    END
    jmp 5f
3:  BEGIN
    movsd 24(%rsi),%xmm0
    END
    cmpl $2,%ebx
    jae 4f
    BEGIN
    movsd 24(%rdi),%xmm1
    END
4:  callq LvectorPair
    cmpl $6,%ebx
    je 1f
    movb $0xf2,-4(%r15)               // scalar arithmetic for Vec3.z
1:  BEGIN
    movsd %xmm0,24(%rax)
    END
5:  popq %rbx
    retq

// All supported pair operations share the SSE2 prefix and ModR/M.
LvectorPair:
    BEGIN
    addpd %xmm1,%xmm0
    END
    leaq LvectorOps(%rip),%rdx
    movzbl (%rdx,%rbx),%edx
    movb %dl,-2(%r15)
    retq
LvectorOps:
    .byte 0x58,0x5c,0x59,0x5e,0,0x59,0x57
