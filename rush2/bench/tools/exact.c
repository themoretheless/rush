// What exact integer arithmetic and the prescribed orders of Rush 2 cost, by the way the compiler does them.
//
//   clang -O3 -mcpu=apple-m4 -fno-vectorize -fno-slp-vectorize -ffp-contract=off -o build/exact tools/exact.c && build/exact
//
// Loops written by hand on the sizes of the suite, every result compared with the plain loop. Prints the
// least cycles and the instructions for an element (a record, a product). v2/NOTES.md quotes the numbers.
#include <arm_neon.h>
#include <libproc.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

#define NOINLINE __attribute__((noinline))
#define EACH(n) for (int j = 0; j < (n); j++)
#define KEEP(x) __asm__("" : "+r"(x))
#define MADD(s, q, c) __asm__("madd %0, %1, %2, %0" : "+r"(s) : "r"(q), "r"(c))

typedef struct { int64_t id, user, product, quantity, cents, discount, created, status; } Order;
typedef struct { int64_t id, user, product; int32_t quantity, cents, discount, status; int64_t created, more; } Narrow;
static Order *R;
static Narrow *Q;
static int64_t *I, *O;
static double *D, *E;
static float *F, *G, *W, *Y;
static volatile double sink;

__attribute__((noreturn, cold, noinline)) static void trap(void) { abort(); }

// ---- sum of int ----------------------------------------------------------------------------------------
NOINLINE static double sum_wraps(long n) {
    int64x2_t s[12] = {0};
    for (long i = 0; i < n; i += 24) EACH(12) s[j] = vaddq_s64(s[j], vld1q_s64(I + i + 2 * j));
    EACH(11) s[0] = vaddq_s64(s[0], s[j + 1]);
    return (double)vaddvq_s64(s[0]);
}
// Every lane starts at 2^55 and all its values are collected: no bit above 2^56 = no sum in between went too far.
// Needed only where every sum in between has to fit; since draft C only the total has to.
NOINLINE static double sum_watched(long n) {
    int64x2_t s[12], seen[2] = {0};
    EACH(12) s[j] = vdupq_n_s64(1ll << 55);
    for (long i = 0; i < n; i += 24)
        EACH(12) {
            s[j] = vaddq_s64(s[j], vld1q_s64(I + i + 2 * j));
            seen[j & 1] = vorrq_s64(seen[j & 1], s[j]);
        }
    int64x2_t all = vorrq_s64(seen[0], seen[1]);
    if ((vgetq_lane_s64(all, 0) | vgetq_lane_s64(all, 1)) >> 56) return -1;
    EACH(11) s[0] = vaddq_s64(s[0], s[j + 1]);
    return (double)(vaddvq_s64(s[0]) - 24 * (1ll << 55));
}
// Saturating lanes and their sticky flag: the total is exact and has to fit at the end (joined in 128 bits)
NOINLINE static double sum_sticky(long n) {
    int64x2_t s[12] = {0};
    uint64_t flags;
    __int128 t = 0;
    __asm__ volatile("msr fpsr, xzr");
    for (long i = 0; i < n; i += 24)
        EACH(12) __asm__("sqadd %0.2d, %0.2d, %1.2d" : "+w"(s[j]) : "w"(vld1q_s64(I + i + 2 * j)));
    EACH(12) __asm__ volatile("" : "+w"(s[j]));
    __asm__ volatile("mrs %0, fpsr" : "=r"(flags));
    if (flags >> 27 & 1) return -1;
    EACH(12) t += (__int128)vgetq_lane_s64(s[j], 0) + vgetq_lane_s64(s[j], 1);
    return (double)(int64_t)t;
}

// ---- running sum ---------------------------------------------------------------------------------------
NOINLINE static double running_each(long n) {
    int64_t s = 0;
    for (long i = 0; i < n; i++) {
        if (__builtin_add_overflow(s, I[i], &s)) trap();
        O[i] = s;
    }
    return s;
}
#define FOUR(i)                                                                         \
    int64_t a = I[i], b = a + I[i + 1], c = b + I[i + 2], d = c + I[i + 3];              \
    __asm__("" : "+r"(a), "+r"(b), "+r"(c), "+r"(d));                                   \
    O[i] = s + a, O[i + 1] = s + b, O[i + 2] = s + c, s += d;                           \
    KEEP(s);                                                                            \
    O[i + 3] = s
NOINLINE static double running_four(long n) {
    int64_t s = 0;
    for (long i = 0; i < n; i += 4) { FOUR(i); }
    return s;
}
// The bits of the elements are collected: all below 2^52 in a block of 1024 = only the last sum can go too far
NOINLINE static double running_four_tested(long n) {
    int64_t s = 0;
    for (long q = 0; q < n; q += 1024) {
        long e = q + 1024 < n ? q + 1024 : n;
        uint64_t seen = 0;
        int64_t from = s;
        for (long i = q; i < e; i += 4) {
            seen |= (I[i] | I[i + 1]) | (I[i + 2] | I[i + 3]);
            KEEP(seen);
            FOUR(i);
        }
        if (seen >> 52 || s < from) return -1;
    }
    return s;
}

// ---- products of two fields of a record ----------------------------------------------------------------
NOINLINE static double products_as_rust(long n) {
    int64_t s[4] = {0};
    for (long i = 0; i < n; i += 4)
        EACH(4) {
            const Order *r = R + i + j;
            s[j] -= r->discount;
            KEEP(s[j]);
            MADD(s[j], r->quantity, r->cents);
        }
    return s[0] + s[1] + s[2] + s[3];
}
NOINLINE static double products_each(long n) {
    int64_t s = 0;
    for (long i = 0; i < n; i++) {
        int64_t p, q;
        if (__builtin_mul_overflow(R[i].quantity, R[i].cents, &p) || __builtin_sub_overflow(p, R[i].discount, &q) ||
            __builtin_add_overflow(s, q, &s)) trap();
    }
    return s;
}
// The bits of the operands are collected: all below 2^26 in a block of 512 = nothing in the block can overflow
NOINLINE static double products_collected(long n) {
    int64_t total = 0;
    for (long b = 0; b < n; b += 512) {
        long e = n < b + 512 ? n : b + 512;
        int64_t s[4] = {0};
        uint64_t seen[2] = {0};
        for (long i = b; i + 4 <= e; i += 4)
            EACH(4) {
                const Order *r = R + i + j;
                int64_t q = r->quantity, c = r->cents, d = r->discount;
                uint64_t m = q | c;
                KEEP(m);
                m |= d;
                KEEP(m);
                seen[j & 1] |= m;
                KEEP(seen[j & 1]);
                s[j] -= d;
                KEEP(s[j]);
                MADD(s[j], q, c);
            }
        if ((seen[0] | seen[1]) >> 26) return -1;
        if (__builtin_add_overflow(total, s[0] + s[1] + s[2] + s[3], &total)) trap();
    }
    return total;
}
// Narrow fields: the ranges come from the types, one test of n before the loop
NOINLINE static double products_narrow(long n) {
    int64_t s[4] = {0};
    for (long i = 0; i < n; i += 4)
        EACH(4) {
            const Narrow *r = Q + i + j;
            s[j] -= r->discount;
            KEEP(s[j]);
            __asm__("smaddl %0, %w1, %w2, %0" : "+r"(s[j]) : "r"(r->quantity), "r"(r->cents));
        }
    return s[0] + s[1] + s[2] + s[3];
}
NOINLINE static double products_plain(long n) {
    int64_t s = 0;
    for (long i = 0; i < n; i++) s += R[i].quantity * R[i].cents - R[i].discount;
    return s;
}

// ---- dot product in 32 lanes, fused or not ---------------------------------------------------------------
#define DOT(name, T, V, REGS, LANES, X, Z, s_, STEP)                                                             \
    NOINLINE static double name(long n) {                                                                         \
        V s[REGS];                                                                                                \
        EACH(REGS) s[j] = vdupq_n_##s_(-0.0f);                                                                     \
        for (long i = 0; i < n; i += 32)                                                                          \
            EACH(REGS) {                                                                                          \
                V x = vld1q_##s_(X + i + LANES * j), z = vld1q_##s_(Z + i + LANES * j);                              \
                STEP                                                                                              \
            }                                                                                                     \
        for (int h = REGS / 2; h; h /= 2) EACH(h) s[j] = vaddq_##s_(s[j], s[j + h]);                                \
        return vaddvq_##s_(s[0]);                                                                                  \
    }
DOT(dot_f32_fused, float, float32x4_t, 8, 4, F, G, f32, s[j] = vfmaq_f32(s[j], x, z);)
DOT(dot_f32_apart, float, float32x4_t, 8, 4, F, G, f32, x = vmulq_f32(x, z); __asm__("" : "+w"(x)); s[j] = vaddq_f32(s[j], x);)
DOT(dot_f64_fused, double, float64x2_t, 16, 2, D, E, f64, s[j] = vfmaq_f64(s[j], x, z);)
DOT(dot_f64_apart, double, float64x2_t, 16, 2, D, E, f64, x = vmulq_f64(x, z); __asm__("" : "+w"(x)); s[j] = vaddq_f64(s[j], x);)

// ---- matrix times vector ---------------------------------------------------------------------------------
// One dot product in 32 lanes for each row (spec 6.4, "lanes"). Two rows at a time share the loads of the vector.
enum { M = 512 };
static inline float joined(float32x4_t s[8]) {
    for (int h = 4; h; h /= 2) EACH(h) s[j] = vaddq_f32(s[j], s[j + h]);
    float32x2_t t = vadd_f32(vget_low_f32(s[0]), vget_high_f32(s[0]));
    return vget_lane_f32(t, 0) + vget_lane_f32(t, 1);
}
#define MATVEC(name, ROWS)                                                                                       \
    NOINLINE static double name(long n) {                                                                         \
        for (long r = 0; r < n; r += ROWS) {                                                                       \
            float32x4_t s[ROWS][8];                                                                                \
            for (int k = 0; k < ROWS; k++) EACH(8) s[k][j] = vdupq_n_f32(-0.0f);                                    \
            for (long c = 0; c < n; c += 32)                                                                       \
                EACH(8) {                                                                                          \
                    float32x4_t x = vld1q_f32(G + c + 4 * j);                                                       \
                    for (int k = 0; k < ROWS; k++) s[k][j] = vfmaq_f32(s[k][j], vld1q_f32(W + (r + k) * n + c + 4 * j), x); \
                }                                                                                                  \
            for (int k = 0; k < ROWS; k++) Y[r + k] = joined(s[k]);                                                 \
        }                                                                                                          \
        double t = 0;                                                                                              \
        for (long i = 0; i < n; i++) t = t * 0.5 + Y[i];                                                           \
        return t;                                                                                                  \
    }
MATVEC(matvec_row, 1)
MATVEC(matvec_two_rows, 2)
NOINLINE static double matvec_plain(long n) {
    for (long r = 0; r < n; r++) {
        float s = 0;
        for (long c = 0; c < n; c++) s = fmaf(W[r * n + c], G[c], s);
        Y[r] = s;
    }
    double t = 0;
    for (long i = 0; i < n; i++) t = t * 0.5 + Y[i];
    return t;
}

static void counters(uint64_t *cycles, uint64_t *instructions) {
    struct rusage_info_v4 r;
    proc_pid_rusage(getpid(), RUSAGE_INFO_V4, (rusage_info_t *)&r);
    *cycles = r.ri_cycles, *instructions = r.ri_instructions;
}

static void measure(const char *name, double (*f)(long), double want, long n, double units, int rounds) {
    double least = 1e30, instructions = 0, got = f(n);
    for (int k = 0; k < 25; k++) {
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
    printf("%-20s %8.4f cycles  %7.4f instructions  %s\n", name, least, instructions, got == want ? "" : "WRONG RESULT");
}

int main(void) {
    enum { MOST = 1 << 18, N = 9984, RECORDS = 1500, APART = MOST * 8 + 3 * 131072 };
    char *block;
    if (posix_memalign((void **)&block, 16384, 10l * APART)) return 1;
    void **all[] = {(void **)&I, (void **)&O, (void **)&D, (void **)&E, (void **)&F, (void **)&G, (void **)&W, (void **)&Y,
                    (void **)&R, (void **)&Q};
    EACH(10) *all[j] = block + (long)j * APART;
    uint64_t x = 20261222;
#define NEXT ((int64_t)((x = x * 6364136223846793005u + 1442695040888963407u) >> 33))
    for (long i = 0; i < MOST; i++) {
        I[i] = NEXT;
        D[i] = E[i] = x >> 60;
        F[i] = G[i] = x >> 62;
        W[i] = x >> 61;
    }
    for (int i = 0; i < RECORDS; i++) {
        R[i].quantity = Q[i].quantity = NEXT & 15;
        R[i].cents = Q[i].cents = NEXT & 0xffff;
        R[i].discount = Q[i].discount = NEXT & 255;
    }
    int64_t t = 0;
    double d32 = 0, d64 = 0;
    for (int i = 0; i < N; i++) t += I[i], d32 += F[i] * G[i], d64 += D[i] * E[i];
#define T(f, want, n, units, rounds) measure(#f, f, want, n, units, rounds)
    T(sum_wraps, t, N, N, 300);
    T(sum_watched, t, N, N, 300);
    T(sum_sticky, t, N, N, 300);
    T(running_each, t, N, N, 300);
    T(running_four, t, N, N, 300);
    T(running_four_tested, t, N, N, 300);
    double p = products_plain(RECORDS);
    T(products_as_rust, p, RECORDS, RECORDS, 2000);
    T(products_each, p, RECORDS, RECORDS, 2000);
    T(products_collected, p, RECORDS, RECORDS, 2000);
    T(products_narrow, p, RECORDS, RECORDS, 2000);
    T(dot_f32_fused, d32, N, N, 300);
    T(dot_f32_apart, d32, N, N, 300);
    T(dot_f64_fused, d64, N, N, 300);
    T(dot_f64_apart, d64, N, N, 300);
    double y = matvec_plain(M);
    T(matvec_row, y, M, M * M, 50);
    T(matvec_two_rows, y, M, M * M, 50);
}
