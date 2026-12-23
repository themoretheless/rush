// Shared by all files of the runtime; the kernels have a header of their own.
// What compiled programs may rely on is written in docs/runtime.md.
//
// Rules of these files:
//   - C calling convention. A routine marked "keeps" changes only x0..x3, x16, x17, x30 and the flags
//   - FUNC: a routine for compiled programs, prefix rt_, listed in __rt_syms.
//     INNER: used by several of these files, prefix rt__. LOCAL: known in one file only
//   - x18 is never touched, sp stays aligned to 16
//   - every routine that calls another one has a frame record: the list of callers of a
//     failed check is read from the chain of these records
//   - a stack overflow must not happen while a lock is held: whoever takes a lock says
//     PROBE first, which touches the stack 16 KiB further down
//   - what differs between the systems stands in os.inc, macos.S and linux.S, nowhere else
//   - no lock is held while code of the program runs
//   - memory comes from blocks (memory.S) and from nowhere else
//   - results of the system are checked

.arch armv8.5-a
// The image writer takes only the routines a program needs: a piece reaches from one FUNC or INNER to the next one,
// with the LOCAL routines between them, and no piece runs on into the next one. On macOS branches to local labels are not
// visible to linkers; the image writer finds them and keeps such pieces together, ld -dead_strip does not
#ifndef __ELF__
.subsections_via_symbols
#endif
#include "os.inc"

// ---- what the compiler knows: docs/runtime.md ------------------------------------------

// Region record
#define REGION_CUR 0                    // next free byte
#define REGION_END 8                    // end of the current chunk
#define REGION_CHUNK 16                 // newest chunk, the one cur and end belong to; 0 = none
#define REGION_FINS 24                  // entries of the resources to close, newest first
#define REGION_TOTAL 32                 // bytes of all chunks; bit 0 = the region belongs to a shared value,
                                        // bit 1 = foreign memory may be given to it, see Lgive_doubt
#define REGION_FIRST 40                 // borrowed memory of the frame, 0 = none; bit 0 = pieces have come
#define REGION_BYTES 48                 // back, this is the address of their table

// Entry of a resource, see entry.S. What compiled code holds is its address
#define ENTRY_VALUE 0                   // -1 after the resource was closed
#define ENTRY_FN 8                      // what closes it, 0 = it was closed
#define ENTRY_NEXT 16                   // older entry of the region; next one of the free entries
#define ENTRY_BACK 24                   // address of the word that points to this entry
#define ENTRY_STAMP 32                  // its address ^ secret ^ ENTRY_LIVE or ENTRY_FREE
#define ENTRY_BYTES 48
#define ENTRY_LIVE 0xE0
#define ENTRY_FREE 0xF0

// Table of the pieces of a region that came back, and such a piece: pieces.S
#define PIECES_FIRST 0                  // what stood in REGION_FIRST
#define PIECES_END 8                    // and in REGION_END, the end of the memory of the frame
#define PIECES_ROWS 16                  // a bit for each row that has pieces
#define PIECES_FREE 24                  // bytes of all pieces in the table
#define PIECES_GIVEN 32                 // bytes that came into it since neighbours were joined
#define PIECES_KEY 40
#define PIECES_HEADS 48
#define PIECES_BYTES (PIECES_HEADS + 8 * 64)
#define PIECE_NEXT 0
#define PIECE_SIZE 8
#define PIECE_ROTATE 24

// Shared value: what stands in front of the contents of a Mutex, Channel, Once or static
#define SHARED_LOCK 0                   // 32 bits: who is inside, who waits, see lock.S
#define SHARED_NOTIFY 4                 // 32 bits: writers sleep on it
#define SHARED_HOLDER 8                 // record of the thread that holds the lock alone, 0 = nobody
#define SHARED_NEXT 16                  // the value the same code locked before and still holds
#define SHARED_COUNT 24                 // 32 bits, for the library: a word tasks can wait on
#define SHARED_PHASE 28                 // 32 bits: readers sleep on it
#define SHARED_REGION 32
#define SHARED_BYTES 80

// Task record
#define TASK_REGION 0
#define TASK_STATE 48                   // state and waiters are also changed as one word of 64 bits
#define TASK_WAITERS 52                 // WAITER_*
#define TASK_FN 56
#define TASK_ENV 64
#define TASK_NEXT 72                    // newer task of the queue it waits in
#define TASK_TRAP 80
#define TASK_NODE 928                   // the first fields of a scope: around it is the scope that started the task
#define TASK_HELD 948                   // 32 bits: 1 = an entry names it (in the place of SCOPE_RUNNING, which a task does not need)
#define TASK_PREV 952                   // older task of that queue
#define TASK_QUEUE 960                  // the queue, 0 = it waits in none
#define TASK_SIBLING 968                // older task of the same scope that somebody holds
#define TASK_SIBLING_BACK 976           // newer one
#define TASK_RUNNER 984                 // queue of the thread that runs it
#define TASK_OWNER 992                  // record of the thread that started it, 0 = it was joined, OWNER_HANDED
#define OWNER_FAILED 2                  // its scope has failed and the entries are being closed: whoever holds it lets go now
#define OWNER_GONE 3                    // and has done so
#define OWNER_HANDED 1                  // whoever has its number now may be on any thread; no scope has it in its list
#define TASK_USES 1000                  // THREAD_USES of the code that started it
#define TASK_BYTES 1008                 // no power of two: records in a row use all sets of the cache

#define WAITER_SLEEPS 1                 // somebody has to be woken when the task ends
#define WAITER_DROPPED 2                // nobody holds the task: its memory goes when it ends
#define WAITER_HANDED 8                  // its scope waits for the end, but the memory belongs to somebody else: rt_task_hand
#define WAITER_COUNTED 4                // its scope is at the end and waits, the record stays

// Scope: a frame in which tasks are started, see scope.S. From every piece of code a list leads outwards through the
// scopes it runs in and the tasks these belong to
#define SCOPE_OUTER 0                   // the scope around it, 0 = none
#define SCOPE_DEADLINE 8                // time of rt_now at which all that runs in it is asked to end, or FOREVER
#define SCOPE_CANCEL 16                 // 32 bits: 1 = all that runs in it is asked to end
#define SCOPE_RUNNING 20                // 32 bits: tasks that are waited for by number, + SCOPE_SLEEPS
#define SCOPE_CHILDREN 24               // tasks somebody holds, newest first
#define SCOPE_FAILED 32                 // the first of the counted tasks that failed; bit 0 = somebody holds it
#define SCOPE_BYTES 48
#define SCOPE_SLEEPS 0x80000000         // the code of the scope sleeps on SCOPE_RUNNING
#define FOREVER 0x7fffffffffffffff

#define STATE_NEW 0
#define STATE_RUNNING 1
#define STATE_FINISHED 2
#define STATE_FAILED 3

// Record of a failure
#define TRAP_KIND 0                     // 32 bits
#define TRAP_FORMS 4                    // 32 bits: form of the left value + (form of the right value << 4)
#define TRAP_SITE 8                     // address of the row, 0 = none; + 1: its texts stand in a block of its own
#define TRAP_LEFT 16
#define TRAP_RIGHT 24
#define TRAP_PC 32
#define TRAP_DEPTH 40                   // 32 bits: number of callers
#define TRAP_CALLERS 48                 // the inner 24, then a ring with the outer 8
#define TRAP_INNER 24
#define TRAP_OUTER 8
#define FORMS_PLAIN 0x100               // in TRAP_FORMS: the text does not begin with "error: "
#define TRAP_TEXT_BYTES 304             // 32 bits: length of the text of rt_panic
#define TRAP_TEXT 308
#define TRAP_TEXT_MAX 540
#define TRAP_BYTES 848

#define FORM_NONE 0
#define FORM_SIGNED 1
#define FORM_FLOAT 2
#define FORM_ADDRESS 3

// Kinds of failures: docs/ir.md, section 3
#define KIND_INDEX 1
#define KIND_ADD 2
#define KIND_SUB 3
#define KIND_MUL 4
#define KIND_DIVISION 5
#define KIND_CONVERSION 6
#define KIND_ASSERTION 7
#define KIND_CONTRACT 8
#define KIND_UNREACHABLE 9
#define KIND_SLICE 10
#define KIND_NEGATION 11
#define KIND_SHIFT 12
#define KIND_MEMORY 13
#define KIND_STACK 14
#define KIND_VALUE 15
#define KIND_ASSERT 7                   // and 8, a contract
#define KIND_OTHER 16                   // also when the record carries a text
#define KIND_FAULT 17                   // stray address: only in the message at the end of a process

#define FAILED_STATUS 101               // of a program whose failure nobody handled
#define MESSAGE_BYTES 8192              // for the text of a failure

// Information block: docs/runtime.md, section 3. A table is a pair: number of rows, offset
#define INFO_CODE_BYTES 16
#define INFO_TRAPS 24
#define INFO_LINES 32
#define INFO_FUNCTIONS 40
#define INFO_SITES 48
#define INFO_FILES 56
#define INFO_STRINGS 64                 // offset, bytes
#define INFO_CONTEXTS 72                // of code that was expanded from a call
// Rows of lines and of contexts have the line at 4, the column at 8 and the file at 10 (16 bits each)
#define LINE_CONTEXT 12                 // number of a context, 0 = none
#define CONTEXT_UP 0                    // that of the call which was expanded
#define CONTEXT_NAME 12                 // function it called
#define TRAP_ROW_BYTES 16
#define LINE_ROW_BYTES 16
#define FUNCTION_ROW_BYTES 12
#define SITE_KIND 0
#define SITE_FILE 4
#define SITE_LINE 8
#define SITE_COLUMN 12
#define SITE_TEXT 16
#define SITE_LEFT 20
#define SITE_RIGHT 24
#define SITE_BLOCK 28                   // 0; in a block that belongs to no code: how far the row is behind its beginning

// ---- memory ------------------------------------------------------------------------------

// The size of a chunk is told by its rank: 64 = 4 KiB, 63 = 8 KiB, ... 56 = 1 MiB. That is the
// number of leading zeros of (largest offset >> 12). A block of its own has rank 0
#define RANK_MIN 56
#define RANK_MAX 64
#define RANKS 9
#define RANK_LARGE 0

// Chunk: a header and the memory of a region, or entries: see entry.S
#define CHUNK_OLDER 0                   // next older chunk of the region; next free chunk in lists
#define CHUNK_STAMP 8                   // its address ^ secret of the process ^ rank
#define CHUNK_LINK 16                   // of the newest chunk of a region: the next region of the thread
#define CHUNK_LINK_KEY 24               // and its place in the order, see region.S
#define CHUNK_HEAD 32
#define NOT_LINKED 1                    // in place of the next region: this one is in no list
#define STOCK_NEWER 16                  // of a chunk with entries: the one in front of it in the list of the pool
#define STOCK_COUNT 32                  // 32 bits: free entries here
#define STOCK_ALL 36                    // 32 bits: entries it has
#define STOCK_FREE 40                   // the free ones
#define STOCK_HEAD 48
#define STOCK_SPAN 4096                 // address & -STOCK_SPAN finds the chunk of an entry

// Block: 1 MiB of small chunks or one large chunk, aligned to 1 MiB
#define BLOCK_BYTES 0x100000
#define BLOCK_MAGIC 0                   // its address ^ secret ^ MAGIC
#define BLOCK_SIZE 8
#define BLOCK_GPU 16                    // word of the GPU library
#define BLOCK_RANK 24                   // 32 bits: rank of its chunks, 0 = one large chunk, 1 = unused
#define BLOCK_AVAIL 28                  // 32 bits: chunks that are not handed out
#define BLOCK_COUNT 32                  // 32 bits: chunks it has
#define BLOCK_CARVED 36                 // 32 bits: chunks that were handed out at least once
#define BLOCK_SOLE 36                   // in a block of one large chunk that holds a single piece: where it begins
#define BLOCK_FREE 40                   // free chunks among those
#define BLOCK_NEXT 48                   // blocks of the same rank with free chunks, or free blocks
#define BLOCK_PREV 56
#define BLOCK_ALL_NEXT 64
#define BLOCK_ALL_PREV 72
#define BLOCK_HEAD 128
#define MAGIC 0x4B42                    // "BK"
#define BLOCK_UNUSED 1

// What all threads share, _rt__pool: see memory.S
#define POOL_LOCK 0
#define POOL_TAKEN 8                    // bytes that came from the system
#define POOL_PEAK 16
#define POOL_LIMIT 24                   // of POOL_TAKEN, 0 = none
#define POOL_KEPT 32                    // bytes of free blocks
#define POOL_KEEP 40                    // limit of POOL_KEPT
#define POOL_ALL 48                     // every block
#define POOL_FREE 56                    // free blocks of 1 MiB
#define POOL_LARGE 64                   // free blocks of other sizes
#define POOL_HOOK 72                    // called before a block with a word of the GPU library goes
#define POOL_LEAVING 80                 // bytes of POOL_TAKEN that are on their way to the system
#define POOL_STOCK 88                   // chunks with free entries
#define POOL_PARTIAL 0                  // + 8 * rank: blocks with free chunks, 448..519
#define POOL_BYTES 640

// Bytes a chunk needs besides the memory of the region, for the first chunk of a block
#define CHUNK_SLACK (BLOCK_HEAD + CHUNK_HEAD)
#define PROBE_BYTES 16384

// Flags of rt_debug
#define DEBUG_FILL 1
#define FILL_BYTE 0xA5

// ---- threads -------------------------------------------------------------------------------

// Record of a thread. The address stands in a slot of the thread that is read directly
#define THREAD_CHAIN 0                  // regions with chunks, innermost first: region, key
#define THREAD_SECRET 16
#define THREAD_RUN 24                   // innermost run frame, 0 = none
#define THREAD_TASK 32                  // the task that runs, 0 = none
#define THREAD_SCOPE 40                 // the scope the code runs in
#define THREAD_QUEUE 48                 // where its new tasks wait
#define THREAD_INDEX 56                 // 32 bits: number in the pool, 0 = not a thread of the pool
#define THREAD_SLOT 60                  // 32 bits: rt_worker
#define THREAD_STACK_LOW 64
#define THREAD_STACK_HIGH 72
#define THREAD_IN_PIECE 80              // 32 bits: it runs a piece of a parallel loop
#define THREAD_BLOCKS 84                // 32 bits: depth of rt_block_begin
#define THREAD_WAITING 88               // address it sleeps on, 0 = none
#define THREAD_NEXT 96                  // all threads
#define THREAD_PREV 104
#define THREAD_WAKES 112                // 32 bits: how often it came back from sleeping
#define THREAD_SEED 116                 // 32 bits
#define THREAD_ROOMS_AGE 120            // 32 bits: see rooms in memory.S
#define THREAD_SIGNALS 124              // 32 bits: 1 = the signal stack is ours
#define THREAD_ROOMS 128                // 9 bytes: sizes of the rows below, by rank - RANK_MIN
#define THREAD_READS 137                // 8 bits: how many shared values its code reads now
#define THREAD_POOL 140                 // 32 bits: 1 = a thread the pool has started
#define THREAD_HELD 144                 // the shared value the code in the innermost run frame locked last
#define THREAD_USES 152                 // newest record of rt_uses_begin, 0 = none
#define THREAD_ENTRIES 160              // free entries of resources
#define THREAD_ENTRIES_COUNT 168
#define THREAD_ROOT 176                 // scope of the code outside of all run frames
#define THREAD_ASLEEP 224               // the word it sleeps on without a limit, 0 = it does not. See stall.S
#define THREAD_FOR 232                  // the task that will change it, WAITS_*, 0 = not known
#define THREAD_FRAME 240                // its innermost frame record
#define THREAD_EXPECTS 248              // value of the word when it looked
#define THREAD_TRAP 256                 // record of a failure outside of all run frames, or of a closer
#define THREAD_READ_VALUES 1104         // the shared values it reads
#define READS_MAX 8
#define THREAD_OWN 1168                 // region that takes the place of the region of the task, 0 = none. See rt_region_use
#define WAITS_LOOP 1                    // for the helpers of a parallel loop
#define WAITS_TASKS 2                   // for the tasks it has started
#define THREAD_CACHE 0                  // + 32 * rank: free chunks of this rank, 1792..2079
#define CACHE_CHUNK 0                   // newest free chunk
#define CACHE_ROOM 8                    // how many more fit
#define CACHE_STAMP 16                  // secret ^ rank
#define CACHE_BYTES 24                  // size of a chunk
#define THREAD_RECORD 2080

// Lock and list of all records, _rt__threads
#define THREADS_LOCK 0
#define THREADS_ALL 8
#define THREADS_COUNT 16                // 32 bits
#define THREADS_BYTES 24

// The pool of threads, _rt__crew: see pool.S. What several threads change has a line of 128 bytes of its own
#define CREW_IDLE 0                     // 64 bits: workers that look for work, + (those that sleep << 32)
#define CREW_TOKENS 128
#define CREW_JOBS 256                   // 32 bits: open parallel loops
#define CREW_SLOTS 384                  // 32 bits: places for parallel loops that are taken
#define CREW_EXTRA 512                  // 64 bits: extra threads that are active, + (those that sleep << 32)
#define CREW_BLOCKED 640                // 32 bits: threads between rt_block_begin and rt_block_end
#define CREW_WAITING 644                // 32 bits: those among them that sleep without a limit, see stall.S
#define CREW_EXTRA_TOKENS 768
#define CREW_LIVE 896                   // 32 bits: threads of the pool that exist
#define CREW_LIMIT 1024                 // 32 bits each, from here on they rarely change: rt_threads()
#define CREW_STARTED 1028               // highest number of a worker
#define CREW_STOP 1032                  // 1 = all threads of the pool have to end
#define CREW_SLOW 1036                  // cores below this number are efficiency cores, 0 = not known
#define CREW_FREQUENCY 1040             // of the counter, per second
#define CREW_BYTES 1152
#define WORKERS_MAX 64                  // and all numbers of workers are below
#define AWAKE_ONE 1
#define AWAKE_ZERO 0x40000000           // no worker looks for work: a parallel loop takes all of them off the
                                        // count at once, so it may reach further down
#define SEEN_BYTES 64                   // of a worker: one generation for each place of a parallel loop

// Queue of tasks that nobody runs yet
#define QUEUE_LOCK 0
#define QUEUE_COUNT 4
#define QUEUE_OLDEST 8
#define QUEUE_NEWEST 16
#define QUEUE_BYTES 128
#define QUEUE_SHIFT 7
#define HELP_TRIES 8                    // tasks that are looked at for one that belongs to another

// Facts about the machine, _rt__machine
#define MACHINE_FAST 0                  // 32 bits each: performance cores, efficiency cores,
#define MACHINE_SLOW 4
#define MACHINE_SME 8                   // 1 = has the streaming mode
#define MACHINE_MEMORY 16               // bytes
#define MACHINE_BYTES 24

// The mapping of a thread: record, guard, signal stack, guard, stack for cleaning up when the
// ordinary one is exhausted
#define THREAD_GUARD_1 PAGE_BYTES
#define THREAD_SIGNAL_LOW (2 * PAGE_BYTES)
#define THREAD_SIGNAL_BYTES (3 * PAGE_BYTES)
#define THREAD_GUARD_2 (5 * PAGE_BYTES)
#define THREAD_RESCUE_LOW (6 * PAGE_BYTES)
#define THREAD_BYTES (24 * PAGE_BYTES)

// Run frame: what brings a thread back when the code under it fails. Its address is x29 and sp
// of rt__guard, which made it
#define RUN_X29 0
#define RUN_X19 16
#define RUN_D8 96
#define RUN_REGION 160                  // looks like a region record: only REGION_CHUNK is used
#define RUN_CHUNK (RUN_REGION + REGION_CHUNK) // its own address, so it also looks like a chunk
#define RUN_STAMP (RUN_CHUNK + CHUNK_STAMP)
#define RUN_LINK (RUN_CHUNK + CHUNK_LINK) // regions of the frames above: region, key
#define RUN_PREV 208
#define RUN_TRAP 216                    // address for the record of a failure
#define RUN_TASK 224                    // THREAD_TASK and THREAD_SCOPE of the frames above
#define RUN_IN_PIECE 240                // 32 bits each: THREAD_IN_PIECE, THREAD_BLOCKS
#define RUN_BLOCKS 244
#define RUN_OWNED 248                   // region that ends when the code fails: that of the task, or 0
#define RUN_HELD 256                    // THREAD_HELD of the frames above
#define RUN_USES 264                    // THREAD_USES of the frames above
#define RUN_FPCR 272                    // how the frames above compute with floats
#define RUN_READS 280                   // 32 bits: THREAD_READS of the frames above
#define RUN_SCOPE 288                   // scope of the code that runs under the frame
#define RUN_OWN (RUN_SCOPE + SCOPE_BYTES) // THREAD_OWN of the frames above
#define RUN_BYTES (RUN_OWN + 16)
#define RANK_RUN 2                      // of the chunk that is none

// ---- macros ----------------------------------------------------------------------------------

.macro FUNC name
SYMBOL_ROW \name
PIECE
.p2align 5
PUBLIC \name
.endm

.macro INNER name
PIECE
.p2align 4
PRIVATE \name
.endm

.macro LOCAL name
CODE
.p2align 4
\name:
.endm

// Once in each piece that looks at headers, behind the last look: a header is not what it was
.macro DAMAGED
99: b _rt__damaged
.endm

// Places where the order of steps of several threads matters: the build for stress tests lets a random
// time pass there
.macro YIELD_POINT
#ifdef RT_STRESS
    bl _rt__stress                      // keeps all registers but x30
#endif
.endm

// A stack overflow happens here or not at all in what follows
.macro PROBE tmp=x16
    sub \tmp, sp, #PROBE_BYTES
    ldrb wzr, [\tmp]
.endm

// Frame of a routine that must leave everything but x0..x3, x16, x17 as it was and still calls
// C functions. x0..x3 are not saved
#define KEEP_FRAME (16 + 96 + 512)
.macro KEEP_ALL
    sub sp, sp, #KEEP_FRAME
    stp x29, x30, [sp]
    mov x29, sp
    stp x4, x5, [sp, #16]
    stp x6, x7, [sp, #32]
    stp x8, x9, [sp, #48]
    stp x10, x11, [sp, #64]
    stp x12, x13, [sp, #80]
    stp x14, x15, [sp, #96]
    stp q0, q1, [sp, #112]
    stp q2, q3, [sp, #144]
    stp q4, q5, [sp, #176]
    stp q6, q7, [sp, #208]
    stp q8, q9, [sp, #240]
    stp q10, q11, [sp, #272]
    stp q12, q13, [sp, #304]
    stp q14, q15, [sp, #336]
    stp q16, q17, [sp, #368]
    stp q18, q19, [sp, #400]
    stp q20, q21, [sp, #432]
    stp q22, q23, [sp, #464]
    stp q24, q25, [sp, #496]
    stp q26, q27, [sp, #528]
    stp q28, q29, [sp, #560]
    stp q30, q31, [sp, #592]
.endm

.macro UNKEEP_ALL
    ldp x4, x5, [sp, #16]
    ldp x6, x7, [sp, #32]
    ldp x8, x9, [sp, #48]
    ldp x10, x11, [sp, #64]
    ldp x12, x13, [sp, #80]
    ldp x14, x15, [sp, #96]
    ldp q0, q1, [sp, #112]
    ldp q2, q3, [sp, #144]
    ldp q4, q5, [sp, #176]
    ldp q6, q7, [sp, #208]
    ldp q8, q9, [sp, #240]
    ldp q10, q11, [sp, #272]
    ldp q12, q13, [sp, #304]
    ldp q14, q15, [sp, #336]
    ldp q16, q17, [sp, #368]
    ldp q18, q19, [sp, #400]
    ldp q20, q21, [sp, #432]
    ldp q22, q23, [sp, #464]
    ldp q24, q25, [sp, #496]
    ldp q26, q27, [sp, #528]
    ldp q28, q29, [sp, #560]
    ldp q30, q31, [sp, #592]
    ldp x29, x30, [sp]
    add sp, sp, #KEEP_FRAME
.endm

// Leaves the address of the pool in x19
.macro LOCK_POOL
    ADDRESS x19, _rt__pool
    mov x0, x19
    bl _os_unfair_lock_lock
.endm

.macro UNLOCK_POOL
    mov x0, x19
    bl _os_unfair_lock_unlock
.endm

// Leaves the address of the list in x20
.macro LOCK_THREADS
    ADDRESS x20, _rt__threads
    mov x0, x20
    bl _os_unfair_lock_lock
.endm

.macro UNLOCK_THREADS
    mov x0, x20
    bl _os_unfair_lock_unlock
.endm

// \out = the record for a failure on this thread, \thread = record of the thread
.macro TRAP_RECORD out, thread
    ldr \out, [\thread, #THREAD_RUN]
    cbz \out, 7771f
    ldr \out, [\out, #RUN_TRAP]
    b 7772f
7771:
    add \out, \thread, #THREAD_TRAP
7772:
.endm

// Frame record and the registers x19..x24
.macro ENTER_6
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
.endm

.macro LEAVE_6
    ldp x19, x20, [sp, #16]
    ldp x21, x22, [sp, #32]
    ldp x23, x24, [sp, #48]
    ldp x29, x30, [sp], #64
.endm

// The same with x19..x28
.macro ENTER_10
    stp x29, x30, [sp, #-96]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    stp x25, x26, [sp, #64]
    stp x27, x28, [sp, #80]
.endm

.macro LEAVE_10
    ldp x19, x20, [sp, #16]
    ldp x21, x22, [sp, #32]
    ldp x23, x24, [sp, #48]
    ldp x25, x26, [sp, #64]
    ldp x27, x28, [sp, #80]
    ldp x29, x30, [sp], #96
.endm
