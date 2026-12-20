.section __TEXT,__cstring,cstring_literals
Lfmt:
    .asciz "%lld\n"
Lfloat:
    .asciz "%.6f"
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
    jbe Ldone
    movl $1, %eax
    jmp Ldone
Loutput:
    cmpb $0, _rush_entry_is_float(%rip)
    je Lint
    // Match the ARM64 CLI's six decimal places and trimmed zeros.
    xorpd %xmm1, %xmm1
    ucomisd %xmm1, %xmm0
    jp Lformat
    jne Lformat
    movapd %xmm1, %xmm0
Lformat:
    movq %rsp, %rdi
    movl $336, %esi
    leaq Lfloat(%rip), %rdx
    movl $1, %eax
    callq _snprintf
    cmpl $336, %eax
    jae Lerror
Ltrim:
    testl %eax, %eax
    je Lerror
    cmpb $48, -1(%rsp,%rax)
    jne Lpoint
    decl %eax
    jmp Ltrim
Lpoint:
    cmpb $46, -1(%rsp,%rax)
    jne Lwrite
    decl %eax
Lwrite:
    movb $0, (%rsp,%rax)
    movq %rsp, %rdi
    callq _puts
    jmp Lok
Lint:
    leaq Lfmt(%rip), %rdi
    movq %rax, %rsi
    xorl %eax, %eax
    callq _printf
Lok:
    xorl %eax, %eax
Ldone:
    leave
    retq
Lerror:
    movl $1, %eax
    jmp Ldone
