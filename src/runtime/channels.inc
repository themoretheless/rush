// ---------------- Lock-Free Bounded MPMC Channel (Vyukov LSE) ----------------

// RushChannel *_rush_chan_create(size_t x0_cap)
.globl _rush_chan_create
_rush_chan_create:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    cmp x0, #2
    b.hs .Lcc_pow2_init
    mov x0, #2
.Lcc_pow2_init:
    mov x19, #2
.Lcc_pow2:
    cmp x19, x0
    b.hs .Lcc_pow2_ok
    cmp x19, #65536
    b.hs .Lcc_pow2_ok
    lsl x19, x19, #1
    b .Lcc_pow2
.Lcc_pow2_ok:
    mov x0, #128
    mov x1, #CH_SIZE
    bl _aligned_alloc
    mov x20, x0
    mov x1, #0
    mov x2, #CH_SIZE
    bl _memset

    str x19, [x20, #CH_CAP_OFF]
    str x19, [x20, #CH_LIMIT_OFF]
    sub x9, x19, #1
    str x9, [x20, #CH_MASK_OFF]
    // Short queues depend on prompt handoff to the opposite side.
    // Larger rings allow a longer run of operations between retries.
    cmp x19, #64
    mov w9, #64
    mov w10, #1
    csel w9, w9, w10, hs
    mov w11, #2048
    mov w10, #64
    csel w11, w11, w10, hs
    str w9, [x20, #CH_PAUSE_OFF]
    str w11, [x20, #CH_YIELD_OFF]

    lsl x9, x19, #4             // cap * CH_SLOT_SIZE
    add x9, x9, #63
    and x9, x9, #-64
    mov x0, #64
    mov x1, x9
    bl _aligned_alloc
    str x0, [x20, #CH_SLOTS_OFF]

    // Initialize slot[i].seq = i
    mov x9, #0
.Lcc_init_slots:
    cmp x9, x19
    b.hs .Lcc_done
    add x10, x0, x9, lsl #4
    str x9, [x10, #CH_SLOT_SEQ_OFF]
    str xzr, [x10, #CH_SLOT_VAL_OFF]
    add x9, x9, #1
    b .Lcc_init_slots
.Lcc_done:
    dmb ish
    mov x0, x20
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Space out retries after lost races. The slot sequence is the acquire/release
// handoff for val. The position CAS only reserves a ticket. Save arguments
// on the stack only when a prolonged wait requires calling the scheduler.
.macro channel_pause
    mov w4, w3
1:
    isb
    subs w4, w4, #1
    b.ne 1b
    cmp w3, #2048
    b.hs 2f
    lsl w3, w3, #1
2:
.endm

// int64_t _rush_chan_send(RushChannel *x0, int64_t x1_val) -> 0=ok, -1=closed
.globl _rush_chan_send
_rush_chan_send:
    ldr w3, [x0, #CH_PAUSE_OFF]
    mov w2, #0                  // waiting rounds
    add x9, x0, #CH_CLOSED_OFF
    ldp x11, x12, [x0, #CH_MASK_OFF]
.Lcs_loop:
    ldar w10, [x9]
    cbnz w10, .Lcs_closed
    ldr x10, [x0, #CH_ENQ_OFF]
    add x15, x0, #CH_LIMIT_OFF
    ldar x15, [x15]
    cmp x15, x11
    b.hi 1f                     // limit == cap: ring slot seq enforces capacity without touching CH_DEQ_OFF
    add x16, x0, #CH_DEQ_OFF
    ldar x16, [x16]
    subs x16, x10, x16
    b.mi 1f
    cmp x16, x15
    b.ge .Lcs_full
1:
    and x13, x10, x11
    add x13, x12, x13, lsl #4
    ldar x14, [x13]
    cmp x14, x10
    b.lt .Lcs_full
    b.gt .Lcs_contend
    mov x16, x10
    add x17, x10, #1
    casal x16, x17, [x0]
    cmp x16, x10
    b.ne .Lcs_contend
    str x1, [x13, #CH_SLOT_VAL_OFF]
    stlr x17, [x13]
    mov x0, #0
    ret
.Lcs_full:
    ldr w5, [x0, #CH_YIELD_OFF]
    cmp w3, w5
    b.lo .Lcs_contend
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x0, x1, [sp, #16]
    mov w0, w2
    bl _rush_idle_wait
    mov w2, w0
    ldp x0, x1, [sp, #16]
    ldp x29, x30, [sp], #32
    add x9, x0, #CH_CLOSED_OFF
    ldp x11, x12, [x0, #CH_MASK_OFF]
    ldr w3, [x0, #CH_YIELD_OFF]
    b .Lcs_loop
.Lcs_contend:
    channel_pause
    b .Lcs_loop
.Lcs_closed:
    mov x0, #-1
    ret

// x9 = dequeue cursor address, x11 = mask, x12 = slot base.
// Arguments: optional output pointer, empty label, contention label.
// After winning CAS, always release the slot before leaving this macro.
.macro channel_try_dequeue
    ldr x10, [x9]
    and x13, x10, x11
    add x13, x12, x13, lsl #4
    ldar x14, [x13]
    add x15, x10, #1
    cmp x14, x15
    b.lt $1
    b.gt $2
    mov x17, x10
    casal x17, x15, [x9]
    cmp x17, x10
    b.ne $2
    ldr x14, [x13, #CH_SLOT_VAL_OFF]
    cbz $0, 1f
    str x14, [$0]
1:
    add x15, x15, x11           // pos + 1 + mask == pos + capacity
    stlr x15, [x13]
.endm

// int64_t _rush_chan_recv(RushChannel *x0, int64_t *x1_out, int64_t x2_block) -> 1=ok, 0=closed/empty
.globl _rush_chan_recv
_rush_chan_recv:
    ldr w3, [x0, #CH_PAUSE_OFF]
    add x9, x0, #CH_DEQ_OFF
    ldp x11, x12, [x0, #CH_MASK_OFF]
.Lcr_loop:
    channel_try_dequeue x1, .Lcr_empty, .Lcr_contend
    mov x0, #1
    ret
.Lcr_empty:
    add x14, x0, #CH_CLOSED_OFF
    ldar w14, [x14]
    cbz w14, .Lcr_not_closed
    ldar x14, [x0]
    cmp x14, x10
    b.ls .Lcr_none
    b .Lcr_contend
.Lcr_not_closed:
    cbz x2, .Lcr_none
    ldr w5, [x0, #CH_YIELD_OFF]
    cmp w3, w5
    b.lo .Lcr_contend
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x0, x1, [sp, #16]
    mov w0, w2                  // a blocking call starts with 1 here
    bl _rush_idle_wait
    mov w2, w0                  // never zero, so it still means "block"
    ldp x0, x1, [sp, #16]
    ldp x29, x30, [sp], #32
    add x9, x0, #CH_DEQ_OFF
    ldp x11, x12, [x0, #CH_MASK_OFF]
    ldr w3, [x0, #CH_YIELD_OFF]
    b .Lcr_loop
.Lcr_contend:
    channel_pause
    b .Lcr_loop
.Lcr_none:
    mov x0, #0
    ret

// void _rush_chan_close(RushChannel *x0)
.globl _rush_chan_close
_rush_chan_close:
    add x9, x0, #CH_CLOSED_OFF
    mov w10, #1
    stlr w10, [x9]
    ret

.globl _rush_chan_cap
_rush_chan_cap:
    cbz x0, 1f
    ldr x0, [x0, #CH_CAP_OFF]
    ret
1:
    mov x0, #-1
    ret

.globl _rush_chan_len
_rush_chan_len:
    cbz x0, 1f
    ldar x9, [x0]
    add x10, x0, #CH_DEQ_OFF
    ldar x10, [x10]
    subs x0, x9, x10
    csel x0, x0, xzr, gt
    ret
1:
    mov x0, #-1
    ret

.globl _rush_chan_limit
_rush_chan_limit:
    cbz x0, 1f
    add x9, x0, #CH_LIMIT_OFF
    ldar x0, [x9]
    ret
1:
    mov x0, #-1
    ret

.globl _rush_chan_set_limit
_rush_chan_set_limit:
    cbz x0, 1f
    cmp x1, #1
    b.lt 1f
    ldr x9, [x0, #CH_CAP_OFF]
    cmp x1, x9
    b.gt 1f
    add x9, x0, #CH_LIMIT_OFF
    stlr x1, [x9]
    mov x0, #1
    ret
1:
    mov x0, #0
    ret

// uint64_t _rush_clock_ns(void) -> monotonic nanoseconds
.globl _rush_clock_ns
_rush_clock_ns:
    mov w0, #6
    b _clock_gettime_nsec_np

// int64_t _rush_ct_is_cancelled(CancelToken *x0) -> 1=cancelled/over-budget/expired, 0=ok
.globl _rush_ct_is_cancelled
_rush_ct_is_cancelled:
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    str x21, [sp, #32]
    mov x19, x0
    mov x20, #32
    mov x21, #0                 // cached monotonic clock_ns (0 = not fetched yet)
.Lct_hop:
    cbz x19, .Lct_no
    ldar x10, [x19]
    cbnz x10, .Lct_yes
    ldp x10, x11, [x19, #8]
    cmp x10, #0
    b.le 1f
    cmp x11, x10
    b.gt .Lct_yes
1:
    ldr x10, [x19, #40]
    cmp x10, #0
    b.le 2f
    cbnz x21, 4f
    mov w0, #6
    bl _clock_gettime_nsec_np
    mov x21, x0
    ldr x10, [x19, #40]
4:
    cmp x21, x10
    b.lt 2f
    mov x10, #1
    stlr x10, [x19]
    b .Lct_yes
2:
    ldr x12, [x19, #32]
    cbz x12, .Lct_no
    ldr x19, [x19, #24]
    cbz x19, .Lct_yes           // a required parent is missing
    subs x20, x20, #1
    b.ne .Lct_hop
.Lct_yes:
    mov x0, #1
    b 3f
.Lct_no:
    mov x0, #0
3:
    ldr x21, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
    ret

// int64_t _rush_chan_send_ct(RushChannel *x0, int64_t x1_val, CancelToken *x2_ct) -> 0=ok, -1=closed, -2=cancelled
.globl _rush_chan_send_ct
_rush_chan_send_ct:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    str wzr, [sp, #48]          // waiting rounds
    mov x19, x0
    mov x20, x1
    mov x21, x2
    ldr w22, [x19, #CH_PAUSE_OFF]
.Lcs_ct_loop:
    mov x0, x21
    bl _rush_ct_is_cancelled
    cbnz x0, .Lcs_ct_cancelled
    add x9, x19, #CH_CLOSED_OFF
    ldar w10, [x9]
    cbnz w10, .Lcs_ct_closed
    ldp x11, x12, [x19, #CH_MASK_OFF]
    ldr x10, [x19, #CH_ENQ_OFF]
    add x15, x19, #CH_LIMIT_OFF
    ldar x15, [x15]
    cmp x15, x11
    b.hi .Lcs_ct_slot           // limit == cap: ring slot seq enforces capacity without touching CH_DEQ_OFF
    add x16, x19, #CH_DEQ_OFF
    ldar x16, [x16]
    subs x16, x10, x16
    b.mi .Lcs_ct_slot
    cmp x16, x15
    b.ge .Lcs_ct_full
.Lcs_ct_slot:
    and x13, x10, x11
    add x13, x12, x13, lsl #4
    ldar x14, [x13]
    cmp x14, x10
    b.lt .Lcs_ct_full
    b.gt .Lcs_ct_contend
    mov x16, x10
    add x17, x10, #1
    casal x16, x17, [x19]
    cmp x16, x10
    b.ne .Lcs_ct_contend
    str x20, [x13, #CH_SLOT_VAL_OFF]
    stlr x17, [x13]
    mov x0, #0
    b .Lcs_ct_ret
.Lcs_ct_full:
    ldr w5, [x19, #CH_YIELD_OFF]
    cmp w22, w5
    b.lo .Lcs_ct_contend
    ldr w0, [sp, #48]
    bl _rush_idle_wait
    str w0, [sp, #48]
    b .Lcs_ct_loop
.Lcs_ct_contend:
    mov w3, w22
    channel_pause
    mov w22, w3
    b .Lcs_ct_loop
.Lcs_ct_closed:
    mov x0, #-1
    b .Lcs_ct_ret
.Lcs_ct_cancelled:
    mov x0, #-2
.Lcs_ct_ret:
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// int64_t _rush_chan_recv_ct(RushChannel *x0, int64_t *x1_out, CancelToken *x2_ct) -> 1=ok, 0=closed/empty, -2=cancelled
.globl _rush_chan_recv_ct
_rush_chan_recv_ct:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    str wzr, [sp, #48]          // waiting rounds
    mov x19, x0
    mov x20, x1
    mov x21, x2
    ldr w22, [x19, #CH_PAUSE_OFF]
.Lcr_ct_loop:
    mov x0, x21
    bl _rush_ct_is_cancelled
    cbnz x0, .Lcr_ct_cancelled
    add x9, x19, #CH_DEQ_OFF
    ldp x11, x12, [x19, #CH_MASK_OFF]
    channel_try_dequeue x20, .Lcr_ct_empty, .Lcr_ct_contend
    mov x0, #1
    b .Lcr_ct_ret
.Lcr_ct_empty:
    add x14, x19, #CH_CLOSED_OFF
    ldar w14, [x14]
    cbz w14, .Lcr_ct_not_closed
    ldar x14, [x19]
    cmp x14, x10
    b.ls .Lcr_ct_none
    b .Lcr_ct_contend
.Lcr_ct_not_closed:
    ldr w5, [x19, #CH_YIELD_OFF]
    cmp w22, w5
    b.lo .Lcr_ct_contend
    ldr w0, [sp, #48]
    bl _rush_idle_wait
    str w0, [sp, #48]
    b .Lcr_ct_loop
.Lcr_ct_contend:
    mov w3, w22
    channel_pause
    mov w22, w3
    b .Lcr_ct_loop
.Lcr_ct_none:
    mov x0, #0
    b .Lcr_ct_ret
.Lcr_ct_cancelled:
    mov x0, #-2
.Lcr_ct_ret:
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret

// void _rush_chan_free(RushChannel *x0)
.globl _rush_chan_free
_rush_chan_free:
    cbz x0, .Lcf_ret
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x0
    ldr x0, [x19, #CH_SLOTS_OFF]
    bl _free
    mov x0, x19
    bl _free
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
.Lcf_ret:
    ret
