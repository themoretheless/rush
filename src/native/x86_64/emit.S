#include "layout.inc"
// The compiler supplies ordered fixups. Emit only fixed directives and
// numeric fields. Source bytes and addresses never become assembly syntax.
.const
Lhead: .asciz ".section __TEXT,__const\n.p2align 3\nLpool:"
Lcode: .asciz "Lpool_end:\n.quad 0\n.text\n.p2align 4\nLentry:"
Ltail: .asciz "Lend:\n.section __DATA_CONST,__const\n.p2align 3\n.globl _rush_aot_program\n_rush_aot_program:\n.quad Lentry,Lend-Lentry\n.long %u,%u\n.long %u,%u\n"
Lliteral: .asciz "leaq Lpool+%u(%%rip),%%rax\n"
Llow: .asciz "leaq Lpool(%rip),%rcx"
Lhigh: .asciz "leaq Lpool_end(%rip),%r8"
Lspawn: .asciz "leaq _rx_spawn(%rip),%rax"
Lwait: .asciz "leaq _rx_wait(%rip),%rax"
Lchannel: .asciz "leaq _rx_channel(%rip),%rax"
Ltool: .asciz "leaq _rx_call_tool(%rip),%rax"
Lparallel: .asciz "leaq _rx_parallel(%rip),%rax"
Ldiagnostic: .asciz "leaq _rx_diagnostic(%rip),%rax"
LwaitMany: .asciz "leaq _rx_wait_many(%rip),%rax"
LcancelCheck: .asciz "leaq _rx_ct_is_cancelled(%rip),%rax"
Lfma: .asciz "leaq _rx_fma(%rip),%rax"
LleaseBuffer: .asciz "leaq _rx_lease_buffer(%rip),%rax"
LbuiltinName: .asciz "movq _rx_builtin_%s(%%rip),%%rax\n"
.const
.p2align 2
Lfixed:
    .long Llow-Lfixed,Lhigh-Lfixed,Lspawn-Lfixed
    .long Lwait-Lfixed,Lchannel-Lfixed,Ltool-Lfixed,Lparallel-Lfixed,Ldiagnostic-Lfixed,LleaseBuffer-Lfixed,LwaitMany-Lfixed,Lfma-Lfixed,LcancelCheck-Lfixed
Lhex: .ascii "0123456789abcdef"

.text
// rdi=context, rsi=end, edx=result type. Return one on complete output.
.private_extern _rx_write_asm
_rx_write_asm:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    movq %rdi,%r13
    movq %rsi,%r14
    movl %edx,%r15d
    movq FIXUPS(%r13),%rbx
    leaq Lhead(%rip),%rdi
    callq _puts
    movq MAP_BASE(%r13),%rdi
    addq $HEADER_SIZE,%rdi
    movq POOL_END(%r13),%rsi
    callq Lbytes
    leaq Lcode(%rip),%rdi
    callq _puts
    movq CODE(%r13),%r12
Lnext:
    cmpl $0,FIXUP_COUNT(%r13)
    je Lfinish
    decl FIXUP_COUNT(%r13)
    movl (%rbx),%esi
    addq CODE(%r13),%rsi
    cmpq %r12,%rsi
    jb Lfail
    movq %r12,%rdi
    leaq 7(%rsi),%r12
    cmpq %r14,%r12
    ja Lfail
    callq Lbytes
    movl 4(%rbx),%esi
    addq $8,%rbx
    leaq Lliteral(%rip),%rdi
    cmpl $REF_LOW,%esi
    jb Lformat
    cmpl $REF_IO,%esi
    jae Lbuiltin
    subl $REF_LOW,%esi
    cmpl $(REF_CANCEL_CHECK-REF_LOW),%esi
    ja Lfail
    leaq Lfixed(%rip),%rdi
    movslq (%rdi,%rsi,4),%rax
    addq %rax,%rdi
    callq _puts
    jmp Lnext
Lbuiltin:
    leaq _rx_io_table(%rip),%rdi
    cmpl $REF_MATH,%esi
    jb 1f
    leaq _rx_math_table(%rip),%rdi
    subl $(REF_MATH-REF_IO),%esi
1:  subl $REF_IO,%esi
    // Names belong to the statically assembled signature directory.
    // A library update cannot redirect a call by reordering that directory.
    leaq IO_NAME(%rdi,%rsi),%rsi
    leaq LbuiltinName(%rip),%rdi
Lformat:
    xorl %eax,%eax
    callq _printf
    jmp Lnext
Lfinish:
    movq %r12,%rdi
    movq %r14,%rsi
    callq Lbytes
    leaq Ltail(%rip),%rdi
    movl %r15d,%esi
    movl FEATURES(%r13),%edx
    xorl %ecx,%ecx
    testl $RX_STATUS,%edx
    setnz %cl
    andl $(2|RX_LOCAL|RX_EXTENDED|RX_TOOLS|RX_CLI|RX_STATUS|RX_GROUP_MASK|RX_METAL),%edx
    movl _rx_workers(%rip),%r8d
    xorl %eax,%eax
    callq _printf
    movq ___stdoutp@GOTPCREL(%rip),%rbx
    movq (%rbx),%rdi
    callq _fflush
    testl %eax,%eax
    jne Lfail
    movq (%rbx),%rdi
    callq _ferror
    testl %eax,%eax
    sete %al
    movzbl %al,%eax
    jmp Ldone
Lfail:
    xorl %eax,%eax
Ldone:
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    retq

// Convert [rdi,rsi) into lines of sixteen bytes. No formatter per byte.
Lbytes:
    pushq %rbx
    pushq %r12
    pushq %r13
    subq $96,%rsp
    movq %rdi,%rbx
    movq %rsi,%r12
    leaq Lhex(%rip),%r13
    movabsq $0x783020657479622e,%rax
    movq %rax,(%rsp)
1:  cmpq %r12,%rbx
    jae 4f
    leaq 6(%rsp),%rdi
    movl $16,%ecx
2:
    movl $0x7830,%eax
    stosw
    movzbl (%rbx),%edx
    incq %rbx
    movl %edx,%eax
    shrl $4,%eax
    movb (%r13,%rax),%al
    stosb
    andl $15,%edx
    movb (%r13,%rdx),%al
    stosb
    cmpq %r12,%rbx
    je 3f
    decl %ecx
    jz 3f
    movb $44,%al
    stosb
    jmp 2b
3:  movb $0,(%rdi)
    movq %rsp,%rdi
    callq _puts
    jmp 1b
4:  addq $96,%rsp
    popq %r13
    popq %r12
    popq %rbx
    retq
