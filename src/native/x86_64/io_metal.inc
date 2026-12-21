// The GPU shares page-aligned subranges of the execution's arena.
// Handles belong to that execution, never to a shared global slot array.
// The tail reserved for Metal is outside the compiler's checked spans.
#include "metal_loader.inc"
#define MT_LIMIT 2048
#define MT_BINDINGS 31
#define MT_MSG_LEN 2048
#define MT_COUNT 0
#define MT_FREE 8
#define MT_MESSAGE 16
#define MT_SLOTS (MT_MESSAGE+MT_MSG_LEN)
#define MT_ID 0
#define MT_KIND 8
#define MT_OWNER 16
#define MT_OBJECT 24
#define MT_SIZE 32
#define MT_AUX 40
#define MT_MASK 48
#define MT_VIEW 56
#define MT_EXTRA 64
#define MT_PENDING MT_EXTRA
#define MT_STRIDE (MT_EXTRA+32*8)
#define MT_BYTES (MT_SLOTS+MT_LIMIT*MT_STRIDE)
#define MT_DEVICE 1
#define MT_BUFFER 2
#define MT_PIPELINE 3
#define MT_FENCE 4
#define MT_PAGE 16384
// The remaining fields in each slot are kind-specific. Device AUX is
// its queue, buffer AUX is the CPU address, pipeline AUX is the SIMD width.
// EXTRA contains 31 minimum sizes (pipeline) or validated slot pointers (fence).
.macro MT_FRAME
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    leaq -ARENA_SIZE(%r9),%r15
    movq ARENA_MARK(%r15),%r14
.endm
.macro MT_POOL
    subq $(16),%rsp
    MT_CALL(objc_autoreleasePoolPush)
    movq %rax,(%rsp)
.endm
LmtPop:
    movq %rax,8(%rsp)
    movq (%rsp),%rdi
    MT_CALL(objc_autoreleasePoolPop)
    movq 8(%rsp),%rax
    addq $16,%rsp
LmtReturn:
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    retq
LmtInvalid:
    movq $-22,%rax
    jmp LmtReturn
LmtUnavailable:
    movq $-19,%rax
    jmp LmtReturn
LmtFull:
    movq $-12,%rax
    jmp LmtPop

// ID in rax. A monotonically increasing generation rejects stale handles,
// including when an execution reuses the same arena in a batch.
LmtLookup:
    testq %r14,%r14
    jz 1f
    testq %rax,%rax
    jle 1f
    movl %eax,%r10d
    andl $(MT_LIMIT-1),%r10d
    cmpq MT_COUNT(%r14),%r10
    jae 1f
    imulq $MT_STRIDE,%r10,%r10
    leaq MT_SLOTS(%r14,%r10),%r10
    cmpq MT_ID(%r10),%rax
    jne 1f
    movq %r10,%rax
    retq
1:  xorl %eax,%eax
    retq
LmtDevice:
    callq LmtLookup
    testq %rax,%rax
    jz 1f
    cmpq $MT_DEVICE,MT_KIND(%rax)
    je 1f
    xorl %eax,%eax
1:  retq
LmtReserve:
    movq LmtGeneration(%rip),%rax
1:  leaq MT_LIMIT(%rax),%rdx
    testq %rdx,%rdx
    jle 4f
    lock cmpxchgq %rdx,LmtGeneration(%rip)
    jne 1b
    movq MT_FREE(%r14),%r8
    testq %r8,%r8
    jnz 2f
    movq MT_COUNT(%r14),%r8
    cmpq $MT_LIMIT,%r8
    jae 4f
    incq MT_COUNT(%r14)
    jmp 3f
2:  decq %r8
    imulq $MT_STRIDE,%r8,%rax
    movq MT_SLOTS+MT_OWNER(%r14,%rax),%rax
    movq %rax,MT_FREE(%r14)
3:  orq %r8,%rdx
    imulq $MT_STRIDE,%r8,%r8
    leaq MT_SLOTS(%r14,%r8),%r8
    movq %r8,%rdi
    xorl %eax,%eax
    movl $(MT_STRIDE/8),%ecx
    rep stosq
    movq %rdx,MT_ID(%r8)
    movq %r8,%rax
    retq
4:  xorl %eax,%eax
    retq

// rdi = live slot. A slot is unpublished before it is enqueued for reuse.
LmtDrop:
    pushq %rbx
    movq %rdi,%rbx
    cmpq $MT_DEVICE,MT_KIND(%rbx)
    jne 1f
    movq MT_AUX(%rbx),%rdi
    MT_CALL(objc_release)
1:  movq MT_OBJECT(%rbx),%rdi
    MT_CALL(objc_release)
    movq MT_ID(%rbx),%rax
    andl $(MT_LIMIT-1),%eax
    incq %rax
    movq $0,MT_ID(%rbx)
    movq $0,MT_KIND(%rbx)
    movq MT_FREE(%r14),%rcx
    movq %rcx,MT_OWNER(%rbx)
    movq %rax,MT_FREE(%r14)
    popq %rbx
    retq

LmtOpen:
    MT_FRAME
    leaq LmtOnce(%rip),%rdi
    xorl %esi,%esi
    leaq LmtLoad(%rip),%rdx
    callq _dispatch_once_f
    cmpq $0,LmtReady(%rip)
    je LmtUnavailable
    testq %r14,%r14
    jnz 1f
    leaq (ARENA_SIZE-MT_BYTES)(%r15),%r14
    cmpq (%r15),%r14
    jb LmtUnavailable
    movq %r14,ARENA_BOUND(%r15)
    movq %r14,ARENA_MARK(%r15)
    movq $0,MT_COUNT(%r14)
    movq $0,MT_FREE(%r14)
    movb $0,MT_MESSAGE(%r14)
1:  MT_POOL
    callq LmtReserve
    testq %rax,%rax
    jz LmtFull
    movq %rax,%rbx
    MT_CALL(MTLCreateSystemDefaultDevice)
    testq %rax,%rax
    jz 2f
    movq %rax,MT_OBJECT(%rbx)
    movq %rax,%rdi
    MT_SEND(queue)
    testq %rax,%rax
    jz 2f
    movq %rax,MT_AUX(%rbx)
    movq MT_OBJECT(%rbx),%rdi
    MT_SEND(working)
    movq %rax,MT_SIZE(%rbx)
    movq $MT_DEVICE,MT_KIND(%rbx)
    movq MT_ID(%rbx),%rax
    jmp LmtPop
2:  movq %rbx,%rdi
    callq LmtDrop
    movq $-19,%rax
    jmp LmtPop

// ID and selector. Return no native pointers, including for stale IDs.
LmtInfo:
    MT_FRAME
    movq %rdi,%rax
    callq LmtLookup
    testq %rax,%rax
    jz LmtInvalid
    movq MT_KIND(%rax),%rcx
    testq %rsi,%rsi
    jz 1f
    cmpq $1,%rsi
    je 2f
    cmpq $4,%rsi
    je 3f
    cmpq $3,%rsi
    je 4f
    cmpq $MT_DEVICE,%rcx
    jne LmtInvalid
    movq MT_OBJECT(%rax),%rdi
    cmpq $2,%rsi
    je 5f
    cmpq $5,%rsi
    jne LmtInvalid
    MT_SEND(unified)
    movzbl %al,%eax
    jmp LmtReturn
1:  movq %rcx,%rax
    jmp LmtReturn
2:  movq MT_SIZE(%rax),%rax
    jmp LmtReturn
3:  movq MT_OWNER(%rax),%rax
    jmp LmtReturn
4:  cmpq $MT_PIPELINE,%rcx
    jne LmtInvalid
    movq MT_AUX(%rax),%rax
    jmp LmtReturn
5:  MT_SEND(maximum)
    jmp LmtReturn

LmtCapture:
    testq %rdi,%rdi
    jz 2f
    pushq %rbp
    MT_SEND(description)
    movq %rax,%rdi
    MT_SEND(utf8)
    testq %rax,%rax
    jz 1f
    movq %rax,%rsi
    leaq MT_MESSAGE(%r14),%rdi
    movl $MT_MSG_LEN,%edx
    callq _strlcpy
1:  popq %rbp
2:  retq

// The caller copies string bytes after the host call. Keep the snapshot
// in caller scratch until that copy, outside the autorelease pool.
LmtName:
    MT_FRAME
    movq %rdi,%rax
    callq LmtDevice
    testq %rax,%rax
    jz LmtEmpty
    movq %rax,%rbx
    movq %rcx,%r12
    MT_POOL
    movq MT_OBJECT(%rbx),%rdi
    MT_SEND(name)
    movq %rax,%rdi
    MT_SEND(utf8)
    movb $0,(%r12)
    testq %rax,%rax
    jz 1f
    movq %rax,%rsi
    movq %r12,%rdi
    movl $1024,%edx
    callq _strlcpy
1:  movq (%rsp),%rdi
    MT_CALL(objc_autoreleasePoolPop)
    addq $16,%rsp
    movq %r12,%rdi
    jmp LmtCString
LmtError:
    MT_FRAME
    testq %r14,%r14
    jz LmtEmpty
    leaq MT_MESSAGE(%r14),%rdi
    jmp LmtCString
LmtEmpty:
    leaq LmtStrings(%rip),%rdi
LmtCString:
    movq %rdi,%rbx
    callq _strlen
    movq %rbx,%rdx
    movl $1,%ecx
    jmp LmtReturn

#include "metal_buffers.inc"
#include "metal_compile.inc"
#include "metal_commands.inc"
