// Launches of kernels on the GPU of an Apple computer: docs/gpu.md, section 4.
//
// Metal is loaded when somebody asks for the GPU, so a program without kernels does not depend on it. Kernels come as
// text for the compiler of the system (compiler/msl.r). Everything goes through objc_msgSend; no header is needed.
//
// A launch is put behind the ones before it into the open batch, one command buffer. The batch is sent when somebody waits
// for it, when it is full, or when it holds enough work that the GPU should begin. Several batches can be on their way
// (flights). The GPU raises a counter behind each batch, its number is the ticket of the batch. All launches of all tasks
// share the batches; what a task has launched and how it ended stands in a table (owes) until the task waits.
//
// Memory: a block of the runtime becomes an object of Metal at its first use and stays one until the block goes. Other
// memory, frames and constants, is copied into the memory of the flight, and back when the batch is settled. So a frame
// that a kernel only reads may change or go as soon as rt_gpu_launch returns. Large pieces are not copied: their pages become
// an object of Metal for this batch.
//
// Time: the compiler writes down how many operations a round has at most (GN_COST in gpu_range.r). The GPU tells how long a
// batch took, so every pipeline has a price of an operation. A launch that would take too long is cut into parts. Between
// them others can use the GPU, and the task can be stopped.
//
// The lock is held for microseconds. Nobody sleeps with it: neither the compiler nor waiting for the GPU.
// Records of this file come from malloc, as those of the system do.
#include "rt.inc"

#if !defined(__ELF__) && !defined(RT_CUDA)  // there cuda.S does it

// ---- sizes and limits ---------------------------------------------------------------------------------------------------
#define FLIGHTS 4
#define BATCH_LAUNCHES 64               // launches in one batch
#define BATCH_COPIES 128                // pieces of memory outside of blocks in one batch
#define BATCH_EXTRA 64                  // objects of its own that a batch has for such pieces
#define FLIGHT_MEMORY 0x100000          // environments, records of failed checks, copies
#define TOUCHED_MAX 64                  // pieces of memory that were used since the last barrier
#define RECORD_BYTES 128                // of a failed check: 5 numbers of 64 bits, or 20 of 32 bits
#define PIECE_LARGE 0x10000             // memory outside of blocks from this size on is not copied
#define PART_ROUNDS 32768               // measured with 40 cores, see gpu_shared.inc
#define FILL_CORE 819                   // the same for one core
#define WAIT_SPIN_NS 20000
#define WAIT_MS 1000

#define GPU_TARGET 1
#define GPU_BLOB_TEXT "the GPU: this is no kernel of this compiler for Metal"
#include "gpu_shared.inc"

#define STAGE_DISPATCH (1 << 27)
#define STAGE_BLIT (1 << 28)
#define FAMILY_APPLE8 1008              // the first one with a 64-bit atomic minimum
#define LANGUAGE ((4 << 16) + 0)

// A flight: the objects and the memory of a batch
#define FLIGHT_STATE 0                  // 0 = free, 1 = open, 2 = on its way
#define FLIGHT_COUNT 4                  // 32 bits each: launches, copies, extra objects, memory touched since the barrier
#define FLIGHT_NCOPIES 8
#define FLIGHT_NEXTRA 12
#define FLIGHT_TOUCHED 16
#define FLIGHT_USED 20                  // bytes of its memory, a multiple of 64
#define FLIGHT_TICKET 24
#define FLIGHT_ALLOCATOR 32
#define FLIGHT_COMMANDS 40
#define FLIGHT_ENCODER 48
#define FLIGHT_TABLE 56
#define FLIGHT_BUFFER 64
#define FLIGHT_HOST 72                  // address of its memory here
#define FLIGHT_THERE 80                 // and on the GPU
#define FLIGHT_PIPE 88                  // the pipeline that was set last
#define FLIGHT_MIXED 96                 // 1 = there were others
#define FLIGHT_OPS 104                  // operations of all launches, a double
#define FLIGHT_NS 112                   // their expected time, a double
#define FLIGHT_LIST 128
#define FLIGHT_COPIES (FLIGHT_LIST + BATCH_LAUNCHES * LAUNCH_BYTES)
#define FLIGHT_EXTRA (FLIGHT_COPIES + BATCH_COPIES * COPY_BYTES)
#define FLIGHT_TOUCH (FLIGHT_EXTRA + BATCH_EXTRA * 8)
#define FLIGHT_BYTES (FLIGHT_TOUCH + TOUCHED_MAX * TOUCH_BYTES)

// Memory outside of blocks
#define COPY_HOST 0
#define COPY_SIZE 8
#define COPY_HERE 16                    // its copy, address here and on the GPU
#define COPY_THERE 24
#define COPY_AS 32
#define COPY_WRITTEN 40                 // 1 = a kernel of the batch writes it
#define COPY_BYTES 48
#define AS_READ 0                       // what the memory held at the launch. Nobody writes the copy
#define AS_BACK 1                       // kernels write the copy. It goes back when the batch has ended; until then it counts
#define AS_PAGES 2                      // no copy: whole pages of the memory itself

#define TOUCH_START 0
#define TOUCH_END 8
#define TOUCH_WRITTEN 16
#define TOUCH_BYTES 24

.if FLIGHT_BYTES > 0xFFFF
.error "a flight is too large for the steps through the table"
.endif
.zerofill __DATA, __bss, _rt__gpu_flights, FLIGHTS * FLIGHT_BYTES, 7
.private_extern _rt__gpu_flights
.globl _rt__gpu_flights

// Reports about batches: an object that Metal calls (a block without captures) and what we want to know
#define FEEDS 128
#define FEED_ISA 0
#define FEED_FLAGS 8
#define FEED_INVOKE 16
#define FEED_DESCRIPTOR 24
#define FEED_WAITING 32                 // 1 = Metal will still call it
#define FEED_TICKET 40
#define FEED_PIPE 48                    // the pipeline whose price it tells, 0 = the batch had several
#define FEED_OPS 56                     // operations, a double
#define FEED_BYTES 64
.zerofill __DATA, __bss, _rt__gpu_feeds, FEEDS * FEED_BYTES, 7
.private_extern _rt__gpu_feeds
.globl _rt__gpu_feeds

// ---- messages to objects ------------------------------------------------------------------------------------------------------
// The functions of the language of Metal, then the names of all messages
#define SELS_TABLE _rt__gpu_sels
#include "objc.inc"
MESSAGE alloc, "alloc"
MESSAGE init, "init"
MESSAGE string, "stringWithUTF8String:"
MESSAGE append, "stringByAppendingString:"
MESSAGE utf8, "UTF8String"
MESSAGE describe, "localizedDescription"
MESSAGE responds, "respondsToSelector:"
MESSAGE queue, "newMTL4CommandQueue"
MESSAGE event, "newSharedEvent"
MESSAGE allocator, "newCommandAllocator"
MESSAGE commands, "newCommandBuffer"
MESSAGE set, "newResidencySetWithDescriptor:error:"
MESSAGE table, "newArgumentTableWithDescriptor:error:"
MESSAGE buffer, "newBufferWithLength:options:"
MESSAGE nocopy, "newBufferWithBytesNoCopy:length:options:deallocator:"
MESSAGE library, "newLibraryWithSource:options:error:"
MESSAGE pipeline, "newComputePipelineStateWithFunction:error:"
MESSAGE function, "newFunctionWithName:"
MESSAGE family, "supportsFamily:"
MESSAGE name, "name"
MESSAGE working_set, "recommendedMaxWorkingSetSize"
MESSAGE most, "maxTotalThreadsPerThreadgroup"
MESSAGE math_mode, "setMathMode:"
MESSAGE math_functions, "setMathFloatingPointFunctions:"
MESSAGE language, "setLanguageVersion:"
MESSAGE max_buffers, "setMaxBufferBindCount:"
MESSAGE address, "setAddress:atIndex:"
MESSAGE add, "addAllocation:"
MESSAGE remove, "removeAllocation:"
MESSAGE commit, "commit"
MESSAGE resident, "requestResidency"
MESSAGE add_set, "addResidencySet:"
MESSAGE send, "commit:count:"
MESSAGE send_options, "commit:count:options:"
MESSAGE signal, "signalEvent:value:"
MESSAGE begin, "beginCommandBufferWithAllocator:"
MESSAGE end_commands, "endCommandBuffer"
MESSAGE encoder, "computeCommandEncoder"
MESSAGE set_pipeline, "setComputePipelineState:"
MESSAGE set_table, "setArgumentTable:"
MESSAGE dispatch, "dispatchThreads:threadsPerThreadgroup:"
MESSAGE barrier, "barrierAfterEncoderStages:beforeEncoderStages:visibilityOptions:"
MESSAGE queue_barrier, "barrierAfterQueueStages:beforeStages:visibilityOptions:"
MESSAGE fill, "fillBuffer:range:value:"
MESSAGE end_encoding, "endEncoding"
MESSAGE reset, "reset"
MESSAGE signaled, "signaledValue"
MESSAGE wait, "waitUntilSignaledValue:timeoutMS:"
MESSAGE contents, "contents"
MESSAGE gpu_address, "gpuAddress"
MESSAGE feedback, "addFeedbackHandler:"
MESSAGE error, "error"
MESSAGE start_time, "GPUStartTime"
MESSAGE end_time, "GPUEndTime"
MESSAGE held, "allocatedSize"
MESSAGE number, "intValue"
MESSAGE url, "fileURLWithPath:"
MESSAGE set_name, "setName:"
MESSAGE set_library, "setLibrary:"
MESSAGE set_function, "setComputeFunctionDescriptor:"
MESSAGE archive, "newArchiveWithURL:error:"
MESSAGE archived, "newComputePipelineStateWithDescriptor:error:"
MESSAGE configuration, "setConfiguration:"
MESSAGE serializer, "newPipelineDataSetSerializerWithDescriptor:"
MESSAGE set_serializer, "setPipelineDataSetSerializer:"
MESSAGE compiler, "newCompilerWithDescriptor:error:"
MESSAGE compile, "newComputePipelineStateWithDescriptor:compilerTaskOptions:error:"
MESSAGE serialize, "serializeAsArchiveAndFlushToURL:error:"
.if Lmessages > SELS_MAX
.error "more messages than places for them"
.endif

// Addresses of tables in a flight; its size is no small number for the assembler
.macro IN_FLIGHT reg, flight, offset
    add \reg, \flight, #(\offset) & 0xFFF000
    add \reg, \reg, #(\offset) & 0xFFF
.endm
.macro NEXT_FLIGHT reg, tmp
    mov \tmp, #FLIGHT_BYTES
    add \reg, \reg, \tmp
.endm

OBJC_ROUTINES

// ---- loading Metal ---------------------------------------------------------------------------------------------------------------
.section __TEXT,__cstring,cstring_literals
Lpath_metal: .asciz "/System/Library/Frameworks/Metal.framework/Metal"
Lname_device: .asciz "MTLCreateSystemDefaultDevice"
Lclass_string: .asciz "NSString"
Lclass_options: .asciz "MTLCompileOptions"
Lclass_set: .asciz "MTLResidencySetDescriptor"
Lclass_table: .asciz "MTL4ArgumentTableDescriptor"
Lclass_commit: .asciz "MTL4CommitOptions"
Lclass_url: .asciz "NSURL"
Lpath_iokit: .asciz "/System/Library/Frameworks/IOKit.framework/IOKit"
Lname_matching: .asciz "IOServiceMatching"
Lname_service: .asciz "IOServiceGetMatchingService"
Lname_property: .asciz "IORegistryEntryCreateCFProperty"
Lname_gone: .asciz "IOObjectRelease"
Lname_gpu: .asciz "AGXAccelerator"
Lname_cores: .asciz "gpu-core-count"
Lname_memory: .asciz "hw.memsize"
Lclass_function: .asciz "MTL4LibraryFunctionDescriptor"
Lclass_pipeline: .asciz "MTL4ComputePipelineDescriptor"
Lclass_serializer: .asciz "MTL4PipelineDataSetSerializerDescriptor"
Lclass_compiler: .asciz "MTL4CompilerDescriptor"
Lfile_name: .asciz "%s/%016llx%016llx-%s.gpu"
Lfile_new: .asciz "%s.%d"
Lname_block: .asciz "_NSConcreteGlobalBlock"
Lwhy_metal: .asciz "Metal cannot be loaded"
Lwhy_device: .asciz "this computer has no GPU that programs can use"
Lwhy_old: .asciz "kernels need macOS 26 or later"
Lwhy_objects: .asciz "the GPU gave no queue"
Ldefine_old: .asciz "#define NO_ULONG_MIN\n"

.section __DATA,__const
.p2align 3
l_gpu_block_descriptor:
.quad 0, 32

// rt__gpu_device() -> the device, 0 = there is no GPU
.private_extern _rt__gpu_device
FUNC rt__gpu_device
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _rt_gpu_open
    ADDRESS x9, _rt__gpu
    ldr x9, [x9, #GPU_DEVICE]
    cmp w0, #0
    csel x0, x9, xzr, eq
    ldp x29, x30, [sp], #16
    ret

// Fills the state. x19 = state -> x0 = 0, or the text that says why there is no GPU
LOCAL Lopen
    ENTER_10
    bl Lobjc_open
    cbz x0, 91f
    ADDRESS x0, Lpath_metal
    mov x1, #1
    bl _dlopen
    cbz x0, 91f
    ADDRESS x1, Lname_device
    bl _dlsym
    cbz x0, 91f
    mov x21, x0
    CALL_OBJC SELS_PUSH
    mov x20, x0
    blr x21
    cbz x0, 92f
    str x0, [x19, #GPU_DEVICE]
    mov x21, x0
    adrp x9, _rt__gpu_sels@PAGE
    add x9, x9, _rt__gpu_sels@PAGEOFF
    ldr x2, [x9, #SEL_queue]
    SEND responds
    tst w0, #0xFF
    b.eq 93f
    mov x0, x21
    SEND queue
    str x0, [x19, #GPU_QUEUE]
    mov x22, x0
    cbz x0, 94f
    mov x0, x21
    SEND event
    str x0, [x19, #GPU_EVENT]
    cbz x0, 94f
    ADDRESS x0, Lclass_set
    bl Lnew
    mov x2, x0
    mov x3, #0
    mov x0, x21
    SEND set
    str x0, [x19, #GPU_SET]
    cbz x0, 94f
    mov x2, x0
    mov x0, x22
    SEND add_set
    ADDRESS x0, Lclass_options
    bl Lnew
    str x0, [x19, #GPU_OPTIONS]
    mov x23, x0
    mov x2, #0                          // safe
    SEND math_mode
    mov x0, x23
    mov x2, #1                          // precise
    SEND math_functions
    mov x0, x23
    mov x2, #LANGUAGE & 0xFFFF
    movk x2, #LANGUAGE >> 16, lsl #16
    SEND language
    mov x0, x21
    mov x2, #FAMILY_APPLE8
    SEND family
    tst w0, #0xFF
    cset w9, eq
    str w9, [x19, #GPU_OLD]
    mov x0, x21
    SEND name
    cbz x0, 3f
    SEND utf8
    mov x1, x0
    cbz x0, 3f
    add x0, x19, #GPU_NAME
    mov x2, #GPU_NAME_MAX
    bl _strlcpy
3:  bl Lreports_begin
    adrp x0, Lblock_gone@PAGE
    add x0, x0, Lblock_gone@PAGEOFF
    bl _rt_block_hook
    ADDRESS x0, _rt_gpu_leave
    bl _rt_fail_hook
    bl Lcores
    mov x9, #FILL_CORE
    mul x0, x0, x9
    mov x9, #PART_ROUNDS
    cmp x0, #0
    csel x0, x9, x0, eq
    ADDRESS x9, _rt__gpu + GPU_FILL
    str x0, [x9]
    mov x0, #0
    mov x1, #0
    adrp x2, Lforked@PAGE
    add x2, x2, Lforked@PAGEOFF
    bl _pthread_atfork
    mov x0, x20
    CALL_OBJC SELS_POP
    mov x0, #0
    b 99f
91: ADDRESS x0, Lwhy_metal
    b 99f
92: ADDRESS x21, Lwhy_device
    b 95f
93: ADDRESS x21, Lwhy_old
    b 95f
94: ADDRESS x21, Lwhy_objects
95: mov x0, x20
    CALL_OBJC SELS_POP
    mov x0, x21
99: LEAVE_10
    ret

// -> x0 = cores of the GPU, 0 = the system does not tell. A pool is open
LOCAL Lcores
    ENTER_10
    mov x26, #0
    ADDRESS x0, Lpath_iokit
    mov x1, #1
    bl _dlopen
    cbz x0, 9f
    mov x19, x0
    ADDRESS x1, Lname_matching
    bl _dlsym
    mov x20, x0
    mov x0, x19
    ADDRESS x1, Lname_service
    bl _dlsym
    mov x21, x0
    mov x0, x19
    ADDRESS x1, Lname_property
    bl _dlsym
    mov x22, x0
    mov x0, x19
    ADDRESS x1, Lname_gone
    bl _dlsym
    mov x23, x0
    cbz x20, 9f
    cbz x21, 9f
    cbz x22, 9f
    ADDRESS x0, Lname_gpu
    blr x20
    mov x1, x0
    mov x0, #0
    blr x21                             // takes the description with it
    cbz w0, 9f
    mov w24, w0
    ADDRESS x0, Lclass_string
    bl Lclass
    ADDRESS x2, Lname_cores
    SEND string
    mov x1, x0
    mov w0, w24
    mov x2, #0
    mov w3, #0
    blr x22
    mov x25, x0
    cbz x0, 1f
    SEND number
    and x26, x0, #0x3FF
    mov x0, x25
    CALL_OBJC SELS_RELEASE
1:  cbz x23, 9f
    mov w0, w24
    blr x23
9:  mov x0, x26
    LEAVE_10
    ret

// ---- reports of the system about batches ---------------------------------------------------------------------------------------------
LOCAL Lreports_begin
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x0, #-2                         // in all libraries
    ADDRESS x1, Lname_block
    bl _dlsym                           // 0 = no reports: nobody knows prices, and an error of the GPU has no text
    ADDRESS x9, _rt__gpu_feeds
    movz w11, #0x1000, lsl #16          // an object that needs no copy
    adrp x12, Lreport@PAGE
    add x12, x12, Lreport@PAGEOFF
    ADDRESS x13, l_gpu_block_descriptor
    mov w14, #FEEDS
1:  str x0, [x9, #FEED_ISA]
    str x11, [x9, #FEED_FLAGS]
    stp x12, x13, [x9, #FEED_INVOKE]
    add x9, x9, #FEED_BYTES
    subs w14, w14, #1
    b.ne 1b
    ldp x29, x30, [sp], #16
    ret

// Metal calls this on a thread of its own when a batch has ended: x0 = our object, x1 = the report
LOCAL Lreport
    ENTER_6
    str d8, [sp, #-16]!
    mov x19, x0
    mov x20, x1
    mov x0, x20
    SEND error
    cbz x0, 1f
    bl Lerror_text
    ADDRESS x9, _rt__gpu
    add x9, x9, #GPU_LOST
    ldr x10, [x19, #FEED_TICKET]
    ldumaxl x10, x10, [x9]
    b 5f
1:  ldr x21, [x19, #FEED_PIPE]
    mov x0, x20
    SEND end_time
    fmov d8, d0
    mov x0, x20
    SEND start_time
    fsub d0, d8, d0
    ADDRESS x9, l_gpu_numbers
    ldr d1, [x9, #NUMBER_SECOND]
    fmul d0, d0, d1                     // ns
    fcvtzs x9, d0
    ADDRESS x10, _rt__gpu + GPU_BUSY
    ldadd x9, x9, [x10]
    ADDRESS x9, l_gpu_numbers
    cbz x21, 5f
    ldr d1, [x19, #FEED_OPS]
    fdiv d1, d0, d1                     // for an operation
    fcmp d1, #0.0
    b.le 5f
    ldr d2, [x21, #PIPE_PRICE]
    ldr d3, [x9, #NUMBER_MEASURE]
    fcmp d0, d3
    b.lt 2f
    fcmp d2, #0.0
    b.eq 4f
    fcmp d1, d2
    b.ge 4f                             // dearer than before: that counts at once
    b 3f
2:  fcmp d2, d1                         // sending alone is dear, so this is only a limit
    b.le 5f
3:  fmov d3, #3.0                       // cheaper: a quarter of the way
    fmadd d1, d2, d3, d1
    fmov d3, #0.25
    fmul d1, d1, d3
4:  str d1, [x21, #PIPE_PRICE]
5:  add x9, x19, #FEED_WAITING
    stlr xzr, [x9]
    ldr d8, [sp], #16
    LEAVE_6
    ret

// x0 = object with a description: its text becomes the text of the last error
LOCAL Lerror_text
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    SEND describe
    cbz x0, 1f
    SEND utf8
    cbz x0, 1f
    mov x1, x0
    ADDRESS x0, _rt__gpu
    add x0, x0, #GPU_TEXT
    mov x2, #GPU_TEXT_MAX
    bl _strlcpy
1:  ldp x29, x30, [sp], #16
    ret

// ---- kernels -------------------------------------------------------------------------------------------------------------------------
// x0 = pipeline: compiles its text if nobody has. No lock is held; one text at a time -> w0 = 1. When the compiler of the
// system does not take the text: 0 if x1 = 1, else the task fails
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
    mov x21, #0                         // what is wrong
    ldr x9, [x20, #PIPE_OBJECT]
    cbnz x9, 9f
    ldr x9, [x20, #PIPE_REFUSED]
    tst x9, x27
    b.ne 92f                            // it would take as long as the first time and end the same way
    CALL_OBJC SELS_PUSH
    mov x22, x0
    bl Llibrary
    mov x23, x0
    cbz x0, 7f
    ldr x9, [x19, #GPU_FOLDER]
    cbz x9, 2f
    bl Larchived
    mov x25, x0
    cbnz x0, 4f
2:  ADDRESS x0, Lclass_string
    bl Lclass
    ldr x2, [x20, #PIPE_NAME]
    SEND string
    mov x2, x0
    mov x0, x23
    SEND function
    mov x24, x0
    cbz x0, 6f
    mov x2, x0
    str xzr, [sp, #-16]!
    mov x3, sp
    ldr x0, [x19, #GPU_DEVICE]
    SEND pipeline
    mov x25, x0
    ldr x26, [sp], #16
    mov x0, x24
    CALL_OBJC SELS_RELEASE
    cbz x25, 5f
4:  mov x0, x25
    SEND most
    str x0, [x20, #PIPE_MOST]
    add x9, x20, #PIPE_OBJECT
    stlr x25, [x9]
    ldr x0, [x20, #PIPE_TEXT]
    str xzr, [x20, #PIPE_TEXT]
    bl _free
    b 8f
5:  mov x0, x26
    cbz x0, 7f
    bl Lerror_text
    b 7f
6:  ADDRESS x1, Lbad_function
    add x0, x19, #GPU_TEXT
    mov x2, #GPU_TEXT_MAX
    bl _strlcpy
7:  mov x21, #1
    str x21, [x20, #PIPE_REFUSED]
8:  mov x0, x22
    CALL_OBJC SELS_POP
9:  bics xzr, x21, x27
    b.ne 91f
    eor x21, x21, #1
93: add x0, x19, #GPU_COMPILE
    bl _os_unfair_lock_unlock
    bl _rt_block_end
    mov x0, x21
    LEAVE_10
    ret
92: mov x21, #0
    b 93b
91: sub sp, sp, #GPU_TEXT_MAX           // the text goes along, the lock does not
    mov x21, sp
    ADDRESS x2, Lbad_text
    add x9, x19, #GPU_TEXT
    str x9, [sp, #-16]!
    mov x0, x21
    mov x1, #GPU_TEXT_MAX
    bl _snprintf
    add x0, x19, #GPU_COMPILE
    bl _os_unfair_lock_unlock
    bl _rt_block_end
    mov x0, x21
    bl Lraise

// x20 = pipeline, x19 = state, the lock of the compiler is held -> x0 = library with its text, 0 = it is wrong
LOCAL Llibrary
    ENTER_6
    ldp x21, x22, [x20, #PIPE_KEY]
    ldr x23, [x19, #GPU_LIBRARY]
    ldp x9, x10, [x19, #GPU_LIBRARY_KEY]
    cmp x9, x21
    ccmp x10, x22, #0, eq
    ccmp x23, #0, #4, eq
    b.ne 3f                             // the last one: several kernels can stand in one text
    ADDRESS x0, Lclass_string
    bl Lclass
    ldr x2, [x20, #PIPE_TEXT]
    SEND string
    ldr w9, [x19, #GPU_OLD]
    cbz w9, 1f
    mov x24, x0
    ADDRESS x0, Lclass_string
    bl Lclass
    ADDRESS x2, Ldefine_old
    SEND string
    mov x2, x24
    SEND append
1:  mov x2, x0
    ldr x3, [x19, #GPU_OPTIONS]
    str xzr, [sp, #-16]!
    mov x4, sp
    ldr x0, [x19, #GPU_DEVICE]
    SEND library
    ldr x24, [sp], #16
    cbz x0, 2f
    ldr x9, [x19, #GPU_LIBRARY]
    str x0, [x19, #GPU_LIBRARY]
    stp x21, x22, [x19, #GPU_LIBRARY_KEY]
    mov x23, x0
    mov x0, x9
    cbz x0, 3f
    CALL_OBJC SELS_RELEASE
    b 3f
2:  mov x23, #0
    mov x0, x24
    cbz x0, 3f
    bl Lerror_text
3:  mov x0, x23
    LEAVE_6
    ret

// ---- compiled kernels on disk ------------------------------------------------------------------------------------------------------
// The system keeps what it has compiled, but a new process waits 5 to 20 ms for it; an archive takes less than one. The code of
// the system that reads an archive breaks down on a damaged one, so each file ends with a mark and a hash that we test before
#define SEAL_BYTES 40
#define SEAL_MARK 0x6C61655368737552    // "RushSeal"
#define ARCHIVE_MOST (64 << 20)
#define NAME_ROOM 1024
#define ARCHIVE_ARGS 0
#define ARCHIVE_OBJECTS 32              // to be released
#define ARCHIVE_PATH 96
#define ARCHIVE_NEW (ARCHIVE_PATH + NAME_ROOM)
#define ARCHIVE_BYTES (ARCHIVE_NEW + NAME_ROOM + 32)

// rt_gpu_archive(folder) -> keeps compiled kernels in this folder from now on, 0 = nowhere. C string, copied. The folder exists
// and belongs to the user alone: what lies there runs on the GPU. Where nothing can be written, nothing is kept
FUNC rt_gpu_archive
    PROBE
    ENTER_6
    ADDRESS x19, _rt__gpu
    cbz x0, 1f
    bl _strdup
1:  mov x20, x0
    add x0, x19, #GPU_COMPILE
    bl _os_unfair_lock_lock
    ldr x21, [x19, #GPU_FOLDER]
    str x20, [x19, #GPU_FOLDER]
    add x0, x19, #GPU_COMPILE
    bl _os_unfair_lock_unlock
    mov x0, x21
    bl _free
    LEAVE_6
    ret

// x0 = library with the function, x20 = pipeline, x19 = state, the lock of the compiler is held -> x0 = object from the folder, or
// compiled and put there, 0 = none
LOCAL Larchived
    ENTER_10
    sub sp, sp, #ARCHIVE_BYTES
    mov x28, sp
    mov x21, x0
    mov x25, #0
    stp xzr, xzr, [x28, #ARCHIVE_OBJECTS]
    stp xzr, xzr, [x28, #ARCHIVE_OBJECTS + 16]
    stp xzr, xzr, [x28, #ARCHIVE_OBJECTS + 32]
    stp xzr, xzr, [x28, #ARCHIVE_OBJECTS + 48]
    ldr x9, [x19, #GPU_FOLDER]
    ldp x10, x11, [x20, #PIPE_KEY]
    ldr x12, [x20, #PIPE_NAME]
    stp x9, x10, [x28]
    stp x11, x12, [x28, #16]
    add x0, x28, #ARCHIVE_PATH
    mov x1, #NAME_ROOM
    ADDRESS x2, Lfile_name
    bl _snprintf
    cmp w0, #NAME_ROOM
    b.hs 8f
    ADDRESS x0, Lclass_string
    bl Lclass
    ldr x2, [x20, #PIPE_NAME]
    SEND string
    mov x22, x0
    ADDRESS x0, Lclass_function
    bl Lnew
    str x0, [x28, #ARCHIVE_OBJECTS]
    mov x23, x0
    mov x2, x22
    SEND set_name
    mov x0, x23
    mov x2, x21
    SEND set_library
    ADDRESS x0, Lclass_pipeline
    bl Lnew
    str x0, [x28, #ARCHIVE_OBJECTS + 8]
    mov x22, x0
    mov x2, x23
    SEND set_function
    add x0, x28, #ARCHIVE_PATH
    mov x1, #0
    bl Lseal
    cbz w0, 1f
    add x0, x28, #ARCHIVE_PATH
    bl Lurl
    mov x2, x0
    mov x3, #0
    ldr x0, [x19, #GPU_DEVICE]
    SEND archive
    str x0, [x28, #ARCHIVE_OBJECTS + 16]
    mov x2, x22
    mov x3, #0
    SEND archived                       // no object, no answer
    mov x25, x0
    cbnz x0, 8f                         // else it was made for another system or another GPU
1:  ADDRESS x0, Lclass_serializer
    bl Lnew
    str x0, [x28, #ARCHIVE_OBJECTS + 24]
    mov x23, x0
    mov x2, #2                          // keep what the compiler made
    SEND configuration
    mov x2, x23
    ldr x0, [x19, #GPU_DEVICE]
    SEND serializer
    str x0, [x28, #ARCHIVE_OBJECTS + 32]
    mov x23, x0
    cbz x0, 8f
    ADDRESS x0, Lclass_compiler
    bl Lnew
    str x0, [x28, #ARCHIVE_OBJECTS + 40]
    mov x24, x0
    mov x2, x23
    SEND set_serializer
    mov x2, x24
    mov x3, #0
    ldr x0, [x19, #GPU_DEVICE]
    SEND compiler
    str x0, [x28, #ARCHIVE_OBJECTS + 48]
    mov x2, x22
    mov x3, #0
    mov x4, #0
    SEND compile
    mov x25, x0
    cbz x0, 8f
    // Under another name first: nobody finds half a file
    bl _getpid
    add x9, x28, #ARCHIVE_PATH
    stp x9, x0, [x28]
    add x0, x28, #ARCHIVE_NEW
    mov x1, #NAME_ROOM + 32
    ADDRESS x2, Lfile_new
    bl _snprintf
    add x0, x28, #ARCHIVE_NEW
    bl Lurl
    mov x2, x0
    mov x3, #0
    mov x0, x23
    SEND serialize
    tst w0, #0xFF
    b.eq 7f
    add x0, x28, #ARCHIVE_NEW
    mov x1, #1
    bl Lseal
    cbz w0, 7f
    add x0, x28, #ARCHIVE_NEW
    add x1, x28, #ARCHIVE_PATH
    bl _rename
    cbz w0, 8f
7:  add x0, x28, #ARCHIVE_NEW
    bl _unlink
8:  mov x21, #0
9:  add x9, x28, #ARCHIVE_OBJECTS
    ldr x0, [x9, x21, lsl #3]
    CALL_OBJC SELS_RELEASE
    add x21, x21, #1
    cmp x21, #7
    b.lo 9b
    mov x0, x25
    mov sp, x29
    LEAVE_10
    ret

// x0 = path -> x0 = NSURL
LOCAL Lurl
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x0, [sp, #16]
    ADDRESS x0, Lclass_string
    bl Lclass
    ldr x2, [sp, #16]
    SEND string
    str x0, [sp, #16]
    ADDRESS x0, Lclass_url
    bl Lclass
    ldr x2, [sp, #16]
    SEND url
    ldp x29, x30, [sp], #32
    ret

// x0 = path, x1 = 1: puts mark and hash behind the end of the file, 0: tests them -> w0 = 1 good. A file that others own or may
// change is not good
#define SEAL_STAT 0
#define SEAL_HASH 144
#define SEAL_TAIL 176
LOCAL Lseal
    ENTER_10
    sub sp, sp, #224
    mov x20, x1
    mov x23, #0                         // the content
    mov x24, #0                         // good
    cmp x1, #0
    movz w9, #0x104                     // no link, and no waiting at a pipe
    movk w9, #0x100, lsl #16            // closed in other programs
    add w10, w9, #0xA                   // read, write and append
    csel w1, w10, w9, ne
    bl _open
    mov w21, w0
    tbnz w0, #31, 9f
    mov x1, sp
    bl _fstat
    cbnz w0, 8f
    ldrh w9, [sp, #SEAL_STAT + 4]
    and w10, w9, #0xF000
    cmp w10, #0x8000
    b.ne 8f                             // no file
    mov w10, #0x12
    tst w9, w10
    b.ne 8f                             // the group or all may write
    bl _geteuid
    ldr w9, [sp, #SEAL_STAT + 16]
    cmp w0, w9
    b.ne 8f
    ldr x22, [sp, #SEAL_STAT + 96]
    cmp x22, #SEAL_BYTES
    b.lt 8f
    mov x9, #ARCHIVE_MOST
    cmp x22, x9
    b.gt 8f
    mov x0, x22
    bl _malloc
    mov x23, x0
    cbz x0, 8f
    mov w0, w21
    mov x1, x23
    mov x2, x22
    bl _read
    cmp x0, x22
    b.ne 8f
    cbnz x20, 1f
    sub x22, x22, #SEAL_BYTES
1:  mov x0, x23
    mov x1, x22
    add x2, sp, #SEAL_HASH
    bl _CC_SHA256
    movz x25, #SEAL_MARK & 0xFFFF
    movk x25, #(SEAL_MARK >> 16) & 0xFFFF, lsl #16
    movk x25, #(SEAL_MARK >> 32) & 0xFFFF, lsl #32
    movk x25, #SEAL_MARK >> 48, lsl #48
    cbnz x20, 2f
    add x9, x23, x22
    ldr x10, [x9], #8
    cmp x10, x25
    b.ne 8f
    mov x0, x9
    add x1, sp, #SEAL_HASH
    mov x2, #32
    bl _memcmp
    cbnz w0, 8f
    mov x24, #1
    b 8f
2:  str x25, [sp, #SEAL_TAIL]
    ldp q0, q1, [sp, #SEAL_HASH]
    stur q0, [sp, #SEAL_TAIL + 8]
    stur q1, [sp, #SEAL_TAIL + 24]
    mov w0, w21
    add x1, sp, #SEAL_TAIL
    mov x2, #SEAL_BYTES
    bl _write
    cmp x0, #SEAL_BYTES
    cset x24, eq
8:  mov w0, w21
    bl _close
    mov x0, x23
    bl _free
9:  mov x0, x24
    mov sp, x29
    LEAVE_10
    ret

// ---- memory ---------------------------------------------------------------------------------------------------------------------------
#define BLOCK_OBJECT 0                  // record of a block that the GPU knows, its address stands in BLOCK_GPU
#define BLOCK_THERE 8
#define BLOCK_RECORD 16

// x0 = start, x1 = bytes, whole pages -> x0 = object of Metal, x1 = address on the GPU; 0 = the system refuses.
// x19 = state, the lock is held
LOCAL Lpages
    ENTER_6
    mov x2, x0
    mov x3, x1
    mov x4, #0
    mov x5, #0
    ldr x0, [x19, #GPU_DEVICE]
    SEND nocopy
    cbz x0, 1f
    bl Lresident
1:  LEAVE_6
    ret

// x0 = object of Metal with memory: the GPU can reach it from the next batch on -> x0 stays, x1 = address there
LOCAL Lresident
    ENTER_6
    mov x20, x0
    ldr x0, [x19, #GPU_SET]
    mov x2, x20
    SEND add
    mov w9, #1
    str w9, [x19, #GPU_SET_CHANGED]
    mov x0, x20
    SEND gpu_address
    mov x1, x0
    mov x0, x20
    LEAVE_6
    ret

// x0 = object: it is not used any more
LOCAL Lnot_resident
    ENTER_6
    mov x20, x0
    ldr x0, [x19, #GPU_SET]
    mov x2, x20
    SEND remove
    mov w9, #1
    str w9, [x19, #GPU_SET_CHANGED]
    mov x0, x20
    CALL_OBJC SELS_RELEASE
    LEAVE_6
    ret

// x0 = start, x1 = bytes, x2 = word of a block that the GPU does not know yet; the lock is held
// -> x0 = its record, 0 = the system refuses
LOCAL Lblock_new
    ENTER_6
    mov x20, x2
    bl Lpages
    cbz x0, 9f
    mov x21, x0
    mov x22, x1
    mov x0, #BLOCK_RECORD
    bl _malloc
    cbz x0, 8f
    stp x21, x22, [x0]
    str x0, [x20]
    b 9f
8:  mov x0, x21
    bl Lnot_resident
    mov x0, #0
9:  LEAVE_6
    ret

// The runtime calls this before a block goes back to the system: x0 = our record. No launch uses it any more: the code waits
// before a region ends, and rt_gpu_leave when a task fails
LOCAL Lblock_gone
    PROBE_DEEP
    ENTER_6
    ADDRESS x19, _rt__gpu
    mov x20, x0
    ldr w9, [x19, #GPU_STATE]
    cmp w9, #1
    b.ne 9f                             // the copy of a process: the objects are not ours
    CALL_OBJC SELS_PUSH
    mov x21, x0
    LOCK_GPU
    ldr x0, [x20, #BLOCK_OBJECT]
    bl Lnot_resident
    ldr x0, [x19, #GPU_SET]
    SEND commit                         // the pages have to be free when this returns
    UNLOCK_GPU
    mov x0, x20
    bl _free
    mov x0, x21
    CALL_OBJC SELS_POP
9:  LEAVE_6
    ret

// ---- flights -----------------------------------------------------------------------------------------------------------------------------
// Opens a batch. x19 = state, the lock is held -> x0 = flight; 0 = all are on their way, x1 = ticket to wait for, or 0 when
// Metal gives no objects
LOCAL Lflight_open
    ENTER_10
    ADDRESS x20, _rt__gpu_flights
    mov w21, #FLIGHTS
    mov x22, #-1                        // lowest ticket
1:  ldr w9, [x20, #FLIGHT_STATE]
    cbz w9, 2f
    ldr x10, [x20, #FLIGHT_TICKET]
    cmp x10, x22
    csel x22, x10, x22, lo
    NEXT_FLIGHT x20, x9
    subs w21, w21, #1
    b.ne 1b
    mov x0, #0
    mov x1, x22
    LEAVE_10
    ret
2:  CALL_OBJC SELS_PUSH
    mov x21, x0
    ldr x0, [x20, #FLIGHT_ALLOCATOR]
    ldr x9, [x20, #FLIGHT_COMMANDS]
    cbz x9, 3f
    SEND reset
    b 4f
3:  bl Lflight_make
    cbz x0, 8f
4:  ldr x0, [x20, #FLIGHT_COMMANDS]
    ldr x2, [x20, #FLIGHT_ALLOCATOR]
    SEND begin
    ldr x0, [x20, #FLIGHT_COMMANDS]
    SEND encoder
    cbz x0, 8f
    CALL_OBJC SELS_RETAIN               // it is used by several launches
    str x0, [x20, #FLIGHT_ENCODER]
    ldr x2, [x20, #FLIGHT_TABLE]
    SEND set_table
    ldr x0, [x20, #FLIGHT_ENCODER]
    mov x2, #STAGE_DISPATCH + STAGE_BLIT
    mov x3, #STAGE_DISPATCH + STAGE_BLIT
    mov x4, #1
    SEND queue_barrier                  // batches would overlap otherwise
    mov w9, #1
    str w9, [x20, #FLIGHT_STATE]
    str wzr, [x20, #FLIGHT_COUNT]
    stp wzr, wzr, [x20, #FLIGHT_NCOPIES]
    str wzr, [x20, #FLIGHT_TOUCHED]
    mov w9, #64                         // the first bytes say whether the batch has reached its end
    str w9, [x20, #FLIGHT_USED]
    stp xzr, xzr, [x20, #FLIGHT_PIPE]
    stp xzr, xzr, [x20, #FLIGHT_OPS]
    ldr x9, [x20, #FLIGHT_HOST]
    str xzr, [x9]
    str x20, [x19, #GPU_FLIGHT]
    mov x0, x21
    CALL_OBJC SELS_POP
    mov x0, x20
    LEAVE_10
    ret
8:  mov x0, x21
    CALL_OBJC SELS_POP
    mov x0, #0
    mov x1, #0
    LEAVE_10
    ret

// x20 = flight: its objects. x0 = 0 when something is missing
LOCAL Lflight_make
    ENTER_6
    ldr x21, [x19, #GPU_DEVICE]
    mov x0, x21
    SEND allocator
    str x0, [x20, #FLIGHT_ALLOCATOR]
    cbz x0, 9f
    ADDRESS x0, Lclass_table
    bl Lnew
    mov x22, x0
    mov x2, #1
    SEND max_buffers
    mov x0, x21
    mov x2, x22
    mov x3, #0
    SEND table
    str x0, [x20, #FLIGHT_TABLE]
    cbz x0, 9f
    mov x0, x22
    CALL_OBJC SELS_RELEASE
    mov x0, x21
    mov x2, #FLIGHT_MEMORY
    mov x3, #0
    SEND buffer
    str x0, [x20, #FLIGHT_BUFFER]
    cbz x0, 9f
    bl Lresident
    str x1, [x20, #FLIGHT_THERE]
    SEND contents
    str x0, [x20, #FLIGHT_HOST]
    mov x0, x21
    SEND commands
    str x0, [x20, #FLIGHT_COMMANDS]
9:  LEAVE_6
    ret

// Sends the open batch. x19 = state, the lock is held
LOCAL Lsend
    ldr x9, [x19, #GPU_FLIGHT]
    cbnz x9, 1f
    ret
1:  ENTER_10
    sub sp, sp, #16
    mov x20, x9
    CALL_OBJC SELS_PUSH
    mov x21, x0
    // The last command writes the first bytes of the memory of the flight
    ldr x0, [x20, #FLIGHT_ENCODER]
    mov x2, #STAGE_DISPATCH
    mov x3, #STAGE_BLIT
    mov x4, #1
    SEND barrier
    ldr x0, [x20, #FLIGHT_ENCODER]
    ldr x2, [x20, #FLIGHT_BUFFER]
    mov x3, #0
    mov x4, #8
    mov w5, #0xFF
    SEND fill
    ldr x0, [x20, #FLIGHT_ENCODER]
    SEND end_encoding
    ldr x0, [x20, #FLIGHT_ENCODER]
    CALL_OBJC SELS_RELEASE
    str xzr, [x20, #FLIGHT_ENCODER]
    ldr x0, [x20, #FLIGHT_COMMANDS]
    SEND end_commands
    ldr w9, [x19, #GPU_SET_CHANGED]
    cbz w9, 2f
    str wzr, [x19, #GPU_SET_CHANGED]
    ldr x0, [x19, #GPU_SET]
    SEND commit
    ldr x0, [x19, #GPU_SET]
    SEND resident
2:  ldr x23, [x19, #GPU_TICKET]
    add x23, x23, #1
    str x23, [x20, #FLIGHT_TICKET]
    ldr x9, [x20, #FLIGHT_COMMANDS]
    str x9, [sp]
    bl Lreport_ask
    mov x22, x0
    ldr x0, [x19, #GPU_QUEUE]
    mov x2, sp
    mov x3, #1
    cbz x22, 3f
    mov x4, x22
    SEND send_options
    mov x0, x22
    CALL_OBJC SELS_RELEASE
    b 4f
3:  SEND send
4:  str x23, [x19, #GPU_TICKET]
    mov w10, #2
    str w10, [x20, #FLIGHT_STATE]
    str xzr, [x19, #GPU_FLIGHT]
    ldr x0, [x19, #GPU_QUEUE]
    ldr x2, [x19, #GPU_EVENT]
    mov x3, x23
    SEND signal
    mov x0, x21
    CALL_OBJC SELS_POP
    mov sp, x29
    LEAVE_10
    ret

// x20 = flight that is sent, x19 = state, the lock is held -> x0 = options that ask for a report, 0 = none
LOCAL Lreport_ask
    ENTER_6
    ldr w9, [x19, #GPU_FEED]
    ADDRESS x21, _rt__gpu_feeds
    add x21, x21, x9, lsl #6
.if FEED_BYTES != 64
.error "the shift above"
.endif
    add x10, x21, #FEED_WAITING
    ldar x11, [x10]
    cbnz x11, 8f                        // the reports are late: this batch has none
    ldr x11, [x21, #FEED_ISA]
    cbz x11, 8f
    add w9, w9, #1
    cmp w9, #FEEDS
    csel w9, w9, wzr, lo
    str w9, [x19, #GPU_FEED]
    ldr x9, [x20, #FLIGHT_TICKET]
    ldr x10, [x20, #FLIGHT_PIPE]
    ldr x11, [x20, #FLIGHT_MIXED]
    cmp x11, #0
    csel x10, x10, xzr, eq              // only a batch with one kernel tells its price
    stp x9, x10, [x21, #FEED_TICKET]
    ldr x9, [x20, #FLIGHT_OPS]
    str x9, [x21, #FEED_OPS]
    ADDRESS x0, Lclass_commit
    bl Lnew
    cbz x0, 8f
    mov x22, x0
    mov x9, #1
    str x9, [x21, #FEED_WAITING]
    mov x2, x21
    SEND feedback
    mov x0, x22
    b 9f
8:  mov x0, #0
9:  LEAVE_6
    ret

// ---- a launch ------------------------------------------------------------------------------------------------------------------------------

// One part. x20 = launch, x19 = state, the lock is held; it may be free for a while in between
LOCAL Lpart
    ENTER_10
1:  // Somebody has to be able to say how it ended
    ldr w9, [x19, #GPU_OWES]
    cmp w9, #OWES_MAX
    b.lo 11f
    ldr x0, [x20, #CTX_TASK]
    bl Lowe_find
    cbz x0, 93f
11: ldr x21, [x19, #GPU_FLIGHT]
    cbnz x21, 2f
    bl Lflight_open
    cbz x0, 12f
    mov x21, x0
    b 2f
12: cbz x1, 94f
    mov x0, x1
    bl Lwait_locked
    b 1b
    // Is there room for a launch? 128 bytes for the record, the environment in steps of 64
2:  ldr w23, [x21, #FLIGHT_USED]
    ldr x10, [x20, #CTX_ENV_BYTES]
    add x10, x10, #RECORD_BYTES + HEAD_BYTES + 63
    and x10, x10, #-64
    add x22, x23, x10
    cmp x22, #FLIGHT_MEMORY
    b.hi 3f
    ldr w9, [x21, #FLIGHT_COUNT]
    cmp w9, #BATCH_LAUNCHES
    b.lo 4f
3:  bl Lsend
    b 1b
4:  str w22, [x21, #FLIGHT_USED]
    ldp x9, x10, [x21, #FLIGHT_HOST]
    add x24, x9, x23                    // record, here
    add x25, x10, x23                   // and there
    movi v0.2d, #0xFFFFFFFFFFFFFFFF
    stp q0, q0, [x24]
    stp q0, q0, [x24, #32]
    stp q0, q0, [x24, #64]
    stp q0, q0, [x24, #96]
    add x0, x24, #RECORD_BYTES
    add x9, x25, #RECORD_BYTES
    stp x0, x9, [x20, #CTX_HERE]
    ldp x9, x10, [x20, #CTX_X]
    ldr x11, [x20, #CTX_Z]
    ldp x12, x13, [x20, #CTX_PX]
    ldr x14, [x20, #CTX_PZ]
    str x25, [x0]                       // what msl_unit.r calls rt_trap, rt_x ... rt_nz
    stp w9, w10, [x0, #8]
    stp w11, w12, [x0, #16]
    stp w13, w14, [x0, #24]
    add x0, x0, #HEAD_BYTES
    ldp x1, x2, [x20, #CTX_ENV]
    bl _memcpy
    CALL_OBJC SELS_PUSH
    mov x26, x0
    ldr w28, [x21, #FLIGHT_NCOPIES]
    bl Lrelocate                        // x0 = 0, 1 = some batch has to end first, else the text of a mistake
    mov x27, x0
    mov x0, x26
    CALL_OBJC SELS_POP
    cbz x27, 5f
    str w23, [x21, #FLIGHT_USED]        // the launch is not in this batch
    str w28, [x21, #FLIGHT_NCOPIES]
    cmp x27, #1
    b.ne 95f
    ldr w9, [x21, #FLIGHT_COUNT]
    cbz w9, 41f
    bl Lsend
41: ldr x0, [x19, #GPU_TICKET]
    bl Lwait_locked
    b 1b
5:  bl Lencode
    LEAVE_10
    ret
93: ADDRESS x27, Lbad_tasks
    b 95f
94: ADDRESS x27, Lwhy_objects
95: UNLOCK_GPU
    mov x0, x27
    bl Lraise

// Sets the pipeline, the barrier if one is needed, and the rounds. x20 = launch, x21 = flight, x24 = its record
LOCAL Lencode
    ENTER_10
    CALL_OBJC SELS_PUSH
    mov x26, x0
    ldr x22, [x21, #FLIGHT_ENCODER]
    bl Ltouch
    cbz w0, 1f
    mov x0, x22
    mov x2, #STAGE_DISPATCH
    mov x3, #STAGE_DISPATCH
    mov x4, #1
    SEND barrier
1:  ldr x23, [x20, #CTX_PIPE]
    ldr x9, [x21, #FLIGHT_PIPE]
    cmp x9, x23
    b.eq 2f
    cmp x9, #0
    cset x10, ne
    ldr x11, [x21, #FLIGHT_MIXED]
    orr x10, x10, x11
    stp x23, x10, [x21, #FLIGHT_PIPE]
    mov x0, x22
    ldr x2, [x23, #PIPE_OBJECT]
    SEND set_pipeline
2:  ldr x0, [x21, #FLIGHT_TABLE]
    ldr x2, [x20, #CTX_THERE]
    mov x3, #0
    SEND address
    // The shape of a group: 32 threads that work in step, up to 8 rows of them
    ldp x9, x10, [x20, #CTX_PX]
    ldr x11, [x20, #CTX_PZ]
    stp x9, x10, [x20, #CTX_SIZE]
    stp x9, x10, [x20, #CTX_COUNTED]
    str x11, [x20, #CTX_SIZE + 16]
    ldr x12, [x23, #PIPE_MOST]
    mov x13, #32
    cmp x12, x13
    csel x13, x12, x13, lo
    udiv x14, x12, x13
    cmp x14, #8
    mov x15, #8
    csel x14, x14, x15, lo
    cmp x10, #1
    b.hi 3f
    mul x13, x13, x14                   // one row: all of them in it
    mov x14, #1
3:  cmp x9, x13
    csel x13, x9, x13, lo
    cmp x10, x14
    csel x14, x10, x14, lo
    mov x15, #1
    stp x13, x14, [x20, #CTX_SIZE + 24]
    str x15, [x20, #CTX_SIZE + 40]
    mov x0, x22
    add x2, x20, #CTX_SIZE
    add x3, x20, #CTX_SIZE + 24
    SEND dispatch
    bl Lbook
    mov x0, x26
    CALL_OBJC SELS_POP
    LEAVE_10
    ret

// Has a launch since the last barrier written what this one touches, or read what it writes? Then w0 = 1, and the table
// begins again with this launch. x20 = launch, x21 = flight
LOCAL Ltouch
    mov w0, #0
1:  ldp x9, x10, [x20, #CTX_ROWS]       // rows, number
    ldr w11, [x21, #FLIGHT_TOUCHED]
    mov w12, #TOUCH_BYTES
    IN_FLIGHT x13, x21, FLIGHT_TOUCH
    umaddl x14, w11, w12, x13           // end of what the other launches touched
    mov x15, x14                        // where this one is written down
2:  cbz x10, 8f
    ldp x1, x2, [x9]                    // offset, bytes
    ldr x3, [x9, #ROW_MODE]
    ldr x4, [x20, #CTX_ENV]
    ldr x1, [x4, x1]                    // the address
    cbz x1, 7f
    cbz x2, 7f
    add x2, x1, x2
    tst x3, #MODE_WRITTEN + MODE_WHOLE
    cset x3, ne
    mov x4, x13
3:  cmp x4, x14
    b.hs 5f
    ldp x5, x6, [x4]                    // start, end
    ldr x7, [x4, #TOUCH_WRITTEN]
    orr x7, x7, x3
    cmp x5, x2
    ccmp x1, x6, #2, lo                 // both overlap when each begins below the end of the other
    b.hs 4f
    cbnz x7, 9f
4:  add x4, x4, #TOUCH_BYTES
    b 3b
5:  sub x5, x15, x13
    cmp x5, #TOUCHED_MAX * TOUCH_BYTES
    b.hs 9f                             // full
    stp x1, x2, [x15]
    str x3, [x15, #TOUCH_WRITTEN]
    add x15, x15, #TOUCH_BYTES
7:  add x9, x9, #ROW_BYTES
    sub x10, x10, #1
    b 2b
8:  sub x9, x15, x13
    udiv x9, x9, x12
    str w9, [x21, #FLIGHT_TOUCHED]
    ret
9:  cbnz w0, 8b                         // more rows than the table has: it stays full, so the next launch gets a barrier
    mov w0, #1
    str wzr, [x21, #FLIGHT_TOUCHED]
    b 1b

// ---- addresses of the environment ----------------------------------------------------------------------------------------------------------
// Puts addresses of the GPU into the copy of the environment. x20 = launch, x21 = flight, the lock is held
// -> x0 = 0, 1 = some batch has to end first, else the text of a mistake
LOCAL Lrelocate
    ENTER_10
    ldp x22, x23, [x20, #CTX_ROWS]
1:  cbz x23, 8f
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
    ldr x2, [x20, #CTX_BLOCK + 16]
    ldr x9, [x2]
    cbnz x9, 3f
    bl Lblock_new
    mov x9, x0
    cbz x9, 4f                          // the system refuses the block: copies
3:  ldr x9, [x9, #BLOCK_THERE]
    add x0, x9, x28
    b 6f
4:  mov x0, x27
    mov x1, x25
    bl Loutside
    cmp x0, #4
    b.hs 6f
    cbz x0, 93f
    cmp x0, #1
    b.eq 9f
    ADDRESS x0, Lbad_many
    b 9f
6:  ldr x9, [x20, #CTX_HERE]
    add x9, x9, #HEAD_BYTES
    str x0, [x9, x24]
7:  add x22, x22, #ROW_BYTES
    sub x23, x23, #1
    b 1b
8:  mov x0, #0
9:  LEAVE_10
    ret
91: ADDRESS x0, Lbad_level
    b 9b
92: ADDRESS x0, Lbad_reach
    b 9b
93: ADDRESS x0, Lbad_memory
    b 9b

// Memory outside of blocks: x0 = address, x1 = bytes -> x0 = where it lies for the GPU; else 0 = no memory, 1 = some batch
// has to end first, 3 = too many pieces.
// The GPU finds pages in its caches by the address there. So what one object has written cannot be read through another one
// before the batch has ended, whatever barriers there are (measured: 350 of 500 launches read old numbers)
LOCAL Loutside
    ENTER_10
    str x0, [sp, #-16]!
    // Addresses of this launch into memory that overlaps have one piece together, x22..x25
    bl Lunion
    mov x22, x0
    mov x25, x1
    mov x24, x2
    str x3, [sp, #8]
    sub x23, x25, x22
    // Batches on their way
    ADDRESS x26, _rt__gpu_flights
    mov w27, #FLIGHTS
1:  ldr w9, [x26, #FLIGHT_STATE]
    cmp w9, #2
    b.ne 13f
    ldr w10, [x26, #FLIGHT_NCOPIES]
    IN_FLIGHT x11, x26, FLIGHT_COPIES
11: cbz w10, 13f
    bl Loverlap
    b.hs 12f
    ldp x9, x14, [x11, #COPY_AS]
    cbz x9, 12f                         // a copy that is only read there does not matter
    orr x14, x14, x24
    cbnz x14, 81f
12: add x11, x11, #COPY_BYTES
    sub w10, w10, #1
    b 11b
13: NEXT_FLIGHT x26, x9
    subs w27, w27, #1
    b.ne 1b
    // This batch: what its kernels write counts, not the memory
    ldr w10, [x21, #FLIGHT_NCOPIES]
    IN_FLIGHT x11, x21, FLIGHT_COPIES
2:  cbz w10, 3f
    bl Loverlap
    b.hs 21f
    ldp x9, x14, [x11, #COPY_AS]
    cbz x9, 21f
    orr x14, x14, x24
    cmp x22, x12
    ccmp x13, x25, #0, hs
    b.lo 20f
    str x14, [x11, #COPY_WRITTEN]
    b 7f                                // all of it lies there
20: cbnz x14, 81f
21: add x11, x11, #COPY_BYTES
    sub w10, w10, #1
    b 2b
    // A copy whose memory did not change since serves again
3:  cbnz x24, 4f
    cmp x23, #PIECE_LARGE >> 12, lsl #12
    b.hs 4f
    ldr w27, [x21, #FLIGHT_NCOPIES]
    IN_FLIGHT x28, x21, FLIGHT_COPIES
31: cbz w27, 4f
    mov x11, x28
    bl Loverlap
    b.hs 32f
    ldr x9, [x11, #COPY_AS]
    cbnz x9, 32f
    cmp x22, x12
    ccmp x13, x25, #0, hs
    b.lo 32f
    ldr x9, [x11, #COPY_HERE]
    sub x0, x22, x12
    add x0, x9, x0
    mov x1, x22
    mov x2, x23
    bl _memcmp
    mov x11, x28
    ldr x12, [x11, #COPY_HOST]
    cbz w0, 7f
32: add x28, x28, #COPY_BYTES
    sub w27, w27, #1
    b 31b
    // A new row
4:  ldr w9, [x21, #FLIGHT_NCOPIES]
    cmp w9, #BATCH_COPIES
    b.hs 83f
    mov w10, #COPY_BYTES
    IN_FLIGHT x28, x21, FLIGHT_COPIES
    umaddl x28, w9, w10, x28
    ldr w9, [x21, #FLIGHT_NEXTRA]
    cmp w9, #BATCH_EXTRA
    b.hs 83f
    cmp x23, #PIECE_LARGE >> 12, lsl #12
    b.lo 5f
    and x26, x22, #-PAGE_BYTES          // the pages themselves
    add x27, x25, #PAGE_BYTES >> 12, lsl #12
    sub x27, x27, #1
    and x27, x27, #-PAGE_BYTES
    sub x27, x27, x26
    mov x0, x26
    mov x1, x27
    bl Lpages
    cbz x0, 6f                          // the system does not want them, so they are copied like the others
    bl Lextra
    stp x22, x23, [x28, #COPY_HOST]
    sub x9, x22, x26
    add x9, x1, x9
    stp x22, x9, [x28, #COPY_HERE]
    mov x9, #AS_PAGES
    stp x9, x24, [x28, #COPY_AS]
    b 54f
5:  ldr w9, [x21, #FLIGHT_USED]         // room in the memory of the flight? The copy keeps its place in 64 bytes
    and x10, x22, #63
    add x10, x9, x10
    add x9, x10, x23
    cmp x9, #FLIGHT_MEMORY
    b.hi 6f
    add x9, x9, #63
    and x9, x9, #-64
    str w9, [x21, #FLIGHT_USED]
    ldp x26, x27, [x21, #FLIGHT_HOST]
    add x26, x26, x10
    add x27, x27, x10
    b 52f
6:  ldr x0, [x19, #GPU_DEVICE]          // else a buffer of its own
    add x2, x23, #64
    mov x3, #0
    SEND buffer
    cbz x0, 9f
    bl Lresident
    bl Lextra
    mov x27, x1
    SEND contents
    and x9, x22, #63
    add x26, x0, x9
    add x27, x27, x9
52: stp x22, x23, [x28, #COPY_HOST]
    stp x26, x27, [x28, #COPY_HERE]
    stp x24, x24, [x28, #COPY_AS]       // AS_BACK or AS_READ
    ldr x9, [sp, #8]
    cbz x9, 54f
    COUNT_COPY x23
    mov x0, x26
    mov x1, x22
    mov x2, x23
    bl _memcpy
54: ldr w9, [x21, #FLIGHT_NCOPIES]
    add w9, w9, #1
    str w9, [x21, #FLIGHT_NCOPIES]
    mov x11, x28
    ldr x12, [x11, #COPY_HOST]
7:  ldr x9, [x11, #COPY_THERE]          // x11 = row with this memory, x12 = where it begins
    ldr x10, [sp]
    sub x12, x10, x12
    add x0, x9, x12
9:  mov sp, x29
    LEAVE_10
    ret
81: mov x0, #1
    b 9b
83: ldr w9, [x21, #FLIGHT_COUNT]        // too many of this launch alone?
    cmp w9, #0
    mov x0, #3
    csinc x0, x0, xzr, eq
    b 9b
    // Does the memory x22..x25 overlap the row x11? Then the flags say lo; x12, x13 = start and end of the row
Loverlap:
    ldp x12, x13, [x11]
    add x13, x12, x13
    cmp x22, x13
    ccmp x12, x25, #2, lo
    ret

// x0 = object of Metal that goes with the batch x21. Keeps x0, x1
LOCAL Lextra
    ldr w9, [x21, #FLIGHT_NEXTRA]
    add w10, w9, #1
    str w10, [x21, #FLIGHT_NEXTRA]
    IN_FLIGHT x11, x21, FLIGHT_EXTRA
    str x0, [x11, x9, lsl #3]
    ret

// ---- the end of batches --------------------------------------------------------------------------------------------------------------------
// Batches that have ended, oldest first: verdicts, results, room for new ones. x19 = state, the lock is held
LOCAL Lsettle
    ENTER_10
    CALL_OBJC SELS_PUSH
    mov x20, x0
    ldr x0, [x19, #GPU_EVENT]
    SEND signaled
    add x9, x19, #GPU_LOST
    ldar x9, [x9]
    cmp x0, x9
    csel x21, x0, x9, hs
1:  ldr x22, [x19, #GPU_DONE]
    cmp x22, x21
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
3:  bl Lflight_end
4:  str x22, [x19, #GPU_DONE]
    b 1b
9:  mov x0, x20
    CALL_OBJC SELS_POP
    LEAVE_10
    ret

// x23 = flight whose batch has ended, x19 = state, the lock is held
LOCAL Lflight_end
    ENTER_10
    ldr x9, [x23, #FLIGHT_HOST]
    ldr x9, [x9]
    cmn x9, #1
    cset w24, ne                        // 1 = its last command did not run
    ldr w25, [x23, #FLIGHT_COUNT]
    add x26, x23, #FLIGHT_LIST
1:  cbz w25, 3f
    ldr x0, [x26, #LAUNCH_TASK]
    bl Lowe_find
    cbz x0, 2f
    ldr w9, [x0, #OWE_STATUS]
    cbnz w9, 2f                         // an earlier launch has failed, that one is reported
    mov w9, #STATUS_BROKEN
    cbnz w24, 11f
    bl Lverdict
    cbz w9, 2f
11: str w9, [x0, #OWE_STATUS]
2:  add x26, x26, #LAUNCH_BYTES
    sub w25, w25, #1
    b 1b
3:  // Results that lie outside of blocks
    ldr w25, [x23, #FLIGHT_NCOPIES]
    IN_FLIGHT x26, x23, FLIGHT_COPIES
4:  cbz w25, 6f
    ldr x9, [x26, #COPY_AS]
    cmp x9, #AS_BACK
    b.ne 5f
    cbnz w24, 5f
    ldp x0, x2, [x26, #COPY_HOST]
    COUNT_COPY x2
    ldr x1, [x26, #COPY_HERE]
    bl _memcpy
5:  add x26, x26, #COPY_BYTES
    sub w25, w25, #1
    b 4b
6:  ldr w25, [x23, #FLIGHT_NEXTRA]
    IN_FLIGHT x26, x23, FLIGHT_EXTRA
7:  cbz w25, 8f
    ldr x0, [x26], #8
    bl Lnot_resident
    sub w25, w25, #1
    b 7b
8:  str wzr, [x23, #FLIGHT_STATE]
    LEAVE_10
    ret

// x0 = ticket: returns when the GPU has raised the counter to it. No lock is held
LOCAL Lwait
    ENTER_6
    mov x20, x0
    ADDRESS x21, _rt__gpu
    ldr x22, [x21, #GPU_EVENT]
    mov x0, #WAIT_SPIN_NS
    bl _rt__ticks
    mrs x23, CNTVCT_EL0
    add x23, x23, x0
1:  mov x0, x22
    SEND signaled
    cmp x0, x20
    b.hs 9f
    isb
    mrs x9, CNTVCT_EL0
    cmp x9, x23
    b.lo 1b
    bl _rt_block_begin                  // another thread may use the core
    CALL_OBJC SELS_PUSH
    mov x23, x0
2:  mov x0, x22
    mov x2, x20
    mov x3, #WAIT_MS
    SEND wait
    tst w0, #0xFF
    b.ne 8f
    add x9, x21, #GPU_LOST              // an error may have taken the counter along
    ldar x9, [x9]
    cmp x9, x20
    b.lo 2b
8:  mov x0, x23
    CALL_OBJC SELS_POP
    bl _rt_block_end
9:  LEAVE_6
    ret

// The report about a measured part comes a little later than its end. x20 = launch, the lock is held
LOCAL Lprice_wait
    ENTER_6
    ldr x22, [x20, #CTX_PIPE]
    ldr x9, [x22, #PIPE_PRICE]
    cbnz x9, 9f
    UNLOCK_GPU
    mov x0, #1 << 20                    // a millisecond at most
    bl _rt__ticks
    mrs x21, CNTVCT_EL0
    add x21, x21, x0
1:  ldr x9, [x22, #PIPE_PRICE]
    cbnz x9, 2f
    isb
    mrs x9, CNTVCT_EL0
    cmp x9, x21
    b.lo 1b
2:  LOCK_GPU
9:  LEAVE_6
    ret

// ---- questions ------------------------------------------------------------------------------------------------------------------------------
// rt_gpu_stats(out): what happened since the beginning, all 0 when nothing did. out, 5 words: loops launched, their rounds, bytes
// copied there or back, ns that the GPU worked (the report about a batch comes a little after its end), bytes of memory it can
// reach now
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
    cmp w9, #1
    b.ne 9f
    LOCK_GPU
    ldp x9, x10, [x19, #GPU_LAUNCHES]
    stp x9, x10, [x20]
    ADDRESS x9, _rt__gpu + GPU_COPIED
    ldr x9, [x9]
    ldr x10, [x19, #GPU_BUSY]
    stp x9, x10, [x20, #16]
    ldr x0, [x19, #GPU_SET]
    SEND held
    str x0, [x20, #32]
    UNLOCK_GPU
9:  LEAVE_6
    ret

// rt_gpu_info(out) -> 0, 1 = there is no GPU. out, 7 words: name (C string), bytes it can use at the same time, 1 = it shares the
// memory of the processor, threads of a group, 1 = Metal, 1 = it has no 64-bit minimum, bytes of its memory
FUNC rt_gpu_info
    PROBE
    ENTER_6
    mov x20, x0
    bl _rt_gpu_open
    cbnz x0, 9f
    ADDRESS x19, _rt__gpu
    add x9, x19, #GPU_NAME
    str x9, [x20]
    ldr x0, [x19, #GPU_DEVICE]
    SEND working_set
    mov x9, #1
    stp x0, x9, [x20, #8]
    mov x10, #1024
    stp x10, x9, [x20, #24]
    ldr w11, [x19, #GPU_OLD]
    str x11, [x20, #40]
    str xzr, [x20, #48]
    mov x9, #8
    str x9, [sp, #-16]!
    ADDRESS x0, Lname_memory
    add x1, x20, #48
    mov x2, sp
    mov x3, #0
    mov x4, #0
    bl _sysctlbyname
    add sp, sp, #16
    mov x0, #0
9:  LEAVE_6
    ret

// rt_gpu_keep(address, bytes): nobody changes this memory any more. There is only one memory, so nothing has to be done
FUNC rt_gpu_keep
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
// ---- the launch and the wait ----------------------------------------------------------------------------------------------------
LOCAL Lkey
    b _CC_SHA256

// Every size will do
LOCAL Lpart_fit
    ret

// Nothing is kept for a task
LOCAL Lforget
    ret

#include "gpu_launch.inc"
#endif
