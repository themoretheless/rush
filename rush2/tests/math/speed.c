// speed [NAME...]: cycles per element of the functions of std/math on runs of 1024 numbers, scalar and vector form of the
// C translation, and the function of the system next to them. Only macOS counts cycles for a normal user.
#include "math_both.c"
#include <stdio.h>

extern int thread_selfcounts(int type, void *buf, size_t n);
static double cycles(void) {
    struct { uint64_t instructions, cycles; } c[4] = { 0 };
    thread_selfcounts(2, c, 2 * sizeof c[0]);
    return (double)c[0].cycles + (double)c[1].cycles;
}

enum { N = 1024, ROUNDS = 100 };
float xf[N], yf[N], zf[N];
double xd[N], yd[N], zd[N];

#define MEASURE(result, body) do { \
        result = 1e30; \
        for (int r = 0; r < ROUNDS; r++) { double a = cycles(); body; __asm__ volatile("" ::: "memory"); double b = (cycles() - a) / N; if (b < result) result = b; } \
    } while (0)

static double unit(uint64_t *s) { *s = *s * 6364136223846793005ull + 1442695040888963407ull; return (double)(*s >> 11) * 0x1p-53; }

typedef struct { const char *name; void (*sf)(void), (*vf)(void), (*lf)(void), (*sd)(void), (*vd)(void), (*ld)(void); double low, high; int two; } Row;

#define SCALAR _Pragma("clang loop vectorize(disable)")
#define LOOP32(f) SCALAR for (int i = 0; i < N; i++) zf[i] = f
#define LOOP64(f) SCALAR for (int i = 0; i < N; i++) zd[i] = f
#define F(n, sys32, sys64, low, high) \
    static void n##_sf(void) { LOOP32(n##_f32(xf[i])); } \
    static void n##_vf(void) { for (int i = 0; i < N; i += 4) vst1q_f32(zf + i, n##_f32_v(vld1q_f32(xf + i))); } \
    static void n##_lf(void) { LOOP32(sys32(xf[i])); } \
    static void n##_sd(void) { LOOP64(n##_f64(xd[i])); } \
    static void n##_vd(void) { for (int i = 0; i < N; i += 2) vst1q_f64(zd + i, n##_f64_v(vld1q_f64(xd + i))); } \
    static void n##_ld(void) { LOOP64(sys64(xd[i])); }
#define G(n, sys32, sys64, low, high) \
    static void n##_sf(void) { LOOP32(n##_f32(xf[i], yf[i])); } \
    static void n##_vf(void) { for (int i = 0; i < N; i += 4) vst1q_f32(zf + i, n##_f32_v(vld1q_f32(xf + i), vld1q_f32(yf + i))); } \
    static void n##_lf(void) { LOOP32(sys32(xf[i], yf[i])); } \
    static void n##_sd(void) { LOOP64(n##_f64(xd[i], yd[i])); } \
    static void n##_vd(void) { for (int i = 0; i < N; i += 2) vst1q_f64(zd + i, n##_f64_v(vld1q_f64(xd + i), vld1q_f64(yd + i))); } \
    static void n##_ld(void) { LOOP64(sys64(xd[i], yd[i])); }
#include "speed_list.h"
#undef F
#undef G
#define F(n, sys32, sys64, low, high) { #n, n##_sf, n##_vf, n##_lf, n##_sd, n##_vd, n##_ld, low, high, 0 },
#define G(n, sys32, sys64, low, high) { #n, n##_sf, n##_vf, n##_lf, n##_sd, n##_vd, n##_ld, low, high, 1 },
static const Row rows[] = {
#include "speed_list.h"
};

int main(int argc, char **argv) {
    printf("%-10s %27s   %27s\n%-10s %9s%9s%9s   %9s%9s%9s\n", "cycles", "f32", "f64", "per number", "scalar", "4 lanes", "system", "scalar", "2 lanes", "system");
    for (size_t k = 0; k < sizeof rows / sizeof *rows; k++) {
        int wanted = argc == 1;
        for (int i = 1; i < argc; i++) wanted |= strcmp(argv[i], rows[k].name) == 0;
        if (!wanted) continue;
        uint64_t s = 1;
        for (int i = 0; i < N; i++) {
            xd[i] = rows[k].low + (rows[k].high - rows[k].low) * unit(&s);
            yd[i] = rows[k].two ? (rows[k].low + (rows[k].high - rows[k].low) * unit(&s)) : 0;
            xf[i] = (float)xd[i]; yf[i] = (float)yd[i];
        }
        double t[6];
        void (*f[6])(void) = { rows[k].sf, rows[k].vf, rows[k].lf, rows[k].sd, rows[k].vd, rows[k].ld };
        for (int i = 0; i < 6; i++) MEASURE(t[i], f[i]());
        printf("%-10s %9.1f%9.1f%9.1f   %9.1f%9.1f%9.1f\n", rows[k].name, t[0], t[1], t[2], t[3], t[4], t[5]);
    }
    return 0;
}
