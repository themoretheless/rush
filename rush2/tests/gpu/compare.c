// Speed of kernels: ours against text written by hand.   compare FOLDER, made by compare.py
#include "launch.h"

static char *file(const char *folder, const char *name) {
    char p[600];
    snprintf(p, sizeof p, "%s/%s.metal", folder, name);
    FILE *f = fopen(p, "r");
    if (!f) return 0;
    char *t = calloc(1, 200000);
    fread(t, 1, 199999, f);
    fclose(f);
    return t;
}
int main(int argc, char **argv) {
    static const struct { const char *name; i64 a, b, o, nx, ny; i64 nums[4]; double work; const char *unit; } t[] = {
        { "matmul", 1 << 20, 1 << 20, 1 << 20, 1024, 1024, { 1024, 1024 }, 2.0 * (1 << 30), "GFLOP/s" },
        { "mandelbrot", 0, 0, 1 << 22, 2048, 2048, { 2048, 256 }, 0, "" },
        { "stencil", 1 << 24, 0, 1 << 24, 4094, 4094, { 4096 }, 8.0 * 4094 * 4094, "GB/s, one read and one write for a point" },
        { "sum", 1 << 25, 0, 1 << 15, 1 << 15, 1, { 1024 }, 4.0 * (1 << 25), "GB/s" },
        { "add", 1 << 25, 1 << 25, 1 << 25, 1 << 25, 1, { 0 }, 12.0 * (1 << 25), "GB/s" },
    };
    static const char *kinds[] = { "hand", "2", "1", "0" };
    static const char *what[] = { "by hand, default options", "ours, all assumed", "ours, 32-bit indices", "ours, nothing assumed" };
    if (rt_gpu_open()) return 1;
    for (size_t i = 0; i < sizeof t / sizeof *t; i++) {
        Region r = {0};
        float *a = t[i].a ? grab(&r, 4 * t[i].a) : 0, *b = t[i].b ? grab(&r, 4 * t[i].b) : 0, *o = grab(&r, 4 * t[i].o), *first = 0;
        for (i64 j = 0; j < t[i].a; j++) a[j] = (float)(j * 7919 % 1000) / 100;
        for (i64 j = 0; j < t[i].b; j++) b[j] = (float)(j * 104729 % 1000) / 100;
        char env[128];
        i64 at = 0, rows[9], n = 0;
        struct { float *p; i64 n; int mode; } buf[3] = { { a, t[i].a, 1 }, { b, t[i].b, 1 }, { o, t[i].o, 2 } };
        for (int j = 0; j < 3; j++) {
            if (!buf[j].p) continue;
            memcpy(env + at, &buf[j].p, 8); memcpy(env + at + 8, &buf[j].n, 8);
            rows[n++] = at; rows[n++] = 4 * buf[j].n; rows[n++] = buf[j].mode; at += 16;
        }
        memcpy(env + at, t[i].nums, 32);
        double least = 0;
        for (int k = 0; k < 4; k++) {
            char name[100];
            snprintf(name, sizeof name, "%s.%s", t[i].name, kinds[k]);
            char *text = file(argv[1], name);
            if (!text) continue;
            snprintf(name, sizeof name, k ? "n0::k_%s" : "k_%s", t[i].name);
            void *h = kernel(name, text, SITES, 2);
            double ms[40]; i64 out[7];
            for (int m = 0; m < 40; m++) {
                double from = now();
                rt_gpu_launch(h, env, at + 32, rows, n / 3, t[i].nx, t[i].ny, 1);
                i64 s = rt_gpu_status(out);
                ms[m] = now() - from;
                if (s) { printf("status %lld of %s\n", s, name); return 1; }
            }
            double lo = 1e9, sum = 0;
            for (int m = 1; m < 40; m++) for (int q = m; q && ms[q] < ms[q - 1]; q--) { double x = ms[q]; ms[q] = ms[q - 1]; ms[q - 1] = x; }
            lo = ms[0]; if (!k) least = lo;
            const char *same = "";
            if (!first) { first = malloc(4 * t[i].o); memcpy(first, o, 4 * t[i].o); }
            else if (memcmp(first, o, 4 * t[i].o)) same = ", other bits";
            printf("%-11s %-26s least %7.3f median %7.3f ms  %5.2f times", t[i].name, what[k], lo, ms[20], lo / least);
            if (t[i].work) printf("  %6.0f %s", t[i].work / lo * 1e-6, t[i].unit);
            printf("%s\n", same);
            free(text);
        }
        free(first);
        rt_region_free(&r);
    }
    return 0;
}
