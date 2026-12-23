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

#include "../layout.inc"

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
