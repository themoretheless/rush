// f32_all [z]STEP[:LOW:HIGH] [NAME...]: compares the f32 functions of std/math.rush, translated by tools/rush2c.py, with the f64
// functions of the system for every STEP-th bit pattern (1 = all 2^32), scalar and vector form bit by bit.
// With z the processor takes subnormal f32 for zero, as kernels do; the results have to be right for that too.
// Prints for each function the largest error in units in the last place, where it is, and the share of results
// that are not the nearest number.
#include "math_f32.c"
#include <pthread.h>
#include <stdatomic.h>

typedef float (*S1)(float);
typedef float32x4_t (*V1)(float32x4_t);
typedef double (*R1)(double);
typedef struct { const char *name; S1 s; V1 v; R1 r; double limit; } Fn;

#include "math_ref.h"

static const Fn fns[] = {
#define F(name, ref, limit) { #name, name##_f32, name##_f32_v, ref, limit },
#include "f32_list.h"
#undef F
};

typedef struct { const Fn *f; double worst; float at, got; double ref; uint64_t wrong, n, bad; float bad_at, bad_got; double bad_ref; uint64_t differ; float differ_at; } Job;

// the bit patterns of |x| to test and the next piece that nobody has taken
static uint64_t step = 4099, first = 0, last = 1ull << 31;
static int ftz;
static _Atomic uint64_t next_piece;
enum { PIECE = 1 << 20, THREADS = 4 };

static double ulp32(double r) {
    r = fabs(r);
    if (r < 0x1p-126) return 0x1p-149;
    if (r > 0x1.fffffep127) return 0x1p104;
    int e;
    frexp(r, &e);
    return ldexp(1.0, e - 24);
}

static void flush_subnormals(void) { __builtin_arm_wsr64("FPCR", __builtin_arm_rsr64("FPCR") | 1 << 24); }

static void *work(void *p) {
    Job *j = p;
    if (ftz) flush_subnormals();
    enum { N = 1024 };
    float x[N], y[N], w[N];
    for (;;) {
        uint64_t k = atomic_fetch_add(&next_piece, 1), from = first + (k >> 1) * PIECE;
        if (from >= last) return 0;
        uint64_t to = from + PIECE < last ? from + PIECE : last;
        uint32_t sign = (uint32_t)(k & 1) << 31;
    for (uint64_t b = from + (step - from % step) % step; b < to;) {
        int n = 0;
        for (; n < N && b < to; n++, b += step) x[n] = bits_f32_u32((uint32_t)b | sign);
        for (int i = n; i < N; i++) x[i] = 1.0f;
        for (int i = 0; i < n; i++) y[i] = j->f->s(x[i]);
        for (int i = 0; i < N; i += 4) vst1q_f32(w + i, j->f->v(vld1q_f32(x + i)));
        for (int i = 0; i < n; i++) {
            float g = y[i];
            if (bits_u32_f32(g) != bits_u32_f32(w[i]) && !(g != g && w[i] != w[i])) { if (!j->differ++) j->differ_at = x[i]; }
            double r = j->f->r(ftz && fabsf(x[i]) < 0x1p-126f ? copysign(0.0, x[i]) : (double)x[i]);
            j->n++;
            if (ftz && fabs(r) < 0x1p-126) {
                // a result just below the normal numbers may have been rounded up to one
                if (fabsf(g) > 0x1p-126f || signbit(g) != signbit(r) || g != g) { if (!j->bad++) { j->bad_at = x[i]; j->bad_got = g; j->bad_ref = r; } }
                continue;
            }
            float rf = (float)r;
            if (bits_u32_f32(g) == bits_u32_f32(rf) || (g != g && r != r)) {
                if (g != g || isinf(g)) continue;
            } else {
                j->wrong++;
                // a wrong special value: NaN, infinity, the sign of zero
                if (g != g || r != r || (isinf(g) && fabs(r) < 0x1.fffffep127) || (g == 0 && rf == 0) || (isinf(r) && !isinf(g))) {
                    if (!j->bad++) { j->bad_at = x[i]; j->bad_got = g; j->bad_ref = r; }
                    continue;
                }
                if (isinf(g)) continue;
            }
            double e = fabs((double)g - r) / ulp32(r);
            if (e > j->worst) { j->worst = e; j->at = x[i]; j->got = g; j->ref = r; }
        }
    }
    }
}

static uint64_t pattern(const char *t) { return bits_u32_f32(strtof(t, 0)) & 0x7fffffff; }

int main(int argc, char **argv) {
    // STEP or STEP:LOW:HIGH, the range of |x|
    if (argc > 1) {
        if (argv[1][0] == 'z') { ftz = 1; argv[1]++; }
        step = strtoull(argv[1], 0, 10);
        char *lo = strchr(argv[1], ':');
        if (lo) { char *hi = strchr(lo + 1, ':'); first = pattern(lo + 1); last = pattern(hi + 1) + 1; }
    }
    int failed = 0, count = 0;
    for (size_t k = 0; k < sizeof fns / sizeof *fns; k++) {
        int wanted = argc <= 2;
        for (int i = 2; i < argc; i++) wanted |= strcmp(argv[i], fns[k].name) == 0;
        if (!wanted) continue;
        Job j[THREADS];
        pthread_t t[THREADS];
        atomic_store(&next_piece, 0);
        for (int i = 0; i < THREADS; i++) {
            j[i] = (Job){ .f = &fns[k] };
            pthread_create(&t[i], 0, work, &j[i]);
        }
        Job a = { 0 };
        for (int i = 0; i < THREADS; i++) {
            pthread_join(t[i], 0);
            if (j[i].worst > a.worst) { a.worst = j[i].worst; a.at = j[i].at; a.got = j[i].got; a.ref = j[i].ref; }
            if (j[i].bad && !a.bad) { a.bad_at = j[i].bad_at; a.bad_got = j[i].bad_got; a.bad_ref = j[i].bad_ref; }
            if (j[i].differ && !a.differ) a.differ_at = j[i].differ_at;
            a.bad += j[i].bad; a.differ += j[i].differ; a.wrong += j[i].wrong; a.n += j[i].n;
        }
        int ok = a.bad == 0 && a.differ == 0 && a.worst <= fns[k].limit;
        printf("%-10s %-4s max %.4f ulp at %.9g (got %.9g, exact %.12g), %.2f%% not nearest", fns[k].name, ok ? "ok" : "BAD", a.worst, a.at, a.got, a.ref, 100.0 * a.wrong / a.n);
        if (a.bad) printf("; %llu special values wrong, first f(%.9g) = %.9g, exact %.9g", (unsigned long long)a.bad, a.bad_at, a.bad_got, a.bad_ref);
        if (a.differ) printf("; %llu differ between scalar and vector form, first at %.9g", (unsigned long long)a.differ, a.differ_at);
        printf("\n");
        fflush(stdout);
        failed += !ok;
        count++;
    }
    if (count == 0) { printf("nothing was compared\n"); return 1; }
    return failed != 0;
}
