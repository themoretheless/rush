// Tests of the launcher for the GPU, runtime/arm64/gpu.S, with kernels written by hand. See tests/gpu.sh
//   launch [seconds of the test with several threads]
#include "launch.h"
#include <dirent.h>
#include <sys/stat.h>

// ---- one thing after the other ----------------------------------------------------------------------------------------------------
static void test_simple(void) {
    Region r = {0};
    i64 n = 100000, out[7];
    u32 *a = grab(&r, 4 * n), *b = grab(&r, 4 * n);
    for (i64 i = 0; i < n; i++) { a[i] = 0; b[i] = i + 100000; }
    // A chain: every launch reads what the one before has written
    for (int k = 0; k < 201; k++) { u32 *t = a; add_launch(a, b, n, k); a = b; b = t; }
    CHECK(GPU_PENDING == 201, "%lld launches pending", GPU_PENDING);
    CHECK(rt_gpu_status(out) == 0, "status");
    CHECK(GPU_PENDING == 0, "%lld launches pending", GPU_PENDING);
    u32 wrong = 0;
    for (i64 i = 0; i < n; i++) {
        u32 x = i + 100000;
        for (int k = 0; k < 201; k++) x = x * 3 + k;
        wrong += b[i] != x;
    }
    CHECK(wrong == 0, "%u wrong numbers after a chain", wrong);
    rt_region_free(&r);
}

static void test_checks(void) {
    Region r = {0};
    i64 n = 1 << 20, out[7];
    u32 *a = grab(&r, 4 * n), *b = grab(&r, 4 * n);
    for (int k = 0; k < 60; k++) {
        for (i64 i = 0; i < n; i++) { a[i] = 5; b[i] = i & 0xffff; }
        i64 first = n, m = 1 + rand() % 50;
        for (i64 j = 0; j < m; j++) { i64 at = rand() % n; b[at] = 77777; if (at < first) first = at; }
        add_launch(a, b, n, -3 - k);
        Env e = { a, b, 1000, 0, 1 << 16 | 1 };                 // this one fails as well, but later
        launch(k_check, &e, 0, 1, 0, 2000, 1, 1);
        CHECK(rt_gpu_status(out) == 1 && out[6] == 1, "no failure");
        CHECK(out[1] == first && out[2] == -3 - k && out[3] == first && out[4] == 0 && out[5] == 0,
              "%lld %lld at %lld %lld %lld instead of %lld", out[1], out[2], out[3], out[4], out[5], first);
        CHECK(a[first] == 5, "a round that failed has written");
        CHECK(rt_gpu_status(out) == 0, "a failure is reported twice");
    }
    // Three axes, with parts
    for (int k = 0; k < 40; k++) {
        i64 nx = 1 + rand() % 300, ny = 1 + rand() % 200, nz = 1 + rand() % 30, all = nx * ny * nz, lim = rand() % all;
        price(k_check, k & 1 ? 1e3 : 0.001);                    // 1000 ns for an operation: parts of 4096 rounds and more
        Env e = { 0, 0, lim, 0, (int)(ny << 16 | nx) };
        launch(k_check, &e, 0, 1, 0, nx, ny, nz);
        CHECK(rt_gpu_status(out) == 1 && out[6] == 0, "no failure");
        CHECK(out[1] == lim && out[2] == lim && out[3] == lim % nx && out[4] == lim / nx % ny && out[5] == lim / nx / ny,
              "%lld %lld at %lld %lld %lld instead of %lld in %lld %lld %lld", out[1], out[2], out[3], out[4], out[5], lim, nx, ny, nz);
    }
    price(k_check, 0);
    rt_region_free(&r);
}

// Every round of a launch runs exactly once, however it is cut
static void test_parts(void) {
    Region r = {0};
    i64 out[7];
    u32 *a = grab(&r, 4 << 20);
    for (int k = 0; k < 60; k++) {
        i64 nx = 1 + rand() % (k % 3 ? 500 : 60000), ny = 1 + rand() % 60, nz = 1 + rand() % 20;
        while (nx * ny * nz > 1 << 20) { if (nz > 1) nz /= 2; else ny /= 2; }
        i64 all = nx * ny * nz;
        memset(a, 0, 4 * all);
        price(k_count, k & 1 ? 1e6 : k & 2 ? 300 : 0);
        Env e = { a, 0, all, 0, (int)(ny << 16 | nx) };
        launch(k_count, &e, 4 * all, 3, 0, nx, ny, nz);
        CHECK(rt_gpu_status(out) == 0, "status");
        i64 wrong = 0;
        for (i64 i = 0; i < all; i++) wrong += a[i] != 1;
        CHECK(wrong == 0, "%lld rounds of %lld %lld %lld did not run once", wrong, nx, ny, nz);
    }
    price(k_count, 0);
    rt_region_free(&r);
}

static const u32 TABLE[1000] = { [0] = 1, [500] = 2, [999] = 3 };
static u32 BIG[300000] = { [299999] = 9 };

static void test_outside(void) {
    Region r = {0};
    i64 out[7];
    u32 *a = grab(&r, 4 * 300000);
    // What a frame held at the launch counts
    for (int k = 0; k < 300; k++) {
        u32 local[50];
        for (int i = 0; i < 50; i++) local[i] = k * 100 + i;
        add_launch(a + 50 * k, local, 50, 1);
    }
    CHECK(rt_gpu_status(out) == 0, "status");
    i64 wrong = 0;
    for (int k = 0; k < 300; k++) for (int i = 0; i < 50; i++) wrong += a[50 * k + i] != (u32)(k * 100 + i) * 3 + 1;
    CHECK(wrong == 0, "%lld wrong numbers from frames", wrong);
    // Results in a frame, and launches that go on with them
    u32 x[333], y[333];
    for (int i = 0; i < 333; i++) { x[i] = i; y[i] = 0; }
    for (int k = 0; k < 10; k++) { add_launch(y + 1, x + 1, 331, k); add_launch(x + 1, y + 1, 331, 0); }
    CHECK(rt_gpu_status(out) == 0, "status");
    wrong = 0;
    for (int i = 1; i < 332; i++) { u32 v = i, w = 0; for (int k = 0; k < 10; k++) { w = v * 3 + k; v = w * 3; } wrong += x[i] != v || y[i] != w; }
    CHECK(wrong == 0 && x[0] == 0 && x[332] == 332 && y[0] == 0 && y[332] == 0, "%lld wrong numbers in frames", wrong);
    // Constants, a large variable, mapped memory
    add_launch(a, TABLE, 1000, 0);
    add_launch(BIG, BIG, 300000, 4);
    add_launch(a + 1000, BIG + 100, 200000, 1);
    CHECK(rt_gpu_status(out) == 0, "status");
    CHECK(a[0] == 3 && a[500] == 6 && a[999] == 9 && a[1] == 0, "constants");
    CHECK(BIG[0] == 4 && BIG[299999] == 31 && a[1000] == 13 && a[200999] == 13, "a large variable: %u %u %u", BIG[0], BIG[299999], a[1000]);
    u32 *m = mmap(0, 1 << 20, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
    for (int i = 0; i < 1 << 18; i++) m[i] = i;
    add_launch(m + 3, m + 100000, 70000, 5);
    add_launch(x, m + 4, 100, 0);                               // a small piece of what the launch before has written
    CHECK(rt_gpu_status(out) == 0, "status");
    CHECK(m[3] == 300005 && m[70002] == 169999 * 3 + 5 && m[70003] == 70003 && x[0] == 300008 * 3 && x[99] == 300305 * 3, "mapped memory");
    munmap(m, 1 << 20);
    // Written in one batch, read in the next one
    for (int k = 1; k <= 60; k++) {
        for (int i = 0; i < 300000; i++) BIG[i] = k;
        add_launch(BIG, BIG, 300000, 4);
        rt_gpu_send();
        add_launch(a, BIG + 100, 200000, 1);
        CHECK(rt_gpu_status(out) == 0, "status");
        wrong = 0;
        for (int i = 0; i < 200000; i++) wrong += a[i] != (u32)(k * 3 + 4) * 3 + 1;
        CHECK(wrong == 0, "%lld old numbers", wrong);
    }
    // Pieces that overlap: the launch waits for the one before
    u32 z[200];
    for (int i = 0; i < 200; i++) z[i] = i;
    add_launch(z, z + 100, 60, 0);                              // z[0..60] = 300..477
    add_launch(z + 110, z + 30, 60, 0);                         // reads half of them
    CHECK(rt_gpu_status(out) == 0, "status");
    CHECK(z[0] == 300 && z[59] == 477 && z[110] == 1170 && z[139] == 1431 && z[140] == 180 && z[169] == 267, "%u %u %u %u %u %u", z[0], z[59], z[110], z[139], z[140], z[169]);
    // Pieces of one launch that overlap
    for (int i = 0; i < 200; i++) z[i] = i;
    Env e = { z, z + 1, 0, 0, 0 };
    launch(k_shift, &e, 4 * 199, 2, 4 * 199, 1, 1, 1);
    for (int i = 0; i < 300000; i++) BIG[i] = i;
    e.a = BIG + 5000;
    e.b = BIG + 5001;
    launch(k_shift, &e, 4 * 199, 2, 4 * 200000, 1, 1, 1);
    CHECK(rt_gpu_status(out) == 0, "status");
    wrong = 0;
    for (int i = 0; i < 200; i++) wrong += z[i] != (i < 100 ? i + 1 : i);
    for (int i = 0; i < 300; i++) wrong += BIG[5000 + i] != 5000 + (i < 100 ? i + 1 : i);
    CHECK(wrong == 0, "%lld wrong numbers in pieces that overlap", wrong);
    // Large pieces that share a page and the 64 bytes at their border, written in the same batch
    for (int k = 0; k < 200; k++) {
        i64 n = 100000 + k;
        for (int i = 0; i < 300000; i++) BIG[i] = i + 100000;
        add_launch(BIG, BIG, n, 1);
        add_launch(BIG + n, BIG + n, n, 2);
        add_launch(BIG, BIG, n, 3);
        CHECK(rt_gpu_status(out) == 0, "status");
        wrong = 0;
        for (i64 i = 0; i < 300000; i++) {
            u32 v = i + 100000;
            wrong += BIG[i] != (i < n ? (v * 3 + 1) * 3 + 3 : i < 2 * n ? v * 3 + 2 : v);
        }
        CHECK(wrong == 0, "%lld wrong numbers in neighbours", wrong);
    }
    rt_region_free(&r);
}

// ---- failures ------------------------------------------------------------------------------------------------------------------------
static char text[2000];
static const char *failure(void (*f)(void *), void *env) {
    Task t = {0};
    if (!rt_run(&t, f, env)) return "";
    i64 n = rt_trap_text(&t.trap, text, sizeof text - 1);
    text[n < 0 ? 0 : n] = 0;
    return text;
}
static void wrong_text(void *x) {
    void *k = kernel("k_wrong", "#include <metal_stdlib>\nkernel void k_wrong() { nothing(); }\n", 0, 0);
    Env e = {0};
    launch(k, &e, 0, 1, 0, 10, 1, 1);
}
static void wrong_name(void *x) {
    void *k = kernel("k_other", KERNELS, SITES, 2);
    Env e = {0};
    launch(k, &e, 0, 1, 0, 10, 1, 1);
}
static void wrong_blob(void *x) { rt_gpu_kernel("RushGPU1", 8); }
static void too_long(void *x) { Env e = {0}; launch(k_check, &e, 0, 1, 0, 1ll << 31, 1, 1); }
static void too_far(void *x) {
    Region r = {0};
    Env e = { grab(&r, 100) };
    launch(k_check, &e, 1ll << 40, 1, 0, 10, 1, 1);
}
static void check_fails(void *x) {
    Env e = { 0, 0, 10, 0, 1 << 16 | 1000 };
    launch(k_check, &e, 0, 1, 0, 1000, 1, 1);
    rt_gpu_wait();
}
static void sum_fails(void *x) {
    u32 z[100] = { [60] = 77777 };
    add_launch(z, z, 100, 4);
    rt_gpu_wait();
}
// A task fails while the GPU works with memory of its region and its frame
static u32 *lost;
static void leaves(void *x) {
    Region r = {0};
    u32 frame[100];
    Env e = { lost = grab(&r, 4000), 0, 1000, 3000000, 0 };
    launch(k_burn, &e, 4000, 2, 0, 1000, 1, 1);
    e.a = frame;
    e.n = 100;
    launch(k_burn, &e, 400, 2, 0, 1000, 1, 1);
    rt_gpu_send();
    rt_panic("something else", 14);
}
static void in_copy(void *x) {
    int status;
    fflush(stdout);
    pid_t p = fork();
    if (p == 0) {
        const char *t = failure(check_fails, 0);
        _exit(strstr(t, "copy of a process") ? 0 : 1);
    }
    waitpid(p, &status, 0);
    CHECK(status == 0, "a copy of the process: status %x", status);
}
static void test_failures(void) {
    const char *t = failure(wrong_text, 0);
    CHECK(strstr(t, "refuses the text of a kernel") && strstr(t, "nothing"), "%s", t);
    t = failure(wrong_name, 0);
    CHECK(strstr(t, "no function with its name"), "%s", t);
    t = failure(wrong_blob, 0);
    CHECK(strstr(t, "no kernel of this compiler"), "%s", t);
    t = failure(too_long, 0);
    CHECK(strstr(t, "2^31"), "%s", t);
    t = failure(too_far, 0);
    CHECK(strstr(t, "longer than its block"), "%s", t);
    t = failure(check_fails, 0);
    CHECK(!strcmp(t, "error: index 10 is outside 0..10\n  --> kernel.rush:4:13\n   |  a[i]\n   = i = 10, n = 10\n"), "%s", t);
    t = failure(sum_fails, 0);
    CHECK(!strcmp(t, "error: addition overflows: 60 + 4\n  --> kernel.rush:5:14\n   |  i + n\n   = i = 60\n"), "%s", t);
    CHECK(GPU_PENDING == 0, "%lld launches pending", GPU_PENDING);
    for (int k = 0; k < 20; k++) {
        t = failure(leaves, 0);
        CHECK(strstr(t, "something else"), "%s", t);
        CHECK(GPU_PENDING == 0, "%lld launches pending", GPU_PENDING);
        Region r = {0};
        u32 *a = grab(&r, 4000);                    // the block that the region of the task had
        CHECK(k == 0 || a == lost, "another block");
        memset(a, 7, 4000);
        usleep(2000);
        i64 wrong = 0;
        for (int i = 0; i < 1000; i++) wrong += a[i] != 0x07070707;
        CHECK(wrong == 0, "the launch of a task that is gone has written %lld numbers", wrong);
        rt_region_free(&r);
    }
    in_copy(0);
}

// ---- levels ----------------------------------------------------------------------------------------------------------------------------
static void test_levels(void) {
    // Level 0: n * 4 <= 1000 and nx <= n; level 1: nothing
    Row rows[] = { { 3, 6, 0, 0, 16 }, { 1, 0, 0, 0, 4 }, { 6, 0, 1, 0, 0 }, { 1, 0, 0, 0, 1000 }, { 13, 2, 3, 0, 0 }, { 2, 0, 0, 0, 0 }, { 13, 5, 0, 0, 0 },
                   { 3, 5, 0, 0, 24 }, { 5, 0, 7, 0, 0 }, { 16, 8, 0, 0, 0 } };
    Row other[] = { { 1, 0, 0, 0, 5 }, { 16, 0, 0, 0, 1 } };
    Level l[2] = { { HEAD "KERNEL(k_two) { e.a[g.x] = 1; }\n", rows, 10, SITES, 2 }, { HEAD "KERNEL(k_two) { e.a[g.x] = 2; }\n", other, 2, SITES, 2 } };
    Blob b = blob("k_two", l, 2);
    void *k = rt_gpu_kernel(b.d, b.n);
    CHECK(rt_gpu_kernel(b.d, b.n) == k, "the same kernel has two handles");
    Region r = {0};
    u32 *a = grab(&r, 4000);
    struct { i64 n, nx, level; } c[] = { { 250, 250, 0 }, { 251, 10, 1 }, { 250, 251, 1 }, { 1, 1, 0 }, { -5, 3, 1 }, { 1ll << 62, 3, 1 }, { 200, 100, 0 } };
    for (int i = 0; i < 7; i++) {
        Env e = { a, 0, c[i].n, -7, 0 };
        i64 out[7], plan[3];
        a[0] = 0;
        i64 got = rt_gpu_plan(k, &e, sizeof e, c[i].nx, 1, 1, plan);
        i64 cost = c[i].level ? 5 : c[i].n + 7;
        CHECK(got == c[i].level && plan[0] == cost && plan[1] == c[i].level, "plan %lld %lld %lld for case %d", got, plan[0], plan[1], i);
        launch(k, &e, 4000, 2, 0, c[i].nx, 1, 1);
        CHECK(rt_gpu_status(out) == 0 && a[0] == c[i].level + 1, "level of case %d: %u", i, a[0]);
    }
    Env e = { a, 0, 100, -7, 0 };
    CHECK(rt_gpu_worth(k, &e, sizeof e, 100, 1, 1) == 0 && rt_gpu_worth(k, &e, sizeof e, 100, 1000, 1000) == 1, "worth");
    CHECK(rt_gpu_worth(k, &e, sizeof e, 0, 1, 1) == 0 && rt_gpu_worth(k, &e, sizeof e, -100, -1000, 1000) == 0 && rt_gpu_worth(k, &e, sizeof e, 1ll << 40, 1, 1) == 0, "worth");
    // One call for everything
    i64 record[4] = { 0, (i64)b.d, b.n, 0 }, out[7];
    Reloc rel[2] = { { 0, 4000, 2 }, { 8, 0, 1 } };
    CHECK(rt_gpu_loop(record, &e, sizeof e, rel, 2, 100, 1, 1) == 0 && record[0] == (i64)k, "a small loop went to the GPU");
    record[3] = 1;
    CHECK(rt_gpu_loop(record, &e, sizeof e, rel, 2, 100, 1, 1) == 1 && rt_gpu_status(out) == 0 && a[99] == 1, "a loop that must run on the GPU");
    // A text that the compiler refuses: the processor runs the loop, unless the program insists on the GPU
    Row big[] = { { 1, 0, 0, 0, 1 << 24 }, { 16, 0, 0, 0, 0 } };
    Level w = { "kernel void k_refused() { nothing(); }", big, 2, SITES, 2 };
    Blob c2 = blob("k_refused", &w, 1);
    i64 again[4] = { 0, (i64)c2.d, c2.n, 0 };
    for (int i = 0; i < 3; i++) CHECK(rt_gpu_loop(again, &e, sizeof e, rel, 2, 100, 1, 1) == 0, "a refused text was launched");
    CHECK(rt_gpu_ready((void *)again[0], &e, sizeof e, 100, 1, 1) == 0 && rt_gpu_ready(k, &e, sizeof e, 100, 1, 1) == 1, "ready");
    free(c2.d);
    rt_region_free(&r);
    free(b.d);
}

// ---- counters -----------------------------------------------------------------------------------------------------------------------
static void test_stats(void) {
    i64 a[5], b[5], info[7], out[7];
    Region r = {0};
    u32 *p = grab(&r, 1 << 20), *q = grab(&r, 1 << 20), x[64] = {0};
    memset(q, 0, 1 << 20);
    rt_gpu_stats(a);
    add_launch(p, q, 1 << 18, 1);
    add_launch(x, x, 64, 1);
    rt_gpu_status(out);
    add_launch(p, q, 100, 1);
    rt_gpu_status(out);
    rt_gpu_stats(b);
    CHECK(b[0] - a[0] == 3 && b[1] - a[1] == (1 << 18) + 164, "%lld launches, %lld rounds", b[0] - a[0], b[1] - a[1]);
    CHECK(b[2] - a[2] >= 512 && b[2] - a[2] <= 4096, "%lld bytes copied", b[2] - a[2]);
    CHECK(b[4] >= 2 << 20, "%lld bytes in reach", b[4]);
    // The report about a batch may come after the end of the batch
    for (double limit = now() + 5000; b[3] == a[3] && now() < limit;) { add_launch(p, q, 100, 1); rt_gpu_status(out); rt_gpu_stats(b); }
    CHECK(b[3] > a[3] && b[3] - a[3] < 1000000000, "%lld ns", b[3] - a[3]);
    CHECK(rt_gpu_info(info) == 0 && info[6] >= 8ll << 30 && info[1] <= info[6], "%lld bytes of %lld", info[1], info[6]);
    rt_region_free(&r);
}

// ---- damaged data ----------------------------------------------------------------------------------------------------------------------
static Blob hurt;
static void damaged(void *x) { rt_gpu_kernel(hurt.d, hurt.n); }
static void test_damaged(void) {
    Row rows[] = { { 3, 6, 0, 0, 16 }, { 1, 0, 0, 0, 4 }, { 13, 0, 1, 0, 0 }, { 16, 1, 0, 0, 0 } };
    Level l[2] = { { "text", rows, 4, SITES, 2 }, { "other", rows, 4, SITES, 2 } };
    int refused = 0;
    srand(5);
    for (int k = 0; k < 4000; k++) {
        Blob b = blob("name", l, 2);
        hurt.n = rand() % 8 ? b.n : rand() % b.n;
        hurt.d = malloc(hurt.n + 1);                // exact, so that a tool for memory sees every step beyond it
        memcpy(hurt.d, b.d, hurt.n);
        for (int j = rand() % 4; j >= 0 && hurt.n > 200; j--) {
            i64 at = rand() % 3 ? rand() % 184 : rand() % hurt.n;
            if (at < 16 && rand() % 8) continue;
            if (rand() % 2) hurt.d[at] ^= 1 << rand() % 8;
            else *(u32 *)(hurt.d + (at & -4)) = (u32[]){ 0, 1, 0x7fffffff, 0xffffffff, 0x80000000, hurt.n, hurt.n - 4 }[rand() % 7];
        }
        const char *t = failure(damaged, 0);
        if (*t) { refused++; CHECK(strstr(t, "no kernel of this compiler"), "%s", t); }
        free(hurt.d);
        free(b.d);
    }
    CHECK(refused > 1000, "only %d damaged kernels were refused", refused);
}

// ---- kernels on disk ----------------------------------------------------------------------------------------------------------------------
// Forgets all kernels, as a new process would not know them
static void again(const char *text, u32 *a, u32 *b, const char *what) {
    *(void **)(rt__gpu + 80) = 0;
    GPU_PIPES = 0;
    *(i64 *)(rt__gpu + 104) = 0;
    void *k = kernel("k_add", text, SITES, 2);
    Env e = { a, b, 100, 7, 0 };
    i64 out[7];
    for (int i = 0; i < 100; i++) { a[i] = 0; b[i] = 5 * i; }
    launch(k, &e, 400, 4, 400, 100, 1, 1);
    CHECK(rt_gpu_status(out) == 0, "status, %s", what);
    int wrong = 0;
    for (int i = 0; i < 100; i++) wrong += a[i] != 15 * i + 7;
    CHECK(!wrong, "%d wrong numbers, %s", wrong, what);
}
static void test_archive(void) {
    char folder[200], path[600], other[600], text[20000];
    snprintf(folder, sizeof folder, "%s/rush-gpu-XXXXXX", getenv("TMPDIR") ? getenv("TMPDIR") : "/tmp");
    if (!mkdtemp(folder)) { CHECK(0, "no folder"); return; }
    snprintf(text, sizeof text, "%s\n// %s\n", KERNELS, folder);
    Region r = {0};
    u32 *a = grab(&r, 4096), *b = grab(&r, 4096);
    rt_gpu_archive(folder);
    again(text, a, b, "new file");
    DIR *d = opendir(folder);
    int files = 0;
    for (struct dirent *f; (f = readdir(d));) if (f->d_name[0] != '.') { files++; snprintf(path, sizeof path, "%s/%s", folder, f->d_name); }
    closedir(d);
    CHECK(files == 1 && strstr(path, "k_add.gpu"), "%d files", files);
    struct stat was, is;
    if (files != 1) return;
    stat(path, &was);
    again(text, a, b, "from the file");
    stat(path, &is);
    CHECK(was.st_ino == is.st_ino, "a good file was not used");
    FILE *f = fopen(path, "r");
    char *good = malloc(was.st_size), *hurt = malloc(was.st_size);
    fread(good, 1, was.st_size, f);
    fclose(f);
    srand(9);
    for (int i = 0; i < 40; i++) {
        i64 n = i % 3 ? was.st_size : rand() % was.st_size;
        memcpy(hurt, good, n);
        if (i % 3 == 1) hurt[rand() % n] ^= 1 << rand() % 8;
        if (i % 3 == 2) for (int j = 0; j < 20; j++) hurt[rand() % n] = rand();
        f = fopen(path, "w");
        fwrite(hurt, 1, n, f);
        fclose(f);
        again(text, a, b, "damaged file");
        CHECK(!stat(path, &is) && is.st_size > 40, "size %lld", (i64)is.st_size);
    }
    // Others may write it, a link, a pipe
    snprintf(other, sizeof other, "%s/other", folder);
    chmod(path, 0666); stat(path, &was); again(text, a, b, "open file"); stat(path, &is);
    CHECK(was.st_ino != is.st_ino && !(is.st_mode & 022), "a file that others may write was used");
    rename(path, other); symlink(other, path); again(text, a, b, "link"); lstat(path, &is);
    CHECK(S_ISREG(is.st_mode), "a link was used");
    unlink(path); mkfifo(path, 0600); again(text, a, b, "pipe"); lstat(path, &is);
    CHECK(S_ISREG(is.st_mode), "a pipe was used");
    unlink(path); unlink(other);
    rmdir(folder);
    again(text, a, b, "folder that is gone");
    CHECK(access(folder, 0), "a folder was made");
    rt_gpu_archive(0);
    again(text, a, b, "no folder");
    free(good); free(hurt);
    rt_region_free(&r);
}

// ---- several threads --------------------------------------------------------------------------------------------------------------------
static double until;
static _Atomic i64 launches, waits;
static void one_task(void *x) {
    unsigned seed = (unsigned)(size_t)x;
    Region r = {0};
    i64 n = 1 + rand_r(&seed) % 60000, out[7];
    u32 *a = grab(&r, 4 * n), *b = grab(&r, 4 * n), *c = malloc(4 * n), frame[100];
    for (i64 i = 0; i < n; i++) { a[i] = i * seed % 70000; c[i] = a[i]; }
    int rounds = rand_r(&seed) % 40, wrong = 0;
    for (int k = 0; k < rounds; k++) {
        int what = rand_r(&seed) % 8;
        if (what < 4) {
            add_launch(b, a, n, k);
            for (i64 i = 0; i < n; i++) c[i] = c[i] * 3 + k;
            // 77777 in the numbers ends the test of this task: that is a failed check
            u32 *t = a; a = b; b = t;
            for (i64 i = 0; i < n; i++) if (c[i] == 77777) { rt_gpu_status(out); goto end; }
        } else if (what == 4) {
            i64 m = n < 100 ? n : 100;
            add_launch(frame, a, m, 1);
            launches++;
            rt_gpu_wait();
            for (i64 i = 0; i < m; i++) wrong += frame[i] != c[i] * 3 + 1;
        } else if (what == 5) {
            Env e = { a, 0, 10, 0, 1 << 16 | 100 };
            launch(k_check, &e, 0, 1, 0, 100, 1, 1);
            i64 s = rt_gpu_status(out);
            CHECK(s == 1 && out[1] == 10, "status %lld, round %lld", s, out[1]);
        } else if (what == 6) {
            rt_gpu_send();
        } else {
            rt_gpu_wait();
            waits++;
            for (i64 i = 0; i < n; i++) wrong += a[i] != c[i];
        }
        launches++;
    }
    rt_gpu_wait();
    for (i64 i = 0; i < n; i++) wrong += a[i] != c[i];
    CHECK(wrong == 0, "%d wrong numbers in a task", wrong);
end:
    free(c);
    rt_region_free(&r);
}
static void *one_thread(void *x) {
    size_t k = (size_t)x * 1000003;
    while (now() < until) {
        Task t = {0};
        if (rt_run(&t, one_task, (void *)++k)) {
            i64 n = rt_trap_text(&t.trap, text, sizeof text - 1);
            text[n < 0 ? 0 : n] = 0;
            CHECK(0, "a task failed: %s", text);
        }
    }
    return 0;
}

int main(int argc, char **argv) {
    double seconds = argc > 1 ? atof(argv[1]) : 2;
    if (rt_gpu_open()) { printf("no GPU: %s\n", rt_gpu_why()); return 1; }
    i64 info[7];
    rt_gpu_info(info);
    printf("%s, %.1f GB, 64-bit minimum: %s\n", (char *)info[0], info[1] / 1e9, info[5] ? "no" : "yes");
    kernels(KERNELS);
    test_simple();
    test_checks();
    test_parts();
    test_outside();
    test_levels();
    test_failures();
    test_stats();
    test_damaged();
    test_archive();
    // As if this GPU had no 64-bit minimum
    GPU_OLD = 1;
    kernels(KERNELS "\n");
    test_checks();
    test_parts();
    GPU_OLD = 0;
    kernels(KERNELS);
    until = now() + seconds * 1000;
    pthread_t t[8];
    for (size_t i = 0; i < 8; i++) pthread_create(&t[i], 0, one_thread, (void *)(i + 1));
    for (int i = 0; i < 8; i++) pthread_join(t[i], 0);
    CHECK(GPU_PENDING == 0, "%lld launches pending", GPU_PENDING);
    printf("%lld launches and %lld waits by 8 threads, %d wrong\n", launches, waits, bad);
    return bad != 0;
}
