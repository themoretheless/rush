// What the test programs of the launcher for the GPU have in common: declarations, blobs as compiler/gpu_blob.r makes them,
// kernels written by hand
#pragma once
#include "rt.h"
#include <pthread.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <time.h>

i64 rt_gpu_open(void);
const char *rt_gpu_why(void);
void *rt_gpu_kernel(const void *blob, i64 bytes);
void rt_gpu_launch(void *kernel, const void *env, i64 bytes, const void *rows, i64 nrows, i64 nx, i64 ny, i64 nz);
i64 rt_gpu_loop(void *record, const void *env, i64 bytes, const void *rows, i64 nrows, i64 nx, i64 ny, i64 nz);
i64 rt_gpu_plan(void *kernel, const void *env, i64 bytes, i64 nx, i64 ny, i64 nz, i64 out[3]);
i64 rt_gpu_worth(void *kernel, const void *env, i64 bytes, i64 nx, i64 ny, i64 nz);
i64 rt_gpu_ready(void *kernel, const void *env, i64 bytes, i64 nx, i64 ny, i64 nz);
void rt_gpu_archive(const char *folder);
i64 rt_gpu_status(i64 out[7]);
void rt_gpu_wait(void);
void rt_gpu_send(void);
void rt_gpu_leave(void);
i64 rt_gpu_info(i64 out[7]);
void rt_gpu_stats(i64 out[5]);

// The state of the launcher, for tests that change it
extern char rt__gpu[] __asm("_rt__gpu");
#define GPU_PENDING (*(i64 *)(rt__gpu + 8))
#define GPU_PIPES (*(char **)(rt__gpu + 88))
#define GPU_OLD (*(u32 *)(rt__gpu + 136))

static int bad;
#undef CHECK
#define CHECK(c, ...) do { if (!(c) && bad++ < 20) { printf("line %d: ", __LINE__); printf(__VA_ARGS__); printf("\n"); } } while (0)

// ---- blobs, as compiler/gpu_blob.r makes them ------------------------------------------------------------------------------------
typedef struct { unsigned short op, a, b, zero; i64 x; } Row;
typedef struct { const char *text; const Row *rows; i64 count; const u32 *sites; i64 nsites; } Level;     // sites: rows of PLACES
typedef struct { char *d; i64 n; } Blob;

static void add(Blob *b, const void *d, i64 n) {
    b->d = realloc(b->d, b->n + n + 16);
    memcpy(b->d + b->n, d, n);
    b->n += n;
    while (b->n & 7) b->d[b->n++] = 0;
}
// Two checks in one file: an index and an addition
static const struct {
    char magic[8]; u64 no_code[2]; u32 table[10], strings[2];   // traps, lines, functions, sites, files
    u32 site[2][8], files[2], n0, n1; char file[12]; u32 n2; char index[4]; u32 n3; char sum[8]; u32 n4; char i[4]; u32 n5; char n[4];
} PLACES = {
    "RUSHINF1", {0, 0}, {0, 0, 0, 0, 0, 0, 2, 72, 2, 136}, {144, 56},
    {{1, 1, 4, 13, 20, 40, 48, 72}, {2, 1, 5, 14, 28, 40, 0, 104}}, {0, 4}, 0, 11, "kernel.rush", 4, "a[i]", 5, "i + n", 1, "i", 1, "n"
};
static Blob blob(const char *name, const Level *l, int levels) {
    Blob b = {0};
    char head[184] = "RushGPU1";
    add(&b, head, 184);
    ((u32 *)b.d)[4] = 1;
    ((u32 *)b.d)[5] = levels;
    for (int i = 0; i < levels; i++) {
        i64 w[6] = { b.n, strlen(l[i].text) };
        add(&b, l[i].text, w[1] + 1);
        w[2] = b.n; w[3] = l[i].count;
        if (l[i].count) add(&b, l[i].rows, 16 * l[i].count);
        w[4] = b.n; w[5] = l[i].nsites;
        u32 at[8];
        for (int j = 0; j < l[i].nsites; j++) at[j] = 72 + 32 * l[i].sites[j];
        if (l[i].nsites) add(&b, at, 4 * l[i].nsites);
        memcpy(b.d + 40 + 48 * i, w, 48);
    }
    ((u32 *)b.d)[8] = b.n;
    ((u32 *)b.d)[9] = sizeof PLACES;
    add(&b, &PLACES, sizeof PLACES);
    ((i64 *)b.d)[3] = b.n;
    add(&b, name, strlen(name) + 1);
    if (b.d[b.n - 1]) { char z[8] = {0}; add(&b, z, 8); }
    ((i64 *)b.d)[1] = b.n;
    return b;
}
static void *kernel(const char *name, const char *text, const u32 *sites, i64 nsites) {
    Row cost[2] = { { 1, 0, 0, 0, 8 }, { 16, 0, 0, 0, 0 } };
    Level l = { text, cost, 2, sites, nsites };
    Blob b = blob(name, &l, 1);
    void *k = rt_gpu_kernel(b.d, b.n);
    memset(b.d, 0x55, b.n);                 // the launcher has its own copy
    free(b.d);
    return k;
}

// ---- kernels -----------------------------------------------------------------------------------------------------------------------
#define HEAD "#include <metal_stdlib>\nusing namespace metal;\n"                                                                         \
    "struct Env { device atomic_ulong *rt_trap; uint rt_x, rt_y, rt_z, rt_nx, rt_ny, rt_nz; device uint *a; device const uint *b; long n;" \
    " int add, step; };\n"                                                                                                                 \
    "static void fail(constant Env &e, uint3 g, uint site, ulong left, ulong right) {\n"                                                   \
    "    uint n = (g.z * e.rt_ny + g.y) * e.rt_nx + g.x;\n"                                                                                \
    "#ifdef NO_ULONG_MIN\n"                                                                                                                \
    "    uint a[5] = { site, uint(left), uint(left >> 32), uint(right), uint(right >> 32) };\n"                                            \
    "    for (uint i = 0; i < 20; i++)\n"                                                                                                  \
    "        atomic_fetch_min_explicit((device atomic_uint *)e.rt_trap + i, (n << 8) | ((a[i / 4] >> (8 * (i % 4))) & 255), memory_order_relaxed);\n" \
    "#else\n"                                                                                                                              \
    "    ulong a[5] = { site, left & 0xffffffff, left >> 32, right & 0xffffffff, right >> 32 };\n"                                         \
    "    for (uint i = 0; i < 5; i++) atomic_min_explicit(e.rt_trap + i, (ulong(n) << 32) | a[i], memory_order_relaxed);\n"                \
    "#endif\n"                                                                                                                             \
    "}\n"                                                                                                                                  \
    "#define KERNEL(name) kernel void name(constant Env &e [[buffer(0)]], uint3 g [[thread_position_in_grid]])\n"                         \
    "#define ROUND ((ulong(g.z + e.rt_z) * ulong(e.step >> 16) + g.y + e.rt_y) * ulong(e.step & 0xffff) + g.x + e.rt_x)\n"

typedef struct { u32 *a; const u32 *b; i64 n; int add, step; } Env;
typedef struct { i64 offset, bytes, mode; } Reloc;

// a[i] = b[i] * 3 + add; a check fails where b[i] is 77777
#define KERNELS HEAD                                                                                                                         \
    "KERNEL(k_add) { ulong i = g.x + e.rt_x; if (e.b[i] == 77777) { fail(e, g, 1, i, ulong(long(e.add))); return; } e.a[i] = e.b[i] * 3 + uint(e.add); }\n" \
    "KERNEL(k_count) { atomic_fetch_add_explicit((device atomic_uint *)e.a + ROUND % ulong(e.n), 1, memory_order_relaxed); }\n" \
    "KERNEL(k_check) { ulong i = ROUND; if (i >= ulong(e.n)) fail(e, g, 0, i, ulong(e.n)); }\n" \
    "KERNEL(k_burn) { uint s = g.x + e.rt_x; for (int i = 0; i < e.add; i++) s = s * 1664525 + 1013904223; e.a[(g.x + e.rt_x) % uint(e.n)] = s; }\n" \
    "KERNEL(k_shift) { for (int i = 0; i < 100; i++) ((device volatile uint *)e.a)[i] = ((device const volatile uint *)e.b)[i]; }\n"
static const u32 SITES[2] = { 0, 1 };
static void *k_add, *k_count, *k_check, *k_burn, *k_shift;

static void launch(void *k, Env *e, i64 bytes_a, i64 mode_a, i64 bytes_b, i64 nx, i64 ny, i64 nz) {
    Reloc r[2] = { { 0, bytes_a, mode_a }, { 8, bytes_b, 1 } };
    rt_gpu_launch(k, e, sizeof *e, r, 2, nx, ny, nz);
}
static void add_launch(u32 *a, const u32 *b, i64 n, int plus) {
    Env e = { a, b, n, plus, 0 };
    launch(k_add, &e, 4 * n, 4, 4 * n, n, 1, 1);
}
static void *grab(Region *r, i64 bytes) { return rt_region_more(r, (bytes + 15) & -16, 16); }

static double now(void) {
    struct timespec t;
    clock_gettime(CLOCK_UPTIME_RAW, &t);
    return t.tv_sec * 1e3 + t.tv_nsec * 1e-6;           // milliseconds
}
// The launcher believes that an operation of this kernel takes so many ns; 0 = it does not know
static void price(void *kernel, double p) { *(double *)(*(char **)((char *)kernel + 32) + 48) = p; }

static void kernels(const char *text) {
    k_add = kernel("k_add", text, SITES, 2);
    k_count = kernel("k_count", text, SITES, 2);
    k_check = kernel("k_check", text, SITES, 2);
    k_burn = kernel("k_burn", text, SITES, 2);
    k_shift = kernel("k_shift", text, SITES, 2);
}
