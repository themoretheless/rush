# x86-64 kernel checks · 2026-12-29

Run from `rush2` after building the compiler.

1. `./build/rush --allow fs.read --allow fs.write --allow proc --allow env tests/x64/avx512_encoders.rush` compared 105 instruction encodings against clang. All matched.
2. `python3 tests/x64/avx512_model.py` builds the actual ELF assembly with clang and links it with the standalone C test. It requires ld.lld or rust-lld and the optional bochscpu-python 0.4.0 package. Tested on Apple M4 Max using Python 3.9.6. Each run uses a fresh Bochs session.
3. For physical Linux x86-64, run the commands below on a CPU with AVX2 and FMA. Record the CPU, OS, XCR0, runtime feature mask and exit code. Check an AVX-512F host and an AVX2-only host. Native BF16 needs an AVX512_BF16 CPU.

```sh
clang -O2 -ffp-contract=off -fno-vectorize -fno-slp-vectorize -no-pie -Wl,-z,noexecstack \
  tests/x64/avx512_kernels.c runtime/x64/kernels_avx512.S runtime/x64/product.S \
  -o build/avx512_kernels
./build/avx512_kernels
```

| Emulated XCR0 | Runtime mask | Path | Exit |
|---|---|---|---|
| 0x07 | 0x03 | AVX2 + FMA | 0 |
| 0xe7 | 0x3f | AVX-512F, BW, DQ and VL | 0 |

An additional Linux amd64 container under translation passed with mask 0x03.
The model executes the same linked image with both register configurations.
The test checks dot and GEMV for lengths 0 through 97 and GEMM for six
shapes, including partial rows, partial columns, nontrivial strides, beta
0/1, all transpose combinations, and unchanged padding. It also calls the
runtime product entry points. Bochs did not advertise AVX512_BF16, so the
BF16 dot product used its scalar path both times.

The 6×32 f32 kernel used to add C after all products. With beta=1,
C=1 and products 2²⁴ and −2²⁴, the AVX-512 path returned 1 and the AVX2
path returned 0. The ordered FMA contract in `runtime/x64/product.S`
requires 0. Loading C into the accumulators before the first product
fixed the regression. Both emulated paths pass. Physical CPU performance
and hardware execution remain unverified.
