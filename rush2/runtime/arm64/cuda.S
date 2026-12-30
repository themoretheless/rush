// Launches of kernels on a card of NVIDIA: docs/gpu.md, section 4. The interface is that of gpu.S, and so are the routines in gpu_launch.inc.
//
// The library of the driver is loaded when somebody asks for the GPU; nothing of the toolkit is needed. Kernels come as PTX
// (compiler/ptx.r). Launches go to one stream, in the order of the calls, and the card begins at once. What a batch collects are
// the things that have to happen at its end: failed checks and results come back, then its event tells that it is over.
//
// Three kinds of machines, CUDA_HOW:
//   direct   the card reads the page tables of the processor (Grace, DGX Spark): addresses stay as they are, nothing is copied
//   mapped   the card shares the memory but not the tables (Jetson): a block of the runtime is registered once and has an
//            address there. Nothing is copied
//   copies   the card has memory of its own: each block has a twin there. Exactly the ranges that a launch names are copied,
//            unless the task has them there already (held); what kernels wrote comes back at the end of the batch. When the card
//            is full, twins go that nobody uses; if that is not enough, a block is registered and used through the bus
// Memory outside of blocks, frames and constants, is copied through the memory of the batch on every machine: it may change as
// soon as rt_gpu_launch returns. The exception is what a kernel writes on a direct machine.
//
// The lock is held while something is handed to the driver, never while somebody waits for the card or for its compiler. Results go only
// into memory that the driver knows (registered blocks, its own memory), because a copy into other memory waits by itself.
//
// An error of a kernel breaks the context for good. Then all pending launches count as broken, the context goes back, and from
// then on there is no GPU for this process: loops run on the processor.
#include "rt.inc"

#if defined(__ELF__) || defined(RT_CUDA) // RT_CUDA: tests on macOS with an imitation of the driver

// ---- sizes and limits ------------------------------------------------------------------------------------------------------------
#define FLIGHTS 4
#define BATCH_LAUNCHES 64               // launches in one batch
#define BATCH_COPIES 128                // pieces of memory outside of blocks in one batch
#define FLIGHT_MEMORY 0x100000          // environments, records of failed checks, copies
#define RECORD_ROOM 64                  // of a failed check: 5 words of 64 bits
#define PIECE_LARGE 0x10000             // memory outside of blocks from this size on gets memory of its own
#define RANGES_MAX 512                  // in the tables of ranges
#define PART_ROUNDS 131072              // not measured: a large card holds 2048 threads in each of more than 100 units
#define WAIT_SPIN_NS 20000

#define GPU_TARGET 2
#define GPU_BLOB_TEXT "the GPU: this is no kernel of this compiler for CUDA"
#include "gpu_shared.inc"

// Fields of the state that mean something else here
#define CUDA_DEVICE GPU_DEVICE          // 32 bits
#define CUDA_HOW GPU_LIBRARY            // DIRECT, MAPPED, COPIES
#define CUDA_STREAM GPU_QUEUE
#define CUDA_CONTEXT GPU_EVENT
#define CUDA_TWINS GPU_SET              // newest twin
#define CUDA_GRID_Y GPU_LIBRARY_KEY     // most blocks of threads in y and z
#define CUDA_GRID_Z (GPU_LIBRARY_KEY + 8)
#define CUDA_WAITERS GPU_SET_CHANGED    // 32 bits: threads that sleep in the driver
#define DIRECT 0
#define MAPPED 1
#define COPIES 2

// A batch
#define FLIGHT_STATE 0                  // 0 = free, 1 = open, 2 = on its way
#define FLIGHT_COUNT 4                  // 32 bits each: launches, pieces of other memory
#define FLIGHT_NCOPIES 8
#define FLIGHT_FETCH 12                 // 1 = its memory has something to bring back
#define FLIGHT_USED 20
#define FLIGHT_TICKET 24
#define FLIGHT_BEGIN 32                 // events at its beginning and end
#define FLIGHT_END 40
#define FLIGHT_HOST 72                  // address of its memory here
#define FLIGHT_THERE 80                 // and on the card
#define FLIGHT_PIPE 88                  // the pipeline that was used last
#define FLIGHT_MIXED 96                 // 1 = there were others
#define FLIGHT_OPS 104                  // operations of all launches, a double
#define FLIGHT_NS 112                   // their expected time, a double
#define FLIGHT_LIST 128
#define FLIGHT_COPIES (FLIGHT_LIST + BATCH_LAUNCHES * LAUNCH_BYTES)
#define FLIGHT_BYTES (FLIGHT_COPIES + BATCH_COPIES * COPY_BYTES)

// Memory outside of blocks
#define COPY_HOST 0
#define COPY_SIZE 8
#define COPY_HERE 16                    // its copy here, 0 = the card uses the memory itself
#define COPY_THERE 24
#define COPY_OWN 32                     // 1 = the copy has memory of its own
#define COPY_WRITTEN 40
#define COPY_BYTES 48

// A block of the runtime that has an address on the card
#define TWIN_NEXT 0
#define TWIN_START 8
#define TWIN_SIZE 16
#define TWIN_THERE 24
#define TWIN_KIND 32                    // 32 bits: 0 = memory of the card, 1 = the block itself
#define TWIN_PINNED 36                  // 32 bits: 1 = registered
#define TWIN_TICKET 40                  // of the newest batch that uses it
#define TWIN_BYTES 48

#define RANGE_START 0
#define RANGE_END 8
#define RANGE_TASK 16                   // held: who knows that nobody changed it, 0 = nobody ever will (rt_gpu_keep)
#define RANGE_THERE 16                  // to fetch: address on the card minus address here
#define RANGE_BYTES 24

// The driver needs more of the stack than the C library
.macro PROBE_DEEP
    sub x16, sp, #PAGE_BYTES
    ldrb wzr, [x16]
    .rept 262144 / PAGE_BYTES - 1
    sub x16, x16, #PAGE_BYTES
    ldrb wzr, [x16]
    .endr
.endm

.macro IN_FLIGHT reg, flight, offset
    add \reg, \flight, #(\offset) & 0xFFF000
    add \reg, \reg, #(\offset) & 0xFFF
.endm
.macro NEXT_FLIGHT reg, tmp
    mov \tmp, #FLIGHT_BYTES
    add \reg, \reg, \tmp
.endm

SHARED_ZEROS _rt__gpu_flights, FLIGHTS * FLIGHT_BYTES, 7
ZEROS Lheld, RANGES_MAX * RANGE_BYTES, 4        // ranges the twins hold as they are here
ZEROS Lfetch, RANGES_MAX * RANGE_BYTES, 4       // ranges that kernels of the open batch write
ZEROS Lnheld, 8, 3
ZEROS Lnfetch, 8, 3

// ---- the driver ---------------------------------------------------------------------------------------------------------------------
TEXTS
#ifdef RT_CUDA
Lname_library: .asciz "RUSH_CUDA_LIBRARY"
#endif
Llibrary: .asciz "libcuda.so.1"
Lname_get: .asciz "cuGetProcAddress_v2"
Lwhy_library: .asciz "there is no driver of NVIDIA"
Lwhy_driver: .asciz "the driver of NVIDIA is too old, kernels need version 525 or later"
Lwhy_device: .asciz "the driver of NVIDIA finds no card"
Lwhy_old: .asciz "the card is too old, kernels need the generation of 2020 (sm_80) or later"
Lwhy_objects: .asciz "the driver of NVIDIA gave no context"
Llost_text: .asciz "%s reports error %d"

// \name = its number in the table; the row also has the text
.set Lcalls, 0
.macro CALL name, text
TEXTS
Lcu_\name: .asciz "\text"
CONSTANTS_POINTERS
.quad Lcu_\name
.set CU_\name, Lcalls
.set Lcalls, Lcalls + 8
.endm
// Addresses in a table are filled in when the program is loaded
.macro CONSTANTS_POINTERS
#ifdef __ELF__
.section .data.rel.ro,"aw",@progbits
#else
.section __DATA,__const
#endif
.endm
CONSTANTS_POINTERS
.p2align 3
Lcall_names:
CALL init, "cuInit"
CALL device, "cuDeviceGet"
CALL attribute, "cuDeviceGetAttribute"
CALL name, "cuDeviceGetName"
CALL total, "cuDeviceTotalMem"
CALL retain, "cuDevicePrimaryCtxRetain"
CALL release, "cuDevicePrimaryCtxRelease"
CALL current, "cuCtxSetCurrent"
CALL stream, "cuStreamCreate"
CALL load, "cuModuleLoadDataEx"
CALL function, "cuModuleGetFunction"
CALL about, "cuFuncGetAttribute"
CALL launch, "cuLaunchKernelEx"
CALL alloc, "cuMemAlloc"
CALL free, "cuMemFree"
CALL host_alloc, "cuMemHostAlloc"
CALL host_free, "cuMemFreeHost"
CALL register, "cuMemHostRegister"
CALL unregister, "cuMemHostUnregister"
CALL there, "cuMemHostGetDevicePointer"
CALL in, "cuMemcpyHtoDAsync"
CALL out, "cuMemcpyDtoHAsync"
CALL event, "cuEventCreate"
CALL record, "cuEventRecord"
CALL query, "cuEventQuery"
CALL sync, "cuEventSynchronize"
CALL elapsed, "cuEventElapsedTime"
#define CALLS 27
.if Lcalls != CALLS * 8
.error "CALLS is another number"
.endif
ZEROS Lcall_table, CALLS * 8, 3

// Result in w0. Sets the flags for "no error"
.macro CU name
    ADDRESS x16, Lcall_table
    ldr x16, [x16, #CU_\name]
    blr x16
    cmp w0, #0
.endm
// An error of these calls ends everything
.macro CU_OR_LOST name
    CU \name
    b.eq 7770f
    mov x1, #CU_\name
    bl Llost
7770:
.endm

LOCAL Lopen
    ENTER_10
    sub sp, sp, #32
#ifdef RT_CUDA
    ADDRESS x0, Lname_library
    bl _getenv
    cbnz x0, 1f
#endif
    ADDRESS x0, Llibrary
1:  mov x1, #2                          // RTLD_NOW
    bl _dlopen
    cbz x0, 91f
    ADDRESS x1, Lname_get
    bl _dlsym
    cbz x0, 92f
    mov x21, x0
    ADDRESS x22, Lcall_names
    ADDRESS x23, Lcall_table
    mov w24, #CALLS
2:  ldr x0, [x22], #8
    str xzr, [x23]
    mov x1, x23
    add x23, x23, #8
    mov w2, #12000
    mov x3, #0
    add x4, sp, #8
    blr x21
    cbnz w0, 92f
    ldr x9, [x23, #-8]
    cbz x9, 92f
    subs w24, w24, #1
    b.ne 2b
    mov w0, #0
    CU init
    b.ne 93f
    add x0, x19, #CUDA_DEVICE
    mov w1, #0
    CU device
    b.ne 93f
    mov w0, #75                         // generation: major, minor
    bl Lattribute
    cmp w0, #8
    b.lt 94f
    mov w0, #88                         // reads memory that nobody registered
    bl Lattribute
    mov w21, w0
    mov w0, #100                        // through the page tables of the processor
    bl Lattribute
    mov w22, w0
    mov w0, #18                         // shares the memory
    bl Lattribute
    mov x10, #COPIES
    cbz w0, 3f
    mov x10, #MAPPED
3:  orr w9, w22, w0
    cbz w21, 4f
    cbz w9, 4f
    mov x10, #DIRECT
4:  str x10, [x19, #CUDA_HOW]
    mov w0, #6
    bl Lattribute
    bl Lgrid_limit
    str x0, [x19, #CUDA_GRID_Y]
    mov w0, #7
    bl Lattribute
    bl Lgrid_limit
    str x0, [x19, #CUDA_GRID_Z]
    add x0, x19, #GPU_NAME
    mov w1, #GPU_NAME_MAX
    ldr w2, [x19, #CUDA_DEVICE]
    CU name
    strb wzr, [x19, #GPU_NAME + GPU_NAME_MAX - 1]
    add x0, x19, #CUDA_CONTEXT
    ldr w1, [x19, #CUDA_DEVICE]
    CU retain
    b.ne 95f
    ldr x0, [x19, #CUDA_CONTEXT]
    CU current
    b.ne 95f
    add x0, x19, #CUDA_STREAM
    mov w1, #1                          // does not wait for work outside of it
    CU stream
    b.ne 95f
    ADDRESS x0, Lblock_gone
    bl _rt_block_hook
    ADDRESS x0, _rt_gpu_leave
    bl _rt_fail_hook
    ADDRESS x9, _rt__gpu + GPU_FILL
    mov x10, #PART_ROUNDS
    str x10, [x9]
    mov x0, #0
    mov x1, #0
    ADDRESS x2, Lforked
    bl _pthread_atfork
    mov x0, #0
    b 99f
91: ADDRESS x0, Lwhy_library
    b 99f
92: ADDRESS x0, Lwhy_driver
    b 99f
93: ADDRESS x0, Lwhy_device
    b 99f
94: ADDRESS x0, Lwhy_old
    b 99f
95: ADDRESS x0, Lwhy_objects
99: mov sp, x29
    LEAVE_10
    ret

// w0 = attribute -> w0 = its value, 0 when the driver does not know it. x19 = state
LOCAL Lattribute
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str wzr, [sp, #16]
    mov w1, w0
    add x0, sp, #16
    ldr w2, [x19, #CUDA_DEVICE]
    CU attribute
    ldr w9, [sp, #16]
    csel w0, w9, wzr, eq
    ldp x29, x30, [sp], #32
    ret

LOCAL Lgrid_limit
    mov w9, #65535
    sub w10, w0, #1
    cmp w10, w9
    csel w0, w0, w9, lo
    ret

// Calls of the driver need the context on this thread. x19 = state
LOCAL Lhere
    ldr x0, [x19, #CUDA_CONTEXT]
    ADDRESS x16, Lcall_table
    ldr x16, [x16, #CU_current]
    br x16

// w0 = error, x1 = the call that gave it, x19 = state, the lock is held: there is no GPU any more
LOCAL Llost
    ENTER_10
    ldr w9, [x19, #GPU_STATE]
    cmp w9, #1
    b.ne 9f                             // known already
    ADDRESS x9, Lcall_names
    ldr x9, [x9, x1]
    mov w10, w0
    stp x9, x10, [sp, #-16]!
    add x0, x19, #GPU_TEXT
    mov x1, #GPU_TEXT_MAX
    ADDRESS x2, Llost_text
#ifdef __ELF__
    mov x3, x9
    mov w4, w10
#endif
    bl _snprintf
    add sp, sp, #16
    add x9, x19, #GPU_TEXT
    str x9, [x19, #GPU_WHY]
    mov w9, #2
    add x10, x19, #GPU_STATE
    stlr w9, [x10]
    ldr x9, [x19, #GPU_TICKET]          // nobody waits for a batch that does not come
    add x9, x9, #1
    str x9, [x19, #GPU_TICKET]
    str x9, [x19, #GPU_DONE]
    add x10, x19, #GPU_LOST
    stlr x9, [x10]
    str xzr, [x19, #GPU_FLIGHT]
    ADDRESS x21, _rt__gpu_flights
    mov w22, #FLIGHTS
1:  ldr w9, [x21, #FLIGHT_STATE]
    cbz w9, 4f
    str wzr, [x21, #FLIGHT_STATE]
    ldr w23, [x21, #FLIGHT_COUNT]
    add x24, x21, #FLIGHT_LIST
2:  cbz w23, 4f
    ldr x0, [x24, #LAUNCH_TASK]
    bl Lowe_find
    cbz x0, 3f
    ldr w9, [x0, #OWE_STATUS]
    cbnz w9, 3f
    mov w9, #STATUS_BROKEN
    str w9, [x0, #OWE_STATUS]
3:  add x24, x24, #LAUNCH_BYTES
    sub w23, w23, #1
    b 2b
4:  NEXT_FLIGHT x21, x9
    subs w22, w22, #1
    b.ne 1b
    ADDRESS x9, Lnheld
    str xzr, [x9]
    ADDRESS x9, Lnfetch
    str xzr, [x9]
    ldr w9, [x19, #CUDA_WAITERS]
    cbnz w9, 9f                         // the last one of them does it
    ldr w0, [x19, #CUDA_DEVICE]         // the card must not write into memory that goes to others now
    CU release
9:  LEAVE_10
    ret

// ---- kernels ----------------------------------------------------------------------------------------------------------------------------
// x0 = bytes, x1 = their number, x2 = 32 bytes for their SHA-256, whose words stay in the order of the machine
LOCAL Lkey
    stp x29, x30, [sp, #-192]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    mov x19, x0
    mov x20, x1
    mov x21, x2
    mov x0, x2
    bl _rk_sha256_start
    mov x0, x21
    mov x1, x19
    lsr x2, x20, #6
    bl _rk_sha256_blocks
    and x22, x20, #63
    bic x9, x20, #63
    add x1, x19, x9
    movi v0.2d, #0
    add x9, sp, #64
    stp q0, q0, [x9]
    stp q0, q0, [x9, #32]
    stp q0, q0, [x9, #64]
    stp q0, q0, [x9, #96]
    mov x0, x9
    mov x2, x22
    bl _memcpy
    add x1, sp, #64
    mov w9, #0x80
    strb w9, [x1, x22]
    cmp x22, #56
    mov x2, #1
    cinc x2, x2, hs
    lsl x9, x20, #3
    rev x9, x9
    add x10, x1, x2, lsl #6
    str x9, [x10, #-8]
    mov x0, x21
    bl _rk_sha256_blocks
    ldp x19, x20, [sp, #16]
    ldp x21, x22, [sp, #32]
    ldp x29, x30, [sp], #192
    ret

LOCAL Lcompile
    add x9, x0, #PIPE_OBJECT
    ldar x9, [x9]
    cbz x9, 1f
    mov w0, #1
    ret
1:  PROBE_DEEP
    ENTER_10
    mov x20, x0
    mov x27, x1
    ADDRESS x19, _rt__gpu
    bl _rt_block_begin                  // this takes milliseconds
    add x0, x19, #GPU_COMPILE
    bl _os_unfair_lock_lock
    sub sp, sp, #64
    mov x21, #1                         // 1 = the driver takes the text
    ldr x9, [x20, #PIPE_OBJECT]
    cbnz x9, 9f
    mov x21, #0
    ldr x9, [x20, #PIPE_REFUSED]
    tst x9, x27
    b.ne 9f
    ldr w9, [x19, #GPU_STATE]
    cmp w9, #1
    b.ne 9f                             // the launch tells about it
    // What the first line of the text says: 1 env N byref B dims D checks C
    ldr x9, [x20, #PIPE_TEXT]
    bl Lnumber
    bl Lnumber
    str x0, [x20, #PIPE_ENV]
    bl Lnumber
    str x0, [x20, #PIPE_BYREF]
    bl Lnumber
    bl Lnumber
    str x0, [x20, #PIPE_CHECKS]
    bl Lhere
    strb wzr, [x19, #GPU_TEXT]
    mov w9, #5                          // where errors of the compiler go, and how much room there is
    mov w10, #6
    stp w9, w10, [sp]
    add x9, x19, #GPU_TEXT
    mov x10, #GPU_TEXT_MAX
    stp x9, x10, [sp, #16]
    add x0, sp, #32
    ldr x1, [x20, #PIPE_TEXT]
    mov w2, #2
    mov x3, sp
    add x4, sp, #16
    CU load
    b.ne 6f
    add x0, sp, #40
    ldr x1, [sp, #32]
    ldr x2, [x20, #PIPE_NAME]
    CU function
    b.ne 6f
    str wzr, [sp, #48]
    add x0, sp, #48
    mov w1, #0                          // most threads of a block
    ldr x2, [sp, #40]
    CU about
    ldr w9, [sp, #48]
    mov w10, #256
    csel w9, w9, w10, eq
    cmp w9, #1
    csinc w9, w9, wzr, hs
    str x9, [x20, #PIPE_MOST]
    ldr x9, [sp, #40]
    add x10, x20, #PIPE_OBJECT
    stlr x9, [x10]
    ldr x0, [x20, #PIPE_TEXT]
    str xzr, [x20, #PIPE_TEXT]
    bl _free
    mov x21, #1
    b 9f
6:  mov x9, #1
    str x9, [x20, #PIPE_REFUSED]
    cbnz x27, 9f
    mov w22, w0
    mov sp, x29
    sub sp, sp, #GPU_TEXT_MAX           // the text goes along, the lock does not
    mov x21, sp
    add x9, x19, #GPU_TEXT
    ldrb w10, [x9]
    ADDRESS x11, Lbad_function
    cmp w10, #0
    csel x9, x9, x11, ne
    str x9, [sp, #-16]!
    mov x0, x21
    mov x1, #GPU_TEXT_MAX
    ADDRESS x2, Lbad_text
#ifdef __ELF__
    mov x3, x9
#endif
    bl _snprintf
    add x0, x19, #GPU_COMPILE
    bl _os_unfair_lock_unlock
    bl _rt_block_end
    mov x0, x21
    bl Lraise
9:  add x0, x19, #GPU_COMPILE
    bl _os_unfair_lock_unlock
    bl _rt_block_end
    mov x0, x21
    mov sp, x29
    LEAVE_10
    ret

// x9 = text -> x0 = the next number in it, x9 behind it
LOCAL Lnumber
    mov x0, #0
1:  ldrb w10, [x9]
    cbz w10, 3f
    add x9, x9, #1
    sub w10, w10, #48
    cmp w10, #9
    b.hi 1b
2:  mov x11, #10
    madd x0, x0, x11, x10
    ldrb w10, [x9]
    sub w10, w10, #48
    cmp w10, #9
    b.hi 3f
    add x9, x9, #1
    b 2b
3:  ret

// ---- blocks ---------------------------------------------------------------------------------------------------------------------------------
// x0 = start, x1 = bytes, x2 = word of a block the card does not know yet. x19 = state, the lock is held
// -> x0 = its twin; 0 = there is no memory; 1 = some batch has to end first
LOCAL Ltwin_new
    ENTER_10
    sub sp, sp, #16
    mov x21, x0
    mov x22, x1
    mov x23, x2
    mov x0, #1
    mov x1, #TWIN_BYTES
    bl _calloc
    mov x24, x0
    cbz x0, 9f
    stp x21, x22, [x24, #TWIN_START]
    ldr x9, [x19, #CUDA_HOW]
    cmp x9, #MAPPED
    b.ne 1f
    bl Lmap
    cbnz w0, 8f
1:  bl Ltwin_alloc
    cbnz w0, 3f
    bl Levict
    bl Ltwin_alloc
    cbnz w0, 3f
    ldp x9, x10, [x19, #GPU_TICKET]     // the newest batch, the newest one that has ended
    cmp x9, x10
    b.hi 2f
    ldr x9, [x19, #GPU_FLIGHT]
    cbz x9, 21f
    ldr w9, [x9, #FLIGHT_COUNT]
    cbnz w9, 2f
21: bl Lmap                             // through the bus
    cbnz w0, 8f
    mov x0, x24
    bl _free
    mov x0, #0
    b 9f
2:  mov x0, x24
    bl _free
    mov x0, #1
    b 9f
3:  mov x0, x21                         // so copies back need no waiting. Without it they do
    mov x1, x22
    mov w2, #0
    CU register
    cset w9, eq
    str w9, [x24, #TWIN_PINNED]
8:  ldr x9, [x19, #CUDA_TWINS]
    str x9, [x24, #TWIN_NEXT]
    str x24, [x19, #CUDA_TWINS]
    str x24, [x23]
    mov x0, x24
9:  mov sp, x29
    LEAVE_10
    ret
    // Memory of the card for x24 -> w0 = 1 when there is some
Ltwin_alloc:
    str x30, [sp, #8]
    mov x0, sp
    mov x1, x22
    CU alloc
    ldr x9, [sp]
    str x9, [x24, #TWIN_THERE]
    cset w0, eq
    ldr x30, [sp, #8]
    ret
    // The block itself for x24 -> w0 = 1 when the driver does that
Lmap:
    str x30, [sp, #8]
    mov x0, x21
    mov x1, x22
    mov w2, #2                          // with an address on the card
    CU register
    b.ne 4f
    mov x0, sp
    mov x1, x21
    mov w2, #0
    CU there
    b.ne 5f
    ldr x9, [sp]
    str x9, [x24, #TWIN_THERE]
    mov w9, #1
    stp w9, w9, [x24, #TWIN_KIND]
    mov w0, #1
    b 6f
5:  mov x0, x21
    CU unregister
4:  mov w0, #0
6:  ldr x30, [sp, #8]
    ret

// Gives back the memory of all twins that no batch uses any more. Their contents are here as well
LOCAL Levict
    ENTER_6
    ldr x20, [x19, #CUDA_TWINS]
1:  cbz x20, 9f
    mov x21, x20
    ldr x20, [x20, #TWIN_NEXT]
    ldr w9, [x21, #TWIN_KIND]
    cbnz w9, 1b
    ldr x9, [x21, #TWIN_TICKET]
    ldr x10, [x19, #GPU_DONE]
    cmp x9, x10
    b.hi 1b
    ldr x9, [x21, #TWIN_START]
    str xzr, [x9, #BLOCK_GPU]
    mov x0, x21
    bl Ltwin_gone
    b 1b
9:  LEAVE_6
    ret

// x0 = twin that nobody uses: it goes. x19 = state, the lock is held, the context is here
LOCAL Ltwin_gone
    ENTER_6
    mov x20, x0
    add x9, x19, #CUDA_TWINS
1:  ldr x10, [x9]
    cmp x10, x20
    b.eq 2f
    mov x9, x10
    cbnz x10, 1b
    b 3f
2:  ldr x10, [x20, #TWIN_NEXT]
    str x10, [x9]
3:  ldp x21, x22, [x20, #TWIN_START]
    add x22, x22, x21
    ADDRESS x9, Lheld                   // what it held
    ADDRESS x10, Lnheld
    ldr x11, [x10]
    mov x12, x9
    mov x13, #0
4:  cbz x11, 6f
    ldp x14, x15, [x9]
    ldr x16, [x9, #RANGE_TASK]
    add x9, x9, #RANGE_BYTES
    sub x11, x11, #1
    cmp x14, x21
    ccmp x14, x22, #2, hs
    b.lo 4b
    stp x14, x15, [x12]
    str x16, [x12, #RANGE_TASK]
    add x12, x12, #RANGE_BYTES
    add x13, x13, #1
    b 4b
6:  str x13, [x10]
    ldr w9, [x20, #TWIN_PINNED]
    cbz w9, 7f
    mov x0, x21
    CU unregister
7:  ldr w9, [x20, #TWIN_KIND]
    cbnz w9, 8f
    ldr x0, [x20, #TWIN_THERE]
    CU free
8:  mov x0, x20
    bl _free
    LEAVE_6
    ret

// The runtime calls this before a block goes back to the system: x0 = our record. No launch uses it any more
LOCAL Lblock_gone
    PROBE_DEEP
    ENTER_6
    ADDRESS x19, _rt__gpu
    mov x20, x0
    LOCK_GPU
    ldr w9, [x19, #GPU_STATE]
    cmp w9, #1
    b.ne 8f                             // the context has gone with all that belonged to it
    bl Lhere
    mov x0, x20
    bl Ltwin_gone
8:  UNLOCK_GPU
    LEAVE_6
    ret

// ---- what the twins hold -----------------------------------------------------------------------------------------------------------------------
// Copies what is not there yet of x1..x2 to the twin x0; x3 = task. x19 = state
LOCAL Lbring
    ENTER_10
    mov x20, x0
    mov x21, x1
    mov x22, x2
    mov x23, x3
1:  cmp x21, x22
    b.hs 9f
    ADDRESS x9, Lheld
    ADDRESS x10, Lnheld
    ldr x10, [x10]
    mov x24, x22                        // end of the gap
2:  cbz x10, 4f
    ldp x11, x12, [x9]
    ldr x13, [x9, #RANGE_TASK]
    add x9, x9, #RANGE_BYTES
    sub x10, x10, #1
    cmp x13, #0
    ccmp x13, x23, #4, ne
    b.ne 2b
    cmp x12, x21
    b.ls 2b
    cmp x11, x21
    b.ls 3f
    cmp x11, x24
    csel x24, x11, x24, lo
    b 2b
3:  mov x21, x12                        // there already
    b 1b
4:  ldp x9, x10, [x20, #TWIN_START]
    ldr x10, [x20, #TWIN_THERE]
    sub x9, x21, x9
    add x0, x10, x9
    mov x1, x21
    sub x2, x24, x21
    COUNT_COPY x2
    ldr x3, [x19, #CUDA_STREAM]
    CU_OR_LOST in
    mov x21, x24
    b 1b
9:  LEAVE_10
    ret

// x0 = table, x1 = its count, x2..x3 = range, x4 = third word: joined with rows of the same third word -> w0 = 0 when the table is full
LOCAL Lrange_add
    ldr x5, [x1]
    mov x6, x0
1:  cbz x5, 3f
    ldp x7, x8, [x6]
    ldr x9, [x6, #RANGE_TASK]
    cmp x9, x4
    b.ne 2f
    cmp x7, x3
    ccmp x2, x8, #2, lo
    b.hs 2f                             // only what overlaps: neighbours may belong to two blocks
    cmp x7, x2
    csel x7, x7, x2, lo
    cmp x8, x3
    csel x8, x8, x3, hi
    stp x7, x8, [x6]
    mov w0, #1
    ret
2:  add x6, x6, #RANGE_BYTES
    sub x5, x5, #1
    b 1b
3:  ldr x5, [x1]
    cmp x5, #RANGES_MAX
    b.hs 4f
    stp x2, x3, [x6]
    str x4, [x6, #RANGE_TASK]
    add x5, x5, #1
    str x5, [x1]
    mov w0, #1
    ret
4:  mov w0, #0
    ret

// x0 = task: from now on its memory may change here
LOCAL Lforget
    cbz x0, 9f
    ADDRESS x1, Lheld
    ADDRESS x2, Lnheld
    ldr x3, [x2]
    mov x4, x1
    mov x5, #0
1:  cbz x3, 2f
    ldp x6, x7, [x1]
    ldr x8, [x1, #RANGE_TASK]
    add x1, x1, #RANGE_BYTES
    sub x3, x3, #1
    cmp x8, x0
    b.eq 1b
    stp x6, x7, [x4]
    str x8, [x4, #RANGE_TASK]
    add x4, x4, #RANGE_BYTES
    add x5, x5, #1
    b 1b
2:  str x5, [x2]
9:  ret

// ---- batches --------------------------------------------------------------------------------------------------------------------------------------
// Opens a batch. x19 = state, the lock is held, the context is here -> x0 = flight; 0 = x1 is the ticket to wait for, or 0 when
// the driver gives nothing
LOCAL Lflight_open
    ENTER_6
    ADDRESS x20, _rt__gpu_flights
    mov w21, #FLIGHTS
    mov x22, #-1
1:  ldr w9, [x20, #FLIGHT_STATE]
    cbz w9, 2f
    ldr x10, [x20, #FLIGHT_TICKET]
    cmp x10, x22
    csel x22, x10, x22, lo
    NEXT_FLIGHT x20, x9
    subs w21, w21, #1
    b.ne 1b
    mov x1, x22
    mov x0, #0
    b 9f
2:  ldr x9, [x20, #FLIGHT_END]
    cbnz x9, 3f                         // it has all it needs
    ldr x9, [x20, #FLIGHT_HOST]
    cbnz x9, 21f
    add x0, x20, #FLIGHT_HOST
    mov x1, #FLIGHT_MEMORY
    mov w2, #0
    CU host_alloc
    b.ne 8f
21: ldr x9, [x20, #FLIGHT_THERE]
    cbnz x9, 22f
    add x0, x20, #FLIGHT_THERE
    mov x1, #FLIGHT_MEMORY
    CU alloc
    b.ne 8f
22: ldr x9, [x20, #FLIGHT_BEGIN]
    cbnz x9, 23f
    add x0, x20, #FLIGHT_BEGIN
    mov w1, #0
    CU event
    b.ne 8f
23: add x0, x20, #FLIGHT_END
    mov w1, #1                          // who waits for it sleeps
    CU event
    b.ne 8f
3:  mov w9, #1
    str w9, [x20, #FLIGHT_STATE]
    str wzr, [x20, #FLIGHT_COUNT]
    stp wzr, wzr, [x20, #FLIGHT_NCOPIES]
    str wzr, [x20, #FLIGHT_USED]
    stp xzr, xzr, [x20, #FLIGHT_PIPE]
    stp xzr, xzr, [x20, #FLIGHT_OPS]
    str x20, [x19, #GPU_FLIGHT]
    ldr x0, [x20, #FLIGHT_BEGIN]
    ldr x1, [x19, #CUDA_STREAM]
    CU_OR_LOST record
    mov x0, x20
    b 9f
8:  mov x0, #0
    mov x1, #0
9:  LEAVE_6
    ret

// The open batch gets its end. x19 = state, the lock is held
LOCAL Lsend
    ldr x9, [x19, #GPU_FLIGHT]
    cbnz x9, 1f
    ret
1:  ENTER_10
    mov x20, x9
    bl Lhere
    ldr w9, [x20, #FLIGHT_FETCH]
    cbz w9, 2f
    ldp x0, x1, [x20, #FLIGHT_HOST]
    ldr w2, [x20, #FLIGHT_USED]
    ldr x3, [x19, #CUDA_STREAM]
    CU_OR_LOST out
2:  ADDRESS x21, Lfetch                 // what its kernels wrote into blocks
    ADDRESS x9, Lnfetch
    ldr x22, [x9]
    str xzr, [x9]
3:  cbz x22, 4f
    ldp x0, x2, [x21]
    ldr x1, [x21, #RANGE_THERE]
    add x1, x1, x0
    sub x2, x2, x0
    COUNT_COPY x2
    ldr x3, [x19, #CUDA_STREAM]
    CU_OR_LOST out
    add x21, x21, #RANGE_BYTES
    sub x22, x22, #1
    b 3b
4:  ldr w22, [x20, #FLIGHT_NCOPIES]     // and into copies with memory of their own
    IN_FLIGHT x21, x20, FLIGHT_COPIES
5:  cbz w22, 6f
    ldp x9, x10, [x21, #COPY_OWN]
    and x9, x9, x10
    cbz x9, 51f
    ldr x2, [x21, #COPY_SIZE]
    ldp x0, x1, [x21, #COPY_HERE]
    ldr x3, [x19, #CUDA_STREAM]
    CU_OR_LOST out
51: add x21, x21, #COPY_BYTES
    sub w22, w22, #1
    b 5b
6:  ldr x0, [x20, #FLIGHT_END]
    ldr x1, [x19, #CUDA_STREAM]
    CU_OR_LOST record
    ldr w9, [x19, #GPU_STATE]
    cmp w9, #1
    b.ne 9f
    ldr x9, [x19, #GPU_TICKET]
    add x9, x9, #1
    str x9, [x20, #FLIGHT_TICKET]
    str x9, [x19, #GPU_TICKET]
    mov w10, #2
    str w10, [x20, #FLIGHT_STATE]
    str xzr, [x19, #GPU_FLIGHT]
9:  LEAVE_10
    ret

// Batches that have ended, oldest first. x19 = state, the lock is held
LOCAL Lsettle
    ENTER_10
    ldr w9, [x19, #GPU_STATE]
    cmp w9, #1
    b.ne 9f
    bl Lhere
1:  ldp x9, x22, [x19, #GPU_TICKET]
    cmp x22, x9
    b.hs 9f
    add x22, x22, #1
    ADDRESS x23, _rt__gpu_flights
    mov w24, #FLIGHTS
2:  ldr w9, [x23, #FLIGHT_STATE]
    ldr x10, [x23, #FLIGHT_TICKET]
    cmp w9, #2
    ccmp x10, x22, #0, eq
    b.eq 3f
    NEXT_FLIGHT x23, x9
    subs w24, w24, #1
    b.ne 2b
    b 4f
3:  ldr x0, [x23, #FLIGHT_END]
    CU query
    b.eq 31f
    cmp w0, #600                        // not yet
    b.eq 9f
    mov x1, #CU_query
    bl Llost
    b 9f
31: bl Lmeasure
    bl Lflight_end
4:  str x22, [x19, #GPU_DONE]
    b 1b
9:  LEAVE_10
    ret

// x23 = batch that has ended: how long did an operation take?
LOCAL Lmeasure
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str wzr, [sp, #16]
    add x0, sp, #16
    ldp x1, x2, [x23, #FLIGHT_BEGIN]
    CU elapsed
    b.ne 9f
    ldr s0, [sp, #16]                   // milliseconds
    fcvt d0, s0
    ADDRESS x9, l_gpu_numbers
    ldr d1, [x9, #NUMBER_MEASURE]       // a million: ns
    fmul d0, d0, d1
    fcvtzs x10, d0
    ldr x11, [x19, #GPU_BUSY]
    add x11, x11, x10
    str x11, [x19, #GPU_BUSY]
    ldp x10, x11, [x23, #FLIGHT_PIPE]
    cbz x10, 9f
    cbnz x11, 9f                        // only a batch with one kernel tells its price
    ldr d1, [x23, #FLIGHT_OPS]
    fdiv d1, d0, d1
    fcmp d1, #0.0
    b.le 9f
    ldr d2, [x10, #PIPE_PRICE]
    ldr d3, [x9, #NUMBER_MEASURE]
    fcmp d0, d3
    b.lt 2f
    fcmp d2, #0.0
    b.eq 4f
    fcmp d1, d2
    b.ge 4f                             // dearer than before: that counts at once
    b 3f
2:  fcmp d2, d1                         // a short one: only a limit
    b.le 9f
3:  fmov d3, #3.0                       // cheaper: a quarter of the way
    fmadd d1, d2, d3, d1
    fmov d3, #0.25
    fmul d1, d1, d3
4:  str d1, [x10, #PIPE_PRICE]
9:  ldp x29, x30, [sp], #32
    ret

// x23 = batch that has ended well: verdicts, results outside of blocks
LOCAL Lflight_end
    ENTER_10
    ldr w25, [x23, #FLIGHT_COUNT]
    add x26, x23, #FLIGHT_LIST
1:  cbz w25, 3f
    ldr x9, [x26, #LAUNCH_RECORD]
    cbz x9, 2f                          // no checks
    ldr x0, [x26, #LAUNCH_TASK]
    bl Lowe_find
    cbz x0, 2f
    ldr w9, [x0, #OWE_STATUS]
    cbnz w9, 2f                         // an earlier launch has failed, that one is reported
    bl Lverdict
    cbz w9, 2f
    str w9, [x0, #OWE_STATUS]
2:  add x26, x26, #LAUNCH_BYTES
    sub w25, w25, #1
    b 1b
3:  ldr w25, [x23, #FLIGHT_NCOPIES]
    IN_FLIGHT x26, x23, FLIGHT_COPIES
4:  cbz w25, 8f
    ldr x1, [x26, #COPY_HERE]
    cbz x1, 7f
    ldr x9, [x26, #COPY_WRITTEN]
    cbz x9, 5f
    ldp x0, x2, [x26, #COPY_HOST]
    COUNT_COPY x2
    bl _memcpy
5:  ldr x9, [x26, #COPY_OWN]
    cbz x9, 7f
    ldr x0, [x26, #COPY_HERE]
    CU host_free
    ldr x0, [x26, #COPY_THERE]
    CU free
7:  add x26, x26, #COPY_BYTES
    sub w25, w25, #1
    b 4b
8:  str wzr, [x23, #FLIGHT_STATE]
    LEAVE_10
    ret

// x0 = ticket: returns when its batch has ended, or when the card is lost. No lock is held. A batch that uses the same event later
// only makes this wait longer
LOCAL Lwait
    ENTER_6
    ADDRESS x19, _rt__gpu
    mov x20, x0
    LOCK_GPU
    ldr w9, [x19, #GPU_STATE]
    cmp w9, #1
    b.ne 8f
    ADDRESS x21, _rt__gpu_flights
    mov w22, #FLIGHTS
1:  ldr w9, [x21, #FLIGHT_STATE]
    ldr x10, [x21, #FLIGHT_TICKET]
    cmp w9, #2
    ccmp x10, x20, #0, eq
    b.eq 2f
    NEXT_FLIGHT x21, x9
    subs w22, w22, #1
    b.ne 1b
    b 8f                                // it is over already
2:  ldr x22, [x21, #FLIGHT_END]
    ldr w9, [x19, #CUDA_WAITERS]
    add w9, w9, #1
    str w9, [x19, #CUDA_WAITERS]
    bl Lhere
    UNLOCK_GPU
    mov x0, #WAIT_SPIN_NS
    bl _rt__ticks
    mrs x23, CNTVCT_EL0
    add x23, x23, x0
3:  mov x0, x22
    CU query
    cmp w0, #600
    b.ne 5f                             // Lsettle asks again, it knows what an error means
    isb
    mrs x9, CNTVCT_EL0
    cmp x9, x23
    b.lo 3b
    bl _rt_block_begin                  // another thread may use the core
    mov x0, x22
    CU sync
    bl _rt_block_end
5:  LOCK_GPU
    ldr w9, [x19, #CUDA_WAITERS]
    sub w9, w9, #1
    str w9, [x19, #CUDA_WAITERS]
    ldr w10, [x19, #GPU_STATE]
    cmp w10, #1
    b.eq 8f
    cbnz w9, 8f
    ldr w0, [x19, #CUDA_DEVICE]         // see Llost
    CU release
8:  UNLOCK_GPU
    LEAVE_6
    ret

// The events have told the price already
LOCAL Lprice_wait
    ret

// ---- a part of a launch ---------------------------------------------------------------------------------------------------------------------------
// The shape of a block of threads: rows of 32 that work in step, up to 8 of them; one row of a loop with one range. Whole blocks only: the
// threads of a block that reach over the end of a part would run rounds of the next one. x20 = launch -> w0 = 1 when the part is all of it
LOCAL Lpart_fit
    ldp x1, x2, [x20, #CTX_NX]
    ldr x3, [x20, #CTX_NZ]
    ldr x9, [x20, #CTX_PIPE]
    ldr x4, [x9, #PIPE_MOST]
    mov x5, #256
    cmp x4, x5
    csel x4, x4, x5, lo
    cmp x2, #1
    ccmp x3, #1, #0, eq
    mov x6, #32
    csel x6, x5, x6, eq
    cmp x6, x4
    csel x6, x6, x4, lo
    cmp x6, x1
    csel x6, x6, x1, lo                 // in x
    udiv x7, x4, x6
    cmp x7, x2
    csel x7, x7, x2, lo
    mov x9, #0xFFFFFFFE
    udiv x9, x9, x1
    cmp x7, x9
    csel x7, x7, x9, lo                 // in y
    ldp x10, x11, [x20, #CTX_PX]
    ldr x12, [x20, #CTX_PZ]
    ldp x13, x14, [x20, #CTX_X]
    ldr x15, [x20, #CTX_Z]
    cmp x10, x1
    b.eq 2f
    // A piece of a row
    mov x7, #1
    sub x9, x1, x13
    cmp x10, x9
    b.eq 5f
    udiv x10, x10, x6
    cmp x10, #1
    csinc x10, x10, xzr, hs
    mul x10, x10, x6
    cmp x10, x9
    csel x10, x10, x9, lo
    b 5f
    // Whole rows
2:  ldr x9, [x19, #CUDA_GRID_Y]
    mul x9, x9, x7
    cmp x11, x9
    b.ls 3f
    mov x11, x9
    mov x12, #1
3:  sub x9, x2, x14
    cmp x11, x9
    b.eq 4f
    udiv x11, x11, x7
    cmp x11, #1
    csinc x11, x11, xzr, hs
    mul x11, x11, x7
    cmp x11, x9
    csel x11, x11, x9, lo
4:  ldr x9, [x19, #CUDA_GRID_Z]
    cmp x12, x9
    csel x12, x12, x9, lo
5:  stp x10, x11, [x20, #CTX_PX]
    str x12, [x20, #CTX_PZ]
    stp x6, x7, [x20, #CTX_SIZE]
    stp x1, x2, [x20, #CTX_COUNTED]     // the kernel counts by the whole sizes, from the beginning of the part
    mul x9, x10, x11
    mul x9, x9, x12
    str x9, [x20, #CTX_ROUNDS]
    cmp x10, x1
    ccmp x11, x2, #0, eq
    ccmp x12, x3, #0, eq
    cset w0, eq
    ret

LOCAL Lpart
    ENTER_10
1:  ldr w9, [x19, #GPU_STATE]
    cmp w9, #1
    b.ne 96f
    ldr w9, [x19, #GPU_OWES]            // somebody has to be able to say how it ended
    cmp w9, #OWES_MAX
    b.lo 11f
    ldr x0, [x20, #CTX_TASK]
    bl Lowe_find
    cbz x0, 93f
11: bl Lhere
    ldr x21, [x19, #GPU_FLIGHT]
    cbnz x21, 2f
    bl Lflight_open
    cbz x0, 12f
    mov x21, x0
    b 1b                                // the card may be lost
12: cbz x1, 94f
    mov x0, x1
    bl Lwait_locked
    b 1b
2:  ldr x23, [x20, #CTX_PIPE]
    ldp x9, x10, [x20, #CTX_ENV]
    ldr x11, [x23, #PIPE_ENV]
    cmp x10, x11
    b.hi 95f
    ldr w22, [x21, #FLIGHT_USED]
    add x25, x11, #RECORD_ROOM + 63
    and x25, x25, #-64
    add x25, x25, x22                   // its end
    ldr w9, [x21, #FLIGHT_COUNT]
    cmp w9, #BATCH_LAUNCHES
    b.hs 3f
    cmp x25, #FLIGHT_MEMORY >> 12, lsl #12
    b.ls 4f
3:  bl Lsend
    b 1b
4:  str w25, [x21, #FLIGHT_USED]
    ldp x9, x10, [x21, #FLIGHT_HOST]
    add x24, x9, x22                    // record, here
    add x26, x10, x22                   // and there
    movi v0.2d, #0xFFFFFFFFFFFFFFFF
    stp q0, q0, [x24]
    stp q0, q0, [x24, #32]
    add x0, x24, #RECORD_ROOM
    add x9, x26, #RECORD_ROOM
    stp x0, x9, [x20, #CTX_HERE]
    ldp x1, x2, [x20, #CTX_ENV]
    bl _memcpy
    bl Lrelocate                        // x0 = 0, 1 = some batch has to end first, else the text of a mistake
    cbz x0, 5f
    mov x27, x0
    bl Lsend                            // copies may be on their way out of its memory
    cmp x27, #1
    b.ne 97f
    ldr x0, [x19, #GPU_TICKET]
    bl Lwait_locked
    b 1b
5:  // The record goes there when there are checks, the environment when the kernel gets its address
    ldp x9, x10, [x23, #PIPE_BYREF]
    orr x11, x9, x10
    cbz x11, 6f
    mov x0, x26
    mov x1, x24
    sub x2, x25, x22
    ldr x3, [x19, #CUDA_STREAM]
    CU_OR_LOST in
    ldr x10, [x23, #PIPE_CHECKS]
    cbz x10, 6f
    mov w9, #1
    str w9, [x21, #FLIGHT_FETCH]
6:  bl Lstart
    ldr w9, [x19, #GPU_STATE]
    cmp w9, #1
    b.ne 96f
    ldr x9, [x23, #PIPE_CHECKS]
    cmp x9, #0
    csel x24, x24, xzr, ne
    ldr x9, [x21, #FLIGHT_PIPE]
    cmp x9, x23
    b.eq 7f
    cmp x9, #0
    cset x10, ne
    ldr x11, [x21, #FLIGHT_MIXED]
    orr x10, x10, x11
    stp x23, x10, [x21, #FLIGHT_PIPE]
7:  bl Lbook
    LEAVE_10
    ret
93: ADDRESS x27, Lbad_tasks
    b 97f
94: ADDRESS x27, Lwhy_objects
    b 97f
95: ADDRESS x27, Lbad_level
    b 97f
96: ldr x27, [x19, #GPU_WHY]
97: UNLOCK_GPU
    mov x0, x27
    bl Lraise

// Starts the kernel. x20 = launch, x23 = its pipeline, x26 = record on the card
LOCAL Lstart
    stp x29, x30, [sp, #-192]!
    mov x29, sp
    str x26, [sp, #16]                  // parameters: record; nx ny nz x0 y0 z0; environment
    ldp x1, x2, [x20, #CTX_NX]
    ldr x3, [x20, #CTX_NZ]
    stp w1, w2, [sp, #24]
    ldp x4, x5, [x20, #CTX_X]
    ldr x6, [x20, #CTX_Z]
    stp w3, w4, [sp, #32]
    stp w5, w6, [sp, #40]
    ldp x9, x10, [x20, #CTX_HERE]
    str x10, [sp, #48]
    ldr x11, [x23, #PIPE_BYREF]
    add x12, sp, #48
    cmp x11, #0
    csel x9, x9, x12, eq
    add x10, sp, #16                    // and where they are
    str x10, [sp, #56]
    add x10, sp, #24
    add x11, sp, #64
    mov w12, #6
1:  str x10, [x11], #8
    add x10, x10, #4
    subs w12, w12, #1
    b.ne 1b
    str x9, [x11]
    // Blocks, threads of a block, shared memory, stream, no attributes
    ldp x1, x2, [x20, #CTX_PX]
    ldr x3, [x20, #CTX_PZ]
    ldp x4, x5, [x20, #CTX_SIZE]
    add x1, x1, x4
    sub x1, x1, #1
    udiv x1, x1, x4
    add x2, x2, x5
    sub x2, x2, #1
    udiv x2, x2, x5
    stp w1, w2, [sp, #120]
    stp w3, w4, [sp, #128]
    mov w6, #1
    stp w5, w6, [sp, #136]
    str xzr, [sp, #144]
    ldr x9, [x19, #CUDA_STREAM]
    stp x9, xzr, [sp, #152]
    str xzr, [sp, #168]
    add x0, sp, #120
    ldr x1, [x23, #PIPE_OBJECT]
    add x2, sp, #56
    mov x3, #0
    CU_OR_LOST launch
    ldp x29, x30, [sp], #192
    ret

// ---- addresses of the environment --------------------------------------------------------------------------------------------------------------------
// Puts addresses of the card into the copy of the environment. x20 = launch, x21 = batch, x23 = pipeline
// -> x0 = 0, 1 = some batch has to end first, else the text of a mistake
LOCAL Lrelocate
    ENTER_10
    ldp x22, x26, [x20, #CTX_ROWS]
1:  cbz x26, 8f
    ldp x24, x25, [x22]                 // offset, bytes
    ldr x9, [x20, #CTX_ENV_BYTES]
    add x10, x24, #8
    cmp x10, x9
    ccmp x24, x9, #2, ls
    b.hs 91f
    ldr x9, [x20, #CTX_ENV]
    ldr x27, [x9, x24]                  // the address
    cbz x27, 7f
    cbz x25, 7f
    mov x0, x27
    add x1, x20, #CTX_BLOCK
    bl _rt_block_of
    cbz x0, 4f
    ldp x0, x1, [x20, #CTX_BLOCK]       // start, bytes
    sub x28, x27, x0
    sub x9, x1, x28
    cmp x25, x9
    b.hi 92f
    ldr x9, [x19, #CUDA_HOW]
    cbz x9, 7f                          // the card reaches it as it is
    ldr x2, [x20, #CTX_BLOCK + 16]
    ldr x0, [x2]
    cbnz x0, 2f
    ldp x0, x1, [x20, #CTX_BLOCK]
    bl Ltwin_new
    cmp x0, #1
    b.eq 9f
    b.lo 93f
2:  ldr x9, [x19, #GPU_TICKET]
    add x9, x9, #1
    str x9, [x0, #TWIN_TICKET]
    ldr x9, [x0, #TWIN_THERE]
    ldr w10, [x0, #TWIN_KIND]
    add x28, x9, x28                    // the address there
    cbnz w10, 6f
    bl Lranges
    cbz w0, 90f
    b 6f
4:  mov x0, x27
    mov x1, x25
    bl Loutside
    cmp x1, #0
    b.ne 9f
    mov x28, x0
6:  ldr x9, [x20, #CTX_HERE]
    str x28, [x9, x24]
7:  add x22, x22, #ROW_BYTES
    sub x26, x26, #1
    b 1b
8:  mov x0, #0
9:  LEAVE_10
    ret
90: mov x0, #1
    b 9b
91: ADDRESS x0, Lbad_level
    b 9b
92: ADDRESS x0, Lbad_reach
    b 9b
93: ADDRESS x0, Lbad_memory
    b 9b
    // x0 = twin with memory of its own, x27, x25 = address and bytes: brings what the kernel needs and remembers what it
    // writes -> w0 = 0 when a table is full
Lranges:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    str x0, [sp, #16]
    mov x0, x27
    mov x1, x25
    bl Lunion
    stp x0, x1, [sp, #24]
    str x2, [sp, #40]
    ldr x9, [x23, #PIPE_CHECKS]         // a round that fails writes nothing: then the old bytes matter as well
    orr x3, x3, x9
    cbz x3, 1f
    mov x2, x1
    mov x1, x0
    ldr x0, [sp, #16]
    ldr x3, [x20, #CTX_TASK]
    bl Lbring
1:  ADDRESS x0, Lheld
    ADDRESS x1, Lnheld
    ldp x2, x3, [sp, #24]
    ldr x4, [x20, #CTX_TASK]
    bl Lrange_add
    cbz w0, 2f
    ldr x9, [sp, #40]
    cbz x9, 2f                          // w0 = 1
    ADDRESS x0, Lfetch
    ADDRESS x1, Lnfetch
    ldp x2, x3, [sp, #24]
    ldr x9, [sp, #16]
    ldr x4, [x9, #TWIN_THERE]
    ldr x9, [x9, #TWIN_START]
    sub x4, x4, x9
    bl Lrange_add
2:  ldp x29, x30, [sp], #64
    ret

// Memory outside of blocks: x0 = address, x1 = bytes, x20 = launch, x21 = batch, x23 = pipeline -> x0 = its address on the card and x1 = 0;
// or x1 = 1 and x0 = 1, some batch has to end first, or the text of a mistake
LOCAL Loutside
    ENTER_10
    sub sp, sp, #32
    str x0, [sp]
    bl Lunion
    mov x22, x0
    mov x25, x1                         // its end
    mov x24, x2
    ldr x9, [x23, #PIPE_CHECKS]
    orr x26, x3, x9                     // 1 = what is there now matters
    // What kernels wrote counts, not the memory. Batches on their way have to end, this one has the numbers on the card
    ADDRESS x27, _rt__gpu_flights
    mov w28, #FLIGHTS
1:  ldr w9, [x27, #FLIGHT_STATE]
    cbz w9, 4f
    ldr w10, [x27, #FLIGHT_NCOPIES]
    IN_FLIGHT x11, x27, FLIGHT_COPIES
2:  cbz w10, 4f
    ldp x12, x13, [x11, #COPY_HOST]
    add x13, x13, x12
    ldr x14, [x11, #COPY_WRITTEN]
    cbz x14, 3f
    cmp x12, x25
    ccmp x22, x13, #2, lo
    b.hs 3f
    cmp x27, x21
    b.ne 91f
    cmp x22, x12
    ccmp x13, x25, #0, hs
    b.lo 91f
    ldr x9, [x11, #COPY_THERE]
    b 8f
3:  add x11, x11, #COPY_BYTES
    sub w10, w10, #1
    b 2b
4:  NEXT_FLIGHT x27, x9
    subs w28, w28, #1
    b.ne 1b
    // A new row
    ldr w9, [x21, #FLIGHT_NCOPIES]
    cmp w9, #BATCH_COPIES
    b.hs 92f
    mov w10, #COPY_BYTES
    IN_FLIGHT x28, x21, FLIGHT_COPIES
    umaddl x28, w9, w10, x28
    sub x27, x25, x22                   // bytes
    stp x22, x27, [x28, #COPY_HOST]
    stp xzr, x24, [x28, #COPY_OWN]
    ldr x9, [x19, #CUDA_HOW]
    cmp x9, #DIRECT
    ccmp x24, #0, #4, eq
    b.eq 5f
    str xzr, [x28, #COPY_HERE]          // the card writes into the memory itself; the task waits before that goes
    str x22, [x28, #COPY_THERE]
    b 7f
5:  cmp x27, #PIECE_LARGE >> 12, lsl #12
    b.hs 6f
    ldr w9, [x21, #FLIGHT_USED]
    and x10, x22, #63                   // the copy keeps its place in 64 bytes
    add x10, x9, x10
    add x9, x10, x27
    cmp x9, #FLIGHT_MEMORY >> 12, lsl #12
    b.hi 6f
    add x9, x9, #63
    and x9, x9, #-64
    str w9, [x21, #FLIGHT_USED]
    ldp x11, x12, [x21, #FLIGHT_HOST]
    add x11, x11, x10
    add x12, x12, x10
    stp x11, x12, [x28, #COPY_HERE]
    cbz x24, 65f
    mov w9, #1
    str w9, [x21, #FLIGHT_FETCH]
    b 65f
6:  add x0, x28, #COPY_HERE
    mov x1, x27
    mov w2, #0
    CU host_alloc
    b.ne 93f
    add x0, x28, #COPY_THERE
    mov x1, x27
    CU alloc
    b.eq 61f
    ldr x0, [x28, #COPY_HERE]
    CU host_free
    b 94f
61: mov x9, #1
    str x9, [x28, #COPY_OWN]
65: cbz x26, 7f
    ldr x0, [x28, #COPY_HERE]
    mov x1, x22
    mov x2, x27
    COUNT_COPY x2
    bl _memcpy
    ldr x0, [x28, #COPY_THERE]
    ldr x1, [x28, #COPY_HERE]
    mov x2, x27
    ldr x3, [x19, #CUDA_STREAM]
    CU_OR_LOST in
7:  ldr w9, [x21, #FLIGHT_NCOPIES]
    add w9, w9, #1
    str w9, [x21, #FLIGHT_NCOPIES]
    ldp x12, x13, [x28, #COPY_HOST]
    ldr x9, [x28, #COPY_THERE]
8:  ldr x0, [sp]                        // x12 = start of the row, x9 = its place on the card
    sub x0, x0, x12
    add x0, x0, x9
    mov x1, #0
9:  mov sp, x29
    LEAVE_10
    ret
92: ldr w9, [x21, #FLIGHT_COUNT]
    cbnz w9, 91f
    ADDRESS x0, Lbad_many
    b 95f
93: ADDRESS x0, Lbad_memory
    b 95f
94: ldp x9, x10, [x19, #GPU_TICKET]     // the card is full: a batch that ends gives its copies back
    cmp x9, x10
    b.hi 91f
    ldr w9, [x21, #FLIGHT_COUNT]
    cbz w9, 93b
91: mov x0, #1
95: mov x1, #1
    b 9b

#include "gpu_launch.inc"

// ---- questions ---------------------------------------------------------------------------------------------------------------------------------------
// rt_gpu_stats(out): as in gpu.S; the last word is what the twins take of the card
FUNC rt_gpu_stats
    PROBE
    ENTER_6
    mov x20, x0
    stp xzr, xzr, [x20]
    stp xzr, xzr, [x20, #16]
    str xzr, [x20, #32]
    ADDRESS x19, _rt__gpu
    add x9, x19, #GPU_STATE
    ldar w9, [x9]
    cbz w9, 9f
    LOCK_GPU
    ldp x9, x10, [x19, #GPU_LAUNCHES]
    stp x9, x10, [x20]
    ADDRESS x9, _rt__gpu + GPU_COPIED
    ldr x9, [x9]
    ldr x10, [x19, #GPU_BUSY]
    stp x9, x10, [x20, #16]
    ldr x9, [x19, #CUDA_TWINS]
    mov x10, #0
1:  cbz x9, 2f
    ldr x11, [x9, #TWIN_SIZE]
    add x10, x10, x11
    ldr x9, [x9, #TWIN_NEXT]
    b 1b
2:  str x10, [x20, #32]
    UNLOCK_GPU
9:  LEAVE_6
    ret

// rt_gpu_info(out) -> 0, 1 = there is no GPU. out, 7 words: name (C string), bytes it can use at the same time, 1 = it shares the
// memory of the processor, threads of a group, 2 = CUDA, 0 = it has a 64-bit minimum, bytes of its memory
FUNC rt_gpu_info
    PROBE
    ENTER_6
    mov x20, x0
    bl _rt_gpu_open
    cbnz x0, 9f
    ADDRESS x19, _rt__gpu
    add x9, x19, #GPU_NAME
    str x9, [x20]
    ldr x9, [x19, #CUDA_HOW]
    cmp x9, #COPIES
    cset x9, ne
    mov x10, #1024
    stp x9, x10, [x20, #16]
    mov x9, #GPU_TARGET
    stp x9, xzr, [x20, #32]
    add x0, x20, #48
    str xzr, [x0]
    ldr w1, [x19, #CUDA_DEVICE]
    CU total
    ldr x9, [x20, #48]
    str x9, [x20, #8]
    mov x0, #0
9:  LEAVE_6
    ret

// rt_gpu_keep(address, bytes): nobody changes this memory any more. A card with memory of its own keeps it until its block goes or
// the card is full
FUNC rt_gpu_keep
    PROBE_DEEP
    ENTER_10
    sub sp, sp, #32
    mov x21, x0
    mov x22, x1
    cbz x1, 9f
    bl _rt_gpu_open
    cbnz x0, 9f
    ADDRESS x19, _rt__gpu
    ldr x9, [x19, #CUDA_HOW]
    cmp x9, #COPIES
    b.ne 9f
    mov x0, x21
    mov x1, sp
    bl _rt_block_of
    cbz x0, 9f                          // constants and frames are too small to matter
    ldp x9, x10, [sp]
    sub x11, x21, x9
    sub x10, x10, x11
    cmp x22, x10
    b.hi 9f
    LOCK_GPU
    ldr w9, [x19, #GPU_STATE]
    cmp w9, #1
    b.ne 8f
    bl Lhere
    ldr x2, [sp, #16]
    ldr x20, [x2]
    cbnz x20, 1f
    ldp x0, x1, [sp]
    bl Ltwin_new
    cmp x0, #1
    b.ls 8f                             // no room now: it will be copied like all others
    mov x20, x0
1:  ldr w9, [x20, #TWIN_KIND]
    cbnz w9, 8f
    mov x0, x20
    mov x1, x21
    add x2, x21, x22
    mov x3, #0
    bl Lbring
    ADDRESS x0, Lheld
    ADDRESS x1, Lnheld
    mov x2, x21
    add x3, x21, x22
    mov x4, #0
    bl Lrange_add
8:  UNLOCK_GPU
9:  mov sp, x29
    LEAVE_10
    ret

// rt_gpu_archive(folder): the driver keeps compiled kernels by itself
FUNC rt_gpu_archive
    ret

// Workgroup shared-memory CPU fallback (16 KiB = 4096 * 4 bytes, zero-initialized)
ZEROS Lwg_cpu_mem, 16384, 4

FUNC rt_gpu_wg_local_id
    mov x0, #0
    ret

FUNC rt_gpu_wg_group_id
    mov x0, #0
    ret

FUNC rt_gpu_wg_group_size
    mov x0, #1
    ret

FUNC rt_gpu_wg_barrier
    ret

FUNC rt_gpu_wg_load_f32
    and x0, x0, #4095
    ADDRESS x9, Lwg_cpu_mem
    ldr s0, [x9, x0, lsl #2]
    ret

FUNC rt_gpu_wg_store_f32
    and x0, x0, #4095
    ADDRESS x9, Lwg_cpu_mem
    str s0, [x9, x0, lsl #2]
    ret

FUNC rt_gpu_wg_load_i32
    and x0, x0, #4095
    ADDRESS x9, Lwg_cpu_mem
    ldr w0, [x9, x0, lsl #2]
    ret

FUNC rt_gpu_wg_store_i32
    and x0, x0, #4095
    ADDRESS x9, Lwg_cpu_mem
    str w1, [x9, x0, lsl #2]
    ret

#ifndef __ELF__
// window.S asks for the device of Metal
INNER rt__gpu_device
    mov x0, #0
    ret
#endif
#endif
