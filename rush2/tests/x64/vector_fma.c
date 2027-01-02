// macOS: clang -arch x86_64 -O2 tests/x64/vector_{fma.c,ops.S} -o /tmp/vector_fma
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

#define CHECK(T, tag, FMA, eps) \
extern void rt_axpy_##tag(T *, T *, int64_t, uint64_t); \
extern void rt_dot_add_##tag##_lanes(T *, T *, int64_t, T *); \
static int check_##tag(int bench) { \
    T x[131], y[131], expected[131], lane[34], ref[34]; \
    T a = 1 - eps; \
    uint64_t bits = 0; \
    memcpy(&bits, &a, sizeof a); \
    for (int n = 0; n <= 129; ++n) { \
        for (int i = 0; i < 131; ++i) { \
            x[i] = 1 + eps; \
            y[i] = expected[i] = -1; \
        } \
        for (int i = 0; i < 34; ++i) lane[i] = ref[i] = -1; \
        for (int i = 1; i <= n; ++i) expected[i] = FMA(x[i], a, expected[i]); \
        rt_axpy_##tag(x+1, y+1, n, bits); \
        if (memcmp(y, expected, sizeof y)) return fprintf(stderr, #tag " axpy n=%d\n", n), 1; \
        for (int i = 1; i <= n; ++i) { \
            int k = 1 + (i-1)%32; \
            y[i] = i <= 32 ? a : (T)i / 37; \
            ref[k] = FMA(x[i], y[i], ref[k]); \
        } \
        rt_dot_add_##tag##_lanes(x+1, y+1, n, lane+1); \
        if (memcmp(lane, ref, sizeof ref)) return fprintf(stderr, #tag " dot n=%d\n", n), 1; \
    } \
    if (bench) { \
        clock_t start = clock(); \
        for (int j = 0; j < 1000000; ++j) { \
            rt_axpy_##tag(x+1, y+1, 129, bits); \
            rt_dot_add_##tag##_lanes(x+1, y+1, 129, lane+1); \
        } \
        printf(#tag " %.2f ns/pair\n", (clock()-start)*1000.0/CLOCKS_PER_SEC); \
    } \
    return 0; \
}
CHECK(float, f32, fmaf, 0x1p-13f)
CHECK(double, f64, fma, 0x1p-27)
int main(int argc, char **argv) {
    int bench = argc == 2 && !strcmp(argv[1], "--bench");
    return check_f32(bench) | check_f64(bench);
}
