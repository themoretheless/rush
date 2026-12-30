// Direct NCCL multi-GPU collective runtime bindings loaded lazily via dlopen.
// Supports RUSH_NCCL_LIB override for testing and custom library paths.
// Assembles cleanly for both arm64-apple-macos14 and aarch64-linux-gnu.
#include "sys.inc"

#define RTLD_NOW_FLAG 2
#define ENOTSUP_ERR 95
#define EINVAL_ERR 22
#define EMFILE_ERR 24
#define ENOMEM_ERR 12
#define MAX_NCCL_COMMS 64

TEXTS
Lncl_env:           .asciz "RUSH_NCCL_LIB"
Lncl_paths:
#ifdef __ELF__
    .asciz "libnccl.so.2"
    .asciz "libnccl.so"
#else
    .asciz "libnccl.dylib"
#endif
    .byte 0

Lncl_sym_ver:       .asciz "ncclGetVersion"
Lncl_sym_uid:       .asciz "ncclGetUniqueId"
Lncl_sym_init_r:    .asciz "ncclCommInitRank"
Lncl_sym_init_a:    .asciz "ncclCommInitAll"
Lncl_sym_destroy:   .asciz "ncclCommDestroy"
Lncl_sym_gstart:    .asciz "ncclGroupStart"
Lncl_sym_gend:      .asciz "ncclGroupEnd"
Lncl_sym_ar:        .asciz "ncclAllReduce"
Lncl_sym_bcast:     .asciz "ncclBroadcast"
Lncl_sym_ag:        .asciz "ncclAllGather"
Lncl_sym_rs:        .asciz "ncclReduceScatter"
Lncl_sym_send:      .asciz "ncclSend"
Lncl_sym_recv:      .asciz "ncclRecv"

ZEROS _rt__ncl_lock, 16, 3
ZEROS _rt__ncl_tried, 8, 3
ZEROS _rt__ncl_ver_fn, 8, 3
ZEROS _rt__ncl_uid_fn, 8, 3
ZEROS _rt__ncl_init_r_fn, 8, 3
ZEROS _rt__ncl_init_a_fn, 8, 3
ZEROS _rt__ncl_destroy_fn, 8, 3
ZEROS _rt__ncl_gstart_fn, 8, 3
ZEROS _rt__ncl_gend_fn, 8, 3
ZEROS _rt__ncl_ar_fn, 8, 3
ZEROS _rt__ncl_bcast_fn, 8, 3
ZEROS _rt__ncl_ag_fn, 8, 3
ZEROS _rt__ncl_rs_fn, 8, 3
ZEROS _rt__ncl_send_fn, 8, 3
ZEROS _rt__ncl_recv_fn, 8, 3
ZEROS _rt__ncl_comms, MAX_NCCL_COMMS * 8, 3

.macro NCL_LOAD sym, dst
    mov x0, x20
    ADDRESS x1, \sym
    bl _dlsym
    ADDRESS x9, \dst
    str x0, [x9]
.endm

LOCAL Lncl_init
    ENTER_6
    ADDRESS x19, _rt__ncl_lock
    mov x0, x19
    bl _os_unfair_lock_lock
    ADDRESS x9, _rt__ncl_tried
    ldr x10, [x9]
    cbnz x10, 8f
    mov x10, #1
    str x10, [x9]

    mov x20, #0
    ADDRESS x0, Lncl_env
    bl _getenv
    cbz x0, 1f
    ldrb w9, [x0]
    cbz w9, 1f
    mov x1, #RTLD_NOW_FLAG
    bl _dlopen
    mov x20, x0
1:  cbnz x20, 3f
    ADDRESS x21, Lncl_paths
2:  ldrb w9, [x21]
    cbz w9, 8f
    mov x0, x21
    mov x1, #RTLD_NOW_FLAG
    bl _dlopen
    mov x20, x0
    cbnz x20, 3f
    mov x0, x21
    bl _strlen
    add x21, x21, x0
    add x21, x21, #1
    b 2b

3:  NCL_LOAD Lncl_sym_ver, _rt__ncl_ver_fn
    NCL_LOAD Lncl_sym_uid, _rt__ncl_uid_fn
    NCL_LOAD Lncl_sym_init_r, _rt__ncl_init_r_fn
    NCL_LOAD Lncl_sym_init_a, _rt__ncl_init_a_fn
    NCL_LOAD Lncl_sym_destroy, _rt__ncl_destroy_fn
    NCL_LOAD Lncl_sym_gstart, _rt__ncl_gstart_fn
    NCL_LOAD Lncl_sym_gend, _rt__ncl_gend_fn
    NCL_LOAD Lncl_sym_ar, _rt__ncl_ar_fn
    NCL_LOAD Lncl_sym_bcast, _rt__ncl_bcast_fn
    NCL_LOAD Lncl_sym_ag, _rt__ncl_ag_fn
    NCL_LOAD Lncl_sym_rs, _rt__ncl_rs_fn
    NCL_LOAD Lncl_sym_send, _rt__ncl_send_fn
    NCL_LOAD Lncl_sym_recv, _rt__ncl_recv_fn

8:  mov x0, x19
    bl _os_unfair_lock_unlock
    ADDRESS x9, _rt__ncl_ar_fn
    ldr x0, [x9]
    cmp x0, #0
    cset x0, ne
    LEAVE_6
    ret

LOCAL Lncl_store
    // x0 = raw ncclComm_t -> handle (1..MAX) or -EMFILE
    ENTER_6
    mov x20, x0
    ADDRESS x19, _rt__ncl_lock
    mov x0, x19
    bl _os_unfair_lock_lock
    ADDRESS x21, _rt__ncl_comms
    mov x22, #0
1:  cmp x22, #MAX_NCCL_COMMS
    b.hs 2f
    ldr x9, [x21, x22, lsl #3]
    cbz x9, 3f
    add x22, x22, #1
    b 1b
2:  mov x0, x19
    bl _os_unfair_lock_unlock
    mov x0, #-EMFILE_ERR
    b 9f
3:  str x20, [x21, x22, lsl #3]
    mov x0, x19
    bl _os_unfair_lock_unlock
    add x0, x22, #1
9:  LEAVE_6
    ret

LOCAL Lncl_get
    sub x9, x0, #1
    cmp x9, #MAX_NCCL_COMMS
    b.hs 1f
    ADDRESS x10, _rt__ncl_comms
    ldr x0, [x10, x9, lsl #3]
    ret
1:  mov x0, #0
    ret

FUNC rt_nccl_available
    ENTER_6
    bl Lncl_init
    LEAVE_6
    ret

FUNC rt_nccl_version
    FRAME 16
    bl Lncl_init
    cbz x0, 1f
    ADDRESS x9, _rt__ncl_ver_fn
    ldr x16, [x9]
    cbz x16, 1f
    str wzr, [sp, #0]
    mov x0, sp
    blr x16
    cbnz w0, 1f
    ldrsw x0, [sp, #0]
    b 2f
1:  mov x0, #0
2:  FRAME_END
    ret

FUNC rt_nccl_unique_id
    ENTER_6
    cbz x0, 8f
    mov x19, x0
    bl Lncl_init
    cbz x0, 7f
    ADDRESS x9, _rt__ncl_uid_fn
    ldr x16, [x9]
    cbz x16, 7f
    mov x0, x19
    blr x16
    sxtw x0, w0
    b 9f
7:  mov x0, #-ENOTSUP_ERR
    b 9f
8:  mov x0, #-EINVAL_ERR
9:  LEAVE_6
    ret

// rt_nccl_comm_init_rank(nranks, uid_128, rank) -> handle (1..64) or -errno
FUNC rt_nccl_comm_init_rank
    FRAME 16
    mov x19, x0
    mov x20, x1
    mov x21, x2
    bl Lncl_init
    cbz x0, Lncl_ir_notsup
    ADDRESS x9, _rt__ncl_init_r_fn
    ldr x16, [x9]
    cbz x16, Lncl_ir_notsup
    str xzr, [sp, #0]
    // ncclCommInitRank(ncclComm_t* comm, int nranks, ncclUniqueId commId, int rank)
    // Note: ncclUniqueId is 128 bytes passed by value on ARM64 via indirect pointer!
    mov x0, sp
    mov w1, w19
    mov x2, x20
    mov w3, w21
    blr x16
    cbnz w0, Lncl_ir_err
    ldr x0, [sp, #0]
    bl Lncl_store
    b Lncl_ir_ret
Lncl_ir_err:
    sxtw x0, w0
    neg x0, x0
    b Lncl_ir_ret
Lncl_ir_notsup:
    mov x0, #-ENOTSUP_ERR
Lncl_ir_ret:
    FRAME_END
    ret

// rt_nccl_comm_init_all(ndev, devs_i32_ptr, out_handles_i64_ptr) -> 0 or -errno
FUNC rt_nccl_comm_init_all
    FRAME 16
    mov x19, x0                         // ndev
    mov x20, x1                         // devs
    mov x21, x2                         // out_handles
    cmp x19, #1
    b.lt Lncl_ia_einval
    cmp x19, #MAX_NCCL_COMMS
    b.hi Lncl_ia_einval
    bl Lncl_init
    cbz x0, Lncl_ia_notsup
    ADDRESS x9, _rt__ncl_init_a_fn
    ldr x16, [x9]
    cbz x16, Lncl_ia_notsup
    lsl x0, x19, #3
    bl _malloc
    cbz x0, Lncl_ia_enomem
    mov x22, x0                         // temp ncclComm_t[]
    mov x0, x22
    mov w1, w19
    mov x2, x20
    blr x16
    cbnz w0, Lncl_ia_err
    mov x23, #0
1:  cmp x23, x19
    b.hs 2f
    ldr x0, [x22, x23, lsl #3]
    bl Lncl_store
    str x0, [x21, x23, lsl #3]
    add x23, x23, #1
    b 1b
2:  mov x0, x22
    bl _free
    mov x0, #0
    b Lncl_ia_ret
Lncl_ia_err:
    sxtw x23, w0
    mov x0, x22
    bl _free
    mov x0, x23
    b Lncl_ia_ret
Lncl_ia_einval:
    mov x0, #-EINVAL_ERR
    b Lncl_ia_ret
Lncl_ia_enomem:
    mov x0, #-ENOMEM_ERR
    b Lncl_ia_ret
Lncl_ia_notsup:
    mov x0, #-ENOTSUP_ERR
Lncl_ia_ret:
    FRAME_END
    ret

FUNC rt_nccl_comm_destroy
    ENTER_6
    sub x19, x0, #1
    cmp x19, #MAX_NCCL_COMMS
    b.hs 8f
    ADDRESS x20, _rt__ncl_lock
    mov x0, x20
    bl _os_unfair_lock_lock
    ADDRESS x21, _rt__ncl_comms
    ldr x22, [x21, x19, lsl #3]
    str xzr, [x21, x19, lsl #3]
    mov x0, x20
    bl _os_unfair_lock_unlock
    cbz x22, 7f
    ADDRESS x9, _rt__ncl_destroy_fn
    ldr x16, [x9]
    cbz x16, 7f
    mov x0, x22
    blr x16
    sxtw x0, w0
    b 9f
7:  mov x0, #0
    b 9f
8:  mov x0, #-EINVAL_ERR
9:  LEAVE_6
    ret

FUNC rt_nccl_group_start
    ENTER_6
    bl Lncl_init
    cbz x0, 7f
    ADDRESS x9, _rt__ncl_gstart_fn
    ldr x16, [x9]
    cbz x16, 7f
    blr x16
    sxtw x0, w0
    b 9f
7:  mov x0, #-ENOTSUP_ERR
9:  LEAVE_6
    ret

FUNC rt_nccl_group_end
    ENTER_6
    bl Lncl_init
    cbz x0, 7f
    ADDRESS x9, _rt__ncl_gend_fn
    ldr x16, [x9]
    cbz x16, 7f
    blr x16
    sxtw x0, w0
    b 9f
7:  mov x0, #-ENOTSUP_ERR
9:  LEAVE_6
    ret

// NcclArgs layout (64 bytes):
//   [0]  comm (handle)
//   [8]  count
//   [16] dtype
//   [24] op_or_peer (reduce op for AllReduce/ReduceScatter; root/peer for Broadcast/Send/Recv)
//   [32] sendbuf
//   [40] recvbuf
//   [48] stream
FUNC rt_nccl_all_reduce
    ENTER_6
    cbz x0, 8f
    mov x19, x0
    bl Lncl_init
    cbz x0, 7f
    ldr x0, [x19, #0]
    bl Lncl_get
    cbz x0, 8f
    mov x5, x0
    ADDRESS x9, _rt__ncl_ar_fn
    ldr x16, [x9]
    cbz x16, 7f
    ldr x0, [x19, #32]                  // sendbuff
    ldr x1, [x19, #40]                  // recvbuff
    ldr x2, [x19, #8]                   // count
    ldr w3, [x19, #16]                  // datatype
    ldr w4, [x19, #24]                  // op
    ldr x6, [x19, #48]                  // stream
    blr x16
    sxtw x0, w0
    b 9f
7:  mov x0, #-ENOTSUP_ERR
    b 9f
8:  mov x0, #-EINVAL_ERR
9:  LEAVE_6
    ret

FUNC rt_nccl_broadcast
    ENTER_6
    cbz x0, 8f
    mov x19, x0
    bl Lncl_init
    cbz x0, 7f
    ldr x0, [x19, #0]
    bl Lncl_get
    cbz x0, 8f
    mov x5, x0
    ADDRESS x9, _rt__ncl_bcast_fn
    ldr x16, [x9]
    cbz x16, 7f
    ldr x0, [x19, #32]                  // sendbuff
    ldr x1, [x19, #40]                  // recvbuff
    ldr x2, [x19, #8]                   // count
    ldr w3, [x19, #16]                  // datatype
    ldr w4, [x19, #24]                  // root
    ldr x6, [x19, #48]                  // stream
    blr x16
    sxtw x0, w0
    b 9f
7:  mov x0, #-ENOTSUP_ERR
    b 9f
8:  mov x0, #-EINVAL_ERR
9:  LEAVE_6
    ret

FUNC rt_nccl_all_gather
    ENTER_6
    cbz x0, 8f
    mov x19, x0
    bl Lncl_init
    cbz x0, 7f
    ldr x0, [x19, #0]
    bl Lncl_get
    cbz x0, 8f
    mov x4, x0
    ADDRESS x9, _rt__ncl_ag_fn
    ldr x16, [x9]
    cbz x16, 7f
    ldr x0, [x19, #32]                  // sendbuff
    ldr x1, [x19, #40]                  // recvbuff
    ldr x2, [x19, #8]                   // sendcount
    ldr w3, [x19, #16]                  // datatype
    ldr x5, [x19, #48]                  // stream
    blr x16
    sxtw x0, w0
    b 9f
7:  mov x0, #-ENOTSUP_ERR
    b 9f
8:  mov x0, #-EINVAL_ERR
9:  LEAVE_6
    ret

FUNC rt_nccl_reduce_scatter
    ENTER_6
    cbz x0, 8f
    mov x19, x0
    bl Lncl_init
    cbz x0, 7f
    ldr x0, [x19, #0]
    bl Lncl_get
    cbz x0, 8f
    mov x5, x0
    ADDRESS x9, _rt__ncl_rs_fn
    ldr x16, [x9]
    cbz x16, 7f
    ldr x0, [x19, #32]                  // sendbuff
    ldr x1, [x19, #40]                  // recvbuff
    ldr x2, [x19, #8]                   // recvcount
    ldr w3, [x19, #16]                  // datatype
    ldr w4, [x19, #24]                  // op
    ldr x6, [x19, #48]                  // stream
    blr x16
    sxtw x0, w0
    b 9f
7:  mov x0, #-ENOTSUP_ERR
    b 9f
8:  mov x0, #-EINVAL_ERR
9:  LEAVE_6
    ret

FUNC rt_nccl_send
    ENTER_6
    cbz x0, 8f
    mov x19, x0
    bl Lncl_init
    cbz x0, 7f
    ldr x0, [x19, #0]
    bl Lncl_get
    cbz x0, 8f
    mov x4, x0
    ADDRESS x9, _rt__ncl_send_fn
    ldr x16, [x9]
    cbz x16, 7f
    ldr x0, [x19, #32]                  // sendbuff
    ldr x1, [x19, #8]                   // count
    ldr w2, [x19, #16]                  // datatype
    ldr w3, [x19, #24]                  // peer
    ldr x5, [x19, #48]                  // stream
    blr x16
    sxtw x0, w0
    b 9f
7:  mov x0, #-ENOTSUP_ERR
    b 9f
8:  mov x0, #-EINVAL_ERR
9:  LEAVE_6
    ret

FUNC rt_nccl_recv
    ENTER_6
    cbz x0, 8f
    mov x19, x0
    bl Lncl_init
    cbz x0, 7f
    ldr x0, [x19, #0]
    bl Lncl_get
    cbz x0, 8f
    mov x4, x0
    ADDRESS x9, _rt__ncl_recv_fn
    ldr x16, [x9]
    cbz x16, 7f
    ldr x0, [x19, #40]                  // recvbuff
    ldr x1, [x19, #8]                   // count
    ldr w2, [x19, #16]                  // datatype
    ldr w3, [x19, #24]                  // peer
    ldr x5, [x19, #48]                  // stream
    blr x16
    sxtw x0, w0
    b 9f
7:  mov x0, #-ENOTSUP_ERR
    b 9f
8:  mov x0, #-EINVAL_ERR
9:  LEAVE_6
    ret
