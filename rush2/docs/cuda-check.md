# Checking the CUDA side on a real card

The original kernel corpus agrees on one real card (section 1). The six experimental Tensor Core entries have separate checks (section 3). The launcher has run on ARM64 Linux with a simulated driver. Execution on an NVIDIA card is still outstanding. If you have a card of NVIDIA from 2020 or later (sm_80) with driver 525 or later, you can add to that.

## 1. The kernels: any machine, Linux or Windows

Copy two files into one folder: `tests/gpu/card/check.rush` and `tests/gpu/card/cases.xz` (1.1 MB). With a `rush` for the machine,
`rush --allow fs.read --allow fs.write --allow proc --allow env check.rush cases.xz` does everything by itself (it needs `cc` and `xz`).
Without one, the part of `check.rush` that talks to the driver can be taken out and compiled alone; that
needs a C compiler and `xz`, no toolkit of NVIDIA.

Linux:

    xz -dk cases.xz
    sed -n '/^const HELPER_C/,/^"""$/p' check.rush | sed '1d;$d' >check.c
    cc -O2 check.c -o check -ldl
    ./check cases

Windows, in PowerShell, with the `xz` that comes with Git and clang from LLVM:

    & "$env:ProgramFiles\Git\mingw64\bin\xz.exe" -dk cases.xz
    ((Get-Content -Raw check.rush) -split '"""')[1] | Set-Content check.c
    & "$env:ProgramFiles\LLVM\bin\clang.exe" -O2 check.c -o check.exe
    .\check.exe cases

It gives 289 launches to the driver, each whole and in two parts, and compares every byte with the expected memory. A line `DIFFERENT` tells of every
launch that is wrong. The line with `#` counts: launches done (578 is all), as expected, with other bits of NaN (no mistake), different. When it ends with
status 3, the driver failed and the process could not go on: `check cases "" N` continues, N is the first number behind the last `#`. `check cases WORD`
repeats the cases whose name contains the word. **Send back all of its output**, also when nothing differs.

Results so far:

| card | driver | system | done | as expected | other NaN | different |
| --- | --- | --- | --- | --- | --- | --- |
| GeForce RTX 5090 (sm_120) | 13050 | Windows x86-64 | 578 | 524 | 54 | 0 |

**At the limit 2^-126**, the smallest normal number, the manual leaves open what `.ftz` does with a result a hair below. The last line of the output tells.
The RTX 5090 rounds to 24 bits first and flushes then: 2^-126 (1 - 2^-24), which has 24 bits, becomes zero; 2^-126 (1 - 2^-26) becomes 2^-126, in `mul` and
in `fma`. `tests/gpu/ptxi` gives zero for both, like the processors of ARM, which flush before they round. So here a card and an ARM processor can differ.

## 2. The launcher in programs: ARM64 Linux with a card (Grace, DGX Spark, Jetson)

`runtime/arm64/cuda.S` runs only there; the separate x86-64 launcher in `runtime/x64/cuda.S` does not qualify this path. You need the repository and a `rush` built for ARM64 Linux.

    for p in matmul spheres functions stencil own tree totals loss picture; do echo "$p: $(rush tests/gpu/rush/$p.rush 2>&1 | tail -1)"; done

Each program compares the GPU with the processor by itself. Right is `0 wrong, N launches` with N of at least 1; without launches the GPU was not used. These
three have to end with status 101 and the text behind them: `index` (index 700 is outside 0..8), `total_fails` (index 140002), `total_overflow` (addition overflows).
**Send back** the output of all twelve, `nvidia-smi`, and `uname -a`. When a program stops with "the GPU stopped a kernel", its message has the number
of the driver's error; that number matters most.

## 3. Experimental Tensor Core entries

From `rush2`, after `make rush`, run `make -f tests/p1.mk tc-assemble` with
`ptxas` on PATH (or set `PTXAS`). For a separate Linux host, run
`make -f tests/p1.mk tc-emit` and transfer the six files in `build/tc/`.
Assemble each with `ptxas -arch=sm_80 NAME.ptx -o NAME.cubin`, using
`-arch=sm_89` for `mma_fp8`. Keep the raw compiler output unchanged.

On 2026-12-29 NVIDIA ptxas 12.9.86 on Linux arm64 produced six CUDA ELF
objects from the macOS arm64 compiler output. The original CLI emitted
literal backslash-n sequences. After fixing line endings, ptxas rejected
FP8 with PTX 8.0. The emitter now uses 8.4 for FP8 and 8.0 for the other five.
The historical 578 launches above do not cover these entries.

### Launch contract

Use one 32-thread warp per block, `blockDim=(32,1,1)`. The static shared
arrays require no dynamic shared memory. Pass dense row-major buffers and
positive dimensions with all element counts and padded dimensions fitting
in u32. Use a valid grid for the device. Outputs must be disjoint from
inputs. The six entries use their own parameter lists, separate from the
general Rush launcher ABI.

| Entry | Inputs | Outputs | Grid (ceil divisions) |
|---|---|---|---|
| mma_f16, mma_bf16, mma_tf32, mma_fp8 | A[M,K], B[K,N] | C[M,N] f32 | (N/8, M/16, 1) |
| wmma_f16 | A[M,K], B[K,N] | C[M,N] f32 | (N/16, M/16, 1) |
| flash_attn_f16 | Q,K,V[T,H,D] f16 | O[T,H,D], LSE[T,H] f32 | (D/2, T/16, H) |

GEMM takes A, B, C pointers followed by M, N, K. The result overwrites C,
including zeros when K is zero. TF32 reads f32 and converts before MMA.
FP8 reads E4M3 bytes. Each reduction step fills both operands, transposes B
in shared memory and zero-pads edges. The register layout follows the
[NVIDIA PTX fragment tables](https://docs.nvidia.com/cuda/parallel-thread-execution/#matrix-fragments-for-mma-m16n8k32).
WMMA stores into a shared tile before the bounds-checked scatter.

Attention takes Q, K, V, O, LSE pointers, then T, H, D, scale (f32), causal
(u32, nonzero masks the future). Each pair of lanes handles one query and
two output channels. It streams key tiles, rescales the running maximum,
denominator and weighted V sum, then writes normalized output. Only channel
zero writes the natural-log normalizer. This version recomputes QK for each
pair of output channels. Throughput on a GPU has not been measured.

### Offline verification

`make -f tests/p1.mk tc-model` uses Python 3.9+ with only the standard
library. It interprets the emitted instructions in lockstep and models
matrix collectives, including the per-lane MMA register mapping. It checks
global input bounds, shared addresses, missing and duplicate output writes
and all output values against independent dense reference loops. It does
not simulate scheduling, hardware approximation error or numerical extremes.

On 2026-12-29 all 26 cases passed. The five GEMMs each covered (M,N,K)
of (1,1,1), (16,16,32), (17,19,65), (3,7,0) with zero error for the
exactly representable test data. Full and causal attention each covered
(T,H,D) of (1,1,1), (17,2,3), (3,1,17). Maximum absolute errors across O
and LSE were 2.062e-7 and 2.644e-7 respectively (limit 2e-5). A mutation
that advanced FP16 by 32 instead of 16 failed with error 4.953125.

Run the existing launcher and PTX suites separately from the six entries.

```sh
FULL=1 ./build/rush --allow fs.read --allow fs.write --allow proc --allow env tests/cuda.rush
./build/rush --allow fs.read --allow fs.write --allow proc --allow env tests/ptx.rush
```

Both suites passed on macOS arm64 with the simulated driver, including
nine programs in three configurations, three expected failures and the
578-launch corpus (524 exact, 54 alternative NaN payloads, zero different).
The validator agreed on all 184 texts. The test compiler now uses the same
driver source list as the normal build via `tools/make.rush custom --driver`.

### Linux ARM64 launcher with a simulated driver

On 2026-12-29 the clean macOS build cross-compiled all twelve programs
from section 2 with `build/rush build tests/gpu/rush/NAME.rush --target linux-arm64 -o build/NAME`.
The resulting ELF binaries ran inside a Linux aarch64 container with
glibc 2.36. The regular Linux launcher found a test library by its normal
SONAME. The `RUSH_CUDA_LIBRARY` override is specific to the RT_CUDA test build.

In a disposable Linux ARM64 container with the binaries and test sources,
run from the copied rush2 directory. Scope the library path to this test.

```sh
set -eu
mkdir -p build/fake
cc -std=gnu2x -O3 -Wl,-z,defs -shared -fPIC -fvisibility=hidden \
  tests/gpu/fakecuda/fakecuda.c tests/gpu/ptxi/ptxi_load.c \
  tests/gpu/ptxi/ptxi_run.c -o build/fake/libcuda.so.1 -lm -pthread
export LD_LIBRARY_PATH="$PWD/build/fake" FAKECUDA=world=linux RUSH_MEMORY_MB=700
for p in matmul spheres functions stencil own tree totals loss picture; do
  timeout 480 "build/$p" >"build/$p.log" 2>&1
  grep -E '^0 wrong, [1-9][0-9]* launches$' "build/$p.log"
done
for p in index total_fails total_overflow; do
  code=0
  timeout 480 "build/$p" >"build/$p.log" 2>&1 || code=$?
  test "$code" = 101
done
grep -F 'index 700 is outside 0..8' build/index.log
grep -F 'index 140002' build/total_fails.log
grep -F 'addition overflows' build/total_overflow.log
```

All nine positive programs reported zero mismatches (439 launches in total)
and all three negative cases matched. The first run of `picture` exceeded
90 seconds. It passed unchanged with a longer timeout and the simulated
driver compiled at -O3 instead of -O1. These runs exercise the general
launcher. The six custom Tensor Core entries use the separate model above.

For hardware acceptance, record GPU, compute capability, OS, driver and
library versions. Compare all output elements with a CPU reference on
nonuniform inputs, multiple K tiles, and full and causal attention. Record
maximum error and guard-region integrity per entry. Report skips explicitly.

### Library bindings

On macOS arm64, `make -f tests/p1.mk ml-mock` runs the numerical mocks and
requires all three success messages. This passed for cuBLAS GEMM, cuDNN
convolutions/softmax/ReLU and NCCL collectives. The same three branches
passed in the Linux ARM64 container with the cross-compiled `hw_accel.rush`
and a shared library built from `tests/gpu/fakecuda/fake_ml_libs.c`.
The reported mock versions
90300 and 22304 are fixture values. Do not run that fixture as a live
multi-rank test. It initializes only rank zero of two and assumes host
buffers. Real validation needs device buffers and two cooperating NCCL
ranks using the same unique ID, with each rank checking its results.
