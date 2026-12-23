// Sums over arrays: products, integers with a condition, the largest element
#include "kernel.h"

static KEEP double dot(const double *a, const double *b, int64_t n) {
    double s = 0;
    for (int64_t i = 0; i < n; i++) s += a[i] * b[i];
    return s;
}

static KEEP int64_t count_above(const int32_t *a, int64_t n, int32_t limit) {
    int64_t c = 0;
    for (int64_t i = 0; i < n; i++)
        if (a[i] > limit) c++;
    return c;
}

static KEEP int64_t largest(const int64_t *a, int64_t n) {
    int64_t best = a[0];
    for (int64_t i = 1; i < n; i++)
        if (a[i] > best) best = a[i];
    return best;
}

int main(void) {
    static double x[200], y[200];
    static int32_t c[200];
    static int64_t d[200];
    for (int64_t i = 0; i < 200; i++) {
        x[i] = i * 0.5;
        y[i] = 3.0 - i;
        c[i] = (int32_t)(i * 7919 % 101);
        d[i] = i * 104729 % 1009;
    }
    rt_test_print_f64(dot(x, y, 200));
    rt_test_print(count_above(c, 200, 50));
    rt_test_print(largest(d, 200));
    return 0;
}
