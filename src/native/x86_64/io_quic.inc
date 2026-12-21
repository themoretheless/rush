// QUIC symbols are optional even when TLS is available. Resolve them
// from the same image before making any QUIC handle visible.
.zerofill __DATA,__bss,LqOnce,8,3
.zerofill __DATA,__bss,LqAvailable,4,2
.text
LqLoad:
    pushq %rbx
    leaq LtlsOnce(%rip),%rdi
    xorl %esi,%esi
    leaq LtlsLoad(%rip),%rdx
    callq _dispatch_once_f
    cmpq $0,LtlsImage(%rip)
    je 2f
    leaq LqSymbols(%rip),%rbx
1:  movq (%rbx),%rsi
    testq %rsi,%rsi
    jz 3f
    movq LtlsImage(%rip),%rdi
    callq _dlsym
    testq %rax,%rax
    jz 2f
    movq 8(%rbx),%rdi
    movq %rax,(%rdi)
    addq $16,%rbx
    jmp 1b
3:  movl $1,LqAvailable(%rip)
2:  popq %rbx
    retq

// A handle owns a reference to its parent. Closing the public ID never
// frees an active operation's SSL object, callback data or UDP driver.
// An independent lock per driver covers OpenSSL calls, never a fiber wait.
#define QU_ID 0
#define QU_SERIAL 8
#define QU_PTR 16
#define QU_PARENT 24
#define QU_DRIVER 32
#define QU_KIND 40
#define QU_FD 44
#define QU_LOCK 48
#define QU_REFS 52
#define QU_ALPN 64
#define QU_SHIFT 7
#define QU_COUNT 1024
#define QU_LISTENER 4
#define QU_CLIENT 5
#define QU_SERVER 6
#define QU_STREAM 7
#define QU_SLOT(id,ptr) movl id,%ecx ; andl $(QU_COUNT-1),%ecx ; shll $QU_SHIFT,%ecx ; leaq LqSlots(%rip),ptr ; addq %rcx,ptr
.zerofill __DATA,__bss,LqSlots,(QU_COUNT<<QU_SHIFT),6
.zerofill __DATA,__bss,LqGeneration,8,3
.zerofill __DATA,__bss,LqGuard,4,2
// rdi = claimed parent (or NULL), esi = kind. Transfer that claim
// into the new slot on success. Only LqPublish exposes the generation.
LqReserve:
    movl $QU_COUNT,%r11d
1:  movq LqGeneration(%rip),%rax
    leaq 1(%rax),%r8
    testq %r8,%r8
    jle 3f
    lock cmpxchgq %r8,LqGeneration(%rip)
    jne 1b
    QU_SLOT(%r8d,%r9)
    xorl %eax,%eax
    movq $-1,%r10
    lock cmpxchgq %r10,(%r9)
    je 2f
    decl %r11d
    jnz 1b
3:  xorl %eax,%eax
    retq
2:  movq %r9,%rax
    movq %r8,QU_SERIAL(%rax)
    movq $0,QU_PTR(%rax)
    movl %esi,QU_KIND(%rax)
    movl $1,QU_REFS(%rax)
    movl $-1,QU_FD(%rax)
    movq %rdi,QU_PARENT(%rax)
    cmpl $QU_SERVER,%esi
    jb 4f
    movq QU_DRIVER(%rdi),%r9
4:  movq %r9,QU_DRIVER(%rax)
    retq
LqPublish:
    movq QU_SERIAL(%rbx),%rax
    movq %rax,QU_ID(%rbx)
    retq

LqClaim:
    xorl %esi,%esi
    jmp LqLookup
LqClose:
    movl $1,%esi
LqLookup:
    pushq %rbx
    pushq %rdi
    pushq %rsi
    leaq LqGuard(%rip),%rdi
    callq _os_unfair_lock_lock
    movq 8(%rsp),%rax
    testq %rax,%rax
    jle 1f
    QU_SLOT(%eax,%rbx)
    cmpq %rax,QU_ID(%rbx)
    jne 1f
    cmpq $0,(%rsp)
    jne 2f
    lock incl QU_REFS(%rbx)
    jmp 3f
1:  xorl %ebx,%ebx
    jmp 3f
2:  movq $-1,QU_ID(%rbx)
3:  leaq LqGuard(%rip),%rdi
    callq _os_unfair_lock_unlock
    movq %rbx,%rax
    popq %rsi
    popq %rdi
    popq %rbx
    testq %rsi,%rsi
    jz 4f
    testq %rax,%rax
    jz Linvalid
    movq %rax,%rdi
    xorl %eax,%eax
    jmp LqDrop
4:  retq

// Drop a temporary reference or the public owner's reference. Preserve
// rax so error paths can unwind through the same code as successful I/O.
LqDrop:
    pushq %rbx
    pushq %r12
    pushq %rax
    movq %rdi,%rbx
1:  lock decl QU_REFS(%rbx)
    jnz 5f
    movq QU_PTR(%rbx),%rdi
    testq %rdi,%rdi
    jz 3f
    cmpl $QU_LISTENER,QU_KIND(%rbx)
    jae 2f
    TLS_CALL(SSL_CTX_free)
    jmp 3f
2:  callq LqLock
    movq QU_PTR(%rbx),%rdi
    TLS_CALL(SSL_free)
    callq LqUnlock
3:  movl QU_FD(%rbx),%edi
    testl %edi,%edi
    js 4f
    callq _close
4:  movq QU_PARENT(%rbx),%rax
    movq $0,QU_ID(%rbx)
    movq %rax,%rbx
    testq %rbx,%rbx
    jnz 1b
5:  popq %rax
    popq %r12
    popq %rbx
    retq

LqLock:
    movq QU_DRIVER(%rbx),%rdi
    addq $QU_LOCK,%rdi
    jmp _os_unfair_lock_lock
LqUnlock:
    movq QU_DRIVER(%rbx),%rdi
    addq $QU_LOCK,%rdi
    jmp _os_unfair_lock_unlock
LqPump:
    pushq %rbp
    callq LqLock
    movq QU_DRIVER(%rbx),%rdi
    movq QU_PTR(%rdi),%rdi
    TLS_CALL(SSL_handle_events)
    TLS_CALL(ERR_clear_error)
    popq %rbp
    retq

#include "quic_context.inc"
#include "quic_transport.inc"
#include "quic_stream.inc"
#undef QU_SLOT
