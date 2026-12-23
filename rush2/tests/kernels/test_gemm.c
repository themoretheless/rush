// Matrix products against plain C that follows the definition: every element is one chain of
// fused multiply-adds, from zero or from C. Bits must be the same on both units, for the whole
// product and for one put together from the pieces for threads.
#include "harness.h"

#define DECLARE(t) \
  void rk_gemm_##t(void); long rk_gemm_##t##_work(long, long, long); long rk_gemm_##t##_next_k(long); \
  long rk_gemm_##t##_pack_a_bytes(long, long), rk_gemm_##t##_pack_b_bytes(long, long); \
  void rk_gemm_##t##_pack_a(void); void rk_gemm_##t##_pack_b(void); void rk_gemm_##t##_block(void); void rk_gemm_##t##_block_neon(void);
DECLARE(f32) DECLARE(f64) DECLARE(i8)
#define DECLARE_TURNED(t) void rk_gemm_##t##_t(void), rk_gemm_##t##_pack_a_t(void), rk_gemm_##t##_pack_b_t(void); long rk_gemm_##t##_t_work(long, long, long);
DECLARE_TURNED(f32) DECLARE_TURNED(f64) DECLARE_TURNED(i8)
void rk_transpose_32(void); void rk_transpose_64(void);
void rk_ger_f32(void); long rk_ger_f32_work(long, long); void rk_ger_f64(void); long rk_ger_f64_work(long, long);
static u64 all;

static float same_kind_f32(void) { int r = below(400); return r == 0 ? INFINITY : r == 1 ? 1e-41f : r == 2 ? -0.0f : (float)(unit() * 2 - 1); }
static double same_kind_f64(void) { int r = below(400); return r == 0 ? -INFINITY : r == 1 ? 3e-310 : r == 2 ? -0.0 : unit() * 2 - 1; }

#define FLOAT_REFERENCE(T, t, FMA) \
static void reference_##t(long m, long n, long k, const T *a, long lda, const T *b, long ldb, T *c, long ldc, bool add) { \
  for (long i = 0; i < m; i++) { \
    T *row = c + i * ldc; \
    if (!add) for (long j = 0; j < n; j++) row[j] = 0; \
    for (long l = 0; l < k; l++) for (long j = 0; j < n; j++) row[j] = FMA(a[i * lda + l], b[l * ldb + j], row[j]); } }
FLOAT_REFERENCE(float, f32, __builtin_fmaf)
FLOAT_REFERENCE(double, f64, __builtin_fma)
static void reference_i8(long m, long n, long k, const i8 *a, long lda, const i8 *b, long ldb, i32 *c, long ldc, bool add) {
  for (long i = 0; i < m; i++) for (long j = 0; j < n; j++) { u32 s = add ? c[i * ldc + j] : 0; for (long l = 0; l < k; l++) s += (i32)a[i * lda + l] * b[l * ldb + j]; c[i * ldc + j] = s; }
}

typedef struct { long m, n, k, xa, xb, xc; bool add; int how; } Shape;     // how: 0 the matrix unit, 1 NEON, 2 pieces, 3 pieces on NEON

#define TEST(T, C, t, STEP, RANDOM, SAME) static void test_##t(Shape s) { \
  long m = s.m, n = s.n, k = s.k, lda = k + s.xa, ldb = n + s.xb, ldc = n + s.xc; \
  rk_features_set(s.how & 1 ? 0 : all); \
  Guarded a = guarded(((m - 1) * lda + k) * sizeof(T), below(2)), b = guarded(((k - 1) * ldb + n) * sizeof(T), below(2)), c = guarded(((m - 1) * ldc + n) * sizeof(C), below(2)); \
  T *pa = (T *)a.p, *pb = (T *)b.p; C *pc = (C *)c.p; long nc = (m - 1) * ldc + n; C *d = malloc(nc * sizeof(C)); \
  for (long i = 0; i < (m - 1) * lda + k; i++) pa[i] = RANDOM; \
  for (long i = 0; i < (k - 1) * ldb + n; i++) pb[i] = RANDOM; \
  for (long i = 0; i < nc; i++) d[i] = pc[i] = (C)RANDOM; \
  reference_##t(m, n, k, pa, lda, pb, ldb, d, ldc, s.add); \
  if (s.how < 2) { \
    Guarded w = guarded(rk_gemm_##t##_work(m, n, k), true); \
    CALL(rk_gemm_##t, m, n, k, P(pa), lda, P(pb), ldb, P(pc), ldc, s.add, P(w.p)); \
    drop(w); \
  } else for (long p = 0, q; p < k; p += q) { \
    q = rk_gemm_##t##_next_k(k - p); \
    if (!q) { FAIL("no next block"); break; } \
    Guarded ga = guarded(rk_gemm_##t##_pack_a_bytes(m, q), true), gb = guarded(rk_gemm_##t##_pack_b_bytes(q, n), true); \
    long share = rk_gemm_##t##_pack_a_bytes(16, q), columns = 256 / sizeof(C), strip = rk_gemm_##t##_pack_b_bytes(q, columns); \
    for (long i = 0; i < m; i += 16) CALL(rk_gemm_##t##_pack_a, m - i < 16 ? m - i : 16, q, P(pa + i * lda + p), lda, P(ga.p + i / 16 * share)); \
    for (long j = 0; j < n; j += columns) CALL(rk_gemm_##t##_pack_b, q, n - j < columns ? n - j : columns, P(pb + p * ldb + j), ldb, P(gb.p + j / columns * strip)); \
    long mm = m > 16 ? below(m / 16) * 16 : 0, nn = n > columns ? below(n / columns) * columns : 0; \
    long at[2] = {0, mm}, rows[2] = {mm, m - mm}, to[2] = {0, nn}, wide[2] = {nn, n - nn}; \
    for (int i = 0; i < 2; i++) for (int j = 0; j < 2; j++) \
      CALL((s.how == 3 ? rk_gemm_##t##_block_neon : rk_gemm_##t##_block), rows[i], wide[j], q, P(ga.p + at[i] / 16 * share), P(gb.p + to[j] / columns * strip), s.add || p, P(pc + at[i] * ldc + to[j]), ldc); \
    drop(ga); drop(gb); \
  } \
  long bad = -1; for (long i = 0; i < nc; i++) if (!SAME(d[i], pc[i])) { bad = i; break; } \
  CHECK(bad < 0, "gemm " #t " how %d m=%ld n=%ld k=%ld add=%d lda=%ld ldb=%ld ldc=%ld: row %ld column %ld is %.9g, not %.9g", s.how, m, n, k, s.add, lda, ldb, ldc, bad / ldc, bad % ldc, (double)pc[bad], (double)d[bad]); \
  drop(a); drop(b); drop(c); free(d); }
static inline bool same_f32(float a, float b) { return !memcmp(&a, &b, 4) || (a != a && b != b); }
static inline bool same_f64(double a, double b) { return !memcmp(&a, &b, 8) || (a != a && b != b); }
static inline bool same_i32(i32 a, i32 b) { return a == b; }
TEST(float, float, f32, 1, same_kind_f32(), same_f32)
TEST(double, double, f64, 1, same_kind_f64(), same_f64)
TEST(i8, i32, i8, 4, ((int)(rnd() & 255) - 128), same_i32)

static void test_all(Shape s) { test_f32(s); test_f64(s); test_i8(s); }

// ---- operands stored the other way round: the same bits as with ordinary ones ----------------
#define TRANSPOSED(T, t, to, from, rows, cols, ldt, ldf) for (long i = 0; i < (rows); i++) for (long j = 0; j < (cols); j++) (to)[j * (ldt) + i] = (from)[i * (ldf) + j];
#define TEST_TURNED(T, C, t, RANDOM) static void test_turned_##t(Shape s) { \
  long m = s.m, n = s.n, k = s.k, lda = k + s.xa, ldb = n + s.xb, ldc = n + s.xc, ta = m + s.xc, tb = k + s.xa; \
  rk_features_set(s.how & 1 ? 0 : all); \
  T *a = malloc(m * lda * sizeof(T)), *b = malloc(k * ldb * sizeof(T)); \
  Guarded at = guarded(((k - 1) * ta + m) * sizeof(T), true), bt = guarded(((n - 1) * tb + k) * sizeof(T), true), c = guarded(((m - 1) * ldc + n) * sizeof(C), true), d = guarded(c.bytes, true); \
  T *pat = (T *)at.p, *pbt = (T *)bt.p; C *pc = (C *)c.p, *pd = (C *)d.p; long nc = (m - 1) * ldc + n; \
  for (long i = 0; i < m * lda; i++) a[i] = RANDOM; \
  for (long i = 0; i < k * ldb; i++) b[i] = RANDOM; \
  TRANSPOSED(T, t, pat, a, m, k, ta, lda) TRANSPOSED(T, t, pbt, b, k, n, tb, ldb) \
  void *w = malloc(rk_gemm_##t##_work(m, n, k) + 128); \
  for (int turned = 0; turned < 4; turned++) { \
    for (long i = 0; i < nc; i++) pd[i] = pc[i] = (C)RANDOM; \
    CALL(rk_gemm_##t, m, n, k, P(a), lda, P(b), ldb, P(pd), ldc, s.add, P(w)); \
    Guarded work = guarded(rk_gemm_##t##_t_work(m, n, k), true); \
    CALL(rk_gemm_##t##_t, m, n, k, P(turned & 1 ? pat : a), turned & 1 ? ta : lda, P(turned & 2 ? pbt : b), turned & 2 ? tb : ldb, P(pc), ldc, s.add, P(work.p), turned); \
    CHECK(!memcmp(pc, pd, nc * sizeof(C)), "gemm " #t " turned %d m=%ld n=%ld k=%ld add=%d how %d", turned, m, n, k, s.add, s.how); \
    drop(work); \
  } \
  size_t pa = rk_gemm_##t##_pack_a_bytes(m, k), pb = rk_gemm_##t##_pack_b_bytes(k, n); \
  Guarded x = guarded(pa, true), y = guarded(pa, true), u = guarded(pb, true), v = guarded(pb, true); \
  memset(y.p, 1, pa), memset(v.p, 1, pb); \
  CALL(rk_gemm_##t##_pack_a, m, k, P(a), lda, P(x.p)); CALL(rk_gemm_##t##_pack_a_t, m, k, P(pat), ta, P(y.p)); \
  CALL(rk_gemm_##t##_pack_b, k, n, P(b), ldb, P(u.p)); CALL(rk_gemm_##t##_pack_b_t, k, n, P(pbt), tb, P(v.p)); \
  CHECK(!memcmp(x.p, y.p, pa), "pack_a_t " #t " m=%ld k=%ld", m, k); CHECK(!memcmp(u.p, v.p, pb), "pack_b_t " #t " k=%ld n=%ld", k, n); \
  drop(x); drop(y); drop(u); drop(v); drop(at); drop(bt); drop(c); drop(d); free(a); free(b); free(w); }
TEST_TURNED(float, float, f32, ((float)(unit() * 2 - 1)))
TEST_TURNED(double, double, f64, (unit() * 2 - 1))
TEST_TURNED(i8, i32, i8, ((int)(rnd() & 255) - 128))

static void test_turned(void) {
  for (int r = 0; r < 260; r++) {
    Shape s = {1 + below(r % 3 ? 40 : 150), 1 + below(r % 3 ? 70 : 300), 1 + below(r % 3 ? 40 : 200), below(20), below(20), below(20), below(2), r % 2};
    if (r % 6 == 0) s.n = 1;
    if (r % 7 == 0) s.m = 1;
    if (r % 13 == 0) s.k = 1;
    if (r % 40 == 1) s.k += 1500;
    test_turned_f32(s); test_turned_f64(s); test_turned_i8(s);
  }
  for (int r = 0; r < 200; r++) {
    long m = below(100), n = below(100), lda = n + below(9), ldo = m + below(9);
    Guarded a = guarded(m ? ((m - 1) * lda + n) * 8 : 0, true), o = guarded(n ? ((n - 1) * ldo + m) * 8 : 0, true), o4 = guarded(n ? ((n - 1) * ldo + m) * 4 : 0, true), a4 = guarded(m ? ((m - 1) * lda + n) * 4 : 0, true);
    for (long i = 0; i < m; i++) for (long j = 0; j < n; j++) ((u64 *)a.p)[i * lda + j] = rnd(), ((u32 *)a4.p)[i * lda + j] = (u32)rnd();
    CALL(rk_transpose_64, m, n, P(a.p), lda, P(o.p), ldo);
    CALL(rk_transpose_32, m, n, P(a4.p), lda, P(o4.p), ldo);
    bool ok = true;
    for (long i = 0; i < m; i++) for (long j = 0; j < n; j++) ok &= ((u64 *)a.p)[i * lda + j] == ((u64 *)o.p)[j * ldo + i] && ((u32 *)a4.p)[i * lda + j] == ((u32 *)o4.p)[j * ldo + i];
    CHECK(ok, "transpose %ld x %ld", m, n);
    drop(a), drop(o), drop(a4), drop(o4);
  }
}

#define TEST_GER(T, t, FMA) static void test_ger_##t(long m, long n, bool add) { \
  long ldc = n + below(5); Guarded x = guarded(m * sizeof(T), true), y = guarded(n * sizeof(T), true), c = guarded(((m - 1) * ldc + n) * sizeof(T), true), w = guarded(rk_ger_##t##_work(m, n), true); \
  T *px = (T *)x.p, *py = (T *)y.p, *pc = (T *)c.p, *old = malloc(m * ldc * sizeof(T)); \
  for (long i = 0; i < m; i++) px[i] = (T)(unit() - 0.5); for (long j = 0; j < n; j++) py[j] = (T)(unit() - 0.5); for (long i = 0; i < (m - 1) * ldc + n; i++) old[i] = pc[i] = (T)unit(); \
  CALL(rk_ger_##t, m, n, P(px), P(py), P(pc), ldc, add, P(w.p)); \
  bool ok = true; for (long i = 0; i < m; i++) for (long j = 0; j < (i == m - 1 ? n : ldc); j++) { T want = j >= n ? old[i * ldc + j] : FMA(px[i], py[j], add ? old[i * ldc + j] : 0); ok &= pc[i * ldc + j] == want; } \
  CHECK(ok, "ger " #t " m=%ld n=%ld add=%d", m, n, add); drop(x), drop(y), drop(c), drop(w); free(old); }
TEST_GER(float, f32, __builtin_fmaf)
TEST_GER(double, f64, __builtin_fma)

// Nothing to do, or only C to clear
static void test_empty(void) {
  float c[12];
  for (int i = 0; i < 12; i++) c[i] = 1;
  CALL(rk_gemm_f32, 2, 3, 0, 0, 0, 0, 0, P(c), 5, 0, 0);
  for (int i = 0; i < 12; i++) CHECK(c[i] == (i < 3 || (i >= 5 && i < 8) ? 0 : 1), "k = 0 clears C, element %d", i);
  for (int i = 0; i < 12; i++) c[i] = 1;
  CALL(rk_gemm_f32, 2, 3, 0, 0, 0, 0, 0, P(c), 5, 1, 0);
  CALL(rk_gemm_f32, 0, 3, 4, 0, 0, 0, 0, P(c), 5, 0, 0);
  CALL(rk_gemm_f64, 2, 0, 4, 0, 0, 0, 0, P(c), 5, 0, 0);
  CALL(rk_gemm_i8, 2, 0, 4, 0, 0, 0, 0, P(c), 5, 0, 0);
  for (int i = 0; i < 12; i++) CHECK(c[i] == 1, "C stays when there is nothing to do");
  CHECK(rk_gemm_f32_work(0, 5, 5) == 0 && rk_gemm_f64_work(5, 5, 0) == 0 && rk_gemm_i8_next_k(0) == 0 && rk_gemm_f32_next_k(-3) == 0, "sizes of nothing");
}

int main(int argc, char **argv) {
  all = rk_features();
  if (argc > 1) seed ^= strtoull(argv[1], 0, 0) * 0x9E3779B97F4A7C15ull;
  test_empty();
  test_turned();
  for (int r = 0; r < 100; r++) test_ger_f32(1 + below(90), 1 + below(200), r & 1), test_ger_f64(1 + below(90), 1 + below(200), r & 1);
  for (long n = 1; n <= 20; n++) for (int how = 0; how < 4; how++) { test_all((Shape){n, n, n, 0, 0, 0, how & 1, how}); test_all((Shape){1 + below(20), n, 1 + below(20), below(3), below(3), below(3), below(2), how}); }
  for (int r = 0; r < 900; r++) {
    Shape s = {1 + below(r % 3 ? 70 : 200), 1 + below(r % 5 ? 140 : 300), 1 + below(r % 7 ? 80 : 300), below(3) * below(20), below(3) * below(20), below(3) * below(20), below(2), r % 4};
    if (r % 11 == 0) s.n = 1;
    if (r % 13 == 0) s.m = 1;
    if (r % 17 == 0) s.k = 1;
    // strides of B near multiples of 2 KiB take the path that packs
    if (r % 4 == 0 && s.n < 500) { s.xb = 512 * (1 + below(2)) - s.n + below(33) - 16; if (s.xb < 0) s.xb = 0; }
    test_all(s);
  }
  for (int r = 0; r < 12; r++) {
    Shape s = {1 + below(40), 1 + below(100), 1000 + below(4000), 0, 0, 0, below(2), r % 4};
    test_f32(s); test_f64(s); s.k *= 2; test_i8(s);
    test_all((Shape){48 + below(20), 1 + below(200), 700 + below(300), 0, 1024 - 200, 0, below(2), r % 2});
  }
  // wide products whose last block of k is the longest
  test_f32((Shape){3, 2100, 2500, 0, 0, 0, true, 0});
  test_f64((Shape){17, 1100, 1250, 0, 0, 0, false, 0});
  test_f32((Shape){2, 1100, 1500, 0, 0, 0, false, 1});
  test_i8((Shape){5, 1700, 6100, 0, 0, 0, true, 0});
  test_f32((Shape){70, 1111, 130, 0, 0, 0, true, 0});
  test_f32((Shape){300, 1, 700, 3, 5, 7, true, 0});
  return finish("gemm");
}
