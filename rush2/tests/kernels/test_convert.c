// Conversions of arrays: every value of the small types, all f32 for the colours (or a dense
// sample), every length up to 300 between guard pages.
#include "harness.h"

typedef __fp16 f16;

#define CONVERSIONS(X) \
  X(rk_f16_to_f32, u16, u32) X(rk_f16_to_f32_neon, u16, u32) \
  X(rk_bf16_to_f32, u16, u32) X(rk_bf16_to_f32_neon, u16, u32) \
  X(rk_f32_to_f16, u32, u16) X(rk_f32_to_f16_neon, u32, u16) \
  X(rk_f32_to_bf16, u32, u16) X(rk_f32_to_bf16_neon, u32, u16) \
  X(rk_i8_to_f32, u8, u32) X(rk_u8_to_f32, u8, u32) \
  X(rk_f32_to_i8, u32, u8) X(rk_f32_to_u8, u32, u8)
#define DECLARE(name, in, out) void name(const void *, void *, long, ...);
CONVERSIONS(DECLARE)
void rk_rgba8_to_linear(const void *, void *, long);
void rk_linear_to_rgba8(const void *, void *, long);

static float value(u32 b) { float f; memcpy(&f, &b, 4); return f; }
static u32 bits(float f) { u32 b; memcpy(&b, &f, 4); return b; }

// ---- references ------------------------------------------------------------------------------
static bool nan16(u32 b, int fraction) { return (b & 0x7fff) > (u32)(((1 << (15 - fraction)) - 1) << fraction); }

static u32 ref_rk_f16_to_f32(u32 b, float s) {
  int e = b >> 10 & 31, m = b & 1023;
  double v = e == 31 ? (m ? NAN : INFINITY) : e ? ldexp(1024 + m, e - 25) : ldexp(m, -24);
  return bits((float)(b >> 15 ? -v : v));
}
static u32 ref_rk_bf16_to_f32(u32 b, float s) { return b << 16; }

// Nearest value with `fraction` bits below the point and the given exponent range, ties to even
static u32 narrow(u32 b, int fraction, int exponent_bits) {
  float f = value(b);
  u32 sign = b >> 31 << 15, top = ((1u << exponent_bits) - 1) << fraction;
  if (f != f) return sign | top | 1u << (fraction - 1);
  int bias = (1 << (exponent_bits - 1)) - 1, e;
  double a = fabs((double)f);
  if (a == INFINITY) return sign | top;
  if (a == 0) return sign;
  frexp(a, &e);
  e = e - 1 < 1 - bias ? 1 - bias : e - 1;
  double units = ldexp(a, fraction - e), down = floor(units), rest = units - down;
  u64 n = (u64)down + (rest > 0.5 || (rest == 0.5 && ((u64)down & 1)));
  u32 out = (u32)((u64)(e + bias - 1) << fraction) + (u32)n;      // the hidden bit adds one to the exponent
  return sign | (out > top ? top : out);
}
static u32 ref_rk_f32_to_f16(u32 b, float s) { return narrow(b, 10, 5); }
static u32 ref_rk_f32_to_bf16(u32 b, float s) { return narrow(b, 7, 8); }
static u32 ref_rk_i8_to_f32(u32 b, float s) { return bits((float)(i8)b * s); }
static u32 ref_rk_u8_to_f32(u32 b, float s) { return bits((float)(u8)b * s); }
static u32 to_integer(u32 b, float s, double lo, double hi) {
  volatile float p = value(b) * s;
  double r = p != p ? 0 : rint((double)p);
  return (u32)(i32)(r < lo ? lo : r > hi ? hi : r) & 255;
}
static u32 ref_rk_f32_to_i8(u32 b, float s) { return to_integer(b, s, -128, 127); }
static u32 ref_rk_f32_to_u8(u32 b, float s) { return to_integer(b, s, 0, 255); }
#define ref_rk_f16_to_f32_neon ref_rk_f16_to_f32
#define ref_rk_bf16_to_f32_neon ref_rk_bf16_to_f32
#define ref_rk_f32_to_f16_neon ref_rk_f32_to_f16
#define ref_rk_f32_to_bf16_neon ref_rk_f32_to_bf16

static bool same(u32 a, u32 b, int bytes, bool bf16) {
  if (a == b) return true;
  if (bytes == 4) return value(a) != value(a) && value(b) != value(b);
  if (bytes == 2) return bf16 ? nan16(a, 7) && nan16(b, 7) : nan16(a, 10) && nan16(b, 10);
  return false;
}

static u32 at(const void *p, long i, int bytes) { u32 v = 0; memcpy(&v, (const u8 *)p + i * bytes, bytes); return v; }

// Interesting f32: everywhere, near integers, near the range of the small types
static u32 some_f32(void) {
  switch (below(6)) {
    case 0: return (u32)rnd();
    case 1: return bits((float)(below(600) - 300) * 0.5f);
    case 2: return bits((float)ldexp((double)(below(1 << 13)) * 0.25, (int)below(30) - 28) * (rnd() & 1 ? 1 : -1));
    case 3: return bits((float)(65400 + below(300)));
    case 4: return ((u32)(rnd() & 0xffff0000u) | (0x8000 + (u32)below(3) - 1));
    default: return bits((float)(unit() * 300 - 150));
  }
}

typedef void (*Convert)(const void *, void *, long, ...);
typedef u32 (*Reference)(u32, float);

static void check_one(const char *name, void *fn, Reference ref, int in, int out, long n, bool end, float scale) {
  Guarded x = guarded(n * in, end), y = guarded(n * out + 64, false), z = guarded(n * out, end);
  for (long i = 0; i < n; i++) { u32 v = in == 4 ? some_f32() : (u32)rnd(); memcpy(x.p + i * in, &v, in); }
  memset(z.p, 0x5a, n * out);
  call_n(name, fn, (double[]){f32_bits(scale)}, 1, (u64[]){P(x.p), P(z.p), n}, 3);
  bool bf16 = strstr(name, "bf16") != 0;
  for (long i = 0; i < n; i++) {
    u32 want = ref(at(x.p, i, in), scale), got = at(z.p, i, out);
    CHECK(same(got, want, out, bf16), "%s n=%ld i=%ld in %08x: %08x, should be %08x", name, n, i, at(x.p, i, in), got, want);
  }
  drop(x), drop(y), drop(z);
}

// Every input of 8 and 16 bits; for f32 every value whose low bits matter
static void check_all_small(const char *name, void *fn, Reference ref, int in, int out) {
  long n = in == 1 ? 256 : 65536;
  u8 *x = malloc(n * in), *y = malloc(n * out);
  for (long i = 0; i < n; i++) memcpy(x + i * in, &i, in);
  float scales[] = {1, 1 / 255.0f, -3.7f, 1e-3f};
  for (int k = 0; k < 4; k++) {
    call_n(name, fn, (double[]){f32_bits(scales[k])}, 1, (u64[]){P(x), P(y), n}, 3);
    bool bf16 = strstr(name, "bf16") != 0;
    for (long i = 0; i < n; i++) CHECK(same(at(y, i, out), ref((u32)i, scales[k]), out, bf16), "%s in %lx: %08x, should be %08x", name, i, at(y, i, out), ref((u32)i, scales[k]));
  }
  free(x), free(y);
}

static void test_conversions(void) {
  static const long lengths[] = {511, 512, 513, 2047, 2048, 2049, 2111, 2112, 2300, 4099, 9000};
#define TEST(name, in, out) { \
  for (long n = 0; n <= 130; n++) for (int end = 0; end < 2; end++) check_one(#name, (void *)name, ref_##name, sizeof(in), sizeof(out), n, end, below(4) ? (float)(unit() * 4 - 2) : 1); \
  for (int i = 0; i < 11; i++) for (int end = 0; end < 2; end++) check_one(#name, (void *)name, ref_##name, sizeof(in), sizeof(out), lengths[i], end, 1.7f); \
  if (sizeof(in) < 4) check_all_small(#name, (void *)name, ref_##name, sizeof(in), sizeof(out)); }
  CONVERSIONS(TEST)
}

// ---- colours ------------------------------------------------------------------------------------
static double decode(double s) { return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4); }

static void test_colours(long step) {
  u8 codes[1024];
  float linear[1024];
  for (int i = 0; i < 1024; i++) codes[i] = (u8)(i / 4 + (i & 3) * 64);
  for (int n = 0; n <= 256; n += n < 9 ? 1 : 247) {
    Guarded x = guarded(n * 4, true), y = guarded(n * 16, true);
    memcpy(x.p, codes, n * 4);
    CALL(rk_rgba8_to_linear, P(x.p), P(y.p), n);
    if (n) memcpy(linear, y.p, n * 16);
    drop(x), drop(y);
  }
  for (int i = 0; i < 1024; i++) {
    double want = (i & 3) == 3 ? codes[i] / 255.0 : decode(codes[i] / 255.0);
    CHECK(fabs(linear[i] - want) <= want * 0x1p-24 * 1.01, "decode %d channel %d: %g, should be %g", codes[i], i & 3, linear[i], want);
  }
  u8 back[1024];
  CALL(rk_linear_to_rgba8, P(linear), P(back), 256);
  for (int i = 0; i < 1024; i++) CHECK(back[i] == codes[i], "round trip of %d gives %d", codes[i], back[i]);

  // the first value of every code, found by halving with the exact curve
  u32 first[257];
  first[0] = 0;
  for (int c = 1; c < 256; c++) {
    double edge = decode((c - 0.5) / 255);
    u32 b = bits((float)edge);
    while (value(b) >= edge) b--;
    while (value(b) < edge) b++;
    first[c] = b;
  }
  first[256] = 0x7f800001;
  enum { BLOCK = 1 << 16 };
  static float x[BLOCK * 4];
  static u8 y[BLOCK * 4];
  int code = 0;
  for (u64 b = 0; b <= 0x7f800000u; b += BLOCK * step) {
    u32 low = b > step * BLOCK ? (u32)b : (u32)b;
    for (long i = 0; i < BLOCK; i++) { u32 v = (u32)(low + i * step > 0x7f800000u ? 0x7f800000u : low + i * step); x[4 * i] = x[4 * i + 1] = x[4 * i + 2] = x[4 * i + 3] = value(v); }
    rk_linear_to_rgba8(x, y, BLOCK);
    for (long i = 0; i < BLOCK; i++) {
      u32 v = bits(x[4 * i]);
      while (code < 255 && v >= first[code + 1]) code++;
      float a = x[4 * i] > 1 ? 1 : x[4 * i];
      int alpha = (int)rintf(a * 255.0f);
      checks++;
      if (y[4 * i] != code || y[4 * i + 1] != code || y[4 * i + 2] != code || y[4 * i + 3] != alpha)
        FAIL("encode %g (%08x): %d %d %d %d, should be %d, alpha %d", x[4 * i], v, y[4 * i], y[4 * i + 1], y[4 * i + 2], y[4 * i + 3], code, alpha);
    }
  }
  // nothing, negative numbers, infinities, NaN, and lengths at the guard page
  float odd[] = {-0.0f, -1, -INFINITY, NAN, 2, INFINITY, -NAN, 1e-45f};
  u8 want[] = {0, 0, 0, 0, 255, 255, 0, 0};
  for (int n = 0; n <= 11; n++) {
    Guarded in = guarded(n * 16, true), out = guarded(n * 4, true);
    for (int i = 0; i < 4 * n; i++) ((float *)in.p)[i] = odd[(i + n) % 8];
    CALL(rk_linear_to_rgba8, P(in.p), P(out.p), n);
    for (int i = 0; i < 4 * n; i++) CHECK(out.p[i] == want[(i + n) % 8], "encode of %g gives %d", odd[(i + n) % 8], out.p[i]);
    drop(in), drop(out);
  }
}

int main(int argc, char **argv) {
  long step = argc > 1 ? atol(argv[1]) : 1;
  u64 all = rk_features();
  test_conversions();
  rk_features_set(0);
  test_conversions();
  rk_features_set(all);
  test_colours(step);
  return finish("convert");
}
