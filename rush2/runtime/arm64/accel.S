// Hardware matrix/vector kernel wrappers (SME/NEON rk_* kernels + Apple AMX via Accelerate.framework).
// Assembles cleanly for both arm64-apple-macos14 and aarch64-linux-gnu.
#include "sys.inc"

#define RTLD_NOW_FLAG 2
#define ENOTSUP_ERR 95
#define EINVAL_ERR 22
#define ENOMEM_ERR 12

#ifndef __ELF__
TEXTS
Laccel_path:
    .asciz "/System/Library/Frameworks/Accelerate.framework/Accelerate"
Laccel_sgemm:
    .asciz "cblas_sgemm"
Laccel_dgemm:
    .asciz "cblas_dgemm"

ZEROS _rt__amx_lock, 16, 3
ZEROS _rt__amx_sgemm_fn, 8, 3
ZEROS _rt__amx_dgemm_fn, 8, 3
ZEROS _rt__amx_tried, 8, 3
#endif

// ---- Apple SME / NEON rk_* wrappers -------------------------------------------------------------------------------

// rt_rk_features() -> feature bits (bit 0 = SME, bit 1 = BF16, bit 2 = I8MM, bit 3 = SHA512)
FUNC rt_rk_features
    ENTER_6
    bl _rk_features
    LEAVE_6
    ret

// RkGemmArgs layout:
//   [0]  m, [8] n, [16] k, [24] lda, [32] ldb, [40] ldc
//   [48] beta (0 or 1), [56] turned (bit0=transA, bit1=transB)
//   [64] a, [72] b, [80] c
// rt_rk_gemm_T(args: Ptr<RkGemmArgs>) -> 0 or -errno. Convert the
// library layout to the same record as generated products, so both
// enter streaming mode with identical signal protection.
.macro GEMM t
FUNC rt_rk_gemm_\t
    FRAME 96
    cbz x0, 7f
    ldp x8, x9, [x0]
    cmp x8, #1
    b.lt 6f
    cmp x9, #1
    b.lt 6f
    ldp x10, x12, [x0, #16]             // k, lda
    ldp x14, x16, [x0, #32]             // ldb, ldc
    ldp x17, x20, [x0, #48]             // beta, turned
    ldp x11, x13, [x0, #64]             // a, b
    ldr x15, [x0, #80]                  // c
    stp x8, x9, [sp]
    stp x10, x11, [sp, #16]
    stp x12, x13, [sp, #32]
    stp x14, x15, [sp, #48]
    str x16, [sp, #64]
    stp x17, x20, [sp, #80]
    mov x0, sp
.ifc \t, f32
    cmp x10, #1
    csel x20, x20, xzr, ge
    cbz x20, 1f
    bl _rt_product_f32_t_work
    b 2f
.endif
1:  bl _rt_product_\t\()_work
2:  cbz x0, 3f
    bl _malloc
    cbz x0, 8f
3:  mov x19, x0
    str x19, [sp, #72]
    mov x0, sp
.ifc \t, f32
    cbz x20, 4f
    bl _rt_product_f32_t
    b 5f
.endif
4:  bl _rt_product_\t
5:  cbz x19, 6f
    mov x0, x19
    bl _free
6:  mov x0, #0
    b 9f
7:  mov x0, #-EINVAL_ERR
    b 9f
8:  mov x0, #-ENOMEM_ERR
9:  FRAME_END
    ret
.endm
GEMM f32
GEMM f64

// rt_rk_gemv_T(m, n, a, lda, x, y) -> 0. Both tensor calls and
// compiler-generated products reach this entry. On receiving a signal
// in streaming mode, macOS loses the upper parts of the Z registers.
// Cover the entire product. For short rows and small matrices NEON is
// faster than changing the thread mask twice.
.macro GEMV t, threshold
FUNC rt_rk_gemv_\t
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x0, x1, [sp, #16]
    stp x2, x3, [sp, #32]
    stp x4, x5, [sp, #48]
    bl _rk_features
    tbz x0, #0, 1f
    ldp x8, x9, [sp, #16]
    mul x10, x8, x9
    cmp x10, #\threshold
    b.lo 1f
    add x0, sp, #64
    bl _rt_signals_block
    cbnz w0, 1f
    ldp x0, x1, [sp, #16]
    ldp x2, x3, [sp, #32]
    ldp x4, x5, [sp, #48]
    bl _rk_gemv_\t
    add x0, sp, #64
    bl _rt_signals_restore
    cbnz w0, 99f
    b 2f
1:  ldp x0, x1, [sp, #16]
    ldp x2, x3, [sp, #32]
    ldp x4, x5, [sp, #48]
    bl _rk_gemv_\t\()_neon
2:  mov x0, #0
    ldp x29, x30, [sp], #80
    ret
    DAMAGED
.endm
GEMV f32, 8192
GEMV f64, 4096
GEMV f16, 4096
GEMV bf16, 4096

// rt_rk_unpack_q5_0(rows, blocks_per_row, byte_stride, a, y)
// Unpack an exact f32 tile. Keep the activations in f32 and leave the
// order of accumulation to the same GEMM as for plain f32 weights.
// In GGML Q5_0 the two nibbles of byte i belong to i and i+16. The
// corresponding bit of qh cancels the subtraction of 16 when set.
.macro Q5_FLOAT v
    sshll v16.8h, \v\().8b, #0
    sshll2 v17.8h, \v\().16b, #0
    sshll v18.4s, v16.4h, #0
    sshll2 v19.4s, v16.8h, #0
    sshll v20.4s, v17.4h, #0
    sshll2 v21.4s, v17.8h, #0
    scvtf v18.4s, v18.4s
    scvtf v19.4s, v19.4s
    scvtf v20.4s, v20.4s
    scvtf v21.4s, v21.4s
    fmul v18.4s, v18.4s, v0.s[0]
    fmul v19.4s, v19.4s, v0.s[0]
    fmul v20.4s, v20.4s, v0.s[0]
    fmul v21.4s, v21.4s, v0.s[0]
    stp q18, q19, [x4], #32
    stp q20, q21, [x4], #32
.endm
.macro Q5_MASKS
    mov x7, #0x0201
    movk x7, #0x0804, lsl #16
    movk x7, #0x2010, lsl #32
    movk x7, #0x8040, lsl #48
    dup v22.2d, x7
    movi v23.16b, #0
    movi v24.16b, #1
    ins v23.d[1], v24.d[1]
    movi v24.16b, #2
    add v24.16b, v24.16b, v23.16b
    movi v25.16b, #15
    movi v26.16b, #240
.endm

// Four mask bytes, then 16 nibble pairs. v22..v26 hold the constants.
.macro Q5_CODES p, lo, hi
    ldr s17, [\p], #4
    ldr q18, [\p], #16
    tbl v19.16b, {v17.16b}, v23.16b
    tbl v20.16b, {v17.16b}, v24.16b
    cmtst v19.16b, v19.16b, v22.16b
    cmtst v20.16b, v20.16b, v22.16b
    and \lo\().16b, v18.16b, v25.16b
    ushr \hi\().16b, v18.16b, #4
    bic v19.16b, v26.16b, v19.16b
    bic v20.16b, v26.16b, v20.16b
    orr \lo\().16b, \lo\().16b, v19.16b
    orr \hi\().16b, \hi\().16b, v20.16b
.endm

FUNC rt_rk_unpack_q5_0
    cbz x0, 3f
    cbz x1, 3f
    Q5_MASKS
1:  mov x5, x3
    mov x6, x1
    add x3, x3, x2
2:  ldr h0, [x5], #2
    fcvt s0, h0
    Q5_CODES x5, v5, v6
    Q5_FLOAT v5
    Q5_FLOAT v6
    subs x6, x6, #1
    b.ne 2b
    subs x0, x0, #1
    b.ne 1b
3:  mov x0, #0
    ret

// For one vector, transpose the signed bytes of four rows in registers.
// Each lane of an accumulator is one row. Follow the f32 GEMM chain exactly, without
// quantizing the input vector or reducing a partial sum across lanes.
.macro Q5_ACCUM packed, acc, scale
    sshll v17.8h, \packed\().8b, #0
    sshll2 v18.8h, \packed\().16b, #0
    sshll v19.4s, v17.4h, #0
    sshll2 v20.4s, v17.8h, #0
    sshll v21.4s, v18.4h, #0
    sshll2 v18.4s, v18.8h, #0
    scvtf v19.4s, v19.4s
    scvtf v20.4s, v20.4s
    scvtf v21.4s, v21.4s
    scvtf v18.4s, v18.4s
    fmul v19.4s, v19.4s, \scale\().4s
    fmul v20.4s, v20.4s, \scale\().4s
    fmul v21.4s, v21.4s, \scale\().4s
    fmul v18.4s, v18.4s, \scale\().4s
    fmla \acc\().4s, v19.4s, v27.s[0]
    fmla \acc\().4s, v20.4s, v27.s[1]
    fmla \acc\().4s, v21.4s, v27.s[2]
    fmla \acc\().4s, v18.4s, v27.s[3]
.endm
.macro Q5_ROWS a, b, c, d
    zip1 v17.16b, \a\().16b, \b\().16b
    zip2 v18.16b, \a\().16b, \b\().16b
    zip1 v19.16b, \c\().16b, \d\().16b
    zip2 v20.16b, \c\().16b, \d\().16b
    zip1 \a\().8h, v17.8h, v19.8h
    zip2 \b\().8h, v17.8h, v19.8h
    zip1 \c\().8h, v18.8h, v20.8h
    zip2 \d\().8h, v18.8h, v20.8h
.endm

.macro Q5_FOUR a, b, c, d
    ldr h0, [\a], #2
    ld1 {v0.h}[1], [\b], #2
    ld1 {v0.h}[2], [\c], #2
    ld1 {v0.h}[3], [\d], #2
    fcvtl v0.4s, v0.4h
    Q5_CODES \a, v1, v5
    Q5_CODES \b, v2, v6
    Q5_CODES \c, v3, v7
    Q5_CODES \d, v4, v16
    Q5_ROWS v1, v2, v3, v4
    Q5_ROWS v5, v6, v7, v16
.endm

// Feed both groups the very same four activations. Interleave independent
// chains, keeping each lane's original scale, precision and column order.
.macro Q5_STEP a, b
    ldr q27, [x13], #16
    Q5_ACCUM \a, v28, v0
    .ifnb \b
        Q5_ACCUM \b, v29, v31
    .endif
.endm

// rt_rk_gemv_q5_0(rows, blocks_per_row, a, x, y). The caller handles
// non-multiples of four with the ordinary tiled product.
FUNC rt_rk_gemv_q5_0
    cbz x0, 3f
    cbz x1, 3f
    tst x0, #3
    b.ne 4f
    // The dot products are independent. Give the pool whole groups of
    // four rows, keeping the column order and the FP mode of the caller.
    // Leave small projections on this thread. At most 64 units gives
    // sleeping workers a chance to help even on the first large matrix.
    cmp x0, #64
    b.lo Lq5_serial
    mul x5, x0, x1
    cmp x5, #8192
    b.lo Lq5_serial
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x1, x2, [sp, #16]
    stp x3, x4, [sp, #32]
    lsr x2, x0, #2
    add x3, x2, #63
    lsr x3, x3, #6
    add x1, sp, #16
    ADDRESS x0, Lq5_piece
    // At most eight participants for short projections. Waking every
    // worker on every layer costs more than the remaining rows.
    mov x4, #8
    cmp x5, #512, lsl #12
    csel x4, x4, xzr, lo
    bl _rt_par_on
    ldp x29, x30, [sp], #48
    mov x0, #0
    ret

// env = { blocks_per_row, matrix, vector, result }, from..to in fours.
LOCAL Lq5_piece
    sub x6, x2, x1
    lsl x5, x1, #2
    ldp x1, x2, [x0]
    ldp x3, x4, [x0, #16]
    mov x7, #22
    mul x7, x7, x1
    madd x2, x5, x7, x2
    add x4, x4, x5, lsl #2
    lsl x0, x6, #2
LOCAL Lq5_serial
    Q5_MASKS
    mov x8, #22
    mul x8, x8, x1
    // Two independent dependency chains over the same activation block.
    // A worker can receive an odd number of four-row groups.
    cmp x0, #8
    b.lo 1f
    stp d8, d9, [sp, #-64]!
    stp d10, d11, [sp, #16]
    stp d12, d13, [sp, #32]
    stp d14, d15, [sp, #48]
5:  mov x9, x2
    add x10, x9, x8
    add x11, x10, x8
    add x12, x11, x8
    add x15, x12, x8
    add x16, x15, x8
    add x6, x16, x8
    add x7, x6, x8
    add x2, x7, x8
    mov x13, x3
    mov x14, x1
    movi v28.4s, #0
    movi v29.4s, #0
6:  Q5_FOUR x9, x10, x11, x12
    ldr h31, [x15], #2
    ld1 {v31.h}[1], [x16], #2
    ld1 {v31.h}[2], [x6], #2
    ld1 {v31.h}[3], [x7], #2
    fcvtl v31.4s, v31.4h
    Q5_CODES x15, v8, v12
    Q5_CODES x16, v9, v13
    Q5_CODES x6, v10, v14
    Q5_CODES x7, v11, v15
    Q5_ROWS v8, v9, v10, v11
    Q5_ROWS v12, v13, v14, v15
    Q5_STEP v1, v8
    Q5_STEP v2, v9
    Q5_STEP v3, v10
    Q5_STEP v4, v11
    Q5_STEP v5, v12
    Q5_STEP v6, v13
    Q5_STEP v7, v14
    Q5_STEP v16, v15
    subs x14, x14, #1
    b.ne 6b
    stp q28, q29, [x4], #32
    sub x0, x0, #8
    cmp x0, #8
    b.hs 5b
    ldp d14, d15, [sp, #48]
    ldp d12, d13, [sp, #32]
    ldp d10, d11, [sp, #16]
    ldp d8, d9, [sp], #64
    cbz x0, 3f
1:  mov x9, x2
    add x10, x9, x8
    add x11, x10, x8
    add x12, x11, x8
    mov x13, x3
    mov x14, x1
    movi v28.4s, #0
2:  Q5_FOUR x9, x10, x11, x12
    Q5_STEP v1
    Q5_STEP v2
    Q5_STEP v3
    Q5_STEP v4
    Q5_STEP v5
    Q5_STEP v6
    Q5_STEP v7
    Q5_STEP v16
    subs x14, x14, #1
    b.ne 2b
    str q28, [x4]
3:  mov x0, #0
    ret
4:  mov x0, #-EINVAL_ERR
    ret

// rt_rk_unpack_quant(kind, elements, packed, out). The caller validates
// the complete input and output spans. Never quantize the activations of
// a layer whose transpose will participate in back propagation.
FUNC rt_rk_unpack_quant
    cmp x0, #3
    b.hi 9f
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x4, x0
    mov x0, x2
    mov x2, x1
    mov x1, x3
    cbz x4, 1f
    cmp x4, #2
    b.lo 2f
    b.eq 3f
    bl _rk_dequant_q6_k
    b 4f
1:  bl _rk_dequant_q8_0
    b 4f
2:  bl _rk_dequant_q4_0
    b 4f
3:  bl _rk_dequant_q4_k
4:  ldp x29, x30, [sp], #16
    mov x0, #0
    ret
9:  mov x0, #-EINVAL_ERR
    ret

// rt_rk_gemv_quant(kind, m, n, a, stride, x, y) -> 0 or -errno
//   kind: 0=q8_0, 1=q4_0, 2=q4_k, 3=q6_k
FUNC rt_rk_gemv_quant
    FRAME 48
    mov x19, x0                         // kind
    mov x20, x1                         // m
    mov x21, x2                         // n
    mov x22, x3                         // a
    mov x23, x4                         // stride
    mov x24, x5                         // x
    str x6, [sp, #0]                    // save y
    cmp x20, #1
    b.lt Lrkq_ok
    cmp x21, #1
    b.lt Lrkq_ok
    cmp x19, #3
    b.hi Lrkq_einval
    bl _rk_features

    cmp x19, #2
    b.hs Lrkq_256
    mov x0, x21
    bl _rk_act32_bytes
    cbz x0, Lrkq_ok
    bl _malloc
    cbz x0, Lrkq_enomem
    str x0, [sp, #8]
    mov x2, x0
    mov x0, x24
    mov x1, x21
    bl _rk_act32
    b Lrkq_rows

Lrkq_256:
    mov x0, x21
    bl _rk_act256_bytes
    cbz x0, Lrkq_ok
    bl _malloc
    cbz x0, Lrkq_enomem
    str x0, [sp, #8]
    mov x2, x0
    mov x0, x24
    mov x1, x21
    bl _rk_act256

// All workers read the one prepared activation vector. The scratch space
// stays live until the last worker has finished its rows.
Lrkq_rows:
    stp x22, x23, [sp, #16]
    stp x21, x19, [sp, #32]
    mov x2, x20
    cmp x20, #64
    b.lo Lrkq_serial
    mul x9, x20, x23
    cmp x9, #1048576
    b.lo Lrkq_serial
    // At most 64 units. Only the last one may have a partial group.
    add x3, x2, #255
    lsr x3, x3, #8
    lsl x3, x3, #2
    ADDRESS x0, Lrkq_piece
    mov x1, sp
    bl _rt_par
    b Lrkq_free
Lrkq_serial:
    mov x0, sp
    mov x1, #0
    bl Lrkq_piece

Lrkq_free:
    ldr x0, [sp, #8]
    bl _free
Lrkq_ok:
    mov x0, #0
    b Lrkq_ret
Lrkq_einval:
    mov x0, #-EINVAL_ERR
    b Lrkq_ret
Lrkq_enomem:
    mov x0, #-ENOMEM_ERR
Lrkq_ret:
    FRAME_END
    ret

// env = { y, act, matrix, byte stride, columns, kind }, from..to in rows.
LOCAL Lrkq_piece
    ldp x5, x4, [x0]
    ldp x8, x3, [x0, #16]
    ldp x9, x6, [x0, #32]
    sub x0, x2, x1
    madd x2, x1, x3, x8
    add x5, x5, x1, lsl #2
    mov x1, x9
    cbz x6, 1f
    cmp x6, #2
    b.lo 2f
    b.eq 3f
    b _rk_gemv_q6_k
1:  b _rk_gemv_q8_0
2:  b _rk_gemv_q4_0
3:  b _rk_gemv_q4_k

// ---- Apple AMX via Accelerate.framework ---------------------------------------------------------------------------

#ifndef __ELF__
LOCAL Lamx_init
    ENTER_6
    ADDRESS x19, _rt__amx_lock
    mov x0, x19
    bl _os_unfair_lock_lock
    ADDRESS x9, _rt__amx_tried
    ldr x10, [x9]
    cbnz x10, 8f
    mov x10, #1
    str x10, [x9]
    ADDRESS x0, Laccel_path
    mov x1, #RTLD_NOW_FLAG
    bl _dlopen
    cbz x0, 8f
    mov x20, x0
    ADDRESS x1, Laccel_sgemm
    bl _dlsym
    ADDRESS x9, _rt__amx_sgemm_fn
    str x0, [x9]
    mov x0, x20
    ADDRESS x1, Laccel_dgemm
    bl _dlsym
    ADDRESS x9, _rt__amx_dgemm_fn
    str x0, [x9]
8:  mov x0, x19
    bl _os_unfair_lock_unlock
    ADDRESS x9, _rt__amx_sgemm_fn
    ldr x0, [x9]
    LEAVE_6
    ret
#endif

// rt_amx_available() -> 1 if Accelerate cblas_sgemm loaded, else 0
FUNC rt_amx_available
#ifdef __ELF__
    mov x0, #0
    ret
#else
    ENTER_6
    bl Lamx_init
    cmp x0, #0
    cset x0, ne
    LEAVE_6
    ret
#endif

// AmxGemmArgs layout:
//   [0]  trans_a, [8] trans_b, [16] m, [24] n, [32] k
//   [40] lda, [48] ldb, [56] ldc
//   [64] alpha (f32), [72] beta (f32)
//   [80] a, [88] b, [96] c
// rt_amx_sgemm(args: Ptr<AmxGemmArgs>) -> 0 or -errno
FUNC rt_amx_sgemm
#ifdef __ELF__
    mov x0, #-ENOTSUP_ERR
    ret
#else
    FRAME 32
    cbz x0, Lamx_einval
    mov x19, x0
    bl Lamx_init
    cbz x0, Lamx_notsup
    mov x16, x0

    ldr x9, [x19, #0]                   // trans_a
    cmp x9, #0
    mov w1, #111                        // CblasNoTrans
    mov w10, #112                       // CblasTrans
    csel w1, w10, w1, ne

    ldr x9, [x19, #8]                   // trans_b
    cmp x9, #0
    mov w2, #111
    csel w2, w10, w2, ne

    mov w0, #101                        // CblasRowMajor
    ldr w3, [x19, #16]                  // M
    ldr w4, [x19, #24]                  // N
    ldr w5, [x19, #32]                  // K
    ldr s0, [x19, #64]                  // alpha
    ldr x6, [x19, #80]                  // A
    ldr w7, [x19, #40]                  // lda
    ldr s1, [x19, #72]                  // beta
    ldr x9, [x19, #88]                  // B
    ldr w10, [x19, #48]                 // ldb
    ldr x11, [x19, #96]                 // C
    ldr w12, [x19, #56]                 // ldc
    str x9, [sp, #0]
    str w10, [sp, #8]
    str x11, [sp, #16]
    str w12, [sp, #24]
    blr x16
    mov x0, #0
    b Lamx_ret
Lamx_einval:
    mov x0, #-EINVAL_ERR
    b Lamx_ret
Lamx_notsup:
    mov x0, #-ENOTSUP_ERR
Lamx_ret:
    FRAME_END
    ret
#endif
