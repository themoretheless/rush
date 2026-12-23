// f32_two [z]MILLIONS [NAME...]: compares the f32 functions of two arguments with the f64 functions of the system on
// random pairs of several kinds and on all pairs of special values, scalar and vector form bit by bit. With z the
// processor takes subnormal f32 for zero, as kernels do.
#include "math_f32.c"
#include <pthread.h>

typedef float (*S2)(float, float);
typedef float32x4_t (*V2)(float32x4_t, float32x4_t);
typedef double (*R2)(double, double);
typedef struct { const char *name; S2 s; V2 v; R2 r; double limit; int kind; } Fn;

static double r_pow(double x, double y) { return pow(x, y); }

static const Fn fns[] = {
#define G(name, ref, limit, kind) { #name, name##_f32, name##_f32_v, ref, limit, kind },
#include "f32_list2.h"
#undef G
};

static const float special[] = { 0.0f, 0x1p-149f, 0x1.8p-140f, 0x1p-126f, 0x1p-100f, 0.25f, 0.5f, 0x1.fffffep-1f, 1.0f, 0x1.000002p0f, 1.5f, 2.0f, 2.5f, 3.0f, 4.0f, 5.0f,
    31.0f, 33.5f, 127.0f, 128.0f, 149.0f, 150.0f, 1e10f, 0x1.fffffep22f, 0x1.fffffep23f, 0x1p24f, 0x1.000002p24f, 0x1p31f, 0x1p100f, 0x1.fffffep127f, INFINITY, NAN };
enum { NS = sizeof special / sizeof *special, THREADS = 4 };

static double ulp32(double r) {
    r = fabs(r);
    if (r < 0x1p-126) return 0x1p-149;
    if (r > 0x1.fffffep127) return 0x1p104;
    int e;
    frexp(r, &e);
    return ldexp(1.0, e - 24);
}

static uint64_t next(uint64_t *s) {
    uint64_t z = (*s += 0x9e3779b97f4a7c15ull);
    z = (z ^ z >> 30) * 0xbf58476d1ce4e5b9ull;
    z = (z ^ z >> 27) * 0x94d049bb133111ebull;
    return z ^ z >> 31;
}

static int ftz;
static void flush_subnormals(void) { __builtin_arm_wsr64("FPCR", __builtin_arm_rsr64("FPCR") | 1 << 24); }
static double in(float x) { return ftz && fabsf(x) < 0x1p-126f ? copysign(0.0, x) : (double)x; }

typedef struct { const Fn *f; uint64_t n, seed, bad, differ, wrong, count; double worst, ref, bad_ref; float x, y, got, bx, by, bgot, dx, dy; } Job;

static void check(Job *j, const float *x, const float *y, int n) {
    float g[4];
    vst1q_f32(g, j->f->v(vld1q_f32(x), vld1q_f32(y)));
    for (int i = 0; i < n; i++) {
        float a = j->f->s(x[i], y[i]);
        double r = j->f->r(in(x[i]), in(y[i]));
        float rf = (float)r;
        j->count++;
        if (bits_u32_f32(a) != bits_u32_f32(g[i]) && !(a != a && g[i] != g[i])) { if (!j->differ++) { j->dx = x[i]; j->dy = y[i]; } }
        if (ftz && fabs(r) < 0x1p-126) {
            if (fabsf(a) > 0x1p-126f || signbit(a) != signbit(r) || a != a) { if (!j->bad++) { j->bx = x[i]; j->by = y[i]; j->bgot = a; j->bad_ref = r; } }
            continue;
        }
        if (bits_u32_f32(a) == bits_u32_f32(rf) || (a != a && r != r)) { if (a != a || isinf(a)) continue; }
        else {
            j->wrong++;
            if (a != a || r != r || (isinf(a) && fabs(r) < 0x1.fffffp127) || (a == 0 && rf == 0) || (isinf(r) && !isinf(a))) {
                if (!j->bad++) { j->bx = x[i]; j->by = y[i]; j->bgot = a; j->bad_ref = r; }
                continue;
            }
            if (isinf(a)) continue;
        }
        double e = fabs((double)a - r) / ulp32(r);
        if (e > j->worst) { j->worst = e; j->x = x[i]; j->y = y[i]; j->got = a; j->ref = r; }
    }
}

static void *work(void *p) {
    Job *j = p;
    uint64_t s = j->seed;
    if (ftz) flush_subnormals();
    float x[4], y[4];
    for (uint64_t k = 0; k < j->n; k += 4) {
        for (int i = 0; i < 4; i++) {
            uint64_t a = next(&s), b = next(&s);
            uint32_t kind = (b >> 32) % 4;
            x[i] = bits_f32_u32((uint32_t)a);
            y[i] = bits_f32_u32((uint32_t)(a >> 32));
            if (j->f->kind == 1 && kind) {
                // pow: a result inside the range of f32
                x[i] = bits_f32_u32(((uint32_t)a & 0x7fffff) | (kind == 1 ? 0x3f000000 + ((uint32_t)b & 0x800000) : ((uint32_t)(b % 254) + 1) << 23));
                double l = log2(x[i]);
                y[i] = (float)(((double)(a >> 32) / 4294967296.0 * 300 - 150) / (l == 0 ? 1 : l));
            } else if (kind) {
                // exponents close to each other
                int e = (int)(((uint32_t)a >> 23) & 0xff) + (int)(b % (kind == 1 ? 5 : 61)) - (kind == 1 ? 2 : 30);
                e = e < 0 ? 0 : e > 254 ? 254 : e;
                y[i] = bits_f32_u32(((uint32_t)(a >> 32) & 0x807fffff) | (uint32_t)e << 23);
            }
        }
        check(j, x, y, 4);
    }
    return 0;
}

int main(int argc, char **argv) {
    if (argc > 1 && argv[1][0] == 'z') { ftz = 1; argv[1]++; }
    double millions = argc > 1 ? atof(argv[1]) : 1;
    if (ftz) flush_subnormals();
    int failed = 0, count = 0;
    for (size_t k = 0; k < sizeof fns / sizeof *fns; k++) {
        int wanted = argc <= 2;
        for (int i = 2; i < argc; i++) wanted |= strcmp(argv[i], fns[k].name) == 0;
        if (!wanted) continue;
        Job j[THREADS + 1];
        pthread_t t[THREADS];
        j[THREADS] = (Job){ .f = &fns[k] };
        for (int a = 0; a < 2 * NS; a++)
            for (int b = 0; b < 2 * NS; b++) {
                float x[4], y[4];
                for (int i = 0; i < 4; i++) { x[i] = a & 1 ? -special[a >> 1] : special[a >> 1]; y[i] = b & 1 ? -special[b >> 1] : special[b >> 1]; }
                check(&j[THREADS], x, y, 1);
            }
        for (int i = 0; i < THREADS; i++) {
            j[i] = (Job){ .f = &fns[k], .n = (uint64_t)(millions * 1e6 / THREADS), .seed = (uint64_t)(i + 1) * 0x123456789abcdefull };
            pthread_create(&t[i], 0, work, &j[i]);
        }
        Job a = j[THREADS];
        for (int i = 0; i < THREADS; i++) {
            pthread_join(t[i], 0);
            if (j[i].worst > a.worst) { a.worst = j[i].worst; a.x = j[i].x; a.y = j[i].y; a.got = j[i].got; a.ref = j[i].ref; }
            if (j[i].bad && !a.bad) { a.bx = j[i].bx; a.by = j[i].by; a.bgot = j[i].bgot; a.bad_ref = j[i].bad_ref; }
            if (j[i].differ && !a.differ) { a.dx = j[i].dx; a.dy = j[i].dy; }
            a.bad += j[i].bad; a.differ += j[i].differ; a.wrong += j[i].wrong; a.count += j[i].count;
        }
        int ok = a.bad == 0 && a.differ == 0 && a.worst <= fns[k].limit;
        printf("%-10s %-4s max %.4f ulp at (%.9g, %.9g) (got %.9g, exact %.12g), %.2f%% not nearest", fns[k].name, ok ? "ok" : "BAD", a.worst, a.x, a.y, a.got, a.ref, 100.0 * a.wrong / a.count);
        if (a.bad) printf("; %llu special values wrong, first (%.9g, %.9g) = %.9g, exact %.9g", (unsigned long long)a.bad, a.bx, a.by, a.bgot, a.bad_ref);
        if (a.differ) printf("; %llu differ between scalar and vector form, first (%.9g, %.9g)", (unsigned long long)a.differ, a.dx, a.dy);
        printf("\n");
        fflush(stdout);
        failed += !ok;
        count++;
    }
    if (count == 0) { printf("nothing was compared\n"); return 1; }
    return failed != 0;
}
