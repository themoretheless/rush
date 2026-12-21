// Repeated C ABI calls share one session, one worker and one arena.
// A fault in the child must neither publish a result nor poison a later
// query. The next invocation may reuse the exact same descriptor address.
.const
Lsource:
    .ascii "fn init(){return 42} fn query(n:int,k:int)->int {"
    .ascii "let t=spawn {n/k}; return await t}"
Lend:
.text
.globl _main
_main:
    pushq %rbx
    pushq %r12
    pushq %r13
    subq $16,%rsp
    movl $1,_rx_workers(%rip)
    leaq Lsource(%rip),%rdi
    movl $(Lend-Lsource),%esi
    callq _rush_asm_session_new
    movl $1,%r13d
    testq %rax,%rax
    jz LendTest
    movq %rax,%rbx
    movl $256,%r12d
Lagain:
    movq $-1,(%rsp)
    movq %rbx,%rdi
    xorl %esi,%esi
    movq %rsp,%rdx
    callq _rush_asm_session_run
    testl %eax,%eax
    jz Lrelease
    cmpq $-1,(%rsp)
    jne Lrelease
    movq %rbx,%rdi
    movl $1,%esi
    movq %rsp,%rdx
    callq _rush_asm_session_run
    testl %eax,%eax
    jnz Lrelease
    cmpq $42,(%rsp)
    jne Lrelease
    decl %r12d
    jnz Lagain
    xorl %r13d,%r13d
Lrelease:
    movq %rbx,%rdi
    callq _rush_asm_session_free
LendTest:
    movl %r13d,%eax
    addq $16,%rsp
    popq %r13
    popq %r12
    popq %rbx
    retq
