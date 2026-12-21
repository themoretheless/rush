// Register the standard builders through the same parser as user macros.
.const
#include "comptime_builders.inc"
LctBuiltins:
    .ascii "comptime fn derive_builder(T){"
    .ascii CT_BUILDER
    .ascii "}"
    .ascii "comptime fn derive_builder_as(T,P){"
    .ascii CT_BUILDER_AS
    .ascii "}"
    .ascii "comptime fn derive_builder_with(T,P,R,B){"
    .ascii CT_BUILDER_WITH
    .ascii "}"
    .ascii "comptime fn derive_builder_default(T,P){"
    .ascii CT_BUILDER_DEF
    .ascii "}"
    .zero 16
.text

// Per-expansion state is bounded inside the existing compiler mapping.
// Each macro stores source slices for its name, body and parameters.
// Struct fields are walked lazily, only for reflected types.
#define CT_BUDGET 0
#define CT_FROM 8
#define CT_NEXT_MACRO 16
#define CT_NEXT_STRUCT 24
#define CT_LOOP 32
#define CT_FIELD 48
#define CT_TYPE 64
#define CT_ARGS 80
#define CT_MAX_ARGS 8
#define CT_MAX_MACROS 128
#define CT_MAX_STRUCTS 256
#define CT_MAX_FIELDS 64
#define CT_BODY 16
#define CT_END 24
#define CT_ARITY 32
#define CT_PARAMS 40
#define CT_MACRO_SIZE (CT_PARAMS+CT_MAX_ARGS*16)
#define CT_STRUCT_SIZE 24
#define CT_MACROS (CT_ARGS+CT_MAX_ARGS*16)
#define CT_STRUCTS (CT_MACROS+CT_MAX_MACROS*CT_MACRO_SIZE)
#define CT_DELIMS (CT_STRUCTS+CT_MAX_STRUCTS*CT_STRUCT_SIZE)
#if CT_DELIMS + MAX_DEPTH > CT_WORK_SIZE
#error "Compile-time tables exceed the reserved workspace"
#endif
#include "comptime_scan.inc"

// Input rbx, destination [rdi,rdx). Return rbx at the expanded source
// and rdi at its terminator. The caller reserves padding after rdx.
// An invalid definition, unmatched delimiter or exhausted budget exits
// through the lexer's regular failure path without publishing partial code.
LctExpand:
    pushq %r12
    pushq %r14
    pushq %r15
    pushq %rdi
    movq %rdi,%r14
    movq %rdx,%r15
    movq STD_WORK(%r13),%r12
    addq $CT_WORK,%r12
    movl $(16*MAX_SOURCE),CT_BUDGET(%r12)
    movq $0,CT_LOOP(%r12)
    leaq CT_MACROS(%r12),%rax
    movq %rax,CT_NEXT_MACRO(%r12)
    leaq CT_STRUCTS(%r12),%rax
    movq %rax,CT_NEXT_STRUCT(%r12)
    pushq %rbx
    leaq LctBuiltins(%rip),%rbx
    callq LctPass
    popq %rbx
    callq LctPass
    movb $0,(%r14)
    movq %r14,%rdi
    movq %r15,%rdx
    popq %rbx
    popq %r15
    popq %r14
    popq %r12
    retq

// Copy verbatim spans in one piece at substitutions, never byte by byte.
LctFlush:
    movq %rsi,%rdx
    movq CT_FROM(%r12),%rsi
    subq %rsi,%rdx
    jb LlexError
LctAppend:
    movq %r14,%rdi
    addq %rdx,%r14
    jc LlexError
    cmpq %r15,%r14
    ja LlexError
    movq %rdx,%rcx
    rep movsb
    retq

LctPass:
    movq %rbx,CT_FROM(%r12)
LctScan:
    callq LctNext
    testl %eax,%eax
    jz LctFlush
    cmpl $CT_IDENT,%eax
    jne LctScan
    cmpl $8,%edx
    jne 1f
    movabsq $0x656d6974706d6f63,%rax  // comptime
    cmpq %rax,(%rsi)
    je LctDefinition
1:  cmpl $6,%edx
    jne 2f
    cmpl $0x75727473,(%rsi)           // struct
    jne 2f
    cmpw $0x7463,4(%rsi)
    je LctRecord
2:  cmpw $0x2821,(%rbx)             // !(
    jne LctScan
    callq LctFindMacro
    cmpq %r10,%r9
    je LctScan
    movq %r9,%r8
    callq LctFlush
    addq $2,%rbx
    callq LctArguments
    pushq %rbx
    movq CT_BODY(%r8),%rbx
    movq CT_END(%r8),%r11
    callq LctSubstitute
    popq %rbx
    jmp LctPass

LctRecord:
    pushq %rbx
    callq LctNext
    cmpl $CT_IDENT,%eax
    jne 1f
    movq CT_NEXT_STRUCT(%r12),%r8
    leaq CT_DELIMS(%r12),%rax
    cmpq %rax,%r8
    jae LlexError
    movq %rsi,(%r8)
    movq %rdx,8(%r8)
    callq LctNext
    cmpl $123,%eax
    jne 1f
    movq %rbx,16(%r8)
    addq $CT_STRUCT_SIZE,CT_NEXT_STRUCT(%r12)
1:  popq %rbx
    jmp LctScan

LctFindMacro:
    leaq CT_MACROS(%r12),%r9
    movq CT_NEXT_MACRO(%r12),%r10
    movl $CT_MACRO_SIZE,%eax
    jmp LctFind

LctDefinition:
    pushq %rbx
    callq LctNext
    popq %rdi
    cmpl $2,%edx
    jne 1f
    cmpw $0x6e66,(%rsi)              // fn
    je 2f
1:  movq %rdi,%rbx
    jmp LctScan
2:  leaq -8(%rdi),%rsi
    callq LctFlush
    CT_EXPECT(CT_IDENT)
    callq LctFindMacro
    cmpq %r10,%r9
    jne LlexError
    movq %r10,%r8
    leaq CT_STRUCTS(%r12),%rax
    cmpq %rax,%r8
    jae LlexError
    movq %rsi,(%r8)
    movq %rdx,8(%r8)
    CT_EXPECT(40)
    xorl %r9d,%r9d
3:  callq LctNext
    cmpl $41,%eax
    je 4f
    cmpl $CT_IDENT,%eax
    jne LlexError
    cmpl $(CT_MAX_ARGS*16),%r9d
    jae LlexError
    pushq %r9
    leaq CT_PARAMS(%r8,%r9),%r10
    leaq CT_PARAMS(%r8),%r9
    movl $16,%eax
    callq LctFind
    cmpq %r10,%r9
    jne LlexError
    popq %r9
    movq %rsi,CT_PARAMS(%r8,%r9)
    movq %rdx,(CT_PARAMS+8)(%r8,%r9)
    addq $16,%r9
    callq LctNext
    cmpl $44,%eax
    je 3b
    cmpl $41,%eax
    jne LlexError
4:  movq %r9,CT_ARITY(%r8)
    callq LctBlock
    movq %r10,CT_BODY(%r8)
    movq %rsi,CT_END(%r8)
    addq $CT_MACRO_SIZE,CT_NEXT_MACRO(%r12)
    jmp LctPass

// Keep actual arguments as slices, including any nested calls. Only
// a top-level comma or the final closing parenthesis ends an argument.
LctArguments:
    xorl %r9d,%r9d
1:  callq LctNext
    cmpl $41,%eax
    je 7f
    cmpl $44,%eax
    je LlexError
    cmpq CT_ARITY(%r8),%r9
    jae LlexError
    movq %rsi,CT_ARGS(%r12,%r9)
    xorl %r10d,%r10d
2:  testl %eax,%eax
    jz LlexError
    cmpl $41,%eax
    je 5f
    cmpl $125,%eax
    je 5f
    cmpl $93,%eax
    je 5f
    cmpl $44,%eax
    jne 3f
    testl %r10d,%r10d
    jz 6f
3:  cmpl $40,%eax
    je 8f
    cmpl $123,%eax
    je 9f
    cmpl $91,%eax
    jne 4f
9:  incl %eax
8:  incl %eax
    cmpl $MAX_DEPTH,%r10d
    jae LlexError
    movb %al,CT_DELIMS(%r12,%r10)
    incl %r10d
4:  movq %rbx,%r11
    callq LctNext
    jmp 2b
5:  testl %r10d,%r10d
    jz 6f
    decl %r10d
    cmpb CT_DELIMS(%r12,%r10),%al
    jne LlexError
    jmp 4b
6:  cmpl $44,%eax
    je 8f
    cmpl $41,%eax
    jne LlexError
8:  subq CT_ARGS(%r12,%r9),%r11
    movq %r11,(CT_ARGS+8)(%r12,%r9)
    addq $16,%r9
    cmpl $44,%eax
    je 1b
7:  cmpq CT_ARITY(%r8),%r9
    jne LlexError
    retq

#include "comptime_reflect.inc"
