// The block of a stage is compiled in the frame of the function around it.
// A return in it is the value of the stage for this element: it drops the
// operands of a half-done expression and jumps to the end of the block.
#define SR_CHAIN 0              // backwards chain of the jumps
#define SR_TYPE  8              // type of the first return, -1 before it
#define SR_SLOT  16             // private slot with rsp at the block
#define SR_REGIONS 24
#define SR_MOVED 32             // moved on some path that returned
#define SR_OUTER 40
#define SR_SIZE  48
LstageBlock:
    movq %r14,%rdx
    xorl %ecx,%ecx
1:  movl (%rdx),%eax
    addq $STEP,%rdx
    cmpl $TOK_KW_RETURN,%eax
    je 3f
    cmpl $TOK_LBRACE,%eax
    jne 2f
    incl %ecx
    jmp 1b
2:  testl %eax,%eax
    jz Lblock
    cmpl $TOK_RBRACE,%eax
    jne 1b
    decl %ecx
    jnz 1b
    jmp Lblock
3:  movl NSLOTS(%rbp),%ecx
    cmpl $64,%ecx
    jae _rx_reject
    incl NSLOTS(%rbp)
    pushq DEAD(%rbp)            // with RETTYPE, which stays what it is
    pushq STAGE_RETURNS(%rbp)
    pushq $0
    pushq REGIONS(%rbp)
    pushq %rcx
    pushq $-1
    pushq $0
    movq %rsp,STAGE_RETURNS(%rbp)
    BEGIN
    .byte 0x48,0x89,0xa5        // movq %rsp,slot(%rbp)
    END
    movl SR_SLOT(%rsp),%eax
    callq Lslot
    callq Lblock
    movl SR_TYPE(%rsp),%eax
    cmpl $-1,%eax
    je 5f
    cmpl $0,DEAD(%rbp)
    je 4f
    movl %eax,%r12d
    jmp 5f
4:  callq Lconvert
5:  movq SR_CHAIN(%rsp),%rax
    callq LarmBind
    movq SR_MOVED(%rsp),%rax
    orq %rax,MOVED(%rbp)
    movq SR_OUTER(%rsp),%rax
    movq %rax,STAGE_RETURNS(%rbp)
    addq $SR_SIZE,%rsp
    popq %rax
    movl %eax,DEAD(%rbp)
    retq

LstageReturn:
    movq STAGE_RETURNS(%rbp),%rdx
    movq SR_REGIONS(%rdx),%rax
    cmpq %rax,REGIONS(%rbp)
    jne _rx_reject
    movl SR_TYPE(%rdx),%eax
    cmpl $-1,%eax
    jne 1f
    movl %r12d,SR_TYPE(%rdx)
    jmp 2f
1:  callq Lconvert
2:  BEGIN
    .byte 0x48,0x8b,0xa5        // movq slot(%rbp),%rsp
    END
    movq STAGE_RETURNS(%rbp),%rdx
    movl SR_SLOT(%rdx),%eax
    callq Lslot
    callq Ljump
    movq STAGE_RETURNS(%rbp),%rdi
    callq LarmLink
    movq MOVED(%rbp),%rax
    orq %rax,SR_MOVED(%rdi)
    movl $1,DEAD(%rbp)
    jmp Lstatements
