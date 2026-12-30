// macOS arm64. Link against the real runtime or a copy with failed command status.
#include <assert.h>
#include <stdio.h>
#include <sys/resource.h>
#include <math.h>

typedef struct {
    long ta, tb, m, n, k, dtype;
    double alpha, beta;
    float *a, *b, *c;
} Gemm;
typedef struct {
    long t, h, d, causal, dtype;
    float scale;
    int pad;
    float *q, *k, *v, *out, *lse;
} Flash;
extern long rt_mps_matmul(Gemm *);
extern long rt_metal_simdgroup_gemm(Gemm *);
extern long rt_mps_softmax(long, long, long, float *, float *);
extern long rt_metal_flash_attn(Flash *);

enum { N = 256 };
static float x[N*N], out[N*N], lse[N];
static long peak(void) {
    struct rusage r;
    assert(!getrusage(RUSAGE_SELF, &r));
    return r.ru_maxrss;
}

static void check(long status, float expected) {
#ifdef FAILED_COMMAND
    assert(status == -5);
    for (int i = 0; i < N*N; ++i) assert(out[i] == -7);
#else
    assert(status == 0 && fabsf(out[0] - expected) < 1e-4);
#endif
}

int main(void) {
    for (int i = 0; i < N*N; i++) { x[i] = 1; out[i] = -7; }
    for (int i = 0; i < N; i++) lse[i] = -7;
    Gemm g = {0,0,N,N,N,0,1,0,x,x,out};
    Flash f = {N,1,16,0,0,0.25f,0,x,x,x,out,lse};
    long warm = 0;
    for (int i = 1; i <= 1000; i++) {
        check(rt_mps_matmul(&g), N);
        if (i <= 200) {
            check(rt_mps_softmax(N,N,0,x,out), 1.0f/N);
            check(rt_metal_simdgroup_gemm(&g), N);
            check(rt_metal_flash_attn(&f), 1);
#ifdef FAILED_COMMAND
            for (int j = 0; j < N; j++) assert(lse[j] == -7);
#endif
        }
        if (i == 50) warm = peak();
        if (i == 50 || i == 200 || i == 1000) printf("%d peak RSS %ld bytes\n", i, peak());
    }
    assert(peak() - warm < 32L*1024*1024);
}
