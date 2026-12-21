// Public Rush tooling uses raw lexemes, not the parser's interned tokens.
// Reuse the scanner without bringing module tables or the compiler into
// AOT executables. Count first so a short output or malformed source leaves
// the entire destination unchanged.
#define RAW_TOKENS
#include "lexer_scan.inc"
#undef RAW_TOKENS
LioTokens:
    cmpq (%rdi),%rsi
    ja LbyteError
    cmpq $0xffffff,%rsi
    ja LbyteError
    pushq %rbp
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $40,%rsp
    movq %rdx,(%rsp)
    movq BUF_DATA(%rdi),%rbx
    movq %rsi,%r12
    leaq 8(%rsi),%rdi
    IO_TEMP
    testq %r15,%r15
    jz LlexError
    movq %r15,%rdi
    movq %rbx,%rsi
    movq %r12,%rcx
    callq Lnarrow
    addq %r15,%r12
    movq $0,(%r12)              // sentinel and punctuation lookahead
    xorl %r13d,%r13d
LrawPass:
    xorl %r14d,%r14d
    movq $0,16(%rbp)
    movq %r15,%rbx
    cmpw $0x2123,(%rbx)
    je Lcomment
    jmp Lscan
Lspace:
    cmpb $10,%al
    jne 1f
    movq $128,16(%rbp)
    jmp 2f
1:  cmpb $32,%al
    je 2f
    cmpb $9,%al
    je 2f
    cmpb $13,%al
    jne LlexError
2:  incq %rbx
    jmp Lscan
Lcomment:
    incq %rbx
    cmpq %r12,%rbx
    jae Lend
    cmpb $10,(%rbx)
    jne Lcomment
    jmp Lscan
LblockComment:
    addq $2,%rbx
1:  cmpq %r12,%rbx
    jae LlexError
    cmpw $0x2f2a,(%rbx)
    je 3f
    cmpb $10,(%rbx)
    jne 2f
    movq $128,16(%rbp)
2:  incq %rbx
    jmp 1b
3:  addq $2,%rbx
    jmp Lscan
LscanString:
    incq %rbx
    movq %rbx,8(%rbp)
1:  cmpq %r12,%rbx
    jae LlexError
    cmpb $34,(%rbx)
    je 3f
    cmpb $92,(%rbx)
    jne 2f
    incq %rbx
2:  incq %rbx
    jmp 1b
3:  incq %rbx
    movl $TOK_STRING,%eax
    jmp LrawEmit
Lmatched:
    movzbl (%r8),%eax
    movq %rsi,%rbx
    jmp LrawEmit
Lintern:
    testq %r9,%r9
    jz LlexError
    movq %r10,%rbx
    movl $TOK_IDENT,%eax
    jmp LrawEmit
Linteger:
    movl $TOK_INT,%eax
    movq %rcx,%rbx
    jmp LrawEmit
Lfloat:
    movq %rcx,%rbx
    subq 8(%rbp),%rcx
    cmpq $63,%rcx
    ja LlexError
    movl $TOK_FLOAT,%eax
    jmp LrawEmit
Lend:
    cmpq %r12,%rbx              // an interior NUL outside trivia is invalid
    jne LlexError
    movq %rbx,8(%rbp)
    xorl %eax,%eax
LrawEmit:
    testq %r13,%r13
    jz 2f
    movq 8(%rbp),%rsi
    movq %rbx,%rcx
    subq %rsi,%rcx
    cmpl $TOK_STRING,%eax
    jne 1f
    decq %rcx                    // exclude closing quote
1:  subq %r15,%rsi
    shlq $32,%rsi
    shlq $8,%rcx
    orq %rcx,%rsi
    orq 16(%rbp),%rsi
    orq %rax,%rsi
    movq %rsi,(%r13,%r14,8)
2:  incq %r14
    movq $0,16(%rbp)
    testl %eax,%eax
    jnz Lscan
    movq %r14,%rax
    testq %r13,%r13
    jnz LrawDone
    movq (%rbp),%rdx
    cmpq (%rdx),%rax
    ja LrawDone
    movq BUF_DATA(%rdx),%r13
    jmp LrawPass
LlexError:
    movq $-1,%rax
LrawDone:
    IO_TEMP_DONE
    addq $40,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    popq %rbp
    retq
