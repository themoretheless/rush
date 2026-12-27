// Shared by all files of the runtime for x86-64. What compiled programs may rely on is written in docs/runtime.md,
// the convention of compiled code in docs/x64.md.
//
// Rules of these files:
//   - convention of compiled code, on every system: arguments in rdi rsi rdx rcx r8 r9 and xmm0..7, results in rax rdx,
//     rbx rbp r12..r15 are kept, no vector register is. rsp is a multiple of 16 in front of every call
//   - a routine marked "keeps" changes only rax rcx rdx rsi rdi r11 and the flags
//   - FUNC: a routine for compiled programs, prefix rt_, listed in rt_syms.
//     NAMED: the same by a name of C, not listed (copy.S, remainder.S)
//     INNER: used by several of these files, prefix rt__. LOCAL: known in one file only
//   - every routine that calls another one has a frame record: `push rbp; mov rbp, rsp`. The list of callers of a
//     failed check is read from the chain of these records
//   - nothing below rsp survives a call, and nothing there is relied on over an instruction that may fault
//   - Windows is called through WIN and only in windows.S and windows_*.S. No other file names a function of the system
//   - no lock is held while code of the program runs
//   - memory comes from blocks (memory.S) and from nowhere else
//   - results of the system are checked
//
// The files are assembled as ELF objects also for Windows: clang --target=x86_64-linux-gnu -c. compiler/elf.r reads
// them, a section is a piece that is kept or dropped as a whole.

.intel_syntax noprefix

#define PAGE_BYTES 4096
#define ADDRESS_BITS 47                 // of programs
#define ERRNO_OWN 500                   // added to an error of Windows that has no number of its own among those of macOS

#include "../layout.inc"

// The mapping of a thread on Windows: record, a page nobody may touch, guard pages, stack for cleaning up when the ordinary
// one is exhausted. Faults need no stack of their own: the system keeps room for the handler below the ordinary one.
// While a thread cleans up there, its block (TEB_*) names this stack, so that the libraries of the system find its borders
#undef THREAD_GUARD_1
#undef THREAD_SIGNAL_LOW
#undef THREAD_SIGNAL_BYTES
#undef THREAD_GUARD_2
#undef THREAD_RESCUE_LOW
#undef THREAD_BYTES
#define THREAD_RESCUE_END PAGE_BYTES    // the page nobody may touch
#define THREAD_RESCUE_GUARD (2 * PAGE_BYTES)
#define RESCUE_GUARD_BYTES 0x20000      // more than the largest frame and what the handler of faults needs
#define THREAD_RESCUE_LOW (THREAD_RESCUE_GUARD + RESCUE_GUARD_BYTES)
#define RESCUE_BYTES 0x40000
#define THREAD_BYTES (THREAD_RESCUE_LOW + RESCUE_BYTES)
#define THREAD_STACK_END 1776           // the ordinary stack: TEB_STACK_END and TEB_GUARANTEE
#define THREAD_GUARANTEE 1784

// Fields of the block of a thread, gs:[...]
#define TEB_STACK_HIGH 0x8
#define TEB_STACK_LOW 0x10              // end of the memory it can use now
#define TEB_STACK_END 0x1478            // lowest address
#define TEB_GUARANTEE 0x1748            // 32 bits: SetThreadStackGuarantee
#define TEB_SLOTS 0x1480
#define TEB_SLOTS_COUNT 64

// Run frame: what brings a thread back when the code under it fails. Its address is the rsp and the rbp of
// rt__guard, which made it: the chain of frame records ends there.
// The names of the fields are those of arm64/rt.inc
#define RUN_KEPT 0                      // rbx rbp r12 r13 r14 r15
#define RUN_FPCR 56                     // 32 bits: mxcsr of the frames above
#define RUN_REGION 64                   // looks like a region record: only REGION_CHUNK is used
#define RUN_CHUNK (RUN_REGION + REGION_CHUNK) // its own address, so it also looks like a chunk
#define RUN_STAMP (RUN_CHUNK + CHUNK_STAMP)
#define RUN_LINK (RUN_CHUNK + CHUNK_LINK) // regions of the frames above: region, key
#define RUN_PREV 112
#define RUN_TRAP 120                    // address for the record of a failure
#define RUN_TASK 128                    // THREAD_TASK and THREAD_SCOPE of the frames above
#define RUN_IN_PIECE 144                // 32 bits each: THREAD_IN_PIECE, THREAD_BLOCKS
#define RUN_BLOCKS 148
#define RUN_OWNED 152                   // region that ends when the code fails: that of the task, or 0
#define RUN_HELD 160                    // THREAD_HELD of the frames above
#define RUN_USES 168                    // THREAD_USES of the frames above
#define RUN_READS 176                   // 32 bits: THREAD_READS of the frames above
#define RUN_SCOPE 192                   // scope of the code that runs under the frame
#define RUN_OWN (RUN_SCOPE + SCOPE_BYTES) // THREAD_OWN of the frames above
#define RUN_BYTES (RUN_OWN + 16)
#define RANK_RUN 2                      // of the chunk that is none

// ---- pieces ------------------------------------------------------------------------------------------------------------

.macro PUBLIC name
.globl \name
.type \name, @function
\name:
.endm

.macro PRIVATE name
.globl \name
.hidden \name
.type \name, @function
\name:
.endm

// A row of the table that rt_symbol reads
.macro SYMBOL_ROW name
.section .rodata.name.\name, "a", @progbits
.Lname_\name:
.asciz "\name"
.section rt_syms, "aw", @progbits
.p2align 3
.quad .Lname_\name, \name
.endm

.macro FUNC name
SYMBOL_ROW \name
.section .text.\name, "ax", @progbits
.p2align 5
PUBLIC \name
.endm

// A routine that compiled programs ask for by its name in C. Not in rt_syms: the name is not one of the runtime
.macro NAMED name
.section .text.\name, "ax", @progbits
.p2align 5
PUBLIC \name
.endm

.macro INNER name
.section .text.\name, "ax", @progbits
.p2align 4
PRIVATE \name
.endm

// Stays in the piece of the routine in front of it: a routine that several pieces use is an INNER
.macro LOCAL name
.p2align 4
\name:
.endm

// \bytes zeros that all routines of the file share
.macro ZEROS name, bytes, align
.section .bss.\name, "aw", @nobits
.p2align \align
\name:
.zero \bytes
.endm

// The same for all files
.macro ZEROS_SHARED name, bytes, align
.section .bss.\name, "aw", @nobits
.p2align \align
.globl \name
.hidden \name
\name:
.zero \bytes
.endm

// Texts that belong to the routines of one file
.macro TEXTS
.section .rodata, "a", @progbits
.endm

// ---- frames ------------------------------------------------------------------------------------------------------------

// Frame record alone. rsp is a multiple of 16 behind it
.macro ENTER
    push rbp
    mov rbp, rsp
.endm

.macro LEAVE
    pop rbp
.endm

// Frame record and rbx r12 r13 r14 r15; rsp is a multiple of 16 behind it when \room is
.macro ENTER_5 room=0
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, \room + 8
.endm

.macro LEAVE_5 room=0
    add rsp, \room + 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
.endm

// Frame of a routine that "keeps" and still calls routines that do not. rsp is a multiple of 16 behind it
#define KEEP_FRAME (16 * 16 + 32)
.macro KEEP_ALL
    push rbp
    mov rbp, rsp
    sub rsp, KEEP_FRAME
    mov [rsp + 256], r8
    mov [rsp + 264], r9
    mov [rsp + 272], r10
    .irp i, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15
    vmovups [rsp + 16 * \i], xmm\i
    .endr
.endm

.macro UNKEEP_ALL
    .irp i, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15
    vmovups xmm\i, [rsp + 16 * \i]
    .endr
    mov r8, [rsp + 256]
    mov r9, [rsp + 264]
    mov r10, [rsp + 272]
    add rsp, KEEP_FRAME
    pop rbp
.endm

// Once in each piece that looks at headers, behind the last look: a header is not what it was
.macro DAMAGED
99: call rt__damaged
.endm

// ---- threads -----------------------------------------------------------------------------------------------------------

// Record of this thread, to \none when it has none yet. rt__key is the byte offset of our slot in the block of the thread
// (gs), 0 = there is no slot yet
.macro THREAD reg, none
    mov \reg, [rip + rt__key]
    test \reg, \reg
    jz \none
    mov \reg, gs:[\reg]
    test \reg, \reg
    jz \none
.endm

// A stack overflow happens here or not at all in what follows: it must not come while a lock is held, nor inside of the
// system, where nobody can catch it. So every FUNC that takes a lock or calls Windows begins with it. Page by page, so
// that no page is stepped over
.macro PROBE
    .irp i, 1, 2, 3, 4
    cmp byte ptr [rsp - PROBE_BYTES / 4 * \i], 0
    .endr
.endm

// The blocks nobody uses (memory.S). Leaves the address of the pool in rbx
.macro LOCK_POOL
    lea rbx, [rip + rt__pool]
    mov rdi, rbx
    call rt__lock_take
.endm

.macro UNLOCK_POOL
    mov rdi, rbx
    call rt__lock_give
.endm

// \out = the record for a failure on this thread, \thread = record of the thread
.macro TRAP_RECORD out, thread
    mov \out, [\thread + THREAD_RUN]
    test \out, \out
    jz 7771f
    mov \out, [\out + RUN_TRAP]
    jmp 7772f
7771:
    lea \out, [\thread + THREAD_TRAP]
7772:
.endm

// ---- Windows ----------------------------------------------------------------------------------------------------------

// Calls a function of Windows: the caller has put its arguments into rcx rdx r8 r9 and, from the fifth on, at
// [rsp + 32], [rsp + 40]...; it has at least 32 bytes at rsp for the callee. rdi and rsi are kept as well
.macro WIN name
    call [rip + __imp_\name]
.endm

// ---- several threads: pool.S, scope.S, task.S, lock.S, par.S, stall.S -------------------------------------------------
//
// Order of steps. This processor shows loads in their order and stores in theirs; only a store and a load of another word
// behind it can change places. Where that matters the store is an xchg, or an operation with lock stands between them, or mfence.
// So where the files for ARM64 have ldar, stlr or dmb ishld there is a plain mov here.
//
// In these files rbx = rt__crew and r12 = record of this thread wherever a routine says so.

// Leaves the address of the list in r13
.macro LOCK_THREADS
    lea r13, [rip + rt__threads]
    mov rdi, r13
    call rt__lock_take
.endm

.macro UNLOCK_THREADS
    mov rdi, r13
    call rt__lock_give
.endm

// Places where the order of steps of several threads matters: the build for stress tests lets a random time pass there
.macro YIELD_POINT
#ifdef RT_STRESS
    call rt__stress                     // keeps all registers and the flags
#endif
.endm

// rt__tasks: routines for tasks that others call only when the program has tasks, addresses, 0 = it has none (yet). Who makes the
// first task or takes the first lock sets them, like rt__task_closer: a program without tasks is linked without all that
#define TASKS_FINISH 0                  // rt__scope_finish
#define TASKS_FAIL 8                    // rt__scopes_fail
#define TASKS_SERVE 16                  // rt__queues_serve
#define TASKS_UNLOCK 24                 // rt__locks_fail
#define TASKS_BYTES 32
