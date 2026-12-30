// Metal Performance Shaders (MPSMatrixMultiplication, MPSMatrixSoftMax) and direct Metal compute kernels
// (FlashAttention-2 tiled online-softmax + simdgroup_matrix 8x8 GEMM) loaded dynamically on macOS.
// On Linux/ELF provides clean stubs returning 0 / -ENOTSUP.
#include "sys.inc"

#define ENOTSUP_ERR 95
#define EINVAL_ERR 22
#define EIO_ERR 5

#ifdef __ELF__

FUNC rt_mps_available
    mov x0, #0
    ret

FUNC rt_mps_matmul
    mov x0, #-ENOTSUP_ERR
    ret

FUNC rt_mps_softmax
    mov x0, #-ENOTSUP_ERR
    ret

FUNC rt_metal_flash_attn
    mov x0, #-ENOTSUP_ERR
    ret

FUNC rt_metal_simdgroup_gemm
    mov x0, #-ENOTSUP_ERR
    ret

#else

#define SELS_TABLE _rt__mps_sels
#include "objc.inc"
MESSAGE releaseLater, "autorelease"
MESSAGE commandStatus, "status"
MESSAGE alloc, "alloc"
MESSAGE init, "init"
MESSAGE string, "stringWithUTF8String:"
MESSAGE newQueue, "newCommandQueue"
MESSAGE newBufLen, "newBufferWithBytes:length:options:"
MESSAGE newBufZero, "newBufferWithLength:options:"
MESSAGE bufContents, "contents"
MESSAGE newLib, "newLibraryWithSource:options:error:"
MESSAGE newFn, "newFunctionWithName:"
MESSAGE newPipe, "newComputePipelineStateWithFunction:error:"
MESSAGE cmdBuf, "commandBuffer"
MESSAGE compEnc, "computeCommandEncoder"
MESSAGE setPipe, "setComputePipelineState:"
MESSAGE setBuf, "setBuffer:offset:atIndex:"
MESSAGE dispatch, "dispatchThreads:threadsPerThreadgroup:"
MESSAGE endEnc, "endEncoding"
MESSAGE commit, "commit"
MESSAGE waitDone, "waitUntilCompleted"
MESSAGE matDesc, "matrixDescriptorWithRows:columns:rowBytes:dataType:"
MESSAGE initMat, "initWithBuffer:descriptor:"
MESSAGE initMm, "initWithDevice:transposeLeft:transposeRight:resultRows:resultColumns:interiorColumns:alpha:beta:"
MESSAGE encodeMm, "encodeToCommandBuffer:leftMatrix:rightMatrix:resultMatrix:"
MESSAGE initSm, "initWithDevice:"
MESSAGE encodeSm, "encodeToCommandBuffer:inputMatrix:resultMatrix:"

OBJC_ROUTINES

#define MPS_F32 0x10000020
#define MPS_F16 0x10000010

TEXTS
Lmps_metal_path:
    .asciz "/System/Library/Frameworks/Metal.framework/Metal"
Lmps_metal_fn:
    .asciz "MTLCreateSystemDefaultDevice"
Lmps_fw_path:
    .asciz "/System/Library/Frameworks/MetalPerformanceShaders.framework/MetalPerformanceShaders"
Lmps_cls_mm:
    .asciz "MPSMatrixMultiplication"
Lmps_cls_sm:
    .asciz "MPSMatrixSoftMax"
Lmps_cls_desc:
    .asciz "MPSMatrixDescriptor"
Lmps_cls_mat:
    .asciz "MPSMatrix"
Lmps_cls_str:
    .asciz "NSString"
Lmps_fn_flash_f32:
    .asciz "flash_attn_fwd_f32"
Lmps_fn_flash_f16:
    .asciz "flash_attn_fwd_f16"
Lmps_fn_sgemm_f32:
    .asciz "sgemm_simdgroup_f32"
Lmps_fn_sgemm_f16:
    .asciz "sgemm_simdgroup_f16"

Lmps_msl_src:
    .ascii "#include <metal_stdlib>\n"
    .ascii "#include <metal_simdgroup_matrix>\n"
    .ascii "using namespace metal;\n"
    .ascii "struct FlashParams { int T; int H; int D; int causal; float scale; int has_lse; };\n"
    .ascii "kernel void flash_attn_fwd_f32(\n"
    .ascii "    device const float* Q [[buffer(0)]],\n"
    .ascii "    device const float* K [[buffer(1)]],\n"
    .ascii "    device const float* V [[buffer(2)]],\n"
    .ascii "    device float* O [[buffer(3)]],\n"
    .ascii "    device float* LSE [[buffer(4)]],\n"
    .ascii "    constant FlashParams& p [[buffer(5)]],\n"
    .ascii "    uint3 gid [[thread_position_in_grid]]) {\n"
    .ascii "    int qi = int(gid.x); int h = int(gid.y);\n"
    .ascii "    if (qi >= p.T || h >= p.H) return;\n"
    .ascii "    int D = p.D; int H = p.H;\n"
    .ascii "    int qbase = (qi * H + h) * D;\n"
    .ascii "    int limit = p.causal ? (qi + 1) : p.T;\n"
    .ascii "    float m = -INFINITY; float l = 0.0f;\n"
    .ascii "    float acc[128];\n"
    .ascii "    for (int c = 0; c < D; ++c) acc[c] = 0.0f;\n"
    .ascii "    for (int kj = 0; kj < limit; kj += 16) {\n"
    .ascii "        int kend = min(kj + 16, limit);\n"
    .ascii "        for (int j = kj; j < kend; ++j) {\n"
    .ascii "            int kbase = (j * H + h) * D;\n"
    .ascii "            float s = 0.0f;\n"
    .ascii "            for (int c = 0; c < D; ++c) s = fma(Q[qbase + c], K[kbase + c], s);\n"
    .ascii "            s *= p.scale;\n"
    .ascii "            float mn = max(m, s);\n"
    .ascii "            float corr = (m == -INFINITY) ? 0.0f : exp(m - mn);\n"
    .ascii "            float pw = exp(s - mn);\n"
    .ascii "            l = fma(l, corr, pw);\n"
    .ascii "            for (int c = 0; c < D; ++c) acc[c] = fma(acc[c], corr, pw * V[kbase + c]);\n"
    .ascii "            m = mn;\n"
    .ascii "        }\n"
    .ascii "    }\n"
    .ascii "    float inv = (l > 0.0f) ? (1.0f / l) : 0.0f;\n"
    .ascii "    for (int c = 0; c < D; ++c) O[qbase + c] = acc[c] * inv;\n"
    .ascii "    if (p.has_lse) LSE[qi * H + h] = m + log(l);\n"
    .ascii "}\n"
    .ascii "kernel void flash_attn_fwd_f16(\n"
    .ascii "    device const half* Q [[buffer(0)]],\n"
    .ascii "    device const half* K [[buffer(1)]],\n"
    .ascii "    device const half* V [[buffer(2)]],\n"
    .ascii "    device half* O [[buffer(3)]],\n"
    .ascii "    device float* LSE [[buffer(4)]],\n"
    .ascii "    constant FlashParams& p [[buffer(5)]],\n"
    .ascii "    uint3 gid [[thread_position_in_grid]]) {\n"
    .ascii "    int qi = int(gid.x); int h = int(gid.y);\n"
    .ascii "    if (qi >= p.T || h >= p.H) return;\n"
    .ascii "    int D = p.D; int H = p.H;\n"
    .ascii "    int qbase = (qi * H + h) * D;\n"
    .ascii "    int limit = p.causal ? (qi + 1) : p.T;\n"
    .ascii "    float m = -INFINITY; float l = 0.0f;\n"
    .ascii "    float acc[128];\n"
    .ascii "    for (int c = 0; c < D; ++c) acc[c] = 0.0f;\n"
    .ascii "    for (int j = 0; j < limit; ++j) {\n"
    .ascii "        int kbase = (j * H + h) * D;\n"
    .ascii "        float s = 0.0f;\n"
    .ascii "        for (int c = 0; c < D; ++c) s = fma(float(Q[qbase + c]), float(K[kbase + c]), s);\n"
    .ascii "        s *= p.scale;\n"
    .ascii "        float mn = max(m, s);\n"
    .ascii "        float corr = (m == -INFINITY) ? 0.0f : exp(m - mn);\n"
    .ascii "        float pw = exp(s - mn);\n"
    .ascii "        l = fma(l, corr, pw);\n"
    .ascii "        for (int c = 0; c < D; ++c) acc[c] = fma(acc[c], corr, pw * float(V[kbase + c]));\n"
    .ascii "        m = mn;\n"
    .ascii "    }\n"
    .ascii "    float inv = (l > 0.0f) ? (1.0f / l) : 0.0f;\n"
    .ascii "    for (int c = 0; c < D; ++c) O[qbase + c] = half(acc[c] * inv);\n"
    .ascii "    if (p.has_lse) LSE[qi * H + h] = m + log(l);\n"
    .ascii "}\n"
    .ascii "struct GemmParams { int M; int N; int K; int transA; int transB; float alpha; float beta; };\n"
    .ascii "kernel void sgemm_simdgroup_f32(\n"
    .ascii "    device const float* A [[buffer(0)]],\n"
    .ascii "    device const float* B [[buffer(1)]],\n"
    .ascii "    device float* C [[buffer(2)]],\n"
    .ascii "    constant GemmParams& p [[buffer(3)]],\n"
    .ascii "    uint3 tgid [[threadgroup_position_in_grid]],\n"
    .ascii "    uint tid [[thread_index_in_threadgroup]]) {\n"
    .ascii "    threadgroup float As[64];\n"
    .ascii "    threadgroup float Bs[64];\n"
    .ascii "    threadgroup float Cs[64];\n"
    .ascii "    int row0 = int(tgid.y) * 8;\n"
    .ascii "    int col0 = int(tgid.x) * 8;\n"
    .ascii "    int r = int(tid) >> 3; int c = int(tid) & 7;\n"
    .ascii "    simdgroup_float8x8 acc = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
    .ascii "    for (int k0 = 0; k0 < p.K; k0 += 8) {\n"
    .ascii "        if (tid < 64) {\n"
    .ascii "            int ar = row0 + r; int ac = k0 + c;\n"
    .ascii "            int br = k0 + r; int bc = col0 + c;\n"
    .ascii "            float av = (ar < p.M && ac < p.K) ? (p.transA ? A[ac * p.M + ar] : A[ar * p.K + ac]) : 0.0f;\n"
    .ascii "            float bv = (br < p.K && bc < p.N) ? (p.transB ? B[bc * p.K + br] : B[br * p.N + bc]) : 0.0f;\n"
    .ascii "            As[tid] = av; Bs[tid] = bv;\n"
    .ascii "        }\n"
    .ascii "        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
    .ascii "        if (tid < 32) {\n"
    .ascii "            simdgroup_float8x8 ma, mb;\n"
    .ascii "            simdgroup_load(ma, As, 8);\n"
    .ascii "            simdgroup_load(mb, Bs, 8);\n"
    .ascii "            simdgroup_multiply_accumulate(acc, ma, mb, acc);\n"
    .ascii "        }\n"
    .ascii "        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
    .ascii "    }\n"
    .ascii "    if (tid < 32) simdgroup_store(acc, Cs, 8);\n"
    .ascii "    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
    .ascii "    if (tid < 64) {\n"
    .ascii "        int cr = row0 + r; int cc = col0 + c;\n"
    .ascii "        if (cr < p.M && cc < p.N) {\n"
    .ascii "            float prev = (p.beta != 0.0f) ? C[cr * p.N + cc] : 0.0f;\n"
    .ascii "            C[cr * p.N + cc] = p.alpha * Cs[tid] + p.beta * prev;\n"
    .ascii "        }\n"
    .ascii "    }\n"
    .ascii "}\n"
    .ascii "kernel void sgemm_simdgroup_f16(\n"
    .ascii "    device const half* A [[buffer(0)]],\n"
    .ascii "    device const half* B [[buffer(1)]],\n"
    .ascii "    device half* C [[buffer(2)]],\n"
    .ascii "    constant GemmParams& p [[buffer(3)]],\n"
    .ascii "    uint3 tgid [[threadgroup_position_in_grid]],\n"
    .ascii "    uint tid [[thread_index_in_threadgroup]]) {\n"
    .ascii "    threadgroup half As[64];\n"
    .ascii "    threadgroup half Bs[64];\n"
    .ascii "    threadgroup float Cs[64];\n"
    .ascii "    int row0 = int(tgid.y) * 8;\n"
    .ascii "    int col0 = int(tgid.x) * 8;\n"
    .ascii "    int r = int(tid) >> 3; int c = int(tid) & 7;\n"
    .ascii "    simdgroup_float8x8 acc = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
    .ascii "    for (int k0 = 0; k0 < p.K; k0 += 8) {\n"
    .ascii "        if (tid < 64) {\n"
    .ascii "            int ar = row0 + r; int ac = k0 + c;\n"
    .ascii "            int br = k0 + r; int bc = col0 + c;\n"
    .ascii "            half av = (ar < p.M && ac < p.K) ? (p.transA ? A[ac * p.M + ar] : A[ar * p.K + ac]) : half(0.0f);\n"
    .ascii "            half bv = (br < p.K && bc < p.N) ? (p.transB ? B[bc * p.K + br] : B[br * p.N + bc]) : half(0.0f);\n"
    .ascii "            As[tid] = av; Bs[tid] = bv;\n"
    .ascii "        }\n"
    .ascii "        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
    .ascii "        if (tid < 32) {\n"
    .ascii "            simdgroup_half8x8 ma, mb;\n"
    .ascii "            simdgroup_load(ma, As, 8);\n"
    .ascii "            simdgroup_load(mb, Bs, 8);\n"
    .ascii "            simdgroup_multiply_accumulate(acc, ma, mb, acc);\n"
    .ascii "        }\n"
    .ascii "        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
    .ascii "    }\n"
    .ascii "    if (tid < 32) simdgroup_store(acc, Cs, 8);\n"
    .ascii "    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
    .ascii "    if (tid < 64) {\n"
    .ascii "        int cr = row0 + r; int cc = col0 + c;\n"
    .ascii "        if (cr < p.M && cc < p.N) {\n"
    .ascii "            float prev = (p.beta != 0.0f) ? float(C[cr * p.N + cc]) : 0.0f;\n"
    .ascii "            C[cr * p.N + cc] = half(p.alpha * Cs[tid] + p.beta * prev);\n"
    .ascii "        }\n"
    .ascii "    }\n"
    .ascii "}\n"
    .byte 0

ZEROS _rt__mps_lock, 16, 3
ZEROS _rt__mps_ready, 8, 3              // 0=untried, 1=ok, -1=unavailable
ZEROS _rt__mps_device, 8, 3
ZEROS _rt__mps_queue, 8, 3
ZEROS _rt__mps_pipe_flash_f32, 8, 3
ZEROS _rt__mps_pipe_flash_f16, 8, 3
ZEROS _rt__mps_pipe_sgemm_f32, 8, 3
ZEROS _rt__mps_pipe_sgemm_f16, 8, 3

LOCAL Lmps_pipe
    // x0 = lib, x1 = name cstr -> x0 = pipeline or 0
    ENTER_6
    mov x19, x0
    mov x20, x1
    ADDRESS x0, Lmps_cls_str
    bl Lclass
    cbz x0, 9f
    mov x2, x20
    SEND string
    cbz x0, 9f
    mov x2, x0
    mov x0, x19
    SEND newFn
    cbz x0, 9f
    mov x2, x0
    ADDRESS x9, _rt__mps_device
    ldr x0, [x9]
    mov x3, #0
    SEND newPipe
9:  LEAVE_6
    ret

LOCAL Lmps_init
    ENTER_6
    PROBE_DEEP
    ADDRESS x19, _rt__mps_lock
    mov x0, x19
    bl _os_unfair_lock_lock
    ADDRESS x9, _rt__mps_ready
    ldr x10, [x9]
    cbnz x10, 8f
    mov x10, #-1
    str x10, [x9]
    bl Lobjc_open
    cbz x0, 8f
    ADDRESS x0, Lmps_metal_path
    mov x1, #2
    bl _dlopen
    cbz x0, 8f
    ADDRESS x1, Lmps_metal_fn
    bl _dlsym
    cbz x0, 8f
    blr x0                              // MTLCreateSystemDefaultDevice()
    cbz x0, 8f
    mov x20, x0
    ADDRESS x9, _rt__mps_device
    str x20, [x9]
    mov x0, x20
    SEND newQueue
    cbz x0, 8f
    ADDRESS x9, _rt__mps_queue
    str x0, [x9]
    ADDRESS x0, Lmps_fw_path
    mov x1, #2
    bl _dlopen
    cbz x0, 8f
    ADDRESS x0, Lmps_cls_mm
    bl Lclass
    cbz x0, 8f
    ADDRESS x0, Lmps_cls_sm
    bl Lclass
    cbz x0, 8f
    // Build embedded MSL library & pipelines (optional; MPS still works if nil)
    CALL_OBJC SELS_PUSH
    mov x21, x0
    ADDRESS x0, Lmps_cls_str
    bl Lclass
    ADDRESS x2, Lmps_msl_src
    SEND string
    cbz x0, 7f
    mov x2, x0
    mov x0, x20
    mov x3, #0
    mov x4, #0
    SEND newLib
    cbz x0, 7f
    mov x22, x0
    ADDRESS x1, Lmps_fn_flash_f32
    bl Lmps_pipe
    ADDRESS x9, _rt__mps_pipe_flash_f32
    str x0, [x9]
    mov x0, x22
    ADDRESS x1, Lmps_fn_flash_f16
    bl Lmps_pipe
    ADDRESS x9, _rt__mps_pipe_flash_f16
    str x0, [x9]
    mov x0, x22
    ADDRESS x1, Lmps_fn_sgemm_f32
    bl Lmps_pipe
    ADDRESS x9, _rt__mps_pipe_sgemm_f32
    str x0, [x9]
    mov x0, x22
    ADDRESS x1, Lmps_fn_sgemm_f16
    bl Lmps_pipe
    ADDRESS x9, _rt__mps_pipe_sgemm_f16
    str x0, [x9]
7:  mov x0, x21
    CALL_OBJC SELS_POP
    ADDRESS x9, _rt__mps_ready
    mov x10, #1
    str x10, [x9]
8:  mov x0, x19
    bl _os_unfair_lock_unlock
    ADDRESS x9, _rt__mps_ready
    ldr x0, [x9]
    cmp x0, #1
    cset x0, eq
    LEAVE_6
    ret

// rt_mps_available() -> 1 if Metal + MPSMatrixMultiplication ready, else 0
FUNC rt_mps_available
    ENTER_6
    bl Lmps_init
    LEAVE_6
    ret

// MpsMatmulArgs layout:
//   [0]  trans_a, [8] trans_b, [16] m, [24] n, [32] k
//   [40] dtype (0=f32, 1=f16)
//   [48] alpha (f64), [56] beta (f64)
//   [64] a, [72] b, [80] c
// rt_mps_matmul(args: Ptr<MpsMatmulArgs>) -> 0 or -errno
FUNC rt_mps_matmul
    FRAME_10 80
    PROBE_DEEP
    cbz x0, Lmps_mm_einval
    mov x19, x0
    bl Lmps_init
    cbz x0, Lmps_mm_notsup

    CALL_OBJC SELS_PUSH
    str x0, [sp, #0]                    // pool

    ldr x20, [x19, #16]                 // m
    ldr x21, [x19, #24]                 // n
    ldr x22, [x19, #32]                 // k
    cmp x20, #1
    b.lt Lmps_mm_ok_pop
    cmp x21, #1
    b.lt Lmps_mm_ok_pop
    cmp x22, #1
    b.lt Lmps_mm_ok_pop

    ldr x9, [x19, #40]                  // dtype
    cmp x9, #1
    mov x10, #0x10000000
    orr x11, x10, #0x10
    orr x10, x10, #0x20
    csel x23, x11, x10, eq              // MPSDataType
    mov x10, #4
    mov x11, #2
    csel x24, x11, x10, eq              // elem size

    ADDRESS x9, _rt__mps_device
    ldr x9, [x9]
    str x9, [sp, #8]                    // device

    // A shape: if trans_a then (k, m) else (m, k)
    ldr x10, [x19, #0]                  // trans_a
    str x10, [sp, #16]
    cbz x10, 1f
    mov x11, x22                        // a_rows = k
    mov x12, x20                        // a_cols = m
    b 2f
1:  mov x11, x20                        // a_rows = m
    mov x12, x22                        // a_cols = k
2:  str x11, [sp, #24]
    str x12, [sp, #32]
    mul x13, x12, x24                   // a_rowBytes
    mul x3, x11, x13                    // a_bytes
    ldr x0, [sp, #8]
    ldr x2, [x19, #64]
    mov x4, #0                          // MTLResourceStorageModeShared
    SEND newBufLen
    cbz x0, Lmps_mm_eio
    SEND releaseLater
    str x0, [sp, #40]                   // bufA

    // B shape: if trans_b then (n, k) else (k, n)
    ldr x10, [x19, #8]                  // trans_b
    str x10, [sp, #48]
    cbz x10, 3f
    mov x11, x21                        // b_rows = n
    mov x12, x22                        // b_cols = k
    b 4f
3:  mov x11, x22                        // b_rows = k
    mov x12, x21                        // b_cols = n
4:  str x11, [sp, #56]
    str x12, [sp, #64]
    mul x13, x12, x24                   // b_rowBytes
    mul x3, x11, x13                    // b_bytes
    ldr x0, [sp, #8]
    ldr x2, [x19, #72]
    mov x4, #0
    SEND newBufLen
    cbz x0, Lmps_mm_eio
    SEND releaseLater
    str x0, [sp, #72]                   // bufB

    // C buffer: (m, n)
    mul x14, x21, x24                   // c_rowBytes
    mul x3, x20, x14                    // c_bytes
    ldr x25, [x19, #80]                 // c host ptr
    ldr d1, [x19, #56]                  // beta
    fcmp d1, #0.0
    ldr x0, [sp, #8]
    b.eq 5f
    mov x2, x25
    mov x4, #0
    SEND newBufLen
    cbz x0, Lmps_mm_eio
    SEND releaseLater
    b 6f
5:  mov x2, x3
    mov x3, #0
    SEND newBufZero
    cbz x0, Lmps_mm_eio
    SEND releaseLater
6:
    mov x26, x0                         // bufC

    // descA, matA
    ADDRESS x0, Lmps_cls_desc
    bl Lclass
    ldr x2, [sp, #24]
    ldr x3, [sp, #32]
    mul x4, x3, x24
    mov x5, x23
    SEND matDesc
    mov x27, x0
    ADDRESS x0, Lmps_cls_mat
    bl Lclass
    SEND alloc
    ldr x2, [sp, #40]
    mov x3, x27
    SEND initMat
    cbz x0, Lmps_mm_eio
    SEND releaseLater
    mov x27, x0                         // matA

    // descB, matB
    ADDRESS x0, Lmps_cls_desc
    bl Lclass
    ldr x2, [sp, #56]
    ldr x3, [sp, #64]
    mul x4, x3, x24
    mov x5, x23
    SEND matDesc
    mov x28, x0
    ADDRESS x0, Lmps_cls_mat
    bl Lclass
    SEND alloc
    ldr x2, [sp, #72]
    mov x3, x28
    SEND initMat
    cbz x0, Lmps_mm_eio
    SEND releaseLater
    mov x28, x0                         // matB

    // descC, matC
    ADDRESS x0, Lmps_cls_desc
    bl Lclass
    mov x2, x20
    mov x3, x21
    mul x4, x21, x24
    mov x5, x23
    SEND matDesc
    str x0, [sp, #24]                   // reuse slot for descC
    ADDRESS x0, Lmps_cls_mat
    bl Lclass
    SEND alloc
    mov x2, x26
    ldr x3, [sp, #24]
    SEND initMat
    cbz x0, Lmps_mm_eio
    SEND releaseLater
    str x0, [sp, #32]                   // matC

    // MPSMatrixMultiplication
    ADDRESS x0, Lmps_cls_mm
    bl Lclass
    SEND alloc
    ldr x2, [sp, #8]                    // device
    ldr x3, [sp, #16]                   // trans_a
    ldr x4, [sp, #48]                   // trans_b
    mov x5, x20                         // resultRows = m
    mov x6, x21                         // resultColumns = n
    mov x7, x22                         // interiorColumns = k
    ldr d0, [x19, #48]                  // alpha
    ldr d1, [x19, #56]                  // beta
    SEND initMm
    cbz x0, Lmps_mm_eio
    SEND releaseLater
    str x0, [sp, #56]                   // mm kernel

    ADDRESS x9, _rt__mps_queue
    ldr x0, [x9]
    SEND cmdBuf
    cbz x0, Lmps_mm_eio
    str x0, [sp, #64]                   // cb
    mov x2, x0
    mov x3, x27                         // matA
    mov x4, x28                         // matB
    ldr x5, [sp, #32]                   // matC
    ldr x0, [sp, #56]                   // mm kernel
    SEND encodeMm
    ldr x0, [sp, #64]
    SEND commit
    ldr x0, [sp, #64]
    SEND waitDone
    ldr x0, [sp, #64]
    SEND commandStatus
    cmp x0, #4                         // MTLCommandBufferStatusCompleted
    b.ne Lmps_mm_eio

    // Copy result out
    mov x0, x26
    SEND bufContents
    mov x1, x0
    mov x0, x25
    mul x2, x20, x21
    mul x2, x2, x24
    bl _memcpy

Lmps_mm_ok_pop:
    ldr x0, [sp, #0]
    CALL_OBJC SELS_POP
    mov x0, #0
    b Lmps_mm_ret
Lmps_mm_eio:
    ldr x0, [sp, #0]
    CALL_OBJC SELS_POP
    mov x0, #-EIO_ERR
    b Lmps_mm_ret
Lmps_mm_einval:
    mov x0, #-EINVAL_ERR
    b Lmps_mm_ret
Lmps_mm_notsup:
    mov x0, #-ENOTSUP_ERR
Lmps_mm_ret:
    FRAME_10_END
    ret

// rt_mps_softmax(rows, cols, dtype, x, out) -> 0 or -errno
FUNC rt_mps_softmax
    FRAME_10 48
    PROBE_DEEP
    mov x19, x0                         // rows
    mov x20, x1                         // cols
    mov x21, x2                         // dtype (0=f32, 1=f16)
    mov x22, x3                         // x
    mov x23, x4                         // out
    bl Lmps_init
    cbz x0, Lsm_notsup
    cmp x19, #1
    b.lt Lsm_zero
    cmp x20, #1
    b.lt Lsm_zero

    CALL_OBJC SELS_PUSH
    str x0, [sp, #0]

    cmp x21, #1
    mov x10, #0x10000000
    orr x11, x10, #0x10
    orr x10, x10, #0x20
    csel x24, x11, x10, eq
    mov x10, #4
    mov x11, #2
    csel x25, x11, x10, eq
    mul x26, x19, x20
    mul x26, x26, x25                   // total bytes

    ADDRESS x9, _rt__mps_device
    ldr x27, [x9]
    mov x0, x27
    mov x2, x22
    mov x3, x26
    mov x4, #0
    SEND newBufLen
    cbz x0, Lsm_eio
    SEND releaseLater
    str x0, [sp, #8]                    // bufX
    mov x0, x27
    mov x2, x26
    mov x3, #0
    SEND newBufZero
    cbz x0, Lsm_eio
    SEND releaseLater
    str x0, [sp, #16]                   // bufY

    ADDRESS x0, Lmps_cls_desc
    bl Lclass
    mov x2, x19
    mov x3, x20
    mul x4, x20, x25
    mov x5, x24
    SEND matDesc
    mov x28, x0

    ADDRESS x0, Lmps_cls_mat
    bl Lclass
    SEND alloc
    ldr x2, [sp, #8]
    mov x3, x28
    SEND initMat
    cbz x0, Lsm_eio
    SEND releaseLater
    str x0, [sp, #24]                   // matX

    ADDRESS x0, Lmps_cls_mat
    bl Lclass
    SEND alloc
    ldr x2, [sp, #16]
    mov x3, x28
    SEND initMat
    cbz x0, Lsm_eio
    SEND releaseLater
    str x0, [sp, #32]                   // matY

    ADDRESS x0, Lmps_cls_sm
    bl Lclass
    SEND alloc
    mov x2, x27
    SEND initSm
    cbz x0, Lsm_eio
    SEND releaseLater
    str x0, [sp, #40]                   // sm kernel

    ADDRESS x9, _rt__mps_queue
    ldr x0, [x9]
    SEND cmdBuf
    cbz x0, Lsm_eio
    mov x28, x0
    mov x2, x28
    ldr x3, [sp, #24]
    ldr x4, [sp, #32]
    ldr x0, [sp, #40]
    SEND encodeSm
    mov x0, x28
    SEND commit
    mov x0, x28
    SEND waitDone
    mov x0, x28
    SEND commandStatus
    cmp x0, #4                         // MTLCommandBufferStatusCompleted
    b.ne Lsm_eio

    ldr x0, [sp, #16]
    SEND bufContents
    mov x1, x0
    mov x0, x23
    mov x2, x26
    bl _memcpy

    ldr x0, [sp, #0]
    CALL_OBJC SELS_POP
Lsm_zero:
    mov x0, #0
    b Lsm_ret
Lsm_eio:
    ldr x0, [sp, #0]
    CALL_OBJC SELS_POP
    mov x0, #-EIO_ERR
    b Lsm_ret
Lsm_notsup:
    mov x0, #-ENOTSUP_ERR
Lsm_ret:
    FRAME_10_END
    ret

// MetalFlashArgs layout:
//   [0]  t, [8] h, [16] d, [24] causal, [32] dtype (0=f32, 1=f16), [40] scale (f32)
//   [48] q, [56] k, [64] v, [72] out, [80] lse (optional)
// rt_metal_flash_attn(args: Ptr<MetalFlashArgs>) -> 0 or -errno
FUNC rt_metal_flash_attn
    // Save bufO/bufLse/pool in upper slots so sp+0..sp+47 hold the two 24-byte MTLSize structs
    FRAME_10 128
    PROBE_DEEP
    cbz x0, Lfa_einval
    mov x19, x0
    bl Lmps_init
    cbz x0, Lfa_notsup

    ldr x20, [x19, #0]                  // T
    ldr x21, [x19, #8]                  // H
    ldr x22, [x19, #16]                 // D
    cmp x20, #1
    b.lt Lfa_zero
    cmp x21, #1
    b.lt Lfa_zero
    cmp x22, #1
    b.lt Lfa_zero
    cmp x22, #128
    b.hi Lfa_notsup

    ldr x9, [x19, #32]                  // dtype
    cbnz x9, 1f
    ADDRESS x10, _rt__mps_pipe_flash_f32
    ldr x23, [x10]
    mov x24, #4
    b 2f
1:  ADDRESS x10, _rt__mps_pipe_flash_f16
    ldr x23, [x10]
    mov x24, #2
2:  cbz x23, Lfa_notsup

    CALL_OBJC SELS_PUSH
    str x0, [sp, #48]                   // pool

    mul x25, x20, x21
    mul x26, x25, x22
    mul x26, x26, x24                   // q/k/v/o bytes
    lsl x27, x25, #2                    // lse bytes (f32)

    ADDRESS x9, _rt__mps_device
    ldr x28, [x9]

    mov x0, x28
    ldr x2, [x19, #48]
    mov x3, x26
    mov x4, #0
    SEND newBufLen
    cbz x0, Lfa_eio
    SEND releaseLater
    str x0, [sp, #56]                   // bufQ

    mov x0, x28
    ldr x2, [x19, #56]
    mov x3, x26
    mov x4, #0
    SEND newBufLen
    cbz x0, Lfa_eio
    SEND releaseLater
    str x0, [sp, #64]                   // bufK

    mov x0, x28
    ldr x2, [x19, #64]
    mov x3, x26
    mov x4, #0
    SEND newBufLen
    cbz x0, Lfa_eio
    SEND releaseLater
    str x0, [sp, #72]                   // bufV

    mov x0, x28
    mov x2, x26
    mov x3, #0
    SEND newBufZero
    cbz x0, Lfa_eio
    SEND releaseLater
    str x0, [sp, #80]                   // bufO

    mov x0, x28
    mov x2, x27
    mov x3, #0
    SEND newBufZero
    cbz x0, Lfa_eio
    SEND releaseLater
    str x0, [sp, #88]                   // bufLse

    // FlashParams: { int T, H, D, causal; float scale; int has_lse; } = 24 bytes at [sp, #96]
    str w20, [sp, #96]
    str w21, [sp, #100]
    str w22, [sp, #104]
    ldr w9, [x19, #24]
    str w9, [sp, #108]
    ldr s0, [x19, #40]
    str s0, [sp, #112]
    ldr x9, [x19, #80]
    cmp x9, #16
    cset w9, hi
    str w9, [sp, #116]

    mov x0, x28
    add x2, sp, #96
    mov x3, #24
    mov x4, #0
    SEND newBufLen
    cbz x0, Lfa_eio
    SEND releaseLater
    str x0, [sp, #120]                  // bufP

    ADDRESS x9, _rt__mps_queue
    ldr x0, [x9]
    SEND cmdBuf
    cbz x0, Lfa_eio
    mov x28, x0                         // cb
    SEND compEnc
    cbz x0, Lfa_eio
    mov x25, x0                         // enc
    mov x2, x23
    SEND setPipe
    mov x0, x25
    ldr x2, [sp, #56]
    mov x3, #0
    mov x4, #0
    SEND setBuf
    mov x0, x25
    ldr x2, [sp, #64]
    mov x3, #0
    mov x4, #1
    SEND setBuf
    mov x0, x25
    ldr x2, [sp, #72]
    mov x3, #0
    mov x4, #2
    SEND setBuf
    mov x0, x25
    ldr x2, [sp, #80]
    mov x3, #0
    mov x4, #3
    SEND setBuf
    mov x0, x25
    ldr x2, [sp, #88]
    mov x3, #0
    mov x4, #4
    SEND setBuf
    mov x0, x25
    ldr x2, [sp, #120]
    mov x3, #0
    mov x4, #5
    SEND setBuf

    // dispatchThreads:(T, H, 1) threadsPerThreadgroup:(min(T, 32), 1, 1)
    // MTLSize is 24 bytes: on Darwin ARM64 passed by pointer in x2 and x3
    mov x9, #1
    str x20, [sp, #0]
    str x21, [sp, #8]
    str x9, [sp, #16]
    cmp x20, #32
    mov x10, #32
    csel x10, x20, x10, lo              // tg.width
    str x10, [sp, #24]
    str x9, [sp, #32]
    str x9, [sp, #40]
    mov x0, x25
    mov x2, sp
    add x3, sp, #24
    SEND dispatch
    mov x0, x25
    SEND endEnc
    mov x0, x28
    SEND commit
    mov x0, x28
    SEND waitDone
    mov x0, x28
    SEND commandStatus
    cmp x0, #4                         // MTLCommandBufferStatusCompleted
    b.ne Lfa_eio

    ldr x0, [sp, #80]
    SEND bufContents
    mov x1, x0
    ldr x0, [x19, #72]
    mov x2, x26
    bl _memcpy

    ldr x9, [x19, #80]
    cmp x9, #16
    b.ls 3f
    ldr x0, [sp, #88]
    SEND bufContents
    mov x1, x0
    ldr x0, [x19, #80]
    mov x2, x27
    bl _memcpy

3:  ldr x0, [sp, #48]
    CALL_OBJC SELS_POP
Lfa_zero:
    mov x0, #0
    b Lfa_ret
Lfa_eio:
    ldr x0, [sp, #48]
    CALL_OBJC SELS_POP
    mov x0, #-EIO_ERR
    b Lfa_ret
Lfa_einval:
    mov x0, #-EINVAL_ERR
    b Lfa_ret
Lfa_notsup:
    mov x0, #-ENOTSUP_ERR
Lfa_ret:
    FRAME_10_END
    ret

// rt_metal_simdgroup_gemm(args: Ptr<MpsMatmulArgs>) -> 0 or -errno
FUNC rt_metal_simdgroup_gemm
    // [0..23]=grid MTLSize, [24..47]=tg MTLSize, [48]=pool, [56]=bufA, [64]=bufB, [72]=bufC, [80..107]=GemmParams, [112]=bufP
    FRAME_10 128
    PROBE_DEEP
    cbz x0, Lsg_einval
    mov x19, x0
    bl Lmps_init
    cbz x0, Lsg_notsup

    ldr x20, [x19, #16]                 // M
    ldr x21, [x19, #24]                 // N
    ldr x22, [x19, #32]                 // K
    cmp x20, #1
    b.lt Lsg_zero
    cmp x21, #1
    b.lt Lsg_zero
    cmp x22, #1
    b.lt Lsg_zero

    ldr x9, [x19, #40]                  // dtype
    cbnz x9, 1f
    ADDRESS x10, _rt__mps_pipe_sgemm_f32
    ldr x23, [x10]
    mov x24, #4
    b 2f
1:  ADDRESS x10, _rt__mps_pipe_sgemm_f16
    ldr x23, [x10]
    mov x24, #2
2:  cbz x23, Lsg_notsup

    CALL_OBJC SELS_PUSH
    str x0, [sp, #48]

    ADDRESS x9, _rt__mps_device
    ldr x28, [x9]

    mul x25, x20, x22
    mul x25, x25, x24                   // a_bytes
    mov x0, x28
    ldr x2, [x19, #64]
    mov x3, x25
    mov x4, #0
    SEND newBufLen
    cbz x0, Lsg_eio
    SEND releaseLater
    str x0, [sp, #56]

    mul x25, x22, x21
    mul x25, x25, x24                   // b_bytes
    mov x0, x28
    ldr x2, [x19, #72]
    mov x3, x25
    mov x4, #0
    SEND newBufLen
    cbz x0, Lsg_eio
    SEND releaseLater
    str x0, [sp, #64]

    mul x26, x20, x21
    mul x26, x26, x24                   // c_bytes
    ldr d1, [x19, #56]
    fcmp d1, #0.0
    mov x0, x28
    b.eq 3f
    ldr x2, [x19, #80]
    mov x3, x26
    mov x4, #0
    SEND newBufLen
    cbz x0, Lsg_eio
    SEND releaseLater
    b 4f
3:  mov x2, x26
    mov x3, #0
    SEND newBufZero
    cbz x0, Lsg_eio
    SEND releaseLater
4:  str x0, [sp, #72]

    // GemmParams: { int M, N, K, transA, transB; float alpha, beta; } = 28 bytes at [sp, #80]
    str w20, [sp, #80]
    str w21, [sp, #84]
    str w22, [sp, #88]
    ldr w9, [x19, #0]
    str w9, [sp, #92]
    ldr w9, [x19, #8]
    str w9, [sp, #96]
    ldr d0, [x19, #48]
    fcvt s0, d0
    str s0, [sp, #100]
    ldr d1, [x19, #56]
    fcvt s1, d1
    str s1, [sp, #104]

    mov x0, x28
    add x2, sp, #80
    mov x3, #28
    mov x4, #0
    SEND newBufLen
    cbz x0, Lsg_eio
    SEND releaseLater
    str x0, [sp, #112]

    ADDRESS x9, _rt__mps_queue
    ldr x0, [x9]
    SEND cmdBuf
    cbz x0, Lsg_eio
    mov x28, x0
    SEND compEnc
    cbz x0, Lsg_eio
    mov x25, x0
    mov x2, x23
    SEND setPipe
    mov x0, x25
    ldr x2, [sp, #56]
    mov x3, #0
    mov x4, #0
    SEND setBuf
    mov x0, x25
    ldr x2, [sp, #64]
    mov x3, #0
    mov x4, #1
    SEND setBuf
    mov x0, x25
    ldr x2, [sp, #72]
    mov x3, #0
    mov x4, #2
    SEND setBuf
    mov x0, x25
    ldr x2, [sp, #112]
    mov x3, #0
    mov x4, #3
    SEND setBuf

    // Grid in threads: ceil(N/8)*64, ceil(M/8), 1 with threadgroup (64, 1, 1)
    // MTLSize is 24 bytes: passed by pointer in x2 and x3 on Darwin ARM64
    mov x9, #1
    add x10, x21, #7
    lsr x10, x10, #3
    lsl x10, x10, #6
    add x11, x20, #7
    lsr x11, x11, #3
    str x10, [sp, #0]
    str x11, [sp, #8]
    str x9, [sp, #16]
    mov x10, #64
    str x10, [sp, #24]
    str x9, [sp, #32]
    str x9, [sp, #40]
    mov x0, x25
    mov x2, sp
    add x3, sp, #24
    SEND dispatch
    mov x0, x25
    SEND endEnc
    mov x0, x28
    SEND commit
    mov x0, x28
    SEND waitDone
    mov x0, x28
    SEND commandStatus
    cmp x0, #4                         // MTLCommandBufferStatusCompleted
    b.ne Lsg_eio

    ldr x0, [sp, #72]
    SEND bufContents
    mov x1, x0
    ldr x0, [x19, #80]
    mov x2, x26
    bl _memcpy

    ldr x0, [sp, #48]
    CALL_OBJC SELS_POP
Lsg_zero:
    mov x0, #0
    b Lsg_ret
Lsg_eio:
    ldr x0, [sp, #48]
    CALL_OBJC SELS_POP
    mov x0, #-EIO_ERR
    b Lsg_ret
Lsg_einval:
    mov x0, #-EINVAL_ERR
    b Lsg_ret
Lsg_notsup:
    mov x0, #-ENOTSUP_ERR
Lsg_ret:
    FRAME_10_END
    ret

#endif
