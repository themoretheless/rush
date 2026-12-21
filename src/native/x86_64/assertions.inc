#include "diagnostics.inc"
// Match exact names only in call position. A miss leaves the cursor intact.
LdiagnosticLookup:
    cmpl $TOK_LPAREN,STEP(%r14)
    jne 1f
    cmpl $0x61657262,(%rdx)              // brea
    jne 2f
    cmpl $0x696f706b,4(%rdx)             // kpoi
    jne 1f
    cmpl $0x746e,8(%rdx)                 // nt
    je LdebugBreak
    jmp 1f
2:  cmpl $0x00676264,(%rdx)              // dbg
    je Ldebug
    cmpl $0x65737361,(%rdx)              // asse
    jne 1f
    cmpw $0x7472,4(%rdx)                 // rt
    jne 1f
    cmpb $0,6(%rdx)
    je Lassert
    cmpl $0x0071655f,6(%rdx)             // _eq
    je LassertEqual
1:  clc
    retq

// Source metadata exists only for tokens on the user tape.
LdiagnosticBegin:
    cmpq TOKENS(%r13),%r14
    jb _rx_reject
    cmpq SOURCE(%r13),%r14
    jae _rx_reject
    addq $(2*STEP),%r14
    movq %r14,%rbx
    callq Lexpr
    jmp LawaitValue

Lassert:
    pushq %rbx
    callq LdiagnosticBegin
    callq Ltruth
    callq LpassHole
    pushq %rax
    cmpl $TOK_COMMA,(%r14)
    jne 1f
    NEXT
    callq Lexpr
    callq LawaitValue
    cmpl $TY_STR,%r12d
    jne _rx_reject
    callq LvalidateReference
    BEGIN
    movq %rax,%rdx
    movq $-1,%rcx
    END
    jmp 2f
1:  callq LdiagnosticSpan
2:  xorl %eax,%eax
    callq LreportFailure
    popq %rax
    callq Lbind
    jmp LassertDone

LassertEqual:
    pushq %rbx
    callq LdiagnosticBegin
    cmpl $TY_STR,%r12d
    ja _rx_reject
    pushq %r12
    BEGIN
    pushq %rax
    END
    REQUIRE(TOK_COMMA)
    callq Lexpr
    callq LawaitValue
    popq %rdx
    movl %r12d,%eax
    shll $8,%eax
    orl %edx,%eax
    orl $DIAG_EQUAL,%eax
    pushq %rax
    // The ordinary equality operator handles promotion, NaNs and string
    // bounds. Preserve the original pair for the cold reporting path.
    BEGIN
    pushq %rax
    pushq 8(%rsp)
    END
    movl $TOK_EQEQ,%eax
    callq Lbinary
    callq LpassHole
    xchgq %rax,(%rsp)
    pushq %rax
    callq LdiagnosticSpan
    popq %rax
    callq LreportFailure
    popq %rax
    callq Lbind
    BEGIN
    addq $16,%rsp
    END
    jmp LassertDone
LpassHole:
    BEGIN
    testq %rax,%rax
    .byte 0x0f,0x85
    END
    jmp Lhole
LreportFailure:
    callq LdiagnosticCall
    BEGIN
    movq %r11,%rsp
    movq $-1,%rdx
    retq
    END
    retq
LassertDone:
    REQUIRE(TOK_RPAREN)
    popq %rbx
    BEGIN
    movl $1,%eax
    END
    xorl %r12d,%r12d
    stc
    retq

Ldebug:
    pushq %rbx
    callq LdiagnosticBegin
    movl %r12d,%eax
    andl $~TY_CONST,%eax
    cmpl $TY_FLOAT,%eax
    jbe 1f
    cmpl $TY_RANGE,%eax
    jne 3f
    callq LrangeValidate
    jmp 1f
3:  cmpl $TY_F32_BUF,%eax
    je 2f
    subl $TY_I64_BUF,%eax
    cmpl $(TY_STR-TY_I64_BUF),%eax
    ja LtypeError
2:  callq LvalidateReference
1:  BEGIN
    pushq %rax
    END
    callq LdiagnosticSpan
    REQUIRE(TOK_RPAREN)
    pushq %rax
    movl %r12d,%eax
    andl $~TY_CONST,%eax
    orl $DIAG_DEBUG,%eax
    callq LdiagnosticCall
    BEGIN
    .byte 0x48,0x81,0xc4                // add imm32, rsp
    END
    popq %rax
    EMIT32
    BEGIN
    popq %rax
    END
    popq %rbx
    stc
    retq

// Emit at most 256 source bytes as immediates. No source pointers or
// assembler directives survive, and passing assertions skip this code.
// Return the generated stack adjustment in eax.
LdiagnosticSpan:
    movq %rbx,%rcx
    subq TOKENS(%r13),%rcx
    shrq $1,%rcx
    movq SPANS(%r13),%rdi
    movl (%rdi,%rcx),%edx
    andl $(MAX_SOURCE-1),%edx
    movq %r14,%rcx
    subq TOKENS(%r13),%rcx
    shrq $1,%rcx
    movl -8(%rdi,%rcx),%eax
    movl %eax,%ecx
    andl $(MAX_SOURCE-1),%eax
    shrl $SOURCE_BITS,%ecx
    addl %ecx,%eax
    subl %edx,%eax
    cmpl $DIAG_SPAN,%eax
    jbe 1f
    xorl %eax,%eax
1:  addq SOURCE(%r13),%rdx
    BEGIN
    movq %rsp,%r8
    .byte 0xb9                           // mov imm32, ecx
    END
    EMIT32
    movl %eax,%r8d
    leal 7(%rax),%r9d
    andl $-8,%r9d
    movl %r9d,%r10d
    // Pack in reverse order and zero-pad only the final partial word.
2:  subl $8,%r10d
    js 4f
    xorl %eax,%eax
3:  decl %r8d
    shlq $8,%rax
    movb (%rdx,%r8),%al
    cmpl %r10d,%r8d
    ja 3b
    callq Limm
    BEGIN
    pushq %rax
    END
    jmp 2b
4:  BEGIN
    movq %rsp,%rdx
    END
    movl %r9d,%eax
    retq

// eax = mode and display types. The function token precedes '('.
LdiagnosticCall:
    BEGIN
    .byte 0xbf
    END
    EMIT32
    movq %rbx,%rcx
    subq TOKENS(%r13),%rcx
    shrq $1,%rcx
    movq SPANS(%r13),%rdi
    movl -12(%rdi,%rcx),%eax
    BEGIN
    .byte 0xbe
    END
    EMIT32
    leaq _rx_diagnostic(%rip),%rax
    jmp LhostCall
