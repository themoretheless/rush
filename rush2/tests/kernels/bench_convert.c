// Conversions next to vImage and vDSP
#include <Accelerate/Accelerate.h>
#include "bench.h"

void rk_f16_to_f32(const void *, void *, long); void rk_f32_to_f16(const void *, void *, long);
void rk_f16_to_f32_neon(const void *, void *, long); void rk_f32_to_f16_neon(const void *, void *, long);
void rk_bf16_to_f32(const void *, void *, long); void rk_f32_to_bf16(const void *, void *, long);
void rk_i8_to_f32(const void *, void *, long, float); void rk_u8_to_f32(const void *, void *, long, float);
void rk_f32_to_i8(const void *, void *, long, float); void rk_f32_to_u8(const void *, void *, long, float);
void rk_rgba8_to_linear(const void *, void *, long); void rk_linear_to_rgba8(const void *, void *, long);

static vImage_Buffer row(void *p, long n, int bytes) { return (vImage_Buffer){p, 1, (vImagePixelCount)n, (size_t)(n * bytes)}; }

// What a careful C program does: tables for one way, powf for the other
static float table[256];
static void c_decode(const u8 *x, float *y, long n) { for (long i = 0; i < n; i++) { y[4 * i] = table[x[4 * i]], y[4 * i + 1] = table[x[4 * i + 1]], y[4 * i + 2] = table[x[4 * i + 2]], y[4 * i + 3] = x[4 * i + 3] * (1 / 255.0f); } }
static u8 c_code(float x) { x = x > 0 ? x : 0; x = x < 1 ? x : 1; float e = x <= 0.0031308f ? 12.92f * x : 1.055f * powf(x, 1 / 2.4f) - 0.055f; return (u8)(e * 255 + 0.5f); }
static void c_encode(const float *x, u8 *y, long n) { for (long i = 0; i < n; i++) { for (int c = 0; c < 3; c++) y[4 * i + c] = c_code(x[4 * i + c]); y[4 * i + 3] = (u8)(x[4 * i + 3] * 255 + 0.5f); } }

int main(int argc, char **argv) {
  if (argc > 1) budget = atof(argv[1]);
  skip_memory = argc > 2;
  fast_core();
  rk_features();
  big = aligned_alloc(PAGE, 300l << 20);
  memset(big, 1, 300l << 20);
  for (int i = 0; i < 256; i++) table[i] = i / 255.0f;
  head("conversions");
#define TWO(in, out) void *x = part(0, n * in), *y = part(1, n * in); vImage_Buffer from = row(x, n, in), to = row(y, n, out); float s = 0.25f; (void)s;
  ROW("f16 to f32", "vImage", 6, ({ TWO(2, 4) rk_f16_to_f32(x, y, n); }), ({ TWO(2, 4) vImageConvert_Planar16FtoPlanarF(&from, &to, kvImageDoNotTile); }));
  ROW("f16 to f32 NEON", "vImage", 6, ({ TWO(2, 4) rk_f16_to_f32_neon(x, y, n); }), ({ TWO(2, 4) vImageConvert_Planar16FtoPlanarF(&from, &to, kvImageDoNotTile); }));
  ROW("f32 to f16", "vImage", 6, ({ TWO(4, 2) rk_f32_to_f16(x, y, n); }), ({ TWO(4, 2) vImageConvert_PlanarFtoPlanar16F(&from, &to, kvImageDoNotTile); }));
  ROW("f32 to f16 NEON", "vImage", 6, ({ TWO(4, 2) rk_f32_to_f16_neon(x, y, n); }), ({ TWO(4, 2) vImageConvert_PlanarFtoPlanar16F(&from, &to, kvImageDoNotTile); }));
  ROW("bf16 to f32", "-", 6, ({ TWO(2, 4) rk_bf16_to_f32(x, y, n); }), ({ }));
  ROW("f32 to bf16", "-", 6, ({ TWO(4, 2) rk_f32_to_bf16(x, y, n); }), ({ }));
  ROW("i8 to f32", "vDSP_vflt8 + vsmul", 5, ({ TWO(1, 4) rk_i8_to_f32(x, y, n, s); }), ({ TWO(1, 4) vDSP_vflt8(x, 1, y, 1, n); vDSP_vsmul(y, 1, &s, y, 1, n); }));
  ROW("u8 to f32", "vImage", 5, ({ TWO(1, 4) rk_u8_to_f32(x, y, n, s); }), ({ TWO(1, 4) vImageConvert_Planar8toPlanarF(&from, &to, 1, 0, kvImageDoNotTile); }));
  ROW("f32 to u8", "vImage", 5, ({ TWO(4, 1) rk_f32_to_u8(x, y, n, s); }), ({ TWO(4, 1) vImageConvert_PlanarFtoPlanar8(&from, &to, 1, 0, kvImageDoNotTile); }));
  ROW("f32 to i8", "vDSP_vsmul + vfixr8", 5, ({ TWO(4, 1) rk_f32_to_i8(x, y, n, s); }), ({ TWO(4, 1) vDSP_vfixr8(x, 1, y, 1, n); }));
  puts("per pixel of four channels");
  ROW("rgba8 to linear", "C, table", 20, ({ TWO(4, 16) rk_rgba8_to_linear(x, y, n); }), ({ TWO(4, 16) c_decode(x, y, n); }));
  float *colours = (float *)big;
  for (long i = 0; i < (300l << 20) / 4; i++) colours[i] = (float)(i * 7919 % 10007) / 10007;
  ROW("linear to rgba8", "C, powf", 20, ({ TWO(16, 4) rk_linear_to_rgba8(x, y, n); }), ({ TWO(16, 4) c_encode(x, y, n); }));
  return 0;
}
