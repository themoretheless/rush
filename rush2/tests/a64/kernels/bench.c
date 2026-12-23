// Runs the kernels and counts cycles and instructions of this process: bench [NAME]
// Prints: name, cycles and instructions of the fastest of several runs, a number made from the results
#include "kernels.h"
#include <libproc.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

int64_t helper(int64_t x, int64_t i) { return x + (i & 3); }

static uint64_t seed = 88172645463325252ull;
static uint64_t next(void) {
    seed ^= seed << 13;
    seed ^= seed >> 7;
    seed ^= seed << 17;
    return seed;
}

enum { N = 4096, SMALL = 1000 };
static int64_t ints[N + 1], keys[N], sorted[N], work[N];
static int32_t halves[N];
static double fa[N], fb[N], fc[N];
static float ga[N], gb[N];
static uint8_t bytes[65536], mark[100000];
static uint32_t counts[256], table[256];
static Slot slots[8192];
static uint64_t probes[N], wide[N + 1];
static Node nodes[N];
static Body bodies[5];
static Sphere spheres[256];
static char text[65536], digits[N * 24];
static int64_t text_n, words_n, utf8_n;
static uint8_t words[65536], utf8[65536];
static double frames[12 * 512];

static uint64_t bits(double x) { uint64_t b; memcpy(&b, &x, 8); return b; }

static void prepare(void) {
    for (int i = 0; i < N; i++) {
        ints[i] = (int64_t)(next() % 2001) - 1000;
        halves[i] = (int32_t)next() >> 4;
        fa[i] = (double)(next() % 1000) / 7.0;
        fb[i] = (double)(next() % 1000) / 9.0;
        ga[i] = (float)fa[i];
        gb[i] = (float)fb[i];
        sorted[i] = i * 3;
        keys[i] = (int64_t)(next() % (3 * N));
        wide[i] = next() >> (next() % 60);
        nodes[i].next = 0;
        nodes[i].value = i;
    }
    for (int i = 0; i < 65536; i++) bytes[i] = (uint8_t)next();
    // The list goes through the nodes in an order that stays in the first cache
    for (int i = 0; i < N; i++) nodes[i].next = i + 1 < N ? &nodes[(i * 5 + 5) % N] : 0;
    int n = 0, at = 0;
    while (n < N - 1) { at = (int)(nodes[at].next - nodes); n++; if (nodes[at].next == 0) break; }
    for (int i = 0; i < 256; i++) {
        uint32_t c = (uint32_t)i;
        for (int k = 0; k < 8; k++) c = c & 1 ? c >> 1 ^ 0xEDB88320u : c >> 1;
        table[i] = c;
        spheres[i] = (Sphere){(double)(next() % 200) / 10 - 10, (double)(next() % 200) / 10 - 10, (double)(next() % 200) / 5 + 5, 0.5};
    }
    for (int i = 0; i < 5000; i++) {
        uint64_t k = next() | 1, h = (k * 0x9E3779B97F4A7C15ull) >> 20 & 8191;
        if (i < N) probes[i] = i % 3 == 0 ? next() | 1 : k;
        while (slots[h].key) h = (h + 1) & 8191;
        slots[h] = (Slot){k, i};
    }
    while (text_n < 60000) text_n += sprintf(text + text_n, "%s%lld ", next() % 4 ? "" : " ", (long long)(int64_t)next() >> (next() % 60));
    while (words_n < 60000) {
        int l = 1 + (int)(next() % 9);
        for (int k = 0; k < l; k++) words[words_n++] = (uint8_t)('a' + next() % 26);
        words[words_n++] = next() % 8 ? ' ' : '\n';
    }
    while (utf8_n < 60000) {
        uint32_t c = next() % 4 ? (uint32_t)(next() % 0x80) : next() % 3 ? (uint32_t)(0x80 + next() % 0x700) : (uint32_t)(0x800 + next() % 0x5000);
        if (c < 0x80) utf8[utf8_n++] = (uint8_t)c;
        else if (c < 0x800) { utf8[utf8_n++] = (uint8_t)(0xC0 | c >> 6); utf8[utf8_n++] = (uint8_t)(0x80 | (c & 63)); }
        else { utf8[utf8_n++] = (uint8_t)(0xE0 | c >> 12); utf8[utf8_n++] = (uint8_t)(0x80 | (c >> 6 & 63)); utf8[utf8_n++] = (uint8_t)(0x80 | (c & 63)); }
    }
    for (int i = 0; i < 12 * 512; i++) frames[i] = (i % 12) % 5 == 0 ? 1.0 : (double)(next() % 100) / 100000;
    bodies[0] = (Body){0, 0, 0, 0, 0, 0, 39.47};
    for (int i = 1; i < 5; i++) bodies[i] = (Body){4.0 + 5 * i, -1.1 * i, 0.3 * i, 0.6 / i, 2.8 / i, 0.02 * i, 0.03 / i};
}

// ---- one run of each ------------------------------------------------------------------------------
#define RUN(name) static uint64_t run_##name(void)
#define TIMES(n) for (int64_t round = 0; round < (n); round++)

RUN(sum) { uint64_t s = 0; TIMES(2000) s += (uint64_t)k_sum(ints, N); return s; }
RUN(sum32) { uint64_t s = 0; TIMES(2000) s += (uint64_t)k_sum32(halves, N); return s; }
RUN(fsum) { double s = 0; TIMES(500) s += k_fsum(fa, N); return bits(s); }
RUN(dot) { double s = 0; TIMES(500) s += k_dot(fa, fb, N); return bits(s); }
RUN(dotf) { double s = 0; TIMES(500) s += (double)k_dotf(ga, gb, N); return bits(s); }
RUN(saxpy) { memset(fc, 0, sizeof fc); TIMES(2000) k_saxpy(fc, fa, 1.000001, N); return bits(fc[77]); }
RUN(prefix) { memcpy(work, ints, sizeof work); TIMES(1000) k_prefix(work, N); return (uint64_t)work[N - 1]; }
RUN(histogram) { TIMES(100) k_histogram(counts, bytes, 65536); return counts[65]; }
RUN(fib) { return (uint64_t)k_fib(32); }
RUN(gcd) { uint64_t s = 0; TIMES(40) for (int i = 0; i + 1 < N; i++) s += k_gcd(probes[i], probes[i + 1]); return s; }
RUN(collatz) { return (uint64_t)k_collatz(60000); }
RUN(sieve) { uint64_t s = 0; TIMES(30) s += (uint64_t)k_sieve(mark, 100000); return s; }
RUN(queens) { uint64_t s = 0; TIMES(100) s += (uint64_t)k_queens(9, 511, 0, 0, 0); return s; }
RUN(mul128) { static uint64_t r[N + 1]; TIMES(1000) k_mul128(r, wide, N, 0x9E3779B97F4A7C15ull + (uint64_t)round); return r[N]; }
RUN(matmul) { memset(fc, 0, sizeof fc); TIMES(60) k_matmul(fc, fa, fb, 48); return bits(fc[99]); }
RUN(search) { uint64_t s = 0; TIMES(100) s += (uint64_t)k_search(sorted, N, keys, N); return s; }
RUN(probe) { uint64_t s = 0; TIMES(300) s += (uint64_t)k_probe(slots, 8191, probes, N); return s; }
RUN(list) { uint64_t s = 0; TIMES(1000) s += (uint64_t)k_list(nodes); return s; }
RUN(fnv) { uint64_t s = 0; TIMES(50) s += k_fnv(bytes, 65536); return s; }
RUN(hash8) { uint64_t s = 0; TIMES(100000) s += k_hash8(bytes + (round & 63), 1 + (round * 7 & 127)); return s; }
RUN(atoi) { uint64_t s = 0; TIMES(100) s += (uint64_t)k_atoi(text, text_n); return s; }
RUN(itoa) { uint64_t s = 0; TIMES(40) s += (uint64_t)k_itoa(digits, wide, N); return s + (uint64_t)digits[1000]; }
RUN(utf8) { uint64_t s = 0; TIMES(100) s += (uint64_t)k_utf8(utf8, utf8_n); return s; }
RUN(crc) { uint64_t s = 0; TIMES(100) s += k_crc(table, bytes, 65536); return s; }
RUN(lines) { uint64_t s = 0; TIMES(100) s += (uint64_t)k_lines(words, words_n); return s; }
RUN(sha) { uint32_t st[8] = {1, 2, 3, 4, 5, 6, 7, 8}; TIMES(20) for (int i = 0; i < 1000; i++) k_sha(st, bytes + 64 * i); return st[0]; }
RUN(insertion) { static int32_t a[200]; uint64_t s = 0; TIMES(300) { memcpy(a, halves + round, sizeof a); k_insertion(a, 200); s += (uint64_t)a[100]; } return s; }
RUN(quick) { uint64_t s = 0; TIMES(50) { memcpy(work, wide, sizeof work); k_quick(work, 0, N - 1); s += (uint64_t)work[1000]; } return s; }
RUN(mandel) { return (uint64_t)k_mandel(160, 100, 200); }
RUN(nbody) { TIMES(100000) k_nbody(bodies, 5, 1e-7); return bits(bodies[1].x); }
RUN(sphere) { uint64_t s = 0; Vec3 from = {0, 0, 0}; TIMES(3000) { Vec3 d = {0.001 * (double)(round % 500) - 0.25, 0.1, 0.96}; double t; s += (uint64_t)k_sphere(spheres, 256, &from, &d, &t) + bits(t); } return s; }
RUN(frames) { double r[12]; uint64_t s = 0; TIMES(1000) { k_frames(r, frames, 512); s += bits(r[3]); } return s; }
RUN(vm) {
    // r0 = counter, r1 = sum, r2 = factor, r3 = helper, r4 = 0
    static const int32_t code[] = {0, 0, 200000, 0, 0, 1, 1, 0, 0, 2, 7, 0, 4, 3, 1, 2, 5, 3, 3, 13, 7, 5, 3, 3, 6, 1, 3, 5, 11, 1, 1, 6, 2, 1, 1, 0, 5, 0, 0, -1, 9, 0, 0, 3, 12, 0, 0, 0};
    int64_t r[8] = {0, 0, 0, 0, 0, 0, 0xFFFFFFFF, 0};
    int64_t n = k_vm(code, r);
    return (uint64_t)(n + r[1]);
}
RUN(live) { uint64_t s = 0; TIMES(300) s += (uint64_t)k_live(ints, N); return s; }

static const struct { const char *name; uint64_t (*run)(void); } all[] = {
#define ROW(name) {#name, run_##name}
    ROW(sum), ROW(sum32), ROW(fsum), ROW(dot), ROW(dotf), ROW(saxpy), ROW(prefix), ROW(histogram), ROW(fib), ROW(gcd), ROW(collatz), ROW(sieve), ROW(queens), ROW(mul128), ROW(matmul),
    ROW(search), ROW(probe), ROW(list), ROW(fnv), ROW(hash8), ROW(atoi), ROW(itoa), ROW(utf8), ROW(crc), ROW(lines), ROW(sha), ROW(insertion), ROW(quick), ROW(mandel), ROW(nbody),
    ROW(sphere), ROW(frames), ROW(vm), ROW(live)};

static void count(uint64_t *cycles, uint64_t *instructions) {
    struct rusage_info_v4 r;
    proc_pid_rusage(getpid(), RUSAGE_INFO_V4, (rusage_info_t *)&r);
    *cycles = r.ri_cycles;
    *instructions = r.ri_instructions;
}

int main(int argc, char **argv) {
    prepare();
    static uint8_t keep[sizeof bodies];
    memcpy(keep, bodies, sizeof bodies);
    for (size_t i = 0; i < sizeof all / sizeof *all; i++) {
        if (argc > 1 && strcmp(argv[1], all[i].name)) continue;
        uint64_t best = ~0ull, least = ~0ull, result = 0;
        for (int k = 0; k < 9; k++) {
            uint64_t c0, i0, c1, i1;
            memcpy(bodies, keep, sizeof bodies);
            memset(counts, 0, sizeof counts);
            count(&c0, &i0);
            result = all[i].run();
            count(&c1, &i1);
            if (c1 - c0 < best) best = c1 - c0;
            if (i1 - i0 < least) least = i1 - i0;
        }
        printf("%s %llu %llu %016llx\n", all[i].name, best, least, result);
    }
    return 0;
}
