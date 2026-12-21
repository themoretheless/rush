// Shared lexical rules for the JIT and the public token stream. The
// compiler also recognizes intrinsic names and contextual tuple paths.
// RAW_TOKENS stops at lexical spans, before interning or module loading.
#define KEY(word,kind) OP(word,kind,0)
#define OP(word,kind,bp) .byte kind,bp,8f-7f ; 7: .ascii word ; 8:
.const
Lkeywords:
    KEY("enum",TOK_KW_ENUM)
    KEY("match",TOK_KW_MATCH)
    KEY("as",TOK_KW_AS)
    KEY("is",TOK_KW_IS)
#ifdef RAW_TOKENS
    KEY("readonly",TOK_KW_READONLY)
    KEY("type",TOK_KW_TYPE)
#else
    KEY("readonly",TK_READONLY)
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
#endif
    KEY("impl",TOK_KW_IMPL)
    KEY("trait",TOK_KW_TRAIT)
    KEY("dyn",TOK_KW_DYN)
    KEY("async",TOK_KW_ASYNC)
    KEY("spawn",TOK_KW_SPAWN)
    KEY("await",TOK_KW_AWAIT)
    KEY("struct",TOK_KW_STRUCT)
    KEY("for",TOK_KW_FOR)
    KEY("in",TOK_KW_IN)
#ifndef RAW_TOKENS
    KEY("i64_buf",TK_I64)
    KEY("f64_buf",TK_F64)
    KEY("u8_buf",TK_U8)
    KEY("f32_buf",TK_F32)
    KEY("str",TK_STR)
#endif
    KEY("fn",TOK_KW_FN)
    KEY("let",TOK_KW_LET)
    KEY("mut",TOK_KW_MUT)
    KEY("if",TOK_KW_IF)
    KEY("else",TOK_KW_ELSE)
    KEY("while",TOK_KW_WHILE)
    KEY("loop",TOK_KW_LOOP)
    KEY("region",TOK_KW_REGION)
    KEY("scope",TOK_KW_SCOPE)
    KEY("return",TOK_KW_RETURN)
    KEY("break",TOK_KW_BREAK)
    KEY("continue",TOK_KW_CONTINUE)
    KEY("true",TOK_KW_TRUE)
    KEY("false",TOK_KW_FALSE)
#ifndef RAW_TOKENS
    KEY("int",TK_INT_CAST)
    KEY("float",TK_FLOAT_CAST)
    KEY("asm",TK_ASM)
#endif
    .byte 0
Loperators:
    KEY("..=",TOK_DOTDOT_EQ)
    KEY("..",TOK_DOTDOT)
    KEY(".",TOK_DOT)
    KEY("[",TOK_LBRACKET)
    KEY("]",TOK_RBRACKET)
    KEY("<<=",TOK_SHL_EQ)
    KEY(">>=",TOK_SHR_EQ)
    KEY("=>",TOK_FAT_ARROW)
    KEY("->",TOK_ARROW)
    KEY("+=",TOK_PLUS_EQ)
    KEY("-=",TOK_MINUS_EQ)
    KEY("*=",TOK_STAR_EQ)
    KEY("/=",TOK_SLASH_EQ)
    KEY("%=",TOK_PERCENT_EQ)
    KEY("&=",TOK_AMP_EQ)
    KEY("|=",TOK_PIPE_EQ)
    KEY("^=",TOK_CARET_EQ)
    OP("||",TOK_OR,1)
    OP("&&",TOK_AND,2)
    OP("==",TOK_EQEQ,5)
    OP("!=",TOK_NEQ,5)
    OP("<=",TOK_LE,6)
    OP(">=",TOK_GE,6)
    OP("<<",TOK_SHL,8)
    OP(">>",TOK_SHR,8)
    OP("<",TOK_LT,6)
    OP(">",TOK_GT,6)
    OP("|",TOK_PIPE,7)
    OP("&",TOK_AMP,4)
    OP("^",TOK_CARET,3)
    OP("+",TOK_PLUS,9)
    OP("-",TOK_MINUS,9)
    OP("*",TOK_STAR,10)
    OP("/",TOK_SLASH,10)
    OP("%",TOK_PERCENT,10)
    KEY("(",TOK_LPAREN)
    KEY(")",TOK_RPAREN)
    KEY("{",TOK_LBRACE)
    KEY("}",TOK_RBRACE)
    KEY(":",TOK_COLON)
    KEY(",",TOK_COMMA)
    KEY(";",TOK_SEMI)
    KEY("=",TOK_EQ)
    KEY("!",TOK_BANG)
    KEY("~",TOK_TILDE)
    KEY("?",TOK_QUESTION)
    .byte 0
#undef KEY
#undef OP
.text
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
    cmpb $34,%al
    je LscanString
    leal -48(%rax),%ecx
    cmpl $9,%ecx
    jbe Lnumber
    callq Lletter
    jbe Lword
    leaq Loperators(%rip),%r8
    xorl %r9d,%r9d
    jmp Lmatch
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
    cmpb $120,%dl
    jne 1f
    movl $16,%r8d
    jmp 3f
1:  cmpb $98,%dl
    jne 2f
    movl $2,%r8d
3:  addq $2,%rcx
2:  xorl %eax,%eax
    xorl %r9d,%r9d
Ldigits:
    movzbl (%rcx),%edx
    cmpl $95,%edx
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
#ifdef RAW_TOKENS
    jae LdigitsEnd
#else
    jae LlexError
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
    cmpb $101,%dl
    jne Lfloat
    jmp Lexponent
2:  movb (%rcx),%dl
    orb $32,%dl
    cmpb $101,%dl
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
    cmpl $95,%edx
    je 1b
    subl $48,%edx
    cmpl $9,%edx
    jbe 1b
    retq
