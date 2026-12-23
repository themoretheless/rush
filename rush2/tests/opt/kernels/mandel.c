// Mandelbrot set and the spectral norm of a matrix given by a formula
#include "kernel.h"
#include <math.h>

static KEEP int64_t mandel(double cr, double ci, int64_t limit) {
    double zr = 0, zi = 0;
    int64_t i = 0;
    while (i < limit && zr * zr + zi * zi <= 4.0) {
        double t = zr * zr - zi * zi + cr;
        zi = 2.0 * zr * zi + ci;
        zr = t;
        i++;
    }
    return i;
}

static double element(int64_t i, int64_t j) { return 1.0 / ((i + j) * (i + j + 1) / 2 + i + 1); }

static KEEP void times(const double *v, double *out, int64_t n) {
    for (int64_t i = 0; i < n; i++) {
        double s = 0;
        for (int64_t j = 0; j < n; j++) s += element(i, j) * v[j];
        out[i] = s;
    }
}

static KEEP void times_turned(const double *v, double *out, int64_t n) {
    for (int64_t i = 0; i < n; i++) {
        double s = 0;
        for (int64_t j = 0; j < n; j++) s += element(j, i) * v[j];
        out[i] = s;
    }
}

int main(void) {
    int64_t s = 0;
    for (int64_t y = 0; y < 12; y++)
        for (int64_t x = 0; x < 24; x++) s = join(s, 7, mandel(x / 8.0 - 2.0, y / 6.0 - 1.0, 50));
    rt_test_print(s);
    double u[12], v[12], t[12], vbv = 0, vv = 0;
    for (int64_t i = 0; i < 12; i++) u[i] = 1.0;
    for (int64_t i = 0; i < 4; i++) {
        times(u, t, 12);
        times_turned(t, v, 12);
        times(v, t, 12);
        times_turned(t, u, 12);
    }
    for (int64_t i = 0; i < 12; i++) {
        vbv += u[i] * v[i];
        vv += v[i] * v[i];
    }
    rt_test_print_f64(sqrt(vbv / vv));
    return 0;
}
