// The compiler hands a six-word record to the runtime. The tensor
// library passes six arguments. Neither entry may lose wide registers
// when called from a thread receiving timer signals.
#include "interruptions.h"

typedef struct {
  long rows, cols;
  const void *a;
  long stride;
  const void *x;
  void *y;
} Product;
typedef void ProductFn(const Product *);
typedef long Gemv(long, long, const void *, long, const void *, void *);

ProductFn rt_product_gemv_f32, rt_product_gemv_f64;
Gemv rt_rk_gemv_f32, rt_rk_gemv_f64, rt_rk_gemv_f16, rt_rk_gemv_bf16;

static void gemv(const char *type, long width, long element, Gemv *apply, ProductFn *record, u64 caps) {
  enum { M = 257, N = 251, S = 256 };
  static union { double d[M*S]; float f[M*S]; u16 h[M*S]; } a;
  union { double d[M]; float f[M]; } x, y, ref;
  for (int i = 0; i < M*S; i++) {
    if (element == 8) a.d[i] = unit() - 0.5;
    else if (element == 4) a.f[i] = unit() - 0.5;
    else a.h[i] = below(0x4000) | (below(2) << 15);
  }
  for (int i = 0; i < N; i++) {
    if (width == 8) x.d[i] = unit() - 0.5;
    else x.f[i] = unit() - 0.5;
  }
  Product d = {M, N, &a, S, &x, &y};
  rk_features_set(caps & ~1ull);
  CHECK(CALL(apply, M, N, P(&a), S, P(&x), P(&ref)).x0 == 0, "%s NEON product", type);
  rk_features_set(caps);
  if (record) {
    CALL(record, P(&d));
    CHECK(!memcmp(&ref, &y, M*width), "%s record product", type);
  }
  Alarm save;
  start_alarm(&save);
  for (int r = 0; r < 2048; r++) {
    memset(&y, 0x55, M*width);
    if (record && (r & 1)) record(&d);
    else CHECK(!apply(M, N, &a, S, &x, &y), "%s return value", type);
    CHECK(!memcmp(&ref, &y, M*width), "%s wrong product at round %d", type, r);
  }
  stop_alarm(&save);
}

typedef void Kernel(const u64 *);
typedef long Work(const u64 *);
typedef long Matrix(const u64 *);
Kernel rt_product_f32, rt_product_f64, rt_product_f32_t;
Work rt_product_f32_work, rt_product_f64_work, rt_product_f32_t_work;
Matrix rt_rk_gemm_f32, rt_rk_gemm_f64;

static void gemm(const char *type, long width, Kernel *run, Work *space, Matrix *sys, int transposed) {
  enum { M = 73, N = 91, K = 117, S = 123, D = N+5 };
  long lda = (transposed & 1 ? M : K) + 2;
  long ldb = (transposed & 2 ? K : N) + 3;
  static union { double d[S*S]; float f[S*S]; } a, b, y, ref[2];
  for (int i = 0; i < S*S; i++) {
    if (width == 8) { a.d[i] = unit() - 0.5; b.d[i] = unit() - 0.5; }
    else { a.f[i] = unit() - 0.5; b.f[i] = unit() - 0.5; }
  }
  for (int add = 0; add < 2; add++) {
    memset(&ref[add], 0x55, sizeof ref[add]);
    for (int i = 0; i < M; i++) for (int j = 0; j < N; j++) {
      long at = i*D+j;
      if (width == 8) ref[add].d[at] = add ? a.d[at] : 0;
      else ref[add].f[at] = add ? a.f[at] : 0;
      for (int k = 0; k < K; k++) {
        long left = transposed & 1 ? k*lda+i : i*lda+k;
        long right = transposed & 2 ? j*ldb+k : k*ldb+j;
        if (width == 8) ref[add].d[at] = fma(a.d[left], b.d[right], ref[add].d[at]);
        else ref[add].f[at] = fmaf(a.f[left], b.f[right], ref[add].f[at]);
      }
    }
  }
  u64 d[] = {M, N, K, P(&a), lda, P(&b), ldb, P(&y), D, 0, 0, transposed};
  u64 args[] = {M, N, K, lda, ldb, D, 0, transposed, P(&a), P(&b), P(&y)};
  long bytes = space(d);
  void *work = bytes ? malloc(bytes) : NULL;
  CHECK(!bytes || work, "work memory");
  if (bytes && !work) return;
  d[9] = P(work);
  Alarm save;
  start_alarm(&save);
  for (int r = 0; r < 1024; r++) {
    int add = (r >> 1) & 1;
    memset(&y, 0x55, M*D*width);
    if (add) for (int i = 0; i < M; i++)
      memcpy((u8 *)&y+i*D*width, (u8 *)&a+i*D*width, N*width);
    d[10] = args[6] = add;
    if (r & 1) CALL(run, P(d));
    else CHECK(!CALL(sys, P(args)).x0, "%s gemm return value", type);
    CHECK(!memcmp(&ref[add], &y, M*D*width), "%s gemm at round %d", type, r);
  }
  stop_alarm(&save);
  free(work);

  CHECK(sys(NULL) == -22, "%s null argument", type);
  args[0] = 0;
  memset(&y, 0x55, M*D*width);
  CHECK(!sys(args) && *(u8 *)&y == 0x55, "%s no rows", type);
  args[0] = M;
  args[2] = 0;
  args[6] = 0;
  memset(&ref[0], 0x55, M*D*width);
  for (int i = 0; i < M; i++) memset((u8 *)&ref[0]+i*D*width, 0, N*width);
  CHECK(!sys(args) && !memcmp(&ref[0], &y, M*D*width), "%s zero inner dimension", type);
}

typedef void Map(const void *, void *, long, u64);
typedef void Dot(const void *, const void *, long, void *);
Map rt_scale_f32, rt_scale_f64, rt_axpy_f32, rt_axpy_f64;
Dot rt_dot_add_f32_lanes, rt_dot_add_f64_lanes;

static void vectors(const char *type, long width, Map *scale, Map *axpy, Dot *dot, u64 caps) {
  enum { N = 32768 };
  static union { double d[N]; float f[N]; } x, y, sum, product, out;
  double lanes[32], got[32];
  for (int i = 0; i < N; i++) {
    if (width == 8) { x.d[i] = unit() - 0.5; y.d[i] = unit() - 0.5; }
    else { x.f[i] = unit() - 0.5; y.f[i] = unit() - 0.5; }
  }
  u64 value = width == 8 ? 0xbfe8000000000000ull : 0xbf400000;
  memset(lanes, 0, sizeof lanes);
  rk_features_set(caps & ~1ull);
  dot(&x, &y, N, lanes);
  scale(&x, &product, N, value);
  memcpy(&sum, &y, N*width);
  axpy(&x, &sum, N, value);
  rk_features_set(caps);
  Alarm save;
  start_alarm(&save);
  for (int r = 0; r < 1024; r++) {
    memset(got, 0, sizeof got);
    dot(&x, &y, N, got);
    CHECK(!memcmp(lanes, got, 32*width), "%s dot at round %d", type, r);
    scale(&x, &out, N, value);
    CHECK(!memcmp(&product, &out, N*width), "%s scale at round %d", type, r);
    memcpy(&out, &y, N*width);
    axpy(&x, &out, N, value);
    CHECK(!memcmp(&sum, &out, N*width), "%s axpy at round %d", type, r);
  }
  stop_alarm(&save);
}

int main(void) {
  // A timer tick can already be in flight when the timer is disarmed.
  // Between checks this standalone test has no consumer for it.
  signal(SIGALRM, SIG_IGN);
  u64 caps = rk_features();
  gemv("f32", 4, 4, rt_rk_gemv_f32, rt_product_gemv_f32, caps);
  gemv("f64", 8, 8, rt_rk_gemv_f64, rt_product_gemv_f64, caps);
  gemv("f16", 4, 2, rt_rk_gemv_f16, NULL, caps);
  gemv("bf16", 4, 2, rt_rk_gemv_bf16, NULL, caps);
  gemm("f32", 4, rt_product_f32, rt_product_f32_work, rt_rk_gemm_f32, 0);
  gemm("f32 AᵀB", 4, rt_product_f32_t, rt_product_f32_t_work, rt_rk_gemm_f32, 1);
  gemm("f32 ABᵀ", 4, rt_product_f32_t, rt_product_f32_t_work, rt_rk_gemm_f32, 2);
  gemm("f32 AᵀBᵀ", 4, rt_product_f32_t, rt_product_f32_t_work, rt_rk_gemm_f32, 3);
  gemm("f64", 8, rt_product_f64, rt_product_f64_work, rt_rk_gemm_f64, 0);
  vectors("f32", 4, rt_scale_f32, rt_axpy_f32, rt_dot_add_f32_lanes, caps);
  vectors("f64", 8, rt_scale_f64, rt_axpy_f64, rt_dot_add_f64_lanes, caps);
  return finish("products");
}
