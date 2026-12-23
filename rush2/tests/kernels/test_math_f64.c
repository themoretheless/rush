// Elementary functions of f64: errors against exact.h on random numbers of all kinds, the same
// bits at every place of an array, special values.
//   test_math_f64 [millions of numbers per function [name]]     default 0.2
//   test_math_f64 print                                         references, to be checked elsewhere
#include "exact.h"

typedef void (*Map)(const double *, double *, long);
#define EACH(X) X(exp) X(log) X(sin) X(cos)
#define DECLARE(name) void rk_##name##_f64(const double *, double *, long);
EACH(DECLARE)
void rk_pow_f64(const double *, const double *, double *, long);
void rk_powr_f64(const double *, double *, long, double);

static Two ref_exp(double x, int *k) { return exact_exp((Two){fmax(-800, fmin(800, x)), 0}, k); }
static Two ref_log(double x, int *k) { *k = 0; return exact_log(x); }
static Two ref_sin(double x, int *k) { *k = 0; return exact_sin(x); }
static Two ref_cos(double x, int *k) { *k = 0; return exact_cos(x); }

// Distance from (want * 2^k) in units of the last place of that number
static double error_of(double got, Two want, int k) {
  if (want.h != want.h || got != got) return want.h != want.h && got != got ? 0 : INFINITY;
  if (want.h == 0) return got == 0 ? 0 : INFINITY;
  int e = ilogb(want.h) + k;
  if (want.l != 0 && fabs(want.h) == ldexp(1, ilogb(want.h)) && (want.l < 0) == (want.h > 0)) e--;
  if (e >= 1024) return isinf(got) && (got > 0) == (want.h > 0) ? 0 : INFINITY;
  if (isinf(got)) return (got > 0) == (want.h > 0) && e == 1023 ? fabs(((copysign(ldexp(1, 1000), got) - ldexp(want.h, k - 24)) - ldexp(want.l, k - 24)) / ldexp(1, 1023 - 52 - 24)) : INFINITY;
  int unit = (e < -1022 ? -1022 : e) - 52;
  // both sides times 2^-unit in two steps, no step leaves the range
  double g = ldexp(got, -unit), w = ldexp(want.h, k - unit), l = ldexp(want.l, k - unit);
  return fabs((g - w) - l);
}

static double from_bits(u64 b) { double d; memcpy(&d, &b, 8); return d; }
static double any_size(void) { return from_bits(rnd() % 0x7ff0000000000000ull); }  // positive, finite
static double with_sign(double x) { return rnd() & 1 ? -x : x; }
static double steps(double x, long n) { u64 b; memcpy(&b, &x, 8); return from_bits(b + (u64)n); }

static double number_for(const char *name) {
  int kind = (int)below(8);
  if (!strcmp(name, "exp")) {
    if (kind == 0) return with_sign(any_size());
    if (kind == 1) return -700 - unit() * 50;
    if (kind == 2) return 700 + unit() * 10;
    if (kind == 3) return steps(((double)below(2000) - 1000 + 0.5) * 0.6931471805599453, (long)below(9) - 4);
    if (kind == 4) return with_sign(ldexp(1 + unit(), -(int)below(60)));
    return unit() * 1400 - 700;
  }
  if (!strcmp(name, "log")) {
    if (kind <= 2) return any_size();
    if (kind == 3) return from_bits(rnd() >> (12 + below(50)) | 1);                // denormal
    if (kind == 4) return 1 + with_sign(ldexp(unit(), -(int)below(50)));
    if (kind == 5) return steps(from_bits(0x3fe6a09e667f3bcdull + (below(5) << 52)), (long)below(9) - 4);
    return 0.5 + unit() * 1.5;
  }
  if (kind == 0) return with_sign(any_size());
  if (kind == 1) return steps((double)(1 + below(1ull << (1 + below(45)))) * half_pi.h, (long)below(9) - 4);
  if (kind == 2) return with_sign(ldexp(1 + unit(), (int)below(60)));
  if (kind == 3) return with_sign(1048576 * unit());
  if (kind == 4) return with_sign((double)below(100000) * half_pi.h / 2 + (unit() - 0.5) * 1e-3);
  return unit() * 20 - 10;
}

static double millions = 0.2;

typedef struct { const char *name; Map fn; Two (*ref)(double, int *); long count; u64 seed; double worst, where; } Share;
static void *measure(void *arg) {
  Share *s = arg;
  enum { BLOCK = 512 };
  double x[BLOCK], y[BLOCK];
  seed = s->seed;
  for (long done = 0; done < s->count; done += BLOCK) {
    for (int i = 0; i < BLOCK; i++) x[i] = number_for(s->name);
    s->fn(x, y, BLOCK);
    for (int i = 0; i < BLOCK; i++) { int k; Two want = s->ref(x[i], &k); double e = error_of(y[i], want, k); if (e > s->worst) s->worst = e, s->where = x[i]; }
  }
  return 0;
}

static void errors(const char *name, Map fn, Two (*ref)(double, int *)) {
  enum { THREADS = 4 };
  Share s[THREADS];
  pthread_t id[THREADS];
  for (int i = 0; i < THREADS; i++) { s[i] = (Share){name, fn, ref, (long)(millions * 1e6 / THREADS), rnd() | 1}; pthread_create(id + i, 0, measure, s + i); }
  double worst = 0, where = 0;
  for (int i = 0; i < THREADS; i++) { pthread_join(id[i], 0); checks += s[i].count; if (s[i].worst > worst) worst = s[i].worst, where = s[i].where; }
  printf("%-5s largest error %.4f ulp at %.17g (%a)\n", name, worst, where, where);
  if (!(worst < 1)) FAIL("%s: error of 1 ulp or more", name);
  fflush(stdout);
}

static bool same(double a, double b) { return !memcmp(&a, &b, 8) || (a != a && b != b); }

static double any_kind(void) {
  static const double odd[] = {0.0, -0.0, INFINITY, -INFINITY, NAN, 5e-324, -1e-310, 1e-300, DBL_MAX, -DBL_MAX, 709.5, -745, 1048576, -3e9, 1e300, -720};
  int k = (int)below(12);
  if (k == 0) return odd[below(16)];
  if (k == 1) return from_bits(rnd());
  return unit() * 20 - 10;
}

static void test_places(const char *name, Map fn) {
  for (long n = 0; n <= 40; n++) for (int round = 0; round < 10; round++) {
    Guarded x = guarded(n * 8, round & 1), y = guarded(n * 8, round & 1);
    double *px = (double *)x.p, *py = (double *)y.p;
    for (long i = 0; i < n; i++) px[i] = round < 2 ? unit() * 8 - (strcmp(name, "log") ? 4 : 0) : any_kind();
    call_n(name, (void *)fn, 0, 0, (u64[]){P(px), P(py), n}, 3);
    for (long i = 0; i < n; i++) { double one; fn(px + i, &one, 1); CHECK(same(one, py[i]), "%s n=%ld i=%ld of %g: %a, alone %a", name, n, i, px[i], py[i], one); }
    fn(px, px, n);
    bool ok = true;
    for (long i = 0; i < n; i++) ok &= same(px[i], py[i]);
    CHECK(ok, "%s in place, n=%ld", name, n);
    drop(x), drop(y);
  }
}

// ---- pow -------------------------------------------------------------------------------------------------
static void pair_for(double *x, double *y) {
  switch (below(8)) {
    case 0: *x = any_size(); break;
    case 1: *x = from_bits(rnd() >> (12 + below(50)) | 1); break;
    case 2: *x = 1 + with_sign(ldexp(unit(), -(int)below(45))); break;
    case 3: *x = (double)(1 + below(1000)); *y = (double)below(60) - 30; return;
    case 4: *x = steps(from_bits(0x3fe6955500000000ull + (below(128) << 45)), (long)below(5) - 2); break;
    default: *x = unit() * 10; break;
  }
  // an exponent for which the result stays among the numbers, mostly
  double l = log(*x);
  *y = below(4) ? with_sign(unit() * 700 / (fabs(l) + 1e-300)) : with_sign(unit() * 760 / (fabs(l) + 1e-300));
  if (below(4) == 0) *y = unit() * 6 - 3;
}

typedef struct { long count; u64 seed; double worst, x, y; } PowShare;
static void *measure_pow(void *arg) {
  PowShare *s = arg;
  enum { BLOCK = 512 };
  double x[BLOCK], y[BLOCK], z[BLOCK];
  seed = s->seed;
  for (long done = 0; done < s->count; done += BLOCK) {
    for (int i = 0; i < BLOCK; i++) pair_for(x + i, y + i);
    rk_pow_f64(x, y, z, BLOCK);
    for (int i = 0; i < BLOCK; i++) {
      double guess = y[i] * log(x[i]);
      if (!(fabs(guess) < 800)) { double e = z[i] == (guess > 0 ? INFINITY : 0) ? 0 : INFINITY; if (e > s->worst) s->worst = e, s->x = x[i], s->y = y[i]; continue; }
      int k;
      Two want = exact_pow(x[i], y[i], &k);
      double e = error_of(z[i], want, k);
      if (e > s->worst) s->worst = e, s->x = x[i], s->y = y[i];
    }
  }
  return 0;
}

static void test_pow(void) {
  static const double odd[] = {0.0, -0.0, 1, -1, 2, -2, 0.5, -0.5, 3, -3, 1.5, -1.5, INFINITY, -INFINITY, NAN, 5e-324, -5e-324, 1e-310, DBL_MAX, -DBL_MAX, 1e300,
    0.999999, -0.999999, 1.000001, 4503599627370497.0, -4503599627370497.0, 9007199254740993.0, 9007199254740992.0, 1023, -1074, -1075, 1024};
  enum { ODD = sizeof odd / sizeof *odd };
  for (int i = 0; i < ODD; i++) for (int j = 0; j < ODD; j++) {
    double z, want = pow(odd[i], odd[j]);
    rk_pow_f64(odd + i, odd + j, &z, 1);
    CHECK(same(z, want) || (z != 0 && !isinf(z) && signbit(z) == signbit(want) && fabs(z - want) <= fabs(want) * 0x1p-52), "pow(%g, %g) = %a, should be %a", odd[i], odd[j], z, want);
  }
  for (long n = 0; n <= 40; n++) for (int round = 0; round < 12; round++) {
    Guarded gx = guarded(n * 8, round & 1), gy = guarded(n * 8, round & 1), gz = guarded(n * 8, round & 1);
    double *x = (double *)gx.p, *y = (double *)gy.p, *z = (double *)gz.p;
    for (long i = 0; i < n; i++) {
      pair_for(x + i, y + i);
      if (round > 3 && below(6) == 0) x[i] = below(2) ? odd[below(ODD)] : -x[i];
      if (round > 3 && below(6) == 0) y[i] = odd[below(ODD)];
    }
    CALL(rk_pow_f64, P(x), P(y), P(z), n);
    for (long i = 0; i < n; i++) { double one; rk_pow_f64(x + i, y + i, &one, 1); CHECK(same(one, z[i]), "pow n=%ld i=%ld of %g, %g: %a, alone %a", n, i, x[i], y[i], z[i], one); }
    if (n) {
      double power = y[n / 2], all[40];
      rk_powr_f64(x, all, n, power);
      for (long i = 0; i < n; i++) { double one; rk_pow_f64(x + i, &power, &one, 1); CHECK(same(one, all[i]), "powr n=%ld i=%ld of %g, %g: %a, alone %a", n, i, x[i], power, all[i], one); }
    }
    double *place = round & 2 ? x : y;
    rk_pow_f64(x, y, place, n);
    bool ok = true;
    for (long i = 0; i < n; i++) ok &= same(place[i], z[i]);
    CHECK(ok, "pow in place, n=%ld", n);
    drop(gx), drop(gy), drop(gz);
  }
  enum { THREADS = 4 };
  PowShare s[THREADS];
  pthread_t id[THREADS];
  for (int i = 0; i < THREADS; i++) { s[i] = (PowShare){(long)(millions * 1e6 / THREADS), rnd() | 1}; pthread_create(id + i, 0, measure_pow, s + i); }
  PowShare most = {0};
  for (int i = 0; i < THREADS; i++) { pthread_join(id[i], 0); checks += s[i].count; if (s[i].worst > most.worst) most = s[i]; }
  printf("pow   largest error %.4f ulp at %.17g, %.17g\n", most.worst, most.x, most.y);
  if (!(most.worst < 1)) FAIL("pow: error of 1 ulp or more");
}

static double one(Map fn, double x) { double y; fn(&x, &y, 1); return y; }
#define SPECIAL(name, x, want) CHECK(same(one(rk_##name##_f64, x), want), #name "(%g) = %g, should be %g", (double)(x), one(rk_##name##_f64, x), (double)(want))

static void test_special(void) {
  SPECIAL(exp, 0.0, 1.0); SPECIAL(exp, -0.0, 1.0); SPECIAL(exp, -INFINITY, 0.0); SPECIAL(exp, INFINITY, INFINITY); SPECIAL(exp, NAN, NAN); SPECIAL(exp, 1000.0, INFINITY); SPECIAL(exp, -1000.0, 0.0);
  SPECIAL(log, 0.0, -INFINITY); SPECIAL(log, -0.0, -INFINITY); SPECIAL(log, INFINITY, INFINITY); SPECIAL(log, -1.0, NAN); SPECIAL(log, 1.0, 0.0); SPECIAL(log, NAN, NAN); SPECIAL(log, -INFINITY, NAN);
  SPECIAL(sin, 0.0, 0.0); SPECIAL(sin, -0.0, -0.0); SPECIAL(sin, INFINITY, NAN); SPECIAL(sin, -INFINITY, NAN); SPECIAL(sin, NAN, NAN);
  SPECIAL(cos, 0.0, 1.0); SPECIAL(cos, -0.0, 1.0); SPECIAL(cos, -INFINITY, NAN); SPECIAL(cos, NAN, NAN);
  // the f64 nearest to a multiple of pi / 2
  double close = 0x1.6ac5b262ca1ffp+849;
  int k;
  CHECK(error_of(one(rk_cos_f64, close), ref_cos(close, &k), 0) < 1, "cos(%a)", close);
  CHECK(error_of(one(rk_sin_f64, close), ref_sin(close, &k), 0) < 1, "sin(%a)", close);
}

static void print_references(void) {
#define PRINT(name) for (int i = 0; i < 400; i++) { int k; double x = number_for(#name); Two r = ref_##name(x, &k); printf(#name " %a 0 %a %a %d\n", x, r.h, r.l, k); }
  EACH(PRINT)
  for (int i = 0; i < 400; i++) { int k; double x, y; do pair_for(&x, &y); while (fabs(y * log(x)) > 800); Two r = exact_pow(x, y, &k); printf("pow %a %a %a %a %d\n", x, y, r.h, r.l, k); }
}

int main(int argc, char **argv) {
  prepare_exact();
  rk_features();
  if (argc > 1 && !strcmp(argv[1], "print")) return print_references(), 0;
  if (argc > 1) millions = atof(argv[1]);
  const char *only = argc > 2 ? argv[2] : 0;
  test_special();
#define RUN(name) if (!only || !strcmp(only, #name)) { test_places(#name, rk_##name##_f64); errors(#name, rk_##name##_f64, ref_##name); }
  EACH(RUN)
  if (!only || !strcmp(only, "pow")) test_pow();
  return finish("math f64");
}
