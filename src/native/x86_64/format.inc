// Intel syntax for non-scalar Rush instructions. This vocabulary is
// intentionally separate from executable ARM64 lowering. All decoding
// reads a zero-padded 15-byte window and commits only a complete match.
#define REV 1
#define BYTE_OP 2
#define WORD_OP 4
#define QWORD_OP 8
#define XMM_REG 16
#define XMM_RM 32
#define UNARY 64
#define IMM8_OP 128
#define IMM32_OP 256
#define BY_CL 512
#define BY_ONE 1024
#define BYTE_REG 2048
#define VECTOR 4096
#define BIN(op,flags,name) .short op,flags ; .byte 0,0 ; .asciz name
#define GROUP(op,n,flags,name) .short op,(flags|UNARY) ; .byte 56,n*8 ; .asciz name
.const
Lformats:
    BIN(0x89,0,"mov")
    BIN(0x8b,REV,"mov")
    BIN(0x8d,REV,"lea")
    BIN(0x39,0,"cmp")
    BIN(0x3b,REV,"cmp")
    BIN(0x85,0,"test")
    BIN(0x84,BYTE_OP|BYTE_REG,"test")
    BIN(0x88,BYTE_OP|BYTE_REG,"mov")
    BIN(0x8a,BYTE_OP|BYTE_REG|REV,"mov")
    BIN(0x87,0,"xchg")
    BIN(0x01,0,"add")
    BIN(0x03,REV,"add")
    BIN(0x09,0,"or")
    BIN(0x0b,REV,"or")
    BIN(0x08,BYTE_OP|BYTE_REG,"or")
    BIN(0x0a,BYTE_OP|BYTE_REG|REV,"or")
    BIN(0x21,0,"and")
    BIN(0x23,REV,"and")
    BIN(0x29,0,"sub")
    BIN(0x2b,REV,"sub")
    BIN(0x31,0,"xor")
    BIN(0x32,BYTE_OP|BYTE_REG|REV,"xor")
    BIN(0x33,REV,"xor")
    GROUP(0x8f,0,QWORD_OP,"pop")
    GROUP(0xff,0,0,"inc")
    GROUP(0xff,1,0,"dec")
    GROUP(0xff,2,QWORD_OP,"call")
    GROUP(0xff,4,QWORD_OP,"jmp")
    GROUP(0xff,6,QWORD_OP,"push")
    GROUP(0xc7,0,IMM32_OP,"mov")
    GROUP(0xc6,0,BYTE_OP|IMM8_OP,"mov")
    GROUP(0xf6,0,BYTE_OP|IMM8_OP,"test")
    GROUP(0xf7,0,IMM32_OP,"test")
    GROUP(0xf7,2,0,"not")
    GROUP(0xf7,3,0,"neg")
    GROUP(0xf7,5,0,"imul")
    GROUP(0xf7,6,0,"div")
    GROUP(0xf7,7,0,"idiv")
#define ALU(op,sz) GROUP(op,0,sz,"add") ; GROUP(op,1,sz,"or") ; GROUP(op,2,sz,"adc") ; GROUP(op,3,sz,"sbb") ; GROUP(op,4,sz,"and") ; GROUP(op,5,sz,"sub") ; GROUP(op,6,sz,"xor") ; GROUP(op,7,sz,"cmp")
    ALU(0x83,IMM8_OP)
    ALU(0x81,IMM32_OP)
    ALU(0x80,IMM8_OP|BYTE_OP)
#define SHIFT(op,sz) GROUP(op,4,sz,"shl") ; GROUP(op,5,sz,"shr") ; GROUP(op,7,sz,"sar")
    SHIFT(0xc1,IMM8_OP)
    SHIFT(0xd1,BY_ONE)
    SHIFT(0xd3,BY_CL)
    // The 0f map starts at 0x100. Prefixes 66, f2 and f3 select
    // 0x200, 0x300 and 0x400 respectively.
    BIN(0x1af,REV,"imul")
    BIN(0x69,REV|IMM32_OP,"imul")
    BIN(0x6b,REV|IMM8_OP,"imul")
    BIN(0x1b6,REV|BYTE_OP,"movzx")
    BIN(0x1b7,REV|WORD_OP,"movzx")
    BIN(0x1b1,0,"cmpxchg")
    BIN(0x1c1,0,"xadd")
    BIN(0x1bd,REV,"bsr")
    BIN(0x19d,UNARY|BYTE_OP,"setge")
    BIN(0x141,REV,"cmovno")
    BIN(0x142,REV,"cmovb")
    BIN(0x143,REV,"cmovae")
    BIN(0x144,REV,"cmove")
    BIN(0x145,REV,"cmovne")
    BIN(0x146,REV,"cmovbe")
    BIN(0x147,REV,"cmova")
    BIN(0x148,REV,"cmovs")
    BIN(0x149,REV,"cmovns")
    BIN(0x14c,REV,"cmovl")
    BIN(0x14d,REV,"cmovge")
    BIN(0x14e,REV,"cmovle")
    BIN(0x14f,REV,"cmovg")
#define PAIR (XMM_REG|XMM_RM|VECTOR)
    BIN(0x210,PAIR|REV,"movupd")
    BIN(0x211,PAIR,"movupd")
    BIN(0x214,PAIR|REV,"unpcklpd")
    BIN(0x257,PAIR|REV,"xorpd")
    BIN(0x258,PAIR|REV,"addpd")
    BIN(0x259,PAIR|REV,"mulpd")
    BIN(0x25c,PAIR|REV,"subpd")
    BIN(0x25e,PAIR|REV,"divpd")
    BIN(0x276,PAIR|REV,"pcmpeqd")
    GROUP(0x273,6,XMM_RM|IMM8_OP,"psllq")
    BIN(0x26e,XMM_REG|REV,"movd")
    BIN(0x27e,XMM_REG,"movd")
    BIN(0x310,QWORD_OP|XMM_REG|XMM_RM|REV,"movsd")
    BIN(0x311,QWORD_OP|XMM_REG|XMM_RM,"movsd")
#define SCALAR (QWORD_OP|XMM_REG|XMM_RM|REV)
    BIN(0x128,PAIR|REV,"movaps")
    BIN(0x157,PAIR|REV,"xorps")
    BIN(0x22e,SCALAR,"ucomisd")
    BIN(0x32a,XMM_REG|REV,"cvtsi2sd")
    BIN(0x351,SCALAR,"sqrtsd")
    BIN(0x358,SCALAR,"addsd")
    BIN(0x359,SCALAR,"mulsd")
    BIN(0x35c,SCALAR,"subsd")
    BIN(0x35e,SCALAR,"divsd")
    BIN(0x35a,QWORD_OP|XMM_REG|XMM_RM|REV,"cvtsd2ss")
    BIN(0x35d,QWORD_OP|XMM_REG|XMM_RM|REV,"minsd")
    BIN(0x45a,XMM_REG|XMM_RM|REV,"cvtss2sd")
    .short 0
.macro REGISTER_NAMES values:vararg
    .irp n,\values
        1: .asciz "\n"
        .space 8-(.-1b)
    .endr
.endm
Lr8:  REGISTER_NAMES al,cl,dl,bl,spl,bpl,sil,dil,r8b,r9b,r10b,r11b,r12b,r13b,r14b,r15b
Lr16: REGISTER_NAMES ax,cx,dx,bx,sp,bp,si,di,r8w,r9w,r10w,r11w,r12w,r13w,r14w,r15w
Lr32: REGISTER_NAMES eax,ecx,edx,ebx,esp,ebp,esi,edi,r8d,r9d,r10d,r11d,r12d,r13d,r14d,r15d
Lr64: REGISTER_NAMES rax,rcx,rdx,rbx,rsp,rbp,rsi,rdi,r8,r9,r10,r11,r12,r13,r14,r15
Lxmm: REGISTER_NAMES xmm0,xmm1,xmm2,xmm3,xmm4,xmm5,xmm6,xmm7,xmm8,xmm9,xmm10,xmm11,xmm12,xmm13,xmm14,xmm15
Lqualifiers:
    .asciz "byte ptr " ; .space 6
    .asciz "word ptr " ; .space 6
    .asciz "dword ptr " ; .space 5
    .asciz "qword ptr " ; .space 5
    .asciz "xmmword ptr "
LprefixLock: .asciz "lock "
Lscale: .ascii "1248"
Lcl: .asciz "cl"
Lrip: .asciz "rip"
Lmovq: .asciz "movq"
LfusedAdd: .asciz "vfmadd231sd "
LfusedSub: .asciz "vfnmadd231sd "
.text
// rsi = bounded source, rcx = available length, rdi = 128-byte output.
// Each of two operands contributes at most 44 characters including
// qualifier, base, scaled index and signed displacement.
Lformat:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $32,%rsp
    movq %rdi,%r13
    movl $15,%eax
    cmpq %rax,%rcx
    cmovaq %rax,%rcx
    movq %rcx,16(%rsp)
    movq %rsp,%r12
    movq %rsp,%rdi
    pxor %xmm0,%xmm0
    movdqu %xmm0,(%rdi)
    rep movsb
    movq %r13,%rdi
    cmpb $0xf0,(%r12)
    jne 1f
    leaq LprefixLock(%rip),%rsi
    callq Ltext
    incq %r12
1:  xorl %edx,%edx
    movzbl (%r12),%eax
    cmpb $0x66,%al
    jne 1f
    movl $0x100,%edx
    jmp 2f
1:  cmpb $0xf2,%al
    jb 3f
    cmpb $0xf3,%al
    ja 3f
    leal -0xf0(%rax),%edx
    shll $8,%edx
2:  incq %r12
3:  xorl %r14d,%r14d
    movzbl (%r12),%eax
    cmpb $0xc4,%al
    je Lfused
    andl $0xf0,%eax
    cmpl $0x40,%eax
    jne 4f
    movzbl (%r12),%r14d
    incq %r12
4:  movzbl (%r12),%eax
    incq %r12
    cmpl $15,%eax
    jne 5f
    movzbl (%r12),%eax
    incq %r12
    addl $0x100,%edx
    jmp 6f
5:  testl %edx,%edx
    jnz Lunknown
6:  addl %edx,%eax
    movzbl (%r12),%r15d
    incq %r12
    leaq Lformats(%rip),%rsi
1:  cmpw $0,(%rsi)
    je Lunknown
    cmpw %ax,(%rsi)
    jne 2f
    movb 4(%rsi),%dl
    andb %r15b,%dl
    cmpb 5(%rsi),%dl
    je 3f
2:  addq $6,%rsi
4:  incq %rsi
    cmpb $0,-1(%rsi)
    jne 4b
    jmp 1b
3:  movzwl 2(%rsi),%ebx
    addq $6,%rsi
    movl %eax,24(%rsp)
    andl $0xffffffef,%eax
    cmpl $0x26e,%eax
    jne 4f
    testl $8,%r14d
    jz 4f
    leaq Lmovq(%rip),%rsi
4:  callq Ltext
    movb $32,(%rdi)
    incq %rdi
    testl $REV,%ebx
    jz 1f
    callq Lreg
    callq Lcomma
1:  callq Lrm
    testl $(REV|UNARY),%ebx
    jnz 2f
    callq Lcomma
    callq Lreg
2:  testl $(BY_ONE|BY_CL|IMM8_OP|IMM32_OP),%ebx
    jz Lformatted
    callq Lcomma
    testl $BY_CL,%ebx
    jz 1f
    leaq Lcl(%rip),%rsi
    callq Ltext
    jmp Lformatted
1:  movl $1,%eax
    testl $BY_ONE,%ebx
    jnz 2f
    callq LoperandValue
2:  callq Ldecimal
Lformatted:
    movb $0,(%rdi)
    movq %r12,%rax
    subq %rsp,%rax
    cmpq 16(%rsp),%rax
    jbe 1f
Lunknown:
    xorl %eax,%eax
1:  addq $32,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    retq

// c4 | ~R 1 ~B 00010 | 1 ~vvvv 001 | b9 or bd | 11 reg rm, registers only
Lfused:
    movzbl 1(%r12),%r14d
    movzbl 2(%r12),%ebx
    movzbl 4(%r12),%r15d
    movl %r14d,%eax
    andl $0x5f,%eax
    cmpl $0x42,%eax
    jne Lunknown
    movl %ebx,%eax
    andl $0x87,%eax
    cmpl $0x81,%eax
    jne Lunknown
    cmpl $0xc0,%r15d
    jb Lunknown
    leaq LfusedAdd(%rip),%rsi
    cmpb $0xb9,3(%r12)
    je 1f
    leaq LfusedSub(%rip),%rsi
    cmpb $0xbd,3(%r12)
    jne Lunknown
1:  callq Ltext
    xorl $0xa0,%r14d
    movl %r15d,%eax
    shrl $3,%eax
    andl $7,%eax
    movl %r14d,%ecx
    shrl $4,%ecx
    andl $8,%ecx
    orl %ecx,%eax
    leaq Lxmm(%rip),%rsi
    callq Lname
    callq Lcomma
    movl %ebx,%eax
    notl %eax
    shrl $3,%eax
    andl $15,%eax
    leaq Lxmm(%rip),%rsi
    callq Lname
    callq Lcomma
    movl %r15d,%eax
    andl $7,%eax
    shrl $2,%r14d
    andl $8,%r14d
    orl %r14d,%eax
    leaq Lxmm(%rip),%rsi
    callq Lname
    addq $5,%r12
    jmp Lformatted

Lreg:
    movl %r15d,%eax
    shrl $3,%eax
    andl $7,%eax
    testl $4,%r14d
    jz 1f
    addl $8,%eax
1:  leaq Lxmm(%rip),%rsi
    testl $XMM_REG,%ebx
    jnz Lname
    leaq Lr8(%rip),%rsi
    testl $BYTE_REG,%ebx
    jnz Lname
    leaq Lr32(%rip),%rsi
    testl $8,%r14d
    jz Lname
    jmp LwideName

Lrm:
    movl %r15d,%eax
    andl $7,%eax
    testl $1,%r14d
    jz 1f
    addl $8,%eax
1:  movl $3,%edx
    testl $QWORD_OP,%ebx
    jnz 2f
    testl $8,%r14d
    jnz 2f
    decl %edx
2:  testl $BYTE_OP,%ebx
    jz 3f
    xorl %edx,%edx
3:  testl $WORD_OP,%ebx
    jz 4f
    movl $1,%edx
4:  cmpl $192,%r15d
    jb Lmemory
    leaq Lxmm(%rip),%rsi
    testl $XMM_RM,%ebx
    jnz Lname
    leaq Lr8(%rip),%rsi
    shll $7,%edx
    addq %rdx,%rsi
    jmp Lname

Lmemory:
    movl %eax,%r8d
    cmpl $0x8d,32(%rsp)
    je 1f
    testl $VECTOR,%ebx
    jz 2f
    movl $4,%edx
2:  shll $4,%edx
    leaq Lqualifiers(%rip),%rsi
    addq %rdx,%rsi
    callq Ltext
1:  movb $91,(%rdi)
    incq %rdi
    movl %r8d,%eax
    andl $7,%r8d
    cmpl $4,%r8d
    je Lsib
    cmpl $5,%r8d
    jne 1f
    cmpl $64,%r15d
    jae 1f
    leaq Lrip(%rip),%rsi
    callq Ltext
    jmp Ldisp32
1:  callq LwideName
    jmp Ldisp
Lsib:
    movzbl (%r12),%r8d
    incq %r12
    movl %r8d,%eax
    andl $7,%eax
    cmpl $5,%eax
    jne 1f
    cmpl $64,%r15d
    jb 3f
1:  testl $1,%r14d
    jz 2f
    addl $8,%eax
2:  callq LwideName
3:  movl %r8d,%eax
    shrl $3,%eax
    andl $7,%eax
    testl $2,%r14d
    jz 1f
    addl $8,%eax
1:  cmpl $4,%eax
    je 3f
    cmpb $91,-1(%rdi)
    je 2f
    movb $43,(%rdi)
    incq %rdi
2:  callq LwideName
    movl %r8d,%edx
    shrl $6,%edx
    jz 3f
    leaq Lscale(%rip),%rsi
    movb (%rsi,%rdx),%al
    movb $42,(%rdi)
    movb %al,1(%rdi)
    addq $2,%rdi
3:  andl $7,%r8d
    cmpl $5,%r8d
    jne Ldisp
    cmpl $64,%r15d
    jb Ldisp32
Ldisp:
    cmpl $64,%r15d
    jb Lbracket
    cmpl $128,%r15d
    jae Ldisp32
    callq LsignedByte
    jmp LoffsetValue
Ldisp32:
    callq LsignedWord
LoffsetValue:
    testq %rax,%rax
    js 1f
    cmpb $91,-1(%rdi)
    je 1f
    testq %rax,%rax
    jz Lbracket
    movb $43,(%rdi)
    incq %rdi
1:  callq Ldecimal
Lbracket:
    movb $93,(%rdi)
    incq %rdi
    retq

LwideName:
    leaq Lr64(%rip),%rsi
Lname:
    leaq (%rsi,%rax,8),%rsi
Ltext:
    lodsb
    testb %al,%al
    jz 1f
    stosb
    jmp Ltext
1:  retq
Lcomma:
    movw $0x202c,(%rdi)
    addq $2,%rdi
    retq
LoperandValue:
    testl $IMM8_OP,%ebx
    jnz LsignedByte
LsignedWord:
    movslq (%r12),%rax
    addq $4,%r12
    retq
LsignedByte:
    movsbq (%r12),%rax
    incq %r12
    retq
Ldecimal:
    testq %rax,%rax
    jns 1f
    movb $45,(%rdi)
    incq %rdi
    negq %rax
1:  movl $10,%ecx
    movq %rsp,%rsi
2:  xorl %edx,%edx
    divq %rcx
    addb $48,%dl
    decq %rsi
    movb %dl,(%rsi)
    testq %rax,%rax
    jnz 2b
3:  movsb
    cmpq %rsp,%rsi
    jb 3b
    retq
