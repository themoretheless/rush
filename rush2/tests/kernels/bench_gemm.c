// Speed of the matrix products next to Accelerate.
//   bench_gemm square|large|small|thin|i8|threads [seconds for each number] [n for threads]
#include "bench.h"
#include <Accelerate/Accelerate.h>
#include <stdatomic.h>

#define DECLARE(T, C, t) \
  void rk_gemm_##t(long, long, long, const T *, long, const T *, long, C *, long, long, void *); long rk_gemm_##t##_work(long, long, long);
DECLARE(float, float, f32) DECLARE(double, double, f64) DECLARE(i8, i32, i8)
long rk_gemm_f32_next_k(long), rk_gemm_f32_pack_a_bytes(long, long), rk_gemm_f32_pack_b_bytes(long, long);
void rk_gemm_f32_pack_a(long, long, const float *, long, void *), rk_gemm_f32_pack_b(long, long, const float *, long, void *);
void rk_gemm_f32_block(long, long, long, const void *, const void *, long, float *, long), rk_gemm_f32_block_neon(long, long, long, const void *, const void *, long, float *, long);
void *rk_sme_enter(void); void rk_sme_leave(void *);

static u8 *work;
static void *numbers(size_t bytes) { u8 *p = mmap(0, bytes + PAGE, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0); memset(p, 0, bytes); return p; }

// Floating point operations per cycle, and per nanosecond in brackets, own and Accelerate
static void line(long m, long n, long k, bool with64) {
  static float *a, *b, *c;
  if (!a) a = numbers(150 << 20), b = numbers(150 << 20), c = numbers(150 << 20);
  double flops = 2.0 * m * n * k; long reps = 200000 / flops + 1; Cost o, r;
  MEASURE(o, budget, reps, rk_gemm_f32(m, n, k, a, k, b, n, c, n, 0, work));
  MEASURE(r, budget, reps, cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans, m, n, k, 1, a, k, b, n, 0, c, n));
  printf("%6ldx%5ldx%5ld  f32 %6.1f (%6.0f)  sgemm %6.1f (%6.0f)  %4.0f%%", m, n, k, flops / o.cycles, flops / o.seconds * 1e-9, flops / r.cycles, flops / r.seconds * 1e-9, 100 * r.cycles / o.cycles);
  if (with64) {
    MEASURE(o, budget, reps, rk_gemm_f64(m, n, k, (double *)a, k, (double *)b, n, (double *)c, n, 0, work));
    MEASURE(r, budget, reps, cblas_dgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans, m, n, k, 1, (double *)a, k, (double *)b, n, 0, (double *)c, n));
    printf("   f64 %6.1f (%6.0f)  dgemm %6.1f (%6.0f)  %4.0f%%", flops / o.cycles, flops / o.seconds * 1e-9, flops / r.cycles, flops / r.seconds * 1e-9, 100 * r.cycles / o.cycles);
  }
  puts(""); fflush(stdout);
}

// ---- threads -----------------------------------------------------------------------------------
// Blocks of k one after the other; in each, threads pack strips of B, then take groups of
// rows, pack them and multiply. A thread that holds the matrix unit of its cluster takes
// more rows at a time.
typedef struct { long n; bool sme; const float *a, *b; float *c; u8 *pb; atomic_long strip, row; } Job;
static Job job;
static atomic_int phase, arrived; static int thread_count; static atomic_bool stop;

static void meet(int *seen) {                                   // all threads arrive, then go on together
  int now = ++*seen;
  if (atomic_fetch_add(&arrived, 1) + 1 == thread_count) { atomic_store(&arrived, 0); atomic_store(&phase, now); }
  else while (atomic_load(&phase) < now) __asm__ volatile("yield");
}
static void product(int id, int *seen, u8 *own) {
  long n = job.n;
  void *unit = job.sme ? rk_sme_enter() : 0;
  for (long p = 0, q; p < n; p += q) {
    q = rk_gemm_f32_next_k(n - p);
    meet(seen);
    if (!id) { atomic_store(&job.strip, 0); atomic_store(&job.row, 0); }
    meet(seen);
    long strip = rk_gemm_f32_pack_b_bytes(q, 64);
    for (long s; (s = atomic_fetch_add(&job.strip, 1)) * 64 < n;) rk_gemm_f32_pack_b(q, n - s * 64 < 64 ? n - s * 64 : 64, job.b + p * n + s * 64, n, job.pb + s * strip);
    meet(seen);
    long rows = unit ? 128 : 16;
    for (long r; (r = atomic_fetch_add(&job.row, rows)) < n;) {
      long m = n - r < rows ? n - r : rows;
      rk_gemm_f32_pack_a(m, q, job.a + r * n + p, n, own);
      (unit ? rk_gemm_f32_block : rk_gemm_f32_block_neon)(m, n, q, own, job.pb, p > 0, job.c + r * n, n);
    }
  }
  if (unit) rk_sme_leave(unit);
  meet(seen);
}
typedef struct { int id, rounds; } Start;
static void *worker(void *v) { Start *s = v; int seen = 0; fast_core(); u8 *own = numbers(2 << 20); for (int r = 0; r < s->rounds; r++) product(s->id, &seen, own); return 0; }
static double run_threads(long n, int threads, bool sme) {
  static float *a, *b, *c; static u8 *pb;
  if (!a) a = numbers(70 << 20), b = numbers(70 << 20), c = numbers(70 << 20), pb = numbers(40 << 20);
  job.n = n, job.a = a, job.b = b, job.c = c, job.pb = pb, job.sme = sme;
  double best = 1e300;
  for (int round = 0; round < 5; round++) {
    pthread_t t[32]; Start s[32]; thread_count = threads; atomic_store(&phase, 0); atomic_store(&arrived, 0);
    int rounds = n < 1500 ? 6 : 2;
    double t0 = seconds();
    for (int i = 0; i < threads; i++) { s[i] = (Start){i, rounds}; pthread_create(&t[i], 0, worker, &s[i]); }
    for (int i = 0; i < threads; i++) pthread_join(t[i], 0);
    double one = (seconds() - t0) / rounds;
    if (one < best) best = one;
  }
  return 2.0 * n * n * n / best * 1e-9;
}

int main(int argc, char **argv) {
  fast_core(); rk_features(); BLASSetThreading(BLAS_THREADING_SINGLE_THREADED);
  const char *what = argc > 1 ? argv[1] : "square";
  if (argc > 2) budget = atof(argv[2]);
  work = numbers(rk_gemm_f64_work(5000, 5000, 5000));
  puts("rows x columns x k, flop per cycle (GFLOPS), one thread; the last number is own speed / Accelerate");
  if (!strcmp(what, "square")) { static const long s[] = {32, 48, 64, 65, 96, 127, 128, 129, 192, 256, 257, 384, 500, 512, 513, 768, 1000, 1024, 1025, 1536, 2000, 2048}; for (int i = 0; i < sizeof s / sizeof *s; i++) line(s[i], s[i], s[i], s[i] < 1600); }
  if (!strcmp(what, "large")) { static const long s[] = {2048, 3000, 4096}; for (int i = 0; i < sizeof s / sizeof *s; i++) line(s[i], s[i], s[i], s[i] < 3000); }
  if (!strcmp(what, "small")) for (long n = 2; n <= 40; n += n < 20 ? 1 : 4) line(n, n, n, true);
  if (!strcmp(what, "thin")) {
    static const long s[][3] = {{1000, 1, 1000}, {4000, 1, 4000}, {1, 1000, 1000}, {1, 4000, 4000}, {2, 1000, 1000}, {3, 1000, 1000}, {4, 1000, 1000}, {1000, 1000, 1}, {4000, 4000, 1}, {1000, 1000, 2}, {1000, 1000, 8}, {1000, 8, 1000}, {8, 8, 1000}, {64, 64, 4096}, {1000, 64, 64}, {16, 4096, 64}, {17, 1000, 33}};
    for (int i = 0; i < sizeof s / sizeof *s; i++) line(s[i][0], s[i][1], s[i][2], true);
  }
  if (!strcmp(what, "i8")) {
    i8 *a = numbers(20 << 20), *b = numbers(20 << 20); i32 *c = numbers(70 << 20);
    for (long n = 16; n <= 4096; n *= 2) { Cost u, v; double mac = (double)n * n * n; long reps = 200000 / mac + 1; u64 f = rk_features(); MEASURE(u, budget, reps, rk_gemm_i8(n, n, n, a, n, b, n, c, n, 0, work)); rk_features_set(0); if (n < 3000) MEASURE(v, budget, reps, rk_gemm_i8(n, n, n, a, n, b, n, c, n, 0, work)); rk_features_set(f); printf("i8 %4ld: %7.1f products per cycle (%5.0f G/s), NEON %6.1f (%5.0f G/s)\n", n, mac / u.cycles, mac / u.seconds * 1e-9, mac / v.cycles, mac / v.seconds * 1e-9); }
  }
  if (!strcmp(what, "threads")) {
    static float *a, *b, *c; a = numbers(70 << 20), b = numbers(70 << 20), c = numbers(70 << 20);
    printf("%6s %12s %12s %12s %14s %12s %14s\n", "n", "1 SME", "2 SME", "12 NEON", "2 SME+10 NEON", "2 SME+6 NEON", "Accelerate all");
    long only = argc > 3 ? atol(argv[3]) : 0;
    for (long n = only ? only : 512; n <= (only ? only : 2048); n *= 2) {
      BLASSetThreading(BLAS_THREADING_MULTI_THREADED); double best = 1e300;
      for (int r = 0; r < 5; r++) { double t = seconds(); cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans, n, n, n, 1, a, n, b, n, 0, c, n); t = seconds() - t; if (t < best) best = t; }
      printf("%6ld %12.0f %12.0f %12.0f %14.0f %12.0f %14.0f\n", n, run_threads(n, 1, true), run_threads(n, 2, true), run_threads(n, 12, false), run_threads(n, 12, true), run_threads(n, 8, true), 2.0 * n * n * n / best * 1e-9); fflush(stdout);
    }
  }
  return 0;
}
