// roots: Fft.new<f64> Fft.forward<f64> Fft.inverse<f64> Fft.new<f32> Fft.forward<f32> Fft.inverse<f32> real<f64> real<f32> real_inverse<f64> real_inverse<f32> convolve<f64> Rng.normal
// fft: the C translation of std/fft.rush against the sum of the definition in long double (here twice the digits of double),
// there and back, real numbers against complex ones. Errors: length of the difference over the length of the result, in EPS.
#include "module.c"
#define EPS_f64 0x1p-52
#define EPS_f32 0x1p-23
typedef struct { double h, l; } dd;
static inline dd plus_product(dd s, double a, double b) { double p = a * b, e = fma(a, b, -p), t = s.h + p, z = t - s.h; return (dd){ t, s.l + e + ((s.h - (t - z)) + (p - z)) }; }
static Rng rng = { 8 };
static int bad;
static void see(const char *name, double worst, int at, double limit) {
    bad |= !(worst <= limit); printf("%-26s %s  at most %5.2f units of the last place (n = %d)\n", name, worst <= limit ? " ok " : " BAD", worst, at);
}
#define TESTS(T, t) \
static void all_##t(void) { \
    static const int more[] = { 97, 100, 127, 128, 129, 243, 255, 256, 360, 512, 1000, 1024 }; \
    double w[5] = { 0 }; int at[5] = { 0 }; \
    for (int c = 0; c < 65 + 12; c++) { \
        int n = c < 65 ? c : more[c - 65]; \
        T *re = calloc(n + 1, sizeof(T)), *im = calloc(n + 1, sizeof(T)), *a = calloc(n + 1, sizeof(T)), *b = calloc(n + 1, sizeof(T)); \
        double *cs = calloc(n + 1, 8), *sn = calloc(n + 1, 8), e2 = 0, s2 = 0, x2 = 0; \
        for (int i = 0; i < n; i++) { long k = i * 8L; int o = (int)(k / (n)); long r = k - (long)o * n; double an = (o & 1 ? n - r : r) * 0.78539816339744830962 / n, x = cos(an), y = sin(an), z; \
            if (o & 1) { z = x; x = y; y = z; } for (int q = 0; q < o / 2; q++) { z = x; x = -y; y = z; } cs[i] = x; sn[i] = y; } \
        for (int i = 0; i < n; i++) { re[i] = a[i] = (T)normal_Rng(&rng); im[i] = b[i] = (T)normal_Rng(&rng); x2 += (double)a[i] * a[i] + (double)b[i] * b[i]; } \
        typeof(new_Fft_##t(n)) f = new_Fft_##t(n); \
        forward_Fft_##t(f, (run_##t){ re, n }, (run_##t){ im, n }); \
        for (int k = 0; k < n; k++) { dd p = { 0, 0 }, q = { 0, 0 }; \
            for (int j = 0; j < n; j++) { int i = (int)((long)j * k % n); p = plus_product(plus_product(p, a[j], cs[i]), b[j], sn[i]); q = plus_product(plus_product(q, b[j], cs[i]), -a[j], sn[i]); } \
            double x = p.h + p.l, y = q.h + q.l; e2 += (re[k] - x) * (re[k] - x) + (im[k] - y) * (im[k] - y); s2 += x * x + y * y; } \
        int pow = (n & (n - 1)) == 0; double e = n ? sqrt(e2 / s2) / EPS_##t : 0; if (!(e <= w[!pow])) { w[!pow] = e; at[!pow] = n; } \
        inverse_Fft_##t(f, (run_##t){ re, n }, (run_##t){ im, n }); e2 = 0; \
        for (int i = 0; i < n; i++) e2 += pow(((double)re[i] - a[i]), 2) + pow(((double)im[i] - b[i]), 2); \
        e = n ? sqrt(e2 / x2) / EPS_##t : 0; if (!(e <= w[2])) { w[2] = e; at[2] = n; } \
        /* real numbers: the same frequencies as with 0 for the imaginary parts */ \
        for (int i = 0; i < n; i++) { re[i] = a[i]; im[i] = 0; } forward_Fft_##t(f, (run_##t){ re, n }, (run_##t){ im, n }); \
        typeof(real_##t((run_##t){ a, n })) r = real_##t((run_##t){ a, n }); e2 = s2 = 0; bad |= r.f0.n != (n ? n / 2 + 1 : 0) || r.f1.n != r.f0.n; \
        for (int k = 0; k < r.f0.n; k++) { e2 += pow((double)re[k] - r.f0.p[k], 2) + pow((double)im[k] - r.f1.p[k], 2); s2 += (double)re[k] * re[k] + (double)im[k] * im[k]; } \
        e = n ? sqrt(e2 / s2) / EPS_##t : 0; if (!(e <= w[3])) { w[3] = e; at[3] = n; } \
        list_##t z = real_inverse_##t((run_##t){ r.f0.p, r.f0.n }, (run_##t){ r.f1.p, r.f1.n }, n); bad |= z.n != n; e2 = s2 = 0; \
        for (int i = 0; i < n; i++) { e2 += pow((double)z.p[i] - a[i], 2); s2 += (double)a[i] * a[i]; } \
        e = n ? sqrt(e2 / s2) / EPS_##t : 0; if (!(e <= w[4])) { w[4] = e; at[4] = n; } \
        free(re); free(im); free(a); free(b); free(cs); free(sn); region_reset(); } \
    see(#t " powers of two", w[0], at[0], 2); see(#t " other sizes", w[1], at[1], 8); see(#t " there and back", w[2], at[2], 8); \
    see(#t " real numbers", w[3], at[3], 6); see(#t " real, there and back", w[4], at[4], 8); }
#define pow(x, y) ((x) * (x))
TESTS(double, f64)
TESTS(float, f32)
int main(void) {
    all_f64(); all_f32();
    double worst = 0; int at = 0;
    for (int n = 0; n < 90; n++) { int m = 1 + n * 7 % 40; double *a = calloc(n + 1, 8), *b = calloc(m, 8);
        for (int i = 0; i < n; i++) a[i] = floor(normal_Rng(&rng) * 100); for (int i = 0; i < m; i++) b[i] = floor(normal_Rng(&rng) * 100);
        list_f64 c = convolve_f64((run_f64){ a, n }, (run_f64){ b, m }); bad |= c.n != (n ? n + m - 1 : 0);
        for (int k = 0; k < c.n; k++) { double s = 0; for (int i = 0; i < n; i++) if (k - i >= 0 && k - i < m) s += a[i] * b[k - i]; double e = fabs(s - c.p[k]); if (!(e <= worst)) { worst = e; at = n; } }
        free(a); free(b); region_reset(); }
    worst /= 0x1p-52 * 1e4 * 40; see("f64 convolve", worst, at, 4);
    return bad;
}
