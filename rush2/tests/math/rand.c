// roots: Rng.u64 Rng.f64 Rng.f32 Rng.range Rng.normal Rng.normal_f32 Rng.exponential Rng.at Rng.split Rng.bool block Rng.shuffle<int> Rng.weighted<f64>
// rand [MILLIONS]: the C translation of std/rand against published numbers of its generator, and statistics of what is made
// from them. Every statistic is a chi-square value turned into its number of deviations from the mean; the seeds are fixed, so
// the results are always the same.
#include "module.c"

static int bad;
static void report(const char *name, double sigmas, double limit) {
    int ok = fabs(sigmas) < limit;
    bad |= !ok;
    printf("%-34s %s  %+.2f deviations\n", name, ok ? " ok " : " BAD", sigmas);
}
static void truth(const char *name, int ok) { bad |= !ok; printf("%-34s %s\n", name, ok ? " ok " : " BAD"); }

// counts in n cells with the same probability
static double uniform(const int64_t *count, int n) {
    double total = 0, sum = 0;
    for (int i = 0; i < n; i++) total += (double)count[i];
    double want = total / n;
    for (int i = 0; i < n; i++) sum += ((double)count[i] - want) * ((double)count[i] - want) / want;
    return (sum - (n - 1)) / sqrt(2.0 * (n - 1));
}
static int cell(double p, int n) { int i = (int)(p * n); return i < 0 ? 0 : i >= n ? n - 1 : i; }

int main(int argc, char **argv) {
    int64_t n = (int64_t)((argc > 1 ? atof(argv[1]) : 4) * 1e6);
    // the file kat_vectors of Random123
    static const uint64_t known[3][6] = {
        { 0, 0, 0, 0, 0xf167b032c3b480bd, 0xe91f9fee4b7a6fb5 },
        { ~0ull, ~0ull, ~0ull, ~0ull, 0xccdec5c917a874b1, 0x4df53abca26ceb01 },
        { 0x243f6a8885a308d3, 0x13198a2e03707344, 0xa4093822299f31d0, 0x082efa98ec4e6c89, 0xc3aac71561042993, 0x3fe7ae8801aff316 } };
    int ok = 1;
    for (int i = 0; i < 3; i++) {
        const uint64_t *k = known[i];
        __auto_type r = block(k[2], k[3], k[0], k[1]);
        ok &= r.f0 == k[4] && r.f1 == k[5];
    }
    truth("published numbers", ok);

    enum { CELLS = 1000 };
    static int64_t c[CELLS], c2[256 * 256];
#define CLEAR memset(c, 0, sizeof c)
    Rng g = { 1 };
    double lo = 1, hi = 0;
    CLEAR; for (int64_t i = 0; i < n; i++) { double x = f64_Rng(&g); c[cell(x, CELLS)]++; lo = fmin(lo, x); hi = fmax(hi, x); }
    report("f64", uniform(c, CELLS), 4); truth("f64 between 0 and 1", lo >= 0 && hi < 1);
    lo = 1, hi = 0;
    CLEAR; for (int64_t i = 0; i < n; i++) { double x = f32_Rng(&g); c[cell(x, CELLS)]++; lo = fmin(lo, x); hi = fmax(hi, x); }
    report("f32", uniform(c, CELLS), 4); truth("f32 between 0 and 1", lo >= 0 && hi < 1);
    CLEAR; for (int64_t i = 0; i < n; i++) c[cell(0.5 * erfc(-normal_Rng(&g) * M_SQRT1_2), CELLS)]++;
    report("normal", uniform(c, CELLS), 4);
    CLEAR; for (int64_t i = 0; i < n; i++) c[cell(0.5 * erfc(-(double)normal_f32_Rng(&g) * M_SQRT1_2), CELLS)]++;
    report("normal_f32", uniform(c, CELLS), 4);
    CLEAR; for (int64_t i = 0; i < n; i++) c[cell(-expm1(-exponential_Rng(&g)), CELLS)]++;
    report("exponential", uniform(c, CELLS), 4);
    static const int sizes[] = { 2, 3, 7, 100, 999 };
    for (int s = 0; s < 5; s++) {
        CLEAR; ok = 1;
        for (int64_t i = 0; i < n; i++) { int64_t v = range_Rng(&g, (Range){ -5, sizes[s] - 5 }) + 5; ok &= v >= 0 && v < sizes[s]; if (ok) c[v]++; }
        char name[40]; snprintf(name, sizeof name, "range of %d", sizes[s]);
        report(name, uniform(c, sizes[s]), 4); truth("  inside", ok);
    }
    // A range of 3/4 of 2^63 numbers: without the correction the lower half would come twice as often as the rest
    CLEAR; int64_t top = 3ll << 61;
    for (int64_t i = 0; i < n; i++) c[range_Rng(&g, (Range){ 0, top }) / (top / 3 + 1)]++;
    report("range of 3 * 2^61", uniform(c, 3), 4);
    int64_t yes = 0; for (int64_t i = 0; i < n; i++) yes += bool_Rng(&g, 0.3);
    report("bool(0.3)", ((double)yes - 0.3 * (double)n) / sqrt(0.21 * (double)n), 4);

    // pairs of bytes: neighbours in one stream, neighbouring elements, generators made by split
#define PAIRS(name, setup, a, b) \
    memset(c2, 0, sizeof c2); for (int64_t i = 0; i < n; i++) { setup; uint64_t x = a, y = b; c2[(x >> 56) << 8 | y >> 56]++; } \
    report(name, uniform(c2, 256 * 256), 4)
    PAIRS("neighbours, high bytes", , u64_Rng(&g), u64_Rng(&g));
    PAIRS("neighbours, low bytes", , u64_Rng(&g) << 56, u64_Rng(&g) << 56);
    Rng root = { 5 };
    PAIRS("elements i and i + 1", Rng p = at_Rng(root, i); Rng q = at_Rng(root, i + 1), u64_Rng(&p), u64_Rng(&q));
    PAIRS("elements of elements", Rng p = at_Rng(at_Rng(root, i >> 8), i & 255); Rng q = at_Rng(at_Rng(root, i & 255), i >> 8), u64_Rng(&p), u64_Rng(&q));
    PAIRS("a generator and its split", Rng p = { i }; Rng q = split_Rng(&p), u64_Rng(&p), u64_Rng(&q));
    PAIRS("seeds i and i + 1", Rng p = { i }; Rng q = { i + 1 }, u64_Rng(&p), u64_Rng(&q));

    // all orders of five elements, places of 1000 elements, and that nothing is lost
    CLEAR; ok = 1;
    for (int64_t i = 0; i < n / 4; i++) {
        int64_t x[5] = { 0, 1, 2, 3, 4 }; shuffle_Rng_int(&g, (run_int){ x, 5 });
        int rank = 0; for (int a = 0; a < 5; a++) { int less = 0; for (int b = a + 1; b < 5; b++) less += x[b] < x[a]; rank = rank * (5 - a) + less; }
        c[rank]++;
    }
    report("orders of 5 elements", uniform(c, 120), 4);
    static int64_t x[1000]; memset(c2, 0, sizeof c2);
    for (int64_t i = 0; i < n / 1000 + 100; i++) {
        for (int k = 0; k < 1000; k++) x[k] = k;
        shuffle_Rng_int(&g, (run_int){ x, 1000 });
        int64_t sum = 0; for (int k = 0; k < 1000; k++) { sum += x[k] * x[k]; c2[x[k] / 10 * 100 + k / 10]++; }
        ok &= sum == 332833500;
    }
    truth("shuffle keeps the elements", ok);
    report("places of 1000 elements", uniform(c2, 10000), 4);
    static const double w[] = { 0, 1, 2.5, 0, 0.5, -3, 0 };
    double ws[7] = { 0 }, chi = 0;
    for (int64_t i = 0; i < n; i++) { __auto_type at = weighted_Rng_f64(&g, (run_f64){ (double *)w, 7 }); if (at.some) ws[at.v]++; else ok = 0; }
    truth("weighted never gives a weight of 0", ok && ws[0] + ws[3] + ws[5] + ws[6] == 0);
    for (int i = 0; i < 7; i++) if (w[i] > 0) { double e = (double)n * w[i] / 4; chi += (ws[i] - e) * (ws[i] - e) / e; }
    report("weighted", (chi - 2) / 2, 4);

    // the tail of the normal numbers: how many lie outside of 4 and of 5 deviations; the rare paths of the ziggurat
    double out4 = 0, out5 = 0, m = (double)n * 4;
    for (int64_t i = 0; i < n * 4; i++) { double z = fabs(normal_Rng(&g)); out4 += z > 4; out5 += z > 5; }
    double e4 = m * erfc(4 * M_SQRT1_2), e5 = m * erfc(5 * M_SQRT1_2);
    report("normal beyond 4 deviations", (out4 - e4) / sqrt(e4), 4);
    report("normal beyond 5 deviations", (out5 - e5) / sqrt(e5 + 1), 4);
    return bad;
}
