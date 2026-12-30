# Rush 2 ML / GPU / Kernel / Autodiff Benchmarks (Apple M4 Max)

- **Host:** Apple M4 Max, 128 GiB RAM, 16 cores, Darwin 27.4.0 arm64
- **Commit:** `9256c87` (+ uncommitted working tree changes)
- **Date:** 2026-12-29
- **Capabilities:** `sme=true bf16=true i8mm=true amx=true mps=true`
- **Build command (AOT):** `./build/rush build bench/ml_bench.rush -o build/ml_bench`
- **Official suite command:** `cd bench && ../build/rush --allow fs.read --allow fs.write --allow proc --allow env run.rush --impl rust,v2 matmul_f32 matmul_f64 matvec_f32 softmax dot_f32 dot_f64 saxpy` *(host load 15–16 during `run.rush`)*

---

## 0. Official `bench/run.rush`: Rust vs Rush 2

### Detail Table

| workload | program | runs | user ms | med ms | wall ms | instr M | med M | cycles M | med M | IPC | peak MB | / rust | winner |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| dot_f64 | rust | 2 | 90.0 | 90.0 | 90.0 | 345.8 | 346.7 | 270.2 | 270.5 | 1.28 | 1.4 | 1.00 | |
| dot_f64 | rust best | 6 | 20.0 | 20.0 | 20.0 | 165.7 | 165.9 | 63.8 | 64.7 | 2.60 | 1.4 | 0.22 | |
| **dot_f64** | **v2** | 6 | **0.0** | **0.0** | **0.0** | **42.8** | **42.9** | **24.9** | **25.0** | 1.72 | 1.5 | **0.08** | **Rush 2** |
| dot_f64 | v2 naive | 9 | 140.0 | 140.0 | 140.0 | 736.2 | 736.4 | 413.6 | 414.3 | 1.78 | 1.9 | 1.54 | |
| dot_f32 | rust | 1 | 110.0 | 110.0 | 120.0 | 373.8 | 373.8 | 330.5 | 330.5 | 1.13 | 1.4 | 1.00 | |
| dot_f32 | rust best | 9 | 10.0 | 10.0 | 10.0 | 110.6 | 110.7 | 32.0 | 32.7 | 3.45 | 1.4 | 0.08 | |
| **dot_f32** | **v2** | 9 | **0.0** | **0.0** | **10.0** | **37.1** | **37.2** | **29.4** | **30.0** | 1.26 | 1.5 | **0.08** | **Rush 2** |
| saxpy | rust | 9 | 60.0 | 60.0 | 60.0 | 1018.6 | 1018.7 | 190.1 | 190.6 | 5.36 | 1.4 | 1.00 | |
| **saxpy** | **v2** | 8 | **40.0** | **40.0** | **40.0** | **160.3** | **160.4** | **120.6** | **122.9** | 1.33 | 1.5 | **0.62** | **Rush 2** |
| matmul_f32 | rust | 9 | 60.0 | 60.0 | 60.0 | 816.5 | 816.6 | 196.8 | 197.6 | 4.15 | 2.0 | 1.00 | |
| matmul_f32 | rust best | 9 | 10.0 | 10.0 | 20.0 | 352.3 | 352.4 | 58.8 | 59.3 | 5.99 | 2.0 | 0.28 | |
| **matmul_f32** | **v2** | 9 | **0.0** | **0.0** | **0.0** | **24.1** | **24.2** | **9.2** | **9.7** | 2.62 | 2.8 | **0.02** | **Rush 2** |
| matmul_f64 | rust | 9 | 70.0 | 70.0 | 70.0 | 879.4 | 879.5 | 213.6 | 214.7 | 4.12 | 2.8 | 1.00 | |
| matmul_f64 | rust best | 9 | 20.0 | 20.0 | 20.0 | 482.5 | 482.7 | 73.9 | 75.1 | 6.53 | 2.8 | 0.33 | |
| **matmul_f64** | **v2** | 9 | **0.0** | **0.0** | **0.0** | **31.0** | **31.2** | **13.5** | **14.0** | 2.31 | 4.7 | **0.04** | **Rush 2** |
| matmul_f64 | v2 naive | 9 | 0.0 | 0.0 | 0.0 | 31.5 | 31.7 | 13.7 | 14.3 | 2.30 | 3.7 | 0.04 | |
| matvec_f32 | rust | 9 | 90.0 | 90.0 | 90.0 | 459.0 | 459.2 | 275.7 | 277.1 | 1.66 | 2.3 | 1.00 | |
| matvec_f32 | rust best | 9 | 10.0 | 10.0 | 10.0 | 157.0 | 157.1 | 46.0 | 46.4 | 3.42 | 2.3 | 0.15 | |
| **matvec_f32** | **v2** | 9 | **0.0** | **0.0** | **0.0** | **27.2** | **27.2** | **15.1** | **16.0** | 1.80 | 3.4 | **0.04** | **Rush 2** |
| matvec_f32 | v2 naive | 9 | 10.0 | 10.0 | 10.0 | 190.8 | 190.9 | 52.0 | 52.5 | 3.67 | 2.4 | 0.17 | |
| softmax | rust | 5 | 60.0 | 60.0 | 60.0 | 1490.3 | 1490.7 | 186.8 | 187.2 | 7.98 | 1.3 | 1.00 | |
| softmax | rust best | 5 | 30.0 | 30.0 | 30.0 | 360.1 | 360.3 | 92.0 | 92.6 | 3.91 | 1.3 | 0.48 | |
| **softmax** | **v2** | 5 | **20.0** | **20.0** | **20.0** | **271.0** | **271.3** | **65.5** | **65.8** | 4.14 | 1.5 | **0.33** | **Rush 2** |
| softmax | v2 naive | 9 | 150.0 | 150.0 | 150.0 | 2090.2 | 2090.4 | 435.5 | 436.3 | 4.80 | 1.6 | 2.37 | |

### Summary Table

| workload | v2/rust | v2*/rust* | winner | winner* | reason |
| --- | ---: | ---: | --- | --- | --- |
| dot_f64 | 0.08 | 0.34 | **Rush 2 (13.20x)** | **Rush 2 (2.94x)** | |
| dot_f32 | 0.08 | 0.90 | **Rush 2 (13.22x)** | **Rush 2 (1.11x)** | |
| saxpy | 0.62 | 0.62 | **Rush 2 (1.60x)** | **Rush 2 (1.60x)** | |
| matmul_f32 | 0.02 | 0.08 | **Rush 2 (43.20x)** | **Rush 2 (12.17x)** | |
| matmul_f64 | 0.04 | 0.13 | **Rush 2 (23.96x)** | **Rush 2 (7.94x)** | |
| matvec_f32 | 0.04 | 0.25 | **Rush 2 (26.05x)** | **Rush 2 (3.97x)** | |
| softmax | 0.33 | 0.70 | **Rush 2 (3.00x)** | **Rush 2 (1.44x)** | |
| **mean of arrays** | **0.15** | **0.58** | **Rush 2 (6.54x)** | **Rush 2 (1.74x)** | |
| **mean of algorithms** | **0.06** | **0.21** | **Rush 2 (16.86x)** | **Rush 2 (4.85x)** | |
| **mean of all** | **0.09** | **0.32** | **Rush 2 (11.23x)** | **Rush 2 (3.12x)** | |

---

## 1. GEMM f32 (`bench/ml_bench.rush`)

| N | Backend | median (ms) | min (ms) | GF/s (med) | vs scalar | winner |
| ---: | --- | ---: | ---: | ---: | ---: | --- |
| 256 | scalar 3-loop | 23.222 | — | 1.4 | 1.0× | |
| 256 | **`index_gemm_f32` (SME)** | **0.108** | **0.108** | **310.0** | **214.5×** | **WIN (1.07x vs Tensor.matmul(SME))** |
| 256 | `Tensor.matmul` (SME) | 0.116 | 0.116 | 288.7 | 199.8× | |
| 256 | AMX `cblas_sgemm` | 0.127 | 0.118 | 263.4 | 182.3× | |
| 256 | Metal MPS f32 | 0.961 | 0.875 | 34.9 | — | |
| 256 | Metal MPS f16 | 0.864 | 0.543 | 38.8 | — | |
| 256 | Metal `simdgroup` f32 | 0.850 | 0.483 | 39.5 | — | |
| 256 | Metal `simdgroup` f16 | 0.416 | 0.361 | 80.6 | — | |
| 512 | `index_gemm_f32` (SME) | 0.315 | 0.312 | 852.1 | — | |
| 512 | `Tensor.matmul` (SME) | 0.331 | 0.330 | 810.9 | — | |
| 512 | **AMX `cblas_sgemm`** | **0.230** | **0.210** | **1166.3** | — | **WIN (1.37x vs index_gemm_f32(SME))** |
| 512 | Metal MPS f32 | 1.431 | 1.116 | 187.6 | — | |
| 512 | Metal MPS f16 | 1.083 | 0.854 | 247.9 | — | |
| 512 | Metal `simdgroup` f32 | 1.528 | 1.327 | 175.6 | — | |
| 512 | Metal `simdgroup` f16 | 1.028 | 0.948 | 261.1 | — | |
| 1024 | `index_gemm_f32` (SME) | 3.070 | 2.542 | 699.6 | — | |
| 1024 | `Tensor.matmul` (SME) | 2.667 | 2.590 | 805.2 | — | |
| 1024 | **AMX `cblas_sgemm`** | **2.329** | **1.427** | **922.2** | — | **tie (AMX / Metal MPS f16, 1.00x)** |
| 1024 | Metal MPS f32 | 3.403 | 3.182 | 631.0 | — | |
| 1024 | **Metal MPS f16** | **2.332** | 2.094 | **921.0** | — | **tie (AMX / Metal MPS f16, 1.00x)** |
| 1024 | Metal `simdgroup` f32 | 5.184 | 3.266 | 414.3 | — | |
| 1024 | Metal `simdgroup` f16 | 3.051 | 3.028 | 703.8 | — | |
| 2048 | `index_gemm_f32` (SME) | 29.983 | 21.452 | 573.0 | — | |
| 2048 | `Tensor.matmul` (SME) | 37.255 | 34.147 | 461.1 | — | |
| 2048 | AMX `cblas_sgemm` | 14.052 | 13.142 | 1222.6 | — | |
| 2048 | Metal MPS f32 | 15.203 | 12.241 | 1130.0 | — | |
| 2048 | **Metal MPS f16** | **8.942** | **8.764** | **1921.3** | — | **WIN (1.57x vs AMX cblas_sgemm)** |

---

## 2. GEMM f64

| N | Backend | median (ms) | min (ms) | GF/s (med) | vs scalar | winner |
| ---: | --- | ---: | ---: | ---: | ---: | --- |
| 256 | scalar 3-loop f64 | 24.917 | — | 1.3 | 1.0× | |
| 256 | **`index_gemm_f64` (SME)** | **0.149** | **0.149** | **225.4** | **167.4×** | **WIN (167.37x vs scalar_3loop_f64)** |
| 512 | `index_gemm_f64` (SME) | 1.219 | 1.209 | 220.1 | — | — |

---

## 3. Transposed GEMM (NT) & GEMV f32

| Op | N | Backend | median (ms) | GF/s | GB/s | vs scalar | winner |
| --- | ---: | --- | ---: | ---: | ---: | ---: | --- |
| GEMM NT | 256 | `index_f32_t` | 0.136 | 247.1 | — | — | — |
| GEMM NT | 512 | `index_f32_t` | 0.422 | 635.7 | — | — | — |
| GEMV f32 | 512 | scalar f32 | 0.030 | 17.3 | 34.7 | 1.0× | |
| GEMV f32 | 512 | **`index_gemv_f32`** | **0.006** | **87.4** | **175.4** | **5.1×** | **WIN (1.11x vs Tensor.matvec)** |
| GEMV f32 | 512 | `Tensor.matvec` | 0.007 | 78.6 | 157.9 | 4.5× | |
| GEMV f32 | 2048 | scalar f32 | 0.481 | 17.4 | 34.9 | 1.0× | |
| GEMV f32 | 2048 | **`index_gemv_f32`** | **0.154** | **54.3** | **108.7** | **3.1×** | **WIN (1.11x vs Tensor.matvec)** |
| GEMV f32 | 2048 | `Tensor.matvec` | 0.172 | 48.8 | 97.6 | 2.8× | |
| GEMV f32 | 4096 | **`index_gemv_f32`** | **0.815** | **41.2** | **82.4** | — | **tie (index_gemv_f32 / Tensor.matvec, 1.00x)** |
| GEMV f32 | 4096 | **`Tensor.matvec`** | **0.816** | 41.1 | 82.2 | — | **tie (index_gemv_f32 / Tensor.matvec, 1.00x)** |

---

## 4. Quantized LLM Linear Projections (`4096 × 4096`)

| Op | Kind | Size (MiB) | median (ms) | GF/s | eff. GB/s | winner |
| --- | --- | ---: | ---: | ---: | ---: | --- |
| `Weight.matvec` | `f32` | 64.0 | 0.810 | 41.4 | 82.9 | |
| `Weight.matvec` | `f16` | 32.0 | 0.968 | 34.7 | 34.7 | |
| `Weight.matvec` | `bf16` | 32.0 | 0.943 | 35.6 | 35.6 | |
| `Weight.matvec` | `q8_0` | 17.0 | 0.634 | 52.9 | 28.1 | |
| `Weight.matvec` | **`q4_0`** | **9.0** | **0.492** | **68.3** | 19.2 | **WIN (1.06x vs q4_k)** |
| `Weight.matvec` | `q4_k` | 9.0 | 0.521 | 64.4 | 18.1 | |
| `Weight.matvec` | `q6_k` | 13.1 | 0.815 | 41.2 | 16.9 | |
| `Weight.products` | `f32` (`batch=8`) | 64.0 | 6.569 | 40.9 | — | — |

---

## 5. FlashAttention-2 (`H = 8, D = 64`, causal)

| T | Backend | median (ms) | GF/s | vs naive | winner |
| ---: | --- | ---: | ---: | ---: | --- |
| 64 | **naive `nn.attention`** | **0.335** | **12.5** | 1.0× | **WIN (1.08x vs flash_attn (auto))** |
| 64 | `flash_attention_cpu` (tiled) | 0.647 | 6.5 | — | |
| 64 | `flash_attention` (auto) | 0.362 | 11.6 | 0.9× | |
| 64 | `flash_attention` (Metal) | 3.649 | 1.1 | 0.1× | |
| 256 | naive `nn.attention` | 4.206 | 16.0 | 1.0× | |
| 256 | `flash_attention_cpu` (tiled) | 13.255 | 5.1 | — | |
| 256 | `flash_attention` (auto) | 4.852 | 13.8 | 0.9× | |
| 256 | **`flash_attention` (Metal)** | **3.534** | **19.0** | **1.2×** | **WIN (1.19x vs naive nn.attention)** |
| 512 | naive `nn.attention` | 17.930 | 15.0 | 1.0× | |
| 512 | `flash_attention_cpu` (tiled) | 52.426 | 5.1 | — | |
| 512 | **`flash_attention` (auto)** | **6.136** | **43.8** | **2.9×** | **tie (auto / Metal, 1.02x)** |
| 512 | **`flash_attention` (Metal)** | **6.237** | **43.0** | **2.9×** | **tie (auto / Metal, 1.02x)** |
| 1024 | **`flash_attention` (auto)** | **18.837** | **57.0** | — | **WIN (1.22x vs flash_attn (Metal))** |
| 1024 | `flash_attention` (Metal) | 22.998 | 46.7 | — | |

---

## 6. GPU Workgroup Shared Memory (Metal `threadgroup`)

| N | median (ms) | min (ms) | eff. GB/s (med) |
| ---: | ---: | ---: | ---: |
| 65,536 | 0.147 | 0.131 | 3.6 |
| 1,048,576 | 0.319 | 0.219 | 26.3 |

`gpu.stats`: `launches=20`, `rounds=9175040`, `busy=770.366us` (~38.5 µs GPU execution time per launch).

---

## 7. Autodiff & Mixed-Precision Training

### 7A. 2-layer MLP (`[64, 128] → [128, 128] → [128, 32]`, fwd+bwd)

| Precision | median (ms/step) | winner |
| --- | ---: | --- |
| `F32` | 0.582 | |
| `F16` | 0.614 | |
| **`BF16`** | **0.406** | **WIN (1.43x vs F32)** |
| `FP8E4M3` | 0.696 | |

### 7B. Newly unlocked autodiff constructs (`8×8`, `nn.value_and_grad`)

| Construct | median (µs/step) | winner |
| --- | ---: | --- |
| **`comparisons`** (`if x.sum() > 0`) | **0.3** | **WIN (2.00x vs generic_Linear)** |
| `generic_Linear` (`Linear<8, 8>`) | 0.7 | |
| `single_element` (`a[0,0]*a[1,1] - ...`) | 0.8 | |
| `no_twin+FD` (`max/clamp/pow/erf/sinh`) | 1.3 | |
| `mut_tensor` (`scale_first(mut t)`) | 1.4 | |
| `scalar_tensor` (`a * a.sum()`) | 1.5 | |
| `index_notation` (elementwise + matmul + mean) | 1.8 | |

---

## 8. `bench/ml_bench.rush` — Summary (Fastest Backend in Rush 2)

| benchmark | fastest backend | best time | throughput | vs runner-up |
| --- | --- | ---: | ---: | --- |
| GEMM f32 n=256 | `index_gemm_f32(SME)` | 0.108 ms | 310.0 GF/s | 1.07x vs Tensor.matmul(SME) |
| GEMM f32 n=512 | `AMX cblas_sgemm` | 0.230 ms | 1166.3 GF/s | 1.37x vs index_gemm_f32(SME) |
| GEMM f32 n=1024 | `tie (AMX cblas_sgemm / Metal MPS f16)` | 2.329 ms | 922.2 GF/s | 1.00x |
| GEMM f32 n=2048 | `Metal MPS f16` | 8.942 ms | 1921.3 GF/s | 1.57x vs AMX cblas_sgemm |
| GEMM f64 n=256 | `index_gemm_f64(SME)` | 0.149 ms | 225.4 GF/s | 167.37x vs scalar_3loop_f64 |
| GEMV f32 n=512 | `index_gemv_f32` | 0.006 ms | 175.4 GB/s | 1.11x vs Tensor.matvec |
| GEMV f32 n=2048 | `index_gemv_f32` | 0.154 ms | 108.7 GB/s | 1.11x vs Tensor.matvec |
| GEMV f32 n=4096 | `tie (index_gemv_f32 / Tensor.matvec)` | 0.815 ms | 82.4 GB/s | 1.00x |
| Weight.matvec 4096x4096 | `q4_0` | 0.492 ms | 68.3 GF/s | 1.06x vs q4_k |
| FlashAttention-2 T=64 | `naive nn.attention` | 0.335 ms | 12.5 GF/s | 1.08x vs flash_attn (auto) |
| FlashAttention-2 T=256 | `flash_attn (Metal)` | 3.534 ms | 19.0 GF/s | 1.19x vs naive nn.attention |
| FlashAttention-2 T=512 | `tie (flash_attn (auto) / flash_attn (Metal))` | 6.136 ms | 43.8 GF/s | 1.02x |
| FlashAttention-2 T=1024 | `flash_attn (auto)` | 18.837 ms | 57.0 GF/s | 1.22x vs flash_attn (Metal) |
| MLP fwd+bwd (64x128) | `BF16` | 0.406 ms | - | 1.43x vs F32 |
| AD 8x8 constructs | `comparisons` | 0.3 us | - | 2.00x vs generic_Linear |
