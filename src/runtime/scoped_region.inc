// Safe per-thread scoped regions for `region { ... }`.
// Works in single-threaded scripts, `spawn` fibers, and `par_for` workers.
// Uses a per-thread stack of up to 16 nested region frames plus 1 recycled slab.
#define SCOPED_MAX_DEPTH     16
#define THREAD_REGION_DEPTH  0
#define THREAD_REGION_CACHED 8
#define THREAD_REGION_FRAMES 16
#define THREAD_REGION_BYTES  (16 + SCOPED_MAX_DEPTH * REGION_SIZE)

.section __DATA,__bss
.p2align 3
_g_scoped_region_active: .space 8
_g_region_tls_key:       .space 8
_g_region_tls_lock:      .space 4
_g_region_tls_init:      .space 4

.text
.p2align 2
.globl _rush_scoped_region_free_state
_rush_scoped_region_free_state:
.Lscoped_region_tls_dtor:
    cbz x0, 9f
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    mov x19, x0
    ldr x9, [x19, #THREAD_REGION_DEPTH]
    cbz x9, 0f
    neg x9, x9
    adrp x8, _g_scoped_region_active@PAGE
    add x8, x8, _g_scoped_region_active@PAGEOFF
    ldaddal x9, xzr, [x8]
0:
    ldr x0, [x19, #THREAD_REGION_CACHED]
    cbz x0, 1f
    bl _free
    str xzr, [x19, #THREAD_REGION_CACHED]
1:
    add x20, x19, #THREAD_REGION_FRAMES
    mov x21, #SCOPED_MAX_DEPTH
2:
    cbz x21, 5f
    ldr x0, [x20, #REGION_PRIMARY]
    cbz x0, 3f
    bl _free
3:
    ldr x22, [x20, #REGION_EXTRA]
4:
    cbz x22, 6f
    mov x0, x22
    ldr x22, [x22]
    bl _free
    b 4b
6:
    add x20, x20, #REGION_SIZE
    sub x21, x21, #1
    b 2b
5:
    mov x0, x19
    bl _free
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
9:
    ret

.Lscoped_region_ensure_key:
    adrp x8, _g_region_tls_init@PAGE
    add x8, x8, _g_region_tls_init@PAGEOFF
    ldar w9, [x8]
    cbnz w9, 9f
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    adrp x0, _g_region_tls_lock@PAGE
    add x0, x0, _g_region_tls_lock@PAGEOFF
    bl _os_unfair_lock_lock
    adrp x8, _g_region_tls_init@PAGE
    add x8, x8, _g_region_tls_init@PAGEOFF
    ldr w9, [x8]
    cbnz w9, 1f
    adrp x0, _g_region_tls_key@PAGE
    add x0, x0, _g_region_tls_key@PAGEOFF
    adrp x1, .Lscoped_region_tls_dtor@PAGE
    add x1, x1, .Lscoped_region_tls_dtor@PAGEOFF
    bl _pthread_key_create
    adrp x8, _g_region_tls_init@PAGE
    add x8, x8, _g_region_tls_init@PAGEOFF
    mov w9, #1
    stlr w9, [x8]
1:
    adrp x0, _g_region_tls_lock@PAGE
    add x0, x0, _g_region_tls_lock@PAGEOFF
    bl _os_unfair_lock_unlock
    ldp x29, x30, [sp], #16
9:
    ret

// Runs before the image goes away. The key has to go with it: its destructor
// is code of this image, and a thread that ends later would jump there. The
// record of the calling thread goes too, unless exit came from inside a
// region: then other tasks may still read its buffers.
.globl _rush_region_tls_shutdown
_rush_region_tls_shutdown:
    adrp x8, _g_region_tls_init@PAGE
    add x8, x8, _g_region_tls_init@PAGEOFF
    ldar w9, [x8]
    cbz w9, 9f
    stlr wzr, [x8]
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    adrp x8, _g_region_tls_key@PAGE
    ldr x19, [x8, _g_region_tls_key@PAGEOFF]
    mov x0, x19
    bl _pthread_getspecific
    mov x20, x0
    mov x0, x19
    bl _pthread_key_delete
    cbz x20, 1f
    ldr x9, [x20, #THREAD_REGION_DEPTH]
    cbnz x9, 1f
    mov x0, x20
    bl _rush_scoped_region_free_state
1:
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
9:
    ret

// Returns x0 = active ThreadRegion* for current fiber (if on a fiber) or OS thread, or 0.
.Lscoped_region_get_state:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _rush_fiber_current
    cbz x0, 1f
    ldr x0, [x0, #FIBER_REGION_OFF]
    ldp x29, x30, [sp], #16
    ret
1:
    adrp x8, _g_region_tls_init@PAGE
    add x8, x8, _g_region_tls_init@PAGEOFF
    ldar w9, [x8]
    cbz w9, 2f
    adrp x8, _g_region_tls_key@PAGE
    ldr x0, [x8, _g_region_tls_key@PAGEOFF]
    ldp x29, x30, [sp], #16
    b _pthread_getspecific
2:
    mov x0, #0
    ldp x29, x30, [sp], #16
    ret

// Returns x0 = ThreadRegion* for current fiber or OS thread, allocating on first use.
.Lscoped_region_get_or_create_state:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    bl _rush_fiber_current
    cbz x0, .Lrgoc_tls
    mov x20, x0
    ldr x0, [x20, #FIBER_REGION_OFF]
    cbnz x0, .Lrgoc_ret
    mov x0, #1
    mov x1, #THREAD_REGION_BYTES
    bl _calloc
    cbz x0, .Lrgoc_ret
    str x0, [x20, #FIBER_REGION_OFF]
    b .Lrgoc_ret
.Lrgoc_tls:
    bl .Lscoped_region_ensure_key
    adrp x8, _g_region_tls_key@PAGE
    ldr x0, [x8, _g_region_tls_key@PAGEOFF]
    bl _pthread_getspecific
    cbnz x0, .Lrgoc_ret
    mov x0, #1
    mov x1, #THREAD_REGION_BYTES
    bl _calloc
    cbz x0, .Lrgoc_ret
    mov x20, x0
    adrp x8, _g_region_tls_key@PAGE
    ldr x0, [x8, _g_region_tls_key@PAGEOFF]
    mov x1, x20
    bl _pthread_setspecific
    mov x0, x20
.Lrgoc_ret:
    ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Returns x0 = active Region* on current fiber/thread, or 0 if not in a scoped region.
.Lscoped_region_current:
    adrp x8, _g_scoped_region_active@PAGE
    add x8, x8, _g_scoped_region_active@PAGEOFF
    ldar x9, [x8]
    cbz x9, 8f
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl .Lscoped_region_get_state
    cbz x0, 7f
    ldr x9, [x0, #THREAD_REGION_DEPTH]
    cbz x9, 7f
    sub x9, x9, #1
    cmp x9, #SCOPED_MAX_DEPTH
    b.hs 7f
    add x10, x0, #THREAD_REGION_FRAMES
    mov x11, #REGION_SIZE
    madd x0, x9, x11, x10
    ldp x29, x30, [sp], #16
    ret
7:
    mov x0, #0
    ldp x29, x30, [sp], #16
    ret
8:
    mov x0, #0
    ret

.globl _rush_scoped_region_enter
_rush_scoped_region_enter:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    bl .Lscoped_region_get_or_create_state
    cbz x0, 9f
    mov x20, x0
    ldr x9, [x20, #THREAD_REGION_DEPTH]
    cmp x9, #SCOPED_MAX_DEPTH
    b.hs 9f
    add x10, x9, #1
    str x10, [x20, #THREAD_REGION_DEPTH]
    add x11, x20, #THREAD_REGION_FRAMES
    mov x12, #REGION_SIZE
    madd x21, x9, x12, x11
    ldr x13, [x20, #THREAD_REGION_CACHED]
    str xzr, [x20, #THREAD_REGION_CACHED]
    str x13, [x21, #REGION_PRIMARY]
    str xzr, [x21, #REGION_USED]
    str xzr, [x21, #REGION_EXTRA]
    mov x9, #1
    adrp x8, _g_scoped_region_active@PAGE
    add x8, x8, _g_scoped_region_active@PAGEOFF
    ldaddal x9, xzr, [x8]
    mov x0, x21
9:
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.globl _rush_scoped_region_leave
_rush_scoped_region_leave:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    str x22, [sp, #32]
    bl .Lscoped_region_get_state
    cbz x0, 9f
    mov x20, x0
    ldr x9, [x20, #THREAD_REGION_DEPTH]
    cbz x9, 9f
    sub x9, x9, #1
    str x9, [x20, #THREAD_REGION_DEPTH]
    add x11, x20, #THREAD_REGION_FRAMES
    mov x12, #REGION_SIZE
    madd x21, x9, x12, x11
    ldr x22, [x21, #REGION_EXTRA]
    str xzr, [x21, #REGION_EXTRA]
1:
    cbz x22, 2f
    mov x0, x22
    ldr x22, [x22]
    bl _free
    b 1b
2:
    ldp x0, x1, [x21, #REGION_PRIMARY]
    str xzr, [x21, #REGION_PRIMARY]
    str xzr, [x21, #REGION_USED]
    cbz x0, 5f
    ldr x9, [x20, #THREAD_REGION_CACHED]
    cbnz x9, 3f
    mov x22, x0
    cbz x1, 4f
    bl _bzero
4:
    str x22, [x20, #THREAD_REGION_CACHED]
    b 5f
3:
    bl _free
5:
    mov x9, #-1
    adrp x8, _g_scoped_region_active@PAGE
    add x8, x8, _g_scoped_region_active@PAGEOFF
    ldaddal x9, xzr, [x8]
9:
    ldr x22, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #48
    ret
