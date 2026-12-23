// Elementary functions of f32: largest error in units of the last place over all inputs, the
// same bits at every place of an array and beside every neighbour, special values.
//   test_math_f32 [step [name [part parts]]]
// Step 1 looks at all 2^32 numbers, 257 at a sample; part 0 to parts - 1 of them can be run apart.
#include "harness.h"

typedef void (*Map)(const float *, float *, long);
#define EACH(X) X(exp) X(log) X(sin) X(cos) X(tanh) X(erf) X(gelu) X(sigmoid) X(silu) X(rsqrt)
#define DECLARE(name) void rk_##name##_f32(const float *, float *, long);
EACH(DECLARE)
void rk_softmax_f32(const float *, float *, long);

static double ref_exp(double x) { return exp(x); }
static double ref_log(double x) { return log(x); }
static double ref_sin(double x) { return sin(x); }
static double ref_cos(double x) { return cos(x); }
static double ref_tanh(double x) { return tanh(x); }
static double ref_erf(double x) { return erf(x); }
static double ref_gelu(double x) { return x == -INFINITY ? 0 : 0.5 * x * erfc(-x * 0.70710678118654752440); }
static double ref_sigmoid(double x) { return 1 / (1 + exp(-x)); }
static double ref_silu(double x) { return x == -INFINITY ? 0 : x / (1 + exp(-x)); }
static double ref_rsqrt(double x) { return 1 / sqrt(x); }

static double ulp_of(double v) {
  int e;
  frexp(v, &e);
  return ldexp(1, (e - 1 < -126 ? -126 : e - 1) - 23);
}
static double error_of(float got, double want) {
  if (want != want || got != got) return want != want && got != got ? 0 : INFINITY;
  // infinity counts as 2^128; from there on it is the right answer
  if (fabs(want) >= 0x1p128) return isinf(got) && (got > 0) == (want > 0) ? 0 : INFINITY;
  double g = isinf(got) ? copysign(0x1p128, got) : got;
  return fabs(g - want) / ulp_of(want);
}

typedef struct { Map fn; double (*ref)(double); u64 from, to, step; double worst; float where; } Range;
static void *measure(void *arg) {
  Range *r = arg;
  enum { BLOCK = 4096 };
  static __thread float x[BLOCK], y[BLOCK];
  for (u64 b = r->from; b < r->to; b += BLOCK * r->step) {
    long n = 0;
    for (; n < BLOCK && b + n * r->step < r->to; n++) { u32 v = (u32)(b + n * r->step); memcpy(x + n, &v, 4); }
    r->fn(x, y, n);
    for (long i = 0; i < n; i++) { double e = error_of(y[i], r->ref(x[i])); if (e > r->worst) r->worst = e, r->where = x[i]; }
  }
  return 0;
}

static int part = 0, parts = 1;

static void errors(const char *name, Map fn, double (*ref)(double), u64 step) {
  enum { THREADS = 4 };
  Range r[THREADS];
  pthread_t id[THREADS];
  u64 all = 1ull << 32, from = all / parts * part, to = part + 1 == parts ? all : all / parts * (part + 1), share = (to - from) / THREADS;
  double t0 = seconds();
  for (int i = 0; i < THREADS; i++) {
    r[i] = (Range){fn, ref, from + i * share, i + 1 == THREADS ? to : from + (i + 1) * share, step};
    pthread_create(id + i, 0, measure, r + i);
  }
  double worst = 0; float where = 0;
  for (int i = 0; i < THREADS; i++) { pthread_join(id[i], 0); if (r[i].worst > worst) worst = r[i].worst, where = r[i].where; }
  checks += (to - from) / step;
  printf("%-8s largest error %.3f ulp at %.9g (%a), %.0f s\n", name, worst, where, where, seconds() - t0);
  if (!(worst <= 2)) FAIL("%s: error above 2 ulp", name);
  fflush(stdout);
}

static bool same(float a, float b) { return !memcmp(&a, &b, 4) || (a != a && b != b); }

static float any_kind(void) {
  static const float odd[] = {0.0f, -0.0f, INFINITY, -INFINITY, NAN, 1e-45f, -1e-40f, 1e-38f, FLT_MAX, -FLT_MAX, 88.8f, -104, 300000, -1e10f, 1e38f, 13.5f, -13.5f};
  int k = (int)below(12);
  if (k == 0) return odd[below(17)];
  if (k == 1) { u32 b = (u32)rnd(); float f; memcpy(&f, &b, 4); return f; }
  return (float)(unit() * 20 - 10);
}

// One result for one number: alone, at each place, in arrays of all lengths, in place
static void test_places(const char *name, Map fn) {
  for (long n = 0; n <= 70; n++) for (int round = 0; round < 6; round++) {
    Guarded x = guarded(n * 4, round & 1), y = guarded(n * 4, round & 1);
    float *px = (float *)x.p, *py = (float *)y.p;
    for (long i = 0; i < n; i++) px[i] = round < 2 ? (float)(unit() * 8 - 4) : any_kind();
    call_n(name, (void *)fn, 0, 0, (u64[]){P(px), P(py), n}, 3);
    for (long i = 0; i < n; i++) { float one; fn(px + i, &one, 1); CHECK(same(one, py[i]), "%s n=%ld i=%ld of %g: %a, alone %a", name, n, i, px[i], py[i], one); }
    fn(px, px, n);
    bool ok = true;
    for (long i = 0; i < n; i++) ok &= same(px[i], py[i]);
    CHECK(ok, "%s in place, n=%ld", name, n);
    drop(x), drop(y);
  }
}

static float one(Map fn, float x) { float y; fn(&x, &y, 1); return y; }
#define SPECIAL(name, x, want) CHECK(same(one(rk_##name##_f32, x), want), #name "(%g) = %g, should be %g", (double)(x), (double)one(rk_##name##_f32, x), (double)(want))

static void test_special(void) {
  SPECIAL(exp, 0.0f, 1.0f); SPECIAL(exp, -INFINITY, 0.0f); SPECIAL(exp, INFINITY, INFINITY); SPECIAL(exp, NAN, NAN);
  SPECIAL(log, 0.0f, -INFINITY); SPECIAL(log, -0.0f, -INFINITY); SPECIAL(log, INFINITY, INFINITY); SPECIAL(log, -1.0f, NAN); SPECIAL(log, 1.0f, 0.0f); SPECIAL(log, NAN, NAN); SPECIAL(log, -INFINITY, NAN);
  SPECIAL(sin, 0.0f, 0.0f); SPECIAL(sin, -0.0f, -0.0f); SPECIAL(sin, INFINITY, NAN); SPECIAL(cos, 0.0f, 1.0f); SPECIAL(cos, -INFINITY, NAN);
  SPECIAL(tanh, -0.0f, -0.0f); SPECIAL(tanh, INFINITY, 1.0f); SPECIAL(tanh, -INFINITY, -1.0f); SPECIAL(tanh, 20.0f, 1.0f); SPECIAL(tanh, NAN, NAN);
  SPECIAL(erf, -0.0f, -0.0f); SPECIAL(erf, INFINITY, 1.0f); SPECIAL(erf, -INFINITY, -1.0f); SPECIAL(erf, 5.0f, 1.0f); SPECIAL(erf, NAN, NAN);
  SPECIAL(gelu, 0.0f, 0.0f); SPECIAL(gelu, INFINITY, INFINITY); SPECIAL(gelu, -INFINITY, -0.0f); SPECIAL(gelu, 20.0f, 20.0f); SPECIAL(gelu, NAN, NAN);
  SPECIAL(sigmoid, 0.0f, 0.5f); SPECIAL(sigmoid, INFINITY, 1.0f); SPECIAL(sigmoid, -INFINITY, 0.0f); SPECIAL(sigmoid, NAN, NAN);
  SPECIAL(silu, -0.0f, -0.0f); SPECIAL(silu, INFINITY, INFINITY); SPECIAL(silu, -INFINITY, 0.0f); SPECIAL(silu, 1000.0f, 1000.0f); SPECIAL(silu, NAN, NAN);
  SPECIAL(rsqrt, 0.0f, INFINITY); SPECIAL(rsqrt, INFINITY, 0.0f); SPECIAL(rsqrt, -1.0f, NAN); SPECIAL(rsqrt, 4.0f, 0.5f);
}

static double worst_softmax;
static void softmax_case(const float *values, long n) {
  Guarded x = guarded(n * 4, true), y = guarded(n * 4, true);
  float *px = (float *)x.p, *py = (float *)y.p;
  long double most = -INFINITY, sum = 0;
  if (n) memcpy(px, values, n * 4);
  for (long i = 0; i < n; i++) if (px[i] > most) most = px[i];
  for (long i = 0; i < n; i++) sum += exp((double)(px[i] - most));
  CALL(rk_softmax_f32, P(px), P(py), n);
  for (long i = 0; i < n; i++) {
    double e = error_of(py[i], exp((double)(px[i] - most)) / (double)sum);
    checks++;
    if (e > worst_softmax) worst_softmax = e;
  }
  CALL(rk_softmax_f32, P(px), P(px), n);
  CHECK(!memcmp(px, py, n * 4), "softmax in place, n=%ld", n);
  drop(x), drop(y);
}

static void test_softmax(int rounds) {
  static float v[40000];
  for (int r = 0; r < rounds; r++) {
    long n = r < 100 ? r : 1 + below(r % 50 ? 300 : 40000);
    double spread = r % 5 == 0 ? 200 : r % 5 == 1 ? 0.01 : r % 5 == 2 ? 3 : 30, offset = r % 3 ? 0 : unit() * 1000 - 500;
    for (long i = 0; i < n; i++) v[i] = r % 7 == 0 && i && below(3) == 0 ? -INFINITY : (float)(unit() * spread + offset);
    softmax_case(v, n);
    // one large number and many equal ones, whose rounding errors all point the same way
    float base = (float)(unit() * spread + offset), step = (float)(unit() * 20);
    for (long i = 0; i < n; i++) v[i] = i ? i == 1 ? base - (float)(unit() * 9) : base - step : base;
    softmax_case(v, n);
  }
  // numbers so large that only few differ by less than 110
  for (int r = 0; r < 200; r++) {
    long n = 1 + below(100);
    float base = (float)ldexp(1 + unit(), 18 + (int)below(100)) * (r & 1 ? -1 : 1);
    for (long i = 0; i < n; i++) { v[i] = base; for (long k = below(4); k > 0; k--) v[i] = nextafterf(v[i], -INFINITY); }
    softmax_case(v, n);
  }
  // equal numbers have equal shares, exactly
  for (int r = 0; r < 300; r++) {
    long n = 1 + below(200);
    float value = any_kind(), out[200];
    if (!(fabsf(value) <= FLT_MAX)) value = 1.1f;
    for (long i = 0; i < n; i++) v[i] = value;
    rk_softmax_f32(v, out, n);
    bool ok = true;
    for (long i = 0; i < n; i++) ok &= out[i] == 1 / (float)n;
    CHECK(ok, "softmax of %ld times %g: %a, should be %a", n, value, out[0], 1 / (float)n);
  }
  const float bad[] = {INFINITY, NAN};
  for (int k = 0; k < 2; k++) for (long n = 1; n < 20; n++) {
    float out[20];
    for (long i = 0; i < n; i++) v[i] = (float)i;
    v[n / 2] = bad[k];
    rk_softmax_f32(v, out, n);
    bool ok = true;
    for (long i = 0; i < n; i++) ok &= out[i] != out[i];
    CHECK(ok, "softmax with %g is NaN everywhere", bad[k]);
  }
  printf("softmax  largest error %.3f ulp\n", worst_softmax);
  if (!(worst_softmax <= 2)) FAIL("softmax: error above 2 ulp");
}

int main(int argc, char **argv) {
  long step = argc > 1 ? atol(argv[1]) : 257;
  const char *only = argc > 2 ? argv[2] : 0;
  if (argc > 4) part = atoi(argv[3]), parts = atoi(argv[4]);
  rk_features();
  test_special();
#define PLACES(name) if (!only || !strcmp(only, #name)) test_places(#name, rk_##name##_f32);
  EACH(PLACES)
  if (!only || !strcmp(only, "softmax")) test_softmax(only ? 60000 : 3000);
#define ERRORS(name) if (!only || !strcmp(only, #name)) errors(#name, rk_##name##_f32, ref_##name, step);
  EACH(ERRORS)
  return finish("math f32");
}
