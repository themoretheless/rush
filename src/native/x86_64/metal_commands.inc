// (pipeline, i64 bindings, grid.x, grid.y, grid.z, groupWidth).
// On Darwin x86_64 both 24-byte MTLSize arguments live on the stack.
// The compiler saved the arena end before loading groupWidth into r9.
#define MT_GRID 0
#define MT_GROUP 24
#define MT_POOL_PTR 48
#define MT_ASYNC 56
#define MT_LOCAL 64
#define MT_OBJECTS (MT_LOCAL+MT_STRIDE)
#define MT_FRAME_BYTES ((MT_OBJECTS+MT_BINDINGS*8+15)&-16)
.const
.p2align 3
LmtZeroOffsets: .space MT_BINDINGS*8
.text
LmtAsync:
    movl $1,%eax
    jmp LmtSubmit
LmtRun:
    xorl %eax,%eax
LmtSubmit:
    movq %r9,%r11
    movq 8(%rsp),%r9
    MT_FRAME
    subq $MT_FRAME_BYTES,%rsp
    movq %rax,MT_ASYNC(%rsp)
    movq %rdx,MT_GRID(%rsp)
    movq %rcx,MT_GRID+8(%rsp)
    movq %r8,MT_GRID+16(%rsp)
    movq %r11,MT_GROUP(%rsp)
    movq $1,MT_GROUP+8(%rsp)
    movq $1,MT_GROUP+16(%rsp)
    movq %rdx,%rax
    orq %rcx,%rax
    orq %r8,%rax
    shrq $31,%rax
    jnz LmtBadGrid
    imulq %rdx,%rcx
    cmpq $0x7fffffff,%rcx
    ja LmtBadGrid
    imulq %r8,%rcx
    decq %rcx
    cmpq $0x7ffffffe,%rcx
    ja LmtBadGrid
    movq %rdi,%rax
    callq LmtLookup
    testq %rax,%rax
    jz LmtBadGrid
    cmpq $MT_PIPELINE,MT_KIND(%rax)
    jne LmtBadGrid
    testq %r11,%r11
    jz LmtBadGrid
    cmpq MT_SIZE(%rax),%r11
    ja LmtBadGrid
    movq %rax,%rbx
    movq (%rsi),%rcx
    cmpq $MT_BINDINGS,%rcx
    ja LmtBadGrid
    movq MT_MASK(%rbx),%rax
    shrq %cl,%rax
    jnz LmtBadGrid
    // The caller's binding array may itself be a shared GPU view.
    // Read each handle once. Only checked private slots reach encoding.
    leaq MT_LOCAL(%rsp),%r13
    movq $0,MT_ID(%r13)
    movq %rcx,MT_SIZE(%r13)
    movq BUF_DATA(%rsi),%rsi
    movq MT_OWNER(%rbx),%rax
    callq LmtDevice
    testq %rax,%rax
    jz LmtBadGrid
    movq %rax,%r12
    xorl %ecx,%ecx
1:  cmpq MT_SIZE(%r13),%rcx
    jae 2f
    movq (%rsi,%rcx,8),%rax
    callq LmtLookup
    testq %rax,%rax
    jz LmtBadGrid
    cmpq $MT_BUFFER,MT_KIND(%rax)
    jne LmtBadGrid
    movq MT_ID(%r12),%rdx
    cmpq %rdx,MT_OWNER(%rax)
    jne LmtBadGrid
    movq MT_EXTRA(%rbx,%rcx,8),%rdx
    cmpq %rdx,MT_SIZE(%rax)
    jb LmtBadGrid
    cmpq $0,MT_PENDING(%rax)
    jne LmtBadGrid
    movq %rax,MT_EXTRA(%r13,%rcx,8)
    movq MT_OBJECT(%rax),%rdx
    movq %rdx,MT_OBJECTS(%rsp,%rcx,8)
    incq %rcx
    jmp 1b
2:  // Synchronous work cannot outlive this call. Its private frame
    // borrows the device, pipeline and buffers until completion.
    cmpq $0,MT_ASYNC(%rsp)
    je 3f
    // Async work needs a durable fence before commit, including on
    // early return and during teardown. No ID is exposed until commit.
    callq LmtReserve
    testq %rax,%rax
    jz LmtGridFull
    movq MT_ID(%r12),%rdx
    movq %rdx,MT_OWNER(%rax)
    movq MT_SIZE(%r13),%rcx
    movq %rcx,MT_SIZE(%rax)
    leaq MT_EXTRA(%r13),%rsi
    movq %rax,%r13
    leaq MT_EXTRA(%r13),%rdi
    rep movsq
3:  movb $0,MT_MESSAGE(%r14)
    MT_CALL(objc_autoreleasePoolPush)
    movq %rax,MT_POOL_PTR(%rsp)
    movq MT_AUX(%r12),%rdi
    MT_SEND(command)
    testq %rax,%rax
    jz LmtEncodeError
    cmpq $0,MT_ID(%r13)
    je 5f
    movq %rax,%rdi
    MT_CALL(objc_retain)
5:  movq %rax,MT_OBJECT(%r13)
    movq %rax,%rdi
    MT_SEND(encoder)
    testq %rax,%rax
    jz LmtEncodeError
    movq %rax,%r12
    movq %rax,%rdi
    movq MT_OBJECT(%rbx),%rdx
    MT_SEND(state)
    xorl %ebx,%ebx
    // Aliased bindings have a single CPU staging span. Pack it once,
    // then unpack it only as the last reference retires.
1:  cmpq MT_SIZE(%r13),%rbx
    jae 3f
    movq MT_EXTRA(%r13,%rbx,8),%rdi
    incq MT_PENDING(%rdi)
    cmpq $1,MT_PENDING(%rdi)
    jne 2f
    callq LmtNarrow
2:  incq %rbx
    jmp 1b
3:  testq %rbx,%rbx
    jz 5f
    movq %r12,%rdi
    cmpq $1,%rbx
    jne 4f
    movq MT_OBJECTS(%rsp),%rdx
    xorl %ecx,%ecx
    xorl %r8d,%r8d
    MT_SEND(bind)
    jmp 5f
4:  // NSRange { 0, count } occupies r8 and r9 in the Darwin ABI.
    leaq MT_OBJECTS(%rsp),%rdx
    leaq LmtZeroOffsets(%rip),%rcx
    xorl %r8d,%r8d
    movq %rbx,%r9
    MT_SEND(bindAll)
5:  movq %r12,%rdi
    MT_SEND(dispatch)
    movq %r12,%rdi
    MT_SEND(finish)
    movq $MT_FENCE,MT_KIND(%r13)
    movq MT_OBJECT(%r13),%rdi
    MT_SEND(commit)
    movq MT_ID(%r13),%rbx
    testq %rbx,%rbx
    jnz LmtGridReturn
    movq %r13,%rdi
    callq LmtComplete
    movq %rax,%rbx
    jmp LmtGridReturn
LmtEncodeError:
    cmpq $0,MT_ID(%r13)
    je 1f
    movq %r13,%rdi
    callq LmtDrop
1:  movq $-5,%rbx
LmtGridReturn:
    movq MT_POOL_PTR(%rsp),%rdi
    MT_CALL(objc_autoreleasePoolPop)
    movq %rbx,%rax
    addq $MT_FRAME_BYTES,%rsp
    jmp LmtReturn
LmtGridFull:
    addq $MT_FRAME_BYTES,%rsp
    movq $-12,%rax
    jmp LmtReturn
LmtBadGrid:
    addq $MT_FRAME_BYTES,%rsp
    jmp LmtInvalid

// rdi = live fence, private execution table still in r14. Always drain
// and release all references, including when the GPU returns an error.
LmtComplete:
    pushq %rbx
    pushq %r12
    pushq %r13
    movq %rdi,%rbx
    movq MT_OBJECT(%rbx),%rdi
    cmpq $0,MT_ID(%rbx)
    je 5f
    MT_SEND(status)
    cmpq $4,%rax
    je 6f
    movq MT_OBJECT(%rbx),%rdi
5:  MT_SEND(wait)
    movq MT_OBJECT(%rbx),%rdi
    MT_SEND(status)
6:
    xorl %r12d,%r12d
    cmpq $4,%rax
    je 1f
    movq MT_OBJECT(%rbx),%rdi
    MT_SEND(error)
    movq %rax,%rdi
    callq LmtCapture
    movq $-5,%r12
1:  xorl %r13d,%r13d
2:  cmpq MT_SIZE(%rbx),%r13
    jae 3f
    movq MT_EXTRA(%rbx,%r13,8),%rdi
    decq MT_PENDING(%rdi)
    jnz 4f
    callq LmtWiden
4:  incq %r13
    jmp 2b
3:  cmpq $0,MT_ID(%rbx)
    je 4f
    movq %rbx,%rdi
    callq LmtDrop
4:  movq %r12,%rax
    popq %r13
    popq %r12
    popq %rbx
    retq

LmtWait:
    MT_FRAME
    movq %rdi,%rax
    callq LmtLookup
    testq %rax,%rax
    jz LmtInvalid
    cmpq $MT_FENCE,MT_KIND(%rax)
    jne LmtInvalid
    movq %rax,%rbx
    MT_POOL
    movq %rbx,%rdi
    callq LmtComplete
    jmp LmtPop

// rdi is a device ID, zero means all devices. Complete the GPU work
// before releasing any children. Only shutdown releases all queues.
LmtDrain:
    pushq %rbx
    pushq %r12
    pushq %r13
    movq %rdi,%rbx
    movl $MT_FENCE,%r12d
1:  leaq MT_SLOTS(%r14),%r13
    movq MT_COUNT(%r14),%rax
    imulq $MT_STRIDE,%rax,%rax
    addq %r13,%rax
    subq $16,%rsp
    movq %rax,(%rsp)
2:  cmpq (%rsp),%r13
    jae 5f
    cmpq %r12,MT_KIND(%r13)
    jne 4f
    testq %rbx,%rbx
    jz 3f
    cmpq %rbx,MT_OWNER(%r13)
    jne 4f
3:  movq %r13,%rdi
    cmpl $MT_FENCE,%r12d
    jne 6f
    callq LmtComplete
    jmp 4f
6:  callq LmtDrop
4:  addq $MT_STRIDE,%r13
    jmp 2b
5:  addq $16,%rsp
    decl %r12d
    jnz 1b
    popq %r13
    popq %r12
    popq %rbx
    retq

LmtClose:
    MT_FRAME
    movq %rdi,%rax
    callq LmtLookup
    testq %rax,%rax
    jz LmtInvalid
    movq %rax,%rbx
    cmpq $MT_BUFFER,MT_KIND(%rbx)
    jne 1f
    cmpq $0,MT_PENDING(%rbx)
    jne LmtInvalid
1:  MT_POOL
    cmpq $MT_FENCE,MT_KIND(%rbx)
    je 3f
    cmpq $MT_DEVICE,MT_KIND(%rbx)
    jne 2f
    movq MT_ID(%rbx),%rdi
    callq LmtDrain
2:  movq %rbx,%rdi
    callq LmtDrop
    xorl %eax,%eax
    jmp LmtPop
3:  movq %rbx,%rdi
    callq LmtComplete
    jmp LmtPop

.private_extern _rx_metal_finish
_rx_metal_finish:
    cmpq $0,ARENA_MARK(%rdi)
    je 1f
    leaq ARENA_SIZE(%rdi),%r9
    MT_FRAME
    MT_POOL
    xorl %edi,%edi
    callq LmtDrain
    movq $0,ARENA_MARK(%r15)
    leaq ARENA_SIZE(%r15),%rax
    movq %rax,ARENA_BOUND(%r15)
    jmp LmtPop
1:  retq
