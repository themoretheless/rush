// Arithmetic tokens are consecutive from TOK_PLUS through TOK_PERCENT.
// The remaining method names use private indices beyond that range.
#define OP_RMUL 5
#define OP_NEG 6
#define OP_EQ 7
#define OP_CMP 8
#define OP_HASH 9
#define OP_GET 10
#define OP_SET 11
#define OP_ITER 12
#define OP_HAS_NEXT 13
#define OP_NEXT 14
LreverseMultiply:
    cmpl $TOK_STAR,%eax
    jne LtypeError
    xchgl %edx,%r12d
    BEGIN
    xchgq (%rsp),%rax
    END
    movl $OP_RMUL,%eax
    jmp LopLookup
LnominalNegate:
    movl %r12d,%edx
    movl $OP_NEG,%eax
    jmp LopLookup
LnominalBinary:
    cmpl $TOK_PLUS,%eax
    jb LstructCompare
    cmpl $TOK_PERCENT,%eax
    ja LopCompare
    subl $TOK_PLUS,%eax
LopLookup:
    pushq %rbx
    movl %eax,%ebx
    callq LopResolve
    testq %rax,%rax
    jz LmathVector
    cmpl $OP_NEG,%ebx
    popq %rbx
    je LopCallUnary
    jmp LopCallBinary

// A missing equality overload preserves ordinary identity comparison.
// Ordering always requires a declared comparison method.
LopCompare:
    cmpl $TOK_EQEQ,%eax
    jb _rx_reject
    cmpl $TOK_GE,%eax
    ja _rx_reject
    pushq %rax
    cmpl $TOK_NEQ,%eax
    movl $OP_EQ,%eax
    jbe 1f
    movl $OP_CMP,%eax
1:  callq LopResolve
    testq %rax,%rax
    jnz 2f
    popq %rax
    jmp LstructCompare
2:  callq LopCallBinary
    testl %r12d,%r12d
    jnz _rx_reject
    popq %rax
    cmpl $TOK_NEQ,%eax
    ja 3f
    // op_eq returns a truth value, op_cmp returns a signed ordering.
    xorl $1,%eax
3:  BEGIN
    testq %rax,%rax
    END
    leaq Licc(%rip),%rdx
    jmp Lcompare

// eax = operator name index, edx = original receiver type. Preserve edx
// for the mutability check. Return the descriptor in rdi for math vectors.
LopResolve:
    GUARD
    movl %edx,%r8d
    andl $~TY_CONST,%r8d
    leal -TY_STRUCT_BASE(%r8),%edi
    cmpl NSTRUCTS(%r13),%edi
    jae _rx_reject
    imull $STRUCT_SIZE,%edi,%edi
    leaq STRUCTS(%r13,%rdi),%rdi
    cmpl $0,ST_KIND(%rdi)
    je 1f
    cmpl $OP_EQ,%eax
    jne _rx_reject
    xorl %eax,%eax
    retq
1:  pushq %rdi
    pushq %rdx
    // Lexing is complete. Cache only interned names, including misses.
    // The method and its visibility still depend on the current owner.
    movq STD_WORK(%r13),%r9
    leaq STD_OPERATORS(%r9,%rax,8),%r9
    movq (%r9),%rdx
    cmpq $-1,%rdx
    je 4f
    testq %rdx,%rdx
    jnz 7f
    leaq LopNames(%rip),%rsi
    shll $4,%eax
    movq 8(%rsi,%rax),%rdi
    movq (%rsi,%rax),%rax
    movq NAME_BASE(%r13),%rdx
    movl NNAMES(%r13),%ecx
2:  testl %ecx,%ecx
    jz 4f
    cmpq %rax,(%rdx)
    jne 3f
    cmpq %rdi,8(%rdx)
    je 5f
3:  addq $NAME_SIZE,%rdx
    decl %ecx
    jmp 2b
4:  movq $-1,(%r9)
    xorl %eax,%eax
    jmp 6f
5:  movq %rdx,(%r9)
7:  callq LfindCallable
    testq %rax,%rax
    jz 6f
    cmpb $0,F_ASYNC(%rax)
    jne _rx_reject
6:  popq %rdx
    popq %rdi
    retq

// The caller has already evaluated both operands in source order.
// Reuse the regular argument conversion, borrow and specialization paths.
LopCallBinary:
    testq %rax,%rax
    jz _rx_reject
    cmpw $2,F_COUNT(%rax)
    jne _rx_reject
    pushq %rbx
    movq %rax,%rbx
    pushq $0
    pushq %r12
    movl %edx,%r12d
    BEGIN
    xchgq (%rsp),%rax
    END
    xorl %ecx,%ecx
    callq LcheckArgType
    BEGIN
    xchgq (%rsp),%rax
    END
    xchgq %r12,(%rsp)
    movl $1,%ecx
    callq LcheckArgType
    movw %r12w,2(%rsp)
    popq %rdx
    jmp LopDispatch
LopCallUnary:
    testq %rax,%rax
    jz _rx_reject
    cmpw $1,F_COUNT(%rax)
    jne _rx_reject
    pushq %rbx
    movq %rax,%rbx
    pushq $0
    xorl %ecx,%ecx
    callq LcheckArgType
    movl %r12d,%edx
LopDispatch:
    BEGIN
    pushq %rax
    END
    xorl %edi,%edi
    xorl %r8d,%r8d
    xorl %r9d,%r9d
    jmp Lspecialize

#define OP_NAME(name) 9: .asciz name ; .space 16-(.-9b)
LopNames:
    OP_NAME("op_add")
    OP_NAME("op_sub")
    OP_NAME("op_mul")
    OP_NAME("op_div")
    OP_NAME("op_rem")
    OP_NAME("op_rmul")
    OP_NAME("op_neg")
    OP_NAME("op_eq")
    OP_NAME("op_cmp")
    OP_NAME("op_hash")
    OP_NAME("op_index")
    OP_NAME("op_index_set")
    OP_NAME("iter")
    OP_NAME("has_next")
    OP_NAME("next")
#undef OP_NAME

#include "vector_ops.inc"
#include "index_ops.inc"
#include "iterators.inc"
