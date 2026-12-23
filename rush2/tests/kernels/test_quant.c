// Quantised blocks against plain C: decoding as in ggml, exact block sums, a chain of fused
// multiply-adds over the blocks. Every bit has to agree.
#include "harness.h"

#define EACH(X) X(q8_0, 32, 34) X(q4_0, 32, 18) X(q4_k, 256, 144) X(q6_k, 256, 210)
#define DECLARE(t, block, bytes) void rk_gemv_##t(void); void rk_dequant_##t(void);
EACH(DECLARE)
void rk_act32(void); void rk_act256(void);
long rk_act32_bytes(long), rk_act256_bytes(long);

static float half(const u8 *p) { __fp16 h; memcpy(&h, p, 2); return h; }

// A block as integers: weight = scale[group] * q - minimum[group], all times d and dmin
typedef struct { float d, dmin; int group, scale[16], minimum[16], q[256]; } Block;

static Block decode_q8_0(const u8 *b) { Block o = {half(b), 0, 32, {1}}; for (int i = 0; i < 32; i++) o.q[i] = (i8)b[2 + i]; return o; }
static Block decode_q4_0(const u8 *b) { Block o = {half(b), 0, 32, {1}}; for (int i = 0; i < 32; i++) o.q[i] = (b[2 + i % 16] >> (i < 16 ? 0 : 4) & 15) - 8; return o; }
static Block decode_q4_k(const u8 *b) {
  Block o = {half(b), half(b + 2), 32};
  const u8 *s = b + 4;
  for (int g = 0; g < 8; g++) {
    o.scale[g] = g < 4 ? s[g] & 63 : (s[g + 4] & 15) | (s[g - 4] >> 6) << 4;
    o.minimum[g] = g < 4 ? s[g + 4] & 63 : (s[g + 4] >> 4) | (s[g] >> 6) << 4;
    for (int i = 0; i < 32; i++) o.q[32 * g + i] = b[16 + g / 2 * 32 + i] >> (g & 1 ? 4 : 0) & 15;
  }
  return o;
}
static Block decode_q6_k(const u8 *b) {
  Block o = {half(b + 208), 0, 16};
  for (int g = 0; g < 16; g++) o.scale[g] = (i8)b[192 + g];
  for (int i = 0; i < 256; i++) {
    int part = i / 128, run = i / 32 % 4, at = i % 32;
    int low = b[64 * part + 32 * (run & 1) + at] >> (run & 2 ? 4 : 0) & 15, high = b[128 + 32 * part + at] >> 2 * run & 3;
    o.q[i] = (low | high << 4) - 32;
  }
  return o;
}

static float random_x(int kind) { return kind == 0 ? (float)(unit() * 2 - 1) : kind == 1 ? (float)ldexp(unit() - 0.5, (int)below(40) - 20) : kind == 2 ? 0 : kind == 3 && below(50) == 0 ? NAN : kind == 4 && below(50) == 0 ? INFINITY : (float)below(9) - 4; }

static void random_block(u8 *b, int bytes, int d_at) {
  for (int i = 0; i < bytes; i++) b[i] = (u8)rnd();
  __fp16 d = (__fp16)(unit() * 0.02 - 0.01), dmin = (__fp16)(unit() * 0.02);
  memcpy(b + d_at, &d, 2);
  if (d_at == 0 && bytes == 144) memcpy(b + 2, &dmin, 2);
}

// The vector as the kernels want it, by definition
typedef struct { int *q; float *dx; } Vector;
static Vector quantise(const float *x, long n, int block) {
  long all = (n + block - 1) / block * block;
  Vector v = {calloc(all + 1, 4), calloc(all / block + 1, 4)};
  for (long b = 0; b < all / block; b++) {
    float most = 0;
    for (int i = 0; i < block && b * block + i < n; i++) { float a = fabsf(x[b * block + i]); most = most != most || a <= most ? most : a; }
    v.dx[b] = most / 127;
    float inverse = 127 / most;
    for (int i = 0; i < block; i++) { float p = b * block + i < n ? x[b * block + i] * inverse : 0; float r = p != p ? 0 : rintf(p); v.q[b * block + i] = r > 127 ? 127 : r < -128 ? -128 : (int)r; }
  }
  return v;
}

static bool same(float a, float b) { return !memcmp(&a, &b, 4) || (a != a && b != b); }

static void test_vector(void *fn, const char *name, long (*bytes)(long), int block, long n, int kind) {
  long all = (n + block - 1) / block * block;
  Guarded x = guarded(n * 4, true), act = guarded(bytes(n), true);
  for (long i = 0; i < n; i++) ((float *)x.p)[i] = random_x(kind);
  call_n(name, fn, 0, 0, (u64[]){P(x.p), n, P(act.p)}, 3);
  Vector v = quantise((float *)x.p, n, block);
  bool ok = true;
  for (long i = 0; i < all; i++) ok &= (i8)act.p[i] == v.q[i];
  for (long b = 0; b < all / block; b++) ok &= same(((float *)(act.p + all))[b], v.dx[b]);
  const u8 *sums = act.p + all + all / block * 4;
  if (block == 32) for (long b = 0; b < all / 32; b++) { int s = 0; for (int i = 0; i < 32; i++) s += v.q[32 * b + i]; ok &= ((i32 *)sums)[b] == -8 * s; }
  else for (long b = 0; b < all / 16; b++) { int s = 0; for (int i = 0; i < 16; i++) s += v.q[16 * b + i]; ok &= ((int16_t *)sums)[b] == s; }
  CHECK(ok, "%s n=%ld kind=%d", name, n, kind);
  drop(x), drop(act), free(v.q), free(v.dx);
}

#define TEST(t, block, bytes) static void test_##t(long m, long blocks, long gap, int kind) { \
  long n = blocks * block, stride = blocks * bytes + gap; \
  Guarded a = guarded(m ? (m - 1) * stride + blocks * bytes : 0, below(2)), x = guarded(n * 4, true), act = guarded(rk_act##block##_bytes(n), true), y = guarded(m * 4, true), w = guarded(n * 4, true); \
  for (long i = 0; i < m; i++) for (long b = 0; b < blocks; b++) random_block(a.p + i * stride + b * bytes, bytes, bytes == 210 ? 208 : 0); \
  for (long i = 0; i < n; i++) ((float *)x.p)[i] = random_x(kind); \
  CALL(rk_act##block, P(x.p), n, P(act.p)); \
  Vector v = quantise((float *)x.p, n, block); \
  CALL(rk_gemv_##t, m, n, P(a.p), stride, P(act.p), P(y.p)); \
  for (long i = 0; i < m; i++) { \
    float s = 0; bool ok = true; \
    CALL(rk_dequant_##t, P(a.p + i * stride), P(w.p), n); \
    for (long b = 0; b < blocks; b++) { \
      Block k = decode_##t(a.p + i * stride + b * bytes); int sum = 0, least = 0; \
      for (int j = 0; j < block; j++) { \
        int g = j / k.group; sum += k.scale[g] * k.q[j] * v.q[b * block + j]; least += k.minimum[g] * v.q[b * block + j]; \
        volatile float scaled = k.d * (float)k.scale[g], p = scaled * (float)k.q[j], lowest = k.dmin * (float)k.minimum[g]; \
        ok &= same(((float *)w.p)[b * block + j], block == 256 && bytes == 144 ? p - lowest : p); } \
      s = __builtin_fmaf((float)sum, k.d * v.dx[b], s); \
      if (bytes == 144) s = __builtin_fmaf((float)least, -(k.dmin * v.dx[b]), s); \
    } \
    CHECK(ok, "dequant " #t " row %ld", i); \
    CHECK(same(((float *)y.p)[i], s), "gemv " #t " m=%ld n=%ld kind=%d row %ld: %.9g, should be %.9g", m, n, kind, i, ((float *)y.p)[i], s); \
  } \
  drop(a), drop(x), drop(act), drop(y), drop(w), free(v.q), free(v.dx); }
EACH(TEST)

int main(void) {
  rk_features();
  for (long n = 0; n < 700; n += n < 70 ? 1 : 1 + below(60)) for (int kind = 0; kind < 6; kind++) test_vector((void *)rk_act32, "act32", rk_act32_bytes, 32, n, kind), test_vector((void *)rk_act256, "act256", rk_act256_bytes, 256, n, kind);
#define RUN(t, block, bytes) for (int r = 0; r < 400; r++) test_##t(below(11), below(r % 9 ? 6 : 40), below(3) * below(40), r % 6);
  EACH(RUN)
  return finish("quant");
}
