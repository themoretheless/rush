// Stream a checked widened string while its arena is still alive.
// esi selects JSON escaping. Plain output preserves all bytes verbatim.
.const
Lprefix: .ascii "{\"ok\":true,\"result\":\""
LprefixEnd:
Lhex: .ascii "0123456789abcdef"
.text
// The debugger embeds a single escaped value inside its own event.
.private_extern _rx_json_quote
_rx_json_quote:
    movl $-1,%esi
.private_extern _rx_print_string
_rx_print_string:
    pushq %rbx
    pushq %r12
    pushq %r13
    subq $1040,%rsp
    movl %esi,1024(%rsp)
    movq (%rdi),%r12
    leaq 8(%rdi),%rbx
    movq %rsp,%rdi
    testl %esi,%esi
    jnz Ljson
    leaq 1024(%rsp),%r13
Lplain:
    cmpq %r13,%rdi
    jb 1f
    callq Lflush
    testl %eax,%eax
    jnz Ldone
    movq %rsp,%rdi
1:  testq %r12,%r12
    jz 2f
    movb (%rbx),%al
    addq $8,%rbx
    stosb
    decq %r12
    jmp Lplain
2:  movb $10,(%rdi)
    incq %rdi
    callq Lflush
    jmp Ldone
Ljson:
    cmpl $-1,1024(%rsp)
    jne 1f
    movb $34,(%rdi)
    incq %rdi
    jmp 2f
1:
    leaq Lprefix(%rip),%rsi
    movl $(LprefixEnd-Lprefix),%ecx
    rep movsb
2:  leaq 1016(%rsp),%r13
Lnext:
    cmpq %r13,%rdi
    jb 1f
    callq Lflush
    testl %eax,%eax
    jnz Ldone
    movq %rsp,%rdi
1:  testq %r12,%r12
    jz Lclose
    movzbl (%rbx),%eax
    addq $8,%rbx
    decq %r12
    cmpb $32,%al
    jb Lcontrol
    cmpb $34,%al
    je Lescape
    cmpb $92,%al
    je Lescape
    testb %al,%al
    js Lutf8
Lone:
    stosb
    jmp Lnext
Lescape:
    movb $92,(%rdi)
    incq %rdi
    jmp Lone
Lcontrol:
    movl $0x3030755c,(%rdi)
    addq $4,%rdi
    movl %eax,%ecx
    leaq Lhex(%rip),%rsi
    shrl $4,%eax
    movb (%rsi,%rax),%al
    stosb
    andl $15,%ecx
    movb (%rsi,%rcx),%al
    jmp Lone
Lutf8:
    // Check all continuation bytes before emitting any part of the scalar.
    cmpb $194,%al
    jb Lreplace
    cmpb $244,%al
    ja Lreplace
    movl $1,%ecx
    cmpb $224,%al
    jb 1f
    incl %ecx
    cmpb $240,%al
    jb 1f
    incl %ecx
1:  cmpq %rcx,%r12
    jb Lreplace
    movb (%rbx),%dl
    cmpb $224,%al
    jne 2f
    cmpb $160,%dl
    jb Lreplace
2:  cmpb $237,%al
    jne 3f
    cmpb $160,%dl
    jae Lreplace
3:  cmpb $240,%al
    jne 4f
    cmpb $144,%dl
    jb Lreplace
4:  cmpb $244,%al
    jne 5f
    cmpb $144,%dl
    jae Lreplace
5:  xorl %esi,%esi
6:  movb (%rbx,%rsi,8),%dl
    andb $192,%dl
    cmpb $128,%dl
    jne Lreplace
    incl %esi
    cmpl %ecx,%esi
    jb 6b
    stosb
    subq %rcx,%r12
7:  movb (%rbx),%al
    addq $8,%rbx
    stosb
    decl %ecx
    jnz 7b
    jmp Lnext
Lreplace:
    movl $0x00bdbfef,(%rdi)
    addq $3,%rdi
    jmp Lnext
Lclose:
    movl $0x000a7d22,(%rdi)
    incq %rdi
    cmpl $-1,1024(%rsp)
    je 1f
    addq $2,%rdi
1:  callq Lflush
Ldone:
    addq $1040,%rsp
    popq %r13
    popq %r12
    popq %rbx
    retq
Lflush:
    leaq 8(%rsp),%rsi
    movq %rdi,%rdx
    subq %rsi,%rdx
    movq ___stdoutp@GOTPCREL(%rip),%rcx
    movq (%rcx),%rcx
    movq %rsi,%rdi
    movl $1,%esi
    pushq %rdx
    callq _fwrite
    popq %rcx
    cmpq %rax,%rcx
    setne %al
    movzbl %al,%eax
    retq
