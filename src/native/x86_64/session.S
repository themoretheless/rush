#include "layout.inc"
.text
.globl _rush_asm_session_new
_rush_asm_session_new:
    pushq %rbx
    callq _rx_compile_session
    testq %rax,%rax
    jz 2f
    movq %rax,%rbx
    callq _rx_arena
    testq %rax,%rax
    jnz 3f
    movq %rbx,%rdi
    callq _rush_asm_free
    xorl %eax,%eax
    jmp 2f
3:  movq %rbx,%rsi
    leaq ARENA_SESSION(%rax),%rbx
    movq %rbx,%rdi
    movl $(RX_SESSION_SIZE/8),%ecx
    rep movsq
    movq %rax,RX_ARENA(%rbx)
    movq %rax,%rsi
    movq RX_INIT(%rbx),%rdi
    xorl %edx,%edx
    xorl %ecx,%ecx
    callq _rx_enter
    testq %rdx,%rdx
    jnz 1f
    movq %rax,RX_STATE(%rbx)
    movq RX_ARENA(%rbx),%rax
    movq (%rax),%rcx
    movq %rcx,ARENA_MARK(%rax)
    movq %rbx,%rax
    jmp 2f
1:  movq %rbx,%rdi
    callq _rush_asm_session_free
    xorl %eax,%eax
2:  popq %rbx
    retq

.globl _rush_asm_session_free
_rush_asm_session_free:
    testq %rdi,%rdi
    jz 1f
    pushq RX_ARENA(%rdi)
    callq _rush_asm_free
    popq %rdi
    movl $ARENA_SIZE,%esi
    jmp _munmap
1:  retq

.globl _rush_asm_session_run_str
_rush_asm_session_run_str:
    testq %rsi,%rsi
    jz LbadKey
    movl $TY_STR,%ecx
    jmp Lquery
.globl _rush_asm_session_run
_rush_asm_session_run:
    xorl %ecx,%ecx
Lquery:
    testq %rdi,%rdi
    jz LbadKey
    testq %rdx,%rdx
    jz LbadKey
    cmpq RX_KEY(%rdi),%rcx
    jne LbadKey
    pushq %rbx
    pushq %r12
    pushq %r13
    movq %rdx,%rbx
    movq RX_ARENA(%rdi),%r12
    // A single mutable state cannot serve two queries concurrently.
    movl $1,%eax
    xchgl %eax,ARENA_BUSY(%r12)
    testl %eax,%eax
    jnz Lbusy
    movl $0,ARENA_CANCEL(%r12)
    movq (%r12),%r13
    testl %ecx,%ecx
    jz 2f
    movq (%rsi),%rcx
    cmpq $(ARENA_OBJECT_LIMIT/8-1),%rcx
    ja LbadLength
    leaq 8(%r13,%rcx,8),%rax
    leaq ARENA_SIZE(%r12),%rdx
    cmpq %rdx,%rax
    ja LbadLength
    movq %rax,(%r12)
    movq %rcx,(%r13)
1:  testq %rcx,%rcx
    jz 3f
    decq %rcx
    movzbl 8(%rsi,%rcx),%eax
    movq %rax,8(%r13,%rcx,8)
    jmp 1b
3:  movq %r13,%rsi
2:  movq %rsi,%rcx
    movq RX_STATE(%rdi),%rdx
    movq RX_QUERY(%rdi),%rdi
    movq %r12,%rsi
    callq _rx_enter
    movq %rdx,%rcx
    testq %rcx,%rcx
    jnz 4f
    movq %rax,(%rbx)
4:  movq (%r12),%rdx
    movq %r13,(%r12)
    subq %r13,%rdx
    jz 5f
    movq %r13,%rdi
    xorl %eax,%eax
    shrq $3,%rdx
    xchgq %rcx,%rdx
    rep stosq
    movq %rdx,%rcx
5:  movl %ecx,%eax
    jmp 6f
LbadLength:
    movl $-1,%eax
6:  movl $0,ARENA_BUSY(%r12)
    popq %r13
    popq %r12
    popq %rbx
    retq
Lbusy:
    popq %r13
    popq %r12
    popq %rbx
LbadKey:
    movl $-1,%eax
    retq
