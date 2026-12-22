// A false positive in comments only reserves space. The expander
// recognizes complete tokens. Never read beyond the caller's span.
// Precondition: r12 >= 8 (the sole caller guards with `cmpq $8,%r12`
// in runtime.S before calling); the -7 end pointer below relies on it.
.const
.p2align 4
// 'c' xor 'm' = 0x0e and 'd' xor 'r' = 0x16; those two XORs differ in
// bits 0x18, so mask 0xe7 (~0x18) clears exactly the differing bits and
// the shared value 0x0e & 0xe7 = 0x06 matches both candidates.
LctMask:  .fill 16,1,0xe7
LctValue: .fill 16,1,0x06
.text
LctCandidate:
    movq %rbx,%r8
    leaq -7(%rbx,%r12),%r9
    movabsq $0x656d6974706d6f63,%r10   // comptime
    movabsq $0x625f657669726564,%r11   // derive_b
    cmpq $23,%r12
    jb 4f
1:  movdqu (%r8),%xmm0
    movdqu 2(%r8),%xmm1
    pxor %xmm1,%xmm0
    pand LctMask(%rip),%xmm0
    pcmpeqb LctValue(%rip),%xmm0
    pmovmskb %xmm0,%edx
    testl %edx,%edx
    jz 3f
2:  bsfl %edx,%eax
    cmpq %r10,(%r8,%rax)
    je 5f
    cmpq %r11,(%r8,%rax)
    je 5f
    leal -1(%rdx),%eax
    andl %eax,%edx
    jnz 2b
3:  addq $16,%r8
    leaq 16(%r8),%rax
    cmpq %r9,%rax
    jbe 1b
    cmpq %r9,%r8
    je 6f
4:  cmpq %r10,(%r8)
    je 5f
    cmpq %r11,(%r8)
    je 5f
    incq %r8
    cmpq %r9,%r8
    jb 4b
6:  clc
    retq
5:  stc
    retq
