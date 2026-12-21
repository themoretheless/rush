// Expand one body [rbx,r11). A field loop can expand its interior
// once per field. Neither user macros nor loop templates recurse.
LctSubstitute:
    movq %rbx,CT_FROM(%r12)
LctBodyToken:
    callq LctNext
    cmpq %r11,%rsi
    je LctFlush
    ja LlexError
    testl %eax,%eax
    jz LlexError
    cmpl $34,%eax
    je LctString
    cmpl $36,%eax
    je 1f
    cmpl $64,%eax
    je 2f
    cmpl $8,%edx
    jne LctBodyToken
    movabsq $0x656d6974706d6f63,%rax  // comptime
    cmpq %rax,(%rsi)
    jne LctBodyToken
    callq LctFlush
    callq LctLoop
    jmp LctSubstitute
1:  callq LctSplice
    jc LlexError
    jmp LctSubstitute
2:  callq LctReflect
    jc LlexError
    jmp LctSubstitute

// Builder bodies may splice a name into a quoted diagnostic. Braces
// in the literal are never block delimiters. Keep unbound dollar names
// and ordinary addresses verbatim inside the string.
LctString:
    pushq %r11
    leaq -1(%rbx),%r11
    leaq 1(%rsi),%rbx
1:  cmpq %r11,%rbx
    ja LlexError
    je 5f
    movq %rbx,%rsi
    movzbl (%rbx),%eax
    incq %rbx
    cmpl $36,%eax
    je 2f
    cmpl $64,%eax
    jne 1b
    movb (%rbx),%al
    callq Lletter
    ja 1b
    cmpb $40,4(%rbx)
    je 3f
    cmpb $40,7(%rbx)
    jne 1b
3:  callq LctReflect
    jc 1b
    jmp 4f
2:  movb (%rbx),%al
    cmpb $123,%al
    jne 6f
    movb 1(%rbx),%al
6:
    callq Lletter
    ja 1b
    callq LctSplice
    jc 1b
4:  movq %rbx,CT_FROM(%r12)
    jmp 1b
5:  incq %rbx
    popq %r11
    jmp LctBodyToken

LctSplice:
    callq LctFlush
    movq %rsi,CT_FROM(%r12)
    cmpb $123,(%rbx)
    je 1f
    callq LctOperand
    jc 2f
    callq LctAppend
    clc
    retq
1:  incq %rbx
    callq LctOperand
    jc 2f
    callq LctAppend
    CT_EXPECT(125)
    clc
2:  retq

// Resolve a parameter or field property. Carry on a literal identifier
// allows @name and @size_of to refer directly to a declared type.
LctOperand:
    CT_EXPECT(CT_IDENT)
    cmpb $46,(%rbx)
    jne LctParameter
    movq CT_LOOP(%r12),%rdi
    testq %rdi,%rdi
    jz LctParameter
    cmpq (CT_LOOP+8)(%r12),%rdx
    jne LctParameter
    movq %rdx,%rcx
    pushq %rsi
    repe cmpsb
    popq %rsi
    je LctProperty
LctParameter:
    leaq CT_PARAMS(%r8),%r9
    movq %r9,%r10
    addq CT_ARITY(%r8),%r10
    movl $16,%eax
    callq LctFind
    cmpq %r10,%r9
    je 1f
    subq %r8,%r9
    movq (CT_ARGS-CT_PARAMS)(%r12,%r9),%rsi
    movq (CT_ARGS-CT_PARAMS+8)(%r12,%r9),%rdx
    clc
    retq
1:  stc
    retq

LctProperty:
    incq %rbx
    CT_EXPECT(CT_IDENT)
    cmpl $4,%edx
    jne LlexError
    leaq CT_FIELD(%r12),%rdi
    cmpl $0x656d616e,(%rsi)          // name
    je 1f
    cmpl $0x65707974,(%rsi)          // type
    jne LlexError
    addq $16,%rdi
1:  movq (%rdi),%rsi
    movq 8(%rdi),%rdx
    clc
    retq

LctReflect:
    callq LctFlush
    movq %rsi,CT_FROM(%r12)
    CT_EXPECT(CT_IDENT)
    cmpl $4,%edx
    je 1f
    cmpl $7,%edx
    jne 5f
    cmpl $0x657a6973,(%rsi)          // size_of
    jne 2f
    cmpl $0x666f5f65,3(%rsi)
    jne 5f
    callq LctReflectedType
    movl $8,%eax
    cmpq %r10,%r9
    je 3f
    pushq %rbx
    pushq %r11
    movq 16(%r9),%rbx
    xorl %r11d,%r11d
    callq LctWalkFields
    leal (,%r9,8),%eax
    popq %r11
    popq %rbx
3:  callq LctDecimal
    clc
    retq
1:  cmpl $0x656d616e,(%rsi)          // name
    jne 5f
    CT_EXPECT(40)
    callq LctOperand
    cmpq %r15,%r14
    jae LlexError
    movb $34,(%r14)
    incq %r14
    callq LctAppend
    cmpq %r15,%r14
    jae LlexError
    movb $34,(%r14)
    incq %r14
    jmp 4f
2:  cmpl $0x61666564,(%rsi)          // default
    jne 5f
    cmpl $0x746c7561,3(%rsi)
    jne 5f
    CT_EXPECT(40)
    callq LctOperand
    callq LctDefault
4:  CT_EXPECT(41)
    clc
    retq
5:  stc
    retq

LctDecimal:
    subq $16,%rsp
    leaq 16(%rsp),%rsi
    movl $10,%edi
1:  xorl %edx,%edx
    divl %edi
    addb $48,%dl
    decq %rsi
    movb %dl,(%rsi)
    testl %eax,%eax
    jnz 1b
    leaq 16(%rsp),%rdx
    subq %rsi,%rdx
    callq LctAppend
    addq $16,%rsp
    retq

.const
LctZero: .ascii "0.0"
LctEmpty: .ascii "\"\""
.text
LctDefault:
    movl (%rsi),%eax
    cmpl $5,%edx
    jne 1f
    cmpl $0x616f6c66,%eax            // float
    jne 2f
    cmpb $116,4(%rsi)
    je 3f
1:  cmpl $3,%edx
    jne 2f
    andl $0xffffff,%eax
    cmpl $0x343666,%eax             // f64
    je 3f
    cmpl $0x323366,%eax             // f32
    je 3f
    cmpl $0x727473,%eax             // str
    jne 2f
    leaq LctEmpty(%rip),%rsi
    movl $2,%edx
    jmp LctAppend
2:  movl $1,%edx
    jmp 4f
3:  movl $3,%edx
4:  leaq LctZero(%rip),%rsi
    jmp LctAppend

LctReflectedType:
    CT_EXPECT(40)
    callq LctOperand
    leaq CT_STRUCTS(%r12),%r9
    movq CT_NEXT_STRUCT(%r12),%r10
    movl $CT_STRUCT_SIZE,%eax
    callq LctFind
    CT_EXPECT(41)
    retq

LctLoop:
    cmpq $0,CT_LOOP(%r12)
    jne LlexError
    CT_EXPECT(CT_IDENT)
    cmpl $3,%edx
    jne LlexError
    movl (%rsi),%eax
    andl $0xffffff,%eax
    cmpl $0x726f66,%eax             // for
    jne LlexError
    CT_EXPECT(CT_IDENT)
    movq %rsi,CT_LOOP(%r12)
    movq %rdx,(CT_LOOP+8)(%r12)
    CT_EXPECT(CT_IDENT)
    cmpl $2,%edx
    jne LlexError
    cmpw $0x6e69,(%rsi)             // in
    jne LlexError
    CT_EXPECT(64)
    CT_EXPECT(CT_IDENT)
    cmpl $6,%edx
    jne LlexError
    cmpl $0x6c656966,(%rsi)          // fields
    jne LlexError
    cmpw $0x7364,4(%rsi)
    jne LlexError
    callq LctReflectedType
    cmpq %r10,%r9
    je LlexError
    pushq %r11
    pushq 16(%r9)
    callq LctBlock
    cmpq %r11,%rsi
    jae LlexError
    movq %rsi,%r11
    xchgq %rbx,(%rsp)
    callq LctWalkFields
    popq %rbx
    popq %r11
    movq $0,CT_LOOP(%r12)
    retq

// r11 is zero for size queries. Preserve the active field when
// reflecting a type from the inside of an existing loop.
LctWalkFields:
    xorl %r9d,%r9d
1:  callq LctNext
    cmpl $125,%eax
    je 7f
    cmpl $CT_IDENT,%eax
    jne LlexError
    cmpl $3,%edx
    jne 2f
    movl (%rsi),%eax
    andl $0xffffff,%eax
    cmpl $0x627570,%eax             // pub
    je 1b
2:  cmpl $8,%edx
    jne 3f
    movabsq $0x796c6e6f64616572,%rax  // readonly
    cmpq %rax,(%rsi)
    je 1b
3:  incl %r9d
    cmpl $CT_MAX_FIELDS,%r9d
    ja LlexError
    testq %r11,%r11
    jz 4f
    movq %rsi,CT_FIELD(%r12)
    movq %rdx,(CT_FIELD+8)(%r12)
4:  CT_EXPECT(58)
    CT_EXPECT(CT_IDENT)
    testq %r11,%r11
    jz 5f
    movq %rsi,CT_TYPE(%r12)
    movq %rdx,(CT_TYPE+8)(%r12)
    pushq %rbx
    pushq %r9
    pushq %r10
    movq %r10,%rbx
    callq LctSubstitute
    popq %r10
    popq %r9
    popq %rbx
5:  callq LctNext
    cmpl $44,%eax
    je 1b
    cmpl $125,%eax
    jne LlexError
7:  retq
