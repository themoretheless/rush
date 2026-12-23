// roots: mean<f64> variance<f64> variance<int> stddev<f64> correlation<f64,f64> linear_fit<f64,f64> quantile<f64> histogram<f64> Rng.normal
// stats: the C translation of std/stats against sums of two doubles (about 32 digits), and what it does at the edges
#include "module.c"

typedef struct { double h, l; } dd;
static dd two_sum_(double a, double b) { double s = a + b, t = s - a; return (dd){ s, (a - (s - t)) + (b - t) }; }
static dd add(dd a, dd b) { dd s = two_sum_(a.h, b.h); return two_sum_(s.h, s.l + a.l + b.l); }
static dd mul(dd a, dd b) { double p = a.h * b.h; return two_sum_(p, fma(a.h, b.h, -p) + a.h * b.l + a.l * b.h); }
static dd divide(dd a, dd b) { double q = a.h / b.h; dd r = add(a, mul((dd){ -q, 0 }, b)); return two_sum_(q, r.h / b.h); }
static dd neg(dd a) { return (dd){ -a.h, -a.l }; }

static int bad;
static void truth(const char *name, int ok) { bad |= !ok; printf("%-34s %s\n", name, ok ? " ok " : " BAD"); }
static double worst[5];
static void error(int i, double got, dd want) { double e = fabs(add((dd){ got, 0 }, neg(want)).h / want.h); if (!(e <= worst[i])) worst[i] = e; }

int main(void) {
    static double x[100000], y[100000];
    static const int sizes[] = { 2, 3, 10, 17, 1000, 16385, 100000 };
    static const double offset[] = { 0, 1e3, -1e6 };
    Rng g = { 11 };
    for (int s = 0; s < 7; s++) for (int o = 0; o < 3; o++) for (int round = 0; round < 5; round++) {
        int n = sizes[s];
        for (int i = 0; i < n; i++) { x[i] = normal_Rng(&g) + offset[o]; y[i] = 0.3 * x[i] + normal_Rng(&g) + round; }
        run_f64 xs = { x, n }, ys = { y, n };
        dd mx = { 0 }, my = { 0 }, xx = { 0 }, xy = { 0 }, yy = { 0 }, count = { n, 0 };
        for (int i = 0; i < n; i++) { mx = add(mx, (dd){ x[i], 0 }); my = add(my, (dd){ y[i], 0 }); }
        mx = divide(mx, count); my = divide(my, count);
        for (int i = 0; i < n; i++) {
            dd a = add((dd){ x[i], 0 }, neg(mx)), b = add((dd){ y[i], 0 }, neg(my));
            xx = add(xx, mul(a, a)); xy = add(xy, mul(a, b)); yy = add(yy, mul(b, b));
        }
        dd slope = divide(xy, xx), start = add(my, neg(mul(slope, mx)));
        if (offset[o]) error(0, mean_f64(xs), mx);
        error(1, variance_f64(xs), divide(xx, (dd){ n - 1, 0 }));
        double r = xy.h / sqrt(xx.h * yy.h);
        error(2, correlation_f64_f64(xs, ys), (dd){ r, 0 });
        __auto_type fit = linear_fit_f64_f64(xs, ys);
        error(3, fit.f0, slope);
        // the value at 0 lies far from the points: relative to the size of what is subtracted
        error(4, fit.f1 - start.h - start.l + fabs(my.h) + 1, (dd){ fabs(my.h) + 1, 0 });
    }
    static const char *names[] = { "mean", "variance", "correlation", "slope", "value at 0" };
    static const double limit[] = { 4e-16, 2e-14, 1e-13, 1e-13, 1e-13 };
    for (int i = 0; i < 5; i++) { bad |= !(worst[i] < limit[i]); printf("%-34s %s  relative error %.2g\n", names[i], worst[i] < limit[i] ? " ok " : " BAD", worst[i]); }

    double same[20]; for (int i = 0; i < 20; i++) same[i] = 0.1;
    run_f64 s20 = { same, 20 }, none = { same, 0 }, one = { same, 1 };
    truth("equal numbers have no variance", variance_f64(s20) == 0 && isnan(correlation_f64_f64(s20, (run_f64){ x, 20 })) && isnan(linear_fit_f64_f64(s20, (run_f64){ x, 20 }).f0));
    truth("too few numbers", isnan(mean_f64(none)) && isnan(variance_f64(none)) && isnan(variance_f64(one)) && isnan(quantile_f64(none, 0.5)) && quantile_f64(one, 0.7) == 0.1);
    double q[] = { INFINITY, 3, -INFINITY, 1 };
    truth("quantiles beside infinity", quantile_f64((run_f64){ q, 4 }, 0) == -INFINITY && quantile_f64((run_f64){ q, 4 }, 1) == INFINITY && quantile_f64((run_f64){ q, 4 }, 0.5) == 2);
    q[1] = NAN;
    truth("NaN gives NaN", isnan(quantile_f64((run_f64){ q, 4 }, 0)) && isnan(mean_f64((run_f64){ q, 4 })));
    double h[] = { 0, 1, 1.9999999999999998, 2, 10, 10.000001, -1e-9, NAN, INFINITY };
    list_int c = histogram_f64((run_f64){ h, 9 }, 5, 0, 10);
    truth("histogram", c.n == 5 && c.p[0] == 3 && c.p[1] == 1 && c.p[2] == 0 && c.p[3] == 0 && c.p[4] == 1);
    return bad;
}
