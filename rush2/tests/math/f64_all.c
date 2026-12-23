// f64_all THOUSANDS [NAME...]: compares the f64 functions with MPFR on special values, on random points of the interval
// where most happens, on random bits, and close to the zeros of the trigonometric functions.
// f64_all FILE [NAME...]: compares them with the exact values of a file made by vectors.py; needs no MPFR.
// Always scalar and vector form bit by bit. Prints for each function the largest error in units in the last place.
#include "math_f64.c"
#include <pthread.h>
#include <stdio.h>
#ifdef MPFR
#include <mpfr.h>
#endif

typedef double (*S1)(double);
typedef float64x2_t (*V1)(float64x2_t);
typedef double (*S2)(double, double);
typedef float64x2_t (*V2)(float64x2_t, float64x2_t);
typedef struct { double hi, lo; } Exact;            // the exact value is hi + lo ulp(hi), hi is the nearest number
typedef struct { const char *name; S1 s; V1 v; S2 s2; V2 v2; double limit, low, high; } Fn;

static const Fn fns[] = {
#define F(name, limit, low, high) { #name, name##_f64, name##_f64_v, 0, 0, limit, low, high },
#define G(name, limit) { #name, 0, 0, name##_f64, name##_f64_v, limit, 0, 0 },
#include "f64_list.h"
#undef F
#undef G
};
enum { NF = sizeof fns / sizeof *fns, THREADS = 4 };

static const double special[] = { 0.0, 0x1p-1074, 0x1.8p-1060, 0x1.ffffffffffffep-1023, 0x1p-1022, 0x1p-1000, 0x1p-500, 0x1p-60, 0x1p-30, 0x1p-27, 0.25, 0.5, 0x1.fffffffffffffp-1, 1.0,
    0x1.0000000000001p0, 1.5, 2.0, 2.5, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 10.0, 20.0, 31.0, 33.5, 36.0, 39.0, 170.0, 171.5, 172.0, 709.0, 709.782712893384, 709.8, 710.4, 710.5, 745.13321910194, 745.2, 746.0,
    1023.0, 1024.0, 1074.0, 1075.0, 1e10, 0x1p40, 0x1.0000000000001p40, 0x1.fffffffffffffp51, 0x1.fffffffffffffp52, 0x1p53, 0x1.0000000000001p53, 0x1p63, 0x1p500, 0x1.6ac5b262ca1ffp849,
    0x1p1000, 0x1.fffffffffffffp1023, INFINITY, NAN };
enum { NS = sizeof special / sizeof *special };

static uint64_t next(uint64_t *s) {
    uint64_t z = (*s += 0x9e3779b97f4a7c15ull);
    z = (z ^ z >> 30) * 0xbf58476d1ce4e5b9ull;
    z = (z ^ z >> 27) * 0x94d049bb133111ebull;
    return z ^ z >> 31;
}

static double unit(uint64_t *s) { return (double)(next(s) >> 11) * 0x1p-53; }

// exponent of the last place of the exact value; `less`: it is a little nearer to zero than r
static int last_place(double r, int less) {
    double a = fabs(r);
    if (isinf(a)) return 971;
    if (a <= 0x1p-1022) return -1074;
    int e;
    double m = frexp(a, &e);
    return e - 53 - (m == 0.5 && less);
}

typedef struct { const Fn *f; uint64_t n, seed, bad, differ, wrong, count; double worst, x, y, got; Exact ref; double bx, by, bgot; Exact bref; double dx, dy; } Job;

static void compare(Job *j, double x, double y, double a, Exact r) {
    j->count++;
    if (bits_u64_f64(a) == bits_u64_f64(r.hi) || (a != a && r.hi != r.hi)) { if (a != a || isinf(a)) return; }
    else {
        j->wrong++;
        if (a != a || r.hi != r.hi || (isinf(a) && fabs(r.hi) < 0x1.fffffffffffffp1023) || (a == 0 && r.hi == 0) || (isinf(r.hi) && !isinf(a))) {
            if (!j->bad++) { j->bx = x; j->by = y; j->bgot = a; j->bref = r; }
            return;
        }
        if (isinf(a)) return;
    }
    double e = fabs(ldexp(a - r.hi, -last_place(r.hi, r.lo != 0 && signbit(r.lo) != signbit(r.hi))) - r.lo);
    if (e > j->worst) { j->worst = e; j->x = x; j->y = y; j->got = a; j->ref = r; }
}

static double run(Job *j, double x, double y) {
    const Fn *f = j->f;
    double a = f->s ? f->s(x) : f->s2(x, y), g[2];
    // the other lane has another value, so that a function that mixes lanes is found
    float64x2_t vx = { 0.75, x }, vy = { 1.25, y };
    vst1q_f64(g, f->s ? f->v(vx) : f->v2(vx, vy));
    if (bits_u64_f64(a) != bits_u64_f64(g[1]) && !(a != a && g[1] != g[1])) { if (!j->differ++) { j->dx = x; j->dy = y; } }
    return a;
}

#ifdef MPFR
enum { PREC = 160 };

static Exact split_exact(mpfr_t r) {
    Exact e;
    e.hi = mpfr_get_d(r, MPFR_RNDN);
    if (isinf(e.hi) || e.hi != e.hi) { e.lo = 0; return e; }
    mpfr_sub_d(r, r, e.hi, MPFR_RNDN);
    if (mpfr_zero_p(r)) { e.lo = 0; return e; }
    mpfr_mul_2si(r, r, -last_place(e.hi, !!mpfr_signbit(r) != !!signbit(e.hi)), MPFR_RNDN);
    e.lo = mpfr_get_d(r, MPFR_RNDN);
    return e;
}

static Exact exact(const char *f, double a, double b) {
    static _Thread_local mpfr_t x, y, r, t;
    static _Thread_local int ready;
    if (!ready) { mpfr_inits2(PREC, x, y, r, t, (mpfr_ptr)0); ready = 1; }
    mpfr_set_d(x, a, MPFR_RNDN);
    mpfr_set_d(y, b, MPFR_RNDN);
#define IS(n) (strcmp(f, n) == 0)
    if IS("exp") mpfr_exp(r, x, MPFR_RNDN);
    else if IS("exp2") mpfr_exp2(r, x, MPFR_RNDN);
    else if IS("exp_m1") mpfr_expm1(r, x, MPFR_RNDN);
    else if IS("ln") mpfr_log(r, x, MPFR_RNDN);
    else if IS("log2") mpfr_log2(r, x, MPFR_RNDN);
    else if IS("log10") mpfr_log10(r, x, MPFR_RNDN);
    else if IS("ln_1p") mpfr_log1p(r, x, MPFR_RNDN);
    else if IS("sin") mpfr_sin(r, x, MPFR_RNDN);
    else if IS("cos") mpfr_cos(r, x, MPFR_RNDN);
    else if IS("tan") mpfr_tan(r, x, MPFR_RNDN);
    else if IS("asin") mpfr_asin(r, x, MPFR_RNDN);
    else if IS("acos") mpfr_acos(r, x, MPFR_RNDN);
    else if IS("atan") mpfr_atan(r, x, MPFR_RNDN);
    else if IS("sinh") mpfr_sinh(r, x, MPFR_RNDN);
    else if IS("cosh") mpfr_cosh(r, x, MPFR_RNDN);
    else if IS("tanh") mpfr_tanh(r, x, MPFR_RNDN);
    else if IS("cbrt") mpfr_cbrt(r, x, MPFR_RNDN);
    else if IS("erf") mpfr_erf(r, x, MPFR_RNDN);
    else if IS("rsqrt") { mpfr_rec_sqrt(r, x, MPFR_RNDN); if (a == 0) mpfr_set_inf(r, signbit(a) ? -1 : 1); }
    else if IS("gamma") { mpfr_gamma(r, x, MPFR_RNDN); }
    else if IS("sigmoid") { mpfr_neg(t, x, MPFR_RNDN); mpfr_exp(t, t, MPFR_RNDN); mpfr_add_ui(t, t, 1, MPFR_RNDN); mpfr_ui_div(r, 1, t, MPFR_RNDN); }
    else if IS("silu") { mpfr_neg(t, x, MPFR_RNDN); mpfr_exp(t, t, MPFR_RNDN); mpfr_add_ui(t, t, 1, MPFR_RNDN); mpfr_div(r, x, t, MPFR_RNDN); if (a == -INFINITY) mpfr_set_d(r, -0.0, MPFR_RNDN); }
    else if IS("softplus") { mpfr_abs(t, x, MPFR_RNDN); mpfr_neg(t, t, MPFR_RNDN); mpfr_exp(t, t, MPFR_RNDN); mpfr_log1p(r, t, MPFR_RNDN); if (a > 0) mpfr_add(r, r, x, MPFR_RNDN); }
    else if IS("gelu") {
        mpfr_set_ui(t, 2, MPFR_RNDN); mpfr_sqrt(t, t, MPFR_RNDN); mpfr_div(t, x, t, MPFR_RNDN); mpfr_neg(t, t, MPFR_RNDN);
        mpfr_erfc(t, t, MPFR_RNDN); mpfr_mul(r, x, t, MPFR_RNDN); mpfr_div_2ui(r, r, 1, MPFR_RNDN); if (a == -INFINITY) mpfr_set_d(r, -0.0, MPFR_RNDN);
    }
    else if IS("pow") mpfr_pow(r, x, y, MPFR_RNDN);
    else if IS("atan2") mpfr_atan2(r, x, y, MPFR_RNDN);
    else if IS("hypot") mpfr_hypot(r, x, y, MPFR_RNDN);
    else if IS("rem") mpfr_fmod(r, x, y, MPFR_RNDN);
    else { printf("no exact %s\n", f); exit(1); }
    return split_exact(r);
}

static double near_zero(uint64_t *s) {
    // the number next to a random multiple of pi/2
    static _Thread_local mpfr_t p;
    static _Thread_local int ready;
    if (!ready) { mpfr_init2(p, 1200); mpfr_const_pi(p, MPFR_RNDN); mpfr_div_2ui(p, p, 1, MPFR_RNDN); ready = 1; }
    mpfr_t q;
    mpfr_init2(q, 1200);
    uint64_t k = next(s) >> next(s) % 64;
    mpfr_mul_d(q, p, ldexp((double)k, next(s) % 4 ? 0 : (int)(next(s) % 900)), MPFR_RNDN);
    double x = mpfr_get_d(q, MPFR_RNDN);
    mpfr_clear(q);
    int64_t off = (int64_t)(next(s) % 5) - 2;
    return bits_f64_u64(bits_u64_f64(x) + (uint64_t)off);
}

static void point(const Fn *f, uint64_t *s, double *x, double *y) {
    uint64_t a = next(s), b = next(s), kind = next(s) % 8;
    *y = 0;
    if (f->s) {
        if (kind < 5) *x = f->low + (f->high - f->low) * unit(s);
        else if (kind == 5) *x = bits_f64_u64(a);
        else if (kind == 6) *x = bits_f64_u64((a & 0x800fffffffffffffull) | (1023 - 70 + b % 82) << 52);
        else *x = f->s == sin_f64 || f->s == cos_f64 || f->s == tan_f64 ? near_zero(s) : bits_f64_u64((a & 0x000fffffffffffffull) >> b % 50 | 0x3ff0000000000000ull);
        return;
    }
    *x = bits_f64_u64(a);
    *y = bits_f64_u64(b);
    if (f->s2 == pow_f64) {
        if (kind == 0) return;
        *x = bits_f64_u64((a & 0xfffffffffffffull) | (kind < 5 ? 1022 + (b >> 60 & 1) : 1 + b % 2046) << 52);
        double l = log2(*x);
        *y = (unit(s) * 2200 - 1100) / (l == 0 ? 1 : l);
    } else if (kind) {
        int e = (int)(a >> 52 & 0x7ff) + (int)(next(s) % (kind < 5 ? 5 : 301)) - (kind < 5 ? 2 : 150);
        e = e < 0 ? 0 : e > 2046 ? 2046 : e;
        *y = bits_f64_u64((b & 0x800fffffffffffffull) | (uint64_t)e << 52);
    }
}

static void *work(void *p) {
    Job *j = p;
    uint64_t s = j->seed;
    for (uint64_t k = 0; k < j->n; k++) {
        double x, y;
        point(j->f, &s, &x, &y);
        compare(j, x, y, run(j, x, y), exact(j->f->name, x, y));
    }
    return 0;
}
#endif

static int report(Job a) {
    int two = a.f->s2 != 0, ok = a.count && a.bad == 0 && a.differ == 0 && a.worst <= a.f->limit;
    printf("%-10s %-4s max %.4f ulp at (%.17g", a.f->name, ok ? "ok" : "BAD", a.worst, a.x);
    if (two) printf(", %.17g", a.y);
    printf(") = %.17g, %.2f%% of %llu not nearest", a.got, 100.0 * a.wrong / (a.count ? a.count : 1), (unsigned long long)a.count);
    if (a.bad) printf("; %llu special values wrong, first (%.17g, %.17g) = %.17g, exact %.17g", (unsigned long long)a.bad, a.bx, a.by, a.bgot, a.bref.hi);
    if (a.differ) printf("; %llu differ between scalar and vector form, first (%.17g, %.17g)", (unsigned long long)a.differ, a.dx, a.dy);
    printf("\n");
    fflush(stdout);
    return ok;
}

static int wanted(int argc, char **argv, const char *name) {
    for (int i = 2; i < argc; i++) if (strcmp(argv[i], name) == 0) return 1;
    return argc <= 2;
}

int main(int argc, char **argv) {
    int failed = 0;
    if (argc < 2) { printf("f64_all THOUSANDS|FILE [NAME...]\n"); return 2; }
    char *end;
    double thousands = strtod(argv[1], &end);
    if (*end) {
        FILE *in = fopen(argv[1], "r");
        if (!in) { printf("no file %s\n", argv[1]); return 2; }
        Job j[NF] = { 0 };
        char line[400], name[20];
        double x, y, hi, lo;
        while (fgets(line, sizeof line, in)) {
            if (sscanf(line, "%19s %la %la %la %la", name, &x, &y, &hi, &lo) != 5) { printf("wrong line %s", line); return 2; }
            for (int k = 0; k < NF; k++) if (strcmp(fns[k].name, name) == 0) {
                j[k].f = &fns[k];
                compare(&j[k], x, y, run(&j[k], x, y), (Exact){ hi, lo });
            }
        }
        fclose(in);
        for (int k = 0; k < NF; k++) if (wanted(argc, argv, fns[k].name)) { j[k].f = &fns[k]; failed += !report(j[k]); }
        return failed != 0;
    }
#ifdef MPFR
    for (int k = 0; k < NF; k++) {
        if (!wanted(argc, argv, fns[k].name)) continue;
        Job j[THREADS + 1];
        pthread_t t[THREADS];
        j[THREADS] = (Job){ .f = &fns[k] };
        for (int a = 0; a < 2 * NS; a++)
            for (int b = 0; b < (fns[k].s ? 1 : 2 * NS); b++) {
                double x = a & 1 ? -special[a >> 1] : special[a >> 1], y = b & 1 ? -special[b >> 1] : special[b >> 1];
                compare(&j[THREADS], x, y, run(&j[THREADS], x, y), exact(fns[k].name, x, y));
            }
        for (int i = 0; i < THREADS; i++) {
            j[i] = (Job){ .f = &fns[k], .n = (uint64_t)(thousands * 1e3 / THREADS), .seed = (uint64_t)(i + 1) * 0x123456789abcdefull };
            pthread_create(&t[i], 0, work, &j[i]);
        }
        Job a = j[THREADS];
        for (int i = 0; i < THREADS; i++) {
            pthread_join(t[i], 0);
            if (j[i].worst > a.worst) { a.worst = j[i].worst; a.x = j[i].x; a.y = j[i].y; a.got = j[i].got; a.ref = j[i].ref; }
            if (j[i].bad && !a.bad) { a.bx = j[i].bx; a.by = j[i].by; a.bgot = j[i].bgot; a.bref = j[i].bref; }
            if (j[i].differ && !a.differ) { a.dx = j[i].dx; a.dy = j[i].dy; }
            a.bad += j[i].bad; a.differ += j[i].differ; a.wrong += j[i].wrong; a.count += j[i].count;
        }
        failed += !report(a);
    }
    return failed != 0;
#else
    (void)failed;
    printf("this program was built without MPFR\n");
    return 2;
#endif
}
