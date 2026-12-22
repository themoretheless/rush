#include "layout.inc"
// Synchronous, disjoint intervals. Only par_for and par_chunks_mut need
// a shared arena. The caller keeps the capture frame alive until return.
#define START 0
#define QUOTIENT 8
#define REMAINDER 16
#define ENTRY 24
#define FRAME 32
#define KIND 40
#define SHARED 48
#define LANES 56
#define SHARDS 60
#define ROWS 64
#define SPACE (ROWS+16*RUSH_MAX_WORKERS)
.text
// rdi=start, rsi=end (exclusive), rdx=kernel, rcx=frame. The low byte
// of r8d is the result type, the rest an optional one-based frame slot.
.private_extern _rx_parallel
_rx_parallel:
    xorl %eax,%eax
    cmpq %rdi,%rsi
    jle Lempty
    pushq %rbx
    subq $SPACE,%rsp
    movq %rdi,START(%rsp)
    movq %rdx,ENTRY(%rsp)
    movq %rcx,FRAME(%rsp)
    xorl %ecx,%ecx
    testl $PAR_USE_ARENA,%r8d
    jnz 1f
    cmpl $PAR_EACH,%r8d
    jne 2f
1:  leaq -ARENA_SIZE(%r9),%rcx
    andl $~PAR_USE_ARENA,%r8d
2:  movq %rcx,SHARED(%rsp)
    movzbl %r8b,%eax
    movl %eax,KIND(%rsp)
    movq %rsi,%rax
    subq %rdi,%rax
    movl $1,%ebx
    testl $0xffffff00,%r8d
    jnz Lconfigured
    movl $4096,%ecx
    cmpl $PAR_EACH,%r8d
    jne 2f
    movl $256,%ecx
2:  cmpq %rcx,%rax
    jb 1f
    movl _rx_workers(%rip),%ebx
1:  movl %ebx,LANES(%rsp)
Ldivide:
    movl %ebx,SHARDS(%rsp)
    xorl %edx,%edx
    divq %rbx
    movq %rax,QUOTIENT(%rsp)
    movq %rdx,REMAINDER(%rsp)
    xorl %esi,%esi
    cmpq $1,%rbx
    je Lsingle
    movq SHARED(%rsp),%rcx
    testq %rcx,%rcx
    jz 1f
    lock incl ARENA_WORKERS(%rcx)
1:  movl LANES(%rsp),%edi
    movq %rsp,%rdx
    leaq Lshard(%rip),%rcx
    cmpl %edi,%ebx
    je 2f
    leaq Lbatch(%rip),%rcx
2:
    callq _dispatch_apply_f
    movq SHARED(%rsp),%rcx
    testq %rcx,%rcx
    jz Lfold
    lock decl ARENA_WORKERS(%rcx)
    jmp Lfold
Lsingle:
    movq %rsp,%rdi
    callq Lshard
Lfold:
    xorl %eax,%eax
    xorl %edx,%edx
    leaq ROWS(%rsp),%rdi
    // Fold in shard order, independent of scheduling and completion order.
1:  orq 8(%rdi),%rdx
    cmpl $TY_FLOAT,KIND(%rsp)
    je 2f
    addq (%rdi),%rax
    jmp 3f
2:  movq %rax,%xmm0
    addsd (%rdi),%xmm0
    movq %xmm0,%rax
3:  addq $16,%rdi
    decq %rbx
    jnz 1b
    addq $SPACE,%rsp
    popq %rbx
    retq
Lempty:
    xorl %edx,%edx
    retq

// A configuration occupies two adjacent words in the caller's frame.
// Bound the number of simultaneous callbacks separately from the number
// of partial results. Automatic sizing and chunk caps mirror ARM64.
Lconfigured:
    shrl $8,%r8d
    cmpl $63,%r8d
    ja LbadConfig
    negq %r8
    movq FRAME(%rsp),%rdi
    movq (%rdi,%r8,8),%r10       // requested threads
    movq -8(%rdi,%r8,8),%r11     // requested chunk
    movl $1,LANES(%rsp)
    cmpq $1,%r10
    je Ldivide
    testq %r11,%r11
    jg 1f
    cmpq $256,%rax
    jb Ldivide
1:  movl _rx_workers(%rip),%edi
    testq %r10,%r10
    jle 2f
    cmpq %r10,%rdi
    cmovaq %r10,%rdi
2:  cmpq $1,%rdi
    jbe Ldivide
    leaq (,%rdi,4),%rbx
    movl $64,%ecx
    cmpq %rcx,%rbx
    cmovaq %rcx,%rbx
    movq %rax,%rcx
    testq %r11,%r11
    jle 3f
    decq %rax
    xorl %edx,%edx
    divq %r11
    incq %rax
3:  cmpq %rax,%rbx
    cmovaq %rax,%rbx
    cmpq %rbx,%rdi
    cmovaq %rbx,%rdi
    movl %edi,LANES(%rsp)
    movq %rcx,%rax
    jmp Ldivide
LbadConfig:
    addq $SPACE,%rsp
    popq %rbx
    xorl %eax,%eax
    movq $-1,%rdx
    retq

// Each callback owns every LANES-th row. The final fold always visits
// all rows in index order and requires neither a queue nor a heap buffer.
Lbatch:
    pushq %r12
    pushq %r13
    subq $8,%rsp
    movq %rdi,%r12
    movq %rsi,%r13
1:  movq %r12,%rdi
    movq %r13,%rsi
    callq Lshard
    addl LANES(%r12),%r13d
    cmpl SHARDS(%r12),%r13d
    jb 1b
    addq $8,%rsp
    popq %r13
    popq %r12
    retq

// Callback (context,index). The first remainder shards get one extra item.
// Using quotient and remainder avoids overflowing length * index.
Lshard:
    pushq %rbx
    subq $32,%rsp
    movq %rsi,%rbx
    shlq $4,%rbx
    leaq ROWS(%rdi,%rbx),%rbx
    movq QUOTIENT(%rdi),%rax
    movq %rax,%rdx
    imulq %rsi,%rax
    addq START(%rdi),%rax
    cmpq REMAINDER(%rdi),%rsi
    cmovaq REMAINDER(%rdi),%rsi
    adcq $0,%rdx
    addq %rsi,%rax
    addq %rax,%rdx
    movq %rax,(%rsp)
    movq %rdx,8(%rsp)
    movq FRAME(%rdi),%rcx
    movq SHARED(%rdi),%rsi
    movq %rsi,16(%rsp)
    movq ENTRY(%rdi),%rdi
    movq %rsp,%rdx
    callq _rx_enter
    movq %rax,(%rbx)
    movq %rdx,8(%rbx)
    testq %rdx,%rdx
    jz 1f
    movq 16(%rsp),%rcx
    testq %rcx,%rcx
    jz 1f
    movq %rcx,%rdi
    callq _rx_cancel
1:  addq $32,%rsp
    popq %rbx
    retq

// Check the embedded six-field CancelToken and at most 31 ancestors.
// A link must address a complete aligned record within this arena. Missing
// or malformed parents and overlong chains stop consumption immediately.
.private_extern _rx_ct_is_cancelled
_rx_ct_is_cancelled:
    leaq -ARENA_SIZE(%rsi),%rdx
    testq %rdx,%rdx
    jz LctYes
    movq (%rdx),%r8
    addq $ARENA_DATA,%rdx
    subq $56,%r8
    movl $32,%ecx
    xorl %esi,%esi
LctHop:
    cmpq %rdx,%rdi
    jb LctYes
    cmpq %r8,%rdi
    ja LctYes
    testq $7,%rdi
    jnz LctYes
    cmpq $6,(%rdi)
    jne LctYes
    cmpq $0,8(%rdi)
    jne LctYes
    movq 16(%rdi),%rax
    testq %rax,%rax
    jle 1f
    cmpq %rax,24(%rdi)
    jg LctYes
1:  cmpq $0,48(%rdi)
    jle 3f
    testq %rsi,%rsi
    jnz 2f
    pushq %rdi
    pushq %rdx
    pushq %rcx
    pushq %r8
    subq $8,%rsp
    movl $6,%edi
    callq _clock_gettime_nsec_np
    movq %rax,%rsi
    addq $8,%rsp
    popq %r8
    popq %rcx
    popq %rdx
    popq %rdi
2:  cmpq 48(%rdi),%rsi
    jl 3f
    movq $1,8(%rdi)
    jmp LctYes
3:  cmpq $0,40(%rdi)
    je LctNo
    movq 32(%rdi),%rdi
    decl %ecx
    jnz LctHop
LctYes:
    movl $1,%eax
    retq
LctNo:
    xorl %eax,%eax
    retq
