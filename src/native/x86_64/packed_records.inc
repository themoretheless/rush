// Count each record containing the needle once. There is no allocation or
// conversion between layouts. The C ABI uses packed bytes, while the JIT
// represents both buffer and string bytes in the low byte of 8-byte slots.
.p2align 4
.globl _rush_asm_u8_count_records
_rush_asm_u8_count_records:
    CHECK(%rdi,1,LrecordsZero)
    cmpq BUF_LEN_OFF(%rdi),%rsi
    cmovgq BUF_LEN_OFF(%rdi),%rsi
    movq BUF_DATA_OFF(%rdi),%rdi
    movl $1,%r9d
    jmp LrecordsBegin

.private_extern _rx_count_records
_rx_count_records:
    cmpq (%rdi),%rsi
    cmovgq (%rdi),%rsi
    movq BUF_DATA(%rdi),%rdi
    movl $8,%r9d
LrecordsBegin:
    testq %rsi,%rsi
    jle LrecordsZero
    testq %rcx,%rcx
    jle LrecordsZero
    movq STR_LEN_OFF(%rcx),%r8
    cmpq %rsi,%r8
    ja LrecordsZero
    addq $STR_DATA_OFF,%rcx
    imulq %r9,%r8
    movq %rcx,%r11
    addq %r8,%r11
    jo LrecordsZero
    // Work in physical bytes. r10 is the exclusive bound on full
    // candidate starts. esi keeps only the logical bytes in a SIMD mask.
    imulq %r9,%rsi
    leaq (%rdi,%rsi),%r10
    movl $0xffff,%esi
    movzbl %dl,%edx
    imull $0x01010101,%edx,%eax
    movd %eax,%xmm0
    pshufd $0,%xmm0,%xmm0
    cmpq $1,%r9
    je 1f
    movl $0x0101,%esi
1:  xorl %eax,%eax
    testq %r8,%r8
    jz LrecordsEmpty

    // A needle containing a separator cannot occur within a record.
    xorl %r11d,%r11d
1:  cmpb %dl,(%rcx,%r11)
    je LrecordsZero
    addq %r9,%r11
    cmpq %r8,%r11
    jb 1b
    subq %r9,%r8               // offset of the last needle byte
    subq %r8,%r10
    movzbl (%rcx),%r11d
    imull $0x01010101,%r11d,%r11d
    movd %r11d,%xmm1
    pshufd $0,%xmm1,%xmm1
    movzbl (%rcx,%r8),%r11d
    imull $0x01010101,%r11d,%r11d
    movd %r11d,%xmm2
    pshufd $0,%xmm2,%xmm2

    // Test both endpoints in parallel. The second vector ends no
    // later than the slice end, even when the needle ends at a guard.
.p2align 4
LrecordsSeek:
    movq %r10,%r11
    subq %rdi,%r11
    cmpq $16,%r11
    jl LrecordsTail
    movdqu (%rdi),%xmm3
    movdqu (%rdi,%r8),%xmm4
    pcmpeqb %xmm1,%xmm3
    pcmpeqb %xmm2,%xmm4
    pand %xmm4,%xmm3
    pmovmskb %xmm3,%r11d
    andl %esi,%r11d
    jnz 1f
    addq $16,%rdi
    jmp LrecordsSeek
1:  bsfl %r11d,%r11d
    addq %r11,%rdi
    jmp LrecordsVerify
LrecordsTail:
    cmpq %r10,%rdi
    jae LrecordsDone
    movzbl (%rdi),%r11d
    cmpb (%rcx),%r11b
    jne LrecordsNext
LrecordsVerify:
    movq %r9,%r11
1:  cmpq %r8,%r11
    ja LrecordsHit
    movb (%rdi,%r11),%dl
    cmpb (%rcx,%r11),%dl
    jne LrecordsNext
    addq %r9,%r11
    jmp 1b
LrecordsNext:
    addq %r9,%rdi
    jmp LrecordsSeek

    // Once a record matches, resume only after its first delimiter.
LrecordsHit:
    movd %xmm0,%edx
    incq %rax
    addq %r8,%rdi
    addq %r9,%rdi
LrecordsSkip:
    movq %r10,%r11
    subq %rdi,%r11
    cmpq $16,%r11
    jl 2f
    movdqu (%rdi),%xmm3
    pcmpeqb %xmm0,%xmm3
    pmovmskb %xmm3,%r11d
    andl %esi,%r11d
    jnz 1f
    addq $16,%rdi
    jmp LrecordsSkip
1:  bsfl %r11d,%r11d
    addq %r11,%rdi
    jmp LrecordsNext
2:  cmpq %r10,%rdi
    jae LrecordsDone
    cmpb %dl,(%rdi)
    je LrecordsNext
    addq %r9,%rdi
    jmp 2b

    // Empty keys count delimiters plus a nonempty unterminated tail.
    // Sum byte flags as two qwords so no lane can wrap.
LrecordsEmpty:
    movq %r10,%r11
    subq %r9,%r11
    cmpb %dl,(%r11)
    setne %al
    pcmpeqb %xmm1,%xmm1
    cmpq $1,%r9
    jne 1f
    psrlw $15,%xmm1
    packuswb %xmm1,%xmm1
    jmp 2f
1:  psrlq $63,%xmm1
2:  pxor %xmm2,%xmm2
    pxor %xmm3,%xmm3
3:  movq %r10,%r11
    subq %rdi,%r11
    cmpq $16,%r11
    jb 4f
    movdqu (%rdi),%xmm4
    pcmpeqb %xmm0,%xmm4
    pand %xmm1,%xmm4
    psadbw %xmm2,%xmm4
    paddq %xmm4,%xmm3
    addq $16,%rdi
    jmp 3b
4:  pshufd $0x4e,%xmm3,%xmm4
    paddq %xmm4,%xmm3
    movq %xmm3,%r11
    addq %r11,%rax
    xorl %r11d,%r11d
5:  cmpq %r10,%rdi
    jae LrecordsDone
    cmpb %dl,(%rdi)
    sete %r11b
    addq %r11,%rax
    addq %r9,%rdi
    jmp 5b
LrecordsZero:
    xorl %eax,%eax
LrecordsDone:
    retq
