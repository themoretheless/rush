Ljson:
    TEXT(.Ld_json_0)
    FIELD(8)
    TEXT(.Ld_json_1)
    NUMBER(R_LINE)
    TEXT(.Ld_json_2)
    NUMBER(R_COLUMN)
    TEXT(.Ld_json_3)
    NUMBER(R_START)
    TEXT(.Ld_json_4)
    NUMBER(R_END)
    TEXT(.Ld_json_5)
    NUMBER(R_PARAM)
    TEXT(.Ld_json_6)
    FIELD(16)
    TEXT(.Ld_json_7)
    FIELD(24)
    TEXT(.Ld_json_tok)
    movq R_SOURCE(%rbx),%rsi
    movq %rsi,%rdx
    addq R_START(%rbx),%rsi
    addq R_END(%rbx),%rdx
    callq Lescape
    cmpq $0,R_SUGGEST(%rbx)
    je 1f
    TEXT(.Ld_json_sug)
    movq R_SUGGEST(%rbx),%rsi
    callq Lappend
1:  cmpq $0,R_EXPECT(%rbx)
    je 2f
    TEXT(.Ld_json_exp)
    movl R_EXPECT(%rbx),%eax
    callq Ltype
    TEXT(.Ld_json_got)
    movl R_GOT(%rbx),%eax
    callq Ltype
2:  TEXT(.Ld_json_8)
    jmp Lfinish

Lhuman:
    TEXT(.Ld_err_pre)
    FIELD(8)
    TEXT(.Ld_err_mid)
    FIELD(16)
    TEXT(.Ld_lparen)
    NUMBER(R_LINE)
    TEXT(.Ld_col)
    NUMBER(R_COLUMN)
    cmpl $0,R_PARAM(%rbx)
    je 1f
    TEXT(.Ld_arg)
    NUMBER(R_PARAM)
1:  TEXT(.Ld_rparen_nl)
    NUMBER(R_START)
    TEXT(.Ld_nl)
    NUMBER(R_LINE)
    TEXT(.Ld_pipe)
    callq Lexcerpt
    TEXT(.Ld_nl)
    cmpq $0,R_EXPECT(%rbx)
    je 2f
    TEXT(.Ld_note_exp)
    movl R_EXPECT(%rbx),%eax
    callq Ltype
    TEXT(.Ld_note_got)
    movl R_GOT(%rbx),%eax
    callq Ltype
    TEXT(.Ld_note_end)
2:  TEXT(.Ld_help_pre)
    FIELD(24)
    TEXT(.Ld_nl)
    cmpq $0,R_SUGGEST(%rbx)
    je Lfinish
    TEXT(.Ld_sug_pre)
    movq R_SUGGEST(%rbx),%rsi
    callq Lappend
    TEXT(.Ld_sug_post)
    jmp Lfinish

Ltype:
    testl $TY_TASK,%eax
    jz 1f
    andl $~TY_TASK,%eax
    pushq %rax
    TEXT(.Ld_ty_task)
    popq %rax
    callq Ltype
    TEXT(.Ld_ty_gt)
    retq
1:  testl $TY_CONST,%eax
    jz 2f
    andl $~TY_CONST,%eax
    pushq %rax
    TEXT(.Ld_ty_ro)
    popq %rax
2:  testl $TY_ARRAY,%eax
    jz 3f
    andl $~TY_ARRAY,%eax
    callq Ltype
    TEXT(.Ld_ty_arr)
    retq
3:  cmpl $TY_RANGE,%eax
    ja 4f
    leaq Ltypes(%rip),%rsi
    movq (%rsi,%rax,8),%rsi
    jmp Lappend
4:  subl $TY_STRUCT_BASE,%eax
    cmpl $STRUCT_LIMIT,%eax
    jae 5f
    cmpl NSTRUCTS(%r13),%eax
    jae 5f
    imull $STRUCT_SIZE,%eax,%eax
    movq STRUCTS(%r13,%rax),%rsi
    callq LvalidName
    jnc Lappend
5:  TEXT(.Ld_ty_unk)
    retq

// Print a bounded source window. Suppress control characters, including
// terminal escape sequences. Count scalar columns, not UTF-8 bytes.
Lexcerpt:
    movq R_SOURCE(%rbx),%r8
    movq %r8,%r9
    addq R_START(%rbx),%r8
    addq R_END(%rbx),%r9
    leaq -96(%r8),%rsi
    cmpq R_MARGIN(%rbx),%rsi
    cmovbq R_MARGIN(%rbx),%rsi
    leaq 160(%r8),%rdx
    xorl %r10d,%r10d
    xorl %r11d,%r11d
1:  cmpq %rdx,%rsi
    jae 5f
    movzbl (%rsi),%eax
    testl %eax,%eax
    jz 5f
    cmpl $10,%eax
    je 5f
    cmpq %r8,%rsi
    jae 2f
    incl %r10d
    jmp 3f
2:  cmpq %r9,%rsi
    jae 3f
    incl %r11d
3:  incq %rsi
    testb %al,%al
    js 4f
    cmpb $32,%al
    jb 7f
    cmpb $127,%al
    jne 8f
7:  movl $32,%eax
8:  callq Lput
    jmp 1b
4:  callq Lutf8
    jmp 1b
5:  TEXT(.Ld_nl)
    movl R_LINE(%rbx),%eax
    movl $10,%ecx
6:  incl %r10d
    xorl %edx,%edx
    divl %ecx
    testl %eax,%eax
    jnz 6b
    movl $32,%eax
    callq Lput
    TEXT(.Ld_pipe)
    decq %r10
    jz 2f
    movl $32,%eax
1:  callq Lput
    decq %r10
    jnz 1b
2:  movl $94,%eax
3:  callq Lput
    decq %r11
    jg 3b
    retq

Lescape:
    cmpq %rdx,%rsi
    jae 4f
    movzbl (%rsi),%eax
    incq %rsi
    testb %al,%al
    js 3f
    cmpb $32,%al
    jb 2f
    cmpb $92,%al
    je 1f
    cmpb $34,%al
    jne 5f
1:  movl %eax,%ecx
    movl $92,%eax
    callq Lput
    movl %ecx,%eax
5:  callq Lput
    jmp Lescape
2:  movl %eax,%ecx
    movl $92,%eax
    callq Lput
    movl $117,%eax
    callq Lput
    movl $48,%eax
    callq Lput
    callq Lput
    leaq Lhex(%rip),%rdi
    movl %ecx,%eax
    shrl $4,%eax
    movb (%rdi,%rax),%al
    callq Lput
    andl $15,%ecx
    movb (%rdi,%rcx),%al
    jmp 5b
3:  callq Lutf8
    jmp Lescape
4:  retq

// The initial non-ASCII byte is in al. Validate each complete scalar
// before copying it. Malformed bytes produce a single U+FFFD each.
Lutf8:
    cmpb $194,%al
    jb 8f
    cmpb $244,%al
    ja 8f
    movl $1,%ecx
    cmpb $224,%al
    jb 1f
    incl %ecx
    cmpb $240,%al
    jb 1f
    incl %ecx
1:  leaq (%rsi,%rcx),%rdi
    cmpq %rdx,%rdi
    ja 8f
    cmpb $224,%al
    jne 2f
    cmpb $160,(%rsi)
    jb 8f
2:  cmpb $237,%al
    jne 3f
    cmpb $160,(%rsi)
    jae 8f
3:  cmpb $240,%al
    jne 4f
    cmpb $144,(%rsi)
    jb 8f
4:  cmpb $244,%al
    jne 5f
    cmpb $144,(%rsi)
    jae 8f
5:  pushq %rax
6:  movb -1(%rsi,%rcx),%al
    andb $192,%al
    cmpb $128,%al
    jne 9f
    decl %ecx
    jnz 6b
    popq %rax
7:  callq Lput
    lodsb
    cmpq %rdi,%rsi
    jb 7b
    jmp Lput
9:  popq %rax
8:  movl $239,%eax
    callq Lput
    movl $191,%eax
    callq Lput
    movl $189,%eax
    jmp Lput
