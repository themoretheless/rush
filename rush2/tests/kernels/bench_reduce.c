// Costs of reductions and maps next to Accelerate (one thread).
#include "bench.h"
#include <Accelerate/Accelerate.h>

float rk_sum_f32(const float *, long); double rk_sum_f64(const double *, long);
float rk_dot_f32(const float *, const float *, long); double rk_dot_f64(const double *, const double *, long);
float rk_max_f32(const float *, long); double rk_max_f64(const double *, long);
long rk_argmax_f32(const float *, long); long rk_argmax_f64(const double *, long);
void rk_axpy_f32(float, const float *, float *, long); void rk_scale_f32(float, const float *, float *, long);
void rk_add_f32(const float *, const float *, float *, long); void rk_mul_f32(const float *, const float *, float *, long);
void rk_fma_f32(const float *, const float *, const float *, float *, long);
void rk_axpy_f64(double, const double *, double *, long); void rk_add_f64(const double *, const double *, double *, long);
static volatile double sink;

int main(int argc, char **argv) {
  fast_core(); rk_features();
  if (argc > 1) budget = atof(argv[1]);
  skip_memory = argc > 2;
  BLASSetThreading(BLAS_THREADING_SINGLE_THREADED);
  big = mmap(0, 1100l << 20, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
  float one = 1.5f; double one64 = 1.5; vDSP_Length at;
  #define F(i, b) ((float *)part(i, n * 4))
  #define D(i, b) ((double *)part(i, n * 8))
  head("f32, cycles/element");
  ROW("sum", "vDSP_sve", 4, sink = rk_sum_f32(F(0, 4), n), ({ float r; vDSP_sve(F(0, 4), 1, &r, n); sink = r; }));
  ROW("dot", "vDSP_dotpr", 8, sink = rk_dot_f32(F(0, 8), F(1, 8), n), ({ float r; vDSP_dotpr(F(0, 8), 1, F(1, 8), 1, &r, n); sink = r; }));
  ROW("dot", "cblas_sdot", 8, sink = rk_dot_f32(F(0, 8), F(1, 8), n), sink = cblas_sdot(n, F(0, 8), 1, F(1, 8), 1));
  ROW("max", "vDSP_maxv", 4, sink = rk_max_f32(F(0, 4), n), ({ float r; vDSP_maxv(F(0, 4), 1, &r, n); sink = r; }));
  ROW("argmax", "vDSP_maxvi", 4, sink = rk_argmax_f32(F(0, 4), n), ({ float r; vDSP_maxvi(F(0, 4), 1, &r, &at, n); sink = r; }));
  ROW("axpy", "vDSP_vsma", 8, rk_axpy_f32(one, F(0, 8), F(1, 8), n), vDSP_vsma(F(0, 8), 1, &one, F(1, 8), 1, F(1, 8), 1, n));
  ROW("axpy", "cblas_saxpy", 8, rk_axpy_f32(one, F(0, 8), F(1, 8), n), cblas_saxpy(n, one, F(0, 8), 1, F(1, 8), 1));
  ROW("scale", "vDSP_vsmul", 8, rk_scale_f32(one, F(0, 8), F(1, 8), n), vDSP_vsmul(F(0, 8), 1, &one, F(1, 8), 1, n));
  ROW("add", "vDSP_vadd", 12, rk_add_f32(F(0, 12), F(1, 12), F(2, 12), n), vDSP_vadd(F(0, 12), 1, F(1, 12), 1, F(2, 12), 1, n));
  ROW("mul", "vDSP_vmul", 12, rk_mul_f32(F(0, 12), F(1, 12), F(2, 12), n), vDSP_vmul(F(0, 12), 1, F(1, 12), 1, F(2, 12), 1, n));
  ROW("fma", "vDSP_vma", 16, rk_fma_f32(F(0, 16), F(1, 16), F(2, 16), F(3, 16), n), vDSP_vma(F(0, 16), 1, F(1, 16), 1, F(2, 16), 1, F(3, 16), 1, n));
  head("f64, cycles/element");
  ROW("sum", "vDSP_sveD", 8, sink = rk_sum_f64(D(0, 8), n), ({ double r; vDSP_sveD(D(0, 8), 1, &r, n); sink = r; }));
  ROW("dot", "cblas_ddot", 16, sink = rk_dot_f64(D(0, 16), D(1, 16), n), sink = cblas_ddot(n, D(0, 16), 1, D(1, 16), 1));
  ROW("max", "vDSP_maxvD", 8, sink = rk_max_f64(D(0, 8), n), ({ double r; vDSP_maxvD(D(0, 8), 1, &r, n); sink = r; }));
  ROW("argmax", "vDSP_maxviD", 8, sink = rk_argmax_f64(D(0, 8), n), ({ double r; vDSP_maxviD(D(0, 8), 1, &r, &at, n); sink = r; }));
  ROW("axpy", "cblas_daxpy", 16, rk_axpy_f64(one64, D(0, 16), D(1, 16), n), cblas_daxpy(n, one64, D(0, 16), 1, D(1, 16), 1));
  ROW("add", "vDSP_vaddD", 24, rk_add_f64(D(0, 24), D(1, 24), D(2, 24), n), vDSP_vaddD(D(0, 24), 1, D(1, 24), 1, D(2, 24), 1, n));
  return 0;
}
