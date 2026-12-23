// Speed of the launcher for the GPU, runtime/arm64/gpu.S
#include "launch.h"

static int by_size(const void *a, const void *b) { double x = *(double *)a, y = *(double *)b; return x < y ? -1 : x > y; }
#define MEASURE(name, n, ...) do {                                                                                 \
        static double t[4000];                                                                                     \
        for (int m = 0; m < (n); m++) { double at = now(); __VA_ARGS__; t[m] = (now() - at) * 1000; }              \
        qsort(t, n, 8, by_size);                                                                                   \
        printf("%-58s least %8.1f  median %8.1f us\n", name, t[0], t[(n) / 2]);                                    \
    } while (0)

// speed [FOLDER]: with a folder, only what a new process pays, kernels kept there
int main(int argc, char **argv) {
    i64 out[7];
    double at = now();
    if (rt_gpu_open()) { printf("no GPU: %s\n", rt_gpu_why()); return 1; }
    printf("%-58s %.1f ms\n", "open the GPU", now() - at);
    if (argc > 1 && argv[1][0]) rt_gpu_archive(argv[1]);
    kernels(KERNELS);
    Region r = {0};
    i64 n = 1 << 22;
    u32 *a = grab(&r, 4 * n), *b = grab(&r, 4 * n);
    memset(a, 0, 4 * n);
    memset(b, 0, 4 * n);
    at = now();
    add_launch(a, b, 32, 0);
    printf("%-58s %.1f ms\n", "first launch of the first kernel: compile and launch", now() - at);
    if (argc > 1) return 0;
    rt_gpu_status(out);
    Env e = { a, b, 100, 0, 1 << 16 | 1 };
    at = now();
    launch(k_check, &e, 0, 1, 0, 32, 1, 1);
    printf("%-58s %.1f ms\n", "the next kernel of the same text", now() - at);
    rt_gpu_status(out);
    MEASURE("launch of 32 rounds and wait", 2000, add_launch(a, b, 32, 0); rt_gpu_status(out));
    MEASURE("the same after 100 us of other work", 1000, { double until = now() + 0.1; while (now() < until); } add_launch(a, b, 32, 0); rt_gpu_status(out));
    MEASURE("64 launches that depend on each other and wait", 500, for (int k = 0; k < 32; k++) { add_launch(a, b, 32, 0); add_launch(b, a, 32, 0); } rt_gpu_status(out));
    MEASURE("64 independent launches and wait", 500, for (int k = 0; k < 64; k++) add_launch(a + 64 * k, b + 64 * k, 32, 0); rt_gpu_status(out));
    MEASURE("384 dependent launches and wait", 100, for (int k = 0; k < 192; k++) { add_launch(a, b, 32, 0); add_launch(b, a, 32, 0); } rt_gpu_status(out));
    double t = 0;
    for (int m = 0; m < 200; m++) {
        at = now();
        for (int k = 0; k < 30; k++) { add_launch(a, b, 32, 0); add_launch(b, a, 32, 0); }
        t += now() - at;
        rt_gpu_status(out);
    }
    printf("%-58s %.0f ns\n", "one launch into an open batch, time of the processor", t * 1e6 / 200 / 60);
    MEASURE("frame of 256 bytes there and back", 1000, { u32 x[64] = {0}; add_launch(x, x, 64, 0); rt_gpu_status(out); });
    MEASURE("4 M numbers, 32 MB of memory", 200, add_launch(a, b, n, 0); rt_gpu_status(out));
    MEASURE("new block of 1 MB: grab, launch, free", 500, { Region q = {0}; u32 *x = grab(&q, 600000); add_launch(x, b, 32, 0); rt_gpu_status(out); rt_region_free(&q); });
    MEASURE("rt_gpu_wait when nothing is pending, 1000 times", 1000, for (int k = 0; k < 1000; k++) rt_gpu_wait());
    return 0;
}
