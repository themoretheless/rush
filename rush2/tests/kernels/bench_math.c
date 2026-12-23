// Elementary functions next to vForce (arrays) and libm (one number at a time)
#include <Accelerate/Accelerate.h>
#include "bench.h"

#define F32(X) X(exp) X(log) X(sin) X(cos) X(tanh) X(erf) X(gelu) X(sigmoid) X(silu) X(rsqrt) X(softmax)
#define DECLARE_32(name) void rk_##name##_f32(const float *, float *, long);
F32(DECLARE_32)
#define F64(X) X(exp) X(log) X(sin) X(cos)
#define DECLARE_64(name) void rk_##name##_f64(const double *, double *, long);
F64(DECLARE_64)
void rk_pow_f64(const double *, const double *, double *, long);

static void fill_f64(double *x, long n, double lo, double hi) { for (long i = 0; i < n; i++) x[i] = lo + (hi - lo) * unit(); }
static void fill_f32(float *x, long n, double lo, double hi) { for (long i = 0; i < n; i++) x[i] = (float)(lo + (hi - lo) * unit()); }

static void vforce_sigmoid(const float *x, float *y, const int *n) {
  float one = 1;
  vDSP_vneg(x, 1, y, 1, *n); vvexpf(y, y, n); vDSP_vsadd(y, 1, &one, y, 1, *n); vvrecf(y, y, n);
}
static void vforce_silu(const float *x, float *y, const int *n) {
  float one = 1;
  vDSP_vneg(x, 1, y, 1, *n); vvexpf(y, y, n); vDSP_vsadd(y, 1, &one, y, 1, *n); vvdivf(y, x, y, n);
}
static void vforce_softmax(const float *x, float *y, const int *n) {
  float most, sum;
  vDSP_maxv(x, 1, &most, *n); most = -most; vDSP_vsadd(x, 1, &most, y, 1, *n);
  vvexpf(y, y, n); vDSP_sve(y, 1, &sum, *n); vDSP_vsdiv(y, 1, &sum, y, 1, *n);
}
static float gelu_libm(float x) { return 0.5f * x * erfcf(-0.70710678f * x); }

int main(int argc, char **argv) {
  if (argc > 1) budget = atof(argv[1]);
  skip_memory = argc > 2;
  fast_core();
  rk_features();
  long half = 128l << 20;
  big = aligned_alloc(PAGE, 2 * half + (1 << 20));
  memset(big, 0, 2 * half + (1 << 20));
#define RANGE(lo, hi) fill_f32((float *)big, half / 4, lo, hi)
#define ARGS const float *x = part(0, n * 4); float *y = part(1, n * 4); int count = (int)n; (void)count;
#define LIBM(f) ({ ARGS for (long i = 0; i < n; i++) y[i] = f(x[i]); })
  if (argc > 2 && !strcmp(argv[2], "f64")) goto f64;
  head("f32");
  RANGE(-10, 10);
  ROW("exp", "vvexpf", 8, ({ ARGS rk_exp_f32(x, y, n); }), ({ ARGS vvexpf(y, x, &count); }));
  ROW("sigmoid", "vvexpf, vDSP", 8, ({ ARGS rk_sigmoid_f32(x, y, n); }), ({ ARGS vforce_sigmoid(x, y, &count); }));
  ROW("silu", "vvexpf, vDSP", 8, ({ ARGS rk_silu_f32(x, y, n); }), ({ ARGS vforce_silu(x, y, &count); }));
  ROW("softmax", "vvexpf, vDSP", 8, ({ ARGS rk_softmax_f32(x, y, n); }), ({ ARGS vforce_softmax(x, y, &count); }));
  ROW("sin", "vvsinf", 8, ({ ARGS rk_sin_f32(x, y, n); }), ({ ARGS vvsinf(y, x, &count); }));
  ROW("cos", "vvcosf", 8, ({ ARGS rk_cos_f32(x, y, n); }), ({ ARGS vvcosf(y, x, &count); }));
  ROW("tanh", "vvtanhf", 8, ({ ARGS rk_tanh_f32(x, y, n); }), ({ ARGS vvtanhf(y, x, &count); }));
  ROW("erf", "libm erff", 8, ({ ARGS rk_erf_f32(x, y, n); }), LIBM(erff));
  ROW("gelu", "libm erfcf", 8, ({ ARGS rk_gelu_f32(x, y, n); }), LIBM(gelu_libm));
  RANGE(0.01, 100);
  ROW("log", "vvlogf", 8, ({ ARGS rk_log_f32(x, y, n); }), ({ ARGS vvlogf(y, x, &count); }));
  ROW("rsqrt", "vvrsqrtf", 8, ({ ARGS rk_rsqrt_f32(x, y, n); }), ({ ARGS vvrsqrtf(y, x, &count); }));
f64:
#undef RANGE
#undef ARGS
#undef LIBM
#define RANGE(lo, hi) fill_f64((double *)big, half / 8, lo, hi)
#define ARGS const double *x = part(0, n * 8); double *y = part(1, n * 8); int count = (int)n; (void)count;
#define LIBM(f) ({ ARGS for (long i = 0; i < n; i++) y[i] = f(x[i]); })
  head("f64, vForce");
  RANGE(-10, 10);
  ROW("exp", "vvexp", 16, ({ ARGS rk_exp_f64(x, y, n); }), ({ ARGS vvexp(y, x, &count); }));
  ROW("sin", "vvsin", 16, ({ ARGS rk_sin_f64(x, y, n); }), ({ ARGS vvsin(y, x, &count); }));
  ROW("cos", "vvcos", 16, ({ ARGS rk_cos_f64(x, y, n); }), ({ ARGS vvcos(y, x, &count); }));
  RANGE(0.01, 100);
  ROW("log", "vvlog", 16, ({ ARGS rk_log_f64(x, y, n); }), ({ ARGS vvlog(y, x, &count); }));
#define ARGS_3 const double *x = part(0, n * 8), *e = part(1, n * 8); double *y = part(2, n * 8); int count = (int)n; (void)count;
  RANGE(0.01, 10);
  ROW("pow", "vvpow", 24, ({ ARGS_3 rk_pow_f64(x, e, y, n); }), ({ ARGS_3 vvpow(y, e, x, &count); }));
  head("f64, libm");
  RANGE(-10, 10);
  ROW("exp", "exp", 16, ({ ARGS rk_exp_f64(x, y, n); }), LIBM(exp));
  ROW("sin", "sin", 16, ({ ARGS rk_sin_f64(x, y, n); }), LIBM(sin));
  ROW("cos", "cos", 16, ({ ARGS rk_cos_f64(x, y, n); }), LIBM(cos));
  RANGE(0.01, 100);
  ROW("log", "log", 16, ({ ARGS rk_log_f64(x, y, n); }), LIBM(log));
  RANGE(0.01, 10);
  ROW("pow", "pow", 24, ({ ARGS_3 rk_pow_f64(x, e, y, n); }), ({ ARGS_3 for (long i = 0; i < n; i++) y[i] = pow(x[i], e[i]); }));
  return 0;
}
