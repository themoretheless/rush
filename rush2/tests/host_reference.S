// Rush 1 called these functions with x19 identifying a worker. Preserve
// the native caller's x19 and supply the flag only around the guest call.
.text
.p2align 2
.macro REF
.globl _rk_$0
_rk_$0:
    stp x29, x30, [sp, #-96]!
    mov x29, sp
    str x19, [sp, #16]
    stp x0, x1, [sp, #32]
    stp x2, x3, [sp, #48]
    stp x4, x5, [sp, #64]
    stp x6, x7, [sp, #80]
    bl _pthread_main_np
    cmp w0, #1
    cset x19, ne
    ldp x0, x1, [sp, #32]
    ldp x2, x3, [sp, #48]
    ldp x4, x5, [sp, #64]
    ldp x6, x7, [sp, #80]
    bl _rush_$0
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #96
    ret
.endm
REF mtl_destroy
REF io_mtl_open
REF io_mtl_close
REF io_mtl_name
REF io_mtl_error
REF io_mtl_info
REF io_mtl_buffer
REF io_mtl_upload
REF io_mtl_read
REF io_mtl_compile
REF io_mtl_run
REF io_mtl_dispatch_async
REF io_mtl_wait
REF io_mtl_view_i64
REF io_mtl_view_f64
REF io_mtl_view_u8
REF ort_destroy
REF io_ort_open
REF io_ort_name
REF io_ort_close
REF io_ort_run
