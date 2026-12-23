// The part of a launcher for kernels that does not depend on the maker of the GPU: gpu.S (Metal) and cuda.S (NVIDIA) include it.
// This file has the constants and tables, gpu_launch.inc the routines. Contract: docs/gpu.md, section 4.
//
// Who includes gpu_launch.inc has
//   GPU_TARGET, GPU_BLOB_TEXT   which texts it takes, and what it says about others
//   PART_ROUNDS                 fewer do not fill the GPU: a part lasts as long as its longest round, however few there are
//   BATCH_LAUNCHES, FLIGHT_COUNT, FLIGHT_NS, FLIGHT_BYTES
//   Lkey       x0 = bytes, x1 = their number, x2 = room for 32 bytes: a hash of which the first 16 bytes are used
//   Lcompile   x0 = pipeline, x1 = 1: no failure -> w0 = 1. No lock is held
//   Lsend      the open batch goes to the GPU, GPU_TICKET is its number then. The lock is held in these three
//   Lpart      one part, x20 = launch
//   Lpart_fit  behind Lpart_size: sizes this GPU can do -> w0 as there
//   Lprice_wait   the price of a measured part, x20 = launch; Lsettle: batches that have ended
//   Lforget    x0 = task that has waited for all it launched. The lock is held
//   Lopen      x19 = state: fills it -> x0 = 0, or the text that says why there is no GPU
//   Lwait      x0 = ticket: returns when its batch has ended. No lock is held

#define OWES_MAX 1024                   // tasks that have launched and did not wait
#define VALUES_MAX 2000                 // rows of the program of a level, GN_MAX_ROWS in gpu_range.r
#define ENV_MAX 4096
#define HEAD_BYTES 32                   // in front of the environment, MSL_HEAD in msl_unit.r

#define GUESS_OPS 64                    // of a round, when the kernel does not say it

CONSTANTS
.p2align 3
l_gpu_numbers:                          // times in ns
.double 0.001
.double 100000000
.double 25000000
.double 1000000
.double 100000
.double 500000
.double 1000000000
.double 10000000
.double 500000
#define NUMBER_PRICE 0                  // of an operation while nobody has measured the kernel. A slow GPU needs that
#define NUMBER_PART 8                   // a launch that takes longer is cut
#define NUMBER_PART_OPEN 16             // the same when some loop has no limit: later rounds can be much longer
#define NUMBER_PART_FIRST 24            // the same when the price is not known
#define NUMBER_MEASURE 32               // shorter batches say little about the price
#define NUMBER_EAGER 40                 // a batch with this much work is sent at once
#define NUMBER_SECOND 48
#define NUMBER_WORTH 56                 // operations of a loop that make up for sending it to the GPU
#define NUMBER_WORTH_PENDING 64         // when launches of the task are pending anyway

// ---- what all threads share, _rt__gpu ---------------------------------------------------------------------------------------
#define GPU_LOCK 0
#define GPU_STATE 4                     // 0 = nobody has asked yet, 1 = ready, 2 = there is none
#define GPU_PENDING 8                   // launches that no task has waited for
#define GPU_DEVICE 16
#define GPU_QUEUE 24
#define GPU_EVENT 32                    // the counter
#define GPU_SET 40                      // residency set: all blocks
#define GPU_OPTIONS 48                  // for the compiler of the system
#define GPU_TICKET 56                   // of the newest batch that was sent
#define GPU_DONE 64                     // of the newest batch that was settled
#define GPU_FLIGHT 72                   // the open batch, 0 = none
#define GPU_KERNELS 80                  // newest kernel
#define GPU_PIPES 88                    // newest pipeline
#define GPU_LIBRARY 96                  // the newest library and the key of its text
#define GPU_LIBRARY_KEY 104
#define GPU_LOST 120                    // ticket of the newest batch that the system has reported as broken
#define GPU_SET_CHANGED 128             // 32 bits: blocks came or went
#define GPU_OWES 132                    // 32 bits: rows of the table
#define GPU_OLD 136                     // 32 bits: 1 = no 64-bit minimum
#define GPU_FEED 140                    // 32 bits: next place for a report
#define GPU_COMPILE 144                 // 32 bits: lock of the compiler
#define GPU_WHY 152                     // text: why there is no GPU
#define GPU_FOLDER 160                  // text: where compiled kernels are kept, 0 = nowhere
#define GPU_LAUNCHES 168                // counted since the beginning: loops, parts not told
#define GPU_ROUNDS 176
#define GPU_BUSY 184                    // ns that the GPU worked, from the reports
#define GPU_NAME 192                    // text, GPU_NAME_MAX bytes
#define GPU_NAME_MAX 64
#define GPU_TEXT 256                    // text of the last error, GPU_TEXT_MAX bytes
#define GPU_TEXT_MAX 2048
#define GPU_COPIED (GPU_TEXT + GPU_TEXT_MAX) // bytes copied there or back
#define GPU_FILL (GPU_COPIED + 8)       // rounds that fill this GPU, 0 = PART_ROUNDS
#define GPU_BYTES (GPU_COPIED + 16)

SHARED_ZEROS _rt__gpu, GPU_BYTES, 7

// Launches of a batch, or parts of them
#define LAUNCH_TASK 0
#define LAUNCH_INFO 8                   // block with the places in the source, copy of the kernel
#define LAUNCH_SITES 16                 // where in it the row of a check stands
#define LAUNCH_NSITES 24
#define LAUNCH_RECORD 32
#define LAUNCH_NX 40                    // sizes of the part, where it begins
#define LAUNCH_NY 48
#define LAUNCH_X 56
#define LAUNCH_Y 64
#define LAUNCH_Z 72
#define LAUNCH_BYTES 80

// Tasks that have launched and did not wait yet
#define OWE_TASK 0
#define OWE_TICKET 8                    // of its newest launch
#define OWE_COUNT 16                    // 32 bits: launches
#define OWE_STATUS 20                   // 32 bits: what rt_gpu_status will say
#define OWE_SITE 24                     // address of the row of the check, 0 = not known
#define OWE_NUMBER 32                   // its number in the kernel
#define OWE_LEFT 40
#define OWE_RIGHT 48
#define OWE_X 56
#define OWE_Y 64
#define OWE_Z 72
#define OWE_BYTES 80
#define STATUS_CHECK 1                  // a check has failed
#define STATUS_BROKEN 2                 // the GPU did not finish a batch
#define STATUS_STOPPED 3                // the task shall end, the rest of the launch did not run

SHARED_ZEROS _rt__gpu_owes, OWES_MAX * OWE_BYTES, 7
SHARED_ZEROS _rt__gpu_values, VALUES_MAX * 8, 7

// ---- kernels ----------------------------------------------------------------------------------------------------------------
// What the compiler wrote, see compiler/gpu_blob.r. Places are counted from the beginning
#define BLOB_MAGIC 0
#define BLOB_SIZE 8
#define BLOB_TARGET 16                  // 32 bits: 1 = Metal, 2 = CUDA
#define BLOB_LEVELS 20                  // 32 bits
#define BLOB_NAME 24
#define BLOB_INFO 32                    // 32 bits each: place and bytes of the block with the sites
#define BLOB_ROWS 40                    // of LEVEL_BYTES
#define BLOB_TEXT 0                     // of a level: text, its bytes, program of the launch, its rows, sites, their number
#define BLOB_TEXT_BYTES 8
#define BLOB_PROGRAM 16
#define BLOB_NPROGRAM 24
#define BLOB_SITES 32
#define BLOB_NSITES 40
#define LEVEL_BYTES 48
#define LEVELS_MAX 3

#define KERNEL_NEXT 0
#define KERNEL_KEY 8                    // 16 bytes
#define KERNEL_LEVELS 24
#define KERNEL_INFO 32                  // its block with the sites
#define KERNEL_ROWS 40                  // of LEVEL_BYTES
#define LEVEL_PIPE 0
#define LEVEL_PROGRAM 8
#define LEVEL_NPROGRAM 16
#define LEVEL_SITES 24
#define LEVEL_NSITES 32
#define KERNEL_DATA (KERNEL_ROWS + LEVELS_MAX * LEVEL_BYTES)    // programs and sites of all levels

#define PIPE_NEXT 0
#define PIPE_KEY 8                      // 16 bytes: hash of the text
#define PIPE_OBJECT 24                  // 0 = not compiled yet
#define PIPE_TEXT 32                    // 0 = nobody needs it any more
#define PIPE_NAME 40
#define PIPE_PRICE 48                   // ns for an operation, a double, 0 = not known
#define PIPE_MOST 56                    // threads in a group
#define PIPE_REFUSED 64                 // 1 = the compiler of the system did not take the text
#define PIPE_ENV 72                     // CUDA: bytes of the environment, 1 = its address is the parameter, number of checks
#define PIPE_BYREF 80
#define PIPE_CHECKS 88
#define PIPE_BYTES 96

// What a launch hands to the routines below; x20 is its address in all of them
#define CTX_KERNEL 0
#define CTX_ENV 8
#define CTX_ENV_BYTES 16
#define CTX_ROWS 24                     // rows of relocations
#define CTX_NROWS 32
#define CTX_NX 40
#define CTX_NY 48
#define CTX_NZ 56
#define CTX_PX 64                       // sizes of the part
#define CTX_PY 72
#define CTX_PZ 80
#define CTX_X 88                        // where it begins
#define CTX_Y 96
#define CTX_Z 104
#define CTX_ROUNDS 112                  // of the part
#define CTX_TASK 120
#define CTX_LEVEL 128                   // row in the kernel
#define CTX_PIPE 136
#define CTX_COST 152                    // operations of a round, a double
#define CTX_OPEN 160                    // 1 = that is only a guess
#define CTX_LAST 168                    // ticket of the part before
#define CTX_HERE 176                    // copy of the environment: here, on the GPU
#define CTX_THERE 184
#define CTX_BLOCK 192                   // three words for rt_block_of
#define CTX_SIZE 216                    // two structures of three words for Metal
#define CTX_COUNTED 264                 // sizes in x and y by which a record counts its rounds
#define CTX_BYTES 288

#define ROW_OFFSET 0                    // of a relocation
#define ROW_SIZE 8
#define ROW_MODE 16
#define ROW_BYTES 24
#define MODE_READ 1
#define MODE_WRITTEN 2
#define MODE_WHOLE 4

// x19 = _rt__gpu wherever the lock is held
.macro LOCK_GPU
    mov x0, x19
    bl _os_unfair_lock_lock
.endm
.macro UNLOCK_GPU
    mov x0, x19
    bl _os_unfair_lock_unlock
.endm

// The lock is held
.macro COUNT_COPY bytes
    ADDRESS x9, _rt__gpu + GPU_COPIED
    ldr x10, [x9]
    add x10, x10, \bytes
    str x10, [x9]
.endm
