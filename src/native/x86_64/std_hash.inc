// Scalar, string and nominal keys for the standard Map and Set. Keep matching
// strict even though ordinary arithmetic promotes mixed numeric operands.
LstdEq:
    addq $(2*STEP),%r14
    callq Lexpr
    callq LawaitValue
    REQUIRE(TOK_COMMA)
    pushq %r12
    BEGIN
    pushq %rax
    END
    callq Lexpr
    callq LawaitValue
    REQUIRE(TOK_RPAREN)
    popq %rdx
    movl %r12d,%eax
    xorl %edx,%eax
    testl $~TY_CONST,%eax
    jne _rx_reject
    cmpl $TY_STR,%edx
    je 1f
    cmpl $TY_FLOAT,%edx
    ja LstdNominalEq
1:  movl $TOK_EQEQ,%eax
    callq Lbinary
    stc
    retq

LstdHashArg:
    addq $(2*STEP),%r14
    callq Lexpr
    callq LawaitValue
    REQUIRE(TOK_RPAREN)
    retq
LstdHashInt:
    callq LstdHashArg
    movl $TK_INT_CAST,%eax
    callq Lcast
    jmp LstdHashScalar
LstdHash:
    callq LstdHashArg
    cmpl $TY_STR,%r12d
    je LstdHashString
    cmpl $TY_FLOAT,%r12d
    ja LstdNominalHash
    jb LstdHashScalar
    // Equal floating zeroes must always select the same bucket.
    BEGIN
    xorl %ecx,%ecx
    leaq (%rax,%rax),%rdx
    testq %rdx,%rdx
    cmovzq %rcx,%rax
    END
LstdHashScalar:
    BEGIN
    xorl %edi,%edi
    xorl %edx,%edx
    END
    jmp LstdChecksum
LstdNominalEq:
    movl $OP_EQ,%eax
    callq LopResolve
    callq LopCallBinary
    jmp LstdKeyResult
LstdNominalHash:
    movl %r12d,%edx
    movl $OP_HASH,%eax
    callq LopResolve
    callq LopCallUnary
LstdKeyResult:
    testl %r12d,%r12d
    jnz _rx_reject
    stc
    retq
LstdStringHash:
    callq LstdHashArg
    cmpl $TY_STR,%r12d
    jne LtypeError
LstdHashString:
    callq LvalidateReference
    BEGIN
    movq (%rax),%rcx
    leaq 8(%rax),%rdi
    END
    jmp LstdHashSpan
LstdByteHash:
    addq $(2*STEP),%r14
    callq Lexpr
    callq LawaitValue
    movl %r12d,%eax
    andl $~TY_CONST,%eax
    cmpl $TY_U8_BUF,%eax
    jne _rx_reject
    callq LvalidateReference
    callq LstdSpanArg
    callq LstdSpanArg
    REQUIRE(TOK_RPAREN)
    BEGIN
    movq %rax,%rcx
    popq %rdx
    popq %rax
    movq (%rax),%rsi
    subq %rdx,%rsi
    jb 1f
    cmpq %rcx,%rsi
    jb 1f
    movq BUF_DATA(%rax),%rdi
    leaq (%rdi,%rdx,8),%rdi
    jmp 2f
1:  xorl %edi,%edi
2:
    END
LstdHashSpan:
    BEGIN
    movl $0x9e3779b9,%eax
    xorq %rcx,%rax
    movl $-1,%edx
    testq %rdi,%rdi
    jnz 1f
    // Invalid span. The scalar checksum of zero is zero.
    xorl %eax,%eax
    xorl %edx,%edx
1:
    END
    jmp LstdChecksum
LstdSpanArg:
    REQUIRE(TOK_COMMA)
    BEGIN
    pushq %rax
    END
    callq Lexpr
    callq LawaitValue
    testl %r12d,%r12d
    jnz _rx_reject
    retq

// Emit a single position-independent helper per program. CRC32C matches
// ARM's crc32cx instruction and needs only baseline x86_64 instructions.
// rax = scalar or length seed, edx = initial CRC, rdi:rcx = widened bytes.
// The 16-entry table contains four reflected steps with 0x82f63b78.
LstdChecksum:
    movq STD_WORK(%r13),%rax
    cmpq $0,STD_CRC(%rax)
    jne 5f
    callq Ljump
    pushq %rax
    movq STD_WORK(%r13),%rax
    movq %r15,STD_CRC(%rax)
    BEGIN
#include "checksum.inc"
    END
    popq %rax
    callq Lbind
5:  BEGIN
    .byte 0xe8
    END
    movq STD_WORK(%r13),%rax
    movq STD_CRC(%rax),%rax
    callq Lback
    xorl %r12d,%r12d
    stc
    retq
