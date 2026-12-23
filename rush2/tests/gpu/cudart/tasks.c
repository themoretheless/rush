// tasks FOLDER [quick]   the launcher runtime/arm64/cuda.S with several threads, on the imitation of the driver. FOLDER has the texts of
// the kernels inc and cube (tests/gpu/cuda/kernels.rir) as inc.ptx and cube.ptx
//   threads   each changes numbers here and on the card in turns, with pieces of its lists, other memory, and copies of constants
//   lock      while one thread waits for a kernel of 100 ms, launches of another one return at once
//   checks    a failed check reaches the task it belongs to, with its place
//   keep
// tasks FOLDER lost      a kernel that breaks the card
#include "../launch.h"
#include <dlfcn.h>
void rt_gpu_keep(const void *p, i64 bytes);
static u64 (*fake)(int);
static void (*sleep_for)(int);

static Blob load(const char *folder, const char *name) {
    char p[600]; snprintf(p, sizeof p, "%s/%s.ptx", folder, name);
    FILE *f = fopen(p, "rb"); if (!f) { printf("no %s\n", p); exit(1); }
    static char t[2][100000]; static int n; char *q = t[n++]; q[fread(q, 1, 99999, f)] = 0; fclose(f);
    static const u32 site[] = { 0 };
    char entry[40]; snprintf(entry, sizeof entry, "%s$gpu", name);
    Blob b = blob(entry, &(Level){ q, 0, 0, site, strstr(name, "cube") ? 1 : 0 }, 1);
    ((u32 *)b.d)[4] = 2;
    return b;
}
static void *inc, *cube;
static double ms(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1e3 + t.tv_nsec * 1e-6; }
static void plus1(int *p, i64 n, int mode) { void *env[1] = { p }; rt_gpu_launch(inc, env, 8, &(Reloc){ 0, n * 4, mode }, 1, n, 1, 1); }
static void grid(int *p, i64 nx, i64 ny, i64 nz, i64 limit) { i64 env[4] = { (i64)p, nx, ny, limit }; rt_gpu_launch(cube, env, 32, &(Reloc){ 0, nx * ny * nz * 4, 3 }, 1, nx, ny, nz); }

static int rounds = 60;
static void *worker(void *arg) {
    unsigned r = (unsigned)(i64)arg * 7919 + 1;
#define RND(n) ((r = r * 1103515245 + 12345) >> 8) % (n)
    i64 region[6] = {0}, out[7];
    enum { N = 30000 };
    int *a = rt_region_more((void *)region, N * 4, 16), *big = rt_region_more((void *)region, 1500000, 16), *plain = malloc(N * 4);
    int *want = calloc(N, 4), *want2 = calloc(N, 4);
    for (int i = 0; i < N; i++) { a[i] = want[i] = i; plain[i] = want2[i] = -i; }
    memset(big, 0, 1500000);
    for (int k = 0; k < rounds; k++) {
        for (int j = RND(5) + 1; j; j--) {
            i64 at = RND(N - 1), n = RND(N - at) + 1;
            if (RND(4)) { plus1(a + at, n, 3); for (i64 i = 0; i < n; i++) want[at + i]++; }
            else { plus1(plain + at, n, 3); for (i64 i = 0; i < n; i++) want2[at + i]++; }
            if (!(RND(6))) rt_gpu_send();
        }
        if (!(RND(4))) grid(big, 20, 15, RND(4) + 1, 1 << 30);
        i64 s = rt_gpu_status(out);
        CHECK(s == 0, "status %lld in round %d", s, k);
        CHECK(!memcmp(a, want, N * 4), "thread %lld round %d: the list is wrong", (i64)arg, k);
        CHECK(!memcmp(plain, want2, N * 4), "thread %lld round %d: other memory is wrong", (i64)arg, k);
        for (int j = 0; j < 20; j++) { int i = RND(N); a[i] = want[i] = RND(1000); i = RND(N); plain[i] = want2[i] = RND(1000); }
    }
    free(plain); free(want); free(want2);
    rt_region_free((void *)region);
    return 0;
}

// A kernel that writes where nothing is breaks the card for this process: launches of all tasks count as broken, and from then on loops
// run on the processor
static int lost(void) {
    i64 region[6] = {0}, out[7];
    int *a = rt_region_more((void *)region, 4000, 16);
    memset(a, 0, 4000);
    plus1(a, 1000, 3);
    void *env[1] = { (void *)16 };
    rt_gpu_launch(inc, env, 8, 0, 0, 1000, 1, 1);
    i64 s = rt_gpu_status(out);
    CHECK(s == 2, "status %lld", s);
    CHECK(rt_gpu_open() == 1 && strstr(rt_gpu_why(), "error 700"), "open: %s", rt_gpu_why());
    CHECK(GPU_PENDING == 0, "%lld launches are left", GPU_PENDING);
    void *record[4] = { inc, 0, 0, 0 };
    CHECK(rt_gpu_loop(record, env, 8, 0, 0, 1000000, 1, 1) == 0, "a loop was launched on a lost card");
    rt_region_free((void *)region);
    printf("lost card: %s, %d wrong\n", rt_gpu_why(), bad);
    return bad != 0;
}

static double longest; static volatile int waiting, over;
static void *waiter(void *arg) { int *p = arg; i64 out[7]; plus1(p, 1000, 3); waiting = 1; rt_gpu_status(out); over = 1; return 0; }

int main(int argc, char **argv) {
    if (rt_gpu_open()) { printf("no GPU: %s\n", rt_gpu_why()); return 3; }
    void *lib = dlopen(getenv("RUSH_CUDA_LIBRARY"), RTLD_NOW);
    fake = (void *)dlsym(lib, "fake_count"); sleep_for = (void *)dlsym(lib, "fake_sleep");
    Blob b1 = load(argv[1], "inc"), b2 = load(argv[1], "cube");
    inc = rt_gpu_kernel(b1.d, b1.n); cube = rt_gpu_kernel(b2.d, b2.n);
    int quick = argc > 2;
    if (quick && !strcmp(argv[2], "lost")) return lost();
    if (quick) rounds = 6;
    i64 out[7];
    pthread_t t[4];
    for (i64 i = 0; i < 4; i++) pthread_create(&t[i], 0, worker, (void *)i);
    for (int i = 0; i < 4; i++) pthread_join(t[i], 0);

    i64 region[6] = {0};
    int *a = rt_region_more((void *)region, 400000, 16), *b = rt_region_more((void *)region, 400000, 16);
    memset(a, 0, 400000); memset(b, 0, 400000);
    if (!quick) {
        plus1(b, 1000, 3); rt_gpu_status(out);          // everything is compiled
        int have = b[0], before = a[0];
        sleep_for(100000);
        pthread_create(&t[0], 0, waiter, a);
        while (!waiting) ;
        usleep(20000);
        for (int i = 0; i < 20; i++) { double at = now(); plus1(b, 1000, 3); double took = now() - at; if (took > longest) longest = took; }
        CHECK(!over, "the other thread did not wait at all");
        CHECK(longest < 40, "a launch took %.1f ms while another thread waited", longest);
        sleep_for(0);
        pthread_join(t[0], 0);
        CHECK(rt_gpu_status(out) == 0 && b[0] == have + 20 && b[999] == have + 20 && a[0] == before + 1, "after the wait: %d %d", b[0], a[0]);
    }
    // Checks: the task that failed hears of it once, with the lowest round
    grid(b, 100, 10, 1, 700); plus1(b, 100, 3);
    i64 s = rt_gpu_status(out);
    CHECK(s == 1 && out[1] == 700 && out[2] == 700 && out[3] == 0 && out[4] == 7 && out[5] == 0 && out[6] == 0 && ((u32 *)out[0])[2] == 4, "check: %lld: %lld %lld at %lld %lld %lld", s, out[1], out[2], out[3], out[4], out[5]);
    CHECK(rt_gpu_status(out) == 0, "told twice");
    CHECK(GPU_PENDING == 0, "%lld launches are left", GPU_PENDING);
    // Kept memory is copied once
    i64 how[7]; rt_gpu_info(how);
    if (!how[2]) {
        rt_gpu_keep(a, 400000);
        u64 in = fake(3);
        for (int i = 0; i < 5; i++) { plus1(a, 100000, 1); rt_gpu_status(out); }
        CHECK(fake(3) - in < 5000, "kept memory was copied again: %llu bytes", fake(3) - in);
    }
    rt_region_free((void *)region);
    i64 stats[5]; rt_gpu_stats(stats);
    printf("%lld launches, %lld bytes copied, longest launch beside a wait %.2f ms, %d wrong\n", stats[0], stats[2], longest, bad);
    return bad != 0;
}
