.section __TEXT,__cstring,cstring_literals
Lstatus:
    .asciz "--status"
.text
.globl _main
_main:
    pushq %rbp
    movq %rsp, %rbp
    subq $352, %rsp
    movl $0, -4(%rbp)
    cmpl $2, %edi
    jne Lrun
    movq 8(%rsi), %rdi
    leaq Lstatus(%rip), %rsi
    callq _strcmp
    sete -4(%rbp)
Lrun:
    callq _rush_entry
    cmpb $0, -4(%rbp)
    je Loutput
    cmpq $255, %rax
    jbe Ldriver_done
    movl $1, %eax
    jmp Ldriver_done
Loutput:
    movzbl _rush_entry_is_float(%rip), %edx
    callq _rush_print_scalar
Ldriver_done:
    leave
    retq
