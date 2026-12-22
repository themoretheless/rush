// The JIT stores bytes in widened slots and the C ABI stores them
// contiguously. Select the layout at assembly time. Both callers validate
// the descriptors before entering here and supply SPAN and DISJOINT.
#ifdef PACKED_ABI
#define K_DATA BUF_DATA_OFF
#define K_LEN BUF_LEN_OFF
#define K_BYTE 1
#else
#define K_DATA BUF_DATA
#define K_LEN 0
#define K_BYTE 8
#endif

Lramp64:
    SPAN(%rdi,%rsi,%rdx,%rax,Linvalid)
    testq %r9,%r9
    js Linvalid
    movq K_DATA(%rdi),%rdi
    leaq (%rdi,%rsi,8),%rdi
    movq %rdx,%rax
    testq %rdx,%rdx
    jz 2f
    movq %rcx,%rsi
    movq %r9,%r10
1:  movq %rcx,(%rdi)
    addq $8,%rdi
    addq %r8,%rcx
    decq %r10
    cmovzq %rsi,%rcx
    cmovzq %r9,%r10
    decq %rdx
    jnz 1b
2:  retq

// Each descriptor is (byte offset << 32) | byte count. r9 and r10
// own the two byte buffers, r11 is the next destination offset. A
// failed span leaves the preceding output intact, as on ARM64.
LcopySpan:
    movq (%rdx),%rsi
    addq $8,%rdx
    movl %esi,%ecx
    shrq $32,%rsi
    leaq (%rsi,%rcx),%rax
    cmpq K_LEN(%r9),%rax
    ja 1f
    leaq (%r11,%rcx),%rax
    cmpq K_LEN(%r10),%rax
    ja 1f
    movq K_DATA(%r9),%rdi
    leaq (%rdi,%rsi,K_BYTE),%rsi
    movq K_DATA(%r10),%rdi
    leaq (%rdi,%r11,K_BYTE),%rdi
#ifdef PACKED_ABI
    cmpq $16,%rcx
    jae LspanVectors
    cmpq $8,%rcx
    jb 2f
    movq (%rsi),%xmm2
    movq -8(%rsi,%rcx),%xmm3
    movq %xmm2,(%rdi)
    movq %xmm3,-8(%rdi,%rcx)
    clc
    retq
2:  rep movsb
#else
    rep movsq
#endif
    clc
    retq
1:  stc
    retq

#ifdef PACKED_ABI
// The final load ends at the span boundary. Its head may overlap only
// bytes previously copied. xmm0 and xmm1 belong to the gather loop.
.p2align 4
LspanVectors:
    cmpq $64,%rcx
    jb 2f
1:  movdqu (%rsi),%xmm2
    movdqu 16(%rsi),%xmm3
    movdqu 32(%rsi),%xmm4
    movdqu 48(%rsi),%xmm5
    movdqu %xmm2,(%rdi)
    movdqu %xmm3,16(%rdi)
    movdqu %xmm4,32(%rdi)
    movdqu %xmm5,48(%rdi)
    addq $64,%rsi
    addq $64,%rdi
    subq $64,%rcx
    cmpq $64,%rcx
    jae 1b
    testq %rcx,%rcx
    jz 4f
2:  cmpq $16,%rcx
    jbe 3f
    movdqu (%rsi),%xmm2
    movdqu %xmm2,(%rdi)
    addq $16,%rsi
    addq $16,%rdi
    subq $16,%rcx
    jmp 2b
3:  movdqu -16(%rsi,%rcx),%xmm2
    movdqu %xmm2,-16(%rdi,%rcx)
4:  clc
    retq
#endif
Lconcat8:
    DISJOINT(%rdi,%rdx,Linvalid)
    DISJOINT(%rdi,%rcx,Linvalid)
    cmpq K_LEN(%rdi),%rsi
    ja Linvalid
    movq %rdi,%r10
    movq %rdx,%r9
    movq %rsi,%r11
    movq K_DATA(%rcx),%rdx
    movq K_LEN(%rcx),%r8
    testq %r8,%r8
    jz 2f
1:  callq LcopySpan
    jc Linvalid
    movq %rax,%r11
    decq %r8
    jnz 1b
2:  movq %r11,%rax
    retq

// Gather the prefix once, followed by stride consecutive descriptors
// per requested row. Guard both output tables before the first store.
// The native arena limits count. C descriptors need an overflow check.
Lgather8:
    // Byte buffers and typed tables can share storage through u8_as_i64.
    // Only the three read-only inputs may overlap each other.
    DISJOINT(%rdi,%r9,Linvalid)
    DISJOINT(%rsi,%r9,Linvalid)
    DISJOINT(%rdx,%r9,Linvalid)
    DISJOINT(%rdi,8(%rsp),Linvalid)
    DISJOINT(%rsi,8(%rsp),Linvalid)
    DISJOINT(%rdx,8(%rsp),Linvalid)
    DISJOINT(%rdi,16(%rsp),Linvalid)
    DISJOINT(%rsi,16(%rsp),Linvalid)
    DISJOINT(%rdx,16(%rsp),Linvalid)
    DISJOINT(%r9,8(%rsp),Linvalid)
    DISJOINT(%r9,16(%rsp),Linvalid)
    DISJOINT(8(%rsp),16(%rsp),Linvalid)
    SPAN(%rdx,%rcx,%r8,%rax,Linvalid)
    cmpq $2,K_LEN(%rsi)
    jb Linvalid
    movq 8(%rsp),%r10
    movq 16(%rsp),%r11
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    movq %r8,%rbx
    movq K_DATA(%rdx),%r15
    leaq (%r15,%rcx,8),%r15
    movq K_DATA(%rsi),%rdx
    movq (%rdx),%rax
    testq %rax,%rax
    js LgatherInvalid
    movl %eax,%ebp
    testl %ebp,%ebp
    jle LgatherInvalid
    shrq $32,%rax
    movq %rax,%xmm0
    movq 8(%rdx),%r8
    addq $16,%rdx
    movq K_LEN(%rsi),%rax
    subq $2,%rax
    subq %r8,%rax
    jb LgatherInvalid
    leaq (%rdx,%r8,8),%r14
    movq %rdx,%rsi
    xorl %edx,%edx
    divq %rbp
    movq %rax,%xmm1
    movq %rsi,%rdx
    movq %rbp,%rax
    imulq %rbx,%rax
#ifdef PACKED_ABI
    jo LgatherInvalid
#endif
    addq %r8,%rax
    cmpq K_LEN(%r10),%rax
    ja LgatherInvalid
    cmpq K_LEN(%r11),%rax
    ja LgatherInvalid
    movq K_DATA(%r10),%r12
    movq K_DATA(%r11),%r13
    movq %r9,%r10
    movq %rdi,%r9
    xorl %r11d,%r11d
    testq %r8,%r8
    jnz LgatherItem
LgatherRow:
    testq %rbx,%rbx
    jz LgatherDone
    movq (%r15),%rax
    addq $8,%r15
    movq %xmm0,%rcx
    subq %rcx,%rax
    movq %xmm1,%rcx
    cmpq %rcx,%rax
    jae LgatherInvalid
    imulq %rbp,%rax
    leaq (%r14,%rax,8),%rdx
    movq %rbp,%r8
    decq %rbx
LgatherItem:
    callq LcopySpan
    jc LgatherInvalid
    movq %r11,(%r12)
    movq %rax,%rcx
    subq %r11,%rcx
    movq %rcx,(%r13)
    addq $8,%r12
    addq $8,%r13
    movq %rax,%r11
    decq %r8
    jnz LgatherItem
    jmp LgatherRow
LgatherInvalid:
    movq $-22,%r11
LgatherDone:
    movq %r11,%rax
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    retq

// ASCII whitespace splits words. Non-ASCII input requests the Unicode
// fallback. A leading one distinguishes short keys with embedded NUL.
.macro ASCII_NEXT delim
    movzbl (%rdi),%ecx
    addq $(K_BYTE),%rdi
    testb %cl,%cl
    js LbyteError
    cmpb $(32),%cl
    je \delim
    leal -9(%rcx),%eax
    cmpl $(4),%eax
    jbe \delim
    leal -65(%rcx),%eax
    cmpl $(25),%eax
    ja 91f
    addl $(32),%ecx
91:
.endm
Ltoken8:
    SPAN(%rdi,%rsi,%rdx,%rax,Linvalid)
    movq K_LEN(%rcx),%r8
    testq %r8,%r8
    jz Linvalid
    movq K_DATA(%rcx),%r9
    movq K_DATA(%rdi),%rdi
    leaq (%rdi,%rsi,K_BYTE),%rdi
1:  xorl %esi,%esi
2:  testq %rdx,%rdx
    jz 5f
    decq %rdx
    ASCII_NEXT 4f
    cmpq %r8,%rsi
    jae 3f
    cmpb (%r9,%rsi,K_BYTE),%cl
    jne 3f
    incq %rsi
    jmp 2b
3:  movq $-1,%rsi
    jmp 2b
4:  cmpq %r8,%rsi
    jne 1b
5:  xorl %eax,%eax
    cmpq %r8,%rsi
    sete %al
    retq
Lwords8:
    DISJOINT(%rdi,%rcx,Linvalid)
    SPAN(%rdi,%rsi,%rdx,%rax,Linvalid)
    movq K_LEN(%rcx),%r8
    movq K_DATA(%rcx),%r9
    movq K_DATA(%rdi),%rdi
    leaq (%rdi,%rsi,K_BYTE),%rdi
    xorl %r10d,%r10d
1:  movl $1,%r11d
    xorl %esi,%esi
2:  testq %rdx,%rdx
    jz 3f
    decq %rdx
    ASCII_NEXT 3f
    shlq $8,%r11
    orq %rcx,%r11
    incq %rsi
    jmp 2b
3:  decq %rsi
    cmpq $6,%rsi
    ja 4f
    cmpq %r8,%r10
    jae Linvalid
    movq %r11,(%r9,%r10,8)
    incq %r10
4:  testq %rdx,%rdx
    jnz 1b
    movq %r10,%rax
    retq

#undef K_DATA
#undef K_LEN
#undef K_BYTE
