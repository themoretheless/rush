// Connections and streams share registration, ownership and timeout
// handling. Only connection acceptance needs a follow-up handshake.
LqAccept:
    movl $QU_SERVER,%eax
    movq $-1,%rdx
    jmp LqChild
LqStream:
    cmpq $1,%rsi
    ja Linvalid
    movq %rsi,%rdx
    xorl %esi,%esi
    jmp 1f
LqAcceptStream:
    movq $-1,%rdx
1:  movl $QU_STREAM,%eax
LqChild:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    movl %eax,%r13d
    movq %rsi,%r14
    movq %rdx,%r15
    callq LqClaim
    testq %rax,%rax
    jz LqNotFound
    movq %rax,%r12
    movl QU_KIND(%rax),%eax
    cmpl $QU_SERVER,%r13d
    jne 1f
    cmpl $QU_LISTENER,%eax
    jne LqParentError
    jmp 2f
1:  subl $QU_CLIENT,%eax
    cmpl $1,%eax
    ja LqParentError
2:  movq %r12,%rdi
    movl %r13d,%esi
    callq LqReserve
    testq %rax,%rax
    jz LqParentFull
    movq %rax,%rbx
    movq %r14,%rax
    callq Ldeadline
    movq %rax,%r14
LqChildNext:
    callq LqPump
    movq QU_PTR(%r12),%rdi
    movl $1,%esi                    // accept without blocking
    cmpl $QU_SERVER,%r13d
    jne 1f
    TLS_CALL(SSL_accept_connection)
    jmp 2f
1:  testq %r15,%r15
    jns 3f
    TLS_CALL(SSL_accept_stream)
2:  testq %rax,%rax
    jnz 4f
    callq LqWait
    testq %rax,%rax
    jnz LqDiscard
    jmp LqChildNext
3:  movl %r15d,%esi
    TLS_CALL(SSL_new_stream)
    testq %rax,%rax
    jz 6f
4:  movq %rax,QU_PTR(%rbx)
    cmpl $QU_SERVER,%r13d
    je 5f
    callq LqUnlock
    jmp LqReady
5:  callq LqNonblock
    cmpl $1,%eax
    jne 6f
    callq LqNoDefaultStream
    cmpl $1,%eax
    jne 6f
    callq LqUnlock
    callq LqHandshake
    testq %rax,%rax
    jnz LqDiscard
    jmp LqReady
6:  callq LqUnlock
    jmp LqInvalid

// Slots in Rush buffers are widened. Stage one bounded chunk on the
// fiber stack and retry that exact chunk until SSL accepts it. A read
// may return short. A write drains the entire span under one deadline.
#define QU_BYTES 4096
#define QU_FLAGS QU_BYTES
#define QU_TOTAL (QU_FLAGS+8)
#define QU_FRAME (QU_TOTAL+8)
LqRead:
    testq %rcx,%rcx
    jz Linvalid
    movq %r8,%r9
    movq $-1,%r8
    jmp LqTransfer
LqWrite:
    cmpq $1,%r8
    ja Linvalid
LqTransfer:
    SPAN(%rsi,%rdx,%rcx,%rax,Linvalid)
    cmpq $0x7fffffff,%rcx
    ja Linvalid
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $QU_FRAME,%rsp
    movq %r8,QU_FLAGS(%rsp)
    movq %rcx,QU_TOTAL(%rsp)
    movq BUF_DATA(%rsi),%r12
    leaq (%r12,%rdx,8),%r12
    movq %rcx,%r13
    movq %r9,%r14
    callq LqClaim
    testq %rax,%rax
    jnz 1f
    addq $QU_FRAME,%rsp
    jmp LqNotFound
1:  movq %rax,%rbx
    cmpl $QU_STREAM,QU_KIND(%rbx)
    je 2f
    addq $QU_FRAME,%rsp
    jmp LqInvalid
2:
    movq %r14,%rax
    callq Ldeadline
    movq %rax,%r14
LqChunk:
    testq %r13,%r13
    jz LqConclude
    movl $QU_BYTES,%r15d
    cmpq %r13,%r15
    cmovaq %r13,%r15
    cmpq $0,QU_FLAGS(%rsp)
    jl LqTransferNext
    movq %r12,%rsi
    movq %rsp,%rdi
    movq %r15,%rcx
    callq Lnarrow
LqTransferNext:
    callq LqPump
    movq QU_PTR(%rbx),%rdi
    movq %rsp,%rsi
    movl %r15d,%edx
    cmpq $0,QU_FLAGS(%rsp)
    jl 1f
    TLS_CALL(SSL_write)
    testl %eax,%eax
    jle LqTransferError
    subq %rax,%r13
    leaq (%r12,%rax,8),%r12
    callq LqUnlock
    jmp LqChunk
1:  TLS_CALL(SSL_read)
    testl %eax,%eax
    jle LqTransferError
    movl %eax,%r15d
    callq LqUnlock
    movq %r15,%rcx
    movq %rsp,%rsi
    movq %r12,%rdi
    callq Lwiden
    movq %r15,%rax
    jmp LqTransferDone
LqTransferError:
    movl %eax,%esi
    movq QU_PTR(%rbx),%rdi
    TLS_CALL(SSL_get_error)
    cmpl $6,%eax                    // SSL_ERROR_ZERO_RETURN
    jne 1f
    cmpq $0,QU_FLAGS(%rsp)
    jge LqTransferFatal
    callq LqUnlock
    xorl %eax,%eax
    jmp LqTransferDone
1:  subl $2,%eax
    cmpl $1,%eax
    ja LqTransferFatal
    callq LqWait
    testq %rax,%rax
    jz LqTransferNext
    jmp LqTransferDone
LqTransferFatal:
    callq LqUnlock
    movq $-71,%rax
    jmp LqTransferDone
LqConclude:
    cmpq $0,QU_FLAGS(%rsp)
    je 1f
    callq LqLock
    movq QU_PTR(%rbx),%rdi
    xorl %esi,%esi
    TLS_CALL(SSL_stream_conclude)
    cmpl $1,%eax
    jne 2f
    movq QU_DRIVER(%rbx),%rdi
    movq QU_PTR(%rdi),%rdi
    TLS_CALL(SSL_handle_events)
    callq LqUnlock
1:  movq QU_TOTAL(%rsp),%rax
    jmp LqTransferDone
2:  callq LqUnlock
    movq $-5,%rax
LqTransferDone:
    addq $QU_FRAME,%rsp
    jmp LqDiscard
#undef QU_BYTES
#undef QU_FLAGS
#undef QU_TOTAL
#undef QU_FRAME
