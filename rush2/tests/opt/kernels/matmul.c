// Product of matrices stored row by row in one array
#include "kernel.h"

static KEEP void multiply(double *c, const double *a, const double *b, int64_t n) {
    for (int64_t i = 0; i < n; i++)
        for (int64_t j = 0; j < n; j++) {
            double s = 0;
            for (int64_t k = 0; k < n; k++) s += a[i * n + k] * b[k * n + j];
            c[i * n + j] = s;
        }
}

int main(void) {
    static double a[400], b[400], c[400];
    for (int64_t i = 0; i < 400; i++) {
        a[i] = (double)(i % 7) - 1.5;
        b[i] = (double)(i % 11) * 0.25;
    }
    multiply(c, a, b, 20);
    double s = 0;
    for (int64_t i = 0; i < 400; i++) s = s * 0.5 + c[i];
    rt_test_print_f64(s);
    return 0;
}
