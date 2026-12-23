// Matrix times vector: every element must have the bits of the dot product of its row, on
// both units. test_reduce.c has checked the dot products against plain C.
#include "harness.h"

#define DECLARE(T, t, dot) T dot(const void *, const void *, long); void rk_gemv_##t(void); void rk_gemv_##t##_neon(void);
DECLARE(float, f32, rk_dot_f32)
DECLARE(double, f64, rk_dot_f64)
DECLARE(float, f16, rk_dot_f16_f32)
DECLARE(float, bf16, rk_dot_bf16_f32)

#define TEST(A, X, t, dot, RANDOM) static void test_##t(long m, long n, long extra, int kind) { \
  long lda = n + extra; \
  Guarded a = guarded(((m - 1) * lda + n) * sizeof(A), below(2)), x = guarded(n * sizeof(X), below(2)), y = guarded(m * sizeof(X), below(2)); \
  A *pa = (A *)a.p; X *px = (X *)x.p, *py = (X *)y.p; \
  for (long i = 0; i < (m - 1) * lda + n; i++) pa[i] = RANDOM; \
  for (long i = 0; i < n; i++) px[i] = kind == 1 ? 1 : (X)(unit() - 0.5); \
  for (int neon = 0; neon < 2; neon++) { \
    memset(py, 0x55, m * sizeof(X)); \
    CALL((neon ? rk_gemv_##t##_neon : rk_gemv_##t), m, n, P(pa), lda, P(px), P(py)); \
    for (long i = 0; i < m; i++) { X w = dot(pa + i * lda, px, n); \
      bool ok = !memcmp(&w, py + i, sizeof w) || (w != w && py[i] != py[i]); \
      CHECK(ok, "gemv " #t " m=%ld n=%ld lda=%ld neon %d kind %d row %ld: %.9g, not %.9g", m, n, lda, neon, kind, i, (double)py[i], (double)w); if (!ok) break; } } \
  drop(a); drop(x); drop(y); }

static u16 half(int kind, bool brain) {
  if (kind == 1) return 0x8000;
  if (kind == 2) return (u16)rnd();
  float f = (float)(unit() - 0.5);
  if (brain) { u32 b; memcpy(&b, &f, 4); return b >> 16; }
  _Float16 q = (_Float16)f; u16 h; memcpy(&h, &q, 2); return h;
}
TEST(float, float, f32, rk_dot_f32, (kind == 1 ? -0.0f : (float)(unit() - 0.5)))
TEST(double, double, f64, rk_dot_f64, (kind == 1 ? -0.0 : unit() - 0.5))
TEST(u16, float, f16, rk_dot_f16_f32, half(kind, false))
TEST(u16, float, bf16, rk_dot_bf16_f32, half(kind, true))

i64 rk_dot_i8(const i8 *, const i8 *, long); i64 rk_dot_i8_neon(const i8 *, const i8 *, long); void rk_gemv_i8(void); void rk_gemv_i8_neon(void);

static i8 byte(int kind) { return kind == 1 ? -128 : (i8)rnd(); }

static void test_i8(long m, long n, long extra, int kind) {
  long lda = n + extra;
  Guarded a = guarded(m ? (m - 1) * lda + n : 0, below(2)), x = guarded(n, below(2)), y = guarded(m * 4, below(2));
  i8 *pa = (i8 *)a.p, *px = (i8 *)x.p;
  for (long i = 0; i < (m ? (m - 1) * lda + n : 0); i++) pa[i] = byte(kind);
  for (long i = 0; i < n; i++) px[i] = byte(kind);
  i64 *want = malloc((m + 1) * 8);
  for (long i = 0; i < m; i++) { want[i] = 0; for (long j = 0; j < n; j++) want[i] += (i64)pa[i * lda + j] * px[j]; }
  for (int neon = 0; neon < 2; neon++) {
    memset(y.p, 0x55, m * 4);
    CALL((neon ? rk_gemv_i8_neon : rk_gemv_i8), m, n, P(pa), lda, P(px), P(y.p));
    for (long i = 0; i < m; i++) {
      CHECK(((i32 *)y.p)[i] == (i32)want[i], "gemv i8 m=%ld n=%ld neon %d kind %d row %ld: %d, not %d", m, n, neon, kind, i, ((i32 *)y.p)[i], (i32)want[i]);
      if (i < 3) { i64 d = (i64)CALL((neon ? rk_dot_i8_neon : rk_dot_i8), P(pa + i * lda), P(px), n).x0; CHECK(d == want[i], "dot i8 n=%ld neon %d kind %d: %lld, not %lld", n, neon, kind, d, want[i]); }
    }
  }
  drop(a), drop(x), drop(y), free(want);
}

int main(void) {
  rk_features();
  for (int r = 0; r < 1500; r++) {
    long m = 1 + below(r % 4 ? 40 : 130), n = 1 + below(r % 3 ? 300 : 1500), extra = below(2) * below(40);
    int kind = r % 10 == 0 ? 1 : r % 10 == 1 ? 2 : 0;
    test_f32(m, n, extra, kind); test_f64(m, n, extra, kind); test_f16(m, n, extra, kind); test_bf16(m, n, extra, kind);
  }
  for (int r = 0; r < 6; r++) { long m = 1 + below(20), n = 16380 + below(9); test_f32(m, n, 0, 0); test_f64(m, n, 0, 0); test_f16(m, n, 0, 0); test_bf16(m, n, 0, 0); }
  for (int r = 0; r < 1200; r++) test_i8(below(r % 4 ? 40 : 130), below(r % 3 ? 300 : 3000), below(2) * below(40), r % 7 == 0);
  test_i8(3, 4096, 0, 1); test_i8(17, 16384, 0, 1); test_i8(17, 16385, 7, 1); test_i8(2, (3 << 20) + 77, 0, 1); test_i8(1, 1 << 20, 0, 0);
  test_f32(3, 70000, 0, 0); test_f64(2, 70000, 0, 0); test_f16(2, 40000, 0, 0);
  test_f32(5, 1, 0, 0); test_f64(1, 1, 3, 0);
  u32 y = 7; CALL(rk_gemv_f32, 0, 5, 0, 0, 0, P(&y)); CHECK(y == 7, "no rows, no result");
  CALL(rk_gemv_f32, 1, 0, 0, 0, 0, P(&y)); CHECK(y == 0x80000000u, "a row without columns gives -0");
  return finish("gemv");
}
