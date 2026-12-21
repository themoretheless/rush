// ARM resolves primitive aliases after active type parameters. Keep the
// spellings available as ordinary names everywhere outside a type. Interned
// names are zero-padded, so each comparison includes the terminator.
LtypeAlias:
    movq (%rdx),%rcx
    movl $TY_INT,%eax
    cmpq LaliasI64(%rip),%rcx
    je 1f
    cmpq LaliasBool(%rip),%rcx
    je 1f
    movl $TY_FLOAT,%eax
    cmpq LaliasF64(%rip),%rcx
    je 1f
    cmpq LaliasNum(%rip),%rcx
    je 1f
    cmpq LaliasNumber(%rip),%rcx
    je 1f
    movl $-1,%eax
1:  retq

#define TYPE_ALIAS(name) 9: .asciz name ; .space 8-(.-9b)
LaliasI64:    TYPE_ALIAS("i64")
LaliasBool:   TYPE_ALIAS("bool")
LaliasF64:    TYPE_ALIAS("f64")
LaliasNum:    TYPE_ALIAS("num")
LaliasNumber: TYPE_ALIAS("number")
#undef TYPE_ALIAS

// Generic records refer to an immutable family entry and a vector of
// canonical type IDs. Only the declaration token needs a skip pointer.
LstdFamily:
    movq STD_WORK(%r13),%rdi
    addq $STD_FAMILIES,%rdi
1:  cmpq $0,(%rdi)
    je 2f
    cmpq %rdx,(%rdi)
    je 3f
    addq $16,%rdi
    jmp 1b
2:  xorl %edi,%edi
3:  retq
LnominalType:
    cmpl $TOK_LT,(%r14)
    jne LstructByName
    callq LstdFamily
    testq %rdi,%rdi
    je LstructByName
    jmp LnominalArguments

#include "inference.inc"
#include "type_index.inc"
#include "nominal.inc"

LskipFamily:
    movq 8(%r14),%rax
    cmpq %r14,%rax
    jbe _rx_reject
    cmpq STD_WORK(%r13),%rax
    jae _rx_reject
    movq %rax,%r14
    jmp Lstatements

// An impl<T> is indexed once against the abstract receiver Box<T>.
// Concrete Box<int> and Box<str> dispatch by family, then ordinary
// function specialization infers T from the implicit first argument.
LgenericImpl:
    GUARD
    subq $FN_SIZE,%rsp
    movq %rsp,%rbx
    callq LtypeParams
    cmpl $2,F_NPARAMS(%rbx)
    ja _rx_reject
    cmpl $TOK_IDENT,(%r14)
    jne _rx_reject
    cmpl $TOK_LT,STEP(%r14)
    jne _rx_reject
    callq Ltype
    leal -TY_STRUCT_BASE(%rax),%edi
    cmpl NSTRUCTS(%r13),%edi
    jae _rx_reject
    imull $STRUCT_SIZE,%edi,%edi
    leaq STRUCTS(%r13,%rdi),%rdi
    movq (%rdi),%rsi
    subq STD_WORK(%r13),%rsi
    subq $STD_FAMILIES,%rsi
    cmpq $(STD_FAMILY_LIMIT*16),%rsi
    jae _rx_reject
    addq STD_WORK(%r13),%rsi
    movq (STD_FAMILIES+8)(%rsi),%rdx
    cmpq STD_WORK(%r13),%rdx
    jae _rx_reject
    cmpl $PARAM_BASE,ST_END(%rdi)
    jne _rx_reject
    movl $-1,%edx
    movl F_NPARAMS(%rbx),%ecx
    cmpl $1,%ecx
    je 1f
    movl $(PARAM_BASE+1),%edx
1:  cmpl %edx,(ST_END+4)(%rdi)
    jne _rx_reject
    movl %eax,STD_RECEIVERS(%rsi)
    movl %eax,OWNER(%r13)
    movq IMPL(%r13),%rdx
    movl %ecx,8(%rdx)            // replaced by the skip pointer on close
    movq $0,TYPE_PARAMS(%rbp)
    addq $FN_SIZE,%rsp
    REQUIRE(TOK_LBRACE)
    jmp LscanFn

LmethodParams:
    movq IMPL(%r13),%rdi
    cmpl $TOK_LT,STEP(%rdi)
    jne 2f
    movl 8(%rdi),%ecx
    movl %ecx,F_NPARAMS(%rbx)
    leaq (2*STEP)(%rdi),%rax
    movq %rax,F_TPARAMS(%rbx)
    movq %rax,TYPE_PARAMS(%rbp)
    movl $PARAM_BASE,SUBSTITUTIONS(%rbp)
    movl $(PARAM_BASE+1),(SUBSTITUTIONS+4)(%rbp)
    leaq STEP(%r14),%rdi
    cmpl $TOK_KW_MUT,(%rdi)
    jne 1f
    addq $STEP,%rdi
1:  cmpl $TOK_IDENT,(%rdi)
    jne _rx_reject
    movq 8(%rdi),%rax
    cmpl $0x666c6573,(%rax)      // self
    jne _rx_reject
    cmpb $0,4(%rax)
    jne _rx_reject
    cmpl $TOK_COLON,STEP(%rdi)
    je _rx_reject
    cmpl $TOK_EQ,STEP(%rdi)
    je _rx_reject
    movw $1,F_TYPED(%rbx)
    movw %r8w,F_TYPES(%rbx)
2:  retq
