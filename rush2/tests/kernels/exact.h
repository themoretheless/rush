// Elementary functions with about 100 correct bits, as sums of two f64: what the kernels for
// f64 are measured against. Nothing here comes from the tables of the kernels.
#pragma once
#include "harness.h"

typedef struct { double h, l; } Two;     // h + l, l at most half a unit of h

static Two sum2(double a, double b) { double s = a + b, z = s - a; return (Two){s, (a - (s - z)) + (b - z)}; }
static Two quick2(double a, double b) { double s = a + b; return (Two){s, b - (s - a)}; }
static Two product2(double a, double b) { double p = a * b; return (Two){p, fma(a, b, -p)}; }
static Two add2(Two a, Two b) { Two s = sum2(a.h, b.h), t = sum2(a.l, b.l); s = quick2(s.h, s.l + t.h); return quick2(s.h, s.l + t.l); }
static Two mul2(Two a, Two b) { Two p = product2(a.h, b.h); return quick2(p.h, p.l + (a.h * b.l + a.l * b.h)); }
static Two scale2(Two a, double s) { Two p = product2(a.h, s); return quick2(p.h, p.l + a.l * s); }
static Two minus2(Two a) { return (Two){-a.h, -a.l}; }
static Two over2(Two a, double d) { double q = a.h / d; Two r = product2(q, d); return quick2(q, ((a.h - r.h) - r.l + a.l) / d); }
static Two power_of_2(Two a, int e) { return (Two){ldexp(a.h, e), ldexp(a.l, e)}; }

// ---- pi to 1440 bits, and the numbers made of it ----------------------------------------------------------
enum { LIMBS = 45 };                     // 32 bits each, the last one before the point
typedef struct { u32 v[LIMBS]; } Fixed;  // v[LIMBS - 1] . v[LIMBS - 2] v[LIMBS - 3] ...

static void divide(Fixed *a, u32 d) { u64 rest = 0; for (int i = LIMBS - 1; i >= 0; i--) { rest = rest << 32 | a->v[i]; a->v[i] = (u32)(rest / d); rest %= d; } }
static void add_fixed(Fixed *a, const Fixed *b, bool subtract) {
  u64 carry = subtract;
  for (int i = 0; i < LIMBS; i++) { carry += (u64)a->v[i] + (subtract ? ~b->v[i] : b->v[i]); a->v[i] = (u32)carry; carry >>= 32; }
}
static bool is_zero(const Fixed *a) { for (int i = 0; i < LIMBS; i++) if (a->v[i]) return false; return true; }
static bool at_least(const Fixed *a, const Fixed *b) { for (int i = LIMBS - 1; i >= 0; i--) if (a->v[i] != b->v[i]) return a->v[i] > b->v[i]; return true; }
static void twice(Fixed *a) { u32 carry = 0; for (int i = 0; i < LIMBS; i++) { u32 next = a->v[i] >> 31; a->v[i] = a->v[i] << 1 | carry; carry = next; } }

static Fixed arctan_inverse(u32 n, u32 factor) {
  Fixed term = {{0}}, total;
  term.v[LIMBS - 1] = factor;
  divide(&term, n);
  total = term;
  for (u32 k = 3; !is_zero(&term); k += 2) { divide(&term, n); divide(&term, n); Fixed t = term; divide(&t, k); add_fixed(&total, &t, k & 2); }
  return total;
}

static Fixed exact_pi, two_over_pi;
static Two half_pi, ln2_first;
static double ln2_rest;

static Two top_of(const Fixed *a) {      // the first 107 bits or so
  Two r = {0, 0};
  for (int i = 0; i < LIMBS; i++) r = add2(r, (Two){ldexp(a->v[i], 32 * (i - LIMBS + 1)), 0});
  return r;
}

static void prepare_exact(void) {
  exact_pi = arctan_inverse(5, 16);
  Fixed b = arctan_inverse(239, 4);
  add_fixed(&exact_pi, &b, true);
  half_pi = scale2(top_of(&exact_pi), 0.5);
  // 2 / pi bit by bit
  Fixed rest = {{0}};
  rest.v[LIMBS - 1] = 2;
  memset(&two_over_pi, 0, sizeof two_over_pi);
  for (int i = 32 * (LIMBS - 1); i >= 0; i--) {
    if (at_least(&rest, &exact_pi)) { add_fixed(&rest, &exact_pi, true); two_over_pi.v[i / 32] |= 1u << i % 32; }
    twice(&rest);
  }
  // ln 2 = sum of 1 / (k 2^k)
  Fixed ln2 = {{0}}, term = {{0}};
  term.v[LIMBS - 1] = 1;
  for (u32 k = 1; k < 1500; k++) { divide(&term, 2); Fixed t = term; divide(&t, k); add_fixed(&ln2, &t, false); }
  Fixed third = ln2;
  ln2_first = top_of(&ln2);
  // what the first two parts leave
  double parts[2] = {ln2_first.h, ln2_first.l};
  for (int k = 0; k < 2; k++) {
    int e; double m = frexp(fabs(parts[k]), &e);
    u64 bits = (u64)ldexp(m, 53);
    Fixed p = {{0}};
    int at = 32 * (LIMBS - 1) + e - 53;  // place of its lowest bit
    for (int i = 0; i < 53; i++) if (bits >> i & 1) p.v[(at + i) / 32] |= 1u << (at + i) % 32;
    add_fixed(&third, &p, parts[k] > 0);
  }
  bool negative = third.v[LIMBS - 1] >> 31;
  if (negative) { Fixed z = {{0}}; add_fixed(&z, &third, true); third = z; }
  ln2_rest = top_of(&third).h * (negative ? -1 : 1);
}

// ---- functions ---------------------------------------------------------------------------------------------
// exp(x.h + x.l) = result * 2^*k
static Two exact_exp(Two x, int *k) {
  double n = nearbyint(x.h / ln2_first.h);
  Two r = {x.h, x.l};
  r = add2(r, minus2(product2(n, ln2_first.h)));
  r = add2(r, minus2(product2(n, ln2_first.l)));
  r = add2(r, (Two){-n * ln2_rest, 0});
  r = power_of_2(r, -8);
  Two e = {0, 0};                        // exp(r) - 1 by its series, then doubled eight times
  for (int i = 12; i >= 1; i--) e = over2(mul2(r, add2((Two){1, 0}, e)), i);
  for (int i = 0; i < 8; i++) e = add2(power_of_2(e, 1), mul2(e, e));
  *k = (int)n;
  return add2((Two){1, 0}, e);
}

static Two exact_log(double x) {
  if (fabs(x - 1) < 0x1p-9) {            // x - 1 has no error, the series keeps the relative one
    Two f = {x - 1, 0}, s = {0, 0};
    for (int i = 14; i >= 1; i--) s = add2(over2((Two){1, 0}, i), minus2(mul2(f, s)));
    return mul2(f, s);
  }
  int e, k;
  double m = frexp(x, &e), y = log(m);
  if (m < 0.70710678) { m *= 2; e--; y = log(m); }
  Two p = exact_exp((Two){y, 0}, &k);
  p = power_of_2(p, k);
  // log m = y + log(m / p)
  Two d = add2((Two){m, 0}, minus2(p));
  d = scale2(d, 1 / p.h);
  Two l = add2((Two){y, 0}, add2(d, (Two){-0.5 * d.h * d.h, 0}));
  Two t = add2(product2(e, ln2_first.h), add2(product2(e, ln2_first.l), (Two){e * ln2_rest, 0}));
  return add2(t, l);
}

static u64 bits_at(const u32 *v, int count, int from) { // 64 bits, bit `from` is the lowest
  u64 r = 0;
  for (int i = 0; i < 64; i++) { int at = from + i; if (at >= 0 && at < 32 * count && v[at / 32] >> at % 32 & 1) r |= 1ull << i; }
  return r;
}

// |x| = n pi/2 + result
static Two exact_reduce(double x, int *n) {
  x = fabs(x);
  if (x < 0x1p-20) { *n = 0; return (Two){x, 0}; }
  int e;
  u64 m = (u64)ldexp(frexp(x, &e), 53);
  e -= 53;                               // x = m 2^e
  u32 p[LIMBS + 2] = {0};
  u64 carry = 0;
  for (int i = 0; i < LIMBS; i++) { carry += (u64)two_over_pi.v[i] * (u32)m; p[i] = (u32)carry; carry >>= 32; }
  p[LIMBS] = (u32)carry;
  carry = 0;
  for (int i = 0; i <= LIMBS; i++) { carry += (u64)p[i + 1] + (i < LIMBS ? (u64)two_over_pi.v[i] * (u32)(m >> 32) : 0); p[i + 1] = (u32)carry; carry >>= 32; }
  int point = 32 * (LIMBS - 1) - e;      // bits below this one are the fraction
  u64 whole = bits_at(p, LIMBS + 2, point), f[3];
  for (int i = 0; i < 3; i++) f[i] = bits_at(p, LIMBS + 2, point - 64 * (i + 1));
  bool up = f[0] >> 63;
  *n = (int)((whole + up) & 3);
  if (up) { for (int i = 0; i < 3; i++) f[i] = ~f[i]; }  // 1 - f, less 2^-192
  Two r = {0, 0};
  for (int i = 2; i >= 0; i--) { r = add2(r, (Two){ldexp((double)(f[i] & 0xffffffff), -64 * i - 64), 0}); r = add2(r, (Two){ldexp((double)(f[i] >> 32), -64 * i - 32), 0}); }
  r = mul2(r, half_pi);
  return up ? minus2(r) : r;
}

// sin r = r (1 - z/(2 3) (1 - z/(4 5) (...))), cos r = 1 - z/(1 2) (1 - z/(3 4) (...)), z = r^2
static Two exact_series(Two r, bool cosine) {
  Two z = minus2(mul2(r, r)), s = {1, 0};
  for (int i = 14; i >= 1; i--) { int a = 2 * i - cosine; s = add2((Two){1, 0}, over2(mul2(z, s), (double)a * (a + 1))); }
  return cosine ? s : mul2(s, r);
}

static Two exact_sin(double x) {
  int n;
  Two r = exact_reduce(x, &n);
  r = exact_series(r, n & 1);
  return (n & 2) != 0 != (x < 0) ? minus2(r) : r;
}

static Two exact_cos(double x) {
  int n;
  Two r = exact_reduce(x, &n);
  r = exact_series(r, !(n & 1));
  return ((n + 1) & 2) != 0 ? minus2(r) : r;
}

// x > 0: x^y = result * 2^*k
static Two exact_pow(double x, double y, int *k) {
  Two l = exact_log(x);
  return exact_exp(add2(product2(l.h, y), product2(l.l, y)), k);
}
