.globl _rush_asm_exec_lock
_rush_asm_exec_lock:
    adrp x0, _g_exec_lock@PAGE
    add x0, x0, _g_exec_lock@PAGEOFF
    b _os_unfair_lock_lock

.globl _rush_asm_exec_unlock
_rush_asm_exec_unlock:
    adrp x0, _g_exec_lock@PAGE
    add x0, x0, _g_exec_lock@PAGEOFF
    b _os_unfair_lock_unlock

// Zero [x0, x0 + min(end, dirty) - start) in 64B + 16B steps; preserves x0.
// Clobbers x15, x16. Caller guarantees start, end, dirty are 16B-aligned.
.macro ARENA_ZERO_PREFIX start, end, dirty
    cmp \start, \dirty
    b.hs .Lazp_done_\@
    cmp \end, \dirty
    csel x15, \end, \dirty, lo
    sub x15, x15, \start
    mov x16, x0
.Lazp_loop_\@:
    cmp x15, #64
    b.lo .Lazp_tail_\@
    stp xzr, xzr, [x16]
    stp xzr, xzr, [x16, #16]
    stp xzr, xzr, [x16, #32]
    stp xzr, xzr, [x16, #48]
    add x16, x16, #64
    sub x15, x15, #64
    b .Lazp_loop_\@
.Lazp_tail_\@:
    cbz x15, .Lazp_done_\@
    stp xzr, xzr, [x16], #16
    sub x15, x15, #16
    b .Lazp_tail_\@
.Lazp_done_\@:
.endm

// void *_rush_asm_arena_alloc(size_t x0_bytes)
// Lock-free bump-pointer fast path in reusable 32 MiB primary slab, falling back
// to 32 MiB overflow slabs / large blocks freed on _rush_asm_arena_reset.
// Include the list header within the slab to stay in the same allocation class.
.globl _rush_asm_arena_alloc
_rush_asm_arena_alloc:
    movz x9, #0x4000, lsl #16   // 1 GiB sanity cap
    cmp x0, x9
    b.hi .Laa_oob
    cbnz x0, 1f
    mov x0, #16
    b 2f
1:
    add x0, x0, #15
    and x0, x0, #-16
2:
    movz x12, #0x4, lsl #16     // 256 KiB inline slab cutoff
    cmp x0, x12
    b.hi .Laa_slow
    adrp x10, _g_arena_prim_used@PAGE
    add x10, x10, _g_arena_prim_used@PAGEOFF
    ldr x11, [x10]
    mov x12, #ARENA_SLAB_BYTES
.Laa_prim_cas:
    add x13, x11, x0
    cmp x13, x12
    b.hi .Laa_slow
    mov x14, x11
    casal x14, x13, [x10]
    cmp x14, x11
    b.eq .Laa_prim_ok
    mov x11, x14
    b .Laa_prim_cas
.Laa_prim_ok:
    adrp x9, _g_arena_primary@PAGE
    add x9, x9, _g_arena_primary@PAGEOFF
    add x0, x9, x11
    adrp x14, _g_arena_prim_dirty@PAGE
    ldr x14, [x14, _g_arena_prim_dirty@PAGEOFF]
    ARENA_ZERO_PREFIX x11, x13, x14
    ret
.Laa_oob:
    mov x0, #0
    ret

.Laa_slow:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    mov x19, x0                 // aligned size

    adrp x0, _g_arena_lock@PAGE
    add x0, x0, _g_arena_lock@PAGEOFF
    bl _os_unfair_lock_lock

    movz x12, #0x4, lsl #16
    cmp x19, x12
    b.hi .Laa_large

    // Try current overflow slab
    adrp x20, _g_arena_ovf_base@PAGE
    add x20, x20, _g_arena_ovf_base@PAGEOFF
    ldr x9, [x20]
    cbz x9, .Laa_new_ovf
    adrp x21, _g_arena_ovf_used@PAGE
    add x21, x21, _g_arena_ovf_used@PAGEOFF
    ldr x10, [x21]
    adrp x22, _g_arena_ovf_cap@PAGE
    add x22, x22, _g_arena_ovf_cap@PAGEOFF
    ldr x11, [x22]
    add x12, x10, x19
    cmp x12, x11
    b.hi .Laa_new_ovf
    str x12, [x21]
    add x0, x9, x10
    ldr x14, [x20, #24]         // _g_arena_ovf_dirty
    ARENA_ZERO_PREFIX x10, x12, x14
    mov x20, x0
    b .Laa_unlock_ret

.Laa_new_ovf:
    // Flush dirty high-water mark of outgoing active overflow slab (if any).
    cbz x9, 1f
    sub x10, x9, #16
    ldr x11, [x20, #8]          // used
    ldr x12, [x10, #8]          // slab.dirty
    cmp x11, x12
    csel x12, x11, x12, hi
    str x12, [x10, #8]
1:
    // Reuse a cached 32 MiB overflow slab if available, else calloc a fresh one.
    adrp x21, _g_arena_ovf_pool@PAGE
    add x21, x21, _g_arena_ovf_pool@PAGEOFF
    ldr x0, [x21]
    cbz x0, 2f
    ldr x10, [x0]
    str x10, [x21]
    adrp x22, _g_arena_ovf_pool_n@PAGE
    add x22, x22, _g_arena_ovf_pool_n@PAGEOFF
    ldr x10, [x22]
    sub x10, x10, #1
    str x10, [x22]
    ldr x14, [x0, #8]           // cached slab.dirty
    b 3f
2:
    mov x0, #1
    mov x1, #ARENA_SLAB_BYTES
    bl _calloc
    cbz x0, .Laa_fail_unlock
    str xzr, [x0, #8]           // fresh slab.dirty = 0
    mov x14, #0
3:
    adrp x9, _g_arena_ovf_list@PAGE
    add x9, x9, _g_arena_ovf_list@PAGEOFF
    ldr x10, [x9]
    str x10, [x0]
    str x0, [x9]
    add x0, x0, #16             // usable base
    mov x11, #ARENA_SLAB_BYTES
    sub x11, x11, #16
    stp x0, x19, [x20]          // base, used
    stp x11, x14, [x20, #16]    // cap, dirty
    mov x10, #0
    ARENA_ZERO_PREFIX x10, x19, x14
    mov x20, x0
    b .Laa_unlock_ret

.Laa_large:
    mov x0, #1
    add x1, x19, #16
    bl _calloc
    cbz x0, .Laa_fail_unlock
    adrp x9, _g_arena_head@PAGE
    add x9, x9, _g_arena_head@PAGEOFF
    ldr x10, [x9]
    str x10, [x0]
    str x0, [x9]
    add x20, x0, #16
    b .Laa_unlock_ret

.Laa_fail_unlock:
    mov x20, #0
.Laa_unlock_ret:
    adrp x0, _g_arena_lock@PAGE
    add x0, x0, _g_arena_lock@PAGEOFF
    bl _os_unfair_lock_unlock
    mov x0, x20
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// void *.Ltlab_alloc(size_t x0_bytes): _rush_asm_arena_alloc for a thread of
// an execution with a task group. No atomics on the way: the chunk is this
// thread's alone, cut from the shared arena, so its bytes start at zero too.
.Ltlab_alloc:
    sub x9, x0, #1
    cmp x9, #TLAB_MAX_REQUEST
    b.hs _rush_asm_arena_alloc  // zero or large
    add x0, x0, #15
    and x0, x0, #-16
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0
    adrp x9, _g_tlab_key1@PAGE
    ldr x0, [x9, _g_tlab_key1@PAGEOFF]
    cbz x0, .Ltlab_first
    sub x0, x0, #1
    bl _pthread_getspecific
    mov x20, x0
    cbz x0, .Ltlab_first
.Ltlab_bump:
    ldp x10, x11, [x20, #TLAB_CUR]
    ldr x12, [x20, #TLAB_EPOCH]
    adrp x9, _g_arena_epoch@PAGE
    ldr x9, [x9, _g_arena_epoch@PAGEOFF]
    cmp x12, x9
    b.ne .Ltlab_stale
    add x13, x10, x19
    cmp x13, x11
    b.hi .Ltlab_refill
    str x13, [x20, #TLAB_CUR]
    mov x0, x10
.Ltlab_ret:
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
.Ltlab_stale:
    mov x10, #TLAB_FIRST_CHUNK
    stp x9, x10, [x20, #TLAB_EPOCH]
.Ltlab_refill:
    ldr x0, [x20, #TLAB_NEXT]
    lsl x9, x0, #1
    mov x10, #TLAB_LAST_CHUNK
    cmp x9, x10
    csel x9, x9, x10, ls
    str x9, [x20, #TLAB_NEXT]
    stp xzr, x0, [x20, #TLAB_CUR] // the end slot keeps the size over the call
    bl _rush_asm_arena_alloc
    ldr x10, [x20, #TLAB_END]
    cbz x0, .Ltlab_empty
    add x11, x0, x10
    add x12, x0, x19
    stp x12, x11, [x20, #TLAB_CUR]
    b .Ltlab_ret
.Ltlab_empty:
    str xzr, [x20, #TLAB_END]   // out of memory: nothing to bump
    b .Ltlab_ret
// This thread has no record yet, or the process has no key yet. Without
// either the shared arena serves the request.
.Ltlab_first:
    bl .Ltlab_thread_init
    mov x20, x0
    cbnz x0, .Ltlab_bump
    mov x0, x19
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    b _rush_asm_arena_alloc

// -> x0 = this thread's zeroed record, or 0
.Ltlab_thread_init:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    adrp x0, _g_arena_lock@PAGE
    add x0, x0, _g_arena_lock@PAGEOFF
    bl _os_unfair_lock_lock
    adrp x9, _g_tlab_key1@PAGE
    ldr x19, [x9, _g_tlab_key1@PAGEOFF]
    cbnz x19, 1f
    add x0, sp, #24             // pthread_key_t
    adrp x1, _free@GOTPAGE
    ldr x1, [x1, _free@GOTPAGEOFF] // the record goes with its thread
    bl _pthread_key_create
    cbnz w0, 1f
    ldr x19, [sp, #24]
    add x19, x19, #1
    adrp x9, _g_tlab_key1@PAGE
    add x9, x9, _g_tlab_key1@PAGEOFF
    stlr x19, [x9]
1:
    adrp x0, _g_arena_lock@PAGE
    add x0, x0, _g_arena_lock@PAGEOFF
    bl _os_unfair_lock_unlock
    mov x0, #0
    cbz x19, 3f
    mov x0, #1
    mov x1, #TLAB_SIZE
    bl _calloc
    cbz x0, 3f
    str x0, [sp, #24]
    mov x1, x0
    sub x0, x19, #1
    bl _pthread_setspecific
    mov w9, w0
    ldr x0, [sp, #24]
    cbz w9, 3f
    bl _free                    // the key did not take it
    mov x0, #0
3:
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// The key and the calling thread's record go with the image: a process has
// few keys, and a host may load the library many times.
.globl _rush_tlab_shutdown
_rush_tlab_shutdown:
    adrp x9, _g_tlab_key1@PAGE
    add x9, x9, _g_tlab_key1@PAGEOFF
    ldr x10, [x9]
    cbz x10, 9f
    str xzr, [x9]
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    sub x19, x10, #1
    mov x0, x19
    bl _pthread_getspecific
    mov x20, x0
    mov x0, x19
    bl _pthread_key_delete
    mov x0, x20
    bl _free
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
9:
    ret

// void _rush_asm_arena_reset(void)
.globl _rush_asm_arena_reset
_rush_asm_arena_reset:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]

    adrp x0, _g_arena_lock@PAGE
    add x0, x0, _g_arena_lock@PAGEOFF
    bl _os_unfair_lock_lock

    // Track high-water dirty mark; bytes below it are zeroed on next allocation.
    adrp x19, _g_arena_prim_used@PAGE
    add x19, x19, _g_arena_prim_used@PAGEOFF
    ldr x9, [x19]
    cbz x9, .Lar_free_ovf
    adrp x10, _g_arena_prim_dirty@PAGE
    add x10, x10, _g_arena_prim_dirty@PAGEOFF
    ldr x11, [x10]
    cmp x9, x11
    csel x11, x9, x11, hi
    str x11, [x10]
    str xzr, [x19]

.Lar_free_ovf:
    adrp x9, _g_arena_epoch@PAGE
    ldr x10, [x9, _g_arena_epoch@PAGEOFF]
    add x10, x10, #1            // every thread's chunk is gone
    str x10, [x9, _g_arena_epoch@PAGEOFF]
    adrp x9, _g_arena_ovf_base@PAGE
    add x9, x9, _g_arena_ovf_base@PAGEOFF
    ldr x10, [x9]
    cbz x10, 1f
    sub x11, x10, #16
    ldr x12, [x9, #8]           // active used
    ldr x13, [x11, #8]          // slab.dirty
    cmp x12, x13
    csel x13, x12, x13, hi
    str x13, [x11, #8]
1:
    stp xzr, xzr, [x9]          // base, used
    stp xzr, xzr, [x9, #16]     // cap, dirty

    // Cache up to 2 overflow slabs; free any extras.
    adrp x9, _g_arena_ovf_list@PAGE
    add x9, x9, _g_arena_ovf_list@PAGEOFF
    ldr x19, [x9]
    str xzr, [x9]
.Lar_ovf_loop:
    cbz x19, .Lar_ovf_done
    ldr x20, [x19]
    adrp x9, _g_arena_ovf_pool_n@PAGE
    add x9, x9, _g_arena_ovf_pool_n@PAGEOFF
    ldr x10, [x9]
    cmp x10, #2
    b.hs .Lar_ovf_free
    add x10, x10, #1
    str x10, [x9]
    adrp x9, _g_arena_ovf_pool@PAGE
    add x9, x9, _g_arena_ovf_pool@PAGEOFF
    ldr x11, [x9]
    str x11, [x19]
    str x19, [x9]
    mov x19, x20
    b .Lar_ovf_loop
.Lar_ovf_free:
    mov x0, x19
    bl _free
    mov x19, x20
    b .Lar_ovf_loop
.Lar_ovf_done:

    adrp x9, _g_arena_head@PAGE
    add x9, x9, _g_arena_head@PAGEOFF
    ldr x19, [x9]
    str xzr, [x9]
.Lar_loop:
    cbz x19, .Lar_done
    ldr x20, [x19]
    mov x0, x19
    bl _free
    mov x19, x20
    b .Lar_loop
.Lar_done:
    adrp x0, _g_arena_lock@PAGE
    add x0, x0, _g_arena_lock@PAGEOFF
    bl _os_unfair_lock_unlock
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Free cached overflow slabs (called from _rush_pool_shutdown and at unload).
.globl _rush_arena_ovf_shutdown
_rush_arena_ovf_shutdown:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    adrp x0, _g_arena_lock@PAGE
    add x0, x0, _g_arena_lock@PAGEOFF
    bl _os_unfair_lock_lock
    adrp x9, _g_arena_ovf_pool@PAGE
    add x9, x9, _g_arena_ovf_pool@PAGEOFF
    ldr x19, [x9]
    str xzr, [x9]
    adrp x9, _g_arena_ovf_pool_n@PAGE
    add x9, x9, _g_arena_ovf_pool_n@PAGEOFF
    str xzr, [x9]
1:
    cbz x19, 2f
    ldr x20, [x19]
    mov x0, x19
    bl _free
    mov x19, x20
    b 1b
2:
    adrp x0, _g_arena_lock@PAGE
    add x0, x0, _g_arena_lock@PAGEOFF
    bl _os_unfair_lock_unlock
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
