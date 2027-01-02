// The record of a thread: its cache of chunks, its regions, its stacks. A thread gets one when it
// calls the runtime for the first time and loses it when it ends, whoever started it.
//
// The record is entered under a key of the thread library, which calls Lthread_end when the thread ends. It is read
// directly from the memory of the thread (macro THREAD in os.inc), because it is needed at every new chunk.
//
// The last part is about fork: the child has one thread, the one that called it.
#include "rt.inc"

SHARED_ZEROS _rt__key, 8, 3
SHARED_ZEROS _rt__secret, 8, 3
SHARED_ZEROS _rt__machine, MACHINE_BYTES, 3
SHARED_ZEROS _rt__threads, THREADS_BYTES, 3

#ifdef __ELF__
VARIABLES
.p2align 3
Lonce:
    .quad ONCE_NEW, 0
#else
// A zero-initialized once token keeps small executables from needing
// a file-backed writable page just for the pthread_once initializer.
ZEROS Lonce, 8, 3
#endif

TEXTS
Lno_entropy:
    .asciz "fatal: the system gives no random numbers\n"
Lno_support:
    .asciz "fatal: this version of the system is not supported\n"
Lno_thread:
    .asciz "fatal: no memory for the record of a thread\n"
Ldamaged_text:
    .asciz "fatal: the memory of a region was overwritten or used after its end\n"

// ---- the end of all things ------------------------------------------------------------------

// Something wrote where it must not: nothing in this process can be believed any more
INNER rt__damaged
    ADDRESS x0, Ldamaged_text
    b _rt__fatal

// x0 = a line: it is written and the process ends with a report for the system
INNER rt__fatal
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x0
    bl _strlen
    mov x2, x0
    mov x1, x19
    mov w0, #2
    bl _write
    bl _abort

// Runs once in a process, before the first record is made
LOCAL Lsetup
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    ADDRESS x0, _rt__secret
    mov x1, #8
    bl _getentropy
    cbnz w0, 8f
    bl _getpagesize
    cmp w0, #PAGE_BYTES
    b.hi 9f
    bl _rt__machine_facts
    bl _rt__memory_setup
    bl _rt__pool_setup
    bl _rt__signals_setup
    bl _rt__fork_setup
    add x0, sp, #32
    ADDRESS x1, Lthread_end
    bl _pthread_key_create
    cbnz w0, 9f
    ldr w9, [sp, #32]
    KEY_KEEP x9, 9f
    ADDRESS x10, _rt__key
    str x9, [x10]                       // threads that miss it wait for setup
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
8:  ADDRESS x0, Lno_entropy
    b _rt__fatal
9:  ADDRESS x0, Lno_support
    b _rt__fatal

// ---- records --------------------------------------------------------------------------------------

// -> x0 = record of this thread
INNER rt__thread
    THREAD x0, x9, 1f
    ret
1:  ENTER_6
    ADDRESS x0, Lonce
#ifdef __ELF__
    ADDRESS x1, Lsetup
    bl _pthread_once
    cbnz w0, 8f
#else
    mov x1, #0
    ADDRESS x2, Lsetup
    bl _dispatch_once_f
#endif
    mov x0, #THREAD_BYTES
    mov x1, #PAGE_BYTES
    bl _rt__map
    cbz x0, 9f
    mov x19, x0
    add x0, x19, #THREAD_GUARD_1
    bl Lguard
    add x0, x19, #THREAD_GUARD_2
    bl Lguard
    mov x9, #-1
    str x9, [x19, #THREAD_CHAIN + 8]    // every region comes before the end of the list
    add x9, x19, #THREAD_ROOT
    str x9, [x19, #THREAD_SCOPE]
    mov x10, #FOREVER
    str x10, [x9, #SCOPE_DEADLINE]
    ADDRESS x9, _rt__queues
    str x9, [x19, #THREAD_QUEUE]
    bl _rt__stack_bounds
    stp x0, x1, [x19, #THREAD_STACK_LOW]
    mov x0, x19
    bl _rt__cache_init
    mov x0, x19
    bl Lsignal_stack
    PROBE
    LOCK_THREADS
    ldr x9, [x20, #THREADS_ALL]
    str x9, [x19, #THREAD_NEXT]
    cbz x9, 2f
    str x19, [x9, #THREAD_PREV]
2:  str x19, [x20, #THREADS_ALL]
    ldr w9, [x20, #THREADS_COUNT]
    add w9, w9, #1
    str w9, [x20, #THREADS_COUNT]
    UNLOCK_THREADS
    ADDRESS x20, _rt__key
    ldr x20, [x20]
    KEY_OF x0, x20
    mov x1, x19
    bl _pthread_setspecific
    cbnz w0, 8f
    OWN_SET x19, x20, x9, x10, 8f
    mov x0, x19
    LEAVE_6
    ret
8:  ADDRESS x0, Lno_support
    b _rt__fatal
9:  ADDRESS x0, Lno_thread
    b _rt__fatal

// x0 = page nobody may touch
LOCAL Lguard
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x1, #PAGE_BYTES
    mov w2, #0
    bl _mprotect
    cbnz w0, 1f
    ldp x29, x30, [sp], #16
    ret
1:  ADDRESS x0, Lno_support
    b _rt__fatal

// x0 = record: faults are handled on a stack of their own, unless the thread has such a stack already
LOCAL Lsignal_stack
    sub sp, sp, #48
    stp x29, x30, [sp, #32]
    add x29, sp, #32
    str x19, [sp, #24]
    mov x19, x0
    mov x0, #0
    mov x1, sp
    bl _sigaltstack
    cbnz w0, 9f
    ldr w9, [sp, #ALTSTACK_FLAGS]
    tbz w9, #ALTSTACK_OFF_BIT, 1f       // there is one
    add x9, x19, #THREAD_SIGNAL_LOW
    str x9, [sp, #ALTSTACK_LOW]
    mov x9, #THREAD_SIGNAL_BYTES
    str x9, [sp, #ALTSTACK_BYTES]
    str wzr, [sp, #ALTSTACK_FLAGS]
    mov x0, sp
    mov x1, #0
    bl _sigaltstack
    cbnz w0, 9f
    mov w9, #1
    str w9, [x19, #THREAD_SIGNALS]
1:  ldr x19, [sp, #24]
    ldp x29, x30, [sp, #32]
    add sp, sp, #48
    ret
9:  ADDRESS x0, Lno_support
    b _rt__fatal

// Called by the thread library when a thread ends. x0 = its record
LOCAL Lthread_end
    ENTER_6
    mov x19, x0
    OWN_FORGET x9, x10
    bl _rt__cache_flush
    ldr w9, [x19, #THREAD_SIGNALS]
    cbz w9, 1f
    sub sp, sp, #32
    add x9, x19, #THREAD_SIGNAL_LOW     // the size has to be a valid one also to switch it off
    str x9, [sp, #ALTSTACK_LOW]
    mov x9, #THREAD_SIGNAL_BYTES
    str x9, [sp, #ALTSTACK_BYTES]
    mov w9, #ALTSTACK_OFF
    str x9, [sp, #ALTSTACK_FLAGS]
    mov x0, sp
    mov x1, #0
    bl _sigaltstack
    add sp, sp, #32
    cbnz w0, 4f
1:  LOCK_THREADS
    ldp x9, x10, [x19, #THREAD_NEXT]
    cbz x9, 2f
    str x10, [x9, #THREAD_PREV]
2:  cbz x10, 3f
    str x9, [x10, #THREAD_NEXT]
    b 5f
3:  str x9, [x20, #THREADS_ALL]
5:  ldr w9, [x20, #THREADS_COUNT]
    sub w9, w9, #1
    str w9, [x20, #THREADS_COUNT]
    UNLOCK_THREADS
    ldr w21, [x19, #THREAD_POOL]
    mov x0, x19
    mov x1, #THREAD_BYTES
    bl _munmap
    cbz w21, 4f
    bl _rt__worker_gone
4:  LEAVE_6                             // without the last steps when the system still uses the signal stack
    ret

// -> x0 = bytes of the free chunks all threads keep
INNER rt__cached
    ENTER_6
    mov x21, #0
    LOCK_THREADS
    ldr x22, [x20, #THREADS_ALL]
1:  cbz x22, 2f
    mov x0, x22
    bl _rt__cached_bytes
    add x21, x21, x0
    ldr x22, [x22, #THREAD_NEXT]
    b 1b
2:  UNLOCK_THREADS
    mov x0, x21
    LEAVE_6
    ret

// ---- fork ------------------------------------------------------------------------------------------
//
// Locks other threads hold at that moment would stay locked in the child for ever, and what they guard would be
// half changed. So fork waits until this thread has all of them. No routine takes one lock while it holds
// another, so any order will do.

ZEROS Lprocess, 4, 2

INNER rt__fork_setup
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _getpid
    ADDRESS x9, Lprocess
    str w0, [x9]
    ADDRESS x0, Lbefore
    ADDRESS x1, Lparent
    ADDRESS x2, Lchild
    bl _pthread_atfork
    cbnz w0, 1f
    ldp x29, x30, [sp], #16
    ret
1:  ADDRESS x0, Lno_support
    b _rt__fatal

LOCAL Lbefore
    ADDRESS x0, Ltake
    b Leach_lock

LOCAL Lparent
    ADDRESS x0, Lgive
    b Leach_lock

LOCAL Ltake
    b _os_unfair_lock_lock

LOCAL Lgive
    b _os_unfair_lock_unlock

LOCAL Lforget
    str wzr, [x0]                       // the owner written in a lock is a thread of the parent
    ret

// x0 = function that gets each lock in turn
LOCAL Leach_lock
    ENTER_6
    mov x19, x0
    ADDRESS x0, _rt__threads
    blr x19
    ADDRESS x0, _rt__pool
    blr x19
    ADDRESS x0, _rt__images
    blr x19
    ADDRESS x0, _rt__output
    blr x19
    ADDRESS x20, _rt__queues
    mov w21, #WORKERS_MAX
1:  mov x0, x20
    blr x19
    add x20, x20, #QUEUE_BYTES
    subs w21, w21, #1
    b.ne 1b
    LEAVE_6
    ret

// In the child, before fork returns
LOCAL Lchild
    ENTER_6
    ADDRESS x0, Lforget
    bl Leach_lock
    bl _getpid
    ADDRESS x9, Lprocess
    str w0, [x9]
    mov x19, #0
    THREAD x19, x9, 1f
1:  bl _rt__pool_forget
    bl _rt__waiters_forget
    // Records of the other threads: their free chunks can be used, their regions are lost. The records stay, because
    // the task that has called fork may belong to a scope in one of them
    ADDRESS x20, _rt__threads
    ldr x21, [x20, #THREADS_ALL]
    str x19, [x20, #THREADS_ALL]
    cmp x19, #0
    cset w9, ne
    str w9, [x20, #THREADS_COUNT]
2:  cbz x21, 4f
    mov x22, x21
    ldr x21, [x21, #THREAD_NEXT]
#ifndef __ELF__
    // Throw away the remaining map seeds of every inherited record.
    str xzr, [x22, #THREAD_SEEDS_LEFT]
    add x9, x22, #THREAD_SEEDS
    mov x10, #(THREAD_SEED_BYTES / 16)
5:  stp xzr, xzr, [x9], #16
    subs x10, x10, #1
    b.ne 5b
#endif
    cmp x22, x19
    b.eq 3f
    mov x0, x22
    bl _rt__cache_flush
    b 2b
3:  stp xzr, xzr, [x19, #THREAD_NEXT]
    ldr w9, [x19, #THREAD_SIGNALS]
    cbz w9, 2b
    mov x0, x19                         // the system does not hand the signal stack on to the child
    bl Lsignal_stack
    b 2b
4:  LEAVE_6
    ret

// rt_after_fork(): the child forgets the threads of its parent. The system does this by itself when a
// program calls fork; the routine is for children that were made in another way
FUNC rt_after_fork
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    ADDRESS x9, _rt__key
    ldr x9, [x9]
    cbz x9, 1f                          // the runtime was not used yet
    bl _getpid
    ADDRESS x9, Lprocess
    ldr w9, [x9]
    cmp w0, w9
    b.eq 1f
    bl Lchild
1:  ldp x29, x30, [sp], #16
    ret

#ifndef __ELF__
// rt_map_seed(to): a fresh 16-byte map seed. Consume the output
// of the system generator once, on this thread only. No pool
// access or allocation on behalf of threads without a record.
FUNC rt_map_seed
    THREAD x8, x9, 3f
    ldr x10, [x8, #THREAD_SEEDS_LEFT]
    cbz x10, 2f
1:  sub x10, x10, #16
    str x10, [x8, #THREAD_SEEDS_LEFT]
    add x9, x8, #THREAD_SEEDS
    add x9, x9, x10
    ldp x11, x12, [x9]
    stp xzr, xzr, [x9]
    stp x11, x12, [x0]
    ret
2:  ENTER_6
    mov x19, x0
    mov x20, x8
    add x0, x8, #THREAD_SEEDS
    mov x1, #THREAD_SEED_BYTES
    bl _arc4random_buf
    mov x0, x19
    mov x8, x20
    mov x10, #THREAD_SEED_BYTES
    LEAVE_6
    b 1b
3:  mov x1, #16
    b _arc4random_buf
#endif
