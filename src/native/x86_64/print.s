.section __TEXT,__cstring,cstring_literals
Lfmt:
    .asciz "%lld\n"
LjsonInt: .asciz "{\"ok\":true,\"result\":%lld}\n"
LjsonFloat: .asciz "{\"ok\":true,\"result\":%s}\n"
Lnull: .asciz "null"
Lfloat:
    .asciz "%.6f"
.text
.private_extern _rush_print_scalar
_rush_print_scalar:
    xorl %ecx,%ecx
    jmp Lscalar
.private_extern _rush_print_json_scalar
_rush_print_json_scalar:
    movl $1,%ecx
Lscalar:
    pushq %rbp
    movq %rsp, %rbp
    subq $352, %rsp
    movl %ecx, 336(%rsp)
    testl %edx, %edx
    je Lint
    testl %ecx, %ecx
    jz 1f
    movq %rax, %rdi
    shrq $52, %rdi
    andl $2047, %edi
    cmpl $2047, %edi
    jne 1f
    leaq Lnull(%rip), %rsi
    jmp Ljson
1:  movq %rax, %xmm0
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
    cmpl $0, 336(%rsp)
    je 1f
    movq %rsp, %rsi
Ljson:
    leaq LjsonFloat(%rip), %rdi
    jmp Lprintf
1:  movq %rsp, %rdi
    callq _puts
    jmp Lok
Lint:
    leaq Lfmt(%rip), %rdi
    leaq LjsonInt(%rip), %rcx
    cmpl $0, 336(%rsp)
    cmovneq %rcx, %rdi
    movq %rax, %rsi
Lprintf:
    xorl %eax, %eax
    callq _printf
Lok:
    testl %eax, %eax
    js Lerror
    xorl %eax, %eax
Ldone:
    leave
    retq
Lerror:
    movl $1, %eax
    jmp Ldone
