#include "defs.inc"
// Exercise the compile half of fail_both. The first four programs require
// a larger standard library. The ownership block starts at its own prefix.
.data
Lcases:
    .incbin "tests/cases/const.cases"
Lend:
    .byte 0
.const
Lprefix: .asciz "\n=== prefix: const_neg\n"
Lcase: .asciz "\n=== case: "
Lnormal: .asciz " | mode: fail_both | eval: 1 | prefix: const_neg | suffix: 0"
Lio: .asciz " | mode: fail_both | eval: 1 | flags: --io | suffix: 0"
Lprobe:
    .ascii "mut a=i64_buf(1); a[0]=20; let h=Holder{sub:Sub{x:21},arr:a};"
    .ascii "h.sub.x+h.arr[0]+len(h.arr)"
LprobeEnd:
LioProbe:
    .ascii "io_bits(2.5)==io_bits(io_parse(\"2.5\"))"
LioProbeEnd:
Lok: .asciz "x86_64 ownership: %d/%d compile rejections, 2 positive probes passed\n"
Linvalid: .asciz "Invalid ownership fixture layout, count or positive probe"
Lunexpected: .asciz "Unexpectedly compiled: %s\n"
// The prefix and any single body are disjoint slices of Lcases.
.data
Lsource:
    .space (Lend-Lcases)+(LprobeEnd-Lprobe)+4

.text
.globl _main
_main:
    pushq %rbp
    movq %rsp,%rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $64,%rsp
    leaq Lcases(%rip),%rdi
    leaq Lprefix(%rip),%rsi
    callq _strstr
    testq %rax,%rax
    jz Lbad
    leaq (Lcase-Lprefix-1)(%rax),%r14
    movq %r14,%rdi
    leaq Lcase(%rip),%rsi
    callq _strstr
    testq %rax,%rax
    jz Lbad
    leaq 1(%rax),%r12
    movq %r12,%r15
    subq %r14,%r15

    // Validate the unchanged declarations and a legal ownership transfer.
    callq LcopyPrefix
    leaq Lprobe(%rip),%rsi
    movl $(LprobeEnd-Lprobe),%ecx
    rep movsb
    leaq Lsource(%rip),%rdi
    leaq (LprobeEnd-Lprobe)(%r15),%rsi
    xorl %edx,%edx
    movq %rsp,%rcx
    callq _rush_asm_eval
    testl %eax,%eax
    jnz Lbad
    cmpq $42,RES_VAL_OFF(%rsp)
    jne Lbad
    leaq LioProbe(%rip),%rdi
    movl $(LioProbeEnd-LioProbe),%esi
    movl $2,%edx
    movq %rsp,%rcx
    callq _rush_asm_eval
    testl %eax,%eax
    jnz Lbad
    cmpq $1,RES_VAL_OFF(%rsp)
    jne Lbad
    xorl %r13d,%r13d
Lnext:
    movq %r12,%rdi
    movl $10,%esi
    callq _strchr
    testq %rax,%rax
    jz Lbad
    movb $0,(%rax)
    leaq 1(%rax),%rdi
    movq %rdi,40(%rsp)
    leaq Lcase(%rip),%rsi
    callq _strstr
    testq %rax,%rax
    jz 1f
    incq %rax
1:  movq %rax,48(%rsp)
    movq %r12,%rdi
    movl $124,%esi
    callq _strchr
    testq %rax,%rax
    jz Lbad
    cmpq %r12,%rax
    jbe Lbad
    leaq -1(%rax),%rdi
    movq %rdi,56(%rsp)
    leaq Lnormal(%rip),%rsi
    callq _strcmp
    testl %eax,%eax
    jnz 2f
    callq LcopyPrefix
    xorl %edx,%edx
    jmp 3f
2:  movq 56(%rsp),%rdi
    leaq Lio(%rip),%rsi
    callq _strcmp
    testl %eax,%eax
    jnz Lbad
    leaq Lsource(%rip),%rdi
    movl $2,%edx
3:  movq 40(%rsp),%rsi
    movq 48(%rsp),%rcx
    testq %rcx,%rcx
    jnz 4f
    leaq Lend(%rip),%rcx
4:  cmpq %rsi,%rcx
    jbe Lbad
    cmpb $10,-1(%rcx)
    jne 5f
    decq %rcx
5:  subq %rsi,%rcx
    jz Lbad
    rep movsb
    // Match build_source_buf: strip one final LF, append LF + '0' + LF.
    movb $10,(%rdi)
    movb $48,1(%rdi)
    movb $10,2(%rdi)
    leaq 3(%rdi),%rsi
    leaq Lsource(%rip),%rdi
    subq %rdi,%rsi
    callq _rush_asm_compile
    testq %rax,%rax
    jnz Laccepted
    incl %r13d
    movq 48(%rsp),%r12
    testq %r12,%r12
    jnz Lnext
    cmpl $EXPECT_REJECTIONS,%r13d
    jne Lbad
    leaq Lok(%rip),%rdi
    movl %r13d,%esi
    movl $EXPECT_REJECTIONS,%edx
    xorl %eax,%eax
    callq _printf
    xorl %eax,%eax
    jmp Ldone
Laccepted:
    movq %rax,%rdi
    callq _rush_asm_free
    leaq Lunexpected(%rip),%rdi
    movq %r12,%rsi
    xorl %eax,%eax
    callq _printf
    jmp Lfail
Lbad:
    leaq Linvalid(%rip),%rdi
    callq _puts
Lfail:
    movl $1,%eax
Ldone:
    addq $64,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    leave
    retq

LcopyPrefix:
    leaq Lsource(%rip),%rdi
    movq %r14,%rsi
    movq %r15,%rcx
    rep movsb
    retq
