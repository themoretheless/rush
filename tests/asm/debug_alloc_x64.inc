#include "layout.inc"
// Use the same direct-call counters as the ordinary allocation probes.
// The fixture needs one private debugger mapping and one compiled image.
.const
LdebugCounts: .asciz "debug_heap=%llu debug_maps=%llu\n"
.text
.globl _main
_main:
    pushq %rbx
    movl $1,%ebx
    cmpl $2,%edi
    jne 1f
    movq 8(%rsi),%rbx
    movq %rbx,%rdi
    callq _strlen
    movq %rax,%rsi
    movq %rbx,%rdi
    movl $(RX_DEBUG|RX_DEBUG_JSON),%edx
    xorl %ecx,%ecx
    callq _rx_debug_run
    movl %eax,%ebx
    leaq LdebugCounts(%rip),%rdi
    movq Lheap(%rip),%rsi
    movq Lmaps(%rip),%rdx
    xorl %eax,%eax
    callq _printf
1:  movl %ebx,%eax
    popq %rbx
    retq
