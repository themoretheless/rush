#include "layout.inc"
.const
Lheading: .asciz "=== x86_64 JIT Disassembly ===\n<main>:"
Loffset: .asciz "  0x%08x:  "
LformatText: .asciz "%s"
Lone: .asciz ".byte 0x%02x"
Lopaque: .asciz "movabs rax, <host or literal>"
.text
.private_extern _rx_disasm
_rx_disasm:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $128,%rsp
    movq CODE(%rdi),%r12
    movq SIZE(%rdi),%r13
    movl FEATURES(%rdi),%r15d
    testl $4,%r15d
    jnz 1f
    movq RX_TEXT_SIZE(%rdi),%rax
    testq %rax,%rax
    jz 1f
    cmpq %r13,%rax
    cmovbq %rax,%r13
1:
    xorl %ebx,%ebx
    leaq Lheading(%rip),%rdi
    callq _puts
Lnext:
    testl %eax,%eax
    js Lfail
    cmpq %r13,%rbx
    jae Lfinish
    leaq Loffset(%rip),%rdi
    movl %ebx,%esi
    xorl %eax,%eax
    callq _printf
    leaq (%r12,%rbx),%rdi
    movq %r13,%rsi
    subq %rbx,%rsi
    callq _rx_decode
    testq %rax,%rax
    jz Lbyte
    addq %rcx,%rbx
    movq %rsi,%rdi
    movq %rdx,%rsi
    movzbl 3(%rax),%ecx
    cmpl $8,%ecx
    jne 1f
    testl $RX_HOST_CALL,%r15d
    jz Lshow
    leaq Lopaque(%rip),%rdi
    jmp Lshow
1:  andl $0xf0,%ecx
    cmpl $0x10,%ecx
    jne Lshow
    addq %rbx,%rsi
    jmp Lshow
Lbyte:
    movq %rsp,%rdi
    leaq (%r12,%rbx),%rsi
    movq %r13,%rcx
    subq %rbx,%rcx
    callq Lformat
    testl %eax,%eax
    jz 1f
    addq %rax,%rbx
    movq %rsp,%rsi
    leaq LformatText(%rip),%rdi
    jmp Lshow
1:
    movzbl (%r12,%rbx),%esi
    incq %rbx
    leaq Lone(%rip),%rdi
Lshow:
    xorl %eax,%eax
    callq _printf
    movl $10,%edi
    callq _putchar
    jmp Lnext
Lfinish:
    movq ___stdoutp@GOTPCREL(%rip),%r14
    movq (%r14),%rdi
    callq _fflush
    testl %eax,%eax
    jne Lfail
    movq (%r14),%rdi
    callq _ferror
    testl %eax,%eax
    setne %al
    movzbl %al,%eax
    jmp Ldone
Lfail:
    movl $1,%eax
Ldone:
    addq $128,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    retq

#include "format.inc"
