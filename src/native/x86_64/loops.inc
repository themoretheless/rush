#include "loops_layout.inc"
#include "loops_emit.inc"
#include "loops_expr.inc"

#define X_NEXT_IS(kind) cmpl $kind,(%r14) ; jne Lx_bail ; NEXT
LxIntOrder: .byte 6,7,8,3,10,9,11,12,14,15,13
#define X_INT_MASK 0xffc8       // all but rax, rcx, rdx, rsp and rbp
#define X_FLOAT_MASK 0xfffc     // all but xmm0 and xmm1

// The loop from token rdi was just compiled at rsi, behind eax relocations.
// Try to replace it. Keeps rbx, r12d and r14.
LxReplace:
    testl $X_FEATURES,FEATURES(%r13)
    jnz 9f
    cmpq $0,REGIONS(%rbp)
    jne 9f
    cmpq %rdi,COLLAPSED(%r13)
    ja 9f                      // the first version has no loop there
    leaq -2*X_SIZE(%rsp),%rcx
    cmpq STACK_FLOOR(%r13),%rcx
    jbe 9f
    pushq %rbx
    pushq %r12
    subq $X_SIZE,%rsp
    movq %rsp,%rbx
    movl $-1,%r9d
LxAttempt:
    movq %rdi,%r8
    movl %eax,%edx
    movq %rbx,%rdi
    xorl %eax,%eax
    movl $(X_SIZE/8),%ecx
    rep stosq
    movq %rsp,X_SP(%rbx)
    movq %r8,X_TOKEN(%rbx)
    movl %edx,X_FIXUPS(%rbx)
    movl %r9d,X_SPILL_TOP(%rbx)
    movq %rsi,X_CODE(%rbx)
    movq %r15,X_CODE_END(%rbx)
    movq %r14,X_TOKEN_END(%rbx)
    movq LIVE(%rbp),%rax
    movq %rax,X_LIVE(%rbx)
    movq FRESH_BUFFERS(%rbp),%rax
    movq %rax,X_FRESH(%rbx)
    movl NSLOTS(%rbp),%eax
    movl %eax,X_NSLOTS(%rbx)
    leaq X_REG(%rbx),%rdi
    movl $V_NONE,%eax
    movl $V_COUNT,%ecx
    rep stosb
    movl $X_INT_MASK,X_ITEMPS(%rbx)
    movl $X_FLOAT_MASK,X_FTEMPS(%rbx)
    callq LxPass
    callq LxAllocate
    callq LxPass
    movq X_CODE_END(%rbx),%rsi
    movq X_CODE(%rbx),%rdi
    // A function first called in the loop was compiled there and stays. The
    // loop is entered past it; anything in front of a function is at least
    // as long as this jump.
    leaq FUNCTIONS(%r13),%rax
    movl NFNS(%r13),%ecx
    movq %rsi,%r8               // the first such function
1:  decl %ecx
    js 4f
    movq F_ENTRY(%rax),%rdx
    cmpq %rdi,%rdx
    jb 2f
    cmpq %r8,%rdx
    cmovbq %rdx,%r8
2:  addq $FN_SIZE,%rax
    jmp 1b
4:  cmpq %rsi,%r8
    je 3f
    cmpl $0,X_FUSED_CODE(%rbx)
    je 5f
    testl $RX_EMIT,FEATURES(%r13)
    jnz Lx_bail                 // a function cannot move
5:  movb $0xe9,(%rdi)
    subq %rdi,%rsi
    subl $5,%esi
    movl %esi,1(%rdi)
    // Nothing runs from here to that function: leave neither halves of
    // instructions nor relocations.
    movq FIXUPS(%r13),%rsi
    movl X_FIXUPS(%rbx),%ecx
    movl %ecx,%edx
    movq %r8,%r9
    subq CODE(%r13),%r9
6:  cmpl FIXUP_COUNT(%r13),%ecx
    jae 7f
    movq (%rsi,%rcx,8),%rax
    incl %ecx
    cmpl %r9d,%eax
    jb 6b
    movq %rax,(%rsi,%rdx,8)
    incl %edx
    jmp 6b
7:  movl %edx,FIXUP_COUNT(%r13)
    addq $5,%rdi
    movq %r8,%rcx
    subq %rdi,%rcx
    movb $0xc3,%al
    rep stosb
    jmp 8f
3:  cmpl $0,X_FUSED_CODE(%rbx)
    je 5f
    testl $RX_EMIT,FEATURES(%r13)
    jz 5f
    cmpl $0,X_CALLS(%rbx)
    jne Lx_bail                 // its first version calls by distance
    callq LxSelect
    jmp 8f
5:  movl X_FIXUPS(%rbx),%eax    // whatever the first version referred to
    movl %eax,FIXUP_COUNT(%r13)
    movq %r15,%rcx
    subq %rsi,%rcx
    rep movsb
    pushq %rdi
    movq X_CODE(%rbx),%r15
    callq LxStrings             // the same length, at the right place
    popq %r15
    jmp 8f
Lx_bail:
    movq X_SP(%rbx),%rsp
    movq X_CODE_END(%rbx),%r15
    movq X_TOKEN_END(%rbx),%r14
8:  callq LxReset
    addq $X_SIZE,%rsp
    popq %r12
    popq %rbx
9:  retq

// Only a shortage of temporaries merits another attempt. Discard the
// speculative code and restart both passes with a clean register map.
// The first version is still intact if the bounded retry also fails.
LxPressure:
    cmpl $0,X_SPILL_TOP(%rbx)
    jns Lx_bail
    movq X_SP(%rbx),%rsp
    callq LxReset
    movq X_TOKEN(%rbx),%rdi
    movq X_CODE(%rbx),%rsi
    movl X_FIXUPS(%rbx),%eax
    movq X_TOKEN_END(%rbx),%r14
    movq X_CODE_END(%rbx),%r15
    movq X_SIZE(%rbx),%r12
    movl $X_FRAME_SLOTS,%r9d
    jmp LxAttempt

// Ahead of time both versions stay: a test for FMA3, the new code, a jump
// past the first version, the first version. rdi and rsi = start and end of
// the first one, r15 = end of the new one.
#define SELECT_SIZE 16
LxSelect:
    movq %rsi,%r8
    subq %rdi,%r8               // length of the first version
    movq %r15,%r9
    subq %rsi,%r9               // and of the new one
    movl FIXUP_COUNT(%r13),%ecx
    cmpl $FIXUP_LIMIT,%ecx
    jae Lx_bail
    leaq 32(%r15),%rdx
    leaq (%rdx,%r8),%rax
    cmpq LIMIT(%r13),%rax
    ja LcodeFull
    cmpq $SELECT_SIZE,%r8
    jb Lx_bail
    // Relocations of the first version move with it, behind the new one
    leaq SELECT_SIZE+5(%r9),%r10
    movq FIXUPS(%r13),%rsi
1:  cmpl X_FIXUPS(%rbx),%ecx
    jbe 2f
    movq -8(%rsi,%rcx,8),%rax
    addl %r10d,-8(%rsi,%rcx,8)
    movl -8(%rsi,%rcx,8),%r11d
    movl %r11d,(%rsi,%rcx,8)
    shrq $32,%rax
    movl %eax,4(%rsi,%rcx,8)
    decl %ecx
    jmp 1b
2:  movq %rdi,%rax
    subq CODE(%r13),%rax
    movl %eax,(%rsi,%rcx,8)
    movl $REF_FMA,4(%rsi,%rcx,8)
    incl FIXUP_COUNT(%r13)
    movq %rdi,%r11              // start
    movq %rdi,%rsi
    movq %rdx,%rdi
    movq %r8,%rcx
    rep movsb
    movq X_CODE_END(%rbx),%rsi
    leaq SELECT_SIZE(%r11),%rdi
    movq %r9,%rcx
    rep movsb
    movb $0xe9,(%rdi)
    movl %r8d,1(%rdi)
    addq $5,%rdi
    movq %rdx,%rsi
    movq %r8,%rcx
    rep movsb
    movq %rdi,%r15
    // leaq _rx_fma(%rip),%rax is written by the relocation
    movl $0x0f023883,7(%r11)    // cmpl $2,(%rax) ; jne to the first version
    movb $0x85,11(%r11)
    leal 5(%r9),%eax
    movl %eax,12(%r11)
    retq
// The frame as it was in front of the loop
LxReset:
    movq X_LIVE(%rbx),%rax
    movq %rax,LIVE(%rbp)
    movq X_FRESH(%rbx),%rax
    movq %rax,FRESH_BUFFERS(%rbp)
    movl X_NSLOTS(%rbx),%eax
    movl %eax,NSLOTS(%rbp)
    retq

// Read the loop once, writing code behind the first version
LxPass:
    callq LxReset
    movq X_TOKEN(%rbx),%r14
    movq X_CODE_END(%rbx),%r15
    xorl %eax,%eax
    movq %rax,X_WRITTEN(%rbx)
    movq %rax,X_BREAK(%rbx)
    movl %eax,X_FAULT(%rbx)
    movl %eax,X_DEAD(%rbx)
    movl %eax,X_SHIFT(%rbx)
    movq %rax,X_PRODUCT(%rbx)
    movl X_ITEMPS(%rbx),%eax
    movl %eax,X_IFREE(%rbx)
    movl X_FTEMPS(%rbx),%eax
    movl %eax,X_FFREE(%rbx)
    callq LxEnter
    callq LxLoop
    cmpq X_TOKEN_END(%rbx),%r14
    jne Lx_bail
    callq LxLeave
    movl X_FAULT(%rbx),%eax
    testl %eax,%eax
    jz 1f
    xorl %ecx,%ecx
    callq LxJump
    pushq %rax
    movl X_FAULT(%rbx),%eax
    callq LxBind
    callq LxRestore
    BEGIN
    movq %r11,%rsp
    movl $-1,%edx
    retq
    END
    popq %rax
    callq LxBind
1:  retq

// Borrow the registers and fetch what lives in them
LxEnter:
    callq LxStrings
    callq LxReferences
    callq LxRoom
    xorl %ecx,%ecx
1:  btl %ecx,X_SAVED(%rbx)
    jnc 2f
    movl %ecx,%eax
    andl $7,%eax
    addl $0x50,%eax
    cmpl $8,%ecx
    jb 3f
    movb $0x41,(%r15)
    incq %r15
3:  movb %al,(%r15)
    incq %r15
2:  incl %ecx
    cmpl $16,%ecx
    jb 1b
    xorl %ecx,%ecx
4:  btq %rcx,X_LIVE(%rbx)
    jnc 7f
    pushq %rcx
    movzbl X_REG(%rbx,%rcx),%esi
    cmpl $V_NONE,%esi
    je 5f
    movl %ecx,%edx
    shll $4,%ecx
    movl $OP_LOAD,%r8d
    cmpl $TY_FLOAT,SLOTS+TYPE(%rbp,%rcx)
    jne 45f
    movl $OP_FLOAD,%r8d
45: movl $K_MEM,%eax
    callq LxOp
5:  movl (%rsp),%ecx
    movzbl X_REG+V_DATA(%rbx,%rcx),%esi
    cmpl $V_NONE,%esi
    je 6f
    // The header goes through rdx: length first, then the data
    movl %ecx,%edx
    movl $2,%esi
    movl $K_MEM,%eax
    movl $OP_LOAD,%r8d
    callq LxOp
    movl (%rsp),%ecx
    movzbl X_REG+V_LEN(%rbx,%rcx),%esi
    movl $OP_LOAD,%r8d
    callq LxHeaderOp
    movl (%rsp),%r11d
    callq LxData
    movl (%rsp),%ecx
    movzbl X_REG+V_DATA(%rbx,%rcx),%esi
    movl $K_REG,%eax
    movl $2,%edx
    movl $OP_LOAD,%r8d
    callq LxOp
6:  popq %rcx
7:  incl %ecx
    cmpl $64,%ecx
    jb 4b
    retq
// Everything the loop reads through a reference is checked here once, as
// ordinary code does at each use. Nothing in the loop can change it.
LxReferences:
    xorl %edi,%edi
    jmp 0f
// Strings come first: their bounds are relative to the place of the code and
// are written again once it is known. Ahead of time they would be
// relocations, which a loop does not have.
LxStrings:
    movl $1,%edi
    testl $RX_EMIT,FEATURES(%r13)
    jz 0f
    retq
0:  pushq %r12
    pushq %rdi
    xorl %ecx,%ecx
1:  btq %rcx,X_REFS(%rbx)
    jnc 3f
    pushq %rcx
    movl %ecx,%edx
    shll $4,%ecx
    movl SLOTS+TYPE(%rbp,%rcx),%r12d
    andl $~TY_CONST,%r12d
    xorl %eax,%eax
    cmpl $TY_STR,%r12d
    sete %al
    cmpl 8(%rsp),%eax
    jne 25f
    callq LxRoom
    movl $K_MEM,%eax
    xorl %esi,%esi
    callq LxLoad
    callq LvalidateReference
    movl %r12d,%ecx
    subl $TY_STRUCT_BASE,%ecx
    cmpl NSTRUCTS(%r13),%ecx
    jae 25f
    callq LstructLayout
    movl ST_COUNT(%rdi),%eax
    callq LvalidateShape
25: popq %rcx
3:  incl %ecx
    cmpl $64,%ecx
    jb 1b
    popq %rdi
    popq %r12
    retq
// Put back what outlives the loop, then the borrowed registers
LxLeave:
    xorl %ecx,%ecx
1:  btq %rcx,X_LIVE(%rbx)
    jnc 3f
    btq %rcx,X_WRITTEN(%rbx)
    jnc 3f
    movzbl X_REG(%rbx,%rcx),%esi
    cmpl $V_NONE,%esi
    je 3f
    pushq %rcx
    movl %ecx,%edx
    shll $4,%ecx
    movl $OP_STORE,%r8d
    cmpl $TY_INT,SLOTS+TYPE(%rbp,%rcx)
    je 2f
    movl $OP_FSTORE,%r8d
2:  movl $K_MEM,%eax
    callq LxOp
    popq %rcx
3:  incl %ecx
    cmpl $64,%ecx
    jb 1b
LxRestore:
    callq LxRoom
    movl $15,%ecx
1:  btl %ecx,X_SAVED(%rbx)
    jnc 2f
    movl %ecx,%eax
    andl $7,%eax
    addl $0x58,%eax
    cmpl $8,%ecx
    jb 3f
    movb $0x41,(%r15)
    incq %r15
3:  movb %al,(%r15)
    incq %r15
2:  decl %ecx
    jns 1b
    retq

// Registers by weight. The temporaries the first reading needed come
// first; a buffer takes two registers or none.
LxAllocate:
    xorl %r8d,%r8d              // registers given out
    xorl %r9d,%r9d              // their mask
    leaq LxIntOrder(%rip),%rsi
1:  cmpl X_IUSED(%rbx),%r8d
    jae 2f
    movzbl (%rsi,%r8),%ecx
    btsl %ecx,%r9d
    incl %r8d
    jmp 1b
2:  movl %r9d,X_ITEMPS(%rbx)
3:  movl $X_INTS,%edi
    subl %r8d,%edi
    jbe 6f
    movl $TY_INT,%r10d
    callq LxHeaviest
    testl %edx,%edx
    jz 6f
    movzbl (%rsi,%r8),%ecx
    btsl %ecx,%r9d
    movb %cl,X_REG(%rbx,%rax)
    incl %r8d
    cmpl $V_DATA,%eax
    jb 3b
    movzbl (%rsi,%r8),%ecx
    btsl %ecx,%r9d
    movb %cl,X_REG+(V_LEN-V_DATA)(%rbx,%rax)
    incl %r8d
    jmp 3b
6:  movl %r9d,X_SAVED(%rbx)
    movl X_FUSED(%rbx),%ecx
    movl $1,%eax
    shll %cl,%eax
    decl %eax
    shll $2,%eax
    movl %eax,X_FTEMPS(%rbx)
    leal 2(%rcx),%r8d
7:  cmpl $16,%r8d
    jae 8f
    movl $1,%edi                // no buffers here
    movl $TY_FLOAT,%r10d
    callq LxHeaviest
    testl %edx,%edx
    jz 8f
    movb %r8b,X_REG(%rbx,%rax)
    incl %r8d
    jmp 7b
8:  retq
// -> eax = value of type r10d with the largest weight and no register yet,
// edx = that weight. Buffers count only when edi, the registers left, > 1.
LxHeaviest:
    xorl %edx,%edx
    xorl %eax,%eax
    xorl %ecx,%ecx
1:  cmpb $V_NONE,X_REG(%rbx,%rcx)
    jne 3f
    cmpl %edx,X_WEIGHT(%rbx,%rcx,4)
    jbe 3f
    cmpl $V_DATA,%ecx
    jae 2f
    movl %ecx,%r11d
    shll $4,%r11d
    movl SLOTS+TYPE(%rbp,%r11),%r11d
    cmpl $TY_FLOAT,%r11d
    jbe 15f
    xorl %r11d,%r11d            // a structure: its address is an integer
15: cmpl %r10d,%r11d
    jne 3f
2:  movl X_WEIGHT(%rbx,%rcx,4),%edx
    movl %ecx,%eax
3:  incl %ecx
    cmpl $V_DATA,%ecx
    jb 1b
    cmpl $1,%edi
    jbe 4f
    cmpl $V_LEN,%ecx
    jb 1b
4:  retq

// Operand eax:edx, r12d -> variable in slot ecx
LxAssign:
    movl %ecx,%edi
    shll $4,%edi
    cmpl $TY_FLOAT,SLOTS+TYPE(%rbp,%rdi)
    ja Lx_bail
    je 1f
    testl %r12d,%r12d
    jnz Lx_bail
    jmp 2f
1:  pushq %rcx
    callq LxToFloat
    popq %rcx
2:  btsq %rcx,X_WRITTEN(%rbx)
    pushq %rax
    pushq %rdx
    pushq %rcx
    movl %ecx,%eax
    callq LxTouch
    popq %rdi
    movl (%rsp),%edx
    movl 8(%rsp),%eax
    movl %r12d,%ecx
    callq LxFree
    movq (%rsp),%rdx
    movzbl X_REG(%rbx,%rdi),%esi
    addq $16,%rsp
    testl %r12d,%r12d
    jnz 5f
    cmpl $V_NONE,%esi
    jne LxLoad
    cmpl $K_IMM,%eax
    jne 3f
    movslq %edx,%rcx
    cmpq %rcx,%rdx
    jne 3f
    pushq %rdx
    movl %edi,%edx
    xorl %esi,%esi
    movl $K_MEM,%eax
    movl $(OP_W|0xc7),%r8d
    callq LxOp
    popq %rdx
    movl %edx,(%r15)
    addq $4,%r15
    retq
3:  movl %edx,%esi
    cmpl $K_REG,%eax
    je 4f
    pushq %rdi
    xorl %esi,%esi
    callq LxLoad
    popq %rdi
4:  movl %edi,%edx
    movl $K_MEM,%eax
    movl $OP_STORE,%r8d
    jmp LxOp
5:  cmpl $V_NONE,%esi
    jne LxLoadFloat
    movl %edx,%esi
    cmpl $K_REG,%eax
    je 6f
    pushq %rdi
    xorl %esi,%esi
    callq LxLoadFloat
    popq %rdi
6:  movl %edi,%edx
    movl $K_MEM,%eax
    movl $OP_FSTORE,%r8d
    jmp LxOp

LxBlock:
    cmpq STACK_FLOOR(%r13),%rsp
    jbe Lx_bail
    X_NEXT_IS(TOK_LBRACE)
LxStatement:
    movl (%r14),%eax
    cmpl $TOK_IDENT,%eax
    je LxNamed
    cmpl $TOK_SEMI,%eax
    jne 1f
    NEXT
    jmp LxStatement
1:  cmpl $TOK_RBRACE,%eax
    jne 1f
    NEXT
    retq
1:  cmpl $TOK_KW_LET,%eax
    je LxLet
    cmpl $TOK_KW_MUT,%eax
    je LxLet
    cmpl $TOK_KW_FOR,%eax
    je 2f
    cmpl $TOK_KW_WHILE,%eax
    je 2f
    cmpl $TOK_KW_LOOP,%eax
    je 2f
    cmpl $TOK_KW_IF,%eax
    jne 3f
    callq LxIf
    jmp LxStatement
2:  callq LxLoop
    jmp LxStatement
3:  cmpl $TOK_KW_BREAK,%eax
    jne 4f
    movl $X_BREAK,%edx
    jmp 5f
4:  cmpl $TOK_KW_RETURN,%eax
    je LxReturn
    cmpl $TOK_KW_CONTINUE,%eax
    jne LxDiscard
    movl $X_CONTINUE,%edx
5:  NEXT
    cmpl $TOK_IDENT,(%r14)      // a label, or the next statement
    je Lx_bail
    pushq %rdx
    xorl %ecx,%ecx
    callq LxJump
    movq (%rsp),%rdx
    movl (%rbx,%rdx),%ecx
    callq LxChain
    popq %rdx
    movl %eax,(%rbx,%rdx)
    movl $1,X_DEAD(%rbx)
    jmp LxStatement
LxDiscard:
    callq LxExpr
    callq LxValue
    movl %r12d,%ecx
    callq LxFree
    jmp LxStatement

LxLet:
    xorl %ecx,%ecx
    cmpl $TOK_KW_MUT,%eax
    sete %cl
    NEXT
    cmpl $TOK_KW_MUT,(%r14)
    jne 1f
    movl $1,%ecx
    NEXT
1:  pushq %rcx
    pushq 8(%r14)
    X_NEXT_IS(TOK_IDENT)
    movl $-1,%eax
    cmpl $TOK_COLON,(%r14)
    jne 2f
    NEXT
    movl (%r14),%eax
    NEXT
    subl $TK_INT_CAST,%eax
    cmpl $1,%eax
    ja Lx_bail
2:  pushq %rax
    X_NEXT_IS(TOK_EQ)
    callq LxExpr
    callq LxValue
    popq %rcx
    cmpl $-1,%ecx
    je 4f
    cmpl %r12d,%ecx
    je 4f
    testl %ecx,%ecx
    jz Lx_bail
    callq LxToFloat
4:  popq %rdi
    popq %rcx
    pushq %rax
    pushq %rdx
    movq %rdi,%rax
    movl %ecx,%edx
    callq LxDeclare
    movl %eax,%ecx
    popq %rdx
    popq %rax
    callq LxAssign
    jmp LxStatement
// Ldeclare without its error
LxDeclare:
    cmpl $62,NSLOTS(%rbp)
    ja Lx_bail
    pushq %r12
    callq Ldeclare
    popq %r12
    retq

LxNamed:
    movl STEP(%r14),%eax
    cmpl $TOK_EQ,%eax
    je 1f
    cmpl $TOK_LBRACKET,%eax
    je LxElementStatement
    cmpl $TOK_DOT,%eax
    je LxFieldStatement
    callq LxCompoundKind
    jz LxDiscard
1:  pushq %rax
    movq 8(%r14),%rax
    addq $(2*STEP),%r14
    callq Llookup
    testl %eax,%eax
    js Lx_bail
    movl %eax,%edx
    shll $4,%edx
    cmpl $TY_FLOAT,SLOTS+TYPE(%rbp,%rdx)
    ja Lx_bail
    pushq %rax
    cmpl $TOK_EQ,8(%rsp)
    jne 3f
    // v = e: if e reads v first and only there, or not at all, its register
    // can hold the intermediate results
    movzbl X_REG(%rbx,%rax),%eax
    cmpl $V_NONE,%eax
    je 2f
    movl X_FAULT(%rbx),%eax
    pushq %rax
    pushq X_IFREE(%rbx)         // and X_FFREE
    pushq %r15
    pushq %r14
    callq LxExpr
    movq %r14,%rcx
    popq %r14
    popq %r15
    popq X_IFREE(%rbx)
    popq %rax
    movl %eax,X_FAULT(%rbx)
    // Jumps written on trial are gone with the code; a chain only grows
    // at its head
    movq -(2*STEP-8)(%r14),%rdx // the name
    leaq STEP(%r14),%rax
    cmpq %rdx,8(%r14)
    jne 11f
    cmpl $TOK_IDENT,(%r14)
    jne 11f
    cmpl $TOK_LBRACKET,STEP(%r14)
    je 2f
    movl $1,%edi                // starts with v, so its value is in use
    jmp 12f
11: movq %r14,%rax
    xorl %edi,%edi
12: cmpq %rcx,%rax
    jae 14f
    cmpl $TOK_IDENT,(%rax)
    jne 13f
    cmpq %rdx,8(%rax)
    je 2f
13: addq $STEP,%rax
    jmp 12b
14: movl (%rsp),%eax
    callq LxLend
    pushq %rdx
    testl %edi,%edi
    jnz 15f
    movl %edx,%eax              // free from the start
    orl %eax,X_IFREE(%rbx)
    movl 4(%rsp),%eax
    orl %eax,X_FFREE(%rbx)
15: callq LxExpr
    callq LxValue
    popq %rcx
    callq LxTakeBack
    popq %rcx
    popq %rdi
    jmp 5f
2:  callq LxExpr
    callq LxValue
    popq %rcx
    popq %rdi
5:  callq LxAssign
    jmp LxStatement
3:  callq LxExpr
    callq LxValue
    callq LxSetRight
    movl 8(%rsp),%edi
    movl %edi,X_OP(%rbx)
    movl (%rsp),%eax
    movl %eax,%ecx
    shll $4,%ecx
    movl SLOTS+TYPE(%rbp,%rcx),%r12d
    callq LxSlot
    callq LxSetLeft
    movl (%rsp),%eax
    callq LxLend
    pushq %rdx
    callq LxBinary
    popq %rcx
    callq LxTakeBack
    popq %rcx
    popq %rdi
    jmp 5b
// The register of the variable in slot eax serves as a temporary for a
// while -> rdx = its bit for LxTakeBack, 0 when it has none. Keeps edi.
LxLend:
    xorl %edx,%edx
    movzbl X_REG(%rbx,%rax),%ecx
    cmpl $V_NONE,%ecx
    je 2f
    shll $4,%eax
    cmpl $TY_INT,SLOTS+TYPE(%rbp,%rax)
    leal 1(%rcx),%eax
    jne 1f
    movl %eax,X_PREFER(%rbx)
    btsl %ecx,%edx
    orl %edx,X_ITEMPS(%rbx)
    retq
1:  movl %eax,X_PREFER_FLOAT(%rbx)
    btsl %ecx,%edx
    orl %edx,X_FTEMPS(%rbx)
    shlq $32,%rdx
2:  retq
// rcx = that bit. Keeps eax and rdx.
LxTakeBack:
    movq $0,X_PREFER(%rbx)
    notq %rcx
    andl %ecx,X_ITEMPS(%rbx)
    andl %ecx,X_IFREE(%rbx)
    shrq $32,%rcx
    andl %ecx,X_FTEMPS(%rbx)
    andl %ecx,X_FFREE(%rbx)
    retq
// eax = token -> eax = operator of a compound assignment, ZF if it is none
LxCompoundKind:
    movl %eax,%ecx
    xorl %eax,%eax
    subl $TOK_PLUS_EQ,%ecx
    jb 1f
    cmpl $(TOK_SHR_EQ-TOK_PLUS_EQ),%ecx
    ja 1f
    leaq Lcompound(%rip),%rdx
    movzbl (%rdx,%rcx),%eax
1:  testl %eax,%eax
    retq

// p.f = e and p.f op= e
LxFieldStatement:
    cmpl $TOK_IDENT,(2*STEP)(%r14)
    jne Lx_bail
    movl (3*STEP)(%r14),%eax
    cmpl $TOK_EQ,%eax
    je 1f
    callq LxCompoundKind
    jz LxDiscard
1:  pushq %rax
    movq 8(%r14),%rax
    NEXT
    callq Llookup
    testl %eax,%eax
    js Lx_bail
    btq %rax,MOVED(%rbp)
    jc Lx_bail
    movl %eax,%edx
    shll $4,%edx
    movl SLOTS+TYPE(%rbp,%rdx),%r12d
    callq LxField
    NEXT                        // the operator
    pushq %rdi
    pushq %r9
    pushq %r12
    callq LxExpr
    callq LxValue
    // On the stack: type, offset, slot, operator
    cmpl $TOK_EQ,24(%rsp)
    je 4f
    callq LxSetRight
    movl (%rsp),%r12d
    testl %r12d,%r12d
    jnz 2f
    callq LxTemp
    movl $OP_LOAD,%r8d
    jmp 3f
2:  callq LxTempFloat
    movl $OP_FLOAD,%r8d
3:  movl %eax,%esi
    movl 8(%rsp),%r9d
    movl 16(%rsp),%eax
    callq LxStructure
    callq LxFieldOp
    movl %esi,%edx
    movl $K_REG,%eax
    callq LxSetLeft
    movl 24(%rsp),%ecx
    movl %ecx,X_OP(%rbx)
    callq LxBinary
4:  cmpl $0,(%rsp)
    jne 5f
    testl %r12d,%r12d
    jnz Lx_bail
    pushq %rax
    pushq %rdx
    movl %edx,%esi
    cmpl $K_REG,%eax
    je 6f
    movl $1,%esi
    callq LxLoad
    movl $1,%esi
    jmp 6f
5:  callq LxToFloat
    pushq %rax
    pushq %rdx
    movl %edx,%esi
    cmpl $K_REG,%eax
    je 6f
    xorl %esi,%esi
    callq LxLoadFloat
    xorl %esi,%esi
6:  movl $OP_STORE,%r8d
    testl %r12d,%r12d
    jz 7f
    movl $OP_FSTORE,%r8d
7:  movl 24(%rsp),%r9d
    movl 32(%rsp),%eax
    callq LxStructure
    callq LxFieldOp
    popq %rdx
    popq %rax
    movl %r12d,%ecx
    callq LxFree
    addq $32,%rsp
    jmp LxStatement

// The value goes to rax, the borrowed registers back, then as Lreturn.
// Nothing else has to be stored: the frame is gone.
LxReturn:
    cmpq $0,STAGE_RETURNS(%rbp)
    jne Lx_bail
    NEXT
    xorl %edx,%edx
    movl $K_IMM,%eax
    xorl %r12d,%r12d
    movl (%r14),%ecx
    cmpl $TOK_EOF,%ecx
    je 1f
    cmpl $TOK_SEMI,%ecx
    je 1f
    cmpl $TOK_RBRACE,%ecx
    je 1f
    callq LxExpr
    callq LxValue
1:  movl RETTYPE(%rbp),%ecx
    cmpl %ecx,%r12d
    je 2f
    cmpl $TY_FLOAT,%ecx
    jne Lx_bail
    callq LxToFloat
2:  movl %r12d,%ecx
    callq LxFree
    testl %r12d,%r12d
    jnz 3f
    xorl %esi,%esi
    callq LxLoad
    jmp 4f
3:  callq LxBits
4:  callq LxRestore
    callq Lepilogue
    movl $1,X_DEAD(%rbx)
    jmp LxStatement

// b[i] = e and b[i] op= e. Writes out of range are dropped.
LxElementStatement:
    movq %r14,%rcx              // is it an assignment at all?
    xorl %edx,%edx
1:  addq $STEP,%rcx
    movl (%rcx),%eax
    testl %eax,%eax
    jz Lx_bail
    cmpl $TOK_LBRACKET,%eax
    jne 2f
    incl %edx
2:  cmpl $TOK_RBRACKET,%eax
    jne 1b
    decl %edx
    jnz 1b
    movl STEP(%rcx),%eax
    cmpl $TOK_EQ,%eax
    je 3f
    callq LxCompoundKind
    jz LxDiscard
3:  pushq %rax
    movq 8(%r14),%rax
    addq $(2*STEP),%r14
    callq Llookup
    testl %eax,%eax
    js Lx_bail
    btq %rax,MOVED(%rbp)
    jc Lx_bail
    movl %eax,%edx
    shll $4,%edx
    movl SLOTS+TYPE(%rbp,%rdx),%r12d
    callq LxBuffer
    cmpl $TY_STR,%r12d
    je Lx_bail
    pushq %rax
    pushq %r12
    callq LxIndex
    NEXT                        // the operator
    pushq %rax
    pushq %rdx
    callq LxExpr
    callq LxValue
    // On the stack: index value, index kind, type, slot, operator
    cmpl $TOK_EQ,32(%rsp)
    je 4f
    callq LxSetRight
    // The index is still needed for the write
    movq (%rsp),%rdx
    movl 8(%rsp),%eax
    movl 16(%rsp),%ecx
    movl 24(%rsp),%edi
    callq LxReadElement
    cmpl $K_REG,8(%rsp)         // which gave the index back
    jne 35f
    movl (%rsp),%edi
    btl %edi,X_ITEMPS(%rbx)
    jnc 35f
    btrl %edi,X_IFREE(%rbx)
35: callq LxSetLeft
    movl 32(%rsp),%ecx
    movl %ecx,X_OP(%rbx)
    callq LxBinary
4:  movl 16(%rsp),%ecx
    cmpl $(ARRAY_BASE+TY_FLOAT),%ecx
    je 5f
    cmpl $TY_F64_BUF,%ecx
    je 5f
    cmpl $TY_F32_BUF,%ecx
    je 5f
    testl %r12d,%r12d
    jnz Lx_bail
    cmpl $K_IMM,%eax
    jne 44f
    cmpl $TY_U8_BUF,%ecx
    jne 44f
    movzbl %dl,%edx
    movl $TY_I64_BUF,%ecx       // done with the narrowing
    movl %ecx,16(%rsp)
44: pushq %rax
    pushq %rdx
    movl %edx,%esi
    cmpl $TY_U8_BUF,%ecx
    je 45f
    cmpl $K_REG,%eax
    je 7f
45: movl $1,%esi
    callq LxLoad
    cmpl $TY_U8_BUF,32(%rsp)
    jne 46f
    BEGIN
    movzbl %cl,%ecx
    END
46: movl $1,%esi
    jmp 7f
5:  callq LxToFloat
    pushq %rax
    pushq %rdx
    movl %edx,%esi
    cmpl $TY_F32_BUF,32(%rsp)
    je 6f
    cmpl $K_REG,%eax
    je 7f
6:  xorl %esi,%esi
    callq LxLoadFloat
    xorl %esi,%esi
    cmpl $TY_F32_BUF,32(%rsp)
    jne 7f
    BEGIN
    cvtsd2ss %xmm0,%xmm0
    cvtss2sd %xmm0,%xmm0
    END
    xorl %esi,%esi
7:  // esi = register to write; value operand, then the index above it
    pushq %rsi
    movq 24(%rsp),%rdx
    movl 32(%rsp),%eax
    callq LxIndexRegister
    movl 48(%rsp),%edi
    callq LxCheck
    movl %esi,%ecx
    popq %rsi
    pushq %rax
    movl $OP_STORE,%r8d
    testl %r12d,%r12d
    jz 8f
    movl $OP_FSTORE,%r8d
8:  callq LxElementOp
    popq %rax
    callq LxPast
    popq %rdx
    popq %rax
    movl %r12d,%ecx
    callq LxFree
    popq %rdx
    popq %rax
    xorl %ecx,%ecx
    callq LxFree
    addq $24,%rsp
    jmp LxStatement

// A variable declared in one branch only is unknown behind the join
LxIf:
    cmpq STACK_FLOOR(%r13),%rsp
    jbe Lx_bail
    NEXT
    cmpl $TOK_KW_LET,(%r14)
    je Lx_bail
    callq LxExpr
    callq LxCondition
    pushq %rdx
    movl 4(%rsp),%eax
    callq LxBind
    pushq LIVE(%rbp)
    movl X_DEAD(%rbx),%eax
    pushq %rax                  // dead before, live before, jumps
    callq LxBlock
    cmpl $TOK_KW_ELSE,(%r14)
    je 2f
    movl 16(%rsp),%eax
    callq LxBind
    popq %rax
    movl %eax,X_DEAD(%rbx)
    popq %rax
    movq %rax,LIVE(%rbp)        // the branch can only have added to it
    addq $8,%rsp
    retq
2:  NEXT
    xorl %eax,%eax
    cmpl $0,X_DEAD(%rbx)
    jne 3f
    xorl %ecx,%ecx
    callq LxJump
3:  xchgl %eax,16(%rsp)         // the jump over the other branch
    callq LxBind
    movl (%rsp),%eax
    movl X_DEAD(%rbx),%ecx
    movl %ecx,(%rsp)
    movl %eax,X_DEAD(%rbx)
    movq LIVE(%rbp),%rax
    xchgq %rax,8(%rsp)
    movq %rax,LIVE(%rbp)
    cmpl $TOK_KW_IF,(%r14)
    je 4f
    callq LxBlock
    jmp 5f
4:  callq LxIf
5:  popq %rcx                   // first branch: dead at its end, live there
    popq %rdx
    testl %ecx,%ecx
    jnz 7f                      // only the second one arrives
    cmpl $0,X_DEAD(%rbx)
    jne 6f
    andq LIVE(%rbp),%rdx
6:  movq %rdx,LIVE(%rbp)
    movl $0,X_DEAD(%rbx)
7:  popq %rax
    movl %eax,%eax
    jmp LxBind

LxLoop:
    cmpq STACK_FLOOR(%r13),%rsp
    jbe Lx_bail
    pushq LIVE(%rbp)
    pushq X_BREAK(%rbx)         // and X_CONTINUE
    movl X_SHIFT(%rbx),%eax
    pushq %rax
    movl X_DEAD(%rbx),%eax
    pushq %rax
    movq $0,X_BREAK(%rbx)
    movl 8(%rsp),%eax
    addl $3,%eax
    cmpl $24,%eax
    ja 1f
    movl %eax,X_SHIFT(%rbx)
1:  movl (%r14),%eax
    NEXT
    cmpl $TOK_KW_FOR,%eax
    je LxFor
    cmpl $TOK_KW_LOOP,%eax
    je 2f
    cmpl $TOK_KW_WHILE,%eax
    jne Lx_bail
    cmpl $TOK_KW_LET,(%r14)
    je Lx_bail
    // The condition is written in front of the loop and again at its end
    pushq %r14
    callq LxExpr
    callq LxCondition
    movl %edx,X_BREAK(%rbx)
    shrq $32,%rdx
    movl %edx,%eax
    callq LxBind
    pushq %r15
    callq LxBlock
    movl X_CONTINUE(%rbx),%eax
    callq LxBind
    movq 40(%rsp),%rax          // with the names it saw the first time
    movq %rax,LIVE(%rbp)
    movq 8(%rsp),%rax
    movq %r14,8(%rsp)
    movq %rax,%r14
    callq LxExpr
    callq LxCondition
    callq LxWhenTrue
    popq %rdi
    popq %r14
    pushq %rdx
    movl 4(%rsp),%eax
    callq LxBindTo
    popq %rdx
    movl %edx,%eax
    movl X_BREAK(%rbx),%ecx
    callq LxChain
    movl %eax,X_BREAK(%rbx)
    jmp LxLoopEnd
2:  pushq %r15
    callq LxBlock
    popq %rdi
    movl X_CONTINUE(%rbx),%eax
    pushq %rdi
    callq LxBindTo
    popq %rdi
    xorl %ecx,%ecx
    callq LxJumpTo
LxLoopEnd:
    movl X_BREAK(%rbx),%eax
    callq LxBind
    popq %rax
    movl %eax,X_DEAD(%rbx)
    popq %rax
    movl %eax,X_SHIFT(%rbx)
    popq X_BREAK(%rbx)
    popq LIVE(%rbp)
    retq

// for i in a..b, a..=b and irange(a,b), as Lfor
LxFor:
    pushq 8(%r14)
    X_NEXT_IS(TOK_IDENT)
    X_NEXT_IS(TOK_KW_IN)
    pushq $0
    cmpl $TOK_IDENT,(%r14)
    jne 1f
    cmpl $TOK_LPAREN,STEP(%r14)
    jne 1f
    movq 8(%r14),%rsi
    leaq LirangeName(%rip),%rdi
    movl $7,%ecx
    repe cmpsb
    jne Lx_bail
    addq $(2*STEP),%r14
    movl $TOK_COMMA,(%rsp)
1:  callq LxExpr
    callq LxValue
    testl %r12d,%r12d
    jnz Lx_bail
    movl (%r14),%ecx
    NEXT
    cmpl $0,(%rsp)
    jne 2f
    movl %ecx,(%rsp)
    cmpl $TOK_DOTDOT,%ecx
    je 3f
    cmpl $TOK_DOTDOT_EQ,%ecx
    jne Lx_bail
    jmp 3f
2:  cmpl %ecx,(%rsp)
    jne Lx_bail
3:  pushq %rax
    pushq %rdx
    movq 24(%rsp),%rax
    movl $1,%edx
    callq LxDeclare
    movl %eax,24(%rsp)          // the name is done with: now the slot
    movl %eax,%ecx
    popq %rdx
    popq %rax
    callq LxAssign
    movq LIVE(%rbp),%rax        // the variable stays visible behind the loop
    movq %rax,40(%rsp)
    cmpl $TOK_LBRACE,(%r14)
    je Lx_bail
    callq LxExpr
    callq LxValue
    testl %r12d,%r12d
    jnz Lx_bail
    cmpl $TOK_COMMA,(%rsp)
    jne 4f
    X_NEXT_IS(TOK_RPAREN)
4:  cmpl $K_IMM,%eax
    je 5f
    // A slot of its own keeps the limit
    movl NSLOTS(%rbp),%ecx
    cmpl $62,%ecx
    ja Lx_bail
    incl NSLOTS(%rbp)
    movl %ecx,%edi
    shll $4,%edi
    movq $0,SLOTS(%rbp,%rdi)
    movl $TY_INT,SLOTS+TYPE(%rbp,%rdi)
    pushq %rcx
    callq LxAssign
    popq %rdx
    movl $K_MEM,%eax            // a slot here, its register is looked up
5:  pushq %rax
    pushq %rdx
    // Stack: limit, its kind, form of the range, slot of the variable
    callq LxForTest
    xorl $1,%edx                // out when the test fails
    leal 0x80(%rdx),%ecx
    callq LxJump
    movl %eax,X_BREAK(%rbx)
    movl 24(%rsp),%ecx
    btrq %rcx,X_WRITTEN(%rbx)
    pushq %r15
    callq LxBlock
    movl X_CONTINUE(%rbx),%eax
    callq LxBind
    // The increment
    movl 32(%rsp),%eax
    callq LxSlot
    xorl %esi,%esi              // ALU_ADD
    movl $1,%r9d
    callq LxAluConst
    movl 32(%rsp),%ecx
    btsq %rcx,X_WRITTEN(%rbx)
    jc 6f
    cmpl $TOK_DOTDOT_EQ,24(%rsp)
    jne 7f                      // below the limit there is a next number
6:  movl $0x80,%ecx
    callq LxJump
    movl %eax,20(%rsp)          // next to the kind of the limit
7:  popq %rdi
    movq %rdi,%rsi
    callq LxForTest
    leal 0x80(%rdx),%ecx
    movq %rsi,%rdi
    callq LxJumpTo
    movl 12(%rsp),%eax
    testl %eax,%eax
    jz 8f
    // The counter overflowed: it keeps its last value
    pushq %rax
    xorl %ecx,%ecx
    callq LxJump
    movl X_BREAK(%rbx),%ecx
    callq LxChain
    movl %eax,X_BREAK(%rbx)
    popq %rax
    callq LxBind
    movl 24(%rsp),%eax
    callq LxSlot
    movl $ALU_SUB,%esi
    movl $1,%r9d
    callq LxAluConst
8:  addq $32,%rsp
    jmp LxLoopEnd
// Compare the variable with the limit, both described on the stack above
// the return address -> edx = condition for another round. Keeps rsi.
LxForTest:
    pushq %rsi
    movl $TOK_LT,%ecx
    cmpl $TOK_DOTDOT_EQ,32(%rsp)
    jne 1f
    movl $TOK_LE,%ecx
1:  movl %ecx,X_OP(%rbx)
    xorl %r12d,%r12d
    movl 24(%rsp),%eax
    movq 16(%rsp),%rdx
    cmpl $K_IMM,%eax
    je 2f
    movl %edx,%eax
    callq LxSlot
2:  callq LxSetRight
    movl 40(%rsp),%eax
    callq LxSlot
    callq LxSetLeft
    callq LxIntCompare
    popq %rsi
    retq
