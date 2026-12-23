// Matrix times vector next to Accelerate, cycles per element of the matrix (one thread).
#include "bench.h"
#include <Accelerate/Accelerate.h>
void rk_gemv_f32(long, long, const float *, long, const float *, float *); void rk_gemv_f32_neon(long, long, const float *, long, const float *, float *);
void rk_gemv_f64(long, long, const double *, long, const double *, double *); void rk_gemv_f64_neon(long, long, const double *, long, const double *, double *);
void rk_gemv_f16(long, long, const void *, long, const float *, float *); void rk_gemv_f16_neon(long, long, const void *, long, const float *, float *);
void rk_gemv_bf16(long, long, const void *, long, const float *, float *); void rk_gemv_bf16_neon(long, long, const void *, long, const float *, float *);

#define ONE(code) ({ Cost per_; long reps_ = 300000 / (m * n) + 1; MEASURE(per_, budget, reps_, code); per_.cycles / (double)(m * n); })
int main(int argc, char **argv) {
  fast_core(); rk_features(); BLASSetThreading(BLAS_THREADING_SINGLE_THREADED);
  if (argc > 1) budget = atof(argv[1]);
  static const long sizes[][2] = {{4, 4}, {8, 8}, {16, 16}, {32, 32}, {64, 64}, {100, 100}, {128, 128}, {256, 256}, {512, 512}, {512, 1024}, {512, 1000}, {1024, 1024}, {4096, 4096}, {2048, 8192}, {30000, 1024}, {1024, 16384}};
  big = mmap(0, 700l << 20, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
  u8 *x = big + (600l << 20), *y = big + (640l << 20) + 4096;
  printf("%-14s%9s%9s%9s |%9s%9s%9s |%9s%9s |%9s%9s\n", "rows x columns", "f32", "NEON", "sgemv", "f64", "NEON", "dgemv", "f16", "NEON", "bf16", "NEON");
  for (int i = 0; i < sizeof sizes / sizeof *sizes; i++) {
    long m = sizes[i][0], n = sizes[i][1]; char name[32]; snprintf(name, 32, "%ldx%ld", m, n); printf("%-14s", name);
    cell(ONE(rk_gemv_f32(m, n, (float *)big, n, (float *)x, (float *)y))); cell(ONE(rk_gemv_f32_neon(m, n, (float *)big, n, (float *)x, (float *)y)));
    cell(ONE(cblas_sgemv(CblasRowMajor, CblasNoTrans, m, n, 1, (float *)big, n, (float *)x, 1, 0, (float *)y, 1))); printf(" |");
    cell(ONE(rk_gemv_f64(m, n, (double *)big, n, (double *)x, (double *)y))); cell(ONE(rk_gemv_f64_neon(m, n, (double *)big, n, (double *)x, (double *)y)));
    cell(ONE(cblas_dgemv(CblasRowMajor, CblasNoTrans, m, n, 1, (double *)big, n, (double *)x, 1, 0, (double *)y, 1))); printf(" |");
    cell(ONE(rk_gemv_f16(m, n, big, n, (float *)x, (float *)y))); cell(ONE(rk_gemv_f16_neon(m, n, big, n, (float *)x, (float *)y))); printf(" |");
    cell(ONE(rk_gemv_bf16(m, n, big, n, (float *)x, (float *)y))); cell(ONE(rk_gemv_bf16_neon(m, n, big, n, (float *)x, (float *)y))); puts(""); fflush(stdout);
  }
  // i8, from L2 and memory
  i64 rk_dot_i8(const void *, const void *, long), rk_dot_i8_neon(const void *, const void *, long); void rk_gemv_i8(long, long, const void *, long, const void *, void *), rk_gemv_i8_neon(long, long, const void *, long, const void *, void *);
  puts("\ni8, cycles per product: gemv, gemv NEON, dot of 2 arrays, dot NEON");
  static const long i8s[][2] = {{16, 384}, {64, 768}, {1000, 1536}, {4096, 4096}, {30000, 16384}};
  for (int i = 0; i < 5; i++) { long m = i8s[i][0], n = i8s[i][1]; printf("%ldx%-8ld", m, n);
    cell(ONE(rk_gemv_i8(m, n, big, n, x, y))); cell(ONE(rk_gemv_i8_neon(m, n, big, n, x, y)));
    long k = m * n / 2; volatile i64 sink; cell(({ Cost c; MEASURE(c, budget, 300000 / k + 1, sink = rk_dot_i8(big, big + k + 4096, k)); c.cycles / k; })); cell(({ Cost c; MEASURE(c, budget, 300000 / k + 1, sink = rk_dot_i8_neon(big, big + k + 4096, k)); c.cycles / k; })); puts(""); }
  return 0;
}
