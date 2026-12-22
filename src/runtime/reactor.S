// M:N Stackful Fiber Scheduler & Darwin ARM64 kqueue Reactor
// Keep x18 untouched (Darwin platform register) and sp 16-byte aligned.
#include "defs.inc"
#include "lazy_imports.inc"

#define TICKET_SIZE             64
#define TCK_SLAB_BYTES          4096
#define TCK_SLAB_SLOTS          63
#define FIBER_WCACHE_MAX        4
#define TCK_CLAIMED_OFF         0
#define TCK_REFS_OFF            4
#define TCK_FIBER_OFF           8
#define TCK_FD_OFF              16
#define TCK_TIMEOUT_OFF         24
#define TCK_FILTER_OFF          32
#define TCK_HAS_TIMER_OFF       34

// Per-worker fiber stack cache (64B stride to avoid false sharing): [0]=head, [8]=count
.zerofill __DATA,__bss,_g_fiber_wcache,(RUSH_MAX_WORKERS * 64),6

.section __DATA,__data
.p2align 3
_g_fiber_key:       .quad 0
_g_reactor_thread:  .quad 0
_g_stack_pool_head: .quad 0
_g_tck_free_head:   .quad 0
_g_tck_slab_head:   .quad 0
_g_fiber_key_ready: .long 0
_g_stack_pool_mu:   .long 0
_g_tck_pool_mu:     .long 0
_g_stack_pool_count:.long 0
_g_reactor_state:   .long 0     // 0=uninit, 1=initing, 2=ready
_g_reactor_stop:    .long 0
_g_kq_fd:           .long -1

.section __TEXT,__text,regular,pure_instructions
.p2align 2

// void _rush_fiber_switch(FiberCtx *x0_from, FiberCtx *x1_to)
.globl _rush_fiber_switch
_rush_fiber_switch:
    stp x19, x20, [x0, #0]
    stp x21, x22, [x0, #16]
    stp x23, x24, [x0, #32]
    stp x25, x26, [x0, #48]
    stp x27, x28, [x0, #64]
    stp x29, x30, [x0, #80]
    mov x9, sp
    str x9, [x0, #96]
    stp d8, d9, [x0, #112]
    stp d10, d11, [x0, #128]
    stp d12, d13, [x0, #144]
    stp d14, d15, [x0, #160]

    ldp x19, x20, [x1, #0]
    ldp x21, x22, [x1, #16]
    ldp x23, x24, [x1, #32]
    ldp x25, x26, [x1, #48]
    ldp x27, x28, [x1, #64]
    ldp x29, x30, [x1, #80]
    ldr x9, [x1, #96]
    mov sp, x9
    ldp d8, d9, [x1, #112]
    ldp d10, d11, [x1, #128]
    ldp d12, d13, [x1, #144]
    ldp d14, d15, [x1, #160]
    ret

.globl _rush_fiber_init
_rush_fiber_init:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    adrp x0, _g_fiber_key@PAGE
    add x0, x0, _g_fiber_key@PAGEOFF
    mov x1, #0
    bl _pthread_key_create
    cbnz w0, 1f
    adrp x9, _g_fiber_key_ready@PAGE
    add x9, x9, _g_fiber_key_ready@PAGEOFF
    mov w10, #1
    stlr w10, [x9]
1:
    ldp x29, x30, [sp], #16
    ret

// Fiber *_rush_fiber_current(void) -> NULL if on OS main/non-fiber thread
.globl _rush_fiber_current
_rush_fiber_current:
    adrp x9, _g_fiber_key_ready@PAGE
    add x9, x9, _g_fiber_key_ready@PAGEOFF
    ldar w10, [x9]
    cbz w10, 1f
    adrp x9, _g_fiber_key@PAGE
    ldr x0, [x9, _g_fiber_key@PAGEOFF]
    b _pthread_getspecific
1:
    mov x0, #0
    ret

.Lstack_pool_lock:
    adrp x9, _g_stack_pool_mu@PAGE
    add x9, x9, _g_stack_pool_mu@PAGEOFF
1:
    mov w10, #1
    swpal w10, w11, [x9]
    cbz w11, 2f
    yield
    b 1b
2:
    ret

.Lstack_pool_unlock:
    adrp x9, _g_stack_pool_mu@PAGE
    add x9, x9, _g_stack_pool_mu@PAGEOFF
    stlr wzr, [x9]
    ret

.Lticket_pool_lock:
    adrp x9, _g_tck_pool_mu@PAGE
    add x9, x9, _g_tck_pool_mu@PAGEOFF
1:
    mov w10, #1
    swpal w10, w11, [x9]
    cbz w11, 2f
    yield
    b 1b
2:
    ret

.Lticket_pool_unlock:
    adrp x9, _g_tck_pool_mu@PAGE
    add x9, x9, _g_tck_pool_mu@PAGEOFF
    stlr wzr, [x9]
    ret

// Allocate a 64B reactor ticket from 4 KiB slabs (slot 0 = slab link, slots 1..63 = tickets).
.Lticket_alloc:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    bl .Lticket_pool_lock
    adrp x9, _g_tck_free_head@PAGE
    ldr x0, [x9, _g_tck_free_head@PAGEOFF]
    cbz x0, .Lta_slab
    ldr x10, [x0]
    str x10, [x9, _g_tck_free_head@PAGEOFF]
    mov x19, x0
    bl .Lticket_pool_unlock
    mov x0, x19
    b .Lta_ret
.Lta_slab:
    bl .Lticket_pool_unlock
    mov x0, #TCK_SLAB_BYTES
    bl _malloc
    cbz x0, .Lta_ret
    mov x19, x0                 // slab base
    add x21, x19, #TICKET_SIZE  // slot 1 (first free)
    mov x22, x21
    mov w12, #(TCK_SLAB_SLOTS - 2) // 61 links: 1->2, ..., 61->62
1:
    add x13, x22, #TICKET_SIZE
    str x13, [x22]
    mov x22, x13
    subs w12, w12, #1
    b.ne 1b
    // x22 = slot 62, slot 63 is returned to caller
    add x20, x22, #TICKET_SIZE
    bl .Lticket_pool_lock
    adrp x9, _g_tck_slab_head@PAGE
    ldr x12, [x9, _g_tck_slab_head@PAGEOFF]
    str x12, [x19]
    str x19, [x9, _g_tck_slab_head@PAGEOFF]
    adrp x9, _g_tck_free_head@PAGE
    ldr x12, [x9, _g_tck_free_head@PAGEOFF]
    str x12, [x22]
    str x21, [x9, _g_tck_free_head@PAGEOFF]
    bl .Lticket_pool_unlock
    mov x0, x20
.Lta_ret:
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Return ticket x0 to slab free-list.
.Lticket_free:
    cbz x0, 9f
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x0
    bl .Lticket_pool_lock
    adrp x9, _g_tck_free_head@PAGE
    ldr x10, [x9, _g_tck_free_head@PAGEOFF]
    str x10, [x19]
    str x19, [x9, _g_tck_free_head@PAGEOFF]
    bl .Lticket_pool_unlock
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
9:
    ret

// Fiber *_rush_fiber_alloc(void)
.globl _rush_fiber_alloc
_rush_fiber_alloc:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    bl _rush_worker_id
    tbnz x0, #63, .Lfa_global
    adrp x9, _g_fiber_wcache@PAGE
    add x9, x9, _g_fiber_wcache@PAGEOFF
    add x9, x9, x0, lsl #6
    ldr x0, [x9]
    cbz x0, .Lfa_global
    ldr x10, [x0, #FIBER_POOL_NEXT_OFF]
    str x10, [x9]
    ldr x11, [x9, #8]
    sub x11, x11, #1
    str x11, [x9, #8]
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
.Lfa_global:
    bl .Lstack_pool_lock
    adrp x9, _g_stack_pool_head@PAGE
    ldr x0, [x9, _g_stack_pool_head@PAGEOFF]
    cbz x0, .Lfa_mmap
    ldr x10, [x0, #FIBER_POOL_NEXT_OFF]
    str x10, [x9, _g_stack_pool_head@PAGEOFF]
    adrp x11, _g_stack_pool_count@PAGE
    ldr w12, [x11, _g_stack_pool_count@PAGEOFF]
    sub w12, w12, #1
    str w12, [x11, _g_stack_pool_count@PAGEOFF]
    mov x19, x0
    bl .Lstack_pool_unlock
    mov x0, x19
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
.Lfa_mmap:
    bl .Lstack_pool_unlock
    mov x0, #0
    movz x1, #(FIBER_STACK_SIZE & 0xFFFF)
    movk x1, #(FIBER_STACK_SIZE >> 16), lsl #16
    mov w2, #PROT_RW
    mov w3, #MAP_PRIV_ANON
    mov w4, #-1
    mov x5, #0
    bl _mmap
    cmn x0, #1
    b.eq .Lfa_fail
    mov x19, x0
    // Place a PROT_NONE guard page between fiber metadata (page 0) and downward stack.
    add x0, x19, #FIBER_GUARD_OFF
    mov x1, #FIBER_GUARD_SIZE
    mov w2, #0
    bl _mprotect
    cbnz w0, .Lfa_unmap_fail
    mov x0, x19
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
.Lfa_unmap_fail:
    mov x0, x19
    movz x1, #(FIBER_STACK_SIZE & 0xFFFF)
    movk x1, #(FIBER_STACK_SIZE >> 16), lsl #16
    bl _munmap
.Lfa_fail:
    mov x0, #0
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// void _rush_fiber_free(Fiber *x0)
.globl _rush_fiber_free
_rush_fiber_free:
    cbz x0, 9f
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x0
    bl _rush_worker_id
    tbnz x0, #63, .Lff_global
    adrp x9, _g_fiber_wcache@PAGE
    add x9, x9, _g_fiber_wcache@PAGEOFF
    add x9, x9, x0, lsl #6
    ldr x10, [x9, #8]
    cmp x10, #FIBER_WCACHE_MAX
    b.hs .Lff_global
    ldr x11, [x9]
    str x11, [x19, #FIBER_POOL_NEXT_OFF]
    str x19, [x9]
    add x10, x10, #1
    str x10, [x9, #8]
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
.Lff_global:
    bl .Lstack_pool_lock
    adrp x9, _g_stack_pool_count@PAGE
    ldr w10, [x9, _g_stack_pool_count@PAGEOFF]
    cmp w10, #FIBER_POOL_MAX
    b.hs .Lff_munmap
    add w10, w10, #1
    str w10, [x9, _g_stack_pool_count@PAGEOFF]
    adrp x11, _g_stack_pool_head@PAGE
    ldr x12, [x11, _g_stack_pool_head@PAGEOFF]
    str x12, [x19, #FIBER_POOL_NEXT_OFF]
    str x19, [x11, _g_stack_pool_head@PAGEOFF]
    bl .Lstack_pool_unlock
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
9:
    ret
.Lff_munmap:
    bl .Lstack_pool_unlock
    mov x0, x19
    movz x1, #(FIBER_STACK_SIZE & 0xFFFF)
    movk x1, #(FIBER_STACK_SIZE >> 16), lsl #16
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    b _munmap

.globl _rush_fiber_pool_shutdown
_rush_fiber_pool_shutdown:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    str x21, [sp, #32]
    adrp x20, _g_fiber_wcache@PAGE
    add x20, x20, _g_fiber_wcache@PAGEOFF
    mov w21, #RUSH_MAX_WORKERS
6:
    ldr x19, [x20]
    str xzr, [x20]
    str xzr, [x20, #8]
7:
    cbz x19, 8f
    ldr x0, [x19, #FIBER_POOL_NEXT_OFF]
    str x0, [sp, #40]
    mov x0, x19
    movz x1, #(FIBER_STACK_SIZE & 0xFFFF)
    movk x1, #(FIBER_STACK_SIZE >> 16), lsl #16
    bl _munmap
    ldr x19, [sp, #40]
    b 7b
8:
    add x20, x20, #64
    subs w21, w21, #1
    b.ne 6b
    bl .Lstack_pool_lock
    adrp x9, _g_stack_pool_head@PAGE
    ldr x19, [x9, _g_stack_pool_head@PAGEOFF]
    str xzr, [x9, _g_stack_pool_head@PAGEOFF]
    adrp x10, _g_stack_pool_count@PAGE
    str wzr, [x10, _g_stack_pool_count@PAGEOFF]
    bl .Lstack_pool_unlock
1:
    cbz x19, 2f
    ldr x0, [x19, #FIBER_POOL_NEXT_OFF]
    str x0, [sp, #40]
    mov x0, x19
    movz x1, #(FIBER_STACK_SIZE & 0xFFFF)
    movk x1, #(FIBER_STACK_SIZE >> 16), lsl #16
    bl _munmap
    ldr x19, [sp, #40]
    b 1b
2:
    bl .Lticket_pool_lock
    adrp x9, _g_tck_slab_head@PAGE
    ldr x19, [x9, _g_tck_slab_head@PAGEOFF]
    str xzr, [x9, _g_tck_slab_head@PAGEOFF]
    adrp x10, _g_tck_free_head@PAGE
    str xzr, [x10, _g_tck_free_head@PAGEOFF]
    bl .Lticket_pool_unlock
4:
    cbz x19, 5f
    ldr x0, [x19]
    str x0, [sp, #40]
    mov x0, x19
    bl _free
    ldr x19, [sp, #40]
    b 4b
5:
    adrp x9, _g_fiber_key_ready@PAGE
    add x9, x9, _g_fiber_key_ready@PAGEOFF
    ldar w10, [x9]
    cbz w10, 3f
    stlr wzr, [x9]
    adrp x9, _g_fiber_key@PAGE
    ldr x0, [x9, _g_fiber_key@PAGEOFF]
    bl _pthread_key_delete
3:
    ldr x21, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// Enter or resume fiber x0 on current OS worker thread; runs post-park commit on worker stack.
.globl _rush_fiber_resume_job
_rush_fiber_resume_job:
.Lfiber_enter:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x0

    adrp x9, _g_fiber_key@PAGE
    ldr x0, [x9, _g_fiber_key@PAGEOFF]
    mov x1, x19
    bl _pthread_setspecific

    add x0, x19, #FIBER_SCHED_CTX_OFF
    add x1, x19, #FIBER_CTX_OFF
    bl _rush_fiber_switch

    adrp x9, _g_fiber_key@PAGE
    ldr x0, [x9, _g_fiber_key@PAGEOFF]
    mov x1, #0
    bl _pthread_setspecific

    ldr x9, [x19, #FIBER_PARK_FN_OFF]
    cbz x9, 1f
    str xzr, [x19, #FIBER_PARK_FN_OFF]
    ldr x0, [x19, #FIBER_PARK_ARG_OFF]
    blr x9
1:
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Park current fiber; worker stack invokes commit_fn(arg) once off the fiber stack.
.globl _rush_fiber_park
_rush_fiber_park:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0                 // commit_fn
    mov x20, x1                 // arg
    bl _rush_fiber_current
    str x19, [x0, #FIBER_PARK_FN_OFF]
    str x20, [x0, #FIBER_PARK_ARG_OFF]
    add x1, x0, #FIBER_SCHED_CTX_OFF
    add x0, x0, #FIBER_CTX_OFF
    bl _rush_fiber_switch
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.Lfiber_resubmit_cb:
    mov x1, x0
    adrp x0, _rush_fiber_resume_job@PAGE
    add x0, x0, _rush_fiber_resume_job@PAGEOFF
    b _rush_pool_submit

.globl _rush_fiber_yield
_rush_fiber_yield:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _rush_fiber_current
    cbz x0, 1f
    mov x1, x0
    adrp x0, .Lfiber_resubmit_cb@PAGE
    add x0, x0, .Lfiber_resubmit_cb@PAGEOFF
    bl _rush_fiber_park
1:
    ldp x29, x30, [sp], #16
    ret

.Lfiber_exit_cb:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x20, x0
    ldr x9, [x20, #FIBER_TASK_OFF]
    ldr x19, [x9, #TASK_GROUP_OFF]
    ldr x0, [x20, #FIBER_REGION_OFF]
    cbz x0, 1f
    str xzr, [x20, #FIBER_REGION_OFF]
    bl _rush_scoped_region_free_state
1:
    mov x0, x20
    bl _rush_fiber_free
    mov x0, x19
    bl _rush_group_end
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.Lfiber_trampoline:
    // x19 = fiber, x20 = task
    mov x0, x20
    bl _rush_jit_task_run_body
    adrp x9, .Lfiber_exit_cb@PAGE
    add x9, x9, .Lfiber_exit_cb@PAGEOFF
    str x9, [x19, #FIBER_PARK_FN_OFF]
    str x19, [x19, #FIBER_PARK_ARG_OFF]
    add x0, x19, #FIBER_CTX_OFF
    add x1, x19, #FIBER_SCHED_CTX_OFF
    bl _rush_fiber_switch
    ret

// void _rush_fiber_start_task(RushJitTask *x0_task)
.globl _rush_fiber_start_task
_rush_fiber_start_task:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x20, x0
    bl _rush_fiber_alloc
    cbz x0, .Lfst_oom
    mov x19, x0
    str x20, [x19, #FIBER_TASK_OFF]
    str xzr, [x19, #FIBER_PARK_FN_OFF]
    str xzr, [x19, #FIBER_PARK_ARG_OFF]
    str xzr, [x19, #FIBER_WAIT_NEXT_OFF]
    str xzr, [x19, #FIBER_IO_RES_OFF]
    str xzr, [x19, #FIBER_WAIT_TASK_OFF]
    str xzr, [x19, #FIBER_REGION_OFF]

    stp x19, x20, [x19, #(FIBER_CTX_OFF + 0)]
    str xzr, [x19, #(FIBER_CTX_OFF + 80)] // x29 = 0
    adrp x9, .Lfiber_trampoline@PAGE
    add x9, x9, .Lfiber_trampoline@PAGEOFF
    str x9, [x19, #(FIBER_CTX_OFF + 88)] // x30 = trampoline
    movz x10, #(FIBER_STACK_SIZE & 0xFFFF)
    movk x10, #(FIBER_STACK_SIZE >> 16), lsl #16
    add x9, x19, x10
    str x9, [x19, #(FIBER_CTX_OFF + 96)] // sp = stack top

    mov x0, x19
    bl .Lfiber_enter
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
.Lfst_oom:
    mov x0, x20
    bl _rush_jit_task_run_body
    ldr x0, [x20, #TASK_GROUP_OFF]
    bl _rush_group_end
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

.Lawait_commit_cb:
    ldr x1, [x0, #FIBER_WAIT_TASK_OFF]
    add x10, x1, #TASK_WAITERS_OFF
1:
    ldar x11, [x10]
    cmp x11, #1                 // WAITERS_DONE?
    b.eq 2f
    str x11, [x0, #FIBER_WAIT_NEXT_OFF]
    mov x12, x11
    casal x12, x0, [x10]
    cmp x12, x11
    b.ne 1b
    ret
2:
    mov x1, x0
    adrp x0, _rush_fiber_resume_job@PAGE
    add x0, x0, _rush_fiber_resume_job@PAGEOFF
    b _rush_pool_submit

// void _rush_fiber_await_task(Fiber *x0_fiber, RushJitTask *x1_task)
.globl _rush_fiber_await_task
_rush_fiber_await_task:
    str x1, [x0, #FIBER_WAIT_TASK_OFF]
    mov x1, x0
    adrp x0, .Lawait_commit_cb@PAGE
    add x0, x0, .Lawait_commit_cb@PAGEOFF
    b _rush_fiber_park

// ---------------- Darwin ARM64 kqueue Reactor ----------------

.Lensure_reactor:
    adrp x9, _g_reactor_state@PAGE
    add x9, x9, _g_reactor_state@PAGEOFF
    ldar w10, [x9]
    cmp w10, #2
    b.ne .Ler_slow
    ret
.Ler_slow:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    str x19, [sp, #16]
.Ler_retry:
    adrp x19, _g_reactor_state@PAGE
    add x19, x19, _g_reactor_state@PAGEOFF
    ldar w10, [x19]
    cmp w10, #2
    b.eq .Ler_done
    cmp w10, #1
    b.ne .Ler_claim
    yield
    b .Ler_retry
.Ler_claim:
    mov w11, #0
    mov w12, #1
    casal w11, w12, [x19]
    cbnz w11, .Ler_retry

    bl _kqueue
    tbnz w0, #31, .Ler_fail
    adrp x9, _g_kq_fd@PAGE
    str w0, [x9, _g_kq_fd@PAGEOFF]

    // Register EVFILT_USER shutdown sentinel (ident = 1)
    mov x1, #1
    str x1, [sp, #(32 + KEV_IDENT_OFF)]
    mov w2, #EVFILT_USER
    strh w2, [sp, #(32 + KEV_FILTER_OFF)]
    mov w2, #(EV_ADD | EV_CLEAR)
    strh w2, [sp, #(32 + KEV_FLAGS_OFF)]
    str wzr, [sp, #(32 + KEV_FFLAGS_OFF)]
    str xzr, [sp, #(32 + KEV_DATA_OFF)]
    str xzr, [sp, #(32 + KEV_UDATA_OFF)]
    add x1, sp, #32
    mov w2, #1
    mov x3, #0
    mov w4, #0
    mov x5, #0
    bl _kevent

    adrp x9, _g_reactor_stop@PAGE
    add x9, x9, _g_reactor_stop@PAGEOFF
    stlr wzr, [x9]

    adrp x0, _g_reactor_thread@PAGE
    add x0, x0, _g_reactor_thread@PAGEOFF
    mov x1, #0
    adrp x2, .Lreactor_main@PAGE
    add x2, x2, .Lreactor_main@PAGEOFF
    mov x3, #0
    bl _pthread_create
    cbnz w0, .Ler_fail_close

    mov w10, #2
    stlr w10, [x19]
    mov x0, #1
    b .Ler_ret
.Ler_fail_close:
    adrp x9, _g_kq_fd@PAGE
    ldr w0, [x9, _g_kq_fd@PAGEOFF]
    bl _close
.Ler_fail:
    adrp x9, _g_kq_fd@PAGE
    mov w10, #-1
    str w10, [x9, _g_kq_fd@PAGEOFF]
    stlr wzr, [x19]
    mov x0, #0
    b .Ler_ret
.Ler_done:
    mov x0, #1
.Ler_ret:
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

.globl _rush_reactor_shutdown
_rush_reactor_shutdown:
    adrp x9, _g_reactor_state@PAGE
    add x9, x9, _g_reactor_state@PAGEOFF
    ldar w10, [x9]
    cmp w10, #2
    b.eq 1f
    ret
1:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    adrp x9, _g_reactor_stop@PAGE
    add x9, x9, _g_reactor_stop@PAGEOFF
    mov w10, #1
    swpal w10, w11, [x9]
    cbnz w11, 2f

    // Trigger EVFILT_USER to wake reactor thread
    adrp x9, _g_kq_fd@PAGE
    ldr w0, [x9, _g_kq_fd@PAGEOFF]
    mov x1, #1
    str x1, [sp, #(16 + KEV_IDENT_OFF)]
    mov w2, #EVFILT_USER
    strh w2, [sp, #(16 + KEV_FILTER_OFF)]
    strh wzr, [sp, #(16 + KEV_FLAGS_OFF)]
    mov w2, #NOTE_TRIGGER
    str w2, [sp, #(16 + KEV_FFLAGS_OFF)]
    str xzr, [sp, #(16 + KEV_DATA_OFF)]
    str xzr, [sp, #(16 + KEV_UDATA_OFF)]
    add x1, sp, #16
    mov w2, #1
    mov x3, #0
    mov w4, #0
    mov x5, #0
    bl _kevent

    adrp x9, _g_reactor_thread@PAGE
    ldr x0, [x9, _g_reactor_thread@PAGEOFF]
    mov x1, #0
    bl _pthread_join

    adrp x9, _g_kq_fd@PAGE
    ldr w0, [x9, _g_kq_fd@PAGEOFF]
    bl _close
    adrp x9, _g_kq_fd@PAGE
    mov w10, #-1
    str w10, [x9, _g_kq_fd@PAGEOFF]

    adrp x9, _g_reactor_stop@PAGE
    add x9, x9, _g_reactor_stop@PAGEOFF
    stlr wzr, [x9]
    adrp x9, _g_reactor_state@PAGE
    add x9, x9, _g_reactor_state@PAGEOFF
    stlr wzr, [x9]
2:
    ldp x29, x30, [sp], #64
    ret

.Lreactor_main:
    stp x29, x30, [sp, #-96]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    str x25, [sp, #64]
    sub sp, sp, #2080           // [0..2047]=events[64], [2048..2079]=del_ev
.Lrm_loop:
    adrp x9, _g_reactor_stop@PAGE
    add x9, x9, _g_reactor_stop@PAGEOFF
    ldar w10, [x9]
    cbnz w10, .Lrm_exit

    adrp x9, _g_kq_fd@PAGE
    ldr w0, [x9, _g_kq_fd@PAGEOFF]
    mov x1, #0
    mov w2, #0
    mov x3, sp
    mov w4, #64
    mov x5, #0
    bl _kevent
    cmp w0, #0
    b.le .Lrm_loop

    mov w21, w0                 // nevents
    mov w22, #0                 // i
.Lrm_ev_loop:
    cmp w22, w21
    b.hs .Lrm_loop
    lsl x9, x22, #5
    add x23, sp, x9             // struct kevent *ev
    ldrsh w24, [x23, #KEV_FILTER_OFF]
    cmp w24, #EVFILT_USER
    b.eq .Lrm_ev_next
    ldr x19, [x23, #KEV_UDATA_OFF]
    cbz x19, .Lrm_ev_next

    ldrh w11, [x23, #KEV_FLAGS_OFF]
    ldr x12, [x23, #KEV_DATA_OFF]
    cmp w24, #EVFILT_TIMER
    b.ne 1f
    mov x20, #0                 // timeout -> 0
    b 3f
1:
    tst w11, #EV_ERROR
    b.eq 2f
    neg x20, x12
    cbnz x20, 3f
    mov x20, #-22
    b 3f
2:
    mov w9, #1
    mov w10, #2
    cmp w24, #EVFILT_READ
    csel x20, x9, x10, eq
    tst w11, #EV_EOF
    b.eq 3f
    orr x20, x20, #4
3:
    add x9, x19, #TCK_CLAIMED_OFF
    mov w10, #1
    swpal w10, w11, [x9]
    cbnz w11, .Lrm_ev_unref

    ldr x25, [x19, #TCK_FIBER_OFF]
    str x20, [x25, #FIBER_IO_RES_OFF]
    ldrh w9, [x19, #TCK_HAS_TIMER_OFF]
    cbz w9, .Lrm_resume

    // Cancel companion timer or fd filter
    add x1, sp, #2048
    cmp w24, #EVFILT_TIMER
    b.ne 4f
    ldr x9, [x19, #TCK_FD_OFF]
    ldrsh w10, [x19, #TCK_FILTER_OFF]
    b 5f
4:
    mov x9, x19
    mov w10, #EVFILT_TIMER
5:
    str x9, [x1, #KEV_IDENT_OFF]
    strh w10, [x1, #KEV_FILTER_OFF]
    mov w11, #EV_DELETE
    strh w11, [x1, #KEV_FLAGS_OFF]
    str wzr, [x1, #KEV_FFLAGS_OFF]
    str xzr, [x1, #KEV_DATA_OFF]
    str xzr, [x1, #KEV_UDATA_OFF]
    adrp x9, _g_kq_fd@PAGE
    ldr w0, [x9, _g_kq_fd@PAGEOFF]
    mov w2, #1
    mov x3, #0
    mov w4, #0
    mov x5, #0
    bl _kevent
    tbnz w0, #31, .Lrm_resume
    add x9, x19, #TCK_REFS_OFF
    mov w10, #-1
    ldaddal w10, w11, [x9]

.Lrm_resume:
    adrp x0, _rush_fiber_resume_job@PAGE
    add x0, x0, _rush_fiber_resume_job@PAGEOFF
    mov x1, x25
    bl _rush_pool_submit

.Lrm_ev_unref:
    add x9, x19, #TCK_REFS_OFF
    mov w10, #-1
    ldaddal w10, w11, [x9]
    cmp w11, #1
    b.ne .Lrm_ev_next
    mov x0, x19
    bl .Lticket_free

.Lrm_ev_next:
    add w22, w22, #1
    b .Lrm_ev_loop

.Lrm_exit:
    add sp, sp, #2080
    mov x0, #0
    ldr x25, [sp, #64]
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #96
    ret

.Lkq_commit_cb:
    stp x29, x30, [sp, #-96]!   // [16..31]=x19,x20, [32..95]=ch[2] (64B)
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0                 // ticket

    add x1, sp, #32
    ldr x9, [x19, #TCK_FD_OFF]
    tbnz x9, #63, .Lkcc_sleep_only
    ldrsh w10, [x19, #TCK_FILTER_OFF]
    str x9, [x1, #KEV_IDENT_OFF]
    strh w10, [x1, #KEV_FILTER_OFF]
    mov w11, #(EV_ADD | EV_ONESHOT)
    strh w11, [x1, #KEV_FLAGS_OFF]
    str wzr, [x1, #KEV_FFLAGS_OFF]
    str xzr, [x1, #KEV_DATA_OFF]
    str x19, [x1, #KEV_UDATA_OFF]
    mov w2, #1
    ldrh w9, [x19, #TCK_HAS_TIMER_OFF]
    cbz w9, .Lkcc_call
    add x3, x1, #KEVENT_SIZE
    str x19, [x3, #KEV_IDENT_OFF]
    mov w10, #EVFILT_TIMER
    strh w10, [x3, #KEV_FILTER_OFF]
    strh w11, [x3, #KEV_FLAGS_OFF]
    str wzr, [x3, #KEV_FFLAGS_OFF]
    ldr x12, [x19, #TCK_TIMEOUT_OFF]
    str x12, [x3, #KEV_DATA_OFF]
    str x19, [x3, #KEV_UDATA_OFF]
    mov w2, #2
    b .Lkcc_call
.Lkcc_sleep_only:
    str x19, [x1, #KEV_IDENT_OFF]
    mov w10, #EVFILT_TIMER
    strh w10, [x1, #KEV_FILTER_OFF]
    mov w11, #(EV_ADD | EV_ONESHOT)
    strh w11, [x1, #KEV_FLAGS_OFF]
    str wzr, [x1, #KEV_FFLAGS_OFF]
    ldr x12, [x19, #TCK_TIMEOUT_OFF]
    str x12, [x1, #KEV_DATA_OFF]
    str x19, [x1, #KEV_UDATA_OFF]
    mov w2, #1
.Lkcc_call:
    mov w20, w2                 // changes submitted
    adrp x9, _g_kq_fd@PAGE
    ldr w0, [x9, _g_kq_fd@PAGEOFF]
    mov x3, #0
    mov w4, #0
    mov x5, #0
    bl _kevent
    tbz w0, #31, .Lkcc_done
    bl _rush_io_errno
    ldr x9, [x19, #TCK_FIBER_OFF]
    str x0, [x9, #FIBER_IO_RES_OFF]
    // kevent() stops at the first change it rejects, so the changes before
    // it are armed with this ticket as udata. Withdraw each one on its own
    // before the ticket is freed; ENOENT for the rejected one is expected.
    add x1, sp, #32
1:
    mov w9, #EV_DELETE
    strh w9, [x1, #KEV_FLAGS_OFF]
    adrp x9, _g_kq_fd@PAGE
    ldr w0, [x9, _g_kq_fd@PAGEOFF]
    mov w2, #1
    mov x3, #0
    mov w4, #0
    mov x5, #0
    bl _kevent
    add x1, sp, #(32 + KEVENT_SIZE)
    subs w20, w20, #1
    b.eq 2f
    b 1b
2:
    ldr x20, [x19, #TCK_FIBER_OFF]
    mov x0, x19
    bl .Lticket_free
    adrp x0, _rush_fiber_resume_job@PAGE
    add x0, x0, _rush_fiber_resume_job@PAGEOFF
    mov x1, x20
    bl _rush_pool_submit
.Lkcc_done:
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #96
    ret

// ---------------- Non-Blocking I/O & Net Builtins ----------------

// int64_t _rush_io_wait(int64_t x0_fd, int64_t x1_events, int64_t x2_timeout_ms)
// events: 1=read, 2=write. Returns mask (1/2 | 4 on EOF), 0 on timeout, -errno on error.
.globl _rush_io_wait
_rush_io_wait:
    lsr x9, x0, #31
    cbnz x9, .Liw_bad
    cmp x1, #1
    b.eq 1f
    cmp x1, #2
    b.ne .Liw_bad
1:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    mov x19, x0                 // fd
    mov x20, x1                 // events (1 or 2)
    mov x21, x2                 // timeout_ms
    // Clamp to INT32_MAX ms for both paths. poll() takes an int, and
    // kqueue rejects a timer beyond its range only after it has armed the
    // fd filter that precedes it in the same change list.
    mov x9, #0x7FFFFFFF
    cmp x21, x9
    csel x21, x9, x21, gt

    bl _rush_fiber_current
    mov x22, x0
    cbz x22, .Liw_poll
    cbz x21, .Liw_poll

    bl .Lensure_reactor
    cbz x0, .Liw_poll
    bl .Lticket_alloc
    cbz x0, .Liw_poll
    str wzr, [x0, #TCK_CLAIMED_OFF]
    str x22, [x0, #TCK_FIBER_OFF]
    str x19, [x0, #TCK_FD_OFF]
    str x21, [x0, #TCK_TIMEOUT_OFF]
    mov w9, #EVFILT_READ
    mov w10, #EVFILT_WRITE
    cmp x20, #1
    csel w9, w9, w10, eq
    strh w9, [x0, #TCK_FILTER_OFF]
    cmp x21, #0
    cset w9, gt
    strh w9, [x0, #TCK_HAS_TIMER_OFF]
    add w9, w9, #1
    str w9, [x0, #TCK_REFS_OFF]

    mov x1, x0
    adrp x0, .Lkq_commit_cb@PAGE
    add x0, x0, .Lkq_commit_cb@PAGEOFF
    bl _rush_fiber_park
    ldr x0, [x22, #FIBER_IO_RES_OFF]
    b .Liw_ret

.Liw_poll:
    // Direct poll(&pfd, 1, timeout_ms) retrying on EINTR with deadline recomputation
    str w19, [sp, #48]
    mov w9, #POLLIN
    mov w10, #POLLOUT
    cmp x20, #1
    csel w9, w9, w10, eq
    strh w9, [sp, #52]
    str xzr, [sp, #56]          // deadline_ns (0 if infinite or 0ms)
    cmp x21, #0
    b.le .Liw_poll_loop
    mov w0, #6                  // CLOCK_MONOTONIC
    bl _clock_gettime_nsec_np
    movz x9, #0x4240
    movk x9, #0x000F, lsl #16   // 1_000_000
    madd x9, x21, x9, x0
    str x9, [sp, #56]
.Liw_poll_loop:
    strh wzr, [sp, #54]
    add x0, sp, #48
    mov w1, #1
    mov w2, w21
    bl _poll
    cmp w0, #0
    b.eq .Liw_ret
    b.gt .Liw_poll_ok
    bl _rush_io_errno
    cmn x0, #EINTR
    b.ne .Liw_ret
    ldr x9, [sp, #56]
    cbz x9, .Liw_poll_loop
    mov w0, #6                  // CLOCK_MONOTONIC
    bl _clock_gettime_nsec_np
    ldr x9, [sp, #56]
    subs x9, x9, x0
    b.le .Liw_timeout
    movz x10, #0x4240
    movk x10, #0x000F, lsl #16  // 1_000_000
    udiv x21, x9, x10
    cmp x21, #1
    mov x10, #1
    csel x21, x10, x21, lt
    b .Liw_poll_loop
.Liw_timeout:
    mov x0, #0
    b .Liw_ret
.Liw_poll_ok:
    ldrh w9, [sp, #54]
    mov x0, #0
    tst w9, #POLLIN
    b.eq 2f
    orr x0, x0, #1
2:
    tst w9, #POLLOUT
    b.eq 3f
    orr x0, x0, #2
3:
    tst w9, #(POLLERR | POLLHUP)
    b.eq 4f
    orr x0, x0, #4
4:
    cbnz x0, .Liw_ret
    mov x0, x20
.Liw_ret:
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
.Liw_bad:
    mov x0, #-22
    ret

// int64_t _rush_io_sleep(int64_t x0_ms) -> 0 or -22
.globl _rush_io_sleep
_rush_io_sleep:
    tbnz x0, #63, .Lis_bad
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0                 // ms

    bl _rush_fiber_current
    mov x20, x0
    cbz x20, .Lis_os
    cbnz x19, .Lis_fiber
    bl _rush_fiber_yield
    mov x0, #0
    b .Lis_done
.Lis_fiber:
    bl .Lensure_reactor
    cbz x0, .Lis_os
    bl .Lticket_alloc
    cbz x0, .Lis_os
    str wzr, [x0, #TCK_CLAIMED_OFF]
    mov w9, #1
    str w9, [x0, #TCK_REFS_OFF]
    str x20, [x0, #TCK_FIBER_OFF]
    mov x9, #-1
    str x9, [x0, #TCK_FD_OFF]
    mov x9, #0x7FFFFFFF         // kernel timer range, as in _rush_io_wait
    cmp x19, x9
    csel x9, x9, x19, gt
    str x9, [x0, #TCK_TIMEOUT_OFF]
    mov w9, #EVFILT_TIMER
    strh w9, [x0, #TCK_FILTER_OFF]
    strh wzr, [x0, #TCK_HAS_TIMER_OFF]
    mov x1, x0
    adrp x0, .Lkq_commit_cb@PAGE
    add x0, x0, .Lkq_commit_cb@PAGEOFF
    bl _rush_fiber_park
    mov x0, #0
    b .Lis_done
.Lis_os:
    cbz x19, .Lis_ok
    mov x9, #1000
    udiv x10, x19, x9
    msub x11, x10, x9, x19
    movz x9, #0x4240
    movk x9, #15, lsl #16
    mul x11, x11, x9
    stp x10, x11, [sp, #32]
1:
    add x0, sp, #32
    add x1, sp, #48
    bl _nanosleep
    cbz w0, .Lis_ok
    bl _rush_io_errno
    cmn x0, #EINTR
    b.ne .Lis_ok
    ldp x10, x11, [sp, #48]
    stp x10, x11, [sp, #32]
    b 1b
.Lis_ok:
    mov x0, #0
.Lis_done:
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
.Lis_bad:
    mov x0, #-22
    ret

// int64_t _rush_io_net_dial(str x0_host, int64_t x1_port, int64_t x2_timeout_ms) -> fd or -errno
.globl _rush_io_net_dial
_rush_io_net_dial:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x2                 // timeout_ms
    bl _rush_io_dial
    tbnz x0, #63, .Lind_ret
    mov x20, x0                 // fd
    mov x1, #2                  // POLLOUT / EVFILT_WRITE
    mov x2, x19
    bl _rush_io_wait
    cbz x0, .Lind_tmo
    tbnz x0, #63, .Lind_close_err
    mov x0, x20
    mov x1, #0                  // SO_ERROR
    bl _rush_io_socket
    cbz x0, .Lind_ok
.Lind_close_err:
    mov x19, x0
    mov x0, x20
    bl _close
    mov x0, x19
    b .Lind_ret
.Lind_tmo:
    mov x0, #-ETIMEDOUT
    b .Lind_close_err
.Lind_ok:
    mov x0, x20
.Lind_ret:
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// int64_t _rush_io_net_accept(int64_t x0_listen_fd, int64_t x1_timeout_ms) -> client fd or -errno
.globl _rush_io_net_accept
_rush_io_net_accept:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    str x21, [sp, #32]
    mov x19, x0                 // listen_fd
    mov x20, x1                 // timeout_ms
    mov x21, #0
    cmp x20, #0
    b.le .Lina_loop
    bl _rush_io_now_ms
    add x21, x0, x20            // deadline_ms
.Lina_loop:
    mov x0, x19
    bl _rush_io_accept
    cmn x0, #EAGAIN
    b.ne .Lina_ret
    cbz x20, .Lina_tmo
    cmp x20, #0
    b.lt .Lina_wait_inf
    bl _rush_io_now_ms
    subs x2, x21, x0
    b.le .Lina_tmo
    b .Lina_wait
.Lina_wait_inf:
    mov x2, #-1
.Lina_wait:
    mov x0, x19
    mov x1, #1                  // EVFILT_READ
    bl _rush_io_wait
    cbz x0, .Lina_tmo
    tbnz x0, #63, .Lina_ret
    b .Lina_loop
.Lina_tmo:
    mov x0, #-ETIMEDOUT
.Lina_ret:
    ldr x21, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// int64_t _rush_io_net_read(int64_t x0_fd, buf *x1_buf, int64_t x2_off, int64_t x3_len, int64_t x4_timeout_ms)
.globl _rush_io_net_read
_rush_io_net_read:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    mov x19, x0                 // fd
    mov x20, x1                 // buf
    mov x21, x2                 // off
    mov x22, x3                 // len
    mov x23, x4                 // timeout_ms
    mov x24, #0
    cmp x23, #0
    b.le .Linr_loop
    bl _rush_io_now_ms
    add x24, x0, x23            // deadline_ms
.Linr_loop:
    mov x0, x19
    mov x1, x20
    mov x2, x21
    mov x3, x22
    bl _rush_io_read
    cmn x0, #EAGAIN
    b.ne .Linr_ret
    cbz x23, .Linr_tmo
    cmp x23, #0
    b.lt .Linr_wait_inf
    bl _rush_io_now_ms
    subs x2, x24, x0
    b.le .Linr_tmo
    b .Linr_wait
.Linr_wait_inf:
    mov x2, #-1
.Linr_wait:
    mov x0, x19
    mov x1, #1                  // EVFILT_READ
    bl _rush_io_wait
    cbz x0, .Linr_tmo
    tbnz x0, #63, .Linr_ret
    b .Linr_loop
.Linr_tmo:
    mov x0, #-ETIMEDOUT
.Linr_ret:
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// int64_t _rush_io_net_write(int64_t x0_fd, buf *x1_buf, int64_t x2_off, int64_t x3_len, int64_t x4_timeout_ms)
.globl _rush_io_net_write
_rush_io_net_write:
    tbnz x3, #63, .Linw_bad
    cbz x3, .Linw_zero
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    str x25, [sp, #64]
    mov x19, x0                 // fd
    mov x20, x1                 // buf
    mov x21, x2                 // off
    mov x22, x3                 // len
    mov x23, x4                 // timeout_ms
    mov x24, #0                 // sent
    mov x25, #0
    cmp x23, #0
    b.le .Linw_loop
    bl _rush_io_now_ms
    add x25, x0, x23            // deadline_ms
.Linw_loop:
    cmp x24, x22
    b.hs .Linw_ok
    mov x0, x19
    mov x1, x20
    add x2, x21, x24
    sub x3, x22, x24
    bl _rush_io_write
    cmp x0, #0
    b.gt .Linw_adv
    cbz x0, .Linw_epipe
    cmn x0, #EAGAIN
    b.ne .Linw_ret
    cbz x23, .Linw_tmo
    cmp x23, #0
    b.lt .Linw_wait_inf
    bl _rush_io_now_ms
    subs x2, x25, x0
    b.le .Linw_tmo
    b .Linw_wait
.Linw_wait_inf:
    mov x2, #-1
.Linw_wait:
    mov x0, x19
    mov x1, #2                  // EVFILT_WRITE
    bl _rush_io_wait
    cbz x0, .Linw_tmo
    tbnz x0, #63, .Linw_ret
    b .Linw_loop
.Linw_adv:
    add x24, x24, x0
    b .Linw_loop
.Linw_ok:
    mov x0, x24
    b .Linw_ret
.Linw_epipe:
    mov x0, #-32
    b .Linw_ret
.Linw_tmo:
    mov x0, #-ETIMEDOUT
.Linw_ret:
    ldr x25, [sp, #64]
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #80
    ret
.Linw_zero:
    mov x0, #0
    ret
.Linw_bad:
    mov x0, #-22
    ret
