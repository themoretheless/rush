// Intrinsics are selected by exact name. Each signature records capability,
// result type, arity, and which byte buffers permit readonly arguments.
#define IO_CAP 8
#define IO_TYPE 9
#define IO_COUNT 10
#define IO_ARGS 11
#include "io_types.inc"
LioLookup:
    cmpl $TOK_LPAREN,STEP(%r14)
    jne LioMiss
    movq 8(%r14),%r8
    cmpw $0x6f69,(%r8)   // io
    je 1f
    cmpw $0x3875,(%r8)   // u8
    je 1f
    cmpl $0x5f667562,(%r8)   // buf_
    je 1f
    cmpl $0x5f727473,(%r8)   // str_
    je 1f
    cmpl $0x61727261,(%r8)   // arra
    je 1f
    cmpl $0x636f6c63,(%r8)   // cloc
    je 1f
    cmpl $0x5f6d756e,(%r8)   // num_
    je 1f
    cmpl $0x5f323366,(%r8)   // f32_
    je 1f
    cmpl $0x5f343666,(%r8)   // f64_
    je 1f
    cmpl $0x34636576,(%r8)   // vec4
    je 1f
    cmpl $0x305f3871,(%r8)   // q8_0
    je 1f
    cmpl $0x305f3471,(%r8)   // q4_0
    je 1f
    cmpl $0x74706163,(%r8)   // capt
    je 1f
    cmpl $0x626d7973,(%r8)   // symb
    je 1f
    cmpl $0x746d7973,(%r8)   // symt
    je 1f
    testl $STD_MATH,STD_MASK(%r13)
    je LioMiss
    leaq _rx_math_table(%rip),%rdx
    jmp 2f
1:  leaq _rx_io_table(%rip),%rdx
2:  callq LfindIntrinsic
    jc LioCompile
    jmp LioMiss
LcheckMathName:
    pushq %rdx
    movq %rdx,%r8
    leaq _rx_math_table(%rip),%rdx
    callq LfindIntrinsic
    jc Lduplicate
    popq %rdx
    xorl %r8d,%r8d
    retq
LfindIntrinsic:
2:  cmpq $0,(%rdx)
    je LioMiss
    movq %r8,%rdi
    leaq IO_NAME(%rdx),%rsi
3:  lodsb
    cmpb (%rdi),%al
    jne 4f
    incq %rdi
    testb %al,%al
    jne 3b
    stc
    retq
4:  addq $IO_SIZE,%rdx
    jmp 2b
LioMiss:
    clc
    retq
LioCompile:
    movzbl IO_CAP(%rdx),%eax
    cmpl $IO_TRACE,%eax
    je 1f
    cmpl $IO_GROUP,%eax
    jne 3f
    testl $4,FEATURES(%r13)         // Sessions run without a task group.
    jnz 1f
    orl $RX_GROUP,FEATURES(%r13)
    jmp 1f
3:
    cmpl $IO_METAL,%eax
    jne 4f
    // Like named lease storage, Metal pages must outlive every command.
    // A worker or a region rewind cannot own these pages independently.
    testl $(4|RX_REGION|RX_MAY_FORK|RX_TRACK),FEATURES(%r13)
    jnz _rx_reject
    orl $RX_METAL,FEATURES(%r13)
    movl $RX_LEASE,%eax
4:  cmpl $RX_LEASE,%eax
    jne 2f
    testl $(4|RX_REGION|RX_TASKS),FEATURES(%r13)
    jnz _rx_reject
    andl $~RX_LOCAL,FEATURES(%r13)
    orl $(RX_LEASE|2),FEATURES(%r13)
    movl $RX_IO,%eax
2:
    testl %eax,%eax
    jz 1f
    testl %eax,FEATURES(%r13)
    jz _rx_reject
1:  addq $(2*STEP),%r14
    pushq %rbx
    pushq $0                 // destination element type, or -1 on size mismatch
    pushq %rdx
    xorl %ebx,%ebx
LioArgument:
    cmpb IO_COUNT(%rdx),%bl
    je LioInvoke
    testl %ebx,%ebx
    jz 1f
    REQUIRE(TOK_COMMA)
1:  callq Lexpr
    movq (%rsp),%rdx
    movzbl IO_ARGS(%rdx,%rbx),%eax
    cmpb $IO_NUMERIC,%al
    jne 5f
    callq Lpromote
    jmp 3f
5:  testb $IO_READ_ONLY,%al
    jz 2f
    andl $~TY_CONST,%r12d
    andl $~IO_READ_ONLY,%eax
2:  cmpl $IO_BUFFER64,%eax
    jne 6f
    cmpl $TY_I64_BUF,%r12d
    je 1f
    cmpl $TY_F64_BUF,%r12d
    jne _rx_reject
1:  callq LvalidateSpan
    jmp LsaveArgument
6:  cmpl $IO_BUFFER,%eax
    je LbufferArgument
    cmpl $IO_FILL,%eax
    je LfillArgument
    cmpl $IO_ARRAY,%eax
    je LarrayArgument
    cmpl %r12d,%eax
    jne LconversionError
    cmpl $TY_FLOAT,%eax
    jbe 3f
    callq LvalidateReference
3:
LsaveArgument:
    BEGIN
    pushq %rax
    END
    incl %ebx
    movq (%rsp),%rdx
    jmp LioArgument
// Widened slots all occupy eight bytes. Enforce the logical element size
// before generating the common memmove call. ARM64 permits bit copies
// between f64 and i64, and reports -1 for different element sizes.
LbufferArgument:
    cmpl $TY_F32_BUF,%r12d
    je 1f
    cmpl $TY_I64_BUF,%r12d
    jb LtypeError
    cmpl $TY_U8_BUF,%r12d
    ja LtypeError
1:  callq LvalidateReference
    testl %ebx,%ebx
    jnz 2f
    movl %r12d,8(%rsp)
    jmp LsaveArgument
2:  movl 8(%rsp),%eax
    cmpl %r12d,%eax
    je LsaveArgument
    cmpl $TY_F64_BUF,%eax
    ja 3f
    cmpl $TY_F64_BUF,%r12d
    jbe LsaveArgument
3:  movq $-1,8(%rsp)
    jmp LsaveArgument
LfillArgument:
    cmpl $TY_F32_BUF,8(%rsp)
    je 1f
    cmpl $TY_F64_BUF,8(%rsp)
    je 1f
    movl $TK_INT_CAST,%eax
    callq Lcast
    jmp 2f
1:  callq Lpromote
2:  movl 8(%rsp),%eax
    callq LpackElement
    jmp LsaveArgument
LioInvoke:
    REQUIRE(TOK_RPAREN)
    callq LviewArguments
    // Keep the evaluated arguments for writeback or stack arguments.
    // Width mismatches follow the normal discard path and return -1.
    cmpq $0,8(%rsp)
    jl 1f
    testl %r8d,%r8d
    jnz LioWide
    cmpb $IO_TRACE,IO_CAP(%rdx)
    je LioWide
    cmpl $6,%ebx
    jae LioWide
1:
    cmpl $5,%ebx
    je 5f
    cmpl $4,%ebx
    je 4f
    cmpl $3,%ebx
    je 3f
    cmpl $2,%ebx
    je 2f
    cmpl $1,%ebx
    je 1f
    jmp 0f
5:  BEGIN
    popq %r8
    END
4:  BEGIN
    popq %rcx
    END
3:  BEGIN
    popq %rdx
    END
2:  BEGIN
    popq %rsi
    END
1:  BEGIN
    popq %rdi
    END
0:  popq %rdx
    popq %rcx
    popq %rbx
    movzbl IO_TYPE(%rdx),%r12d
    testq %rcx,%rcx
    jns 2f
    BEGIN
    movq $-1,%rax
    END
    stc
    retq
2:  movq (%rdx),%rax
    cmpl $TY_STR,%r12d
    jne 1f
    // Temporary result area for Darwin realpath(3). String results never
    // retain host pointers. rax=len, rdx=bytes, rcx=source stride.
    BEGIN
    subq $1024,%rsp
    movq %rsp,%rcx
    END
    callq LhostCall
    BEGIN
    pushq %rdx
    pushq %rcx
    END
    callq Lallocate
    BEGIN
    popq %r8
    popq %rsi
    movq (%rax),%rcx
    leaq 8(%rax),%rdi
    jrcxz 3f
2:  movzbl (%rsi),%edx
    movq %rdx,(%rdi)
    addq %r8,%rsi
    addq $8,%rdi
    decq %rcx
    jnz 2b
3:  addq $1024,%rsp
    END
    stc
    retq
1:  callq LhostCall
    stc
    retq

// Darwin takes the first six arguments in registers and any remainder on
// the aligned stack. Retain evaluated arguments until all output views
// are committed. r10 remains the stack floor for host scratch buffers.
LioWide:
    popq %rdx
    addq $8,%rsp
    movzbl IO_TYPE(%rdx),%r12d
    BEGIN
    pushq %r9
    pushq %r10
    pushq %r11
    movq %rsp,%r11
    andq $-16,%rsp
    subq $32,%rsp
    movq %r11,16(%rsp)
    END
    cmpb $IO_TRACE,IO_CAP(%rdx)
    jne 1f
    callq LtraceArgument
    BEGIN
    movq (%r11),%rax
    movq %rax,8(%rsp)
    END
1:  BEGIN
    // r11 = address of the first argument
    .byte 0x49,0x83,0xc3
    END
    leal 16(,%rbx,8),%ecx
    movb %cl,(%r15)
    incq %r15
    BEGIN
    movq (%r11),%rdi
    END
    // Emit only the argument loads needed by this signature.
.macro IO_REGISTER n,reg
    cmpl $(\n),%ebx
    jb LioTarget
    BEGIN
    movq (-8*(\n-1))(%r11),\reg
    END
.endm
    IO_REGISTER 2,%rsi
    IO_REGISTER 3,%rdx
    IO_REGISTER 4,%rcx
    IO_REGISTER 5,%r8
    cmpb $IO_METAL,IO_CAP(%rdx)
    jne 1f
    BEGIN
    movq %r9,(%rsp)
    END
1:  IO_REGISTER 6,%r9
    cmpl $7,%ebx
    jb LioTarget
    BEGIN
    movq -48(%r11),%rax
    movq %rax,(%rsp)
    END
    cmpl $8,%ebx
    jb LioTarget
    BEGIN
    movq -56(%r11),%rax
    movq %rax,8(%rsp)
    END
LioTarget:
    movq (%rdx),%rax
    callq LhostTarget
    BEGIN
    callq *%rax
    movq 16(%rsp),%rsp
    popq %r11
    popq %r10
    popq %r9
    END
2:  testl %r8d,%r8d
    jz 3f
    bsfl %r8d,%r9d
    btrl %r9d,%r8d
    callq LviewArgumentAddress
    callq LcommitDescriptor
    jmp 2b
3:  BEGIN
    .byte 0x48,0x83,0xc4
    END
    shll $3,%ebx
    movb %bl,(%r15)
    incq %r15
    popq %rbx
    stc
    retq
