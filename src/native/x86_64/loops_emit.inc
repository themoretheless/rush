// Room for a few instructions, or the compiler starts over with a larger window
LxRoom:
    pushq %rdi
    leaq 128(%r15),%rdi
    cmpq LIMIT(%r13),%rdi
    popq %rdi
    ja LcodeFull
    retq

// One instruction on a register and a register or frame slot.
// r8d = opcode, esi = register field, eax and edx = the other operand.
// Keeps all of them, uses rcx and rdi.
LxOp:
    callq LxRoom
    callq LxPrefixes
    cmpl $K_REG,%eax
    jne 1f
    cmpl $8,%edx
    jb 1f
    orl $1,%ecx
1:  callq LxOpcode
    movl %esi,%ecx
    andl $7,%ecx
    shll $3,%ecx
    cmpl $K_REG,%eax
    jne 2f
    movl %edx,%edi
    andl $7,%edi
    leal 0xc0(%rcx,%rdi),%ecx
    movb %cl,(%r15)
    incq %r15
    retq
2:  leal 8(,%rdx,8),%edi        // [rbp-8*(slot+1)]
    negl %edi
    cmpl $-128,%edi
    jl 3f
    orl $0x45,%ecx
    movb %cl,(%r15)
    movb %dil,1(%r15)
    addq $2,%r15
    retq
3:  orl $0x85,%ecx
    movb %cl,(%r15)
    movl %edi,1(%r15)
    addq $5,%r15
    retq
// Mandatory prefix, and the REX bits known so far in ecx
LxPrefixes:
    testl $OP_66,%r8d
    jz 1f
    movb $0x66,(%r15)
    incq %r15
1:  testl $OP_F2,%r8d
    jz 1f
    movb $0xf2,(%r15)
    incq %r15
1:  testl $OP_F3,%r8d
    jz 1f
    movb $0xf3,(%r15)
    incq %r15
1:  movl $0x40,%ecx
    testl $OP_W,%r8d
    jz 1f
    orl $8,%ecx
1:  cmpl $8,%esi
    jb 1f
    orl $4,%ecx
1:  retq
LxOpcode:
    cmpl $0x40,%ecx
    je 1f
    movb %cl,(%r15)
    incq %r15
1:  testl $OP_0F,%r8d
    jz 1f
    movb $0x0f,(%r15)
    incq %r15
1:  movb %r8b,(%r15)
    incq %r15
    retq

// The same on the element [edi + ecx*8]
LxElementOp:
    callq LxRoom
    pushq %rcx
    callq LxPrefixes
    cmpl $8,%edi
    jb 1f
    orl $1,%ecx
1:  cmpl $8,(%rsp)
    jb 1f
    orl $2,%ecx
1:  callq LxOpcode
    movl %esi,%ecx
    andl $7,%ecx
    leal 4(,%rcx,8),%ecx
    movb %cl,(%r15)
    popq %rcx
    andl $7,%ecx
    andl $7,%edi
    leal 0xc0(%rdi,%rcx,8),%ecx
    movb %cl,1(%r15)
    addq $2,%r15
    cmpl $5,%edi                // rbp and r13 need a displacement
    jne 1f
    orb $0x40,-2(%r15)
    movb $0,(%r15)
    incq %r15
1:  retq

// The same on the word at [edi + r9d]
LxFieldOp:
    callq LxRoom
    callq LxPrefixes
    cmpl $8,%edi
    jb 1f
    orl $1,%ecx
1:  callq LxOpcode
    movl %esi,%ecx
    andl $7,%ecx
    andl $7,%edi
    leal 0x80(%rdi,%rcx,8),%ecx
    movb %cl,(%r15)
    incq %r15
    cmpl $4,%edi                // rsp and r12 need a second byte
    jne 2f
    movb $0x24,(%r15)
    incq %r15
2:  movl %r9d,(%r15)
    addq $4,%r15
    retq

// Integer operation esi (ALU_*) with the constant r9d on operand eax:edx
LxAluConst:
    movslq %r9d,%rcx
    movsbq %r9b,%rdi
    movl $(OP_W|0x81),%r8d
    cmpq %rcx,%rdi
    jne 1f
    movl $(OP_W|0x83),%r8d
    callq LxOp
    movb %r9b,(%r15)
    incq %r15
    retq
1:  callq LxOp
    movl %r9d,(%r15)
    addq $4,%r15
    retq

// Constant r9 -> integer register esi. Uses rax, rcx, rdx, rdi and r8.
LxConst:
    movl $K_REG,%eax
    movl %esi,%edx
    testq %r9,%r9
    jnz 1f
    movl $0x31,%r8d             // xor
    jmp LxOp
1:  movl %r9d,%ecx
    cmpq %r9,%rcx
    jne 2f
    callq LxRoom
    cmpl $8,%esi
    jb 1f
    movb $0x41,(%r15)
    incq %r15
1:  movl %esi,%ecx
    andl $7,%ecx
    orl $0xb8,%ecx
    movb %cl,(%r15)
    movl %r9d,1(%r15)
    addq $5,%r15
    retq
2:  callq LxRoom
    movl %esi,%ecx
    shrl $3,%ecx
    orl $0x48,%ecx
    movb %cl,(%r15)
    movl %esi,%ecx
    andl $7,%ecx
    orl $0xb8,%ecx
    movb %cl,1(%r15)
    movq %r9,2(%r15)
    addq $10,%r15
    retq

// Operand -> integer register esi
LxLoad:
    cmpl $K_IMM,%eax
    jne 1f
    movq %rdx,%r9
    jmp LxConst
1:  cmpl $K_REG,%eax
    jne 2f
    cmpl %edx,%esi
    je 3f
2:  movl $OP_LOAD,%r8d
    jmp LxOp
3:  retq

// Operand -> xmm register esi. Constants pass through rax.
LxLoadFloat:
    cmpl $K_IMM,%eax
    jne 2f
    testq %rdx,%rdx
    jnz 1f
    movl $K_REG,%eax
    movl %esi,%edx
    movl $(OP_0F|0x57),%r8d     // xorps
    jmp LxOp
1:  pushq %rsi
    movq %rdx,%r9
    xorl %esi,%esi
    callq LxConst
    popq %rsi
    movl $K_REG,%eax
    xorl %edx,%edx
    movl $(OP_66|OP_W|OP_0F|0x6e),%r8d
    jmp LxOp
2:  movl $OP_FLOAD,%r8d
    cmpl $K_REG,%eax
    jne LxOp
    cmpl %edx,%esi
    je 3f
    movl $(OP_0F|0x28),%r8d     // movaps
    jmp LxOp
3:  retq

// Both allocation and spilling count pinned arguments as live. The
// emission pass may have a smaller pool than the counting pass.
#define X_USAGE(free, scratch, temps, pins) \
    notl free ; movl temps,scratch ; orl pins,scratch ; \
    andl scratch,free ; popcntl free,free

// A temporary -> eax = number. The state counts how many are needed.
LxTemp:
    movl X_IFREE(%rbx),%ecx
    movl X_PREFER(%rbx),%eax
    decl %eax
    js 2f
    btl %eax,%ecx
    jc 3f
2:  bsfl %ecx,%eax
    jz LxPressure
3:
    btrl %eax,%ecx
    movl %ecx,X_IFREE(%rbx)
    X_USAGE(%ecx,%edx,X_ITEMPS(%rbx),X_PINS(%rbx))
    cmpl X_IUSED(%rbx),%ecx
    jbe 1f
    movl %ecx,X_IUSED(%rbx)
1:  retq
LxTempFloat:
    movl X_FFREE(%rbx),%ecx
    movl X_PREFER_FLOAT(%rbx),%eax
    decl %eax
    js 2f
    btl %eax,%ecx
    jc 3f
2:  bsfl %ecx,%eax
    jz LxPressure
3:
    btrl %eax,%ecx
    movl %ecx,X_FFREE(%rbx)
    X_USAGE(%ecx,%edx,X_FTEMPS(%rbx),X_PINS_FLOAT(%rbx))
    cmpl X_FUSED(%rbx),%ecx
    jbe 1f
    movl %ecx,X_FUSED(%rbx)
1:  retq
// CF set when operand eax:edx of type ecx is a temporary. Keeps everything.
LxIsTemp:
    cmpl $K_REG,%eax
    jne 2f
    testl %ecx,%ecx
    jnz 1f
    btl %edx,X_ITEMPS(%rbx)
    retq
1:  btl %edx,X_FTEMPS(%rbx)
    retq
2:  clc
    retq
// Operand eax:edx of type ecx is not needed any more
LxFree:
    callq LxIsTemp
    jnc 2f
    testl %ecx,%ecx
    jnz 1f
    btsl %edx,X_IFREE(%rbx)
    retq
1:  btsl %edx,X_FFREE(%rbx)
2:  retq

// Hold a temporary across a nested right operand. Keep two registers
// for evaluation and a noncommuting result. Pinned arguments have been
// removed from X_ITEMPS/X_FTEMPS, so they can never be evicted here.
LxSaveLeft:
    movl %r12d,%ecx
    callq LxIsTemp
    jnc 9f
    movl X_IFREE(%rbx,%rcx,4),%r8d
    X_USAGE(%r8d,%edi,X_ITEMPS(%rbx,%rcx,4),X_PINS(%rbx,%rcx,4))
    movl $(X_INTS-2),%edi
    testl %ecx,%ecx
    jz 1f
    movl $(X_FLOATS-2),%edi
1:  cmpl %edi,%r8d
    jb 9f
    // Locals, including hidden range limits, grow from slot zero.
    // Expressions cannot declare locals. Saved operands grow downwards
    // in their own nesting order and never change the generated rsp.
    movl X_SPILL_TOP(%rbx),%edi
    cmpl NSLOTS(%rbp),%edi
    jbe Lx_bail
    decl %edi
    movl %edi,X_SPILL_TOP(%rbx)
    btsl %edx,X_IFREE(%rbx,%rcx,4)
    movl %edx,%esi
    movl %edi,%edx
    movl $OP_STORE,%r8d
    testl %ecx,%ecx
    jz 2f
    movl $OP_FSTORE,%r8d
2:  movl $K_MEM,%eax
    callq LxOp
    movl $K_SAVED,%eax
9:  retq
#undef X_USAGE

// eax = value: count one more use
LxTouch:
    movl X_SHIFT(%rbx),%ecx
    movl $1,%edi
    shll %cl,%edi
    addl %edi,X_WEIGHT(%rbx,%rax,4)
    jnc 1f
    movl $-1,X_WEIGHT(%rbx,%rax,4)
1:  retq
// eax = slot -> its operand
LxSlot:
    callq LxTouch
    movzbl X_REG(%rbx,%rax),%ecx
    movl %eax,%edx
    movl $K_MEM,%eax
    cmpl $V_NONE,%ecx
    je 1f
    movl %ecx,%edx
    movl $K_REG,%eax
1:  retq

// Jumps that wait for their target are chained through their own operands
// as offsets in the code window; 0 ends a chain.
// ecx = second opcode byte of a jcc, or 0 for jmp. -> eax = the jump
LxJump:
    callq LxRoom
    testl %ecx,%ecx
    jz 1f
    movb $0x0f,(%r15)
    movb %cl,1(%r15)
    addq $2,%r15
    jmp 2f
1:  movb $0xe9,(%r15)
    incq %r15
2:  movl $0,(%r15)
    movq %r15,%rax
    subq CODE(%r13),%rax
    addq $4,%r15
    retq
// eax and ecx = chains -> eax = both
LxChain:
    testl %eax,%eax
    jz 3f
    testl %ecx,%ecx
    jz 2f
    movl %eax,%edi
    addq CODE(%r13),%rdi
1:  movl (%rdi),%edx
    testl %edx,%edx
    jz 4f
    movq CODE(%r13),%rdi
    addq %rdx,%rdi
    jmp 1b
4:  movl %ecx,(%rdi)
2:  retq
3:  movl %ecx,%eax
    retq
// eax = chain: they go here, or with LxBindTo to rdi
LxBind:
    movq %r15,%rdi
LxBindTo:
    testl %eax,%eax
    jz 1f
    movl %eax,%edx
    addq CODE(%r13),%rdx
    movl (%rdx),%eax
    movq %rdi,%rcx
    subq %rdx,%rcx
    subl $4,%ecx
    movl %ecx,(%rdx)
    jmp LxBindTo
1:  retq
// jmp or jcc (ecx) back to rdi
LxJumpTo:
    pushq %rdi
    callq LxJump
    popq %rdi
    jmp LxBindTo
