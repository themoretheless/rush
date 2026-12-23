// The routines of a launcher that do not depend on the maker of the GPU, see gpu_shared.inc

TEXTS
Lwhy_fork: .asciz "the GPU cannot be used in a copy of a process that has used it"
Lwhy_off: .asciz "the GPU is switched off for this program"
Lbad_blob: .asciz GPU_BLOB_TEXT
Lbad_memory: .asciz "the GPU: there is no memory left for a launch"
Lbad_level: .asciz "the GPU: the environment of a launch does not fit to its kernel"
Lbad_axis: .asciz "the GPU: a loop with 2^31 or more rounds; divide it into two loops"
Lbad_reach: .asciz "the GPU: a captured piece of memory is longer than its block"
Lbad_many: .asciz "the GPU: a kernel uses too many pieces of memory outside of regions; put them into one list"
Lbad_text: .asciz "the GPU: the compiler of the system refuses the text of a kernel: %s"
Lbad_function: .asciz "the text of the kernel has no function with its name"
Lbad_tasks: .asciz "the GPU: too many tasks have launched kernels and did not wait"
Lbad_broken: .asciz "the GPU stopped a kernel: %s"
Lbad_unknown: .asciz "no reason was given; another program may have stopped the GPU"
Lbad_check: .asciz "a check failed in a kernel"
Lbad_stopped: .asciz "the task was asked to end while its kernel ran"

// ---- kernels ---------------------------------------------------------------------------------------------
// x0 = text: the task fails with it. No lock is held
LOCAL Lraise
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x0, [sp, #16]
    bl _strlen
    mov x1, x0
    ldr x0, [sp, #16]
    bl _rt_panic
    brk #1

// rt_gpu_kernel(blob, bytes) -> handle. The same blob has the same handle wherever it lies; what is needed of it is copied, so
// its memory may go. The compiler of the system works at the first launch. The task fails when there is no GPU
FUNC rt_gpu_kernel
    PROBE_DEEP
    ENTER_10
    sub sp, sp, #48                     // the hash; address and bytes of the block with the sites
    mov x20, x0
    mov x21, x1
    bl _rt_gpu_open
    cbnz w0, 91f
    ADDRESS x19, _rt__gpu
    cmp x21, #BLOB_ROWS + LEVEL_BYTES
    b.lo 92f
    ldp x9, x10, [x20]                  // magic, size
    movz x11, #0x7552                   // RushGPU1
    movk x11, #0x6873, lsl #16
    movk x11, #0x5047, lsl #32
    movk x11, #0x3155, lsl #48
    cmp x9, x11
    ccmp x10, x21, #0, eq
    b.ne 92f
    ldp w9, w22, [x20, #BLOB_TARGET]
    cmp w9, #GPU_TARGET
    b.ne 92f
    sub w9, w22, #1
    cmp w9, #LEVELS_MAX
    b.hs 92f
    sub x9, x21, #1
    ldrb w9, [x20, x9]
    cbnz w9, 92f                        // so every text in it has an end
    mov x0, x20
    mov x1, x21
    mov x2, sp
    bl Lkey
    ldp x23, x24, [sp]                  // the key
    LOCK_GPU
    bl Lkernel_find
    mov x25, x0
    UNLOCK_GPU
    cbnz x25, 9f
    // The block that tells where in the source the checks are: does all of it lie in the blob?
    ldp w0, w1, [x20, #BLOB_INFO]
    mov x2, #0
    bl Linside
    cmp w1, #INFO_STRINGS + 8
    b.lo 92f
    tst w0, #7
    b.ne 92f
    add x9, x20, x0
    mov w10, w1
    stp x9, x10, [sp, #32]
    ldp w11, w12, [x9, #INFO_STRINGS]
    add x11, x11, x12
    cmp x11, x10
    b.hi 92f
    ldp w11, w12, [x9, #INFO_FILES]
    add x11, x12, x11, lsl #2
    cmp x11, x10
    b.hi 92f
    // How much memory do the programs and the sites need? And do they lie in the blob?
    mov x27, #0
    mov x28, #0
    add x26, x20, #BLOB_ROWS
    mov x9, #LEVEL_BYTES
    madd x25, x22, x9, x26              // end of the levels
    ldr x0, [x20, #BLOB_NAME]
    mov x1, #1
    mov x2, #0
    bl Linside
1:  ldp x0, x1, [x26, #BLOB_TEXT]
    mov x2, #0
    bl Linside
    ldp x0, x1, [x26, #BLOB_PROGRAM]
    mov x2, #4
    bl Linside
    add x27, x27, x1, lsl #4
    ldp x0, x1, [x26, #BLOB_SITES]
    mov x2, #2
    bl Linside
    add x28, x28, x1, lsl #2
    add x9, x20, x0
    ldp x10, x11, [sp, #32]
11: cbz x1, 12f
    ldr w12, [x9], #4                   // the row of a check: it knows where in the block it stands
    add x13, x12, #32
    cmp x13, x11
    b.hi 92f
    tst w12, #7
    b.ne 92f
    add x13, x10, x12
    ldr w13, [x13, #SITE_BLOCK]
    cmp w13, w12
    b.ne 92f
    sub x1, x1, #1
    b 11b
12: add x26, x26, #LEVEL_BYTES
    cmp x26, x25
    b.lo 1b
    ldr x11, [sp, #40]
    add x11, x11, #7
    and x11, x11, #-8
    add x0, x27, x11
    add x0, x0, x28
    add x0, x0, #KERNEL_DATA
    bl _malloc
    cbz x0, 93f
    mov x25, x0
    stp x23, x24, [x25, #KERNEL_KEY]
    str x22, [x25, #KERNEL_LEVELS]
    add x9, x25, #KERNEL_DATA           // place of the next program; the block; place of the next table of checks
    add x0, x9, x27
    str x0, [x25, #KERNEL_INFO]
    mov x27, x9
    ldp x1, x2, [sp, #32]
    add x28, x2, #7
    and x28, x28, #-8
    add x28, x0, x28
    bl _memcpy
    mov x24, #0                         // level
2:  mov x9, #LEVEL_BYTES
    mul x9, x24, x9
    add x26, x20, x9                    // its row in the blob, in the record
    add x26, x26, #BLOB_ROWS
    add x23, x25, x9
    add x23, x23, #KERNEL_ROWS
    ldp x9, x10, [x26, #BLOB_PROGRAM]
    stp x27, x10, [x23, #LEVEL_PROGRAM]
    mov x0, x27
    add x1, x20, x9
    lsl x2, x10, #4
    add x27, x27, x2
    bl _memcpy
    ldp x9, x10, [x26, #BLOB_SITES]
    stp x28, x10, [x23, #LEVEL_SITES]
    mov x0, x28
    add x1, x20, x9
    lsl x2, x10, #2
    add x28, x28, x2
    bl _memcpy
    ldp x0, x1, [x26, #BLOB_TEXT]
    add x0, x20, x0
    ldr x2, [x20, #BLOB_NAME]
    add x2, x20, x2
    bl Lpipe
    str x0, [x23, #LEVEL_PIPE]
    cbz x0, 93f
    add x24, x24, #1
    cmp x24, x22
    b.lo 2b
    ldp x23, x24, [x25, #KERNEL_KEY]
    LOCK_GPU
    bl Lkernel_find                     // another thread may have been faster; then ours is only not used
    cbnz x0, 3f
    ldr x9, [x19, #GPU_KERNELS]
    str x9, [x25, #KERNEL_NEXT]
    str x25, [x19, #GPU_KERNELS]
    mov x0, x25
3:  mov x25, x0
    UNLOCK_GPU
9:  mov x0, x25
    mov sp, x29
    LEAVE_10
    ret
91: bl _rt_gpu_why
    b 99f
92: ADDRESS x0, Lbad_blob
    b 99f
93: ADDRESS x0, Lbad_memory
99: bl Lraise
    // Do x1 pieces of 2^x2 bytes from the place x0 on lie in the blob of x21 bytes? If not, the kernel is refused
Linside:
    subs x3, x21, x0                    // room
    b.lo 92b
    lsr x3, x3, x2
    cmp x1, x3
    b.hi 92b
    ret

// x23, x24 = key, x19 = state, the lock is held -> x0 = kernel or 0
LOCAL Lkernel_find
    ldr x0, [x19, #GPU_KERNELS]
1:  cbz x0, 2f
    ldp x9, x10, [x0, #KERNEL_KEY]
    cmp x9, x23
    ccmp x10, x24, #0, eq
    b.eq 2f
    ldr x0, [x0, #KERNEL_NEXT]
    b 1b
2:  ret

// x0 = text, x1 = its bytes without the zero at the end, x2 = name of the function -> x0 = pipeline, 0 = no memory. The same
// function in the same text has one pipeline, whatever kernel it belongs to
LOCAL Lpipe
    ENTER_10
    sub sp, sp, #32
    mov x20, x0
    mov x21, x1
    mov x22, x2
    mov x2, sp
    bl Lkey
    ldp x23, x24, [sp]
    LOCK_GPU
    ldr x25, [x19, #GPU_PIPES]
1:  cbz x25, 3f
    ldp x9, x10, [x25, #PIPE_KEY]
    cmp x9, x23
    ccmp x10, x24, #0, eq
    b.ne 2f
    ldr x0, [x25, #PIPE_NAME]
    mov x1, x22
    bl _strcmp
    cbz w0, 9f
2:  ldr x25, [x25, #PIPE_NEXT]
    b 1b
3:  mov x0, #1
    mov x1, #PIPE_BYTES
    bl _calloc
    mov x25, x0
    cbz x0, 9f
    stp x23, x24, [x25, #PIPE_KEY]
    mov x0, x20
    bl _strdup
    str x0, [x25, #PIPE_TEXT]
    cbz x0, 8f
    mov x0, x22
    bl _strdup
    str x0, [x25, #PIPE_NAME]
    cbz x0, 8f
    ldr x9, [x19, #GPU_PIPES]
    str x9, [x25, #PIPE_NEXT]
    str x25, [x19, #GPU_PIPES]
    b 9f
8:  mov x25, #0
9:  UNLOCK_GPU
    mov x0, x25
    mov sp, x29
    LEAVE_10
    ret

// ---- opening ----------------------------------------------------------------------------------------
// rt_gpu_maker() -> whose texts this launcher takes: 1 = Metal, 2 = CUDA (GPU_METAL and GPU_CUDA in compiler/gpu_blob.r)
FUNC rt_gpu_maker
    mov x0, #GPU_TARGET
    ret

// rt_gpu_open() -> 0 the GPU is ready, 1 = there is none, see rt_gpu_why
FUNC rt_gpu_open
    ADDRESS x9, _rt__gpu
    add x9, x9, #GPU_STATE
    ldar w0, [x9]
    cbz w0, 1f
    sub w0, w0, #1
    ret
1:  PROBE_DEEP
    ENTER_10
    ADDRESS x19, _rt__gpu
    add x0, x19, #GPU_COMPILE
    bl _os_unfair_lock_lock
    ldr w20, [x19, #GPU_STATE]
    cbnz w20, 2f
    bl Lopen
    str x0, [x19, #GPU_WHY]
    cmp x0, #0
    mov w9, #1
    cinc w20, w9, ne
    add x9, x19, #GPU_STATE
    stlr w20, [x9]
2:  add x0, x19, #GPU_COMPILE
    bl _os_unfair_lock_unlock
    sub w0, w20, #1
    LEAVE_10
    ret

// rt_gpu_off(): from now on there is no GPU for this process (rush run --no-gpu). Called before the program begins
FUNC rt_gpu_off
    ADDRESS x9, _rt__gpu
    ADDRESS x10, Lwhy_off
    str x10, [x9, #GPU_WHY]
    add x9, x9, #GPU_STATE
    mov w10, #2
    stlr w10, [x9]
    ret

// rt_gpu_why() -> C string, 0 = there is a GPU or nobody has asked
FUNC rt_gpu_why
    ADDRESS x9, _rt__gpu
    ldr x0, [x9, #GPU_WHY]
    ret

// The copy of a process cannot talk to the GPU: its launches are gone
LOCAL Lforked
    ADDRESS x9, _rt__gpu
    str xzr, [x9, #GPU_PENDING]
    str xzr, [x9, #GPU_FLIGHT]
    str wzr, [x9, #GPU_LOCK]
    str wzr, [x9, #GPU_COMPILE]
    str wzr, [x9, #GPU_OWES]
    ADDRESS x10, Lwhy_fork
    str x10, [x9, #GPU_WHY]
    mov w10, #2
    str w10, [x9, #GPU_STATE]
    ret

// rt_gpu_name(out, room) -> bytes of the name, at most `room` were written; 0 = there is no GPU
FUNC rt_gpu_name
    PROBE
    ENTER_6
    mov x20, x0
    mov x21, x1
    bl _rt_gpu_open
    mov w9, w0
    mov x0, #0
    cbnz w9, 9f
    ADDRESS x19, _rt__gpu
    add x0, x19, #GPU_NAME
    bl _strlen
    mov x22, x0
    cmp x0, x21
    csel x2, x0, x21, lt
    add x1, x19, #GPU_NAME
    mov x0, x20
    bl _memcpy
    mov x0, x22
9:  LEAVE_6
    ret

// ---- a launch --------------------------------------------------------------------------------------------
// The task that runs, or the thread outside of tasks -> x0
LOCAL Ltask
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _rt__thread
    ldr x9, [x0, #THREAD_TASK]
    cmp x9, #0
    csel x0, x9, x0, ne
    ldp x29, x30, [sp], #16
    ret

// rt_gpu_launch(kernel, environment, bytes, rows, number of rows, nx, ny, nz): puts nx * ny * nz rounds behind the launches
// that are pending, and returns. A row says where an address stands in the environment, how many bytes lie behind it, and
// whether the kernel reads them (1), writes them (2), overwrites all of them (4). What goes wrong here ends the task; how the
// rounds end, rt_gpu_wait says
FUNC rt_gpu_launch
    PROBE_DEEP
    ENTER_10
    sub sp, sp, #CTX_BYTES
    mov x20, sp
    stp x0, x1, [x20, #CTX_KERNEL]
    stp x2, x3, [x20, #CTX_ENV_BYTES]
    str x4, [x20, #CTX_NROWS]
    stp x5, x6, [x20, #CTX_NX]
    str x7, [x20, #CTX_NZ]
    stp xzr, xzr, [x20, #CTX_X]
    str xzr, [x20, #CTX_Z]
    str xzr, [x20, #CTX_LAST]
    cmp x5, #1
    ccmp x6, #1, #8, ge
    ccmp x7, #1, #8, ge
    b.lt 9f                             // nothing to do
    orr x9, x5, x6
    orr x9, x9, x7
    lsr x9, x9, #31
    cbnz x9, 93f
    cmp x2, #ENV_MAX
    b.hi 92f
    ADDRESS x19, _rt__gpu
    ldr w9, [x19, #GPU_STATE]
    cmp w9, #1
    b.ne 94f                            // the kernel was made before this process was copied
    bl Ltask
    str x0, [x20, #CTX_TASK]
    LOCK_GPU
    bl Llevel
    cbz x0, 91f
    str x0, [x20, #CTX_LEVEL]
    ldr x0, [x0, #LEVEL_PIPE]
    str x0, [x20, #CTX_PIPE]
    add x9, x0, #PIPE_OBJECT
    ldar x9, [x9]
    cbnz x9, 3f
    UNLOCK_GPU
    ldr x0, [x20, #CTX_PIPE]
    mov x1, #0
    bl Lcompile
    LOCK_GPU
3:  ldp x9, x10, [x19, #GPU_LAUNCHES]
    add x9, x9, #1
    ldp x11, x12, [x20, #CTX_NX]
    mul x11, x11, x12
    ldr x12, [x20, #CTX_NZ]
    madd x10, x11, x12, x10
    stp x9, x10, [x19, #GPU_LAUNCHES]
    bl Lparts
    UNLOCK_GPU
9:  mov sp, x29
    LEAVE_10
    ret
91: UNLOCK_GPU
92: ADDRESS x0, Lbad_level
    bl Lraise
93: ADDRESS x0, Lbad_axis
    bl Lraise
94: bl _rt_gpu_why
    bl Lraise

// rt_gpu_plan(kernel, environment, bytes, nx, ny, nz, out) -> which text a launch with these numbers takes: 0 = the one with the
// most assumptions, -1 = none. out, 3 words: operations of a round at most, 1 = that is only a guess, 1 = launches of
// this task are pending
FUNC rt_gpu_plan
    PROBE
    ENTER_6
    sub sp, sp, #CTX_BYTES
    mov x20, sp
    mov x21, x6
    stp x0, x1, [x20, #CTX_KERNEL]
    str x2, [x20, #CTX_ENV_BYTES]
    stp x3, x4, [x20, #CTX_NX]
    str x5, [x20, #CTX_NZ]
    ADDRESS x19, _rt__gpu
    bl Ltask
    mov x23, x0
    LOCK_GPU
    bl Llevel
    mov x22, x0
    mov x0, x23
    bl Lowe_find
    cmp x0, #0
    cset x23, ne
    UNLOCK_GPU
    ldr d0, [x20, #CTX_COST]
    fcvtzs x9, d0
    ldr x10, [x20, #CTX_OPEN]
    stp x9, x10, [x21]
    str x23, [x21, #16]
    mov x0, #-1
    cbz x22, 1f
    ldr x9, [x20, #CTX_KERNEL]
    add x9, x9, #KERNEL_ROWS
    sub x9, x22, x9
    mov x10, #LEVEL_BYTES
    udiv x0, x9, x10
1:  mov sp, x29
    LEAVE_6
    ret

// rt_gpu_ready(kernel, environment, bytes, nx, ny, nz) -> 1 when the text a launch with these numbers takes is compiled, 0 = the
// compiler of the system refuses it or breaks down. That happens with texts that are right, too
FUNC rt_gpu_ready
    PROBE
    ENTER_6
    sub sp, sp, #CTX_BYTES
    mov x20, sp
    stp x0, x1, [x20, #CTX_KERNEL]
    str x2, [x20, #CTX_ENV_BYTES]
    stp x3, x4, [x20, #CTX_NX]
    str x5, [x20, #CTX_NZ]
    ADDRESS x19, _rt__gpu
    LOCK_GPU
    bl Llevel
    mov x21, x0
    UNLOCK_GPU
    mov x0, #0
    cbz x21, 1f
    ldr x0, [x21, #LEVEL_PIPE]
    mov x1, #1
    bl Lcompile
1:  mov sp, x29
    LEAVE_6
    ret

// rt_gpu_worth(kernel, environment, bytes, nx, ny, nz) -> 1 when a loop with these numbers belongs to the GPU, 0 = the
// threads of the processor are as fast. Counted, not measured
FUNC rt_gpu_worth
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    cmp x3, #1
    ccmp x4, #1, #8, ge
    ccmp x5, #1, #8, ge
    b.lt 8f
    orr x9, x3, x4
    orr x9, x9, x5
    lsr x9, x9, #31
    cbnz x9, 8f                         // too long for an axis of the GPU
    mul x9, x3, x4
    ucvtf d0, x9
    ucvtf d1, x5
    fmul d0, d0, d1
    str d0, [sp, #16]                   // rounds
    add x6, sp, #24
    bl _rt_gpu_plan
    tbnz x0, #63, 8f
    ldr d0, [sp, #16]
    ldp x9, x10, [sp, #24]
    ldr x10, [sp, #40]
    ucvtf d1, x9
    fmul d0, d0, d1                     // operations of the loop
    ADDRESS x9, l_gpu_numbers
    ldr d1, [x9, #NUMBER_WORTH]
    ldr d2, [x9, #NUMBER_WORTH_PENDING]
    cmp x10, #0
    fcsel d1, d1, d2, eq
    fcmp d0, d1
    cset w0, ge
    b 9f
8:  mov x0, #0
9:  ldp x29, x30, [sp], #64
    ret

// rt_gpu_loop(record, environment, bytes, rows, number of rows, nx, ny, nz) -> 1 launched, 0 = the processor shall run the
// loop: there is no GPU, or the loop is too small for it. All a loop needs in one call. record, 4 words of writable
// data: 0 (the handle, later), address of the blob, its bytes, 1 = always on the GPU, whatever its size is
FUNC rt_gpu_loop
    PROBE
    ENTER_10
    mov x19, x0
    mov x20, x1
    stp x2, x3, [sp, #-32]!
    str x4, [sp, #16]
    mov x21, x5
    mov x22, x6
    mov x23, x7
    bl _rt_gpu_open                     // also later: it may have been lost
    cbnz x0, 7f
    ldar x24, [x19]
    cbnz x24, 2f
    ldp x0, x1, [x19, #8]
    bl _rt_gpu_kernel
    mov x24, x0
    stlr x24, [x19]
2:  ldr x9, [x19, #24]
    cbnz x9, 3f
    mov x0, x24
    mov x1, x20
    ldr x2, [sp]
    mov x3, x21
    mov x4, x22
    mov x5, x23
    bl _rt_gpu_worth
    cbz x0, 9f
    mov x0, x24
    mov x1, x20
    ldr x2, [sp]
    mov x3, x21
    mov x4, x22
    mov x5, x23
    bl _rt_gpu_ready
    cbz x0, 9f
3:  mov x0, x24
    mov x1, x20
    ldp x2, x3, [sp]
    ldr x4, [sp, #16]
    mov x5, x21
    mov x6, x22
    mov x7, x23
    bl _rt_gpu_launch
    mov x0, #1
9:  mov sp, x29
    LEAVE_10
    ret
7:  ldr x9, [x19, #24]
    cbnz x9, 8f
    mov x0, #0
    b 9b
8:  bl _rt_gpu_why
    bl Lraise

// The first level whose conditions hold for the numbers of x20; the lock is held -> x0 = its row in the kernel, 0 = none.
// Fills CTX_COST and CTX_OPEN
LOCAL Llevel
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x21, x22, [sp, #16]
    ldr x9, [x20, #CTX_KERNEL]
    ldr x21, [x9, #KERNEL_LEVELS]
    add x22, x9, #KERNEL_ROWS
1:  mov x9, #GUESS_OPS
    ucvtf d0, x9
    str d0, [x20, #CTX_COST]
    mov x9, #1
    str x9, [x20, #CTX_OPEN]
    ldp x0, x1, [x22, #LEVEL_PROGRAM]
    bl Lholds
    cbnz w0, 2f
    add x22, x22, #LEVEL_BYTES
    subs x21, x21, #1
    b.ne 1b
    mov x22, #0
2:  mov x0, x22
    ldp x21, x22, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// The program of a level: x0 = rows, x1 = their number, x20 = launch, the lock is held -> w0 = 1 when all conditions hold.
// Meaning of the rows: gpu_rows_hold in compiler/gpu_range.r
LOCAL Lholds
    ADDRESS x2, _rt__gpu_values
    ldp x4, x5, [x20, #CTX_ENV]
    adr x6, Lrow_table
    mov x3, #0
    cmp x1, #VALUES_MAX
    b.hi Lrow_no
Lrow_next:
    cmp x3, x1
    b.hs Lrow_yes
    ldrh w7, [x0]                       // operation, a, b, x
    ldrh w8, [x0, #2]
    ldrh w9, [x0, #4]
    ldr x10, [x0, #8]
    add x0, x0, #16
    sub w7, w7, #1
    cmp w7, #15
    b.hi Lrow_no
    cmp w7, #3
    b.lo 1f
    cmp x8, x3                          // operands are earlier rows
    ccmp x9, x3, #2, lo
    b.hs Lrow_no
    ldr x8, [x2, x8, lsl #3]
    ldr x9, [x2, x9, lsl #3]
1:  ldrsw x11, [x6, x7, lsl #2]
    add x11, x6, x11
    br x11
Lrow_table:
    .long Lrow_const - Lrow_table, Lrow_size - Lrow_table, Lrow_env - Lrow_table, Lrow_add - Lrow_table
    .long Lrow_sub - Lrow_table, Lrow_mul - Lrow_table, Lrow_div - Lrow_table, Lrow_sar - Lrow_table
    .long Lrow_min - Lrow_table, Lrow_max - Lrow_table, Lrow_below - Lrow_table, Lrow_above - Lrow_table
    .long Lrow_le - Lrow_table, Lrow_lt - Lrow_table, Lrow_no - Lrow_table, Lrow_cost - Lrow_table
Lrow_const:
    mov x12, x10
    b Lrow_store
Lrow_size:
    cmp x10, #2
    b.hi Lrow_no
    add x11, x20, #CTX_NX
    ldr x12, [x11, x10, lsl #3]
    b Lrow_store
Lrow_env:
    ubfx w11, w8, #1, #2                // log2 of the bytes; bit 0 says that there is a sign
    mov x13, #1
    lsl x13, x13, x11
    adds x14, x10, x13
    b.cs Lrow_no
    cmp x14, x5
    b.hi Lrow_no
    add x14, x4, x10
    cmp w11, #1
    b.hi 2f
    b.eq 1f
    ldrb w12, [x14]
    b 3f
1:  ldrh w12, [x14]
    b 3f
2:  cmp w11, #3
    b.eq 4f
    ldr w12, [x14]
3:  tbz w8, #0, Lrow_store
    lsl w13, w13, #3                    // bits
    neg w13, w13
    lsl x12, x12, x13                   // a shift counts modulo 64
    asr x12, x12, x13
    b Lrow_store
4:  ldr x12, [x14]
    b Lrow_store
Lrow_add:
    adds x12, x8, x9
    b.vs Lrow_no
    b Lrow_store
Lrow_sub:
    subs x12, x8, x9
    b.vs Lrow_no
    b Lrow_store
Lrow_mul:
    mul x12, x8, x9
    smulh x11, x8, x9
    cmp x11, x12, asr #63
    b.ne Lrow_no
    b Lrow_store
Lrow_div:
    cmp x9, #1
    b.lt Lrow_no
    sdiv x12, x8, x9
    b Lrow_store
Lrow_sar:
    asr x12, x8, x10
    b Lrow_store
Lrow_min:
    cmp x8, x9
    csel x12, x8, x9, le
    b Lrow_store
Lrow_max:
    cmp x8, x9
    csel x12, x8, x9, ge
    b Lrow_store
Lrow_below:
    cmp x8, x9
    cset x11, eq
    sub x12, x8, x11
    b Lrow_store
Lrow_above:
    cmp x8, x9
    cinc x12, x8, eq
    b Lrow_store
Lrow_le:
    cmp x8, x9
    b.gt Lrow_no
    mov x12, x10
    b Lrow_store
Lrow_lt:
    cmp x8, x9
    b.ge Lrow_no
    mov x12, x10
    b Lrow_store
Lrow_cost:
    cmp x8, #1
    csinc x12, x8, xzr, ge              // at least 1
    scvtf d0, x12
    str d0, [x20, #CTX_COST]
    str x10, [x20, #CTX_OPEN]
Lrow_store:
    str x12, [x2, x3, lsl #3]
    add x3, x3, #1
    b Lrow_next
Lrow_yes:
    mov w0, #1
    ret
Lrow_no:
    mov w0, #0
    ret

// ---- parts -----------------------------------------------------------------------------------------------
// x20 = launch, x19 = state, the lock is held: all rounds, cut where they are too many or would take too long
LOCAL Lparts
    ENTER_6
    // How long a round of a kernel with open loops takes depends on its numbers: what an earlier launch has cost may be wrong by a factor of a
    // hundred. A launch that is not short even so measures again with its first part
    ldr x9, [x20, #CTX_OPEN]
    cbz x9, 1f
    ldr x9, [x20, #CTX_PIPE]
    ldr d0, [x9, #PIPE_PRICE]
    ldr d1, [x20, #CTX_COST]
    fmul d0, d0, d1
    ldp x10, x11, [x20, #CTX_NX]
    ldr x12, [x20, #CTX_NZ]
    mul x10, x10, x11
    ucvtf d1, x10
    ucvtf d2, x12
    fmul d0, d0, d1
    fmul d0, d0, d2                     // ns
    ADDRESS x11, l_gpu_numbers
    ldr d1, [x11, #NUMBER_PART_OPEN]
    fmov d2, #0.25
    fmul d1, d1, d2
    fcmp d0, d1
    b.lt 1f
    str xzr, [x9, #PIPE_PRICE]
1:  bl Lpart_limit
    bl Lpart_size
    bl Lpart_fit
    cbnz w0, 8f
    // A part has a batch of its own. Without a price it has to end before the next one is cut; else two are on their way
    bl Lsend
    bl Lpart
    bl Lsend
    ldr x21, [x19, #GPU_TICKET]
    ldr x0, [x20, #CTX_LAST]
    str x21, [x20, #CTX_LAST]
    ldr x9, [x20, #CTX_PIPE]
    ldr x9, [x9, #PIPE_PRICE]
    cmp x9, #0
    csel x0, x0, x21, ne
    cbz x0, 2f
    bl Lwait_locked
    bl Lprice_wait
2:  bl Lpart_next
    cbz w0, 9f
    // After a failed check, or when somebody wants the task to end, the rest is not launched
    ldr x0, [x20, #CTX_TASK]
    bl Lowe_find
    cbz x0, 1b
    ldr w9, [x0, #OWE_STATUS]
    cbnz w9, 9f
    mov x22, x0
    bl _rt_cancelled
    cbz x0, 1b
    mov w9, #STATUS_STOPPED
    str w9, [x22, #OWE_STATUS]
    b 9f
8:  bl Lpart
    // Enough work for the GPU to begin?
    ldr x9, [x19, #GPU_FLIGHT]
    cbz x9, 9f
    ldr w10, [x9, #FLIGHT_COUNT]
    cmp w10, #BATCH_LAUNCHES
    b.hs 81f
    ldr d0, [x9, #FLIGHT_NS]
    ADDRESS x10, l_gpu_numbers
    ldr d1, [x10, #NUMBER_EAGER]
    fcmp d0, d1
    b.lt 9f
81: bl Lsend
9:  LEAVE_6
    ret

// x20 = launch -> x0 = most rounds of its next part
LOCAL Lpart_limit
    movn x0, #1
    and x0, x0, #0xFFFFFFFF             // 2^32 - 2: the number of a round has 32 bits, and all ones is no round
    ldr w9, [x19, #GPU_OLD]
    cbz w9, 1f
    mov x0, #0xFFFFFF                   // 24 bits, the same
1:  ADDRESS x11, l_gpu_numbers
    ADDRESS x12, _rt__gpu + GPU_FILL
    ldr x9, [x20, #CTX_PIPE]
    ldr d0, [x9, #PIPE_PRICE]
    ldr x10, [x20, #CTX_OPEN]
    fcmp d0, #0.0
    b.eq 2f
    ldr d1, [x11, #NUMBER_PART]
    cbz x10, 3f
    ldr d1, [x11, #NUMBER_PART_OPEN]
    b 3f
2:  ldr d0, [x11, #NUMBER_PRICE]
    ldr d1, [x11, #NUMBER_PART_FIRST]
    cbz x10, 3f
    ldr x0, [x12]
3:  ldr d2, [x20, #CTX_COST]
    fmul d0, d0, d2                     // ns for a round
    fdiv d1, d1, d0
    fcvtzu x9, d1                       // too large becomes the largest number
    ldr x10, [x12]
    cmp x9, x10
    csel x9, x9, x10, hs
    cmp x9, x0
    csel x0, x9, x0, lo
    ret

// x0 = most rounds, x20 = launch: sizes of its next part: whole planes, else whole rows, else a piece of a row
// -> w0 = 1 when that is all of the launch
LOCAL Lpart_size
    ldp x9, x10, [x20, #CTX_NX]
    ldr x11, [x20, #CTX_NZ]
    ldp x12, x13, [x20, #CTX_X]
    ldr x14, [x20, #CTX_Z]
    mov x1, #1                          // rows, planes
    mov x2, #1
    cbnz x12, 3f                        // in the middle of a row
    cbnz x13, 2f                        // in the middle of a plane
    mul x3, x9, x10                     // below 2^62
    cmp x3, x0
    b.hi 2f
    udiv x2, x0, x3
    sub x3, x11, x14
    cmp x2, x3
    csel x2, x2, x3, lo
    mov x1, x10
    mov x3, x9
    b 4f
2:  cmp x9, x0
    b.hi 3f
    udiv x1, x0, x9
    sub x3, x10, x13
    cmp x1, x3
    csel x1, x1, x3, lo
    mov x3, x9
    b 4f
3:  sub x3, x9, x12
    cmp x3, x0
    csel x3, x3, x0, lo
4:  stp x3, x1, [x20, #CTX_PX]
    str x2, [x20, #CTX_PZ]
    cmp x3, x9
    ccmp x1, x10, #0, eq
    ccmp x2, x11, #0, eq
    cset w0, eq
    mul x9, x3, x1
    mul x9, x9, x2
    str x9, [x20, #CTX_ROUNDS]
    ret

// Goes on behind the part -> w0 = 0 when nothing is left
LOCAL Lpart_next
    ldp x9, x10, [x20, #CTX_NX]
    ldp x11, x12, [x20, #CTX_X]
    ldp x13, x14, [x20, #CTX_PX]
    add x11, x11, x13
    cmp x11, x9
    b.lo 1f
    mov x11, #0
    add x12, x12, x14
    cmp x12, x10
    b.lo 1f
    mov x12, #0
    ldr x13, [x20, #CTX_Z]
    ldr x14, [x20, #CTX_PZ]
    add x13, x13, x14
    str x13, [x20, #CTX_Z]
1:  stp x11, x12, [x20, #CTX_X]
    ldr x13, [x20, #CTX_Z]
    ldr x14, [x20, #CTX_NZ]
    cmp x13, x14
    cset w0, lo
    ret

// x0 = task, the lock is held -> x0 = its row, 0 = it owes nothing
LOCAL Lowe_find
    ADDRESS x9, _rt__gpu_owes
    ldr w10, [x19, #GPU_OWES]
1:  cbz w10, 2f
    ldr x11, [x9, #OWE_TASK]
    cmp x11, x0
    b.eq 3f
    add x9, x9, #OWE_BYTES
    sub w10, w10, #1
    b 1b
2:  mov x9, #0
3:  mov x0, x9
    ret

// x0 = address, x1 = bytes, x20 = launch: the piece of memory that all addresses of the launch which overlap with this one have together
// -> x0 = its start, x1 = its end, x2 = 1 when the kernel writes it, x3 = 1 when what is there now matters: not everything is
// overwritten, or somebody reads it
LOCAL Lunion
    mov x4, x0
    add x5, x0, x1
40: mov x2, #0
    mov x3, #0
    ldp x10, x11, [x20, #CTX_ROWS]
    ldp x12, x16, [x20, #CTX_ENV]
    sub x16, x16, #8
41: cbz x11, 43f
    ldp x13, x14, [x10], #16            // place in the environment, bytes
    ldr x15, [x10], #8
    sub x11, x11, #1
    cbz x14, 41b
    cmp x13, x16
    b.hi 41b                            // a mistake that is told when it is the turn of this row
    ldr x13, [x12, x13]
    add x14, x13, x14
    cmp x13, x5
    ccmp x4, x14, #2, lo
    b.hs 41b
    tst x15, #MODE_WRITTEN + MODE_WHOLE
    csinc x2, x2, xzr, eq
    mov x17, #MODE_READ + MODE_WHOLE
    and x15, x15, x17
    cmp x15, #MODE_WHOLE
    csinc x3, x3, xzr, eq
    cmp x13, x4
    ccmp x14, x5, #2, hs
    b.ls 41b                            // inside
    cmp x13, x4
    csel x4, x13, x4, lo
    cmp x14, x5
    csel x5, x14, x5, hi
    b 40b
43: mov x0, x4
    mov x1, x5
    ret

// Writes a launch down. x20 = launch, x21 = its batch, x23 = its pipeline, x24 = its record; CTX_COUNTED = the sizes
// in x and y by which the record counts its rounds
LOCAL Lbook
    ENTER_6
    // The row that says what this was
    ldr w9, [x21, #FLIGHT_COUNT]
    add w10, w9, #1
    str w10, [x21, #FLIGHT_COUNT]
    mov w11, #LAUNCH_BYTES
    umaddl x22, w9, w11, x21
    add x22, x22, #FLIGHT_LIST
    ldr x9, [x20, #CTX_TASK]
    ldr x10, [x20, #CTX_KERNEL]
    ldr x10, [x10, #KERNEL_INFO]
    stp x9, x10, [x22, #LAUNCH_TASK]
    ldr x11, [x20, #CTX_LEVEL]
    ldp x9, x10, [x11, #LEVEL_SITES]
    stp x9, x10, [x22, #LAUNCH_SITES]
    ldp x9, x10, [x20, #CTX_COUNTED]
    stp x24, x9, [x22, #LAUNCH_RECORD]
    ldp x11, x12, [x20, #CTX_X]
    stp x10, x11, [x22, #LAUNCH_NY]
    ldr x13, [x20, #CTX_Z]
    stp x12, x13, [x22, #LAUNCH_Y]
    // How much work is it?
    ldr x9, [x20, #CTX_ROUNDS]
    ucvtf d0, x9
    ldr d1, [x20, #CTX_COST]
    fmul d0, d0, d1                     // operations
    ldp d2, d3, [x21, #FLIGHT_OPS]
    fadd d2, d2, d0
    ldr d1, [x23, #PIPE_PRICE]
    fcmp d1, #0.0
    b.ne 4f
    ADDRESS x9, l_gpu_numbers
    ldr d1, [x9, #NUMBER_PRICE]
4:  fmadd d3, d0, d1, d3
    stp d2, d3, [x21, #FLIGHT_OPS]
    // and the task owes a wait
    ldr x0, [x20, #CTX_TASK]
    bl Lowe_find
    cbnz x0, 5f
    ldr w9, [x19, #GPU_OWES]
    add w10, w9, #1
    str w10, [x19, #GPU_OWES]
    ADDRESS x0, _rt__gpu_owes
    mov w11, #OWE_BYTES
    umaddl x0, w9, w11, x0
    ldr x9, [x20, #CTX_TASK]
    str x9, [x0, #OWE_TASK]
    str xzr, [x0, #OWE_COUNT]           // and OWE_STATUS
5:  ldr x9, [x19, #GPU_TICKET]
    add x9, x9, #1                      // the number this batch will get
    str x9, [x0, #OWE_TICKET]
    ldr w9, [x0, #OWE_COUNT]
    add w9, w9, #1
    str w9, [x0, #OWE_COUNT]
    ldr x9, [x19, #GPU_PENDING]
    add x9, x9, #1
    str x9, [x19, #GPU_PENDING]
    LEAVE_6
    ret

// ---- the end ---------------------------------------------------------------------------------------------
// x26 = row of a launch, x0 = row of its task -> w9 = STATUS_CHECK when a check has failed, else 0; then the row of the task says
// which one. Keeps x0
LOCAL Lverdict
    ldr x10, [x26, #LAUNCH_RECORD]
    ldr w11, [x19, #GPU_OLD]
    cbnz w11, 5f
    ldr x11, [x10]
    cmn x11, #1
    b.eq 9f
    lsr x12, x11, #32                   // round
    mov w13, w11                        // number of the check
    ldp x14, x15, [x10, #8]
    bfi x14, x15, #32, #32              // the low halves of both words
    ldp x15, x16, [x10, #24]
    bfi x15, x16, #32, #32
    b 6f
    // 20 words with 24 bits of the round and one byte each
5:  ldr w11, [x10]
    cmn w11, #1
    b.eq 9f
    lsr w12, w11, #8
    mov x13, #0
    mov x14, #0
    mov x15, #0
    mov x17, #0
51: ldrb w16, [x10]
    lsl x16, x16, x17
    orr x13, x13, x16
    ldrb w16, [x10, #16]
    lsl x16, x16, x17
    orr x14, x14, x16
    ldrb w16, [x10, #32]
    lsl x16, x16, x17
    orr x14, x14, x16, lsl #32
    ldrb w16, [x10, #48]
    lsl x16, x16, x17
    orr x15, x15, x16
    ldrb w16, [x10, #64]
    lsl x16, x16, x17
    orr x15, x15, x16, lsl #32
    add x10, x10, #4
    add x17, x17, #8
    cmp x17, #32
    b.lo 51b
6:  ldp x9, x11, [x26, #LAUNCH_SITES]
    cmp x13, x11
    b.hs 7f
    ldr w9, [x9, x13, lsl #2]           // where its row is
    ldr x11, [x26, #LAUNCH_INFO]
    add x11, x11, w9, uxtw
7:  csel x11, x11, xzr, lo
    stp x11, x13, [x0, #OWE_SITE]
    stp x14, x15, [x0, #OWE_LEFT]
    ldp x9, x10, [x26, #LAUNCH_NX]
    udiv x11, x12, x9
    msub x13, x11, x9, x12              // x
    udiv x14, x11, x10
    msub x15, x14, x10, x11             // y
    ldp x9, x10, [x26, #LAUNCH_X]
    ldr x11, [x26, #LAUNCH_Z]
    add x13, x13, x9
    add x15, x15, x10
    add x14, x14, x11
    stp x13, x15, [x0, #OWE_X]
    str x14, [x0, #OWE_Z]
    mov w9, #STATUS_CHECK
    ret
9:  mov w9, #0
    ret

// Waits for a ticket and settles what has ended. x0 = ticket, x19 = state; the lock is held, but not while this waits
LOCAL Lwait_locked
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x20, [sp, #16]
    mov x20, x0
    ldr x9, [x19, #GPU_DONE]
    cmp x9, x20
    b.hs 1f
    UNLOCK_GPU
    mov x0, x20
    bl Lwait
    LOCK_GPU
    bl Lsettle
1:  ldr x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// rt_gpu_status(out) -> how the launches of this task have ended: 0 = well, 1 = a check has failed, 2 = the GPU did not finish,
// 3 = the task shall end and the rest of a launch did not run. Waits for all of them and forgets them. out, 7 words for 1:
// row that tells the place of the check in the source or 0, both operands, x, y, z of the round, number of the check in the
// kernel. It is the first launch in the order of the program, and its round with the lowest number
FUNC rt_gpu_status
    ADDRESS x9, _rt__gpu
    ldr x9, [x9, #GPU_PENDING]
    cbnz x9, 1f
    mov x0, #0
    ret
1:  PROBE_DEEP
    ENTER_10
    mov x20, x0
    ADDRESS x19, _rt__gpu
    bl Ltask
    mov x21, x0
    LOCK_GPU
2:  mov x0, x21
    bl Lowe_find
    cbz x0, 8f
    mov x22, x0
    ldr x23, [x22, #OWE_TICKET]
    ldr x9, [x19, #GPU_TICKET]
    cmp x23, x9
    b.ls 3f
    bl Lsend
3:  ldr x9, [x19, #GPU_DONE]
    cmp x23, x9
    b.ls 4f
    mov x0, x23
    bl Lwait_locked
    b 2b                                // rows may have moved
4:  ldr w24, [x22, #OWE_STATUS]
    ldp x25, x26, [x22, #OWE_SITE]
    ldp x9, x10, [x22, #OWE_LEFT]
    stp x9, x10, [x20, #8]
    ldp x9, x10, [x22, #OWE_X]
    ldr x11, [x22, #OWE_Z]
    stp x9, x10, [x20, #24]
    stp x11, x26, [x20, #40]
    str x25, [x20]
    ldr w9, [x22, #OWE_COUNT]
    ldr x10, [x19, #GPU_PENDING]
    sub x10, x10, x9
    str x10, [x19, #GPU_PENDING]
    ldr w9, [x19, #GPU_OWES]            // the last row takes the place of this one
    sub w9, w9, #1
    str w9, [x19, #GPU_OWES]
    ADDRESS x10, _rt__gpu_owes
    mov w11, #OWE_BYTES
    umaddl x1, w9, w11, x10
    mov x0, x22
    mov x2, #OWE_BYTES
    bl _memmove
    mov x0, x21
    bl Lforget
    UNLOCK_GPU
5:  mov w0, w24
    LEAVE_10
    ret
8:  UNLOCK_GPU
    mov w24, #0
    b 5b

// rt_gpu_wait(): waits for the launches of this task. When a check has failed in one of them, the task fails as if it had
// failed here
FUNC rt_gpu_wait
    ADDRESS x9, _rt__gpu
    ldr x9, [x9, #GPU_PENDING]
    cbnz x9, 1f
    ret
1:  stp x29, x30, [sp, #-80]!
    mov x29, sp
    add x0, sp, #16
    bl _rt_gpu_status
    cbnz x0, 2f
    ldp x29, x30, [sp], #80
    ret
2:  cmp x0, #STATUS_CHECK
    b.ne 3f
    ldp x0, x1, [sp, #16]
    ldr x2, [sp, #32]
    cbz x0, 4f
    ldp x29, x30, [sp], #80
    b _rt_fail
4:  ADDRESS x0, Lbad_check
    bl Lraise
3:  cmp x0, #STATUS_BROKEN
    b.eq 5f
    ADDRESS x0, Lbad_stopped
    bl Lraise
5:  PROBE
    sub sp, sp, #GPU_TEXT_MAX
    mov x20, sp                         // nobody needs the registers any more
    ADDRESS x19, _rt__gpu
    mov x21, #100                       // the reason may come a little later
6:  add x9, x19, #GPU_LOST
    ldar x10, [x9]
    cbnz x10, 7f
    mov x0, #1000
    bl _usleep
    subs x21, x21, #1
    b.ne 6b
    ADDRESS x9, Lbad_unknown
    b 8f
7:  add x9, x19, #GPU_TEXT
8:  str x9, [sp, #-16]!
    mov x0, x20
    mov x1, #GPU_TEXT_MAX
    ADDRESS x2, Lbad_broken
#ifdef __ELF__
    mov x3, x9
#endif
    bl _snprintf
    mov x0, x20
    bl Lraise

// rt_gpu_leave(): the task fails for another reason, the runtime calls this. Its launches use memory that goes now, so this
// waits for them. A check that failed in one of them failed first in the order of the program: the message tells it
FUNC rt_gpu_leave
    ADDRESS x9, _rt__gpu
    ldr x9, [x9, #GPU_PENDING]
    cbnz x9, 1f
    ret
1:  stp x29, x30, [sp, #-80]!
    mov x29, sp
    add x0, sp, #16
    bl _rt_gpu_status
    cmp x0, #STATUS_CHECK
    b.ne 2f
    ldp x0, x1, [sp, #16]
    ldr x2, [sp, #32]
    cbz x0, 2f
    bl _rt__fail_instead
2:  ldp x29, x30, [sp], #80
    ret

// rt_gpu_send(): what is pending begins now. For code that computes something else before it waits
FUNC rt_gpu_send
    ADDRESS x9, _rt__gpu
    ldr x9, [x9, #GPU_FLIGHT]
    cbnz x9, 1f
    ret
1:  PROBE_DEEP
    ENTER_6
    ADDRESS x19, _rt__gpu
    LOCK_GPU
    bl Lsend
    UNLOCK_GPU
    LEAVE_6
    ret
