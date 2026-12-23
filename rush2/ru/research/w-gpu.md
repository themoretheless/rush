# Unified memory, Metal, CUDA, tensors and matrix hardware

Date: 2026-12-22. Audience: the designer of the language and the compiler. The compiler emits GPU code itself and loads drivers with `dlopen`, without SDK headers.

Labels used for each fact:

- **[M]** measured today on the development machine: Apple M4 Max (12 P + 4 E cores, 40 GPU cores, 128 GB, 16 KiB pages), macOS 27.3 (26C60), Command Line Tools only, no Xcode. Other agents shared the machine (load average 11 to 80), so times are best-of values and are pessimistic.
- **[P]** primary source (specification, vendor documentation, SDK header, paper, source code), with URL and date.
- **[S]** secondary source (blog, forum, wiki).
- **[B]** background knowledge that was not checked again.

Experiments are in `<work>/lab/w-gpu/` (the verified samples are in `samples/`, `ptx/`, `ptxi/`).

## 0. Decisions in one table

| # | Decision | Evidence | Verdict |
|---|---|---|---|
| 1 | Apple back end emits **MSL text** and calls `newLibraryWithSource` through `objc_msgSend` | works from a plain Mach-O that links only libSystem [M]; unseen kernel 45 to 70 ms in a fresh process, then 3.4 to 4.2 ms per further kernel, cached kernel 1.1 to 1.5 ms in any process [M] | adopt |
| 2 | Direct AIR bitcode and `metallib` | done by Metal.jl and PoCL, but the format is reverse-engineered and tied to an old LLVM bitcode version [P] | reject for version 1 |
| 3 | Metal 4 API only (macOS 26+), no Metal 3 path | commit + event round trip min 32 / median 64 us against 81 / 110 us for Metal 3 [M] | adopt |
| 4 | One arena = one page-aligned `mmap` wrapped with `newBufferWithBytesNoCopy`; kernels get `gpuAddress + offset` | zero copy in both directions, 1.3 us per wrap [M] | adopt |
| 5 | **A view that a kernel writes is statically unreachable for the CPU until the ticket completes; a view that it reads is read-only** | a running M4 Max kernel does not see CPU stores, and CPU sees GPU stores late or at the end [M]; CUDA limited mode forbids it [P] | adopt, one rule for all devices |
| 6 | No raw pointers in lendable memory, only arena-relative handles | CPU and GPU addresses differ on Apple (0x1150c4000 and 0x10000018000 for the same byte) [M] and with explicit copies on CUDA | adopt |
| 7 | CUDA back end emits **PTX text**, `cuModuleLoadDataEx`, floor `sm_80` | CUDA 13 dropped everything before Turing; both NVIDIA Rust tracks need 8.0+ [P] | adopt |
| 8 | Ship an interpreter for the emitted PTX subset as a test back end | 96 lines of Python run the four kernels of this report, including the tensor-core matmul, and catch an out-of-range access [M] | adopt |
| 9 | Prove bounds and disjoint writes before launch, one precondition per dispatch | naive checks cost 17 to 22 %, hoisted checks 0 to 2 % (cuTile Rust paper) [P]; 12 CUDA error codes, including an illegal address, force a process restart [P] | adopt |
| 10 | Native ROCm | no text format that the driver accepts, small gain over Vulkan at first | reject now, reach AMD through SPIR-V |
| 11 | SPIR-V + Vulkan with cooperative matrix for AMD, Intel, Linux | supported by Mesa radv, anv, nvk, lavapipe [P] | adapt, third back end |
| 12 | WebGPU | subgroup matrix is still a draft [P] | export target only |
| 13 | SME2 for matrices up to about n = 512, GPU above | 1875 GFLOPS on one core with a 39-instruction kernel [M], GPU 13 to 14.5 TFLOPS but at least 32 to 64 us per round trip [M] | adopt |
| 14 | **Run every streaming-mode section on a thread that blocks all asynchronous signals** | macOS 27.3 truncates Z registers after a signal handler: with 126 signals at 100 Hz, Accelerate `cblas_sgemm` returned 26 wrong results without any error [M]; independent report [S] | adopt, this is a safety requirement |
| 15 | Index notation with named axes, lazy by default, storage always explicit | shape errors are 77 % of execution failures of LLM tensor code [P]; fusion 3.1x faster than temporaries [M] | adopt |
| 16 | GGUF, OCP MX and NVFP4 layouts as built-in block types | byte layouts in section 5.6 | adopt |


## 1. Apple: Metal without Xcode

### 1.1 The complete call sequence (verified program)

This program links only libSystem, includes no Metal header and was compiled and run today (`samples/metal_min.c`): init 48 to 61 ms, compile and pipeline 47 ms for the first run and 1.1 to 1.4 ms later, encode 3.0 to 4.0 us, round trip of a 1,000,003-element saxpy 77 to 120 us, 0 wrong elements [M].

```c
typedef void *id, *SEL; typedef unsigned long U;
typedef struct { U w, h, d; } Size;                 // MTLSize is 24 bytes: passed by hidden pointer on arm64
#define F(R, ...) ((R(*)(id, SEL, ##__VA_ARGS__))msg)   // objc_msgSend must be cast to the exact signature

void *o = dlopen("/usr/lib/libobjc.A.dylib", RTLD_LAZY);    // objc_msgSend, objc_getClass, sel_registerName
void *m = dlopen("/System/Library/Frameworks/Metal.framework/Metal", RTLD_LAZY);
id dev = ((id(*)(void))dlsym(m, "MTLCreateSystemDefaultDevice"))();

// compile MSL text; new(c) is [[c alloc] init], nsstring(c) is +[NSString stringWithUTF8String:]
id lib = F(id, id, id, id*)(dev, sel("newLibraryWithSource:options:error:"), nsstring(source), options, &err);
id fn  = F(id, id)(lib, sel("newFunctionWithName:"), nsstring("saxpy"));
id pso = F(id, id, id*)(dev, sel("newComputePipelineStateWithFunction:error:"), fn, &err);

// one arena, no copy
char *arena = mmap(0, bytes, PROT_READ|PROT_WRITE, MAP_ANON|MAP_PRIVATE, -1, 0);
id buf = F(id, void*, U, U, id)(dev, sel("newBufferWithBytesNoCopy:length:options:deallocator:"), arena, bytes, 0, 0);
uint64_t gpu = F(uint64_t)(buf, sel("gpuAddress"));

// queue, allocator, command buffer, event, residency set, argument table: created once
id q = F(id)(dev, sel("newMTL4CommandQueue")), alloc = F(id)(dev, sel("newCommandAllocator"));
id cb = F(id)(dev, sel("newCommandBuffer")), ev = F(id)(dev, sel("newSharedEvent"));
id rs = F(id, id, id*)(dev, sel("newResidencySetWithDescriptor:error:"), new("MTLResidencySetDescriptor"), &err);
F(void, id)(rs, sel("addAllocation:"), buf); F(void)(rs, sel("commit")); F(void)(rs, sel("requestResidency"));
F(void, id)(q, sel("addResidencySet:"), rs);
id td = new("MTL4ArgumentTableDescriptor"); F(void, U)(td, sel("setMaxBufferBindCount:"), 1);
id at = F(id, id, id*)(dev, sel("newArgumentTableWithDescriptor:error:"), td, &err);
F(void, uint64_t, U)(at, sel("setAddress:atIndex:"), gpu /* + offset of the argument struct */, 0);

// one submission; v is the next value of the timeline
F(void)(alloc, sel("reset")); F(void, id)(cb, sel("beginCommandBufferWithAllocator:"), alloc);
id e = F(id)(cb, sel("computeCommandEncoder"));
F(void, id)(e, sel("setComputePipelineState:"), pso); F(void, id)(e, sel("setArgumentTable:"), at);
F(void, Size, Size)(e, sel("dispatchThreads:threadsPerThreadgroup:"), (Size){n,1,1}, (Size){256,1,1});
F(void)(e, sel("endEncoding")); F(void)(cb, sel("endCommandBuffer"));
F(void, id*, U)(q, sel("commit:count:"), &cb, 1);
F(void, id, uint64_t)(q, sel("signalEvent:value:"), ev, v);
while (F(uint64_t)(ev, sel("signaledValue")) < v) isb();     // or waitUntilSignaledValue:timeoutMS:
```

The matching MSL takes one struct of addresses, so the host side never binds single buffers:

```metal
struct Args { device float *y; device const float *x; float a; uint n; };
kernel void saxpy(constant Args &s [[buffer(0)]], uint i [[thread_position_in_grid]]) {
    if (i < s.n) s.y[i] = fma(s.a, s.x[i], s.y[i]);
}
```

ABI rules that the compiler needs for direct `bl _objc_msgSend` on arm64 [M]:

| Item | Rule |
|---|---|
| receiver, selector | `x0`, `x1`; resolve selectors once with `sel_registerName` and keep them in a table |
| `NSUInteger`, pointers, `gpuAddress` (u64), `MTLResourceID` (8 bytes) | next `x` registers |
| `BOOL` | `w` register, 0 or 1 |
| `double` (`GPUStartTime`) | returned in `d0` |
| `MTLSize`, `MTLOrigin` (24 bytes) | caller stores a copy and passes its address |
| autoreleased results (`computeCommandEncoder`, `NSString`) | `objc_autoreleasePoolPush/Pop` around each submission, otherwise memory grows |
| Objective-C blocks | not needed: shared events replace completion handlers |
| `x18` | reserved by Apple, 128-byte red zone below `sp` ([arm64 ABI notes](https://developer.apple.com/documentation/xcode/writing-arm64-code-for-apple-platforms)) [P] |

Constants from the SDK 27.3 headers [P]: storage shared 0, private 2 << 4; hazard tracking untracked 1 << 8; `MTLStageDispatch` 1 << 27, blit 1 << 28, machine learning 1 << 30; `MTL4VisibilityOptionDevice` 1; `MTLLanguageVersion` = (major << 16) + minor; `MTLMathModeSafe` 0, relaxed 1, fast 2. Managed storage is deprecated since macOS 27.0 ("no effect on Apple Silicon"). Set the math mode explicitly: the default depends on the language version, and a language that promises the same result on CPU and GPU needs `safe`.

### 1.2 Compile time and caches [M]

| Case | Library (MSL to AIR) | Pipeline (AIR to GPU code) |
|---|---|---|
| first unseen kernel in a process | 30 to 66 ms | 15 to 19 ms |
| next unseen small kernels in the same process | 3.4 to 4.2 ms | 0.1 to 0.2 ms |
| same source again, same process | 18 to 28 us | about 0.1 ms |
| same source, new process | 0.43 to 1.0 ms | 0.5 to 1.2 ms |
| source that includes MetalPerformancePrimitives (5.4 MB of headers) | 186 to 235 ms, then 0.05 to 0.5 ms | 53 to 79 ms, then 0.1 to 0.5 ms |
| pipeline from an `MTL4Archive` | still needs the library | 0.3 ms, archive opens in 0.2 to 0.5 ms |

- `MTLCreateSystemDefaultDevice` costs 39 to 60 ms in every new process, `dlopen` of Metal 1.6 to 3.3 ms. A language that starts in milliseconds must create the device lazily, on a background thread, and only if the program contains a kernel.
- The OS cache is keyed by content, not by program: another executable name, another directory and another code hash all hit [M]. Rebuilding a program does not lose the kernels. One exception was seen: a pipeline compiled while a serializer is attached (next point) did not enter the OS cache, and the next normal compile cost 38 ms.
- A program can write its own archive without Xcode: `MTL4PipelineDataSetSerializerDescriptor` with `configuration = 2` (CaptureBinaries), attach it to `MTL4CompilerDescriptor`, compile, then `serializeAsArchiveAndFlushToURL:error:` (3 to 10 ms, 12 KB for one kernel). With `configuration = 3` (descriptors and binaries) the call returned NO with a nil error [M]. A pipeline that is not in the archive gives a clear error, so fall back to the compiler. Archives are specific to the GPU family and OS version ([MTL4Archive](https://developer.apple.com/documentation/metal/mtl4archive), macOS 26.0+) [P].
- Metal 4.1 source needs macOS 27: an MSL 4.1 library does not load on macOS 26.5 ([Rigel, arXiv 2606.12765](https://arxiv.org/abs/2606.12765), 2026-06-11) [P].
- Consequence for an AI agent loop: check kernels in one resident process (3 to 4 ms per new kernel), not in one process per check (45 to 70 ms).

Direct AIR: Metal.jl 1.10 (2026-07-01) emits AIR 2.8 and metallib 1.2.9 for macOS 26 itself ([post](https://juliagpu.org/post/2026-07-01-metal-1.10/)), and PoCL has an experimental driver that converts bitcode to the LLVM 14 format, wraps it in a metallib and calls `newLibraryWithData` without any Apple tool ([PR 2440](https://github.com/pocl/pocl/pull/2440)) [P]. It is possible, but the conventions are undocumented and the compiler would need an LLVM bitcode writer. MSL text also gives readable output for the agent and Apple's own error messages.

### 1.3 Zero-copy memory

| Rule for `newBufferWithBytesNoCopy` | Documentation [P] | macOS 27.3 on M4 Max [M] |
|---|---|---|
| pointer | page aligned (16 KiB) | offsets of 64, 68, 100 and 4096 bytes were also accepted |
| length | multiple of the page size | odd lengths accepted |
| region | one VM region | a range over two regions accepted |
| file mappings | not described | read-only private and shared mappings accepted: weights can be `mmap`ed and used in place |
| cost | not described | 1.3 us for 1 MiB, 28 to 80 us for 1 GiB |

Follow the documented rule anyway ([page](https://developer.apple.com/documentation/metal/mtldevice/makebuffer%28bytesnocopy:length:options:deallocator:%29)): allocate arenas with `mmap`, page aligned, page multiple. Limits on this machine: `maxBufferLength` 80.6 GiB, `recommendedMaxWorkingSetSize` 107.5 GiB.

First use of a fresh 1 GiB mapping [M]: first GPU write 38 ms wall (2.8 ms of GPU time), second 6 to 15 ms; requesting residency first moves 23 ms of it to a moment that the program chooses; touching the pages on one CPU core costs 46 ms. So `arena.new` should offer `prefault: gpu`, and long-lived arenas should be reused.

### 1.4 Coherence: synchronise at events only [M]

Shared storage is one physical copy, but it is not a live channel on M4 Max:

- a GPU release store became visible to a polling CPU between 0.24 ms after the store and the end of a 28 ms kernel;
- a CPU store was not seen by the running kernel within 14 ms in 6 of 8 runs;
- a ping-pong through shared memory finished 1 to 3 of 100 rounds for all six atomic variants tried.

MSL 4.1 has no memory scope that includes the CPU. Forward progress between threadgroups exists only on Apple11 (M6) ([feature tables, 2026-10-23](https://developer.apple.com/metal/Metal-Feature-Set-Tables.pdf)) [P]. Therefore the language must not offer CPU and GPU atomics on the same word during a kernel as a portable feature. After the event is signalled, both directions are coherent and need no flush.

Disjoint writes are safe at any granularity: while a kernel wrote the even elements, the CPU wrote the odd elements of the same cache lines. In 400 runs no write was lost (159 million 4-byte words and 795 million single bytes checked). So a view can be split between a kernel and the CPU at any element.

### 1.5 Latency [M]

| Path (32-thread kernel, 6.4 us of GPU time) | min | median | p90 |
|---|---|---|---|
| Metal 3 `commit` + `waitUntilCompleted` | 81 | 110 | 133 us |
| Metal 3, spin on `status` | 71 | 92 | |
| Metal 3, shared event + spin | 42 | 78 | |
| Metal 3, pre-committed buffer released by an event | 57 | 68 | |
| **Metal 4 `commit:count:` + `signalEvent:value:` + spin** | **32** | **64** | **80 us** |
| Metal 4, `waitUntilSignaledValue:timeoutMS:` | 62 | 84 | |

| Many dispatches in one Metal 4 encoder | wall per dispatch | CPU per dispatch |
|---|---|---|
| independent (concurrent) | 0.28 us | 60 to 70 ns |
| barrier after each one | 1.04 us | 60 to 70 ns |

So a submission costs about as much as 60 to 200 dispatches: the unit of submission must be a block with many kernels. The GPU clock also matters: on M6 it rises only after 10 to 20 ms of almost continuous work, and short bursts run at 502 to 874 MHz instead of 1735; a keep-alive queue cut a decode cycle from 150 to 133 ms for 2.7 W more ([Anemll, November 2026](https://huggingface.co/blog/anemll/hybrid-ane-gpu-m6)) [S].

### 1.6 Metal 4 facts for the back end [P]

| Feature | Availability |
|---|---|
| `MTL4CommandQueue`, `MTL4CommandAllocator`, `MTL4ArgumentTable`, `MTL4Compiler`, `MTLTensor`, ML command encoder | macOS 26.0+, Apple7+ (M1 and newer) |
| residency sets | macOS 15+, Apple6+, 32 per queue or command buffer |
| MSL 4.1, FP4/FP8/int2 tensor types, auxiliary scale planes, `optimizeForPersistentKernel` | macOS 27.0 |
| tensor matrix units in GPU cores | Apple10 (M5, A19), Apple11 (M6) |
| FP32 denormals, forward progress for compute | Apple11 only; M4 flushes f32 denormals to zero |

Limits: 31 buffer slots, `setBytes` up to 4 KB, 32 KB of threadgroup memory, 1024 threads per threadgroup, SIMD width 32, tensors up to rank 16, no `double`. int2, int4, FP4 and FP8 rows are multiples of 32 elements with 128-byte aligned strides and offsets. Sources: feature tables above, [MSL 4.1 specification, 2026-06-04](https://developer.apple.com/metal/Metal-Shading-Language-Specification.pdf), [Metal 4 core API](https://developer.apple.com/documentation/metal/understanding-the-metal-4-core-api), SDK 27.3 headers. macOS 27 was released on 2026-09-14 and has no Intel version ([9to5Mac](https://9to5mac.com/2026/09/14/macos-27-golden-gate-now-available-here-is-everything-new/)) [S].

A tensor is a typed view over an existing buffer: `MTLTensorDescriptor` with `setDimensions:`, `setStrides:` (both `MTLTensorExtents initWithRank:values:`), `setDataType:`, `setUsage: 1`, then `buffer newTensorWithDescriptor:offset:error:`; bind its `gpuResourceID` with `setResource:atBufferIndex:` of the Metal 4 argument table (the Metal 3 encoder has no setter for tensors) [M]. Extent 0 is the innermost dimension. Data types: Float32 3, Half 16, BFloat 121, Int8 45, Int32 29, Int4 143, UInt4 144, FP8E5M2 141, FP8E4M3 142, FP8UE8M0 145, FP4E2M1 148, UInt2 149, Int2 150.

```metal
#include <metal_stdlib>
#include <metal_tensor>
#include <MetalPerformancePrimitives/MetalPerformancePrimitives.h>
using namespace metal; using namespace mpp;
kernel void mm(tensor<device half, dextents<int,2>> A [[buffer(0)]], tensor<device half, dextents<int,2>> B [[buffer(1)]],
               tensor<device half, dextents<int,2>> C [[buffer(2)]], uint2 g [[threadgroup_position_in_grid]]) {
    constexpr auto d = tensor_ops::matmul2d_descriptor(64, 64, static_cast<int>(dynamic_extent));
    tensor_ops::matmul2d<d, execution_simdgroups<4>> op;                  // 128 threads per threadgroup
    auto a = A.slice(0, g.y*64); auto b = B.slice(g.x*64, 0); auto c = C.slice(g.x*64, g.y*64);
    op.run(a, b, c);
}
```

MSL 4.1 can carry the scales of a block format as a second plane of the tensor: `tensor_blockwise<tensor_plane_scales, device metal_fp8_ue8m0_format, 32, 1>` is exactly the OCP MX layout rule (one UE8M0 scale for 32 elements).

### 1.7 GPU speed

M4 Max, `matmul2d`, N = 2048, best of 32 dispatches including latency [M]:

| Types | T(FL)OP/s | | Types | T(FL)OP/s |
|---|---|---|---|---|
| f32 x f32 to f32 | 13.1 | | i8 x i8 to i32 | 13.8 |
| f16 x f16 to f32 | 14.4 | | f16 x int4 to f16 | 14.1 |
| f16 x f16 to f16 | 14.5 | | f16 x FP8 E4M3 to f16 | 14.2 |
| bf16 x bf16 to f32 | 14.4 | | f16 x FP4 to f16 | 14.0 |

On M4 a narrow type saves memory, not compute: there is no matrix unit, `matmul2d` runs on the shader cores (Rigel) [P]. Published: 546 GB/s memory ([Apple, 2024-10-30](https://www.apple.com/newsroom/2024/10/apple-introduces-m4-pro-and-m4-max/)) [P], 17.0 TFLOPS f32 peak from 5120 ALUs (cpu-monkey database) [S]; Rigel measured 14.80 TFLOPS f16 at N = 2048 and only 5 to 21 % over `simdgroup_matrix` code. Local bandwidth on 1 GiB buffers under load: read 392, write 409, triad 441 GB/s [M].

M5 and M6 change the picture:

| | M4 Max (Apple9) | M5 family (Apple10) | M6 (Apple11) |
|---|---|---|---|
| f16 matmul | 14.8 TFLOPS, shader ALUs | matrix unit, about 4x the ALUs: 1024 FLOP per core and cycle | 17 to 19.6 TFLOPS on 12 cores against 8.5 for the ALUs |
| int8 matmul relative to f16 | 0.95x | 1.87 to 2.03x | 1.98x |
| FP8 relative to f16 | 0.87 to 0.98x | 1.01 to 1.08x | 2.08x, transposed 2.17x |
| MXFP8 / FP4 relative to f16 | | 0.81 to 0.93x | 1.13x / 1.08x |
| f32 matmul | plain ALUs | plain ALUs | plain ALUs, no gain |
| measured | [M] | M5 Max 43 TFLOPS f16 | arXiv 2609.32237 |

Sources: [Zakharko, 2025-10-15](https://tzakharko.github.io/apple-neural-accelerators-benchmark/), [Precisit, 2026-10-08](https://precisit.com/en/blog/apple-matrix-formats/), [stonesjtu, 2026-09-02](https://stonesjtu.github.io/2026/09/02/apple-silicon-ai-compute-gpu-vs-ane/) [S], [arXiv 2609.32237](https://arxiv.org/abs/2609.32237), September 2026 [P], [Apple on M5 and MLX, November 2025](https://machinelearning.apple.com/research/exploring-llms-mlx-m5): up to about 4x shorter time to first token than M4 [P].

Rules for the back end: one 32x32 tile per SIMD group on Apple10+; unpack compact 4-bit weights into an int8 or FP8 tile in threadgroup memory before the multiply (prefill 1.39 to 1.46x on M5 and M6, decode unchanged, Precisit); f32 never uses the matrix unit, so the language should let the programmer choose f16 or bf16 accumulation explicitly and warn when an f32 matmul runs on Apple10+.

## 2. NVIDIA: CUDA through the driver library

### 2.1 Versions in December 2026 [P]

| Item | Value | Source |
|---|---|---|
| CUDA Toolkit | 13.5 Update 1, 2026-12-09 | [release notes](https://docs.nvidia.com/cuda/cuda-toolkit-release-notes/index.html) |
| PTX ISA | 9.5, driver r620 (9.0 = CUDA 13.0 = r580) | [PTX manual, updated 2026-12-03](https://docs.nvidia.com/cuda/parallel-thread-execution/index.html) |
| Minimum driver for 13.x programs | 580 | release notes |
| Hosts | x86_64 and arm64-sbsa Linux, arm64 Windows (RTX Spark, driver 616.41+) | release notes |
| Architectures | Turing (sm_75) to Blackwell; Maxwell, Pascal and Volta were removed in 13.0 | [13.0 release notes](https://docs.nvidia.com/cuda/archive/13.0.0/cuda-toolkit-release-notes/index.html) |
| Targets | sm_75, 80 to 89, 90/90a, 100/103/107/110, 120/121 | PTX manual |

Target rules: code for `sm_80` runs on every later GPU after JIT; suffix `a` (for example `sm_90a`) runs only on that architecture; suffix `f` on the same family. `.version` is the minimum tool version, so emit the lowest one that has the needed instructions: `.version 7.0` + `.target sm_80` covers saxpy, reductions, `wmma` for f16, bf16, int8 and f64. FP8, FP6 and FP4 packed arithmetic needs 9.4 and Blackwell. A static `.shared` area is limited to 48 KB per block.

### 2.2 Calls without headers (compiled today, run needs a card)

The names in the documentation are macros in `cuda.h`. The exported symbols carry suffixes, and **the same plain name can have an older ABI**: `cuGetProcAddress` has 4 parameters and `cuGetProcAddress_v2` has 5; the plain `cuMemPrefetchAsync` export takes a `CUdevice`, the documented 13.x form takes a `CUmemLocation` and flags ([generated bindings in tinygrad](https://github.com/tinygrad/tinygrad/blob/master/tinygrad/runtime/autogen/cuda.py)) [P]. So take exactly one symbol with `dlsym` and ask it for the rest with an explicit version:

```c
// samples/cuda_min.c: no CUDA headers
void *lib = dlopen("libcuda.so.1", RTLD_NOW);              // Windows: nvcuda.dll
int (*getProc)(const char*, void**, int, uint64_t, int*) = dlsym(lib, "cuGetProcAddress_v2");
#define CU(name, ...) ((int(*)(__VA_ARGS__))sym(#name))     // sym(n): getProc(n, &p, 13000, 0, &status)

CU(cuInit, unsigned)(0);
CU(cuDeviceGet, int*, int)(&dev, 0);
attr(&integrated, 18, dev); attr(&pageable, 88, dev); attr(&concurrent, 89, dev); attr(&hostpt, 100, dev);
CU(cuDevicePrimaryCtxRetain, Ctx*, int)(&ctx, dev);  CU(cuCtxPushCurrent, Ctx)(ctx);

char err[4096], info[4096];                                 // the JIT log becomes a compiler diagnostic
int   opt[] = { 5, 6, 3, 4 };                               // ERROR_LOG_BUFFER, size, INFO_LOG_BUFFER, size
void *val[] = { err, (void*)(uintptr_t)sizeof err, info, (void*)(uintptr_t)sizeof info };
CU(cuModuleLoadDataEx, Mod*, const void*, unsigned, int*, void**)(&mod, PTX, 4, opt, val);   // NUL-terminated PTX
CU(cuModuleGetFunction, Fun*, Mod, const char*)(&fn, mod, "saxpy");
CU(cuStreamCreate, Str*, unsigned)(&s, 0);

CU(cuMemHostAlloc, void**, size_t, unsigned)(&cpu, bytes, 2 /* DEVICEMAP */);                // arena
CU(cuMemHostGetDevicePointer, Dptr*, void*, unsigned)(&gpu, cpu, 0);

void *args[] = { &gy, &gx, &a, &n };                        // pointers to the values, in parameter order
CU(cuLaunchKernel, Fun, unsigned, unsigned, unsigned, unsigned, unsigned, unsigned, unsigned, Str, void**, void**)
    (fn, (n + 255) / 256, 1, 1,  256, 1, 1,  0, s, args, 0);
CU(cuStreamWriteValue64, Str, Dptr, uint64_t, unsigned)(s, gpu, 1, 0);   // timeline value 1 in host memory
while (*(volatile uint64_t *)cpu < 1) { /* spin about 20 us, then cuStreamSynchronize */ }
```

| Constant [P] | Value |
|---|---|
| attributes | INTEGRATED 18, UNIFIED_ADDRESSING 41, COMPUTE_CAPABILITY_MAJOR/MINOR 75/76, MANAGED_MEMORY 83, HOST_NATIVE_ATOMIC 86, PAGEABLE_MEMORY_ACCESS 88, CONCURRENT_MANAGED_ACCESS 89, PAGEABLE_USES_HOST_PAGE_TABLES 100, CAN_USE_64_BIT_STREAM_MEM_OPS 122 |
| `cuMemAllocManaged` flags | GLOBAL 1, HOST 2, SINGLE 4 |
| `cuMemHostAlloc` flags | PORTABLE 1, DEVICEMAP 2, WRITECOMBINED 4 |
| `cuMemHostRegister` flags | PORTABLE 1, DEVICEMAP 2, IOMEMORY 4, READ_ONLY 8 |
| `cuMemAdvise` | SET_READ_MOSTLY 1, SET_PREFERRED_LOCATION 3, SET_ACCESSED_BY 5 |
| `CUmemLocation` type | DEVICE 1, HOST 2, HOST_NUMA 3 |
| events | DEFAULT 0, BLOCKING_SYNC 1, DISABLE_TIMING 2 |
| module image | cubin, fatbin, PTX text or Tile IR; `CUjitInputType` PTX = 1 |

Notes [P]:

- The driver contains the JIT, so the user's machine needs no toolkit; it also keeps its own cache of compiled PTX [B].
- `cuLaunchKernel` can return an error of an earlier asynchronous launch: attribute errors to tickets, not to calls.
- `cuStreamWriteValue64` gives the same timeline model as `MTLSharedEvent`. It does not accept managed memory, and ordering between streams that exists only through such words is invisible to the CUDA scheduler and can deadlock: use it for "device tells CPU", and `cuEventRecord` + `cuStreamWaitEvent` between streams ([stream memory operations](https://docs.nvidia.com/cuda/cuda-driver-api/group__CUDA__MEMOP.html)).
- **12 error codes state that the process must be terminated and relaunched**, among them ILLEGAL_ADDRESS 700, LAUNCH_TIMEOUT 702, MISALIGNED_ADDRESS 716, LAUNCH_FAILED 719 ([driver types](https://docs.nvidia.com/cuda/cuda-driver-api/group__CUDA__TYPES.html)). One wild index in one kernel ends the whole process. Bounds safety in kernels is an availability feature, not only a security feature.

### 2.3 PTX kernels

All three kernels below give correct results in the subset interpreter of section 2.7; they were not checked by `ptxas` and did not run on a card.

**saxpy, hand-written minimum:**

```
.version 7.0
.target sm_80
.address_size 64
.visible .entry saxpy(.param .u64 pY, .param .u64 pX, .param .f32 pA, .param .u32 pN) {
  .reg .pred %p1; .reg .b32 %r<4>; .reg .f32 %f<4>; .reg .b64 %rd<4>;
  mov.u32 %r0, %ctaid.x;  mov.u32 %r1, %ntid.x;  mov.u32 %r2, %tid.x;
  mad.lo.u32 %r3, %r0, %r1, %r2;                        // global index
  ld.param.u32 %r0, [pN];  setp.ge.u32 %p1, %r3, %r0;  @%p1 bra done;
  ld.param.u64 %rd0, [pY];  ld.param.u64 %rd1, [pX];  ld.param.f32 %f0, [pA];
  mul.wide.u32 %rd2, %r3, 4;  add.s64 %rd0, %rd0, %rd2;  add.s64 %rd1, %rd1, %rd2;
  ld.global.f32 %f1, [%rd1];  ld.global.f32 %f2, [%rd0];
  fma.rn.f32 %f3, %f0, %f1, %f2;  st.global.f32 [%rd0], %f3;
done: ret;
}
```

**Reduction with shared memory** (LLVM 22.1.8 output, shortened): strided partial sums, a tree in shared memory, one atomic per block.

```
.visible .shared .align 4 .b8 slot[1024];                 // 256 threads x 4 bytes
  ...                                                      // %r14 = strided partial sum of this thread
  mul.wide.u32 %rd7, %r1, 4;  mov.b64 %rd8, slot;  add.s64 %rd1, %rd8, %rd7;
  st.shared.b32 [%rd1], %r14;
  bar.sync 0;
  shr.u32 %r15, %r2, 1;                                    // half = ntid / 2
$loop:
  setp.ge.u32 %p4, %r1, %r15;  @%p4 bra $skip;             // tid >= half: only wait
  mul.wide.s32 %rd9, %r15, 4;  add.s64 %rd2, %rd1, %rd9;
  ld.shared.b32 %r8, [%rd2];  ld.shared.b32 %r9, [%rd1];
  add.rn.f32 %r10, %r8, %r9;  st.shared.b32 [%rd1], %r10;
$skip:
  bar.sync 0;  shr.u32 %r15, %r15, 1;  setp.eq.b32 %p5, %r15, 0;  @!%p5 bra $loop;
  // thread 0: ld.shared.b32 %r11, [slot];  atom.global.add.f32 %r12, [%rd4], %r11;
```

The final float atomic makes the sum depend on block order. For a deterministic result write one partial sum per block and add them in a fixed order in a second small dispatch.

**Matrix multiply on tensor cores** (LLVM output, `.version 6.3 .target sm_70`; keep the instructions, raise the target to `sm_80`): one warp computes one 16x16 output tile, all row starts must be aligned to 32 bytes.

```
$loop:                                                     // k = 0, 16, 32, ... K
  wmma.load.a.sync.aligned.row.m16n16k16.global.f16 {%r10,%r11,%r12,%r13,%r14,%r15,%r16,%r17}, [%rd5], %r5;   // stride in elements
  wmma.load.b.sync.aligned.row.m16n16k16.global.f16 {%r18,%r19,%r20,%r21,%r22,%r23,%r24,%r25}, [%rd7], %r6;
  wmma.mma.sync.aligned.row.row.m16n16k16.f32.f32
      {%r29,%r30,%r31,%r32,%r33,%r34,%r35,%r36}, {%r10,%r11,%r12,%r13,%r14,%r15,%r16,%r17},
      {%r18,%r19,%r20,%r21,%r22,%r23,%r24,%r25}, {%r29,%r30,%r31,%r32,%r33,%r34,%r35,%r36};
  add.s32 %r28, %r28, 16;  add.s32 %r27, %r27, %r4;  setp.lt.u32 %p1, %r28, %r5;  @%p1 bra $loop;
  wmma.store.d.sync.aligned.row.m16n16k16.global.f32 [%rd9], {%r29,%r30,%r31,%r32,%r33,%r34,%r35,%r36}, %r6;
```

The accumulator is f32 even for f16 inputs. The layout of the fragments inside the registers is unspecified, so the language must treat them as an opaque `tile` value, the same as `cooperative_tensor` in MSL and cooperative matrices in SPIR-V.

### 2.4 Unified memory: four worlds, selected by three attributes [P]

[Unified memory guide, updated 2026-10-31](https://docs.nvidia.com/cuda/cuda-programming-guide/04-special-topics/unified-memory.html).

| Attributes 88 / 89 / 100 | Machine | What it means | What our runtime does |
|---|---|---|---|
| 1 / 1 / 1 | Grace Hopper, Grace Blackwell, DGX Spark (ATS) | GPU walks the host page tables, any `mmap` memory works, cache-line coherent | plain `mmap` arena for shared data, `cuMemAlloc` for GPU-only data |
| 1 / 1 / 0 | Linux, discrete, HMM (kernel 6.1.24+/6.2.11+/6.3+, open modules 535+) | any memory works, but by page faults and migration | device arena + explicit copies; managed memory only when the data is larger than the GPU |
| 0 / 1 / 0 | Linux, discrete, no HMM | only `cuMemAllocManaged` memory migrates | same as above |
| 0 / 0 / 0 | Windows, WSL, Jetson | CPU must not touch managed memory while any kernel runs, no oversubscription | pinned staging + device arena |

RTX Spark under Windows is the exception that shows why the choice belongs to the runtime ([porting guide, 2026-11-16](https://docs.nvidia.com/rtx-spark/rtx-spark-porting-guide/latest/uma/umacuda.html)): INTEGRATED = 1, but managed memory is discouraged. Weights and intermediates go to `cuMemAlloc` (dedicated carve-out, large pages); shared data goes to `cuMemHostAlloc` (coherent, not cached in the GPU L2) or to 2 MiB aligned `VirtualAlloc2` memory registered with `cuMemHostRegister` (cached in L2). On DGX Spark `cudaMalloc` memory is not coherently readable by the CPU or by PCIe devices ([guide, 2026-11-16](https://docs.nvidia.com/dgx/dgx-spark-porting-guide/latest/porting/cuda.html)), and allocating too much freezes the whole machine, outside of cgroup accounting ([forum, 2026-11-24](https://forums.developer.nvidia.com/t/poor-memory-handling-on-gb10-with-unified-memory/390055)) [S]: the runtime must check its own budget before it allocates.

**Code without `cudaMalloc`** on an ATS or HMM machine passes ordinary memory:

```c
float *x = mmap(0, bytes, PROT_READ|PROT_WRITE, MAP_ANON|MAP_PRIVATE, -1, 0);   // attribute 88 must be 1
void *args[] = { &y, &x, &a, &n };                                               // the same pointers
cuLaunchKernel(fn, blocks, 1, 1, 256, 1, 1, 0, s, args, 0);
```

Hints only change speed, never results: `cuMemPrefetchAsync(p, n, {DEVICE, 0}, 0, s)` moves data ahead, `cuMemAdvise` sets read-mostly or a preferred location. `cuMemDiscardBatchAsync` and `cuMemDiscardAndPrefetchBatchAsync` tell the driver that the old contents are not needed; a read before the next write or prefetch returns an indeterminate value ([unified memory calls](https://docs.nvidia.com/cuda/cuda-driver-api/group__CUDA__UNIFIED.html)). This is precisely the meaning of an `out` parameter: the type system can issue it safely, a C programmer rarely can.

### 2.5 Cost of page migration

| Fact | Number | Source |
|---|---|---|
| far fault on a discrete GPU | 30 to 45 us each batch | IPDPS 2020 and later studies [S] |
| driver batch | at most 256 faults, 56 per uTLB, migration in 2 MiB blocks; host unmapping and driver work cost more than the transfer | [SC21](https://tallendev.github.io/assets/papers/sc21.pdf) [P] |
| Grace Hopper NVLink-C2C | 375 GB/s to the GPU, 297 GB/s back, CPU memory 486 GB/s | [arXiv 2407.07850, 2024](https://arxiv.org/abs/2407.07850) [P] |
| who initialises | system memory is better when the CPU initialises, managed memory when the GPU does | same |
| AMD MI300A | GPU fault 16 to 18 us; `hipMalloc` 3.5 to 3.6 TB/s against `malloc` 1.8 to 1.9; up to 44 % less memory in unified form | [arXiv 2508.12743, August 2025](https://arxiv.org/abs/2508.12743) [P] |
| wasted copies | 19 of 34 public Jetson repositories still copy between buffers in the same DRAM; copies took over 30 % of the iteration; removing them gave up to 7.05x, but was not trivially safe | [Echo, arXiv 2609.05635, 2026-09-30](https://arxiv.org/abs/2609.05635) [P] |

The Echo result is the strongest argument for this language: removing the copy is a **safety** problem (who may touch the buffer, and when), and ownership solves it at compile time.

### 2.6 Tile IR, cuTile and Rust on CUDA

- **CUDA Tile** programs one tile per logical thread, the compiler maps tiles to threads and registers. `cuModuleLoadDataEx` accepts Tile IR bytecode (magic `7f 54 69 6c 65 49 52 00`), but the specification chapter says that it is not a complete independent description: the opcode registry is missing, so a third-party writer needs NVIDIA's MLIR serializer ([bytecode chapter](https://docs.nvidia.com/cuda/tile-ir/latest/)) [P]. Keep it as an optional path for Blackwell and later.
- **cuTile Rust**, "Fearless Concurrency on the GPU" ([arXiv 2606.15991v2, 2026-09-17](https://arxiv.org/abs/2606.15991)) [P]: outputs are partitioned on the host into disjoint sub-tensors, inputs are shared references, the host cannot reach the data until `.sync()` or `.await` returns ownership. The safe surface is proven free of data races. Naive bounds checks cost 17 to 22 %, after placement 0 to 2 %. GEMM reaches 98 % of cuBLAS on B200. 22 of 25 kernels of a Qwen3 engine are fully safe. Cost per operation: 6 to 7 us with a sync after each kernel, about 1.7 us in a pipeline, about 0.8 us when a recorded graph is replayed. The repository moved to `NVIDIA/cuda-rust` and the old one was archived on 2026-11-30.
- **cuda-oxide** ([NVIDIA blog, 2026-09-08](https://developer.nvidia.com/blog/introducing-cuda-rust-two-tracks-for-writing-gpu-kernels/)) [P]: Rust to PTX, thread level. `DisjointSlice<T>` gives each thread its own element, `#[launch_contract]` checks the launch size once and returns a proof token. Early alpha, Linux only, pinned nightly and LLVM.
- **rustc offload** ([arXiv 2608.13759, 2026-08-13](https://arxiv.org/abs/2608.13759)) [P]: three interfaces. The automatic one is safe, but one host read between two kernels silently forces a transfer in both directions; the explicit one (`Preload`, `PreloadMut`) keeps the host object borrowed until the device copy is dropped, so such a read is a compile error. NVIDIA and AMD only. The second form is the one to copy.

### 2.7 How to check PTX on a Mac without a card

| Level | Tool | Finds | Status here |
|---|---|---|---|
| 1. semantics | own interpreter of the emitted subset | wrong results, out-of-range and misaligned access, reads of unset registers, barrier divergence | **done today**: `ptxi/ptxi.py`, 96 lines, about 30 opcodes; saxpy (hand and LLVM), 3-block reduction, 32x32x48 tensor-core matmul all correct, an out-of-range launch is reported |
| 2. producer comparison | LLVM 22.1.8 `nvptx64` (`llc -mcpu=sm_80 -mattr=+ptx80`) | differences in opcodes, types, parameter alignment | works on this machine |
| 3. syntax and register rules | `ptxas` from the PyPI wheel `nvidia-cuda-nvcc` 13.5.79.post1 (2026-12-16, manylinux aarch64, 40.8 MiB) in a Linux arm64 container | everything the driver's assembler rejects; reports register use | not run: the download needs the owner's permission |
| 4. JIT log | `cuModuleLoadDataEx` options 3 to 6 | the same errors on the user's machine | needs a card |
| 5. speed | rented card | real numbers | open |

Third-party projects: PTX-EMU (fake `libcudart`, active) and GPU Ocelot (PTX 2.2 level) exist, but both replace the runtime library, not the driver API [S]. A small own interpreter is cheaper and gives the agent a per-thread trace.

## 3. A portable path

| Path | State in December 2026 | Matrix hardware | Verdict |
|---|---|---|---|
| **SPIR-V + Vulkan** (Linux, Windows, AMD, Intel, NVIDIA, Arm) | every vendor driver accepts SPIR-V; Mesa has `VK_KHR_cooperative_matrix` in radv (gfx11+), anv, nvk (Turing+), panvk (v11+) and lavapipe | yes, through cooperative matrix | third back end after MSL and PTX |
| Vulkan on Apple (KosmicKrisp) | conformant to Vulkan 1.4 ([LunarG, 2026-09-25](https://www.lunarg.com/kosmickrisp-achieves-vulkan-1-4-conformance-on-apple-silicon/), [Khronos, 2026-11-25](https://www.khronos.org/blog/from-portability-to-conformance-a-new-chapter-for-layered-vulkan-on-apple)) [P]; needs macOS 26, writes MSL text itself, not part of the system | no cooperative matrix | reject: an extra library around the same MSL |
| **WebGPU** | W3C Candidate Recommendation Draft 2026-11-16, WGSL 2026-11-28 ([spec](https://www.w3.org/TR/webgpu/)); in all major browsers; `shader-f16` and `subgroups` optional; default limits 128 MiB per binding, 256 MiB per buffer | [subgroup matrix](https://github.com/gpuweb/gpuweb/blob/main/proposals/subgroup-matrix.md) is a draft proposal | export target for demos in a browser, no guarantees about speed |
| **ROCm / HIP** 10.1 (October 2026) | Linux and Windows, Strix Halo supported ([notes](https://rocm.docs.amd.com/en/docs-10.1.0/about/release-notes.html)) [P]; managed migration needs `HSA_XNACK=1` and HMM; the loader wants an ELF `amdgcn` code object, there is no text format like PTX; generic targets need code object v6 ([LLVM AMDGPU](https://llvm.org/docs/AMDGPUUsage.html)) | yes | reject for now: it needs a whole second machine-code back end; revisit for MI300-class machines with true unified memory |

Practical points:

- SPIR-V is a simple binary (a stream of 32-bit words, no compression, no signatures), so the compiler can write it without LLVM. `spirv-val` and lavapipe allow a full test on a CPU, also in CI, including cooperative matrix. That makes Vulkan the *cheapest back end to test* after Metal.
- Vulkan timeline semaphores have the same meaning as `MTLSharedEvent` values, buffer device addresses the same meaning as `gpuAddress`. The kernel ABI "one struct with addresses and scalars" works unchanged on Metal, CUDA and Vulkan.
- The Futhark Metal back end ([PR 2577, open, last push 2026-12-03](https://github.com/diku-dk/futhark/pull/2577)) [P] met the same limits that this design must respect: no f64, no `goto`, 31 bindings (it packs arguments into one struct with GPU addresses), no 64-bit atomic add, no forward progress guarantee (it replaced the single-pass scan with a two-pass scan). Structured control flow must therefore survive until code generation: MSL and SPIR-V need it, PTX does not care.

## 4. SME2 on M4

### 4.1 What the hardware offers

`sysctl` on this machine [M]: `hw.optional.arm.FEAT_SME` 1, `FEAT_SME2` 1, `FEAT_SME2p1` 0, `sme_max_svl_b` 64; `SME_F32F32`, `SME_BI32I32`, `SME_B16F32`, `SME_F16F32`, `SME_I8I32`, `SME_I16I32`, `FEAT_SME_F64F64`, `FEAT_SME_I16I64` 1; `F16F16`, `B16B16`, `F8F16`, `F8F32`, `LUTv2` 0; `FEAT_BF16` 1, `FEAT_I8MM` 1, `FEAT_MTE` 0. There is no SVE outside of streaming mode. Streaming vector length 512 bits: ZA is 64x64 bytes = 4 tiles of 16x16 f32 or 8 tiles of 8x8 f64.

One SME unit serves a whole cluster: 2 P clusters of 6 cores and 1 E cluster of 4 on M4 Max. More than one thread per cluster does not add throughput.

| Operation, one P core, G(FL)OPS | here [M] | published, base M4 [P] |
|---|---|---|
| FMOPA f32, 4 tiles | 1990 | 2008 |
| FMOPA f32, 1 tile / 2 tiles | 489 / | 503 / 1005 |
| FMOPA f64 | 309 to 477 | 503 |
| SMOPA i8 to i32 | 3907 | 4020 |
| BFMOPA bf16, FMOPA f16 to f32 | 1954 | about 2010 |
| SME2 FMLA into ZA, 4 vectors | 399 | 502 |
| NEON FMLA f32 | 64 | 107 to 113 |
| FMLA in streaming SVE | 30 | 31 |
| FMOPA f32, one E core | | 357 |
| 16 threads, f32 / i8 | 3594 / 7769 | |

Published: [University of Jena](https://scalable.uni-jena.de/opt/sme/micro.html), [arXiv 2409.18779](https://arxiv.org/abs/2409.18779). bf16 and f16 give no speed over f32, i8 gives 2x, f64 a quarter. **Streaming SVE without ZA is slower than NEON**: ordinary vector code must never be moved into streaming mode.

Costs [M]: `smstart sm` + `smstop sm` 9.4 ns, with ZA 9.4 ns, the smallest useful block 53 ns. Denormals: with `FPCR = 0` FMOPA keeps them and does not slow down (1990 and 1991 GFLOPS).

### 4.2 A complete kernel (verified: 0 wrong elements, d8 preserved)

`samples/sme_kernel.s`, C += A*B, 16 x 64 block, packed panels:

```asm
_sme_sgemm_16x64:                           // x0 = k, x1 = A panel, x2 = B panel, x3 = C, x4 = C stride in bytes
        stp     d8, d9,  [sp, #-64]!        // smstart and smstop zero every v register:
        stp     d10, d11, [sp, #16]         // the callee must save d8-d15 itself
        stp     d12, d13, [sp, #32]
        stp     d14, d15, [sp, #48]
        smstart                             // PSTATE.SM = 1, PSTATE.ZA = 1
        ptrue   p0.s
        ptrue   pn8.s
        zero    {za}
1:      ld1w    {z4.s}, p0/z, [x1]          // 16 values of A
        ld1w    {z0.s-z3.s}, pn8/z, [x2]    // 64 values of B, one load
        fmopa   za0.s, p0/m, p0/m, z4.s, z0.s
        fmopa   za1.s, p0/m, p0/m, z4.s, z1.s
        fmopa   za2.s, p0/m, p0/m, z4.s, z2.s
        fmopa   za3.s, p0/m, p0/m, z4.s, z3.s
        add     x1, x1, #64
        add     x2, x2, #256
        subs    x0, x0, #1
        b.ne    1b
        mov     w12, #0
2:      ld1w    {z0.s-z3.s}, pn8/z, [x3]
        mova    z4.s, p0/m, za0h.s[w12, 0]
        mova    z5.s, p0/m, za1h.s[w12, 0]
        mova    z6.s, p0/m, za2h.s[w12, 0]
        mova    z7.s, p0/m, za3h.s[w12, 0]
        fadd    z0.s, z0.s, z4.s
        fadd    z1.s, z1.s, z5.s
        fadd    z2.s, z2.s, z6.s
        fadd    z3.s, z3.s, z7.s
        st1w    {z0.s-z3.s}, pn8, [x3]
        add     x3, x3, x4
        add     w12, w12, #1
        cmp     w12, #16
        b.lo    2b
        smstop
        ldp     d14, d15, [sp, #48]
        ldp     d12, d13, [sp, #32]
        ldp     d10, d11, [sp, #16]
        ldp     d8, d9,  [sp], #64
        ret
```

| k | 16 | 32 | 64 | 128 | 256 | 512 | 1024 |
|---|---|---|---|---|---|---|---|
| time of the whole call, ns | 67 | 81 | 117 | 183 | 317 | 583 | 1119 |
| GFLOPS, one thread | 492 | 807 | 1124 | 1430 | 1656 | 1798 | 1875 |

It already beats the NEON peak at k = 16, including mode switches. The published table says the same: 8, 16, 32, 64, 128 FMOPA per streaming block give 434, 845, 1606, 1891, 1947 GFLOPS (Jena).

### 4.3 Calling convention (AAPCS64 2026Q3, issued 2026-11-03, SME part still Beta) [P]

[aapcs64.rst](https://github.com/ARM-software/abi-aa/blob/main/aapcs64/aapcs64.rst)

- Function interfaces: non-streaming (SM = 0 on entry and return), streaming (SM = 1), streaming-compatible (does not depend on SM). ZA: private, shared, agnostic.
- Only the low 64 bits of v8 to v15 are callee-saved, and `smstart`/`smstop` destroy even those (a register variable in `d8` went from 1234.5 to 0) [M].
- Lazy saving: a 16-byte block `{ u64 za_save_buffer; u16 num_za_save_slices; 6 zero bytes }`, buffer of W x 16 x SVL bytes with 16-byte alignment. Before a call with live ZA write `TPIDR2_EL0 = &block`; if it is null after the call, somebody committed the save, so restore ZA; otherwise write null to abandon it. Routines: `__arm_sme_state`, `__arm_tpidr2_save`, `__arm_za_disable` (not found in the macOS 27.3 SDK stubs [M]).
- `ZT0` is caller-saved. Since the 2025Q4 release `setjmp` and `longjmp` both should turn ZA off.

**Our rule is simpler and avoids most of this**: a streaming section is a leaf. The compiler emits it as one block with no calls, no `panic` path inside, private ZA, and saves `d8` to `d15` only if they are live. Then lazy saving is never needed, except when user code that owns ZA calls out, which the language does not allow.

### 4.4 Signals corrupt streaming state on macOS [M]

This is the most important new finding of this report.

1. A signal handler is entered with `PSTATE.SM = 1` and `ZA = 1` when the interrupted code was streaming (10 of 11 signals). NEON instructions that are illegal in streaming mode then raise SIGILL inside the handler.
2. After `sigreturn` ZA and the predicates are intact, but every Z register keeps only its low 128 bits. The open XNU source agrees: `sendsig` and `sigreturn` save and restore only `ARM_NEON_STATE64` ([unix_signal.c, xnu main](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/dev/arm/unix_signal.c), newest public tag xnu-12377.121.6) [P].
3. It breaks Apple's own library. `cblas_sgemm`, n = 512, single thread, compared bit by bit with the result without signals:

| Signals | calls | signals (in streaming mode) | wrong results |
|---|---|---|---|
| none | 4925 to 5315 | 0 | 0 |
| 100 Hz to this thread | 7672 | 126 (106) | **26** |
| 1 kHz | 5865 | 874 (745) | **204** |
| 5 kHz | 4704 | 4638 (2554) | **652**, worst absolute error 1479 |
| 5 kHz, `pthread_sigmask` around each call | 7165 | 4611 (0) | 0 |
| 5 kHz to the process, compute thread blocks all signals | 8021 | 5523 (0) | 0 |

The `sigaction` flags `SA_SIGINFO` and `SA_64REGSET` make no difference. An independent project found the same effect and wraps every SME, `cblas_sgemm` and vForce call in a signal mask; it also forces single-threaded BLAS, because GCD helper threads still receive process signals ([pull request, 2026-11-28](https://github.com/Nanako0129/BopoMola/pull/161)) [S]. No statement from Apple was found. Linux defines the opposite behaviour: handlers start with SM = 0 and ZA = 0, and the state is stored in the signal frame ([kernel documentation](https://github.com/torvalds/linux/blob/master/Documentation/arch/arm64/sme.rst)) [P].

Consequences for the runtime:

- compute threads are created with **all asynchronous signals blocked for their whole life** (cost 0 per call); blocking and restoring around one call costs 196 ns, three times a 16x64x16 block;
- the profiler of the language must not use `SIGPROF` on compute threads; sample them with counters that the threads publish themselves;
- keep synchronous faults (SIGILL 4, SIGTRAP 5, SIGFPE 8, SIGBUS 10, SIGSEGV 11) unblocked, and start their handler with `smstop`;
- a program that links Accelerate and uses timers or a sampling profiler has this problem today. That is an argument for own kernels, and a sentence for the documentation of the interoperability layer.

### 4.5 Which unit for which size

| sgemm, n x n | Accelerate, best [M] | GPU, matmul2d f32 [M] |
|---|---|---|
| 16 | 0.08 us, 98 GFLOPS | never: a round trip is 32 to 64 us |
| 64 | 0.46 us, 1145 | never |
| 128 | 2.7 us, 1549 | no |
| 256 | 19 us, 1770 | no |
| 512 | 97.5 us, 2753 | about equal with the round trip included |
| 1024 | 678 us, 3166 | GPU wins |
| 2048 | 5.0 ms, 3413 | 1.31 ms, 13100 GFLOPS (3.8x) |

Double precision: Accelerate dgemm 783 to 830 GFLOPS; the GPU has no f64 at all. Own SME code can beat Accelerate: MTGEMM-A reports 1405 to 1415 against 1128 to 1190 GFLOPS with one thread and 3328 against 2966 on two units (M4 Pro, macOS 27.0, runs of 2026-09-22 and 2026-10-20, [repository](https://github.com/tesch1/mtgemm-a)) [P]. Its lessons: a 16x64 kernel is better than 32x32; four-register loads are twice as fast as single ones (874 to 992 against 391 to 465 GB/s); keep the B panel in L2 (978 GB/s at 4 MB, 263 at 16 MB); do not write from the core to memory next to the SME loop (2004 falls to 1320 GFLOPS, to 518 in the same cache line); below 64x64 NEON kernels win unless data is already packed; matrix times vector through SME reaches only 35 to 50 %.

## 5. Tensor language design

### 5.1 What exists, and what each one proves

| System (status) | Notation | Shape errors | Temporaries | CPU and GPU from one source | Take from it |
|---|---|---|---|---|---|
| PyTorch 2.16.0 (2026-12-17), `torch.compile` | positional axes, `x.transpose(-1,-2)` | run time | eager: one per operation; fused only after graph capture | yes, by libraries | nothing in notation. **Named tensors were removed in 2.13 (2026-07-08, #173895)**: names bolted on as run-time attributes did not survive |
| JAX 0.12.2 (2026-12-21) | positional, `jit`, `vmap` | trace time | XLA fuses inside `jit` | yes | `donate_argnums` lets an input buffer hold the output, but the programmer must promise not to use it again ([docs](https://docs.jax.dev/en/latest/buffer_donation.html)); our `inout` is the checked form |
| MLX 0.33.0 | positional, lazy graph | when evaluated | evaluation decides; implicit evaluation on print or `item` | yes, device chosen per operation, arrays have no device ([docs](https://ml-explore.github.io/mlx/build/html/usage/unified_memory.html)) | data has no device, operations do. Reject implicit evaluation: cost becomes invisible |
| Triton 3.9.0 (2026-10-27) | blocks and masks in Python | mostly at JIT time, more checks were added in 3.9 | explicit | GPU only | block = unit of work. The 3.9 notes list more than 20 pull requests under miscompile fixes: a test oracle is a must |
| Mojo 1.3.0 (2026-12-17) | `TileTensor`: shape, stride and swizzle are a compile-time layout object | compile time through `comptime assert` and `where` | explicit | yes; on macOS it needs Xcode or the Command Line Tools 16+ ([requirements](https://mojolang.org/docs/requirements/)) | static and run-time dimensions mixed in one layout type ([blog, 2026-04-13](https://www.modular.com/blog/tiletensor-part-1-safer-more-efficient-gpu-kernels)) |
| Futhark 0.30.1 (2026-12-14) | combinators, size types `[n]f32` | **compile time**, run-time coercion `:>` where a size is unknown ([reference](https://futhark.readthedocs.io/en/latest/language-reference.html)) | compiler fusion, in-place updates through uniqueness types | yes (C, CUDA, HIP, OpenCL, experimental WebGPU) | size types with an explicit coercion; uniqueness = exclusive lend |
| Dex (research project) | index sets as types, `for i. x.i * y.i` | compile time | loop notation, fused | partly | index range follows from the type of the array |
| Halide 22.1.0 (2026-10-31) | pointful `f(x,y) = ...` plus a schedule | bounds inference | the algorithm has no storage or order, the schedule decides both ([site](https://halide-lang.org/)) | yes: CPU with SME2 streaming support, CUDA, Metal, Vulkan | **separate schedule that cannot change the result** |
| TACO (research code) | index notation `a(i) = B(i,j)*c(j)` plus a format per dimension ([site](http://tensor-compiler.org/)) | names must agree | generated loops, no temporaries | CPU, some CUDA | format of each dimension (dense, compressed) is a type parameter |
| einsum, einops 0.8.2 (2026-01-26) | strings `"b h (d k) -> b (h d) k"` | run time | per call | through the framework | splitting and joining axes in the pattern |
| einx, ICLR 2026 ([arXiv 2607.27987](https://arxiv.org/abs/2607.27987)) | one notation for all operations, brackets mark the axes that an operation consumes: `"a [b], [b] c -> a c"` | run time, loud | per call | through the framework | the consumed axis is visible |
| jaxtyping, [Pyrefly tensor shapes](https://pyrefly.org/en/docs/tensor-shapes/) (experimental) | `Float[Array, "b n d"]`, `Tensor[[B, C, H, W]]`, `(A + B) // 2` | jaxtyping at run time, Pyrefly statically | | annotations only | symbolic arithmetic in dimensions, inlay hints for tools |

### 5.2 Evidence about language models

- A prior analysis of 3,677 failed programs from eight models found that **77.34 % of execution failures were tensor shape mismatches** ([DeepGroundRepair, arXiv 2610.16897, October 2026](https://arxiv.org/abs/2610.16897)) [P]. Generated deep-learning code has more dimension errors than human code ([Deep-Bench, arXiv 2502.18726](https://arxiv.org/abs/2502.18726)) [P].
- No controlled comparison of named against positional axes for language models was found. The choice of names below rests on the failure statistics and on error quality, not on a direct experiment. It is a good first benchmark for our own agent tests.
- Named shapes are also better for proofs: a Lean formalisation of `einsum` and `expand` chose finite maps from names to sizes because it made the mechanisation simpler, and it verifies the rewrite rules for fusing `expand` and commuting it with `einsum` ([arXiv 2611.19505, 2026-11-14](https://arxiv.org/abs/2611.19505)) [P]. The fusion pass of the compiler can be built from exactly such proven rules.

### 5.3 Proposed notation

```
kernel attention[B, H, I, J, D](q: in [B,H,I,D]f16, k: in [B,H,J,D]f16, v: in [B,H,J,D]f16, o: out [B,H,I,D]f16) {
    let s[b,h,i,j] = sum[d](q[b,h,i,d] * k[b,h,j,d]) * rsqrt(D)     // a definition: no storage, no order
    let w[b,h,i,j] = softmax[j](s[b,h,i,j])
    o[b,h,i,d]     = sum[j](w[b,h,i,j] * v[b,h,j,d])                // a store into an output
}
```

1. **Pointful index notation.** One rule for all operations. The range of `d` follows from the arrays that it indexes. If the same index meets two different dimension names, it is a compile error, even when the sizes are equal at run time (`I` and `J` are both 2048 in self-attention, and mixing them up is a silent bug in every positional system).
2. **Dimensions are type parameters** with arithmetic: `[N, 2*D]`, `[N / 4]` with exact division. Unknown sizes enter once: `let x = raw as [N, 64]f16 else return err`. After that, everything is static.
3. **Split and join in the index**: `y[b, i, (h d)] = o[b, h, i, d]` is a pure view when the strides allow it; otherwise the compiler says that it needs a store.
4. **`let` never allocates.** If a definition is used twice, or an operation needs two passes over it (`softmax`), the compiler reports one error with two ready fixes: `store s in frame` or `recompute s`. This is the zero-allocation rule for tensors, and it is what makes fusion predictable instead of a hope.
5. **Reductions state their order.** `sum[d]` may reassociate; `sum.fixed[d]` uses one fixed tree on all devices and gives identical bits on CPU, Metal and CUDA. No other operation may change floating-point results.
6. **The schedule is separate** and can only change speed:

```
schedule attention on apple10 { tile i, j by 32; matmul s with unit; unpack k as i8 in group }
schedule attention on cpu     { parallel b, h; block i by 16, j by 64 with sme }
```

An agent can search schedules without risk, because a wrong schedule is slow or rejected, never incorrect. This is the property that Halide proved useful.

### 5.4 Fusion in numbers

`y = (2x + 3z) * m + 1` on 64 Mi floats, M4 Max GPU [M]: five dispatches with three temporaries (768 MiB) 7.21 ms, one fused kernel 2.30 ms, **3.13x**. Memory-bound chains always behave like this: the factor is the ratio of streams (12 reads and writes against 4).

### 5.5 One source, several targets

```
source -> typed kernel IR (structured control flow, named indices, access modes, tiles as opaque values)
            |-- interpreter with bounds, race and init checks      (reference result for every test)
            |-- ARM64 NEON loops, SME2 blocks                       (small sizes, no device)
            |-- MSL text                                            (Metal 4)
            |-- PTX text                                            (CUDA), checked by the PTX subset interpreter
            '-- SPIR-V words                                        (Vulkan, later)
```

Rules that keep the targets equal: no `f64` in a kernel unless the target is restricted to CUDA or CPU; `safe` math mode in Metal; denormals are declared as "may flush" because M4 GPUs flush f32 denormals; `fma` only where the source says `fma` or `sum` allows it; no recursion, no allocation, no function pointers; three-component vectors are always stored as 12 bytes (`packed_float3` in MSL, whose `float3` occupies 16) [B].

### 5.6 Quantised blocks, byte exact

Decoders written from the following rules were compared today with ggml's own reference functions on random blocks: 83,200 values, 0 differences [M]. Source: ggml master, fetched 2026-12-22 ([ggml-common.h](https://github.com/ggml-org/llama.cpp/blob/master/ggml/src/ggml-common.h), `ggml-quants.c`) [P].

| Type (GGUF id) | Elements | Bytes | Layout | Value of element j |
|---|---|---|---|---|
| Q4_0 (2) | 32 | 18 | `f16 d; u8 qs[16]` | low nibble of `qs[j]` for j < 16, high nibble of `qs[j-16]` otherwise; `(q - 8) * d` |
| Q8_0 (8) | 32 | 34 | `f16 d; i8 qs[32]` | `q * d` |
| Q4_K (12) | 256 | 144 | `f16 d; f16 dmin; u8 scales[12]; u8 qs[128]` | see below, 4.5 bits per weight |
| Q5_K (13) | 256 | 176 | `f16 d; f16 dmin; u8 scales[12]; u8 qh[32]; u8 qs[128]` | as Q4_K with a fifth bit |
| Q6_K (14) | 256 | 210 | `u8 ql[128]; u8 qh[64]; i8 scales[16]; f16 d` | 16 groups of 16, `(q - 32) * scale * d` |
| MXFP4 (39) | 32 | 17 | `u8 e; u8 qs[16]` | nibbles as in Q4_0; `E2M1(q) * 2^(e - 127)` |
| NVFP4 (40) | 64 | 36 | `u8 d[4]; u8 qs[32]` | 4 groups of 16; in group g: low nibble of `qs[8g + j]` for j < 8, then the high nibbles; `E2M1(q) * UE4M3(d[g])` |
| BF16 (30), F8_E4M3 (43) | 1 | 2, 1 | plain | |
| NF4 (bitsandbytes, not GGUF) | block of 64 by default | 32 + separate f32 scale | 4-bit index into a table | -1, -0.69619, -0.52507, -0.39492, -0.28444, -0.18477, -0.09105, 0, 0.07958, 0.16093, 0.24611, 0.33792, 0.44071, 0.56262, 0.72296, 1 |

```
// Q4_K: 8 groups of 32. s = scales, group g:
if g < 4 { sc = s[g] & 63;                              mn = s[g+4] & 63 }
else     { sc = (s[g+4] & 15) | (s[g-4] >> 6) << 4;     mn = (s[g+4] >> 4) | (s[g] >> 6) << 4 }
run = qs[(g/2)*32 .. +32];   q = (run[i] >> (g odd ? 4 : 0)) & 15          // i = 0..31
x   = d*sc*q - dmin*mn
// E2M1 = 0 .5 1 1.5 2 3 4 6 and the negatives (bit 3 = sign);  UE4M3(x): e = x>>3, m = x&7: e ? (1+m/8)*2^(e-7) : m*2^-9
```

- OCP MX 1.0 (September 2023): block of 32 for MXFP8, MXFP6, MXFP4 and MXINT8, one E8M0 scale (value 2^(e-127), 0xFF is NaN) ([specification](https://www.opencompute.org/documents/ocp-microscaling-formats-mx-v1-0-spec-final-pdf)) [P]. Triton changed its decoding of 0x00 and 0xFF to these rules only in 3.9 (October 2026).
- NVFP4 has a third factor, one f32 scale for the whole tensor ([Transformer Engine](https://nvidia.github.io/TransformerEngine/features/low_precision_training/nvfp4/nvfp4.html)) [P]. The GGUF block holds only the group scales; where a GGUF file keeps the tensor scale was not checked.
- CUDA Tile IR `mmaf_scaled` takes E4M3, E5M2 or E2M1 data with separate scale tiles, block 16 for E4M3 scales and 16 or 32 for E8M0; Blackwell (sm_100, sm_120) and later only ([operations](https://docs.nvidia.com/cuda/tile-ir/latest/)) [P].
- **Interleaved on disk, planar on the device.** GGUF puts the scale next to the data (18- or 17-byte blocks, 32-byte tensor alignment). Matrix units want planes: `MTLTensor` needs 128-byte aligned rows and a separate scale plane, `mmaf_scaled` separate scale tiles. So the type needs a layout parameter, `[N, M]q4_0` for a mapped file and `[N, M]mxfp4.planar` for the device, and one explicit `repack` at load time. A kernel for M4 can read the mapped GGUF file directly, because M4 has no matrix unit to feed.
- GGUF file: magic `GGUF`, u32 version 3, u64 tensor count, u64 metadata count, metadata, tensor table (name, rank, dimensions, type, offset), padding, data; `general.alignment` defaults to 32 ([specification](https://github.com/ggml-org/ggml/blob/master/docs/gguf.md)) [P]. Map the file and wrap the whole mapping as one arena: no copy.

## 6. Unified memory at language level

### 6.1 Four nouns

| Noun | Meaning | Rules |
|---|---|---|
| `arena` | owner of memory; class and size fixed at creation; freed as a whole | cannot be freed while a ticket on it is alive (checked statically) |
| view `[N, M]f32` | typed window into an arena: offset, shape, layout | borrowed from the arena; never contains a raw pointer |
| `kernel` | function over views with access modes, compiled for each target | pure except for its `out`, `inout` and `atomic` parameters |
| `ticket` | a point on the timeline of a queue; holds the lent views | **linear**: must be waited on or passed on, on every path |

```
let a = arena.new(256 MiB, class: shared, prefault: gpu)
let x = a.uninit([N]f32), y = a.uninit([N]f32)
fill(out x, 1.0); fill(out y, 2.0)

// structured form: all lends end at the closing brace
submit gpu {
    saxpy(2.0, x, inout y)
    let s = dot(x, y)                 // y was inout above, so the compiler puts one barrier here
}
print(y[0])

// open form: overlap CPU work with the kernel
let t = submit gpu async { saxpy(2.0, x, inout y) }
prepare_next(x)                       // allowed if it only reads x
y[0] = 1                              // error: `y` is lent to `t` until `wait t`; fix: move after line 14, or copy
wait t else err { return err }        // consumes t; y is ours again
```

### 6.2 Access modes

| Mode | CPU during the kernel | Contents at start | Contents after | Apple | CUDA, explicit copies | CUDA, managed or HMM |
|---|---|---|---|---|---|---|
| `in` | may read, may not write | defined | unchanged | nothing | copy to device if the host version is newer | prefetch, read-mostly |
| `inout` | no access | defined | defined | nothing | copy to device; copy back only what the CPU reads | prefetch |
| `out` | no access | **undefined**, reading is an error | every element written (checked) | nothing | no copy to device | discard + prefetch |
| `atomic` | no access | defined | defined | nothing | as `inout` | as `inout` |
| `group [n]T` | not visible | undefined | gone | threadgroup memory, 32 KB | `.shared`, 48 KB | same |

Why the CPU may read an `in` view everywhere: the runtime never uses managed memory on machines where that is forbidden (attribute 89 = 0), so the rule does not depend on the device.

A lend can cover a part of a view: `let (lo, hi) = y.split(k)` gives two views, `lo` goes to the kernel and `hi` stays with the CPU. On Apple any element boundary is safe (section 1.4); with explicit copies only the exact range is copied; with managed memory split at 2 MiB blocks, or the pages will move back and forth.

On Apple all modes cost nothing at run time. Their whole value is in the checks. On a discrete card the same program gets exactly the needed copies, because the compiler knows the direction and the size of each lend.

### 6.3 Disjoint writes and bounds: a small decision procedure

A kernel runs over a grid of indices `v1 .. vm`, each `0 <= vk < nk`. A write through the affine index `c0 + c1*v1 + ... + cm*vm` needs two facts:

1. **No two threads write the same element.** Drop terms with `nk = 1`, sort the rest by `|ck|`. The map is injective if each coefficient is larger than everything that the smaller terms can reach: `|ck| > sum(j < k) |cj| * (nj - 1)`. Proof: take two different index vectors with the same sum and the largest `k` where they differ; that term changes by at least `|ck|`, all smaller terms together by at most the sum above, which is less, so the totals cannot be equal. This covers rows, columns, tiles and interleaved layouts, and it is short enough for the proof checker of the language. The test is sufficient, not complete: on 20,000 random maps it accepted 9,878, none of them wrongly, and it rejected 3,492 maps that are injective for other reasons [M]; those need the `scatter` form.
2. **In bounds**: `c0 + sum min(ck, 0) * (nk - 1) >= 0` and `c0 + sum max(ck, 0) * (nk - 1) < len`, computed in 64 bits with overflow treated as a failure.

Constant sizes decide both at compile time. Symbolic sizes leave **one comparison per dispatch**, evaluated before the launch, not one per access. Evidence: 17 to 22 % overhead for naive checks, 0 to 2 % after hoisting (cuTile Rust).

Everything else has three forms:

- `c: out tile[64, 64]f16`: each group receives its own exclusive tile, clipped at the edges;
- `reduce` and `atomic`: a fixed set of operations;
- `scatter(idx)`: needs a value of type `unique [n]u32`, which is produced by constructors (permutation, exclusive prefix sum of counts) or by an explicit run-time check.

**Dynamic gather** `x[idx[i]]` is checked on the device: clamp the index, set a word in a status buffer, and turn the ticket into an error `index_out_of_range { kernel, group, index, len }`. It must never fault, because a CUDA fault ends the process and a Metal fault loses the command buffer.

### 6.4 Why the ticket is linear

A guard that can be forgotten is not enough. In Rust a leaked guard ends the borrow without running its destructor, which is why the first scoped-thread API had to be withdrawn before 1.0 [B]. A device write that is still running then races with safe code. With a linear ticket:

- leaving the scope with a live ticket is a compile error; on an error path the compiler inserts `wait`;
- arena reset or free needs that no ticket is alive;
- a cancelled task still waits for its tickets, because a kernel cannot be stopped on Metal or CUDA.

After a device error the `out` and `inout` views come back as *uninitialised*: the type forces the program to fill them again.

### 6.5 Synchronisation

One queue = one timeline of `u64` values; a ticket is `(queue, value)`.

| | signal from the device | wait on the CPU | wait on another queue |
|---|---|---|---|
| Metal 4 | `queue signalEvent:value:` | read `signaledValue`, then `waitUntilSignaledValue:timeoutMS:` | `queue waitForEvent:value:` |
| CUDA | `cuStreamWriteValue64` into pinned host memory (attribute 122), else `cuEventRecord` | read the word, then `cuStreamSynchronize` | `cuStreamWaitEvent` |
| Vulkan | timeline semaphore | `vkGetSemaphoreCounterValue`, then `vkWaitSemaphores` | semaphore wait |
| CPU workers | atomic store, release | acquire load, then park | acquire load |

- Spin about 20 us, then block (the cuTile runtime uses the same limit). On Metal 4 spinning saves about 20 to 30 us per round trip.
- Inside one `submit` block the compiler builds the dependency graph from the access modes and emits the minimal set of barriers. Independent kernels run concurrently at 0.28 us each instead of 1.04 us [M]. Hazard tracking of the driver is switched off (untracked resources), so nothing is paid twice.
- CPU and GPU atomics on the same word during a kernel are a capability, `device.coherent_atomics`, true only where the hardware has it (attribute 86: Grace, DGX Spark). It is false on Apple.

### 6.6 Placement: decided once, when the arena is created

```
caps = probe()                       // once per process, on a background thread

class shared:                        // CPU and GPU use it, never at the same time
    apple                            mmap (16 KiB pages) -> newBufferWithBytesNoCopy, shared, untracked, residency set
    cuda, attr 100 = 1               mmap; check the memory budget first
    cuda, integrated, Windows        VirtualAlloc2 2 MiB aligned + cuMemHostRegister, else cuMemHostAlloc
    cuda, discrete                   pair: pinned host arena + cuMemAlloc device arena, copies derived from the lends
    vulkan                           HOST_VISIBLE | DEVICE_LOCAL if the heap is large enough, else a pair
    no GPU                           mmap
class gpu:                           // weights, intermediates; the CPU cannot name the elements
    apple                            shared or private buffer    cuda  cuMemAlloc    vulkan  DEVICE_LOCAL
class staging:                       // ring for uploads and downloads
    cuda, vulkan                     pinned, write-combined for uploads;   apple: same as shared
class file(path):                    // read-only weights
    apple                            mmap of the file, wrapped without a copy
    cuda, attr 88 = 1                mmap of the file, then prefetch; else read into pinned memory and copy
```

- **Explicit copies are the default on discrete cards, not managed memory.** The compiler knows every lend exactly, so a bulk asynchronous copy is never worse than 30 to 45 us faults on 2 MiB blocks. Managed memory remains for one case: data larger than the device memory.
- The choice costs one branch per arena, nothing per access.
- `arena.explain()` reports the decision and the reason. The agent needs this more than a human does.

### 6.7 Data structures without pointers

CPU and GPU see the same byte at different addresses, on Apple and with copies on CUDA. A pointer inside shared data is therefore wrong on one side. Use `ref T`: a 32-bit offset in units of 16 bytes from the arena base (64 GiB range). The same tree, mesh or BVH then works on CPU, Metal, CUDA and in a file, needs no fix-up after `mmap`, and is half the size of 64-bit pointers. On the GPU the arena base is one value in the argument struct.

### 6.8 What the types guarantee, and what they do not

| Guaranteed at compile time or at launch | Not guaranteed |
|---|---|
| no CPU write to a view that a kernel reads, no CPU access to one that a kernel writes | termination of a kernel (watchdog: Metal aborts, CUDA `LAUNCH_TIMEOUT`) |
| no two threads of a dispatch write the same element, except through `atomic` and `reduce` | equal floating-point bits on different devices, except with `sum.fixed` |
| no out-of-bounds access, no fault of the device context | speed; the plan is visible, not promised |
| no read of undefined `out` or `group` memory | |
| no use after free of an arena, no lost wait | |
| the same struct layout on all targets | |
| equal dimension names and sizes | |

### 6.9 Comparison with existing designs

| Design | Who owns the data during a kernel | Weak point that we avoid |
|---|---|---|
| CUDA C++, managed memory | nobody, by convention | races with the CPU, invisible migration |
| Metal in Swift | nobody | same, plus forgotten residency |
| MLX, PyTorch | the framework | hidden evaluation and allocation |
| JAX donation | caller promises | unchecked promise |
| rustc offload, automatic interface | compiler | one host read between two kernels causes two transfers |
| rustc offload `Preload`, cuTile Rust | borrowed or moved handle | tied to one vendor or to LLVM; guards can leak in Rust |
| this design | the ticket, linear | needs linear types and size arithmetic in the language |

## 7. Order of work, tests, and the interface for the agent

### 7.1 Order

1. Kernel IR and interpreter with checks (bounds, races, initialisation). It is the reference for everything else.
2. CPU back end: NEON loops, SME2 blocks of section 4.2, signal-blocked compute threads.
3. Metal: `objc_msgSend` calls, arenas, timeline, MSL text. Measure against `metal_min.c`.
4. PTX text + PTX subset interpreter. No card needed.
5. Tensor notation, lazy definitions, fusion, schedules.
6. Quantised types, GGUF mapping, `matmul2d` for Apple10+, cooperative tiles.
7. SPIR-V, tested with lavapipe. Tile IR only if a Blackwell customer appears.

### 7.2 Test matrix

| Test | How | Needs a device |
|---|---|---|
| result equality | interpreter = CPU = Metal = PTX interpreter for random sizes, including 0, 1, tile - 1, tile, tile + 1 | Metal only |
| injectivity and bounds | generated index maps, compared with brute force for small grids | no |
| lend rules | programs that must not compile, with the expected error code and fix | no |
| signals | `SIGUSR1` at 1 kHz during SME work, results compared bit by bit | no |
| latency regression | round trip min and median, dispatches per second | Metal |
| speed claims | against Accelerate, MLX and Rust (`ndarray`, `candle`) with the same data | Metal |

### 7.3 Where "faster than Rust everywhere" does not hold, and why

- A single small operation on the GPU always loses to one CPU core: the round trip costs 32 to 120 us. The library must choose the unit by size (section 4.5).
- Accelerate and MLX call the same hardware. With `matmul2d` the kernel itself is Apple's; the gain comes from fusion, fewer round trips and no allocations, not from a faster multiply.
- The first run of a new kernel pays 45 to 70 ms for Apple's compiler. The cache removes it afterwards.

### 7.4 Calls that the MCP server should offer for this area

| Call | Returns |
|---|---|
| `gpu.caps()` | device, family, limits, attributes, placement table with reasons |
| `kernel.check(src)` | shapes, bounds, race and lend errors, each with code, span, both conflicting uses and a ready fix |
| `kernel.plan(name, sizes)` | dispatches, barriers, copies in bytes, temporaries (must be 0 unless stored), estimated time per target |
| `kernel.emit(name, target)` | MSL, PTX, assembly or IR text |
| `kernel.run(name, sizes, seed, targets)` | results of all targets, first difference with index and both values, times |
| `kernel.trace(name, thread)` | step-by-step registers from the interpreter |
| `kernel.bench(name, sizes)` | minimum, median, GPU time, clock state warning for short bursts |
| `schedule.search(name, budget)` | ranked schedules; results are equal by construction |
| `tensor.shape(expr)` | dimension names, sizes and constraints |

In code mode the agent should be able to combine them in one script, for example check, run on three targets, and return only the first difference. One resident process keeps the Metal device and the compiled kernels: 3 to 4 ms per new kernel instead of 45 to 70.

## 8. Not confirmed

- The absence of lost writes in shared cache lines (section 1.4) is a measurement, not a documented guarantee.
- The PTX samples passed my own interpreter and come partly from LLVM, but `ptxas` and a real card have not seen them. The interpreter follows my reading of the manual.
- `cuda_min.c` compiles; it has not run with a driver. The behaviour of `cuGetProcAddress_v2` with version 13000 on older drivers is not tested.
- The loss of the upper Z register bits after a signal is confirmed on one machine (M4 Max, macOS 27.3), by one independent project (M6, macOS 27.0) and by the public XNU source of macOS 26. There is no Apple statement, and other macOS versions were not tested.
- Whether the MTL4 serializer with `configuration = 3` fails by design or by a bug.
- The key of the OS pipeline cache was tested only with unsigned command-line programs of one user.
- M5 and M6 numbers come from third parties and one preprint. No M5 or M6 was available.
- The GPU clock ramp was reported for M6; on M4 Max only its effect (a wide spread between minimum and median) was seen.
- Far-fault cost on current discrete cards (H100, B200, RTX 50) was not found; 30 to 45 us are values for older cards.
- No study compares named and positional axes for language models directly.
- Whether every driver with attribute 122 allows `cuStreamWriteValue64` to memory from `cuMemHostAlloc`; the manual asks only for a device pointer that is not managed memory.
- The MSL `float3` size rule, the history of Rust scoped threads and the driver's PTX cache are from memory.
- The E cluster throughput of SME was not measured successfully here.
- Mojo's Metal path (own AIR writer or Apple's compiler) was not verified; the requirements page asks for Xcode or the Command Line Tools.

## 9. Main sources

Apple: [Metal feature set tables, 2026-10-23](https://developer.apple.com/metal/Metal-Feature-Set-Tables.pdf); [MSL 4.1, 2026-06-04](https://developer.apple.com/metal/Metal-Shading-Language-Specification.pdf); [Metal 4 core API](https://developer.apple.com/documentation/metal/understanding-the-metal-4-core-api); [no-copy buffers](https://developer.apple.com/documentation/metal/mtldevice/makebuffer%28bytesnocopy:length:options:deallocator:%29); [residency sets](https://developer.apple.com/documentation/metal/mtlresidencyset); [argument tables](https://developer.apple.com/documentation/metal/mtl4argumenttable); [pipeline serializer](https://developer.apple.com/documentation/metal/mtl4pipelinedatasetserializer); [M5 and MLX, November 2025](https://machinelearning.apple.com/research/exploring-llms-mlx-m5); SDK 27.3 headers; [XNU signal code](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/dev/arm/unix_signal.c).

NVIDIA: [PTX ISA 9.5, 2026-12-03](https://docs.nvidia.com/cuda/parallel-thread-execution/index.html); [CUDA 13.5 U1 release notes, 2026-12-09](https://docs.nvidia.com/cuda/cuda-toolkit-release-notes/index.html); [driver API types](https://docs.nvidia.com/cuda/cuda-driver-api/group__CUDA__TYPES.html), [modules](https://docs.nvidia.com/cuda/cuda-driver-api/group__CUDA__MODULE.html), [unified addressing](https://docs.nvidia.com/cuda/cuda-driver-api/group__CUDA__UNIFIED.html); [unified memory guide, 2026-10-31](https://docs.nvidia.com/cuda/cuda-programming-guide/04-special-topics/unified-memory.html); [RTX Spark guide, 2026-11-16](https://docs.nvidia.com/rtx-spark/rtx-spark-porting-guide/latest/uma/umacuda.html); [DGX Spark guide, 2026-11-16](https://docs.nvidia.com/dgx/dgx-spark-porting-guide/latest/porting/cuda.html); [Tile IR](https://docs.nvidia.com/cuda/tile-ir/latest/); [symbol names in nv-codec-headers](https://github.com/FFmpeg/nv-codec-headers/blob/master/include/ffnvcodec/dynlink_loader.h); [nvidia-cuda-nvcc wheel](https://pypi.org/project/nvidia-cuda-nvcc/).

Papers: [cuTile Rust, 2606.15991](https://arxiv.org/abs/2606.15991); [rustc offload, 2608.13759](https://arxiv.org/abs/2608.13759); [Echo, 2609.05635](https://arxiv.org/abs/2609.05635); [Rigel, 2606.12765](https://arxiv.org/abs/2606.12765); [M6 study, 2609.32237](https://arxiv.org/abs/2609.32237); [Hello SME, 2409.18779](https://arxiv.org/abs/2409.18779); [DeepGroundRepair, 2610.16897](https://arxiv.org/abs/2610.16897); [einsum with names in Lean, 2611.19505](https://arxiv.org/abs/2611.19505); [einx, 2607.27987](https://arxiv.org/abs/2607.27987); [Grace Hopper, 2407.07850](https://arxiv.org/abs/2407.07850); [MI300A, 2508.12743](https://arxiv.org/abs/2508.12743); [UVM driver, SC21](https://tallendev.github.io/assets/papers/sc21.pdf).

Arm: [AAPCS64 2026Q3, 2026-11-03](https://github.com/ARM-software/abi-aa/blob/main/aapcs64/aapcs64.rst); [Linux SME signal rules](https://github.com/torvalds/linux/blob/master/Documentation/arch/arm64/sme.rst); [Jena measurements](https://scalable.uni-jena.de/opt/sme/micro.html); [MTGEMM-A](https://github.com/tesch1/mtgemm-a).
