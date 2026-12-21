// Parse the flat request protocol without evaluating command text.
// Quoted fields are unescaped in-place. No object fields are retained
// after the next command is read. Reject duplicate and unknown fields.
LparseJson:
    cmpb $123,(%r12)
    jne LparseError
LjsonField:
    incq %r12
    callq LskipSpace
    callq Lquoted
    jc LparseError
    movq %rax,%r13
    callq LskipSpace
    cmpb $58,(%r12)
    jne LparseError
    incq %r12
    callq LskipSpace
    cmpb $34,(%r12)
    jne LjsonBare
    callq Lquoted
    jc LparseError
    movq %rax,%r14
    callq LskipSpace
    movzbl (%r12),%r15d
    jmp LjsonKey
LjsonBare:
    movq %r12,%r14
    // Only line numbers and scalar set values may be unquoted. Validate
    // their grammar here, before strtod can admit hex floats or NaNs.
    cmpb $116,(%r12)
    je 5f
    cmpb $102,(%r12)
    je 6f
    cmpb $45,(%r12)
    jne 1f
    incq %r12
1:  cmpb $48,(%r12)
    jne 2f
    incq %r12
    jmp 3f
2:  callq Ldigits
3:  cmpb $46,(%r12)
    jne 4f
    incq %r12
    callq Ldigits
4:  movb (%r12),%al
    orb $32,%al
    cmpb $101,%al
    jne 8f
    incq %r12
    cmpb $43,(%r12)
    je 1f
    cmpb $45,(%r12)
    jne 2f
1:  incq %r12
2:  callq Ldigits
    jmp 8f
5:  leaq Ltrue(%rip),%rdi
    jmp 7f
6:  leaq Lfalse(%rip),%rdi
7:  movb (%rdi),%al
    testb %al,%al
    jz 8f
    cmpb %al,(%r12)
    jne LparseError
    incq %rdi
    incq %r12
    jmp 7b
8:  movq %r12,%r15
    callq LskipSpace
    movzbl (%r12),%eax
    movb $0,(%r15)
    orl $256,%eax
    movl %eax,%r15d
LjsonKey:
    movq %r13,%rdi
    leaq Lcmd(%rip),%rsi
    callq _strcmp
    testl %eax,%eax
    jz 1f
    movq %r13,%rdi
    leaq Lvalue(%rip),%rsi
    callq _strcmp
    testl %eax,%eax
    jz 2f
    movq %r13,%rdi
    leaq Lline(%rip),%rsi
    callq _strcmp
    testl %eax,%eax
    jz 3f
    testl $256,%r15d
    jnz LparseError
    movq %r13,%rdi
    leaq Lname(%rip),%rsi
    callq _strcmp
    testl %eax,%eax
    jz 3f
    movq %r13,%rdi
    leaq Lcode(%rip),%rsi
    callq _strcmp
    testl %eax,%eax
    jnz LparseError
3:  leaq DB_ARG(%rbx),%rax
    jmp 4f
2:  leaq DB_VALUE(%rbx),%rax
    jmp 4f
1:  testl $256,%r15d
    jnz LparseError
    leaq DB_KEY(%rbx),%rax
4:  cmpq $0,(%rax)
    jne LparseError
    movq %r14,(%rax)
    cmpb $44,%r15b
    je LjsonField
    cmpb $125,%r15b
    jne LparseError
    incq %r12
    callq LskipSpace
    cmpb $0,(%r12)
    jne LparseError
    cmpq $0,DB_KEY(%rbx)
    je LparseError
Lparsed:
    movl $1,%eax
    LEAVE
LparseError:
    xorl %eax,%eax
    LEAVE
Ldigits:
    movq %r12,%rcx
1:  movzbl (%r12),%eax
    subl $48,%eax
    cmpl $9,%eax
    ja 2f
    incq %r12
    jmp 1b
2:  cmpq %rcx,%r12
    je LparseError
    retq
Lquoted:
    cmpb $34,(%r12)
    jne 8f
    incq %r12
    movq %r12,%rax
    movq %r12,%rdi
1:  movb (%r12),%cl
    incq %r12
    cmpb $32,%cl
    jb 8f
    cmpb $34,%cl
    je 7f
    cmpb $92,%cl
    jne 5f
    movb (%r12),%cl
    incq %r12
    cmpb $34,%cl
    je 5f
    cmpb $92,%cl
    je 5f
    cmpb $47,%cl
    je 5f
    cmpb $110,%cl
    jne 2f
    movb $10,%cl
    jmp 5f
2:  cmpb $114,%cl
    jne 3f
    movb $13,%cl
    jmp 5f
3:  cmpb $116,%cl
    jne 4f
    movb $9,%cl
    jmp 5f
4:  cmpb $98,%cl
    jne 6f
    movb $8,%cl
    jmp 5f
6:  cmpb $102,%cl
    jne 9f
    movb $12,%cl
    jmp 5f
9:  cmpb $117,%cl
    jne 8f
    callq Lunicode
    jc 8f
    jmp 1b
5:  movb %cl,(%rdi)
    incq %rdi
    jmp 1b
7:  movb $0,(%rdi)
    clc
    retq
8:  stc
    retq

// Decode the fixed four hex digits following a Unicode escape. The
// command terminator cannot be consumed as a digit. CF means malformed.
LhexUnit:
    xorl %edx,%edx
    movl $4,%r8d
1:  movzbl (%r12),%ecx
    subl $48,%ecx
    cmpl $9,%ecx
    jbe 2f
    orl $32,%ecx
    subl $(97-48),%ecx
    cmpl $5,%ecx
    ja 3f
    addl $10,%ecx
2:  shll $4,%edx
    orl %ecx,%edx
    incq %r12
    decl %r8d
    jnz 1b
    clc
    retq
3:  stc
    retq

// Combine surrogate pairs before UTF-8 encoding. In-place decoding
// always shortens the command. Reject NUL rather than truncate a key.
Lunicode:
    callq LhexUnit
    jc 9f
    testl %edx,%edx
    jz 9f
    leal -0xd800(%rdx),%r9d
    cmpl $0x800,%r9d
    jae 1f
    cmpl $0x400,%r9d
    jae 9f
    cmpb $92,(%r12)
    jne 9f
    cmpb $117,1(%r12)
    jne 9f
    addq $2,%r12
    callq LhexUnit
    jc 9f
    subl $0xdc00,%edx
    cmpl $0x400,%edx
    jae 9f
    shll $10,%r9d
    leal 0x10000(%rdx,%r9),%edx
1:  movl %edx,%r9d
    cmpl $128,%edx
    jb 5f
    movl $6,%ecx
    movb $0xc0,%r8b
    cmpl $0x800,%edx
    jb 3f
    movl $12,%ecx
    movb $0xe0,%r8b
    cmpl $0x10000,%edx
    jb 3f
    movl $18,%ecx
    movb $0xf0,%r8b
3:  shrl %cl,%edx
    orb %r8b,%dl
4:  movb %dl,(%rdi)
    incq %rdi
    subl $6,%ecx
    movl %r9d,%edx
    shrl %cl,%edx
    andb $63,%dl
    orb $128,%dl
    testl %ecx,%ecx
    jnz 4b
5:  movb %dl,(%rdi)
    incq %rdi
    clc
    retq
9:  stc
    retq
