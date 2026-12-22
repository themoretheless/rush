#include "defs.inc"

// The loader maps zero-filled pages on demand and reclaims them at dlclose.
// Only the prefix actually touched by an execution needs to be cleared.
#define ARENA_SLAB_BYTES (32 * 1024 * 1024)
// A thread of an execution with a task group bumps a chunk of its own and
// meets the other threads only when the chunk runs out. The record lives
// behind a thread key and outlives executions; the epoch tells it that its
// chunk went with the previous one.
#define TLAB_CUR                0
#define TLAB_END                8
#define TLAB_EPOCH              16
#define TLAB_NEXT               24      // size of the next chunk
#define TLAB_SIZE               32
#define TLAB_FIRST_CHUNK        4096    // doubles up to TLAB_LAST_CHUNK
#define TLAB_LAST_CHUNK         (256 * 1024)
#define TLAB_MAX_REQUEST        2048    // larger requests go to the shared arena
.zerofill __DATA,__bss,_g_arena_primary,ARENA_SLAB_BYTES,6

.section __DATA,__data
.p2align 6
_g_pool_state:      .quad 0     // 0=uninit, 1=initing, 2=ready
_g_stop_flag:       .long 0
_g_num_workers:     .long 0
_g_cfg_threads:     .long 0
_g_sleeping:        .long 0
.p2align 3
_g_worker_key:      .quad 0
_g_deques_ptr:      .quad 0
_g_global_buf:      .quad 0
_g_global_head:     .quad 0
_g_global_tail:     .quad 0
_g_global_len:      .quad 0
_g_global_cap:      .quad 0     // ring capacity in jobs, a power of two
_g_global_approx:   .quad 0
_g_atexit_done:     .long 0
.p2align 2
_g_exec_lock:       .long 0
_g_arena_lock:      .long 0
.p2align 3
_g_arena_head:      .quad 0
_g_arena_epoch:     .quad 1     // executions the arena has served, plus one
_g_tlab_key1:       .quad 0     // thread key of the chunk records plus one, 0 until made
// Overflow (base, used, capacity) must remain adjacent for the serial path.
_g_arena_prim_dirty: .quad 0    // monotonic high-water mark of bytes ever used in primary slab
_g_arena_prim_used:  .quad 0
_g_arena_ovf_base:   .quad 0
_g_arena_ovf_used:   .quad 0
_g_arena_ovf_cap:    .quad 0
_g_arena_ovf_dirty:  .quad 0
_g_arena_ovf_list:   .quad 0
_g_arena_ovf_pool:   .quad 0
_g_arena_ovf_pool_n: .quad 0
.p2align 3
_g_scope_pool_head:  .quad 0
_g_scope_pool_cnt:   .long 0
_g_scope_pool_lock:  .long 0
.p2align 4
_g_empty_buf_zero:  .quad 0, 0
_g_empty_buf:       .quad _g_empty_buf_zero, 0, 0, 0
_g_empty_str:       .quad 0, 0
_g_empty_range:     .quad 0, 0, 1, 0

.p2align 4
_g_worker_threads:  .space (RUSH_MAX_WORKERS * 8)
_g_global_mu:       .space 64
_g_wake_cv:         .space 64

.section __TEXT,__text,regular,pure_instructions
.p2align 2

// Helper macro equivalent note: keep x18 untouched, sp 16-byte aligned.

#include "work_queues.inc"
#include "worker_pool.inc"
#include "task_groups.inc"
#include "jit_tasks.inc"
#include "channels.inc"
#include "parallel_ranges.inc"
#include "mutex.inc"

.section __TEXT,__const
.Lstr_rush_threads:
    .asciz "RUSH_THREADS"

.section __TEXT,__text,regular,pure_instructions
.p2align 2

#include "execution_arena.inc"
#include "jit_values.inc"
#include "range_ops.inc"
#include "tensor_ops.inc"
#include "range_slices.inc"
#include "arena_serial.inc"

#include "region.inc"
#include "scoped_region.inc"
#include "symtab.inc"
#include "io_regions.inc"
#include "array_runtime.inc"

#include "buffer_ops.inc"
#include "byte_writers.inc"

// What the runtime keeps between executions goes with the image. The loader
// does not run __mod_term_func, so the image registers its own end when it is
// loaded. Registered first, it runs last: after the pool has joined its workers.
.section __DATA,__mod_init_func,mod_init_funcs
.p2align 3
    .quad .Lruntime_loaded

.text
.p2align 2
.Lruntime_loaded:
    adrp x0, .Lruntime_unloaded@PAGE
    add x0, x0, .Lruntime_unloaded@PAGEOFF
    mov x1, #0
    adrp x2, ___dso_handle@PAGE
    add x2, x2, ___dso_handle@PAGEOFF
    b ___cxa_atexit

.Lruntime_unloaded:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _rush_region_tls_shutdown
    bl _rush_tlab_shutdown
    bl _rush_scope_pool_shutdown
    ldp x29, x30, [sp], #16
    b _rush_arena_ovf_shutdown
