// Runs every kernel in both versions, compares the results and measures cycles and instructions per element.
// usage: bench [NAME-PART] [ELEMENTS]     cycles are the least of many runs, from the counters of this process
// With a negative number -N every call gets another length from 1 to 2 * N - 1, N on average
#include <libproc.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <unistd.h>
typedef int64_t i64;
struct count { double cycles, instructions; };
static struct count now(void) {
    struct rusage_info_v4 r;
    proc_pid_rusage(getpid(), RUSAGE_INFO_V4, (rusage_info_t*)&r);
    return (struct count){ (double)r.ri_cycles, (double)r.ri_instructions };
}
enum { ROOM = 1 << 16 };
static struct { i64 a[ROOM], b[ROOM], c[ROOM], d[ROOM]; } M __attribute__((aligned(16384)));
static i64 N = 2000, K = 44;
static void* A = M.a; static void* B = M.b; static void* C = M.c;
static uint64_t seed = 1;
static uint64_t rnd(void) { seed = seed * 6364136223846793005ull + 1442695040888963407ull; return seed >> 29 ^ seed; }

#define VERSIONS(ret, name, params) ret name params; ret c_##name params;
VERSIONS(i64, sum_i64, (void*, i64)) VERSIONS(i64, sum_i32, (void*, i64)) VERSIONS(i64, dot_i8, (void*, void*, i64, i64))
VERSIONS(void, saxpy_f32, (void*, void*, i64, i64, float)) VERSIONS(void, saxpy_f64, (void*, void*, i64, i64, double))
VERSIONS(void, convert, (void*, void*, i64, float)) VERSIONS(i64, count_over, (void*, i64, i64)) VERSIONS(i64, least_most, (void*, i64))
VERSIONS(void, clamp, (void*, void*, i64, i64, i64)) VERSIONS(void, prefix, (void*, void*, i64)) VERSIONS(void, reverse, (void*, void*, i64, i64))
VERSIONS(void, matmul, (void*, void*, void*, i64)) VERSIONS(void, stencil, (void*, void*, i64, float)) VERSIONS(void, histogram, (void*, void*, i64))
VERSIONS(i64, gather, (void*, void*, i64, i64)) VERSIONS(i64, count_byte, (void*, i64, i64)) VERSIONS(void, blend, (void*, void*, i64, i64))
VERSIONS(double, structs, (void*, i64)) VERSIONS(i64, triangle, (void*, i64)) VERSIONS(i64, find, (void*, i64, i64))
VERSIONS(void, interleave, (void*, void*, void*, i64)) VERSIONS(float, sum_f32, (void*, i64))
void rt_trapped(void) { fprintf(stderr, "a check failed\n"); exit(1); }

static void fill_i64(void) { for (i64 i = 0; i < ROOM; i++) M.a[i] = (i64)(rnd() & 0xffffff); }
static void fill_i32(void) { for (i64 i = 0; i < ROOM; i++) ((int*)M.a)[i] = (int)(rnd() % 2001) - 1000; }
static void fill_i16(void) { for (i64 i = 0; i < ROOM; i++) ((short*)M.a)[i] = (short)rnd(), ((short*)M.b)[i] = (short)rnd(); }
static void fill_u8(void) { for (i64 i = 0; i < ROOM; i++) ((uint8_t*)M.a)[i] = (uint8_t)rnd(), ((uint8_t*)M.b)[i] = (uint8_t)rnd(); }
static void fill_f32(void) { for (i64 i = 0; i < ROOM; i++) ((float*)M.a)[i] = (float)(rnd() % 1000) / 8, ((float*)M.b)[i] = (float)(rnd() % 1000) / 16; }
static void fill_f64(void) { for (i64 i = 0; i < ROOM; i++) ((double*)M.a)[i] = (double)(rnd() % 1000) / 8, ((double*)M.b)[i] = (double)(rnd() % 1000) / 16; }
static void fill_gather(void) { for (i64 i = 0; i < ROOM; i++) ((uint32_t*)M.a)[i] = (uint32_t)(rnd() % 1000), M.b[i] = (i64)(rnd() & 0xffff); }

struct kernel { const char* name; void (*fill)(void); double (*run[2])(void); double elements; };
#define VALUE(name, call) static double r_##name(void) { return (double)name call; } static double q_##name(void) { return (double)c_##name call; }
#define EFFECT(name, call) static double r_##name(void) { name call; return 0; } static double q_##name(void) { c_##name call; return 0; }
VALUE(sum_i64, (A, N)) VALUE(sum_i32, (A, N)) VALUE(dot_i8, (A, B, N, N)) EFFECT(saxpy_f32, (A, B, N, N, 0.0f)) EFFECT(saxpy_f64, (A, B, N, N, 0.0))
EFFECT(convert, (A, C, N, 0.5f)) VALUE(count_over, (A, N, 300)) VALUE(least_most, (A, N)) EFFECT(clamp, (A, C, N, 16, 235)) EFFECT(prefix, (A, C, N))
EFFECT(reverse, (A, C, N, N)) EFFECT(matmul, (A, B, C, K)) EFFECT(stencil, (A, C, N, 0.25f)) EFFECT(histogram, (A, C, N)) VALUE(gather, (A, B, N, 1000))
VALUE(count_byte, (A, N, 10)) EFFECT(blend, (A, B, N, 0)) VALUE(structs, (A, N / 4)) VALUE(triangle, (A, K)) VALUE(find, (A, N, 100000))
EFFECT(interleave, (A, B, C, N)) VALUE(sum_f32, (A, N))
#define ROW(name, fill, elements) { #name, fill, { r_##name, q_##name }, elements }

int main(int argc, char** argv) {
    if (argc > 2) N = atoll(argv[2]);
    int vary = N < 0;
    static i64 lengths[1 << 16];
    if (vary) {
        N = -N;
        for (size_t i = 0; i < sizeof lengths / sizeof *lengths; i++) lengths[i] = 1 + (i64)(rnd() % (uint64_t)(2 * N - 1));
    }
    i64 middle = N;
    struct kernel all[] = {
        ROW(sum_i64, fill_i64, N), ROW(sum_i32, fill_i32, N), ROW(dot_i8, fill_u8, N), ROW(saxpy_f32, fill_f32, N), ROW(saxpy_f64, fill_f64, N),
        ROW(convert, fill_i16, N), ROW(count_over, fill_i32, N), ROW(least_most, fill_i32, N), ROW(clamp, fill_u8, N), ROW(prefix, fill_i32, N),
        ROW(reverse, fill_i32, N), ROW(matmul, fill_f64, K * K * K), ROW(stencil, fill_f32, N), ROW(histogram, fill_u8, N), ROW(gather, fill_gather, N),
        ROW(count_byte, fill_u8, N), ROW(blend, fill_u8, N), ROW(structs, fill_f64, N / 4), ROW(triangle, fill_i32, K * (K + 1) / 2), ROW(find, fill_i32, N),
        ROW(interleave, fill_i16, N), ROW(sum_f32, fill_f32, N) };
    printf("%-12s %21s   %21s   %s\n", "", "ours: cycles, instr.", "clang -O3", "ratio of cycles");
    for (size_t k = 0; k < sizeof all / sizeof *all; k++) {
        if (argc > 1 && !strstr(all[k].name, argv[1])) continue;
        struct count best[2] = { { 1e30, 1e30 }, { 1e30, 1e30 } };
        double value[2] = { 0, 0 };
        uint64_t hash[2] = { 0, 0 };
        for (int v = 0; v < 2; v++) {
            seed = 1; memset(&M, 0, sizeof M); all[k].fill();
            value[v] = all[k].run[v]();
            for (i64 i = 0; i < ROOM; i++) hash[v] = hash[v] * 1000003 + (uint64_t)(M.b[i] ^ M.c[i] * 7);
        }
        if (memcmp(&value[0], &value[1], 8) || hash[0] != hash[1]) printf("%-12s different results: %g %g\n", all[k].name, value[0], value[1]);
        int times = (int)(200000 / all[k].elements) + 1;
        if (vary && all[k].elements > (double)(2 * N)) continue;   // its length is not N
        if (vary) times = (int)(sizeof lengths / sizeof *lengths);
        for (int round = 0; round < (vary ? 12 : 40); round++) for (int v = 0; v < 2; v++) {
            double (*f)(void) = all[k].run[v];
            struct count from = now();
            if (vary) for (int t = 0; t < times; t++) { N = lengths[t]; f(); }
            else for (int t = 0; t < times; t++) f();
            struct count to = now();
            N = middle;
            double c = (to.cycles - from.cycles) / times / all[k].elements, i = (to.instructions - from.instructions) / times / all[k].elements;
            if (c < best[v].cycles) best[v].cycles = c;
            if (i < best[v].instructions) best[v].instructions = i;
        }
        printf("%-12s %10.3f %10.3f   %10.3f %10.3f   %5.2f\n", all[k].name, best[0].cycles, best[0].instructions, best[1].cycles, best[1].instructions, best[0].cycles / best[1].cycles);
    }
    return 0;
}
