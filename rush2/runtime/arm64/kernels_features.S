// What the machine can do, and who may use a matrix unit.
//
//   rk_features() -> bits        asks the system once; the runtime calls it at start.
//                                Until then every kernel uses its NEON version.
//   rk_features_set(bits)        restricts the kernels (tests, or a user who wants NEON)
//   rk_sme_enter() -> token      the matrix unit of the cluster this thread runs on, 0 = taken
//   rk_sme_leave(token)
//
// One matrix unit serves a whole cluster: a second thread on it adds nothing, so a
// worker that gets no token takes its next piece of work with the NEON kernels.
#include "kernels.inc"

#ifndef __ELF__
.set CAP_BF16, 24
.set CAP_I8MM, 25
.set CAP_SME2, 41
.set CAP_SME_F64F64, 42
.set CAP_SME_I8I32, 56
#else
#define AT_HWCAP 16
#define AT_HWCAP2 26
.set CAP_SHA512, 21                     // of the first word
.set CAP_I8MM, 13                       // of the second one
.set CAP_BF16, 14
.set CAP_SME_F64F64, 25
.set CAP_SME_I8I32, 26
.set CAP_SME2, 37
#endif
.set CLUSTERS, 16
.set TOKEN_STRIDE, 128                  // one cache line of the coherence protocol each

#ifndef __ELF__
// x0 = address of a name, x1 = place for 16 bytes -> x0 = first 8 bytes, 0 when unknown
.macro ASK_SYSTEM name
    adr x0, \name
    bl Lask_system
.endm
#endif

FUNC rk_features
    FETCH x0, x9, _rk_feature_word
    tbz x0, #FEATURE_KNOWN, 1f
    and x0, x0, #~(1 << FEATURE_KNOWN)
    ret
1:  stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, #0
#ifdef __ELF__
    mov x0, #AT_HWCAP
    bl getauxval
    ubfx x19, x0, #CAP_SHA512, #1
    lsl x19, x19, #FEATURE_SHA512
    mov x0, #AT_HWCAP2
    bl getauxval
#else
    ASK_SYSTEM Lname_caps
#endif
    mov x20, x0
    ubfx x9, x20, #CAP_BF16, #1
    orr x19, x19, x9, lsl #FEATURE_BF16
    ubfx x9, x20, #CAP_I8MM, #1
    orr x19, x19, x9, lsl #FEATURE_I8MM
    NUMBER x9, (1 << CAP_SME2 | 1 << CAP_SME_F64F64 | 1 << CAP_SME_I8I32)
    bics xzr, x9, x20
    b.ne 2f
    rdsvl x9, #1
    cmp x9, #64
    cset x9, eq
    orr x19, x19, x9, lsl #FEATURE_SME
2:
#ifndef __ELF__                         // Linux: all threads share one unit until the clusters are known
    ASK_SYSTEM Lname_small_cores
    mov x20, x0
    ASK_SYSTEM Lname_cluster
    ADDRESS x9, _rk_clusters
    mov w10, w0
    stp w20, w10, [x9]
#endif
    orr x0, x19, #(1 << FEATURE_KNOWN)
    ADDRESS x9, _rk_feature_word
    stlr x0, [x9]
    mov x0, x19
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

#ifndef __ELF__
LOCAL Lask_system
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp xzr, xzr, [sp, #16]
    mov x9, #16
    str x9, [sp, #32]
    add x1, sp, #16
    add x2, sp, #32
    mov x3, #0
    mov x4, #0
    bl _sysctlbyname
    ldr x9, [sp, #16]
    cmp w0, #0
    csel x0, x9, xzr, eq
    ldp x29, x30, [sp], #48
    ret

Lname_caps:
    .asciz "hw.optional.arm.caps"
Lname_small_cores:
    .asciz "hw.perflevel1.logicalcpu"
Lname_cluster:
    .asciz "hw.perflevel0.cpusperl2"
#endif

FUNC rk_features_set
    orr x0, x0, #(1 << FEATURE_KNOWN)
    ADDRESS x9, _rk_feature_word
    stlr x0, [x9]
    ret

// The system numbers the efficiency cores first, then the performance cores
// cluster by cluster.
FUNC rk_sme_enter
    UNLESS_FEATURE FEATURE_SME, 9f
#ifdef __ELF__
    mov x0, #0
#else
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str xzr, [sp, #16]
    add x0, sp, #16
    bl _pthread_cpu_number_np
    ldr x0, [sp, #16]
    ldp x29, x30, [sp], #32
    ADDRESS x9, _rk_clusters
    ldp w10, w11, [x9]
    subs x0, x0, x10
    b.lo 1f
    cbz w11, 1f
    udiv x0, x0, x11
    add x0, x0, #1
    cmp x0, #CLUSTERS
    b.lo 2f
1:  mov x0, #0
2:
#endif
    ADDRESS x9, _rk_sme_tokens
    add x0, x9, x0, lsl #7
    ldr w10, [x0]
    cbnz w10, 9f
    mov w10, #1
    swpa w10, w11, [x0]
    cbnz w11, 9f
    ret
9:  mov x0, #0
    ret

FUNC rk_sme_leave
    cbz x0, 1f
    stlr wzr, [x0]
1:  ret

ZEROS _rk_feature_word, 8, 3
.globl _rk_feature_word
#ifdef __ELF__
.hidden _rk_feature_word
#else
ZEROS _rk_clusters, 8, 3
#endif
ZEROS _rk_sme_tokens, CLUSTERS * TOKEN_STRIDE, 7
