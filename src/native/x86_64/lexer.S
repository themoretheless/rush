#include "layout.inc"
// Tokens contain kind, binding power and payload. Identifiers are interned
// by exact byte comparison, so the parser never has to compare hashes.
.const
#include "std_layout.inc"
#include "std_modules.inc"
#include "lexer_scan.inc"
.text
.private_extern _rx_lex
_rx_lex:
    pushq %rbp
    movq %rsp,%rbp
    subq $32,%rsp
    movl $0,(%rsp)
    movl $1,24(%rsp)
    movq SOURCE(%r13),%rbx
    testl %edi,%edi
    jz 1f
    movq %rbx,%rdi
    leaq MAX_SOURCE(%rdi),%rdx
    movq SPANS(%r13),%rbx
    callq LctExpand
1:
    movq TOKENS(%r13),%r14
    movq %r14,8(%rsp)
    leaq (-4*STEP)(%rbx),%r15
    xorl %r12d,%r12d
    cmpw $0x2123,(%rbx)       // Unix shebang, only at byte zero
    je Lcomment
    jmp Lscan
Lspace:
    cmpb $10,%al
    je 1f
    cmpb $32,%al
    je 2f
    cmpb $9,%al
    je 2f
    cmpb $13,%al
    je 2f
    // Internal module boundaries are only valid on the embedded tape.
    // A testable import opens just that module, never its dependencies.
    cmpq $0,STD_TOKENS(%r13)
    je LlexError
    cmpb $2,%al
    ja LlexError
    leal 3(%rax),%r12d
    jmp 2f
1:  callq Lnewline
2:  incq %rbx
    jmp Lscan
Lnewline:
    incl 32(%rsp)
    cmpl $4,%r12d
    jae 1f
    testl %r12d,%r12d
    jz 3f
    cmpl $3,%r12d
    jne LlexError
    xorl %r12d,%r12d
    retq
1:  cmpq 16(%rsp),%r14
    je 3f
    cmpl $TOK_KW_RETURN,-STEP(%r14)
    jne 3f
    cmpq %r15,%r14
    jae LlexError
    movl $TOK_SEMI,(%r14)
    addq $STEP,%r14
3:  retq
LblockComment:
    addq $2,%rbx
1:  cmpb $0,(%rbx)
    je LlexError
    cmpw $0x2f2a,(%rbx)
    je 2f
    cmpb $10,(%rbx)
    jne 3f
    callq Lnewline
3:  incq %rbx
    jmp 1b
2:  addq $2,%rbx
    jmp Lscan
Lcomment:
    incq %rbx
    cmpb $10,(%rbx)
    je Lscan
    cmpb $0,(%rbx)
    jne Lcomment
    jmp Lend
LlexDone:
    xorl %eax,%eax
    leave
    retq
// rbx = first letter of the suffix. Give it a token of its own, so that
// the report points at it.
LnumSuffixError:
    movl $ERR_NUM_SUFFIX,ERR_CODE(%r13)
    cmpq $0,STD_TOKENS(%r13)
    jne LlexError
    cmpq %r15,%r14
    jae LlexError
    movq %rbx,%rax
    subq SOURCE(%r13),%rax
    xorl %edx,%edx
1:  movzbl (%rbx,%rdx),%ecx
    leal -48(%rcx),%esi
    cmpl $9,%esi
    jbe 2f
    cmpl $95,%ecx
    je 2f
    orl $32,%ecx
    subl $97,%ecx
    cmpl $25,%ecx
    ja 3f
2:  incl %edx
    cmpl $257,%edx
    jb 1b
3:  shll $SOURCE_BITS,%edx
    orl %eax,%edx
    movq %r14,%rcx
    subq TOKENS(%r13),%rcx
    shrq $1,%rcx
    addq SPANS(%r13),%rcx
    movl %edx,(%rcx)
    movl $0,4(%rcx)
    movl $TOK_IDENT,(%r14)
    movq %r14,ERR_TOKEN(%r13)
    jmp LlexError
LlexError:
    movl $-1,%eax
    leave
    retq
Lmatched:
    // A method can share an intrinsic's spelling. Intern the name just
    // like any other selector and keep the intrinsic hint on its dot.
    cmpb $TK_SEND,(%r8)
    jb 5f
    cmpb $TK_CAS,(%r8)
    ja 5f
    cmpq 8(%rsp),%r14
    je 6f
    cmpl $TOK_KW_FN,-STEP(%r14)
    je Lintern
    cmpl $TOK_DOT,-STEP(%r14)
    jne 6f
    movzbl (%r8),%eax
    movl %eax,(8-STEP)(%r14)
    jmp Lintern
6:  cmpb $TK_CLOSE,(%r8)
    je Lintern
5:
    movq %rsi,%rbx
    cmpb $TOK_KW_FN,(%r8)
    jne 4f
    cmpq $0,STD_TOKENS(%r13)
    jne 4f
    callq LuserVisibility
4:
    movzbl 1(%r8),%eax
    movl %eax,4(%r14)
    movzbl (%r8),%eax
    cmpl $5,%r12d
    jne 1f
    cmpl $TOK_KW_FN,%eax
    jne 2f
    movq $1,8(%r14)
2:  cmpl $TOK_COLON,%eax
    jne 1f
    cmpq 8(%rsp),%r14
    je 1f
    movl $1,(4-STEP)(%r14)
1:  cmpl $TOK_LPAREN,%eax
    jne Ltoken
    // Reserve these names only on free calls. A local, field or method
    // may share a spelling. Trivia before the paren is immaterial.
    cmpq 8(%rsp),%r14
    je Ltoken
    cmpl $TOK_IDENT,-STEP(%r14)
    jne Ltoken
    movq (8-STEP)(%r14),%rdi
    movl $TK_LEN,%ecx
    cmpl $0x006e656c,(%rdi)
    je 2f
    movl $TK_ABS,%ecx
    cmpl $0x00736261,(%rdi)
    je 2f
    cmpl $0x74727173,(%rdi)
    jne 7f
    movl $TK_SQRT,%ecx
    cmpb $0,4(%rdi)
    je 2f
7:
    cmpl $0x736f6c63,(%rdi)
    jne Ltoken
    cmpw $0x65,4(%rdi)
    jne Ltoken
    movl $TK_CLOSE,%ecx
2:  leaq -STEP(%r14),%rdi
    cmpq 8(%rsp),%rdi
    je 3f
    cmpl $TOK_DOT,-STEP(%rdi)
    je Ltoken
    cmpl $TOK_KW_FN,-STEP(%rdi)
    je Ltoken
3:  movl %ecx,(%rdi)
    jmp Ltoken
Lintern:
    testq %r9,%r9
    jz LlexError
    // Use an open-addressed per-compile table with at most 50% load.
    // Hashes select candidates only. Full spelling decides identity.
    movq %rbx,%rsi
    movl $2166136261,%edx
1:  movzbl (%rsi),%eax
    xorl %eax,%edx
    imull $16777619,%edx,%edx
    incq %rsi
    cmpq %r10,%rsi
    jb 1b
    movq STD_WORK(%r13),%r11
    movl $(INTERN_SLOTS-1),%edi
    cmpl $0,STD_MASK(%r13)
    jne 2f
    leaq SHORT_SPANS(%r13),%rax
    cmpq SPANS(%r13),%rax
    jne 2f
    leaq SHORT_HASH(%r13),%r11
    movl $(2*SHORT_SOURCE-1),%edi
2:  andl %edi,%edx
    movl (%r11,%rdx,4),%eax
    testl %eax,%eax
    jz 3f
    incl %edx
    decl %eax
    shll $NAME_SHIFT,%eax
    movq NAME_BASE(%r13),%r8
    addq %rax,%r8
    cmpb $0,(%r8,%r9)
    jne 2b
    movl %edi,%eax
    movq %r8,%rdi
    movq %rbx,%rsi
    movq %r9,%rcx
    repe cmpsb
    movl %eax,%edi
    je 4f
    jmp 2b
3:  movl NNAMES(%r13),%eax
    cmpl NAME_CAP(%r13),%eax
    jae LlexError
    leal 1(%rax),%ecx
    movl %ecx,NNAMES(%r13)
    movl %ecx,(%r11,%rdx,4)
    shll $NAME_SHIFT,%eax
    movq NAME_BASE(%r13),%r8
    addq %rax,%r8
    movq %r8,%rdi
    movq %rbx,%rsi
    movq %r9,%rcx
    rep movsb
    cmpl $0x65707974,(%r8)     // type_name
    jne 6f
    movabsq $0x656d616e5f,%rax
    cmpq %rax,4(%r8)
    je 8f
6:  cmpl $0x6c656966,(%r8)     // field_name
    jne 7f
    movabsq $0x656d616e5f64,%rax
    cmpq %rax,4(%r8)
    jne 7f
8:  orl $RX_REFLECTION,FEATURES(%r13)
7:  cmpl $0x725f6f69,(%r8)
    jne 5f
    cmpl $0x6e6f6967,5(%r8)
    jne 5f
    cmpb $101,4(%r8)
    jne 5f
    cmpb $0,9(%r8)
    jne 5f
    testl $RX_IO,FEATURES(%r13)
    jz 5f
    orl $RX_TRACK,FEATURES(%r13)
5:  cmpl $0x615f3875,(%r8)
    jne 4f
    orl $RX_VIEWS,FEATURES(%r13)
4:  movq %r8,8(%r14)
    movq %r10,%rbx
    movl $TOK_IDENT,%eax
    jmp Ltoken
// Literal data uses the same widened cells as runtime strings. One
// readonly copy serves all calls and threads for the program lifetime.
LscanString:
    incq %rbx
    movq POOL_END(%r13),%rdi
    movq %rdi,8(%r14)
    leaq 8(%rdi),%rdx
    movq LIMIT(%r13),%rsi
1:  cmpq %rsi,%rdx
    jae LlexError
    movzbl (%rbx),%eax
    incq %rbx
    testb %al,%al
    jz LlexError
    cmpb $34,%al
    je 2f
    cmpb $92,%al
    jne 3f
    // As on ARM64, an escaped quote stays inside the raw byte span.
    movq %rax,(%rdx)
    addq $8,%rdx
    cmpq %rsi,%rdx
    jae LlexError
    movzbl (%rbx),%eax
    testb %al,%al
    jz LlexError
    incq %rbx
3:  cmpb $10,%al
    jne 4f
    incl 24(%rsp)
4:  movq %rax,(%rdx)
    addq $8,%rdx
    jmp 1b
2:  leaq 8(%rdx),%rax
    movq %rax,POOL_END(%r13)
    subq %rdi,%rdx
    shrq $3,%rdx
    decq %rdx
    movq %rdx,(%rdi)
    movl $TK_STRING,%eax
    jmp Ltoken
Linteger:
    movq %rax,8(%r14)
    movq %rcx,%rbx
    movl $TOK_INT,%eax
    jmp LnumberEnd

Lfloat:
    // Keep user source intact for dbg/assert. Unused position entries
    // provide eight bytes per remaining source byte, including this token.
    // Embedded modules need no spans and may still compact in place.
    movq %rbx,%rdi
    movq %rbx,%rsi
    cmpq $0,STD_TOKENS(%r13)
    jne 3f
    movq %r14,%rdi
    subq TOKENS(%r13),%rdi
    shrq $1,%rdi
    addq SPANS(%r13),%rdi
3:  movq %rdi,%r10
1:  lodsb
    cmpb $95,%al
    je 2f
    stosb
2:  cmpq %rcx,%rsi
    jb 1b
    movzbl (%rdi),%edx
    pushq %rdx
    pushq %rdi
    movb $0,(%rdi)
    movq %r10,%rdi
    movq %rcx,%rbx
    leaq 16(%rsp),%rsi
    callq _strtod
    popq %rdi
    popq %rdx
    movb %dl,(%rdi)
    cmpq %rdi,(%rsp)
    jne LlexError
    movq %xmm0,8(%r14)
    movl $TOK_FLOAT,%eax
LnumberEnd:
    movzbl (%rbx),%edx
    orl $32,%edx
    subl $97,%edx
    cmpl $25,%edx
    jbe LnumSuffixError
    jmp Ltoken

Ltoken:
    cmpq %r15,%r14
    jae LlexError
    movl %eax,(%r14)
    // Record every way a program can share its arena before any code
    // is emitted. This includes async tokens later folded into fn.
    cmpl $TOK_KW_SPAWN,%eax
    je 2f
    cmpl $TOK_KW_ASYNC,%eax
    je 2f
    cmpl $TK_PAR_FOR,%eax
    je 2f
    cmpl $TK_CHUNKS,%eax
    jne 3f
2:  orl $RX_MAY_FORK,FEATURES(%r13)
3:  // Only user tokens own a source span. The low bits identify the
    // start byte, the high bits hold length (257 means too long to print).
    cmpq $0,STD_TOKENS(%r13)
    jne 1f
    cmpl $TOK_KW_TRAIT,%eax
    jne 4f
    orl $RX_TRAITS,FEATURES(%r13)
4:  movq %r14,%rcx
    subq TOKENS(%r13),%rcx
    shrq $1,%rcx
    movq 16(%rsp),%rax
    movq %rbx,%rdx
    subq %rax,%rdx
    subq SOURCE(%r13),%rax
    movl $257,%edi
    cmpl %edi,%edx
    cmoval %edi,%edx
    shll $SOURCE_BITS,%edx
    orl %eax,%edx
    addq SPANS(%r13),%rcx
    movl %edx,(%rcx)
    movl 24(%rsp),%eax
    movl %eax,4(%rcx)
1:  addq $STEP,%r14
    jmp Lscan

#include "std_declarations.inc"
#include "visibility_tokens.inc"
#include "comptime.inc"
