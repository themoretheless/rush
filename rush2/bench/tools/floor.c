// What the core allows for the array loops of the suite, on the same sizes.
//
//   tools/floor.sh
//
// The loops are written by hand with as many running values as the pipes can use. Every result is
// compared with the plain loop. Prints the least cycles an element and instructions an element.
#include <arm_neon.h>
#include <arm_sme.h>
#include <libproc.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define NOINLINE __attribute__((noinline))
#define EACH(n) for (int j = 0; j < (n); j++)

static int64_t *I, *J, *O;
static double *D, *E;
static float *F, *G, *H, *P;
static uint8_t *B;

NOINLINE static double sum_i64(long n) {
    int64x2_t s[12] = {0};
    for (long i = 0; i < n; i += 24) EACH(12) s[j] = vaddq_s64(s[j], vld1q_s64(I + i + 2 * j));
    EACH(11) s[0] = vaddq_s64(s[0], s[j + 1]);
    return (double)vaddvq_s64(s[0]);
}
NOINLINE static double plain_sum_i64(long n) {
    int64_t s = 0;
    for (long i = 0; i < n; i++) s += I[i];
    return (double)s;
}

NOINLINE static double sum_f64(long n) {
    float64x2_t s[12] = {0};
    for (long i = 0; i < n; i += 24) EACH(12) s[j] = vaddq_f64(s[j], vld1q_f64(D + i + 2 * j));
    EACH(11) s[0] = vaddq_f64(s[0], s[j + 1]);
    return vaddvq_f64(s[0]);
}
NOINLINE static double plain_sum_f64(long n) {
    double s = 0;
    for (long i = 0; i < n; i++) s += D[i];
    return s;
}

NOINLINE static double dot_f64(long n) {
    float64x2_t s[12] = {0};
    for (long i = 0; i < n; i += 24)
        EACH(12) s[j] = vfmaq_f64(s[j], vld1q_f64(D + i + 2 * j), vld1q_f64(E + i + 2 * j));
    EACH(11) s[0] = vaddq_f64(s[0], s[j + 1]);
    return vaddvq_f64(s[0]);
}
NOINLINE static double plain_dot_f64(long n) {
    double s = 0;
    for (long i = 0; i < n; i++) s += D[i] * E[i];
    return s;
}

NOINLINE static double dot_f32(long n) {
    float32x4_t s[12] = {0};
    for (long i = 0; i < n; i += 48)
        EACH(12) s[j] = vfmaq_f32(s[j], vld1q_f32(F + i + 4 * j), vld1q_f32(G + i + 4 * j));
    EACH(11) s[0] = vaddq_f32(s[0], s[j + 1]);
    return vaddvq_f32(s[0]);
}
NOINLINE static double plain_dot_f32(long n) {
    float s = 0;
    for (long i = 0; i < n; i++) s += F[i] * G[i];
    return s;
}

// Counts stay in bytes for 31 rounds, then they are widened
NOINLINE static double popcount(long n) {
    uint64x2_t total = {0};
    for (long i = 0; i < n;) {
        uint8x16_t s[8] = {0};
        for (int k = 0; k < 31 && i < n; k++, i += 16)
            EACH(8) s[j] = vaddq_u8(s[j], vcntq_u8(vld1q_u8((uint8_t *)(I + i + 2 * j))));
        EACH(8) total = vpadalq_u32(total, vpaddlq_u16(vpaddlq_u8(s[j])));
    }
    return (double)vaddvq_u64(total);
}
NOINLINE static double plain_popcount(long n) {
    int64_t s = 0;
    for (long i = 0; i < n; i++) s += __builtin_popcountll(I[i]);
    return (double)s;
}

NOINLINE static double minmax(long n) {
    int64x2_t lo[8], hi[8];
    EACH(8) lo[j] = hi[j] = vld1q_s64(I);
    for (long i = 0; i < n; i += 16) EACH(8) {
        int64x2_t x = vld1q_s64(I + i + 2 * j);
        lo[j] = vbslq_s64(vcgtq_s64(lo[j], x), x, lo[j]);
        hi[j] = vbslq_s64(vcgtq_s64(x, hi[j]), x, hi[j]);
    }
    int64_t a = I[0], b = I[0];
    EACH(8) for (int k = 0; k < 2; k++) {
        if (lo[j][k] < a) a = lo[j][k];
        if (hi[j][k] > b) b = hi[j][k];
    }
    return (double)(a ^ b);
}
NOINLINE static double plain_minmax(long n) {
    int64_t a = I[0], b = I[0];
    for (long i = 0; i < n; i++) {
        if (I[i] < a) a = I[i];
        if (I[i] > b) b = I[i];
    }
    return (double)(a ^ b);
}

// One unsigned comparison after a subtraction instead of two
NOINLINE static double filter_count(long n) {
    int64x2_t s[8] = {0}, lo = vdupq_n_s64(1 << 28);
    uint64x2_t width = vdupq_n_u64(1 << 30);
    for (long i = 0; i < n; i += 16) EACH(8) {
        uint64x2_t x = vreinterpretq_u64_s64(vsubq_s64(vld1q_s64(I + i + 2 * j), lo));
        s[j] = vsubq_s64(s[j], vreinterpretq_s64_u64(vcltq_u64(x, width)));
    }
    EACH(7) s[0] = vaddq_s64(s[0], s[j + 1]);
    return (double)vaddvq_s64(s[0]);
}
NOINLINE static double plain_filter_count(long n) {
    int64_t s = 0;
    for (long i = 0; i < n; i++) s += I[i] >= 1 << 28 && I[i] < (1 << 28) + (1 << 30);
    return (double)s;
}

// Sums of four inside the block first, the running sum enters each output once
NOINLINE static double prefix_sum(long n) {
    int64_t s = 0;
    for (long i = 0; i < n; i += 4) {
        int64_t a = I[i], b = a + I[i + 1], c = b + I[i + 2], d = c + I[i + 3];
        __asm__("" : "+r"(a), "+r"(b), "+r"(c), "+r"(d));  // or LLVM turns it back into one chain
        O[i] = s + a, O[i + 1] = s + b, O[i + 2] = s + c, O[i + 3] = s + d;
        s += d;
    }
    return (double)(s ^ O[n / 2 + 1]);
}
NOINLINE static double plain_prefix_sum(long n) {
    int64_t s = 0;
    for (long i = 0; i < n; i++) O[i] = s += I[i];
    return (double)(s ^ O[n / 2 + 1]);
}

NOINLINE static double byte_count(long n) {
    uint64x2_t total = {0};
    for (long i = 0; i < n;) {
        uint8x16_t s[8] = {0};
        for (int k = 0; k < 255 && i < n; k++, i += 128)
            EACH(8) s[j] = vsubq_u8(s[j], vceqq_u8(vld1q_u8(B + i + 16 * j), vdupq_n_u8(10)));
        EACH(8) total = vpadalq_u32(total, vpaddlq_u16(vpaddlq_u8(s[j])));
    }
    return (double)vaddvq_u64(total);
}
NOINLINE static double plain_byte_count(long n) {
    int64_t s = 0;
    for (long i = 0; i < n; i++) s += B[i] == 10;
    return (double)s;
}

// 256 x 256 products of f32. SME: outer products of 16 x 16 in four tiles, both sides packed in strips of 32
enum { N = 256 };
__arm_locally_streaming __arm_new("za") NOINLINE static void sme_kernel(const float *a, const float *b, float *out) {
    svbool_t p = svptrue_b32();
    svcount_t c = svptrue_c32();
    svzero_za();
    for (long k = 0; k < N; k++, a += 32, b += 32) {
        svfloat32x2_t x = svld1_f32_x2(c, a), y = svld1_f32_x2(c, b);
        svmopa_za32_f32_m(0, p, p, svget2(x, 0), svget2(y, 0));
        svmopa_za32_f32_m(1, p, p, svget2(x, 0), svget2(y, 1));
        svmopa_za32_f32_m(2, p, p, svget2(x, 1), svget2(y, 0));
        svmopa_za32_f32_m(3, p, p, svget2(x, 1), svget2(y, 1));
    }
    for (int i = 0; i < 16; i++) {
        svst1_hor_za32(0, i, p, out + i * N), svst1_hor_za32(1, i, p, out + i * N + 16);
        svst1_hor_za32(2, i, p, out + (i + 16) * N), svst1_hor_za32(3, i, p, out + (i + 16) * N + 16);
    }
}
NOINLINE static double matmul_f32_sme(long n) {
    static float rows[N * N], strip[N * 32] __attribute__((aligned(64)));
    for (int r = 0; r < N; r += 32)
        for (int k = 0; k < N; k++) EACH(32) rows[r * N + k * 32 + j] = F[(r + j) * N + k];
    for (int c = 0; c < N; c += 32) {
        for (int k = 0; k < N; k++) memcpy(strip + k * 32, G + k * N + c, 128);
        for (int r = 0; r < N; r += 32) sme_kernel(rows + r * N, strip, H + r * N + c);
    }
    double s = 0;
    for (long i = 0; i < N * N; i += 997) s += H[i];
    return s + 0 * n;
}
NOINLINE static double plain_matmul_f32_sme(long n) {
    memset(H, 0, N * N * 4);
    for (int i = 0; i < N; i++)
        for (int k = 0; k < N; k++) EACH(N) H[i * N + j] += F[i * N + k] * G[k * N + j];
    double s = 0;
    for (long i = 0; i < N * N; i += 997) s += H[i];
    return s + 0 * n;
}

// 512 x 512 matrix by a vector, f32: 64 products an instruction, sums of 16 rows stay in ZA
enum { M = 512 };
__arm_locally_streaming __arm_new("za") NOINLINE static void sme_matvec(const float *a, const float *v, float *out) {
    svbool_t p = svptrue_b32();
    svcount_t c = svptrue_c32();
    for (long r = 0; r < M; r += 16) {
        svzero_za();
        for (long k = 0; k < M; k += 64) {
            svfloat32x4_t x = svld1_f32_x4(c, v + k);
            for (int j = 0; j < 16; j++) svmla_za32_f32_vg1x4(j, svld1_f32_x4(c, a + (r + j) * M + k), x);
        }
        for (int j = 0; j < 16; j++) {
            svfloat32x4_t s = svread_za32_f32_vg1x4(j);
            svfloat32_t low = svadd_f32_x(p, svget4(s, 0), svget4(s, 1)), high = svadd_f32_x(p, svget4(s, 2), svget4(s, 3));
            out[r + j] = svaddv_f32(p, svadd_f32_x(p, low, high));
        }
    }
}
NOINLINE static double matvec_f32_sme(long n) {
    sme_matvec(F, G, H);
    double s = 0;
    for (long i = 0; i < M; i++) s += H[i] * (i + 1);
    return s + 0 * n;
}
NOINLINE static double plain_matvec_f32_sme(long n) {
    double s = 0;
    for (int i = 0; i < M; i++) {
        float y = 0;
        EACH(M) y += F[i * M + j] * G[j];
        s += y * (i + 1);
    }
    return s + 0 * n;
}

static volatile double sink;

static void counters(uint64_t *cycles, uint64_t *instructions) {
    struct rusage_info_v4 r;
    proc_pid_rusage(getpid(), RUSAGE_INFO_V4, (rusage_info_t *)&r);
    *cycles = r.ri_cycles, *instructions = r.ri_instructions;
}

static void measure(const char *name, double (*f)(long), double (*plain)(long), long n, double units, int rounds) {
    double least = 1e30, instructions = 0, got = f(n), want = plain(n);
    for (int k = 0; k < 15; k++) {
        uint64_t c0, i0, c1, i1;
        counters(&c0, &i0);
        for (int r = 0; r < rounds; r++) {
            sink = f(n);
            __asm__ volatile("" : : : "memory");
        }
        counters(&c1, &i1);
        double x = (c1 - c0) / (units * rounds);
        if (x < least) least = x, instructions = (i1 - i0) / (units * rounds);
    }
    printf("%-16s %8.4f cycles  %7.4f instructions  %s\n", name, least, instructions, got == want ? "" : "WRONG RESULT");
}

int main(void) {
    enum { MOST = 1 << 18 };
    void **all[] = {(void **)&I, (void **)&J, (void **)&O, (void **)&D, (void **)&E, (void **)&F, (void **)&G,
                    (void **)&H, (void **)&P, (void **)&B};
    // Arrays 2 MB apart, give or take their size, cost up to 70 % in a dot product, see distance.c
    enum { APART = MOST * 8 + 3 * 131072 };
    char *block;
    if (posix_memalign((void **)&block, 16384, 10 * APART)) return 1;
    EACH(10) *all[j] = block + j * APART;
    uint64_t x = 20261222;
    for (long i = 0; i < MOST; i++) {
        x = x * 6364136223846793005u + 1442695040888963407u;
        I[i] = x >> 33;
        D[i] = E[i] = x >> 60;
        F[i] = G[i] = x >> 62;
        B[i] = 9 + (x >> 61);
    }
#define T(name, n, units, rounds) measure(#name, name, plain_##name, n, units, rounds)
    T(sum_i64, 9984, 9984, 300);
    T(sum_f64, 9984, 9984, 300);
    T(dot_f64, 9984, 9984, 300);
    measure("dot_f64_half", dot_f64, plain_dot_f64, 4992, 4992, 600);  // fits into the first cache
    T(dot_f32, 9984, 9984, 300);
    T(popcount, 16384, 16384, 200);
    T(minmax, 9984, 9984, 300);
    T(filter_count, 9984, 9984, 300);
    T(prefix_sum, 9984, 9984, 300);
    T(byte_count, 99968, 99968, 300);
    T(matmul_f32_sme, N, (double)N * N * N, 10);
    T(matvec_f32_sme, M, (double)M * M, 100);
}
