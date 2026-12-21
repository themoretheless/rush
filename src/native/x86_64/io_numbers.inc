Lmulhi:
    movq %rdi,%rax
    mulq %rsi
    movq %rdx,%rax
    retq
Lumod:
    movq %rdi,%rax
    testq %rsi,%rsi
    jz 1f
    xorl %edx,%edx
    divq %rsi
    movq %rdx,%rax
1:  retq
Lbits:
    movq %rdi,%rax
    retq
Lbits32:
    movq %rdi,%xmm0
    cvtsd2ss %xmm0,%xmm0
    movd %xmm0,%eax
    retq
Lfloat32:
    movd %edi,%xmm0
    cvtss2sd %xmm0,%xmm0
    movq %xmm0,%rax
    retq
Lln:
    movq _log@GOTPCREL(%rip),%rax
    jmp LdoubleMath
Lasin:
    movq _asin@GOTPCREL(%rip),%rax
LdoubleMath:
    movq %rdi,%xmm0
    pushq %rbp
    callq *%rax
    popq %rbp
    movq %xmm0,%rax
    retq
Lln32:
    movq _logf@GOTPCREL(%rip),%rax
    jmp LsingleMath
Lln1p32:
    movq _log1pf@GOTPCREL(%rip),%rax
LsingleMath:
    movq %rdi,%xmm0
    cvtsd2ss %xmm0,%xmm0
    pushq %rbp
    callq *%rax
    popq %rbp
    cvtss2sd %xmm0,%xmm0
    movq %xmm0,%rax
    retq
.zerofill __DATA,__bss,LserialCounter,8,3
Lserial:
    movl $1,%eax
    lock xaddq %rax,LserialCounter(%rip)
    incq %rax
    jz Lserial
    retq
Lclock:
    movl $6,%edi
    jmp _clock_gettime_nsec_np
Lticks:
    movl $4,%edi
    jmp _clock_gettime_nsec_np
Lcpu:
    movl $16,%edi
    jmp _clock_gettime_nsec_np
Lnow:
    xorl %edi,%edi
    pushq %rbp
    callq _clock_gettime_nsec_np
    popq %rbp
    movl $1000000,%ecx
    xorl %edx,%edx
    divq %rcx
    retq
Lisatty:
    xorl %eax,%eax
    cmpq $0x7fffffff,%rdi
    jbe _isatty
    retq
Lparse:
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r15
    pushq %rax
    movq (%rdi),%r12
    leaq 8(%rdi),%r13
    leaq 1(%r12),%rdi
    IO_TEMP
    testq %r15,%r15
    jz 1f
    testq %r12,%r12
    jz 1f
    movq %r12,%rcx
    movq %r13,%rsi
    movq %r15,%rdi
    callq Lnarrow
    movb $0,(%r15,%r12)
    movq %r15,%rdi
    movq %rbp,%rsi
    callq _strtod
    movq %xmm0,%rax
    addq %r15,%r12
    cmpq %r12,(%rbp)
    je 2f
1:  movabsq $0x7ff8000000000000,%rax
2:  IO_TEMP_DONE
    addq $8,%rsp
    popq %r15
    popq %r13
    popq %r12
    popq %rbp
    retq

.const
Lfmt: .asciz "%.*g"
LfmtInt: .asciz "%lld"
.text
LwriteInt:
    pushq %rsi
    pushq %rdi
    subq $40,%rsp
    movq %rdx,%rcx
    movq %rsp,%rdi
    movl $32,%esi
    leaq LfmtInt(%rip),%rdx
    xorl %eax,%eax
    callq _snprintf
    movq 40(%rsp),%rdi
    movq 48(%rsp),%rsi
    SPAN(%rdi,%rsi,%rax,%rcx,1f)
    movq BUF_DATA(%rdi),%rdi
    leaq (%rdi,%rsi,8),%rdi
    movq %rsp,%rsi
    movq %rax,%rcx
    callq Lwiden
    jmp 2f
1:  movq $-1,%rax
2:  addq $56,%rsp
    retq

// Binary search precision as on ARM64. The f32 comparison widens the
// parsed value, preserving the original f64 input as the target.
Lformat:
    movl $17,%ecx
    movl $17,%r8d
    jmp Ldecimal
Lshort32:
    movl $9,%ecx
    jmp Lfirst
Lshortest:
    movl $17,%ecx
Lfirst:
    movl $1,%r8d
Ldecimal:
    movq (%rdi),%rax
    subq %rsi,%rax
    jb Linvalid
    cmpq $32,%rax
    jb Linvalid
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $48,%rsp
    movq BUF_DATA(%rdi),%rdi
    leaq (%rdi,%rsi,8),%rbx
    movq %rdx,%r12
    movl %ecx,%r13d
    movl %r8d,%r14d
    movl %ecx,32(%rsp)
1:  leal (%r13,%r14),%r15d
    shrl $1,%r15d
    movq %rsp,%rdi
    movl $32,%esi
    leaq Lfmt(%rip),%rdx
    movl %r15d,%ecx
    movq %r12,%xmm0
    movl $1,%eax
    callq _snprintf
    cmpl $32,%eax
    jae 6f
    cmpl %r14d,%r13d
    je 5f
    movq %rsp,%rdi
    xorl %esi,%esi
    cmpl $9,32(%rsp)
    jne 2f
    callq _strtof
    cvtss2sd %xmm0,%xmm0
    jmp 3f
2:  callq _strtod
3:  movq %xmm0,%rax
    cmpq %r12,%rax
    jne 4f
    movl %r15d,%r13d
    jmp 1b
4:  leal 1(%r15),%r14d
    jmp 1b
5:  movl %eax,%eax
    movq %rbx,%rdi
    movq %rsp,%rsi
    leaq 1(%rax),%rcx
    callq Lwiden
    jmp 7f
6:  movq $-22,%rax
7:  addq $48,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    retq
