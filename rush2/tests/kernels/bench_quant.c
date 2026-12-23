// Quantised matrix times vector next to dot products written with intrinsics as ggml does for ARM.
// Cycles per weight on one performance core, then all cores from memory.
//   bench_quant [seconds for each number]
#include <arm_neon.h>
#include "bench.h"

typedef __fp16 f16;
#define EACH(X) X(q8_0, 32, 34) X(q4_0, 32, 18) X(q4_k, 256, 144) X(q6_k, 256, 210)
#define DECLARE(t, block, bytes) void rk_gemv_##t(long, long, const void *, long, const void *, float *); void rk_dequant_##t(const void *, float *, long);
EACH(DECLARE)
void rk_act32(const float *, long, void *); void rk_act256(const float *, long, void *);
long rk_act32_bytes(long), rk_act256_bytes(long);
void rk_gemv_f32(long, long, const float *, long, const float *, float *);

// ---- as in ggml: one row, two blocks at a time ------------------------------------------------
typedef struct __attribute__((packed)) { f16 d; i8 q[32]; } B8;
typedef struct __attribute__((packed)) { f16 d; u8 q[16]; } B4;
typedef struct __attribute__((packed)) { f16 d, dmin; u8 scales[12], q[128]; } BK;
typedef struct { float d; i8 q[256]; int16_t sums[16]; } XK;

static float dot_q8_0(long n, const B8 *x, const B8 *y) {
  float32x4_t s0 = vdupq_n_f32(0), s1 = s0; int32x4_t z = vdupq_n_s32(0);
  for (long i = 0; i + 1 < n / 32; i += 2) {
    int8x16x2_t a = vld1q_s8_x2(x[i].q), b = vld1q_s8_x2(x[i + 1].q), c = vld1q_s8_x2(y[i].q), d = vld1q_s8_x2(y[i + 1].q);
    s0 = vmlaq_n_f32(s0, vcvtq_f32_s32(vaddq_s32(vdotq_s32(z, a.val[0], c.val[0]), vdotq_s32(z, a.val[1], c.val[1]))), x[i].d * y[i].d);
    s1 = vmlaq_n_f32(s1, vcvtq_f32_s32(vaddq_s32(vdotq_s32(z, b.val[0], d.val[0]), vdotq_s32(z, b.val[1], d.val[1]))), x[i + 1].d * y[i + 1].d);
  }
  return vaddvq_f32(s0) + vaddvq_f32(s1);
}
static float dot_q4_0(long n, const B4 *x, const B8 *y) {
  float32x4_t s0 = vdupq_n_f32(0), s1 = s0; int32x4_t z = vdupq_n_s32(0); uint8x16_t m = vdupq_n_u8(15); int8x16_t e = vdupq_n_s8(8);
  for (long i = 0; i + 1 < n / 32; i += 2) {
    uint8x16_t a = vld1q_u8(x[i].q), b = vld1q_u8(x[i + 1].q); int8x16x2_t c = vld1q_s8_x2(y[i].q), d = vld1q_s8_x2(y[i + 1].q);
    int8x16_t al = vsubq_s8(vreinterpretq_s8_u8(vandq_u8(a, m)), e), ah = vsubq_s8(vreinterpretq_s8_u8(vshrq_n_u8(a, 4)), e), bl = vsubq_s8(vreinterpretq_s8_u8(vandq_u8(b, m)), e), bh = vsubq_s8(vreinterpretq_s8_u8(vshrq_n_u8(b, 4)), e);
    s0 = vmlaq_n_f32(s0, vcvtq_f32_s32(vdotq_s32(vdotq_s32(z, al, c.val[0]), ah, c.val[1])), x[i].d * y[i].d);
    s1 = vmlaq_n_f32(s1, vcvtq_f32_s32(vdotq_s32(vdotq_s32(z, bl, d.val[0]), bh, d.val[1])), x[i + 1].d * y[i + 1].d);
  }
  return vaddvq_f32(s0) + vaddvq_f32(s1);
}
static float dot_q4_k(long n, const BK *x, const XK *y) {
  float s = 0; uint8x16_t m = vdupq_n_u8(15); int32x4_t z = vdupq_n_s32(0);
  for (long i = 0; i < n / 256; i++) {
    float d = y[i].d * x[i].d, dmin = -y[i].d * x[i].dmin;
    int16x8_t sums = vpaddq_s16(vld1q_s16(y[i].sums), vld1q_s16(y[i].sums + 8));
    u32 t[4]; memcpy(t, x[i].scales, 12);
    uint32x2_t lm = {t[1] & 0x3f3f3f3f, ((t[2] >> 4) & 0x0f0f0f0f) | (((t[1] >> 6) & 0x03030303) << 4)};
    t[1] = (t[2] & 0x0f0f0f0f) | (((t[0] >> 6) & 0x03030303) << 4); t[0] &= 0x3f3f3f3f;
    int16x8_t mins = vreinterpretq_s16_u16(vmovl_u8(vreinterpret_u8_u32(lm)));
    s += dmin * vaddvq_s32(vaddq_s32(vmull_s16(vget_low_s16(sums), vget_low_s16(mins)), vmull_s16(vget_high_s16(sums), vget_high_s16(mins))));
    const u8 *sc = (const u8 *)t, *q = x[i].q; const i8 *p = y[i].q; int s1 = 0, s2 = 0;
    for (int j = 0; j < 4; j++) {
      uint8x16x2_t b = vld1q_u8_x2(q); q += 32; int8x16x2_t c = vld1q_s8_x2(p); p += 32;
      s1 += vaddvq_s32(vdotq_s32(vdotq_s32(z, vreinterpretq_s8_u8(vandq_u8(b.val[0], m)), c.val[0]), vreinterpretq_s8_u8(vandq_u8(b.val[1], m)), c.val[1])) * sc[2 * j];
      c = vld1q_s8_x2(p); p += 32;
      s2 += vaddvq_s32(vdotq_s32(vdotq_s32(z, vreinterpretq_s8_u8(vshrq_n_u8(b.val[0], 4)), c.val[0]), vreinterpretq_s8_u8(vshrq_n_u8(b.val[1], 4)), c.val[1])) * sc[2 * j + 1];
    }
    s += d * (s1 + s2);
  }
  return s;
}
static float dot_q6_k(long n, const void *x, const void *y) { return 0; }

// ---- many threads ---------------------------------------------------------------------------------
typedef struct { void (*fn)(long, long, const void *, long, const void *, float *); long m, n, stride; const u8 *a; const void *act; float *y; _Atomic long next; _Atomic int ready; int threads; double end; } Work;
static Work work;
static void *worker(void *arg) {
  fast_core();
  work.ready++;
  while (work.ready < work.threads) {}
  for (int pass = 0; pass < 4; pass++) for (long i; (i = work.next++) < (pass + 1) * (work.m / 64);) { long r = i % (work.m / 64) * 64; work.fn(64, work.n, work.a + r * work.stride, work.stride, work.act, work.y + r); }
  return 0;
}

int main(int argc, char **argv) {
  if (argc > 1) budget = atof(argv[1]);
  fast_core();
  rk_features();
  enum { N = 4096 };
  long bytes = 512l << 20;
  u8 *a = aligned_alloc(PAGE, bytes);
  memset(a, 1, bytes);
  for (long i = 0; i < bytes / 2; i += 9) ((f16 *)a)[i] = 0.001f;
  static float x[N], y[1 << 20];
  for (int i = 0; i < N; i++) x[i] = (float)((i * 7919) % 101) / 101 - 0.5f;
  u8 *act32 = malloc(rk_act32_bytes(N)), *act256 = malloc(rk_act256_bytes(N));
  rk_act32(x, N, act32), rk_act256(x, N, act256);
  static B8 y8[N / 32]; static XK yk[N / 256];
  for (int b = 0; b < N / 32; b++) { y8[b].d = 0.01f; memcpy(y8[b].q, act32 + 32 * b, 32); }
  for (int b = 0; b < N / 256; b++) { yk[b].d = 0.01f; memcpy(yk[b].q, act256 + 256 * b, 256); }
#define y_q8_0 y8
#define y_q4_0 y8
#define y_q4_k yk
#define y_q6_k yk
  printf("%-10s%28s%28s%28s\ncycles per weight, one core, own | intrinsics\n", "", "L1 (64 KiB)", "L2 (4 MiB)", "memory (512 MiB)");
#define LINE(t, block, size) { printf("%-10s", #t); static const long area[] = {64l << 10, 4l << 20, 512l << 20}; \
  for (int s = 0; s < 3; s++) { long stride = N / block * size, m = area[s] / stride / 4 * 4; \
    double own = PER(m * N, rk_gemv_##t(m, N, a, stride, act##block, y)); volatile float sink; \
    double other = PER(m * N, for (long i = 0; i < m; i++) sink = dot_##t(N, (void *)(a + i * stride), y_##t)); \
    cell(own); printf(" |"); cell(strcmp(#t, "q6_k") ? other : 1e300); printf("%8s", ""); } puts(""); }
  EACH(LINE)
  puts("blocks to f32, cycles per weight");
#define UNPACK(t, block, size) { static float w[1 << 16]; double c = PER(1 << 14, rk_dequant_##t(a, w, 1 << 14)); printf("%-10s", #t); cell(c); puts(""); }
  EACH(UNPACK)
  double c32 = PER(N, rk_act32(x, N, act32)), c256 = PER(N, rk_act256(x, N, act256));
  printf("vector to i8, cycles per element: %.3f (32) %.3f (256)\n", c32, c256);
  puts("from memory, 512 MiB of weights, GB/s of blocks: threads 1, 2, 4, 6, 8, 12");
#define THREADS(t, block, size) { long stride = N / block * size; printf("%-10s", #t); static const int counts_[] = {1, 2, 4, 6, 8, 12}; \
  for (int k = 0; k < 6; k++) { double best = 1e9; for (int r = 0; r < 3; r++) { \
    work = (Work){(void *)rk_gemv_##t, (512l << 20) / stride / 64 * 64, N, stride, a, act##block, y}; work.threads = counts_[k]; \
    pthread_t id[16]; double t0 = seconds(); for (int i = 0; i < counts_[k]; i++) pthread_create(id + i, 0, worker, 0); for (int i = 0; i < counts_[k]; i++) pthread_join(id[i], 0); \
    double dt = seconds() - t0; if (dt < best) best = dt; } printf("%8.0f", 4.0 * work.m * stride / best * 1e-9); fflush(stdout); } puts(""); }
  EACH(THREADS)
  return 0;
}
