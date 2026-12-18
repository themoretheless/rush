.section __TEXT,__cstring,cstring_literals
Lfmt:
    .asciz "%lld\n"
.text
.globl _main
_main:
    pushq %rbp
    movq %rsp, %rbp
    callq _rush_entry
    leaq Lfmt(%rip), %rdi
    movq %rax, %rsi
    xorl %eax, %eax
    callq _printf
    xorl %eax, %eax
    popq %rbp
    retq
