#include "std_layout.inc"
#include "tensor_pipeline.inc"
// rbx = descriptor. Record private fields when indexing the embedded
// declaration. A source declaration is always local to the caller.
LstdNoteField:
    cmpq STD_WORK(%r13),%r14
    jb 1f
    cmpl $0,4(%r14)
    jne 1f
    movl ST_COUNT(%rbx),%eax
    btsl %eax,ST_PRIVATE(%rbx)
1:  retq

LstdFieldAccess:
    btl %eax,ST_PRIVATE(%rdi)
    jc LstdCheckCaller
    retq
LstdLiteralAccess:
    cmpl $0,ST_PRIVATE(%rdi)
    je 1f
LstdCheckCaller:
    cmpq STD_WORK(%r13),%r14
    jb LtestableOwner
1:  retq

// Only the selected module set contributes generic names and methods.
// User-defined functions and ordinary member calls take the fast path.
LstdLookup:
    movq 8(%r14),%rdx
    cmpl $TOK_LPAREN,STEP(%r14)
    je LstdBuiltin
    cmpl $TOK_LBRACE,STEP(%r14)
    je LinferLiteral
    cmpl $TOK_LT,STEP(%r14)
    jne LstringLookup
    callq LstdFamily
    testq %rdi,%rdi
    jnz 8f
    movq %rdx,%rax
    callq Llookup
    testl %eax,%eax
    jns LstringLookup
    movq 8(%r14),%rdx
    callq LfindFn
    testq %rax,%rax
    jz LstringLookup
    xorl %eax,%eax
    callq Lcall
    stc
    retq
8:  NEXT
    callq LnominalArguments
    subq $STEP,%r14
LnominalLiteral:
    callq LstructLiteral
    stc
    retq
LstdBuiltin:
    callq LtemplateLookup
    jnc 9f
    retq
9:  movq 8(%r14),%rdx
    movabsq $0x726574695f667562,%rax      // buf_iter
    cmpq %rax,(%rdx)
    jne 3f
    cmpb $0,8(%rdx)
    je LbufferPipeline
3:
    movabsq $0x695f726f736e6574,%rax      // tensor_iter
    cmpq %rax,(%rdx)
    jne 4f
    cmpl $0x00726574,8(%rdx)
    je LbufferPipeline
4:
    cmpl $0x7165,(%rdx)                   // eq
    je LstdEq
    cmpl $0x68736168,(%rdx)               // hash
    jne 1f
    cmpb $0,4(%rdx)
    je LstdHash
    cmpl $0x3436695f,4(%rdx)             // _i64
    jne 1f
    cmpb $0,8(%rdx)
    je LstdHashInt
1:  movabsq $0x687361685f727473,%rax      // str_hash
    cmpq %rax,(%rdx)
    jne 2f
    cmpb $0,8(%rdx)
    je LstdStringHash
2:  movabsq $0x687361685f3875,%rax        // u8_hash
    cmpq %rax,(%rdx)
    je LstdByteHash
    cmpl $0x696e6170,(%rdx)               // panic
    jne LstringLookup
    cmpw $99,4(%rdx)
    jne LstringLookup
    addq $(2*STEP),%r14
    callq Lexpr
    REQUIRE(TOK_RPAREN)
    cmpl $TY_STR,%r12d
    jne _rx_reject
    BEGIN
    movq %r11,%rsp
    movq $-1,%rdx
    retq
    END
    xorl %r12d,%r12d
    stc
    retq

LfindCallable:
    callq LfindMember
    testq %rax,%rax
    jnz LstdCheckFunction
    testl %r8d,%r8d
    jz 4f
    cmpl $EN_BASE,%r8d
    jae 1f
    leal -TY_STRUCT_BASE(%r8),%edi
    cmpl NSTRUCTS(%r13),%edi
    jae 4f
    imull $STRUCT_SIZE,%edi,%edi
    movq STRUCTS(%r13,%rdi),%rdi
    subq STD_WORK(%r13),%rdi
    subq $STD_FAMILIES,%rdi
    cmpq $(STD_FAMILY_LIMIT*16),%rdi
    jae 4f
    addq STD_WORK(%r13),%rdi
    movl STD_RECEIVERS(%rdi),%ecx
    testl %ecx,%ecx
    jnz 7f
    movq STD_FAMILIES(%rdi),%rdi
    jmp 2f
1:  leal -EN_BASE(%r8),%edi
    cmpl NENUMS(%r13),%edi
    jae 4f
    imull $EN_SIZE,%edi,%edi
    movq ENUMS+EN_NAME(%r13,%rdi),%rdi
2:  movq STD_WORK(%r13),%rsi
    addq $STD_METHODS,%rsi
3:  cmpq $0,(%rsi)
    je 4f
    cmpq %rdi,(%rsi)
    jne 5f
    cmpq %rdx,8(%rsi)
    je 6f
5:  addq $16,%rsi
    jmp 3b
6:  movq %rsi,%rdx
    jmp LfindFn
7:  movl %ecx,%r8d
    callq LfindMember
    testq %rax,%rax
    jnz LstdCheckFunction
4:  retq

#include "visibility.inc"
#include "std_types.inc"
#include "overloads.inc"
#include "std_hash.inc"
