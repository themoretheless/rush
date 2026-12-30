// Four translated rectangles, including the last partial group and a
// NaN whose payload must cause replay by the original checked loops.
#include "interruptions.h"

typedef struct {
  long h, w, bytes;
  double *out;
  const double *a, *b, *c, *d;
  double scale;
} Shifted;
long rt_shifted_sum_f64(const Shifted *);

static void check(long h, long w, long padding, bool end, double scale) {
  long stride = w + padding, n = (h - 1) * stride + w;
  Guarded g = guarded((n + 9) * sizeof(double), end);
  Guarded dst = guarded(n * sizeof(double), end);
  double *a = (double *)g.p, *out = (double *)dst.p;
  Shifted q = {h, w, stride * 8, out, a + 8, a + 2, a, a + 9, scale};
  for (long i = 0; i < n + 9; i++) a[i] = unit() - 0.5;
  for (long i = 0; i < 10; i++) a[i] = -0.0;
  a[12] = 0x1p-1074;
  a[17] = -DBL_MAX;
  for (long i = 0; i < n; i++) out[i] = 17.0;
  CHECK(CALL(rt_shifted_sum_f64, P(&q)).x0 == 1, "%ld x %ld declined", h, w);
  for (long i = 0; i < n; i++) {
    double ref = i % stride < w ? (a[i + 8] + a[i + 2] + a[i] + a[i + 9]) * scale : 17.0;
    CHECK(!memcmp(&ref, out + i, 8), "%ld x %ld stride %ld at %ld", h, w, stride, i);
  }
  u64 bad = 0xfff8000000000142ull;
  memcpy(a + n + 8, &bad, 8);
  CHECK(rt_shifted_sum_f64(&q) == 0, "last lane lost a NaN, width %ld", w);
  drop(g);
  drop(dst);
}

static void interruptions(void) {
  static double a[256 * 256], b[256 * 256], ref[256 * 256];
  for (long i = 0; i < 256 * 256; i++) a[i] = unit() - 0.5;
  for (long y = 1; y < 255; y++) for (long x = 1; x < 255; x++) {
    long i = y * 256 + x;
    ref[i] = (a[i - 256] + a[i + 256] + a[i - 1] + a[i + 1]) * 0.25;
  }
  Shifted q = {254, 254, 2048, b + 257, a + 1, a + 513, a + 256, a + 258, 0.25};
  Alarm save;
  start_alarm(&save);
  for (int i = 0; i < 2048; i++) {
    memset(b, 0, sizeof b);
    CHECK(rt_shifted_sum_f64(&q) == 1 && !memcmp(ref, b, sizeof b), "interruption at round %d", i);
  }
  stop_alarm(&save);
}

int main(void) {
  // A timer tick can already be in flight when the timer is disarmed.
  // Between checks this standalone test has no consumer for it.
  signal(SIGALRM, SIG_IGN);
  u64 caps = rk_features();
  rk_features_set(caps & ~1ull);
  double a[96] = {0}, b[96] = {1};
  Shifted q = {1, 96, 768, b, a, a, a, a, 0.25};
  CHECK(rt_shifted_sum_f64(&q) == 0 && b[0] == 1, "no matrix unit");
  rk_features_set(caps);
  if (caps & 1) {
    for (long w = 96; w < 162; w++) {
      check(3, w, 0, false, 0.25);
      check(37, w, below(41), true, -0.419);
    }
    check(139, 257, 0, true, -0.0);
    interruptions();
  }
  return finish("shifted");
}
