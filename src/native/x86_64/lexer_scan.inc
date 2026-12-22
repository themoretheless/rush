#include "lexer/literals.inc"
// Shared lexical rules for the JIT and the public token stream. The
// compiler also recognizes intrinsic names and contextual tuple paths.
// RAW_TOKENS stops at lexical spans, before interning or module loading.
// Table rows are kind, binding power, length, bytes. Only the parser
// treats "type" as an identifier and uses the private readonly token.
.const
Lkeywords:
#define LEX_GROUP(n)
#define LEX_END()
#ifdef RAW_TOKENS
#define LEX_WORD(n,k,...) .byte k,0,n,__VA_ARGS__
#else
.macro lex_word size,kind,chars:vararg
    .if \kind == TOK_KW_READONLY
        .byte TK_READONLY,0,\size,\chars
    .elseif \kind != TOK_KW_TYPE
        .byte \kind,0,\size,\chars
    .endif
.endm
#define LEX_WORD(n,k,...) lex_word n,k,__VA_ARGS__
#endif
#include "lexer/words.inc"
#undef LEX_WORD
#undef LEX_END
#undef LEX_GROUP
#ifndef RAW_TOKENS
#define KEY(word,kind) .byte kind,0,8f-7f ; 7: .ascii word ; 8:
    KEY("call_tool",TK_TOOL)
    KEY("chan",TK_CHANNEL)
    KEY("send",TK_SEND)
    KEY("recv",TK_RECV)
    KEY("try_recv",TK_TRY_RECV)
    KEY("close",TK_CLOSE)
    KEY("chan_cap",TK_CAP)
    KEY("chan_limit",TK_LIMIT)
    KEY("chan_set_limit",TK_SET_LIMIT)
    KEY("chan_len",TK_LENGTH)
    KEY("atomic_i64",TK_ATOMIC)
    KEY("atomic_load",TK_LOAD)
    KEY("atomic_store",TK_STORE)
    KEY("atomic_add",TK_ADD)
    KEY("atomic_sub",TK_SUB)
    KEY("atomic_swap",TK_SWAP)
    KEY("atomic_cas",TK_CAS)
    KEY("range_iter",TK_RANGE_ITER)
    KEY("mutex",TK_MUTEX)
    KEY("par_for",TK_PAR_FOR)
    KEY("par_chunks_mut",TK_CHUNKS)
    KEY("array",TK_ARRAY)
    KEY("i64_buf",TK_I64)
    KEY("f64_buf",TK_F64)
    KEY("u8_buf",TK_U8)
    KEY("f32_buf",TK_F32)
    KEY("str",TK_STR)
    KEY("int",TK_INT_CAST)
    KEY("float",TK_FLOAT_CAST)
    KEY("asm",TK_ASM)
#undef KEY
#endif
    .byte 0
Loperators:
#define LEX_HEAD(a) .set LopFirst,a
#define LEX_ONE(k,p) .byte k,p,1,LopFirst
#define LEX_PAIR(b,k,p) .byte k,p,2,LopFirst,b
#define LEX_CHAIN(b,k,p,c,t,q) .byte t,q,3,LopFirst,b,c ; LEX_PAIR(b,k,p)
#include "lexer/operators.inc"
#undef LEX_CHAIN
#undef LEX_PAIR
#undef LEX_ONE
#undef LEX_HEAD
    .byte 0
.text
LscanStart:
    cmpw $0x2123,(%rbx)       // Unix shebang, only at byte zero
    je Lcomment
Lscan:
    movzbl (%rbx),%eax
    testl %eax,%eax
    jz Lend
    cmpb $32,%al
    jbe Lspace
    cmpw $0x2f2f,(%rbx)
    je Lcomment
    cmpw $0x2a2f,(%rbx)
    je LblockComment
#ifndef RAW_TOKENS
    cmpl $4,%r12d
    jb Lprefix
    movq %rbx,16(%rsp)
#else
    movq %rbx,8(%rbp)
#endif
    cmpb $(LEX_QUOTE),%al
    je LscanString
    leal -48(%rax),%ecx
    cmpl $9,%ecx
    jbe Lnumber
    callq Lletter
    jbe Lword
    leaq Loperators(%rip),%r8
    xorl %r9d,%r9d
    jmp Lmatch
// The compiler owns a NUL-terminated source. A raw comment may contain
// NULs, so only the explicit end counts. Both copies have lookahead space.
#ifdef RAW_TOKENS
#define LEX_AT_END(label) cmpq %r12,%rbx ; jae label
#define LEX_NEWLINE movq $128,16(%rbp)
#else
#define LEX_AT_END(label) cmpb $0,(%rbx) ; je label
#define LEX_NEWLINE callq Lnewline
#endif
Lspace:
    cmpb $10,%al
    je 1f
    cmpb $32,%al
    je 2f
    cmpb $9,%al
    je 2f
    cmpb $13,%al
    je 2f
#ifndef RAW_TOKENS
    // Internal module boundaries are valid only on the embedded tape.
    cmpq $0,STD_TOKENS(%r13)
    je LlexError
    cmpb $2,%al
    ja LlexError
    leal 3(%rax),%r12d
    jmp 2f
#else
    jmp LlexError
#endif
1:  LEX_NEWLINE
2:  incq %rbx
    jmp Lscan
Lcomment:
    incq %rbx
    LEX_AT_END(Lend)
    cmpb $10,(%rbx)
    jne Lcomment
    jmp Lscan
LblockComment:
    addq $2,%rbx
1:  LEX_AT_END(LlexError)
    cmpw $0x2f2a,(%rbx)
    je 3f
    cmpb $10,(%rbx)
    jne 2f
    LEX_NEWLINE
2:  incq %rbx
    jmp 1b
3:  addq $2,%rbx
    jmp Lscan
#undef LEX_AT_END
#undef LEX_NEWLINE

Lletter:
    cmpb $95,%al
    je 1f
    orb $32,%al
    subb $97,%al
    cmpb $25,%al
1:  retq
Lword:
    movq %rbx,%r10
1:  incq %r10
    movzbl (%r10),%eax
    leal -48(%rax),%ecx
    cmpl $9,%ecx
    jbe 1b
    callq Lletter
    jbe 1b
    movq %r10,%r9
    subq %rbx,%r9
#ifndef RAW_TOKENS
    cmpq $(NAME_SIZE-1),%r9
    ja LlexError
    cmpq $0,STD_TOKENS(%r13)
    je 2f
    cmpq $3,%r9
    jne 2f
    cmpw $0x7570,(%rbx)
    jne 2f
    cmpb $98,2(%rbx)          // pub in embedded declarations
    jne 2f
    movl $1,4(%r14)           // identifier (field)
    movq $1,8(%r14)           // keyword (function)
    movq %r10,%rbx
    jmp Lscan
2:
#endif
    leaq Lkeywords(%rip),%r8
Lmatch:
    cmpb $0,(%r8)
    je Lintern
    movzbl 2(%r8),%ecx
    leaq 3(%r8),%rdi
    leaq (%rdi,%rcx),%r11
    movb (%rdi),%al
    cmpb (%rbx),%al
    jne 4f
    testq %r9,%r9
    jz 3f
    cmpq %rcx,%r9
    jne 4f
3:  movq %rbx,%rsi
    repe cmpsb
    je Lmatched
4:  movq %r11,%r8
    jmp Lmatch
// Integer literals wrap modulo 2^64, including values wider than a word.
// rcx advances over the private, NUL-terminated copy. At least one digit
// must follow a radix prefix. Separators never count as digits.
Lnumber:
    movq %rbx,%rcx
    movl $10,%r8d
    cmpb $48,(%rcx)
    jne 2f
    movb 1(%rcx),%dl
    orb $32,%dl
.macro lex_radix_prefix suffix, base, shift
    cmpb $\suffix,%dl
    jne 1f
    movl $\base,%r8d
    jmp 3f
1:
.endm
    lex_radices lex_radix_prefix
    jmp 2f
3:  addq $2,%rcx
2:  xorl %eax,%eax
    xorl %r9d,%r9d
Ldigits:
    movzbl (%rcx),%edx
    cmpl $(LEX_SEPARATOR),%edx
    je 2f
    subl $48,%edx
    cmpl $9,%edx
    jbe 1f
    cmpl $16,%r8d
    jne LdigitsEnd
    orl $32,%edx
    subl $(97-48),%edx
    cmpl $5,%edx
    ja LdigitsEnd
    addl $10,%edx
1:  cmpl %r8d,%edx
    jae LlexError
#ifndef RAW_TOKENS
    imulq %r8,%rax
    addq %rdx,%rax
#endif
    incl %r9d
2:  incq %rcx
    jmp Ldigits
LdigitsEnd:
    testl %r9d,%r9d
    jz LlexError
    cmpl $10,%r8d
    jne Linteger
#ifdef RAW_TOKENS
    movl $TOK_INT,%r11d
#else
    // A tuple path p.0.1 and a range 0..1 both need integer tokens.
    cmpq 8(%rsp),%r14
    je 1f
    cmpl $TOK_DOT,-STEP(%r14)
    je Linteger
#endif
1:  cmpb $46,(%rcx)
    jne 2f
    movzbl 1(%rcx),%edx
    subl $48,%edx
    cmpl $9,%edx
    ja Linteger
    incq %rcx
    callq LdecimalDigits
#ifdef RAW_TOKENS
    movl $TOK_FLOAT,%r11d
#endif
    movb (%rcx),%dl
    orb $32,%dl
    cmpb $(LEX_EXPONENT),%dl
    jne Lfloat
    jmp Lexponent
2:  movb (%rcx),%dl
    orb $32,%dl
    cmpb $(LEX_EXPONENT),%dl
    je Lexponent
    jmp Linteger
Lexponent:
#ifdef RAW_TOKENS
    movq %rcx,%r10
#endif
    incq %rcx
    cmpb $43,(%rcx)
    je 1f
    cmpb $45,(%rcx)
    jne 2f
1:  incq %rcx
2:
#ifdef RAW_TOKENS
    // The public lexer leaves a malformed exponent to the next token.
    movzbl (%rcx),%edx
    subl $48,%edx
    cmpl $9,%edx
    jbe 3f
    movq %r10,%rcx
    cmpl $TOK_FLOAT,%r11d
    je Lfloat
    jmp Linteger
3:
#endif
    callq LdecimalDigits
    jmp Lfloat
// The first digit after a decimal point or exponent sign is mandatory.
LdecimalDigits:
    movzbl (%rcx),%edx
    subl $48,%edx
    cmpl $9,%edx
    ja LlexError
1:  incq %rcx
    movzbl (%rcx),%edx
    cmpl $(LEX_SEPARATOR),%edx
    je 1b
    subl $48,%edx
    cmpl $9,%edx
    jbe 1b
    retq

// Tokens expose byte offsets in raw mode. JIT mode materializes the raw
// spelling once, directly in the checked, read-only literal pool.
LscanString:
    incq %rbx
#ifdef RAW_TOKENS
    movq %rbx,8(%rbp)
#else
    movq POOL_END(%r13),%rdi
    movq %rdi,8(%r14)
    leaq 8(%rdi),%rdx
    movq LIMIT(%r13),%rsi
#endif
.macro lex_string_read
#ifdef RAW_TOKENS
    cmpq %r12,%rbx
    jae LlexError
    movzbl (%rbx),%eax
#else
    cmpq %rsi,%rdx
    jae LlexError
    movzbl (%rbx),%eax
    testb %al,%al
    jz LlexError
#endif
    incq %rbx
.endm
.macro lex_string_end byte, label
    cmpb $\byte,%al
    je \label
.endm
.macro lex_string_plain byte, label
    cmpb $\byte,%al
    jne \label
.endm
.macro lex_string_save
#ifndef RAW_TOKENS
    movq %rax,(%rdx)
    addq $(8),%rdx
#endif
.endm
.macro lex_string_append
#ifndef RAW_TOKENS
    cmpb $(10),%al
    jne 4f
    incl 24(%rsp)
4:  lex_string_save
#endif
.endm
.macro lex_string_repeat label
    jmp \label
.endm
#include "lexer/quoted.inc"
#ifdef RAW_TOKENS
    movl $TOK_STRING,%eax
    jmp LrawEmit
#else
    leaq 8(%rdx),%rax
    movq %rax,POOL_END(%r13)
    subq %rdi,%rdx
    shrq $3,%rdx
    decq %rdx
    movq %rdx,(%rdi)
    movl $TK_STRING,%eax
    jmp Ltoken
#endif

Lfloat:
    movq %rcx,%rdx
    subq %rbx,%rdx
    cmpq $(LEX_FLOAT_MAX),%rdx
    ja LlexError
#ifdef RAW_TOKENS
    movq %rcx,%rbx
    movl $TOK_FLOAT,%eax
    jmp LrawEmit
#else
    jmp LconvertFloat
#endif
