// Reductions and maps against plain C that follows the definition word by word.
#include "harness.h"

#define DECLARE(T, t) \
  T rk_sum_##t(const T *, long); T rk_dot_##t(const T *, const T *, long); \
  void rk_sum_##t##_lanes(void); void rk_sum_##t##_lanes_neon(void); void rk_dot_##t##_lanes_neon(void); void rk_dot_##t##_lanes(void); void rk_lanes_add_##t(void); void rk_lanes_join_##t(void); \
  void rk_max_##t(void); void rk_min_##t(void); void rk_argmax_##t(void); void rk_argmin_##t(void); \
  void rk_axpy_##t(void); void rk_axpy_##t##_neon(void); void rk_scale_##t##_neon(void); void rk_add_##t##_neon(void); void rk_sub_##t##_neon(void); void rk_mul_##t##_neon(void); void rk_fma_##t##_neon(void); void rk_scale_##t(void); void rk_add_##t(void); void rk_sub_##t(void); void rk_mul_##t(void); void rk_fma_##t(void);
DECLARE(float, f32)
DECLARE(double, f64)

enum { BLOCK = 16384 };
static double nan64(Result r) { return r.v[0]; }

#define REFERENCE(T, t, FMA, UNPACK_RESULT, BITS) \
static void block_##t(const T *x, const T *y, long n, T *l) { \
  for (int i = 0; i < 32; i++) l[i] = (T)-0.0; \
  for (long i = 0; i < n; i++) l[i % 32] = y ? FMA(x[i], y[i], l[i % 32]) : l[i % 32] + x[i]; } \
/* lanes of blocks first..first+count of n elements, joined pairwise, neighbours first */ \
static void tree_##t(const T *x, const T *y, long n, long first, long width, T *l) { \
  if (width == 1) { long at = first * BLOCK; block_##t(x + at, y ? y + at : 0, n - at < BLOCK ? n - at : BLOCK, l); return; } \
  tree_##t(x, y, n, first, width / 2, l); \
  if ((first + width / 2) * BLOCK < n) { T r[32]; tree_##t(x, y, n, first + width / 2, width / 2, r); for (int i = 0; i < 32; i++) l[i] += r[i]; } } \
static void lanes_##t(const T *x, const T *y, long n, T *l) { long w = 1; while (w * BLOCK < n) w *= 2; tree_##t(x, y, n < 0 ? 0 : n, 0, w, l); } \
static T join_##t(T *l) { for (int w = 16; w; w /= 2) for (int j = 0; j < w; j++) l[j] += l[j + w]; return l[0]; } \
static bool same_##t(T a, T b) { return !memcmp(&a, &b, sizeof a) || (a != a && b != b); } \
\
static void sums_##t(long n, int kind) { \
  bool end = below(2); long room = n < 0 ? 0 : n; \
  Guarded gx = guarded(room * sizeof(T), end), gy = guarded(room * sizeof(T), below(2)), gl = guarded(32 * sizeof(T), end); \
  T *x = (T *)gx.p, *y = (T *)gy.p, l[32], one; \
  for (long i = 0; i < room; i++) { x[i] = kind == 1 ? (T)-0.0 : (T)(unit() - 0.5); y[i] = kind == 1 ? 1 : (T)(unit() - 0.5); if (kind == 2 && !below(9)) x[i] *= (T)1e9; } \
  if (kind == 3 && n > 0) x[below(n)] = (T)(below(2) ? NAN : INFINITY); \
  for (int dot = 0; dot < 2; dot++) { \
    lanes_##t(x, dot ? y : 0, n, l); \
    Result r = dot ? CALL(rk_dot_##t##_lanes, P(x), P(y), n, P(gl.p)) : CALL(rk_sum_##t##_lanes, P(x), n, P(gl.p)); (void)r; \
    for (int i = 0; i < 32; i++) CHECK(same_##t(l[i], ((T *)gl.p)[i]), "lane %d of %s " #t " n=%ld: %g, not %g", i, dot ? "dot" : "sum", n, (double)((T *)gl.p)[i], (double)l[i]); \
    T want = join_##t(l); \
    r = dot ? CALL(rk_dot_##t, P(x), P(y), n) : CALL(rk_sum_##t, P(x), n); one = UNPACK_RESULT(r); \
    CHECK(same_##t(one, want), "%s " #t " n=%ld: %.17g, not %.17g", dot ? "dot" : "sum", n, (double)one, (double)want); \
    r = CALL(rk_lanes_join_##t, P(gl.p)); one = UNPACK_RESULT(r); CHECK(same_##t(one, want), "join " #t); \
    dot ? CALL(rk_dot_##t##_lanes_neon, P(x), P(y), n, P(gl.p)) : CALL(rk_sum_##t##_lanes_neon, P(x), n, P(gl.p)); \
    r = CALL(rk_lanes_join_##t, P(gl.p)); one = UNPACK_RESULT(r); CHECK(same_##t(one, want), "NEON lanes " #t " n=%ld", n); \
  } \
  drop(gx); drop(gy); drop(gl); } \
\
static void extremes_##t(long n, int kind) { \
  Guarded g = guarded(n * sizeof(T), below(2)); T *x = (T *)g.p; \
  for (long i = 0; i < n; i++) x[i] = kind == 0 ? (T)(unit() - 0.5) : kind == 1 ? (T)below(3) : kind == 2 ? (T)-INFINITY : kind == 3 ? (T)INFINITY : kind == 4 ? (T)NAN : below(2) ? (T)0.0 : (T)-0.0; \
  if (kind < 2) for (long i = 0; i < n / 7; i++) x[below(n)] = (T)NAN; \
  T hi = (T)-INFINITY, lo = (T)INFINITY; long ihi = -1, ilo = -1; \
  for (long i = 0; i < n; i++) if (x[i] == x[i]) { \
    if (x[i] > hi || ihi < 0) ihi = i; if (x[i] < lo || ilo < 0) ilo = i; \
    if (x[i] > hi || (x[i] == hi && signbit(hi) && !signbit(x[i]))) hi = x[i]; if (x[i] < lo || (x[i] == lo && !signbit(lo) && signbit(x[i]))) lo = x[i]; } \
  Result r = CALL(rk_max_##t, P(x), n); CHECK(same_##t(UNPACK_RESULT(r), hi), "max " #t " n=%ld kind %d: %g, not %g", n, kind, (double)UNPACK_RESULT(r), (double)hi); \
  r = CALL(rk_min_##t, P(x), n); CHECK(same_##t(UNPACK_RESULT(r), lo), "min " #t " n=%ld kind %d: %g, not %g", n, kind, (double)UNPACK_RESULT(r), (double)lo); \
  r = CALL(rk_argmax_##t, P(x), n); CHECK((long)r.x0 == ihi, "argmax " #t " n=%ld kind %d: %ld, not %ld", n, kind, (long)r.x0, ihi); \
  r = CALL(rk_argmin_##t, P(x), n); CHECK((long)r.x0 == ilo, "argmin " #t " n=%ld kind %d: %ld, not %ld", n, kind, (long)r.x0, ilo); \
  drop(g); } \
\
static void maps_##t(long n, int place, bool neon) { \
  Guarded g[4]; T *p[4], *old[4]; \
  for (int i = 0; i < 4; i++) { g[i] = guarded(n * sizeof(T), below(2)); p[i] = (T *)g[i].p; old[i] = malloc(n * sizeof(T) + 1); } \
  T a = (T)(unit() * 3 - 1); \
  for (int op = 0; op < 6; op++) { \
    for (int i = 0; i < 4; i++) for (long j = 0; j < n; j++) old[i][j] = p[i][j] = (T)(unit() - 0.5); \
    T *x = p[0], *y = p[1], *z = p[2], *out = place < 3 ? p[place] : p[3], *w = malloc(n * sizeof(T) + 1); \
    if (op == 1 && place) out = p[3]; if (op >= 2 && op < 5 && place == 2) out = p[3]; \
    for (long j = 0; j < n; j++) { T u = old[0][j], v = old[1][j], q = old[2][j]; w[j] = op == 0 ? FMA(a, u, v) : op == 1 ? a * u : op == 2 ? u + v : op == 3 ? u - v : op == 4 ? u * v : FMA(u, v, q); } \
    if (op == 0) CALLF((neon ? rk_axpy_##t##_neon : rk_axpy_##t), (BITS(a)), P(x), P(y), n), out = y; \
    if (op == 1) CALLF((neon ? rk_scale_##t##_neon : rk_scale_##t), (BITS(a)), P(x), P(out), n); \
    if (op == 2) CALL((neon ? rk_add_##t##_neon : rk_add_##t), P(x), P(y), P(out), n); \
    if (op == 3) CALL((neon ? rk_sub_##t##_neon : rk_sub_##t), P(x), P(y), P(out), n); \
    if (op == 4) CALL((neon ? rk_mul_##t##_neon : rk_mul_##t), P(x), P(y), P(out), n); \
    if (op == 5) CALL((neon ? rk_fma_##t##_neon : rk_fma_##t), P(x), P(y), P(z), P(out), n); \
    CHECK(!memcmp(out, w, n * sizeof(T)), "map %d " #t " n=%ld place %d", op, n, place); \
    for (int i = 0; i < 4; i++) if (p[i] != out) CHECK(!memcmp(p[i], old[i], n * sizeof(T)), "map %d " #t " changed input %d", op, i); \
    free(w); } \
  for (int i = 0; i < 4; i++) { drop(g[i]); free(old[i]); } }

REFERENCE(float, f32, __builtin_fmaf, first_f32, f32_bits)
REFERENCE(double, f64, __builtin_fma, nan64, )

// Dot products of half precision arrays: like f32 after an exact conversion
float rk_dot_f16(const void *, const void *, long), rk_dot_bf16(const void *, const void *, long);
float rk_dot_f16_f32(const void *, const float *, long), rk_dot_bf16_f32(const void *, const float *, long);
void rk_dot_f16_lanes(void);
static float widen(u16 h, bool brain) { if (brain) { u32 b = (u32)h << 16; float f; memcpy(&f, &b, 4); return f; } _Float16 q; memcpy(&q, &h, 2); return (float)q; }
static u16 random_half(int kind, bool brain) {
  if (kind == 1) return 0x8000;
  if (kind == 2) return (u16)rnd();
  float f = (float)(unit() - 0.5);
  if (brain) { u32 b; memcpy(&b, &f, 4); return b >> 16; }
  _Float16 q = (_Float16)f; u16 h; memcpy(&h, &q, 2); return h;
}
static void halves(long n, int kind, bool brain) {
  Guarded gx = guarded(n * 2, below(2)), gy = guarded(n * 2, below(2)), gf = guarded(n * 4, below(2));
  u16 *x = (u16 *)gx.p, *y = (u16 *)gy.p; float *f = (float *)gf.p, *wx = malloc(n * 4 + 4), *wy = malloc(n * 4 + 4), l[32];
  for (long i = 0; i < n; i++) { x[i] = random_half(kind, brain); y[i] = kind == 1 ? 0 : random_half(kind, brain); f[i] = (float)(unit() - 0.5); wx[i] = widen(x[i], brain); wy[i] = widen(y[i], brain); }
  lanes_f32(wx, wy, n, l);
  float want = join_f32(l), got = first_f32(brain ? CALL(rk_dot_bf16, P(x), P(y), n) : CALL(rk_dot_f16, P(x), P(y), n));
  CHECK(same_f32(got, want), "dot of halves (brain %d) n=%ld kind %d: %g, not %g", brain, n, kind, got, want);
  lanes_f32(wx, f, n, l);
  want = join_f32(l), got = first_f32(brain ? CALL(rk_dot_bf16_f32, P(x), P(f), n) : CALL(rk_dot_f16_f32, P(x), P(f), n));
  CHECK(same_f32(got, want), "dot of halves and f32 (brain %d) n=%ld kind %d: %g, not %g", brain, n, kind, got, want);
  drop(gx); drop(gy); drop(gf); free(wx); free(wy);
}

int main(void) {
  u64 all = rk_features();
  for (int neon = 0; neon < 2; neon++) {
    rk_features_set(neon ? 0 : all);
    for (long n = -1; n < 200; n++) for (int kind = 0; kind < 4; kind++) { sums_f32(n, kind); sums_f64(n, kind); }
    for (int r = 0; r < 40; r++) { long n = below(4 * BLOCK); sums_f32(n, r % 4); sums_f64(n, r % 4); }
    for (int r = 0; r < 30; r++) { long n = (1 + below(33)) * BLOCK + (below(3) - 1) * below(70); sums_f32(n, r % 4); sums_f64(n, r % 4); }
  }
  rk_features_set(all);
  for (long n = 0; n < 140; n++) for (int kind = 0; kind < 3; kind++) { halves(n, kind, false); halves(n, kind, true); }
  for (int r = 0; r < 20; r++) { long n = below(5 * BLOCK); halves(n, r % 3, false); halves(n, r % 3, true); }
  for (long n = 0; n < 200; n++) for (int kind = 0; kind < 6; kind++) { extremes_f32(n, kind); extremes_f64(n, kind); }
  for (int r = 0; r < 300; r++) { long n = below(5000); extremes_f32(n, r % 6); extremes_f64(n, r % 6); }
  for (long n = 0; n < 140; n++) for (int place = 0; place < 4; place++) { maps_f32(n, place, below(2)); maps_f64(n, place, below(2)); }
  for (int r = 0; r < 300; r++) { long n = below(9000); maps_f32(n, r % 4, r % 8 > 3); maps_f64(n, r % 4, r % 8 > 3); }
  return finish("reduce");
}
