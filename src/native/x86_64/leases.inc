// Serial I/O regions live inside one execution's mapping. Region zero
// holds the active id and the free list of reusable scalar storage.
// Each other row is a claim, a logical byte count and a list of buffers.
#define LEASE_ACTIVE 0
#define LEASE_FREE 8
#define LEASE_BYTES (2048*32)
#define LEASE_CLAIM 0
#define LEASE_USED 8
#define LEASE_HEAD 16
#define BLOCK_NEXT 0
#define BLOCK_CAP 8
#define BLOCK_OWNER 16
#define BLOCK_DATA 24
#define BLOCK_SPARE 32
#define BLOCK_LEN 40
#define BLOCK_SIZE 48
.text

// Return the table in r8. The first request reserves it once from the
// already mapped arena. Never share state between embedding clients.
LleaseTable:
    subq $ARENA_SIZE,%r9
    movl ARENA_IO(%r9),%r8d
    testl %r8d,%r8d
    jnz 1f
    movq (%r9),%r8
    leaq LEASE_BYTES(%r8),%rax
    cmpq ARENA_BOUND(%r9),%rax
    ja 2f
    movq %rax,(%r9)
    subq %r9,%r8
    movl %r8d,ARENA_IO(%r9)
1:  addq %r9,%r8
    retq
2:  addq $8,%rsp
LleaseFull:
    movq $-28,%rax
    retq

LselectRegion:
    cmpq $2047,%rdi
    ja Linvalid
    callq LleaseTable
    movq LEASE_ACTIVE(%r8),%rax
    movq %rdi,LEASE_ACTIVE(%r8)
    testq %rdi,%rdi
    jz 1f
    shlq $5,%rdi
    cmpq $0,LEASE_CLAIM(%r8,%rdi)
    jne 1f
    movq $-1,LEASE_CLAIM(%r8,%rdi)
1:  retq
LusedRegion:
    leaq -1(%rdi),%rax
    cmpq $2047,%rax
    jae Linvalid
    callq LleaseTable
    shlq $5,%rdi
    movq LEASE_USED(%r8,%rdi),%rax
    retq

// Reserve the highest free, aligned block of a power-of-two width.
Llease:
    leaq -1(%rdi),%rax
    cmpq $2047,%rax
    jae Linvalid
    leaq -1(%rsi),%rax
    cmpq $1024,%rax
    jae Linvalid
    testq %rsi,%rax
    jne Linvalid
    callq LleaseTable
    movl $2048,%eax
1:  subq %rsi,%rax
    cmpq %rdi,%rax
    jb LleaseFull
    movq %rax,%rdx
    shlq $5,%rdx
    addq %r8,%rdx
    movq %rsi,%rcx
2:  cmpq $0,LEASE_CLAIM(%rdx)
    jne 1b
    addq $32,%rdx
    decq %rcx
    jnz 2b
    movq %rsi,%rcx
3:  subq $32,%rdx
    movq $-2,LEASE_CLAIM(%rdx)
    decq %rcx
    jnz 3b
    movq %rsi,LEASE_CLAIM(%rdx)
    retq

LreleaseLease:
    leaq -1(%rdi),%rax
    cmpq $2047,%rax
    jae Linvalid
    callq LleaseTable
    movq %rdi,%rdx
    shlq $5,%rdx
    addq %r8,%rdx
    movq LEASE_CLAIM(%rdx),%r10
    testq %r10,%r10
    jle Linvalid
    movq LEASE_ACTIVE(%r8),%rax
    subq %rdi,%rax
    cmpq %r10,%rax
    jb Linvalid
1:  movq $0,LEASE_CLAIM(%rdx)
    callq LclearRegion
    addq $32,%rdx
    decq %r10
    jnz 1b
    retq
LrewindRegion:
    movl $1,%edx
    jmp LresetCommon
LresetRegion:
    xorl %edx,%edx
LresetCommon:
    leaq -1(%rdi),%rax
    cmpq $2047,%rax
    jae Linvalid
    callq LleaseTable
    cmpq LEASE_ACTIVE(%r8),%rdi
    sete %al
    cmpb %al,%dl
    jne Linvalid
    shlq $5,%rdi
    addq %r8,%rdi
    testl %edx,%edx
    jnz 1f
    cmpq $-1,LEASE_CLAIM(%rdi)
    jne 1f
    movq $0,LEASE_CLAIM(%rdi)
1:  movq %rdi,%rdx

// Invalidate descriptors permanently. Recycle only cleared scalar storage,
// never object headers, slices or references. Views follow their owner.
LclearRegion:
    movq LEASE_HEAD(%rdx),%rsi
    movq $0,LEASE_HEAD(%rdx)
    movq $0,LEASE_USED(%rdx)
    xorl %eax,%eax
1:  testq %rsi,%rsi
    jz 3f
    movq BLOCK_NEXT(%rsi),%r11
    movq BLOCK_DATA(%rsi),%rdi
    movq $0,BLOCK_DATA(%rsi)
    cmpq $0,BLOCK_CAP(%rsi)
    je 2f
    movq %rdi,BLOCK_SPARE(%rsi)
    movq BLOCK_LEN(%rsi),%rcx
    rep stosq
    movq LEASE_FREE(%r8),%rcx
    movq %rcx,BLOCK_NEXT(%rsi)
    movq %rsi,LEASE_FREE(%r8)
2:  movq %r11,%rsi
    jmp 1b
3:  retq

// rdi = physical slot count, rsi = element size or descriptor kind.
// rdx = source descriptor for a slice or view. Always publish a fresh
// header. Both direct and transitive aliases join the owner's list.
.private_extern _rx_lease_buffer
_rx_lease_buffer:
    subq $ARENA_SIZE,%r9
    movl ARENA_IO(%r9),%r8d
    cmpq $(ARENA_OBJECT_LIMIT/8-3),%rdi
    jbe 1f
    testq %rdi,%rdi
    js 2f
    movq %rdi,%rax
    shrq $61,%rax
    jnz LleaseFault
2:  xorl %edi,%edi
1:  movq (%r9),%rax
    testq %r8,%r8
    jz LordinaryBuffer
    addq %r9,%r8
    testq %rsi,%rsi
    jg 2f
    cmpq $0,BUF_DATA(%rdx)
    je LleaseFault
    movq BUF_OWNER(%rdx),%r10
    testq %r10,%r10
    jnz 3f
2:  movq LEASE_ACTIVE(%r8),%r10
    testq %r10,%r10
    jz LordinaryBuffer
    shlq $5,%r10
    addq %r8,%r10
3:  leaq BLOCK_SIZE(%rax),%rdx
    cmpq ARENA_BOUND(%r9),%rdx
    ja LleaseFault
    leaq LEASE_FREE(%r8),%r11
    testq %rdi,%rdi
    je 5f
    cmpq $LEASE_ARRAY,%rsi
    je 5f
4:  movq (%r11),%rcx
    testq %rcx,%rcx
    jz 5f
    cmpq %rdi,BLOCK_CAP(%rcx)
    jae 6f
    leaq BLOCK_NEXT(%rcx),%r11
    jmp 4b
5:  movq %rdx,BLOCK_DATA(%rax)
    movq %rdi,BLOCK_CAP(%rax)
    leaq (%rdx,%rdi,8),%rdx
    cmpq ARENA_BOUND(%r9),%rdx
    ja LleaseFault
    jmp 7f
6:  movq BLOCK_NEXT(%rcx),%r8
    movq %r8,(%r11)
    movq BLOCK_SPARE(%rcx),%r8
    movq %r8,BLOCK_DATA(%rax)
    movq BLOCK_CAP(%rcx),%r8
    movq %r8,BLOCK_CAP(%rax)
7:  movq %rdx,(%r9)
    movq LEASE_HEAD(%r10),%rcx
    movq %rcx,BLOCK_NEXT(%rax)
    movq %rax,LEASE_HEAD(%r10)
    movq %r10,BLOCK_OWNER(%rax)
    // Report Rush logical bytes including the header and 16-byte padding.
    movl $32,%ecx
    cmpq $LEASE_VIEW,%rsi
    je 9f
    movl $64,%ecx
    cmpq $LEASE_SLICE,%rsi
    je 9f
    cmpq $LEASE_ARRAY,%rsi
    jne 8f
    movq $0,BLOCK_CAP(%rax)
    movl $8,%esi
8:  imulq %rdi,%rsi
    leaq 47(%rsi),%rcx
    andq $-16,%rcx
    movl $48,%esi
    cmpq %rsi,%rcx
    cmovbq %rsi,%rcx
9:  addq %rcx,LEASE_USED(%r10)
    addq $BLOCK_LEN,%rax
    jmp LbufferReady
LordinaryBuffer:
    leaq 32(%rax),%rcx
    leaq (%rcx,%rdi,8),%rdx
    cmpq ARENA_BOUND(%r9),%rdx
    ja LleaseFault
    movq %rdx,(%r9)
    movq $0,(%rax)
    movq %rcx,8(%rax)
    addq $24,%rax
LbufferReady:
    movq $0,BUF_INIT(%rax)
    movq %rdi,(%rax)
    xorl %edx,%edx
    retq
LleaseFault:
    movq $-1,%rdx
    retq
