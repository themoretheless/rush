#define X_NEXT_IS(kind) cmpl $kind,(%r14) ; jne Lx_bail ; NEXT

LxExpr:
    movl $1,%eax
// eax = minimum binding power, as Lprec
LxPrec:
    cmpq STACK_FLOOR(%r13),%rsp
    jbe Lx_bail
    pushq %rax
    callq LxUnary
LxNext:
    movl 4(%r14),%ecx
    testl %ecx,%ecx
    jz 9f
    cmpl (%rsp),%ecx
    jb 9f
    movl (%r14),%edi
    NEXT
    cmpl $TOK_PIPE,%edi
    je Lx_bail
    cmpl $TOK_AND,%edi
    je LxAnd
    cmpl $TOK_OR,%edi
    je LxOr
    pushq %rdi
    pushq %rcx
    callq LxValue
    cmpl $0,X_SPILL_TOP(%rbx)
    js 1f
    callq LxSaveLeft
1:
    popq %rcx
    pushq %rax
    pushq %rdx
    pushq %r12
    leal 1(%rcx),%eax
    callq LxPrec
    callq LxValue
    callq LxSetRight
    popq %r12
    popq %rdx
    popq %rax
    cmpl $K_SAVED,%eax
    jne 1f
    // No recursive parsing until this binary operation consumes the slot.
    incl X_SPILL_TOP(%rbx)
    movl $K_MEM,%eax
1:
    callq LxSetLeft
    popq %rax
    movl %eax,X_OP(%rbx)
    callq LxFuse
    jnc LxNext
    callq LxBinary
    jmp LxNext
9:  addq $8,%rsp
    retq

LxSetLeft:
    movl %eax,X_L+O_KIND(%rbx)
    movl %r12d,X_L+O_TYPE(%rbx)
    movq %rdx,X_L+O_VALUE(%rbx)
    retq
LxSetRight:
    movl %eax,X_R+O_KIND(%rbx)
    movl %r12d,X_R+O_TYPE(%rbx)
    movq %rdx,X_R+O_VALUE(%rbx)
    retq
LxGetLeft:
    movl X_L+O_KIND(%rbx),%eax
    movl X_L+O_TYPE(%rbx),%r12d
    movq X_L+O_VALUE(%rbx),%rdx
    movl %r12d,%ecx
    retq
LxGetRight:
    movl X_R+O_KIND(%rbx),%eax
    movl X_R+O_TYPE(%rbx),%r12d
    movq X_R+O_VALUE(%rbx),%rdx
    movl %r12d,%ecx
    retq
LxSwap:
    movdqu X_L(%rbx),%xmm0
    movdqu X_R(%rbx),%xmm1
    movdqu %xmm1,X_L(%rbx)
    movdqu %xmm0,X_R(%rbx)
    retq

// Any result as a condition: falls through when it holds, rdx = the jumps
// taken when it is known earlier << 32 | the jumps taken when it does not
LxCondition:
    cmpl $K_JUMP,%eax
    je 9f
    cmpl $K_FLAGS,%eax
    je 5f
    cmpl $K_IMM,%eax
    jne 2f
    testl %r12d,%r12d
    jz 1f
    addq %rdx,%rdx
1:  testq %rdx,%rdx
    movl $0,%edx
    jnz 8f
    xorl %ecx,%ecx
    callq LxJump
    movl %eax,%edx
    jmp 8f
2:  testl %r12d,%r12d
    jnz 3f
    movl %r12d,%ecx
    callq LxFree
    callq LxTestZero
    jmp 4f
3:  movl $1,%ecx
    callq LxFree
    callq LxBits
    BEGIN
    addq %rax,%rax
    END
4:  movl $5,%edx
5:  cmpl $CC_FEQ,%edx
    jae 6f
    xorl $1,%edx
    leal 0x80(%rdx),%ecx
    callq LxJump
    movl %eax,%edx
    jmp 8f
6:  je 7f
    movl $0x85,%ecx             // not equal, or unordered
    callq LxJump
    pushq %rax
    movl $0x8b,%ecx
    callq LxJump
    movl %eax,%edx
    popq %rax
    shlq $32,%rax
    orq %rax,%rdx
    jmp 8f
7:  movl $0x85,%ecx             // equal and ordered
    callq LxJump
    pushq %rax
    movl $0x8a,%ecx
    callq LxJump
    popq %rcx
    callq LxChain
    movl %eax,%edx
8:  movl $K_JUMP,%eax
    xorl %r12d,%r12d
9:  retq
// Flags of integer operand eax:edx against zero
LxTestZero:
    cmpl $K_REG,%eax
    jne 1f
    movl %edx,%esi
    movl $(OP_W|0x85),%r8d
    jmp LxOp
1:  movl $ALU_CMP,%esi
    xorl %r9d,%r9d
    jmp LxAluConst
// Bits of a float operand -> rax
LxBits:
    cmpl $K_REG,%eax
    je 1f
    xorl %esi,%esi
    jmp LxLoad
1:  movl %edx,%esi
    xorl %edx,%edx
    movl $(OP_66|OP_W|OP_0F|0x7e),%r8d
    jmp LxOp

LxAnd:
    pushq %rcx
    callq LxCondition
    pushq %rdx
    movl 4(%rsp),%eax
    callq LxBind
    movl 8(%rsp),%eax
    incl %eax
    callq LxPrec
    callq LxCondition
    popq %rcx
    addq $8,%rsp
    pushq %rdx
    movl %edx,%eax
    callq LxChain
    popq %rdx
    shrq $32,%rdx
    shlq $32,%rdx
    orq %rax,%rdx
    movl $K_JUMP,%eax
    jmp LxNext
LxOr:
    pushq %rcx
    callq LxCondition
    callq LxWhenTrue
    pushq %rdx
    movl %edx,%eax
    callq LxBind
    movl 8(%rsp),%eax
    incl %eax
    callq LxPrec
    callq LxCondition
    popq %rcx
    addq $8,%rsp
    pushq %rdx
    shrq $32,%rcx
    movl 4(%rsp),%eax
    callq LxChain
    popq %rdx
    movl %edx,%edx
    shlq $32,%rax
    orq %rax,%rdx
    movl $K_JUMP,%eax
    jmp LxNext
// The condition rdx also jumps when it holds: nothing falls through
LxWhenTrue:
    movl %edx,%edi
    testl %edi,%edi
    jz 2f
    addq CODE(%r13),%rdi
    leaq 4(%rdi),%rax
    cmpq %rax,%r15
    jne 2f
    cmpl $0,(%rdi)
    jne 2f
    cmpb $0x0f,-2(%rdi)
    jne 2f
    movb -1(%rdi),%al
    andb $0xf0,%al
    cmpb $0x80,%al
    jne 2f
    xorb $1,-1(%rdi)            // one jump, turn it around
    movl %edx,%eax
    shrq $32,%rdx
    movl %edx,%ecx
    callq LxChain
    movq %rax,%rdx
    shlq $32,%rdx
    retq
2:  pushq %rdx
    xorl %ecx,%ecx
    callq LxJump
    movl 4(%rsp),%ecx
    callq LxChain
    popq %rdx
    movl %edx,%edx
    shlq $32,%rax
    orq %rax,%rdx
    retq

// A comparison or condition as 0 or 1 in a temporary
LxValue:
    cmpl $K_FLAGS,%eax
    jb 9f
    ja 5f
    callq LxRoom
    cmpl $CC_FEQ,%edx
    jb 3f
    je 1f
    BEGIN
    setp %cl
    setne %al
    orb %cl,%al
    END
    jmp 4f
1:  BEGIN
    setnp %cl
    sete %al
    andb %cl,%al
    END
    jmp 4f
3:  addl $0x90,%edx
    movb $0x0f,(%r15)
    movb %dl,1(%r15)
    movb $0xc0,2(%r15)
    addq $3,%r15
4:  BEGIN
    movzbl %al,%eax
    END
    callq LxTemp
    movl %eax,%esi
    movl $K_REG,%eax
    xorl %edx,%edx
    callq LxLoad
    jmp 8f
5:  pushq %rdx
    callq LxTemp
    popq %rdx
    pushq %rax
    pushq %rdx
    shrq $32,%rdx
    movl %edx,%eax
    callq LxBind
    movl 8(%rsp),%esi
    movl $1,%r9d
    callq LxConst
    xorl %ecx,%ecx
    callq LxJump
    popq %rdx
    pushq %rax
    movl %edx,%eax
    callq LxBind
    movl 8(%rsp),%esi
    xorl %r9d,%r9d
    callq LxConst
    popq %rax
    callq LxBind
    popq %rsi
8:  movl $K_REG,%eax
    movl %esi,%edx
    xorl %r12d,%r12d
9:  retq

// Integer operand as a float
LxToFloat:
    testl %r12d,%r12d
    jnz 9f
    cmpl $K_IMM,%eax
    jne 1f
    cvtsi2sdq %rdx,%xmm0
    movq %xmm0,%rdx
    jmp 8f
1:  pushq %rax
    pushq %rdx
    callq LxTempFloat
    movl %eax,%esi
    movl %eax,%edx
    movl $K_REG,%eax
    movl $(OP_0F|0x57),%r8d     // no wait for the old value
    callq LxOp
    popq %rdx
    popq %rax
    movl $(OP_F2|OP_W|OP_0F|0x2a),%r8d
    callq LxOp
    xorl %ecx,%ecx
    callq LxFree
    movl $K_REG,%eax
    movl %esi,%edx
8:  movl $TY_FLOAT,%r12d
9:  retq

// X_L op X_R
LxBinary:
    movl X_L+O_TYPE(%rbx),%eax
    orl X_R+O_TYPE(%rbx),%eax
    jz LxInteger
    callq LxGetLeft
    callq LxToFloat
    callq LxSetLeft
    callq LxGetRight
    callq LxToFloat
    callq LxSetRight
    movl X_OP(%rbx),%edi
    cmpl $TOK_EQEQ,%edi
    jb 1f
    cmpl $TOK_GE,%edi
    jbe LxFloatCompare
1:  cmpl $TOK_STAR,%edi
    jne 1f
    movq %r15,X_PSTART(%rbx)
    movl X_FFREE(%rbx),%eax
    movl %eax,X_PMASK(%rbx)
    movdqu X_L(%rbx),%xmm0
    movdqu %xmm0,X_PL(%rbx)
    movdqu X_R(%rbx),%xmm0
    movdqu %xmm0,X_PR(%rbx)
    movl $0x59,%r8d
    jmp 3f
1:  movl $0x5c,%r8d
    cmpl $TOK_MINUS,%edi
    je 4f
    movl $0x5e,%r8d
    cmpl $TOK_SLASH,%edi
    je 4f
    movl $0x58,%r8d
    cmpl $TOK_PLUS,%edi
    jne Lx_bail
3:  callq LxGetLeft
    callq LxIsTemp
    jc 4f
    callq LxGetRight
    callq LxIsTemp
    jnc 4f
    callq LxSwap
4:  orl $(OP_F2|OP_0F),%r8d
    pushq %r8
    callq LxGetLeft
    callq LxIsTemp
    movl %edx,%esi
    jc 5f
    callq LxTempFloat
    movl %eax,%esi
    callq LxGetLeft
    callq LxLoadFloat
5:  callq LxGetRight
    cmpl $K_IMM,%eax
    jne 6f
    pushq %rsi
    movl $1,%esi
    callq LxLoadFloat
    popq %rsi
    movl $K_REG,%eax
    movl $1,%edx
6:  popq %r8
    callq LxOp
    movl $TY_FLOAT,%ecx
    callq LxFree
    cmpb $0x59,%r8b
    jne 7f
    movq %r15,X_PRODUCT(%rbx)
7:  movl $K_REG,%eax
    movl %esi,%edx
    movl $TY_FLOAT,%r12d
    retq

// The larger operand comes first, so that an unordered pair fails the test
LxFloatCompare:
    cmpl $TOK_LT,%edi
    je 1f
    cmpl $TOK_LE,%edi
    jne 2f
1:  callq LxSwap
2:  callq LxGetLeft
    cmpl $K_REG,%eax
    movl %edx,%esi
    je 3f
    movl $1,%esi
    callq LxLoadFloat
3:  callq LxGetRight
    cmpl $K_IMM,%eax
    jne 4f
    pushq %rsi
    xorl %esi,%esi
    callq LxLoadFloat
    popq %rsi
    movl $K_REG,%eax
    xorl %edx,%edx
4:  movl $(OP_66|OP_0F|0x2e),%r8d
    callq LxOp
    movl $TY_FLOAT,%ecx
    callq LxFree
    callq LxGetLeft
    callq LxFree
    movl X_OP(%rbx),%eax
    leaq LxFloatCodes(%rip),%rdx
    jmp LxCompared
LxIntCodes: .byte 4,5,12,14,15,13
LxFloatCodes: .byte CC_FEQ,CC_FNE,7,3,7,3
LxMirrored: .byte TOK_EQEQ,TOK_NEQ,TOK_GT,TOK_GE,TOK_LT,TOK_LE
LxCompared:
    movzbl -TOK_EQEQ(%rdx,%rax),%edx
    movl $K_FLAGS,%eax
    xorl %r12d,%r12d
    retq

// c + a*b and c - a*b round once where the one-pass generator does it.
// The product was just written and its operands are still in place.
// CF set: not such an operation.
LxFuse:
    cmpq %r15,X_PRODUCT(%rbx)
    jne 8f
    cmpl $TY_FLOAT,X_L+O_TYPE(%rbx)
    jne 8f
    movl X_OP(%rbx),%eax
    cmpl $TOK_PLUS,%eax
    je 1f
    cmpl $TOK_MINUS,%eax
    jne 8f
    // Without the instruction the first version stays. An ahead-of-time
    // program keeps both and finds out where it runs (LxSelect).
1:  movl $1,X_FUSED_CODE(%rbx)
    testl $RX_EMIT,FEATURES(%r13)
    jnz 1f
    callq _rx_fma_state
    cmpl $2,%eax
    jne Lx_bail
1:
    movq X_PSTART(%rbx),%r15
    movl X_PMASK(%rbx),%eax
    movl %eax,X_FFREE(%rbx)
    callq LxGetLeft
    callq LxIsTemp
    movl %edx,%esi
    jc 2f
    callq LxTempFloat
    movl %eax,%esi
    callq LxGetLeft
    callq LxLoadFloat
2:  pushq %rsi
    cmpl $K_REG,X_PL+O_KIND(%rbx)
    je 3f
    movdqu X_PL(%rbx),%xmm0     // one of them has to be a register
    movdqu X_PR(%rbx),%xmm1
    movdqu %xmm1,X_PL(%rbx)
    movdqu %xmm0,X_PR(%rbx)
3:  movl X_PL+O_KIND(%rbx),%eax
    movq X_PL+O_VALUE(%rbx),%rdx
    cmpl $K_REG,%eax
    je 4f
    xorl %esi,%esi
    callq LxLoadFloat
    xorl %edx,%edx
4:  pushq %rdx
    movl X_PR+O_KIND(%rbx),%eax
    movq X_PR+O_VALUE(%rbx),%rdx
    cmpl $K_REG,%eax
    je 5f
    movl $1,%esi
    callq LxLoadFloat
    movl $1,%edx
5:  popq %rdi
    popq %rsi
    // vfmadd231sd or vfnmadd231sd xmm(edx), xmm(edi), xmm(esi)
    callq LxRoom
    movb $0xc4,(%r15)
    movl $0xe2,%eax
    btl $3,%esi
    jnc 6f
    btrl $7,%eax
6:  btl $3,%edx
    jnc 6f
    btrl $5,%eax
6:  movb %al,1(%r15)
    movl %edi,%eax
    notl %eax
    andl $15,%eax
    leal 0x81(,%rax,8),%eax
    movb %al,2(%r15)
    movb $0xb9,%al
    cmpl $TOK_PLUS,X_OP(%rbx)
    je 6f
    movb $0xbd,%al
6:  movb %al,3(%r15)
    movl %esi,%eax
    andl $7,%eax
    movl %edx,%ecx
    andl $7,%ecx
    leal 0xc0(%rcx,%rax,8),%eax
    movb %al,4(%r15)
    addq $5,%r15
    pushq %rsi
    movl X_PL+O_KIND(%rbx),%eax
    movq X_PL+O_VALUE(%rbx),%rdx
    movl $TY_FLOAT,%ecx
    callq LxFree
    movl X_PR+O_KIND(%rbx),%eax
    movq X_PR+O_VALUE(%rbx),%rdx
    callq LxFree
    movq $0,X_PRODUCT(%rbx)
    popq %rdx
    movl $K_REG,%eax
    movl $TY_FLOAT,%r12d
    clc
    retq
8:  stc
    retq

LxInteger:
    movl X_OP(%rbx),%edi
    cmpl $TOK_EQEQ,%edi
    jb 1f
    cmpl $TOK_GE,%edi
    jbe LxIntCompare
1:  cmpl $TOK_SHL,%edi
    je LxShift
    cmpl $TOK_SHR,%edi
    je LxShift
    cmpl $TOK_SLASH,%edi
    je LxDivide
    cmpl $TOK_PERCENT,%edi
    je LxDivide
    movl X_L+O_KIND(%rbx),%eax
    orl X_R+O_KIND(%rbx),%eax
    jz LxFold
    cmpl $TOK_MINUS,%edi
    je 3f
    // The rest commutes: a constant goes right, a temporary left
    cmpl $K_IMM,X_L+O_KIND(%rbx)
    je 2f
    callq LxGetLeft
    callq LxIsTemp
    jc 3f
    callq LxGetRight
    callq LxIsTemp
    jnc 3f
2:  callq LxSwap
3:  movl X_OP(%rbx),%edi
    cmpl $TOK_STAR,%edi
    jne 4f
    callq LxGetRight
    cmpl $K_IMM,%eax
    jne 4f
    movslq %edx,%rax
    cmpq %rax,%rdx
    je LxTimesConst
4:  callq LxLeftTemp
    pushq %rsi
    callq LxGetRight
    leaq LxAlu(%rip),%rdi
5:  movl (%rdi),%ecx
    testl %ecx,%ecx
    jz Lx_bail
    cmpl X_OP(%rbx),%ecx
    je 6f
    addq $12,%rdi
    jmp 5b
6:  cmpl $K_IMM,%eax
    jne 8f
    movslq %edx,%rax
    cmpq %rax,%rdx
    jne 7f
    movl 4(%rdi),%esi
    cmpl $-1,%esi
    je 7f
    movl %edx,%r9d
    movl $K_REG,%eax
    movl (%rsp),%edx
    callq LxAluConst
    jmp 9f
7:  pushq %rdi
    movq %rdx,%r9
    xorl %esi,%esi
    callq LxConst
    popq %rdi
    movl $K_REG,%eax
    xorl %edx,%edx
8:  movl 8(%rdi),%r8d
    movl (%rsp),%esi
    callq LxOp
    xorl %ecx,%ecx
    callq LxFree
9:  popq %rdx
    movl $K_REG,%eax
    xorl %r12d,%r12d
    retq
LxAlu:
    .long TOK_PLUS,ALU_ADD,OP_W|0x03
    .long TOK_MINUS,ALU_SUB,OP_W|0x2b
    .long TOK_AMP,ALU_AND,OP_W|0x23
    .long TOK_CARET,ALU_XOR,OP_W|0x33
    .long TOK_STAR,-1,OP_W|OP_0F|0xaf
    .long 0
// Left operand in a temporary of its own -> esi
LxLeftTemp:
    callq LxGetLeft
    callq LxIsTemp
    movl %edx,%esi
    jc 1f
    callq LxTemp
    movl %eax,%esi
    callq LxGetLeft
    callq LxLoad
1:  retq
LxFold:
    movq X_L+O_VALUE(%rbx),%rdx
    movq X_R+O_VALUE(%rbx),%rcx
    cmpl $TOK_PLUS,%edi
    jne 1f
    addq %rcx,%rdx
    jmp 9f
1:  cmpl $TOK_MINUS,%edi
    jne 1f
    subq %rcx,%rdx
    jmp 9f
1:  cmpl $TOK_STAR,%edi
    jne 1f
    imulq %rcx,%rdx
    jmp 9f
1:  cmpl $TOK_AMP,%edi
    jne 1f
    andq %rcx,%rdx
    jmp 9f
1:  cmpl $TOK_CARET,%edi
    jne Lx_bail
    xorq %rcx,%rdx
9:  movl $K_IMM,%eax
    retq
// imul temporary, operand, constant
LxTimesConst:
    callq LxGetLeft
    callq LxFree
    callq LxTemp
    movl %eax,%esi
    callq LxGetLeft
    movslq X_R+O_VALUE(%rbx),%r9
    movsbq %r9b,%rcx
    movl $(OP_W|0x69),%r8d
    cmpq %rcx,%r9
    jne 1f
    movl $(OP_W|0x6b),%r8d
    callq LxOp
    movb %r9b,(%r15)
    incq %r15
    jmp 2f
1:  callq LxOp
    movl %r9d,(%r15)
    addq $4,%r15
2:  movl %esi,%edx
    movl $K_REG,%eax
    xorl %r12d,%r12d
    retq

LxShift:
    callq LxLeftTemp
    pushq %rsi
    callq LxGetRight
    movl $4,%esi
    cmpl $TOK_SHL,X_OP(%rbx)
    je 1f
    movl $7,%esi
1:  cmpl $K_IMM,%eax
    jne 2f
    andl $63,%edx
    movl %edx,%r9d
    movl $K_REG,%eax
    movl (%rsp),%edx
    movl $(OP_W|0xc1),%r8d
    callq LxOp
    movb %r9b,(%r15)
    incq %r15
    jmp 3f
2:  pushq %rsi
    movl $1,%esi
    callq LxLoad
    callq LxGetRight
    callq LxFree
    popq %rsi
    movl $K_REG,%eax
    movl (%rsp),%edx
    movl $(OP_W|0xd3),%r8d
    callq LxOp
3:  popq %rdx
    movl $K_REG,%eax
    xorl %r12d,%r12d
    retq

LxDivide:
    callq LxGetRight
    cmpl $K_IMM,%eax
    jne 3f
    testq %rdx,%rdx
    jz Lx_bail
    cmpq $-1,%rdx
    je Lx_bail
    callq LxPowerOfTwo
    jnc LxDivideShift
    cmpq $3,%rdx
    jge LxDivideConst
    callq LxGetLeft
    xorl %esi,%esi
    callq LxLoad
    movq X_R+O_VALUE(%rbx),%r9
    movl $1,%esi
    callq LxConst
    BEGIN
    cqto
    idivq %rcx
    END
    jmp 4f
3:  movl $1,%esi
    callq LxLoad
    callq LxGetLeft
    xorl %esi,%esi
    callq LxLoad
    BEGIN
    testq %rcx,%rcx
    END
    movl $0x84,%ecx
    callq LxJump
    movl X_FAULT(%rbx),%ecx
    callq LxChain
    movl %eax,X_FAULT(%rbx)
    BEGIN
    cmpq $-1,%rcx
    jne 1f
    negq %rax
    xorl %edx,%edx
    jmp 2f
1:  cqto
    idivq %rcx
2:
    END
4:  callq LxGetRight
    callq LxFree
    callq LxGetLeft
    callq LxFree
    callq LxTemp
    movl %eax,%esi
    xorl %edx,%edx
    cmpl $TOK_PERCENT,X_OP(%rbx)
    jne 5f
    movl $2,%edx
5:  movl $K_REG,%eax
    callq LxLoad
    movl %esi,%edx
    movl $K_REG,%eax
    xorl %r12d,%r12d
    retq
// CF clear when rdx is 2..2^62 and a power of two
LxPowerOfTwo:
    cmpq $2,%rdx
    jl 1f
    leaq -1(%rdx),%rcx
    testq %rdx,%rcx
    jnz 1f
    clc
    retq
1:  stc
    retq
// Rounding towards zero: add 2^k-1 to a negative dividend first
LxDivideShift:
    callq LxLeftTemp
    pushq %rsi
    movl $K_REG,%eax
    movl %esi,%edx
    xorl %esi,%esi
    callq LxLoad
    bsfq X_R+O_VALUE(%rbx),%r9
    BEGIN
    cqto
    END
    movl $5,%esi                // shr rdx, 64-k
    movl $K_REG,%eax
    movl $2,%edx
    movl $(OP_W|0xc1),%r8d
    callq LxOp
    movl $64,%eax
    subl %r9d,%eax
    movb %al,(%r15)
    incq %r15
    movl (%rsp),%esi
    movl $K_REG,%eax
    movl $2,%edx
    movl $(OP_W|0x03),%r8d      // add temporary, rdx
    callq LxOp
    cmpl $TOK_PERCENT,X_OP(%rbx)
    je 1f
    movl $7,%esi
    movl (%rsp),%edx
    movl $(OP_W|0xc1),%r8d
    callq LxOp
    movb %r9b,(%r15)
    incq %r15
    jmp 2f
    // (x + bias) mod 2^k - bias
1:  movq X_R+O_VALUE(%rbx),%r9
    decq %r9
    movslq %r9d,%rax
    cmpq %rax,%r9
    jne 3f
    movl $ALU_AND,%esi
    movl $K_REG,%eax
    movl (%rsp),%edx
    callq LxAluConst
    jmp 4f
3:  xorl %esi,%esi
    callq LxConst
    movl (%rsp),%esi
    movl $K_REG,%eax
    xorl %edx,%edx
    movl $(OP_W|0x23),%r8d
    callq LxOp
4:  movl (%rsp),%esi
    movl $K_REG,%eax
    movl $2,%edx
    movl $(OP_W|0x2b),%r8d
    callq LxOp
2:  popq %rdx
    movl $K_REG,%eax
    xorl %r12d,%r12d
    retq

// n / d and n % d for a constant d >= 3 that is no power of two: the upper
// half of n * M, shifted by s and corrected by one for negative n
LxDivideConst:
    callq LxMagic
    pushq %rcx                  // s
    pushq %rax                  // M
    callq LxLeftTemp
    pushq %rsi
    movq 8(%rsp),%r9
    xorl %esi,%esi
    callq LxConst
    movl $5,%esi                // imul: rdx:rax = rax * n
    movl $K_REG,%eax
    movl (%rsp),%edx
    movl $(OP_W|0xf7),%r8d
    callq LxOp
    cmpq $0,8(%rsp)
    jge 1f
    movl $2,%esi                // M stands for M - 2^64: add n back
    movl $(OP_W|0x03),%r8d
    callq LxOp
1:  movl 16(%rsp),%r9d
    testl %r9d,%r9d
    jz 2f
    movl $7,%esi                // sar rdx, s
    movl $K_REG,%eax
    movl $2,%edx
    movl $(OP_W|0xc1),%r8d
    callq LxOp
    movb %r9b,(%r15)
    incq %r15
2:  movl $K_REG,%eax
    movl (%rsp),%edx
    xorl %esi,%esi
    callq LxLoad
    BEGIN
    shrq $63,%rax
    addq %rax,%rdx
    END
    cmpl $TOK_PERCENT,X_OP(%rbx)
    je 3f
    movl (%rsp),%esi
    movl $K_REG,%eax
    movl $2,%edx
    callq LxLoad
    jmp 6f
3:  movq X_R+O_VALUE(%rbx),%r9  // n - n / d * d
    movslq %r9d,%rax
    cmpq %rax,%r9
    jne 4f
    xorl %esi,%esi
    movl $K_REG,%eax
    movl $2,%edx
    movl $(OP_W|0x69),%r8d
    callq LxOp
    movl %r9d,(%r15)
    addq $4,%r15
    jmp 5f
4:  xorl %esi,%esi
    callq LxConst
    BEGIN
    imulq %rdx,%rax
    END
5:  movl (%rsp),%esi
    movl $K_REG,%eax
    xorl %edx,%edx
    movl $(OP_W|0x2b),%r8d
    callq LxOp
6:  popq %rdx
    addq $16,%rsp
    movl $K_REG,%eax
    xorl %r12d,%r12d
    retq
// rdx = d >= 3 -> rax = M, ecx = s: the smallest multiplier that is exact
// for every dividend (Warren, signed division by a constant)
LxMagic:
    pushq %r12
    pushq %r14
    movq %rdx,%r8               // d
    movabsq $0x8000000000000000,%r14
    movq %r14,%rax
    xorl %edx,%edx
    divq %r8
    movq %rax,%r11              // q2 = 2^63 / d
    movq %rdx,%rsi              // r2
    leaq -1(%r14),%r9
    subq %rdx,%r9               // nc = 2^63 - 1 - 2^63 mod d
    movq %r14,%rax
    xorl %edx,%edx
    divq %r9
    movq %rax,%r10              // q1 = 2^63 / nc
    movq %rdx,%rdi              // r1
    movl $-1,%ecx
1:  incl %ecx
    addq %r10,%r10
    addq %rdi,%rdi
    cmpq %r9,%rdi
    jb 2f
    incq %r10
    subq %r9,%rdi
2:  addq %r11,%r11
    addq %rsi,%rsi
    cmpq %r8,%rsi
    jb 3f
    incq %r11
    subq %r8,%rsi
3:  movq %r8,%rax
    subq %rsi,%rax
    cmpq %rax,%r10
    jb 1b
    jne 4f
    testq %rdi,%rdi
    jz 1b
4:  leaq 1(%r11),%rax
    popq %r14
    popq %r12
    retq

LxIntCompare:
    cmpl $K_IMM,X_L+O_KIND(%rbx)
    jne 1f
    callq LxSwap
    movl X_OP(%rbx),%eax
    leaq LxMirrored(%rip),%rdx
    movzbl -TOK_EQEQ(%rdx,%rax),%eax
    movl %eax,X_OP(%rbx)
1:  callq LxGetRight
    cmpl $K_IMM,%eax
    jne 3f
    movslq %edx,%rax
    cmpq %rax,%rdx
    jne 2f
    testl %edx,%edx
    movl %edx,%r9d
    callq LxGetLeft
    cmpl $K_IMM,%eax
    je 3f
    testl %r9d,%r9d
    jnz 4f
    callq LxTestZero
    jmp 6f
4:  movl $ALU_CMP,%esi
    callq LxAluConst
    jmp 6f
2:  movq %rdx,%r9
    xorl %esi,%esi
    callq LxConst
    movl $K_REG,X_R+O_KIND(%rbx)
    movq $0,X_R+O_VALUE(%rbx)
3:  callq LxGetLeft
    movl %edx,%esi
    cmpl $K_REG,%eax
    je 5f
    movl $1,%esi
    callq LxLoad
5:  callq LxGetRight
    cmpl $K_IMM,%eax
    jne 5f
    pushq %rsi
    xorl %esi,%esi
    callq LxLoad
    popq %rsi
    movl $K_REG,%eax
    xorl %edx,%edx
5:  movl $(OP_W|0x3b),%r8d
    callq LxOp
6:  callq LxGetRight
    callq LxFree
    callq LxGetLeft
    callq LxFree
    movl X_OP(%rbx),%eax
    leaq LxIntCodes(%rip),%rdx
    jmp LxCompared

LxUnary:
    callq LxOperand
    movq $0,X_PRODUCT(%rbx)
    movl (%r14),%ecx
    cmpl $TOK_DOT,%ecx
    je Lx_bail
    cmpl $TOK_LBRACKET,%ecx
    je Lx_bail
    cmpl $TOK_LPAREN,%ecx
    je Lx_bail
    cmpl $TOK_QUESTION,%ecx
    je Lx_bail
    cmpl $TOK_KW_IS,%ecx
    je Lx_bail
    cmpl $TOK_KW_AS,%ecx
    je Lx_bail
    retq
LxOperand:
    movl (%r14),%ecx
    movq 8(%r14),%rdx
    NEXT
    movl $K_IMM,%eax
    xorl %r12d,%r12d
    cmpl $TOK_INT,%ecx
    je 9f
    cmpl $TOK_FLOAT,%ecx
    jne 1f
    movl $TY_FLOAT,%r12d
    retq
1:  movl $1,%edx
    cmpl $TOK_KW_TRUE,%ecx
    je 9f
    xorl %edx,%edx
    cmpl $TOK_KW_FALSE,%ecx
    je 9f
    cmpl $TOK_IDENT,%ecx
    je LxVariable
    cmpl $TOK_MINUS,%ecx
    je LxNegate
    cmpl $TOK_TILDE,%ecx
    je LxComplement
    cmpl $TOK_BANG,%ecx
    je LxNot
    cmpl $TOK_LPAREN,%ecx
    je LxGroup
    cmpl $TK_LEN,%ecx
    je LxLength
    cmpl $TK_INT_CAST,%ecx
    jb Lx_bail
    cmpl $TK_SQRT,%ecx
    ja Lx_bail
    pushq %rcx
    X_NEXT_IS(TOK_LPAREN)
    callq LxGroup
    callq LxValue
    popq %rcx
    cmpl $TK_FLOAT_CAST,%ecx
    je LxToFloat
    cmpl $TK_INT_CAST,%ecx
    je LxToInt
    cmpl $TK_SQRT,%ecx
    je LxRoot
    jmp LxAbs
9:  retq
LxGroup:
    callq LxExpr
    X_NEXT_IS(TOK_RPAREN)
    retq

LxVariable:
    movq -8(%r14),%rax
    cmpl $0,X_INLINE(%rbx)
    jne LxArgument
    cmpl $TOK_LPAREN,(%r14)
    je LxCall
    // LxBuffer declines virtual batches. Keep the checked scalar loop.
    callq LlookupValue
    testl %eax,%eax
    js Lx_bail
    btq %rax,MOVED(%rbp)
    jc Lx_bail
    movl %eax,%edx
    shll $4,%edx
    movl SLOTS+TYPE(%rbp,%rdx),%r12d
    cmpl $TY_FLOAT,%r12d
    jbe LxSlot
    cmpl $TOK_DOT,(%r14)
    je LxReadField
    cmpl $TOK_LBRACKET,(%r14)
    jne Lx_bail
    NEXT
    callq LxBuffer
    pushq %rax
    pushq %r12
    callq LxIndex
    popq %rcx
    popq %rdi
    jmp LxReadElement
// rax = a name in a function written out in place: one of its parameters
LxArgument:
    movl X_INLINE(%rbx),%ecx
    leaq X_ARGS(%rbx),%rsi
1:  decl %ecx
    jz Lx_bail
    cmpq %rax,ARG_NAME(%rsi)
    je 2f
    addq $ARG_SIZE,%rsi
    jmp 1b
2:  movl ARG_KIND(%rsi),%eax
    movl ARG_TYPE(%rsi),%r12d
    movq ARG_VALUE(%rsi),%rdx
    cmpl $K_MEM,%eax
    jne 3f
    pushq %rdx
    movl %edx,%eax
    callq LxTouch
    popq %rdx
    movl $K_MEM,%eax
3:  retq

// A call of a function that is nothing but one expression over parameters
// of declared types int and float: the expression takes its place. rax =
// the name, cursor at the parenthesis.
#define CALL_COUNT (ARG_LIMIT*ARG_SIZE)
#define CALL_FN (CALL_COUNT+8)
#define CALL_PARAM (CALL_FN+8)
#define CALL_SIZE (CALL_PARAM+8)
LxCall:
    cmpq STACK_FLOOR(%r13),%rsp
    jbe Lx_bail
    movq %rax,%rdx
    callq Llookup
    testl %eax,%eax
    jns Lx_bail
    movq -8(%r14),%rdx
    callq LfindFn
    testq %rax,%rax
    jz Lx_bail
    movzbl F_ASYNC(%rax),%ecx
    orb F_LAMBDA(%rax),%cl
    orb F_VIRTUAL(%rax),%cl
    orq F_TPARAMS(%rax),%rcx
    jnz Lx_bail
    movl $1,X_CALLS(%rbx)
    subq $CALL_SIZE,%rsp
    movq %rax,CALL_FN(%rsp)
    movq $0,CALL_COUNT(%rsp)
    NEXT
    cmpl $TOK_RPAREN,(%r14)
    je 2f
1:  cmpq $ARG_LIMIT,CALL_COUNT(%rsp)
    jae Lx_bail
    callq LxExpr
    callq LxValue
    imulq $ARG_SIZE,CALL_COUNT(%rsp),%rcx
    movl %eax,ARG_KIND(%rsp,%rcx)
    movl %r12d,ARG_TYPE(%rsp,%rcx)
    movq %rdx,ARG_VALUE(%rsp,%rcx)
    incq CALL_COUNT(%rsp)
    cmpl $TOK_COMMA,(%r14)
    jne 2f
    NEXT
    jmp 1b
2:  X_NEXT_IS(TOK_RPAREN)
    movq CALL_FN(%rsp),%rax
    movzwl F_COUNT(%rax),%ecx
    cmpq CALL_COUNT(%rsp),%rcx
    jne Lx_bail
    movq F_PARAMS(%rax),%rax
    movq %rax,CALL_PARAM(%rsp)
    // Names and types: name ':' int or float, then ',' or ')'
    xorl %ecx,%ecx
3:  cmpq CALL_COUNT(%rsp),%rcx
    je 6f
    pushq %rcx
    movq CALL_PARAM+8(%rsp),%rdi
    addq $(4*STEP),CALL_PARAM+8(%rsp)
    imulq $ARG_SIZE,%rcx,%rcx
    leaq 8(%rsp,%rcx),%rsi
    cmpl $TOK_IDENT,(%rdi)
    jne Lx_bail
    cmpl $TOK_COLON,STEP(%rdi)
    jne Lx_bail
    movq 8(%rdi),%rax
    movq %rax,ARG_NAME(%rsi)
    movl (3*STEP)(%rdi),%eax
    cmpl $TOK_COMMA,%eax
    je 4f
    cmpl $TOK_RPAREN,%eax
    jne Lx_bail
4:  movl (2*STEP)(%rdi),%ecx
    subl $TK_INT_CAST,%ecx
    cmpl $1,%ecx
    ja Lx_bail
    cmpl ARG_TYPE(%rsi),%ecx
    je 5f
    testl %ecx,%ecx
    jz Lx_bail
    movl ARG_KIND(%rsi),%eax
    movq ARG_VALUE(%rsi),%rdx
    xorl %r12d,%r12d
    pushq %rsi
    callq LxToFloat
    popq %rsi
    movl %eax,ARG_KIND(%rsi)
    movl %r12d,ARG_TYPE(%rsi)
    movq %rdx,ARG_VALUE(%rsi)
5:  popq %rcx
    incq %rcx
    jmp 3b
    // The temporaries among them are not to be computed in
6:  xorl %r8d,%r8d
    leaq X_ARGS(%rbx),%rdi
    movq %rsp,%rsi
    movl $(ARG_LIMIT*ARG_SIZE/8),%ecx
    rep movsq
    leaq X_ARGS(%rbx),%rsi
7:  cmpq CALL_COUNT(%rsp),%r8
    je 9f
    movl ARG_KIND(%rsi),%eax
    movl ARG_TYPE(%rsi),%ecx
    movq ARG_VALUE(%rsi),%rdx
    callq LxIsTemp
    jnc 8f
    shll $2,%ecx                // integers, or floats four bytes on
    btrl %edx,X_ITEMPS(%rbx,%rcx)
    btsl %edx,X_PINS(%rbx,%rcx)
8:  addq $ARG_SIZE,%rsi
    incl %r8d
    jmp 7b
9:  incl %r8d
    movl %r8d,X_INLINE(%rbx)
    movq CALL_FN(%rsp),%rax
    pushq %r14
    movq F_BODY(%rax),%r14
    X_NEXT_IS(TOK_LBRACE)
    cmpl $TOK_KW_RETURN,(%r14)
    jne 1f
    NEXT
1:  callq LxExpr
    callq LxValue
    cmpl $TOK_SEMI,(%r14)
    jne 2f
    NEXT
2:  cmpl $TOK_RBRACE,(%r14)
    jne Lx_bail
    popq %r14
    movl $0,X_INLINE(%rbx)
    movq CALL_FN(%rsp),%rcx
    movl F_DECLARED(%rcx),%ecx
    cmpl $-1,%ecx
    je 3f
    cmpl %r12d,%ecx
    je 3f
    cmpl $TY_FLOAT,%ecx
    jne Lx_bail
    callq LxToFloat
    // Give the arguments back, except for one that is the result
3:  movq CALL_COUNT(%rsp),%r8
    movq %rsp,%rsi
4:  decl %r8d
    js 6f
    cmpl $K_REG,ARG_KIND(%rsi)
    jne 5f
    movl ARG_TYPE(%rsi),%ecx
    movq ARG_VALUE(%rsi),%rdi
    shll $2,%ecx
    btrl %edi,X_PINS(%rbx,%rcx)
    jnc 5f
    btsl %edi,X_ITEMPS(%rbx,%rcx)
    btsl %edi,X_IFREE(%rbx,%rcx)
    cmpl $K_REG,%eax
    jne 5f
    cmpl %edi,%edx
    jne 5f
    cmpl %r12d,ARG_TYPE(%rsi)
    jne 5f
    btrl %edi,X_IFREE(%rbx,%rcx)
5:  addq $ARG_SIZE,%rsi
    jmp 4b
6:  addq $CALL_SIZE,%rsp
    retq

// A number in a structure that was there before the loop. The structure
// stays where it is and its fields stay in memory: another variable may
// refer to the same one.
LxReadField:
    callq LxField
    pushq %rdi
    pushq %r9
    testl %r12d,%r12d
    jnz 1f
    callq LxTemp
    movl $OP_LOAD,%r8d
    jmp 2f
1:  callq LxTempFloat
    movl $OP_FLOAD,%r8d
2:  movl %eax,%esi
    popq %r9
    popq %rax
    callq LxStructure
    callq LxFieldOp
    movl %esi,%edx
    movl $K_REG,%eax
    retq
// eax = slot of a structure of type r12d, cursor at the dot -> edi = the
// slot, r9d = offset of the field, r12d = its type, int or float
LxField:
    btq %rax,X_LIVE(%rbx)
    jnc Lx_bail
    btsq %rax,X_REFS(%rbx)
    pushq %rax
    NEXT
    cmpl $TOK_IDENT,(%r14)
    jne Lx_bail
    movl %r12d,%edi
    andl $~TY_CONST,%edi
    subl $TY_STRUCT_BASE,%edi
    cmpl NSTRUCTS(%r13),%edi
    jae Lx_bail
    imull $STRUCT_SIZE,%edi,%edi
    leaq STRUCTS(%r13,%rdi),%rdi
    cmpl $0,ST_KIND(%rdi)
    jne Lx_bail
    movq 8(%r14),%rdx
    NEXT
    // Anything but a field, such as a method, is left to the first version
    xorl %eax,%eax
1:  cmpl ST_COUNT(%rdi),%eax
    jae Lx_bail
    movl %eax,%ecx
    shll $4,%ecx
    cmpq ST_FIELDS(%rdi,%rcx),%rdx
    je 2f
    incl %eax
    jmp 1b
2:  movl ST_FIELDS+8(%rdi,%rcx),%r12d
    cmpl $TY_FLOAT,%r12d
    ja Lx_bail
    leal 8(,%rax,8),%r9d
    popq %rdi
    retq
// eax = slot of a structure -> edi = register that points to it. Keeps esi,
// r8d and r9d.
LxStructure:
    pushq %rsi
    pushq %r8
    callq LxSlot
    movl %edx,%edi
    cmpl $K_REG,%eax
    je 1f
    movl $2,%esi
    pushq %r9
    callq LxLoad
    popq %r9
    movl $2,%edi
1:  popq %r8
    popq %rsi
    retq
// eax = slot of type r12d: a buffer, string or array of numbers that was
// there before the loop, whose data and length therefore never change in
// it. r12d loses TY_CONST.
LxBuffer:
    andl $~TY_CONST,%r12d
    cmpl $TY_F32_BUF,%r12d
    je 1f
    cmpl $TY_STR,%r12d
    je 1f
    cmpl $ARRAY_BASE,%r12d
    je 1f
    cmpl $(ARRAY_BASE+TY_FLOAT),%r12d
    je 1f
    cmpl $TY_I64_BUF,%r12d
    jb Lx_bail
    cmpl $TY_U8_BUF,%r12d
    ja Lx_bail
1:  btq %rax,X_LIVE(%rbx)
    jnc Lx_bail
    btsq %rax,X_REFS(%rbx)
    pushq %rax
    addl $V_DATA,%eax
    callq LxTouch
    popq %rax
    retq
// An index and the closing bracket
LxIndex:
    callq LxExpr
    callq LxValue
    testl %r12d,%r12d
    jnz Lx_bail
    X_NEXT_IS(TOK_RBRACKET)
    retq
LxLength:
    cmpl $0,X_INLINE(%rbx)
    jne Lx_bail
    X_NEXT_IS(TOK_LPAREN)
    movq 8(%r14),%rax
    X_NEXT_IS(TOK_IDENT)
    callq LlookupValue
    testl %eax,%eax
    js Lx_bail
    btq %rax,MOVED(%rbp)
    jc Lx_bail
    movl %eax,%edx
    shll $4,%edx
    movl SLOTS+TYPE(%rbp,%rdx),%r12d
    callq LxBuffer
    X_NEXT_IS(TOK_RPAREN)
    xorl %r12d,%r12d
    movl %eax,%edx
    movzbl X_REG+V_LEN(%rbx,%rax),%ecx
    movl $K_REG,%eax
    cmpl $V_NONE,%ecx
    je 1f
    movl %ecx,%edx
    retq
1:  pushq %rdx
    callq LxTemp
    popq %rdx
    pushq %rax
    movl $K_MEM,%eax
    movl $2,%esi
    callq LxLoad
    popq %rsi
    pushq %rsi
    movl $OP_LOAD,%r8d
    callq LxHeaderOp
    popq %rdx
    movl $K_REG,%eax
    xorl %r12d,%r12d
    retq
// Operation r8d on register esi and the word at rdx
LxHeaderOp:
    callq LxRoom
    callq LxPrefixes
    callq LxOpcode
    movl %esi,%ecx
    andl $7,%ecx
    leal 2(,%rcx,8),%ecx
    movb %cl,(%r15)
    incq %r15
    retq
// Compare index register esi with the length of the buffer in slot edi and
// jump past the access if it is out of range. -> edi = register of the
// data, eax = the short jump. Uses rcx and rdx of the generated code.
LxCheck:
    movl %edi,%r11d
    movzbl X_REG+V_LEN(%rbx,%rdi),%edx
    cmpl $V_NONE,%edx
    je 1f
    pushq %rdi
    movl $K_REG,%eax
    movl $(OP_W|0x3b),%r8d
    callq LxOp
    popq %rdi
    movzbl X_REG+V_DATA(%rbx,%rdi),%edi
    jmp 2f
1:  pushq %rsi
    movl $K_MEM,%eax
    movl %edi,%edx
    movl $2,%esi
    callq LxLoad
    popq %rsi
    movl $(OP_W|0x3b),%r8d
    callq LxHeaderOp
    pushq %rsi
    callq LxData
    popq %rsi
    movl $2,%edi
2:  movb $0x73,(%r15)
    addq $2,%r15
    movq %r15,%rax
    retq
// rdx = header of the buffer in slot r11d -> its first element. The flags
// of the bounds check have to survive this.
LxData:
    shll $4,%r11d
    movl SLOTS+TYPE(%rbp,%r11),%r11d
    andl $~TY_CONST,%r11d
    cmpl $TY_STR,%r11d
    je 1f
    BEGIN
    movq BUF_DATA(%rdx),%rdx
    END
    retq
1:  BEGIN
    leaq 8(%rdx),%rdx           // a string follows its length
    END
    retq
// The short jump rax ends here
LxPast:
    movq %r15,%rcx
    subq %rax,%rcx
    movb %cl,-1(%rax)
    retq
// Index operand eax:edx -> register esi, itself or rax
LxIndexRegister:
    movl %edx,%esi
    cmpl $K_REG,%eax
    je 1f
    xorl %esi,%esi
    jmp LxLoad
1:  retq
// Element of the buffer in slot edi, type ecx, at index eax:edx. Reading
// out of range gives zero.
LxReadElement:
    pushq %rax
    pushq %rdx
    pushq %rcx
    pushq %rdi
    cmpl $TY_F64_BUF,%ecx
    je 1f
    cmpl $TY_F32_BUF,%ecx
    je 1f
    cmpl $(ARRAY_BASE+TY_FLOAT),%ecx
    je 1f
    callq LxTemp
    pushq %rax
    movl %eax,%esi
    xorl %r9d,%r9d
    callq LxConst
    movl $OP_LOAD,%r8d
    xorl %r12d,%r12d
    jmp 2f
1:  callq LxTempFloat
    pushq %rax
    movl %eax,%esi
    movl %eax,%edx
    movl $K_REG,%eax
    movl $(OP_0F|0x57),%r8d
    callq LxOp
    movl $OP_FLOAD,%r8d
    movl $TY_FLOAT,%r12d
2:  pushq %r8
    movq 32(%rsp),%rdx
    movl 40(%rsp),%eax
    callq LxIndexRegister
    movl 16(%rsp),%edi
    callq LxCheck
    movl %esi,%ecx
    popq %r8
    movl (%rsp),%esi
    pushq %rax
    callq LxElementOp
    popq %rax
    cmpl $ARRAY_BASE,16(%rsp)
    jb 3f
    // Out of range an array gives the value it was made with
    movb $0xeb,(%r15)
    addq $2,%r15
    pushq %r15
    callq LxPast
    movl 16(%rsp),%edx
    movl $K_MEM,%eax
    movl $2,%esi
    callq LxLoad
    movl $2,%edi
    movl 8(%rsp),%esi
    movl $BUF_INIT,%r9d
    movl $OP_LOAD,%r8d
    testl %r12d,%r12d
    jz 25f
    movl $OP_FLOAD,%r8d
25: callq LxFieldOp
    popq %rax
3:  callq LxPast
    popq %rsi
    addq $16,%rsp
    popq %rdx
    popq %rax
    xorl %ecx,%ecx
    callq LxFree
    movl %esi,%edx
    movl $K_REG,%eax
    retq

// Copy operand eax:edx of type r12d into a temporary unless it is one
LxOwn:
    movl %r12d,%ecx
    callq LxIsTemp
    jc 2f
    pushq %rax
    pushq %rdx
    testl %r12d,%r12d
    jnz 1f
    callq LxTemp
    movl %eax,%esi
    popq %rdx
    popq %rax
    callq LxLoad
    jmp 3f
1:  callq LxTempFloat
    movl %eax,%esi
    popq %rdx
    popq %rax
    callq LxLoadFloat
3:  movl $K_REG,%eax
    movl %esi,%edx
2:  retq
LxNegate:
    movl $11,%eax
    callq LxPrec
    callq LxValue
    testl %r12d,%r12d
    jnz 2f
    cmpl $K_IMM,%eax
    jne 1f
    negq %rdx
    retq
1:  movl $3,%esi
LxIntUnary:
    pushq %rsi
    callq LxOwn
    popq %rsi
    movl $(OP_W|0xf7),%r8d
    jmp LxOp
2:  cmpl $K_IMM,%eax
    jne 3f
    btcq $63,%rdx
    retq
3:  movl $TY_FLOAT,%ecx
    callq LxFree
    callq LxBits
    BEGIN
    btcq $63,%rax
    END
// rax -> a float temporary
LxFromBits:
    callq LxTempFloat
    movl %eax,%esi
    pushq %rsi
    movl $K_REG,%eax
    xorl %edx,%edx
    movl $(OP_66|OP_W|OP_0F|0x6e),%r8d
    callq LxOp
    popq %rdx
    movl $K_REG,%eax
    movl $TY_FLOAT,%r12d
    retq
LxComplement:
    movl $11,%eax
    callq LxPrec
    callq LxValue
    testl %r12d,%r12d
    jnz Lx_bail
    cmpl $K_IMM,%eax
    jne 1f
    notq %rdx
    retq
1:  movl $2,%esi
    jmp LxIntUnary
LxNot:
    movl $11,%eax
    callq LxPrec
    cmpl $K_FLAGS,%eax
    jne 1f
    xorl $1,%edx
    retq
1:  callq LxCondition
    callq LxWhenTrue
    pushq %rdx
    movl %edx,%eax
    callq LxBind
    popq %rdx
    shrq $32,%rdx
    movl $K_JUMP,%eax
    xorl %r12d,%r12d
    retq
LxAbs:
    testl %r12d,%r12d
    jnz 1f
    callq LxOwn
    pushq %rdx
    xorl %esi,%esi
    callq LxLoad
    BEGIN
    cqto
    xorq %rdx,%rax
    subq %rdx,%rax
    END
    popq %rsi
    pushq %rsi
    movl $K_REG,%eax
    xorl %edx,%edx
    callq LxLoad
    popq %rdx
    movl $K_REG,%eax
    retq
1:  movl $TY_FLOAT,%ecx
    callq LxFree
    callq LxBits
    BEGIN
    btrq $63,%rax
    END
    jmp LxFromBits
LxRoot:
    callq LxToFloat
    callq LxOwn
    movl %edx,%esi
    movl $(OP_F2|OP_0F|0x51),%r8d
    jmp LxOp
// Saturating, NaN is zero: see Lcast
LxToInt:
    testl %r12d,%r12d
    jz 1f
    movl $TY_FLOAT,%ecx
    callq LxFree
    callq LxBits
    BEGIN
    movq %rax,%rcx
    movq %rax,%xmm0
    cvttsd2siq %xmm0,%rax
    cmpq $1,%rax
    jno 6f
    ucomisd %xmm0,%xmm0
    jnp 5f
    xorl %eax,%eax
    jmp 6f
5:  sarq $63,%rcx
    decq %rax
    subq %rcx,%rax
6:
    END
    callq LxTemp
    movl %eax,%esi
    movl $K_REG,%eax
    xorl %edx,%edx
    callq LxLoad
    movl %esi,%edx
    movl $K_REG,%eax
    xorl %r12d,%r12d
1:  retq
#undef X_NEXT_IS
