// roots: Tensor.solve<f64> Tensor.solve_all<f64> Tensor.inverse<f64> Tensor.det<f64> Tensor.lu<f64> Tensor.cholesky<f64> Tensor.qr<f64> Tensor.least_squares<f64> Tensor.eigh<f64> Tensor.svd<f64> Tensor.solve<f32> Tensor.solve_all<f32> Tensor.inverse<f32> Tensor.det<f32> Tensor.lu<f32> Tensor.cholesky<f32> Tensor.qr<f32> Tensor.least_squares<f32> Tensor.eigh<f32> Tensor.svd<f32> Rng.normal Rng.f64
// linalg: the C translation of std/linalg.rush. What a decomposition promises is computed with twice the digits: the product of its
// parts is the matrix, the vectors have length 1 and stand at right angles. Errors are measured as the theory promises them: by the
// length of a column (lu, qr), by the greatest value (eigh, svd), by |a| |x| + |b| (solve).
#include "module.c"

typedef struct { double h, l; } dd;
static inline dd fast(double a, double b) { double s = a + b; return (dd){ s, b - (s - a) }; }
static inline dd plus(dd a, dd b) { double s = a.h + b.h, t = s - a.h; return fast(s, (a.h - (s - t)) + (b.h - t) + a.l + b.l); }
static inline dd plus_product(dd s, double a, double b) { double p = a * b; return plus(s, (dd){ p, fma(a, b, -p) }); }
static inline dd scaled(dd a, double b) { double p = a.h * b; return fast(p, fma(a.h, b, -p) + a.l * b); }

static int bad, tests;
#define EPS_f64 0x1p-52
#define EPS_f32 0x1p-23
typedef struct { const char *name; double worst; int n, m; const char *kind; } Seen;
static Seen seen[40];
static void see(int i, const char *name, double e, int n, int m, const char *kind) {
    tests++;
    if (!(e <= seen[i].worst) || !seen[i].name) seen[i] = (Seen){ name, e, n, m, kind };
}

static Rng rng = { 4 };
static double *room(int64_t n) { return calloc((size_t)(n > 0 ? n : 1), 8); }

// the kinds of matrices; all are made in double
enum { NORMAL, WHOLE, GRADED, LOW_RANK, HILBERT, LARGE, SMALLEST, UNIT, ZERO, EQUAL, KINDS };
static const char *kinds[] = { "normal", "whole", "graded", "low rank", "Hilbert", "huge", "tiny", "unit", "zero", "equal" };
static void make(double *a, int n, int m, int kind, double top) {
    for (int i = 0; i < n; i++) for (int j = 0; j < m; j++) {
        double x = normal_Rng(&rng);
        a[i * m + j] = kind == NORMAL ? x : kind == WHOLE ? floor(x * 4) : kind == GRADED ? x * pow(10, -12.0 * i / (n + 1) + 3.0 * j / (m + 1)) : kind == HILBERT ? 1.0 / (i + j + 1) :
            kind == LARGE ? x * (top / 1e6) : kind == SMALLEST ? x * (1e6 / top) : kind == UNIT ? (i == j) : kind == EQUAL ? 1 : 0;
    }
    if (kind == LOW_RANK) {
        int r = (n < m ? n : m) / 2; double *u = room(n * r), *v = room(r * m);
        for (int i = 0; i < n * r; i++) u[i] = normal_Rng(&rng);
        for (int i = 0; i < r * m; i++) v[i] = normal_Rng(&rng);
        for (int i = 0; i < n; i++) for (int j = 0; j < m; j++) { double s = 0; for (int k = 0; k < r; k++) s += u[i * r + k] * v[k * m + j]; a[i * m + j] = s; }
        free(u); free(v);
    }
}

#define CHECKS(T, t, EPS, TOP) \
/* greatest |a - b diag(d) c| over the greatest of d, or over the length of the column without d. ct: c is stored by columns */ \
static double off_product_##t(const T *a, const T *b, const T *d, const T *c, int n, int k, int m, int ct) { \
    double all = 0, top = 0; for (int p = 0; d && p < k; p++) top = fmax(top, fabs(d[p])); \
    for (int j = 0; j < m; j++) { double far = 0; if (!d) { top = 0; for (int i = 0; i < n; i++) top = hypot(top, a[i * m + j]); } \
      for (int i = 0; i < n; i++) { \
        dd s = { 0, 0 }; \
        for (int p = 0; p < k; p++) { double x = b[i * k + p], y = ct ? c[j * k + p] : c[p * m + j]; s = d ? plus(s, scaled(plus_product((dd){ 0 }, x, d[p]), y)) : plus_product(s, x, y); } \
        s = plus(s, (dd){ -(double)a[i * m + j], 0 }); \
        far = fmax(far, s.h != s.h ? INFINITY : fabs(s.h)); } \
      all = fmax(all, far == 0 ? 0 : far / top); } \
    return all / EPS; } \
/* greatest |q q^T - 1| of the rows, or q^T q of the columns */ \
static double off_right_##t(const T *q, int n, int m, int columns) { \
    double far = 0; int k = columns ? m : n, h = columns ? n : m; \
    for (int i = 0; i < k; i++) for (int j = 0; j <= i; j++) { \
        dd s = { i == j ? -1 : 0, 0 }; \
        for (int p = 0; p < h; p++) s = columns ? plus_product(s, q[p * m + i], q[p * m + j]) : plus_product(s, q[i * m + p], q[j * m + p]); \
        far = fmax(far, s.h != s.h ? INFINITY : fabs(s.h)); } \
    return far / EPS; } \
static tensor2_##t mat_##t(const double *a, int n, int m) { tensor2_##t r = { ALLOC(T, n * m), { { n, m } } }; for (int i = 0; i < n * m; i++) r.p[i] = (T)a[i]; return r; } \
static void systems_##t(int at, int n, int kind) { \
    double *w = room(n * n); make(w, n, n, kind, TOP); \
    tensor2_##t a = mat_##t(w, n, n); \
    T *before = ALLOC(T, n * n); memcpy(before, a.p, (size_t)(n * n) * sizeof(T)); \
    __auto_type lu = lu_##t(a); \
    int may_fail = kind == LOW_RANK || kind == HILBERT || kind == ZERO || kind == EQUAL && n > 1 || kind == WHOLE || kind == GRADED; \
    bad |= !lu.ok && !may_fail; bad |= lu.ok && (kind == ZERO || kind == EQUAL && n > 1) && n > 0; \
    if (lu.ok) { \
        tensor2_##t p = { ALLOC(T, n * n), { { n, n } } }; \
        for (int i = 0; i < n; i++) memcpy(p.p + i * n, a.p + lu.v.f2.p[i] * n, (size_t)n * sizeof(T)); \
        see(at + 0, #t " lu", off_product_##t(p.p, lu.v.f0.p, 0, lu.v.f1.p, n, n, n, 0), n, n, kinds[kind]); \
        double *xw = room(n), *bw = room(n); \
        tensor1_##t b = { ALLOC(T, n), { { n } } }; \
        for (int i = 0; i < n; i++) b.p[i] = (T)(normal_Rng(&rng) * (kind == LARGE ? TOP / 1e6 : kind == SMALLEST ? 1e6 / TOP : 1)); \
        __auto_type x = solve_##t(a, b); bad |= !x.ok; \
        double far = 0; \
        for (int i = 0; i < n; i++) { dd s = { -(double)b.p[i], 0 }; double size = fabs(b.p[i]); for (int j = 0; j < n; j++) { s = plus_product(s, a.p[i * n + j], x.v.p[j]); size += fabs((double)a.p[i * n + j] * x.v.p[j]); } far = fmax(far, size == 0 ? 0 : s.h != s.h ? INFINITY : fabs(s.h) / size); } \
        see(at + 1, #t " solve", far / EPS, n, n, kinds[kind]); \
        /* several right sides and the inverse: a x = b in the size of |a| |x| */ \
        int m = n / 2 + 1; make(w, n, m > n ? n : m, NORMAL, 1); m = m > n ? n : m; \
        tensor2_##t bs = mat_##t(w, n, m); __auto_type xs = solve_all_##t(a, bs); bad |= !xs.ok; far = 0; \
        for (int i = 0; i < n; i++) for (int c = 0; c < m; c++) { dd s = { -(double)bs.p[i * m + c], 0 }; double size = fabs(bs.p[i * m + c]); for (int j = 0; j < n; j++) { s = plus_product(s, a.p[i * n + j], xs.v.p[j * m + c]); size += fabs((double)a.p[i * n + j] * xs.v.p[j * m + c]); } far = fmax(far, size == 0 ? 0 : s.h != s.h ? INFINITY : fabs(s.h) / size); } \
        see(at + 2, #t " solve_all", far / EPS, n, m, kinds[kind]); \
        __auto_type v = inverse_##t(a); bad |= !v.ok; far = 0; \
        for (int i = 0; i < n; i++) for (int c = 0; c < n; c++) { dd s = { -(i == c), 0 }; double size = 0; for (int j = 0; j < n; j++) { s = plus_product(s, a.p[i * n + j], v.v.p[j * n + c]); size += fabs((double)a.p[i * n + j] * v.v.p[j * n + c]); } far = fmax(far, size == 0 ? 0 : s.h != s.h ? INFINITY : fabs(s.h) / size); } \
        see(at + 3, #t " inverse", far / EPS, n, n, kinds[kind]); \
        free(xw); free(bw); \
    } \
    bad |= memcmp(before, a.p, (size_t)(n * n) * sizeof(T)) != 0; free(w); region_reset(); } \
static void roots_##t(int at, int n, int kind) { \
    int m = n + 3; double *w = room(n * m); make(w, n, m, kind, 1e3); if (kind == LARGE) for (int i = 0; i < n * m; i++) w[i] *= sqrt(TOP) / 1e4; \
    tensor2_##t a = { ALLOC(T, n * n), { { n, n } } }; double far = 0; \
    for (int i = 0; i < n; i++) for (int j = 0; j < n; j++) { double s = 0; for (int k = 0; k < m; k++) s += w[i * m + k] * w[j * m + k]; a.p[i * n + j] = j <= i ? (T)s : (T)NAN; } \
    __auto_type l = cholesky_##t(a); \
    if (l.ok) { \
        for (int i = 0; i < n; i++) for (int j = 0; j <= i; j++) { dd s = { -(double)a.p[i * n + j], 0 }; for (int k = 0; k <= j; k++) s = plus_product(s, l.v.p[i * n + k], l.v.p[j * n + k]); \
            far = fmax(far, s.h != s.h ? INFINITY : fabs(s.h) / sqrt((double)a.p[i * n + i] * a.p[j * n + j])); } \
        for (int i = 0; i < n; i++) for (int j = i + 1; j < n; j++) bad |= l.v.p[i * n + j] != 0; \
        see(at + 4, #t " cholesky", far / EPS, n, n, kinds[kind]); } \
    else if (kind == NORMAL || kind == LARGE || kind == SMALLEST || kind == UNIT) { bad = 1; printf("no Cholesky factor of a %s matrix with %d rows\n", kinds[kind], n); } \
    free(w); region_reset(); } \
static void parts_##t(int at, int n, int m, int kind) { \
    double *w = room(n * m); make(w, n, m, kind, TOP); int k = n < m ? n : m; \
    tensor2_##t a = mat_##t(w, n, m); \
    __auto_type q = qr_##t(a); \
    bad |= q.f0.d.a[0] != n || q.f0.d.a[1] != k || q.f1.d.a[0] != k || q.f1.d.a[1] != m; \
    for (int i = 0; i < k; i++) { bad |= q.f1.p[i * m + i] < 0; for (int j = 0; j < i; j++) bad |= q.f1.p[i * m + j] != 0; } \
    see(at + 5, #t " qr", off_product_##t(a.p, q.f0.p, 0, q.f1.p, n, k, m, 0), n, m, kinds[kind]); \
    see(at + 6, #t " q of qr", off_right_##t(q.f0.p, n, k, 1), n, m, kinds[kind]); \
    __auto_type s = svd_##t(a); \
    bad |= s.f0.d.a[0] != n || s.f0.d.a[1] != k || s.f1.d.a[0] != k || s.f2.d.a[0] != k || s.f2.d.a[1] != m; \
    for (int i = 0; i < k; i++) bad |= !(s.f1.p[i] >= 0) || i && s.f1.p[i] > s.f1.p[i - 1]; \
    see(at + 7, #t " svd", off_product_##t(a.p, s.f0.p, s.f1.p, s.f2.p, n, k, m, 0), n, m, kinds[kind]); \
    see(at + 8, #t " u and v of svd", fmax(off_right_##t(s.f0.p, n, k, 1), off_right_##t(s.f2.p, k, m, 0)), n, m, kinds[kind]); \
    if (n >= m && (kind == NORMAL || kind == LARGE || kind == SMALLEST)) { \
        tensor1_##t b = { ALLOC(T, n), { { n } } }; for (int i = 0; i < n; i++) b.p[i] = (T)normal_Rng(&rng); \
        __auto_type x = least_squares_##t(a, b); if (!x.ok) { bad = 1; printf(#t " least_squares of a %s matrix %d x %d: %s\n", kinds[kind], n, m, x.text); return; } double far = 0, *r = room(n), rr = 0; \
        for (int i = 0; i < n; i++) { dd e = { -(double)b.p[i], 0 }; for (int j = 0; j < m; j++) e = plus_product(e, a.p[i * m + j], x.v.p[j]); r[i] = e.h; rr += (double)b.p[i] * b.p[i]; } \
        for (int j = 0; j < m; j++) { dd e = { 0, 0 }; double c = 0; for (int i = 0; i < n; i++) { e = plus_product(e, a.p[i * m + j], r[i]); c = hypot(c, a.p[i * m + j]); } far = fmax(far, fabs(e.h) / c / sqrt(rr)); } \
        see(at + 9, #t " least_squares", far / EPS, n, m, kinds[kind]); free(r); } \
    if (n == m) { \
        __auto_type e = eigh_##t(a); \
        for (int i = 1; i < n; i++) bad |= !(e.f0.p[i] >= e.f0.p[i - 1]); \
        for (int i = 0; i < n; i++) for (int j = i + 1; j < n; j++) a.p[i * n + j] = a.p[j * n + i]; \
        see(at + 10, #t " eigh", off_product_##t(a.p, e.f1.p, e.f0.p, e.f1.p, n, n, n, 1), n, m, kinds[kind]); \
        see(at + 11, #t " vectors of eigh", off_right_##t(e.f1.p, n, n, 1), n, m, kinds[kind]); } \
    free(w); region_reset(); }
CHECKS(double, f64, EPS_f64, 1.7e308)
CHECKS(float, f32, EPS_f32, 3.4e38)

int main(int argc, char **argv) {
    int most = argc > 1 ? atoi(argv[1]) : 70;
    static const int sizes[] = { 0, 1, 2, 3, 4, 7, 15, 16, 17, 31, 32, 33, 48, 64, 65, 70, 100, 129, 200, 300 };
    for (int i = 0; i < 20 && sizes[i] <= most; i++) for (int kind = 0; kind < KINDS; kind++) {
        int n = sizes[i];
        systems_f64(0, n, kind); systems_f32(20, n, kind);
        roots_f64(0, n, kind); roots_f32(20, n, kind);
        parts_f64(0, n, n, kind); parts_f32(20, n, n, kind);
        parts_f64(0, n + 1 + n / 3, n, kind); parts_f64(0, n, n + 5, kind);
        parts_f32(20, 2 * n + 1, n, kind);
    }
    // errors allowed for up to 70 rows, in units of the last place
    static const double limit[] = { 8, 32, 48, 48, 8, 40, 32, 16, 100, 60, 16, 40 };
    for (int i = 0; i < 40; i++) if (seen[i].name) {
        int ok = seen[i].worst <= limit[i % 20] * (most > 70 ? most / 40.0 : 1);
        bad |= !ok;
        printf("%-22s %s  at most %6.1f units of the last place, %s matrix %d x %d\n", seen[i].name, ok ? " ok " : " BAD", seen[i].worst, seen[i].kind, seen[i].n, seen[i].m);
    }
    printf("%d results of matrices, %s\n", tests, bad ? "BAD" : "all right");
    return bad;
}
