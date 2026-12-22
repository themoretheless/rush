// ---------------- RushMutex: [0..63]=pthread_mutex_t, [64]=uint64_t val ----------------

// void *_rush_mutex_alloc(uint64_t x0_val)
.globl _rush_mutex_alloc
_rush_mutex_alloc:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0                 // initial val
    mov x0, #80
    bl _malloc
    mov x20, x0
    cbz x20, 1f
    str x19, [x20, #64]
    mov x0, x20
    mov x1, #0
    bl _pthread_mutex_init
1:
    mov x0, x20
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// uint64_t _rush_mutex_lock(void *x0_mutex)
.globl _rush_mutex_lock
_rush_mutex_lock:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x0
    bl _pthread_mutex_lock
    ldr x0, [x19, #64]
    ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// void _rush_mutex_unlock(void *x0_mutex, uint64_t x1_val)
.globl _rush_mutex_unlock
_rush_mutex_unlock:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x1, [x0, #64]
    bl _pthread_mutex_unlock
    ldp x29, x30, [sp], #32
    ret
