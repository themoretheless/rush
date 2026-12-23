// The same dot product of two f32 arrays of 40 KB, at different distances from each other. Both fit
// into the first cache of 128 KB together, yet at a distance of 2, 4 or 8 MB it takes up to 1.7 times
// as long: an allocator of large buffers must not hand out blocks at multiples of 2 MB.
//
//   clang -O3 -mcpu=apple-m4 -fno-vectorize -fno-slp-vectorize -o build/distance tools/distance.c && build/distance
#include <arm_neon.h>
#include <libproc.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

__attribute__((noinline)) static float dot(const float *F, const float *G, long n) {
    float32x4_t s[12] = {0};
    for (long i = 0; i < n; i += 48)
        for (int j = 0; j < 12; j++) s[j] = vfmaq_f32(s[j], vld1q_f32(F + i + 4 * j), vld1q_f32(G + i + 4 * j));
    for (int j = 1; j < 12; j++) s[0] = vaddq_f32(s[0], s[j]);
    return vaddvq_f32(s[0]);
}

static uint64_t cycles(void) {
    struct rusage_info_v4 r;
    proc_pid_rusage(getpid(), RUSAGE_INFO_V4, (rusage_info_t *)&r);
    return r.ri_cycles;
}

int main(void) {
    char *base;
    if (posix_memalign((void **)&base, 1 << 21, 80 << 20)) return 1;
    memset(base, 0, 80 << 20);
    volatile float sink;
    enum { MB = 1 << 20 };
    long far[] = {49152, MB / 8, MB / 4, MB / 2, MB, 2 * MB, 4 * MB, 8 * MB, 16 * MB, 32 * MB,
                  2 * MB + 128, 2 * MB + 4096, 2 * MB + 16384, 2 * MB + 32768, 2 * MB + 49152, 3 * MB, 6 * MB};
    for (unsigned t = 0; t < sizeof far / sizeof *far; t++) {
        double best = 1e9;
        for (int k = 0; k < 15; k++) {
            uint64_t c = cycles();
            for (int r = 0; r < 300; r++) {
                sink = dot((float *)base, (float *)(base + far[t]), 9984);
                __asm__ volatile("" ::: "memory");
            }
            double x = (cycles() - c) / (9984.0 * 300);
            if (x < best) best = x;
        }
        printf("distance %9ld  %.3f cycles an element\n", far[t], best);
    }
}
