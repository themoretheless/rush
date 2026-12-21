#include "layout.inc"
#include "machine.inc"
.text
// Only Rush-generated, already bounded code. Never read the following page.
// rdi = instruction start, rsi = bytes remaining. On success rax points to
// the descriptor, ecx is length, rdx the operand, rsi the Intel format.
.private_extern _rx_decode
_rx_decode:
    leaq Lopcodes(%rip),%rax
    movq %rdi,%r8
    movq %rsi,%r9
1:  movzwl (%rax),%r10d
    testl %r10d,%r10d
    jz 9f
    movzbl 2(%rax),%ecx
    movzbl 3(%rax),%r11d
    andl $15,%r11d
    leal (%rcx,%r11),%edx
    cmpq %r9,%rdx
    ja 2f
    movq %r8,%rdi
    leaq 4(%rax),%rsi
    repe cmpsb
    je 3f
2:  addq %r10,%rax
    jmp 1b
3:  movl %edx,%ecx
    xorl %edx,%edx
    testl %r11d,%r11d
    jz 8f
    cmpl $1,%r11d
    jne 4f
    movsbq (%rdi),%rdx
    retq
4:  cmpl $2,%r11d
    jne 6f
    movzwl (%rdi),%edx
    retq
6:  cmpl $4,%r11d
    jne 5f
    movslq (%rdi),%rdx
    cmpb $IMM32,3(%rax)
    jne 8f
    movl %edx,%edx
    retq
5:  movq (%rdi),%rdx
8:  retq
9:  xorl %eax,%eax
    retq
