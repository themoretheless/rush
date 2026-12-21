// Reserve transient Darwin ABI bytes. rdi = checked byte length, r10 =
// JIT stack floor, rbp = saved aligned stack, r15 = result or null.
// Probe each stack page. Keep large spans off the bounded thread stack.
#define TEMP_LIMIT 16384
.macro IO_TEMP
    movq %rsp,%rbp
    cmpq $(TEMP_LIMIT),%rdi
    ja 94f
    movq %rsp,%r15
    subq %rdi,%r15
    andq $-16,%r15
    cmpq %r10,%r15
    jb 94f
91: leaq -4096(%rsp),%rax
    cmpq %r15,%rax
    jbe 92f
    movq %rax,%rsp
    movb $(0),(%rsp)
    jmp 91b
92: movq %r15,%rsp
    jmp 95f
94: callq _malloc
    movq %rax,%r15
95:
.endm

// Preserve the integer return value, including raw float bits.
.macro IO_TEMP_DONE
    cmpq %rsp,%r15
    je 96f
    testq %r15,%r15
    jz 96f
    movq %r15,%rdi
    movq %rax,%r15
    callq _free
    movq %r15,%rax
96: movq %rbp,%rsp
.endm

#ifndef IO_PACK_ONLY
// Expand backwards. The syscall may have filled the first n bytes of
// the same n slots. Load every byte in a block before the first store.
Lwiden:
    cmpq $8,%rcx
    jb 2f
    pxor %xmm4,%xmm4
1:  subq $8,%rcx
    movq (%rsi,%rcx),%xmm0
    punpcklbw %xmm4,%xmm0
    movdqa %xmm0,%xmm2
    punpcklwd %xmm4,%xmm0
    punpckhwd %xmm4,%xmm2
    movdqa %xmm0,%xmm1
    movdqa %xmm2,%xmm3
    punpckldq %xmm4,%xmm0
    punpckhdq %xmm4,%xmm1
    punpckldq %xmm4,%xmm2
    punpckhdq %xmm4,%xmm3
    movdqu %xmm0,(%rdi,%rcx,8)
    movdqu %xmm1,16(%rdi,%rcx,8)
    movdqu %xmm2,32(%rdi,%rcx,8)
    movdqu %xmm3,48(%rdi,%rcx,8)
    cmpq $8,%rcx
    jae 1b
2:  jrcxz 4f
3:  movzbl -1(%rsi,%rcx),%edx
    movq %rdx,-8(%rdi,%rcx,8)
    decq %rcx
    jne 3b
4:  retq
#endif

// Truncate before packing so high bits never turn into saturation.
// Output is disjoint scratch or the start of the same storage. Preserve
// both base registers across the conversion for the host callback.
Lnarrow:
    xorl %eax,%eax
    cmpq $8,%rcx
    jb 2f
    pcmpeqd %xmm4,%xmm4
    psrld $24,%xmm4
1:  movdqu (%rsi,%rax,8),%xmm0
    movdqu 16(%rsi,%rax,8),%xmm1
    movdqu 32(%rsi,%rax,8),%xmm2
    movdqu 48(%rsi,%rax,8),%xmm3
    shufps $0x88,%xmm1,%xmm0
    shufps $0x88,%xmm3,%xmm2
    pand %xmm4,%xmm0
    pand %xmm4,%xmm2
    packssdw %xmm2,%xmm0
    packuswb %xmm0,%xmm0
    movq %xmm0,(%rdi,%rax)
    addq $8,%rax
    subq $8,%rcx
    cmpq $8,%rcx
    jae 1b
2:  jrcxz 4f
    pushq %rdx
3:  movb (%rsi,%rax,8),%dl
    movb %dl,(%rdi,%rax)
    incq %rax
    decq %rcx
    jne 3b
    popq %rdx
4:  retq
