// The SHA-256 routine of the host layer against the one of the system: all lengths around pages
#include <CommonCrypto/CommonDigest.h>
#include <libproc.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <unistd.h>
extern long rt_ext_0100(void *);
static unsigned long cyc(void) { struct rusage_info_v4 u; proc_pid_rusage(getpid(), RUSAGE_INFO_V4, (void *)&u); return u.ri_cycles; }
int main(void) {
    static unsigned char d[1 << 22], out[1 << 20], want[32];
    for (int i = 0; i < sizeof d; i++) d[i] = rand();
    int bad = 0, tests = 0;
    for (int page = 64; page <= 16384; page *= 4)
        for (int k = 0; k < 400; k++) {
            long n = k < 300 ? k : rand() % 70000, off = rand() % 100;
            long v[4] = {(long)(d + off), n, page, (long)out};
            void *hdr[3] = {v, (void *)4, (void *)8};
            memset(out, 0xee, 100000);
            if ((n + page - 1) / page * 32 + 32 > sizeof out) continue;
            long c = rt_ext_0100(hdr);
            if (c != (n + page - 1) / page) { bad++; printf("count %ld\n", c); }
            for (long i = 0; i < c; i++) {
                long m = n - i * page < page ? n - i * page : page;
                CC_SHA256(d + off + i * page, m, want);
                tests++;
                if (memcmp(want, out + 32 * i, 32)) { bad++; if (bad < 5) printf("page %d n %ld i %ld differs\n", page, n, i); }
            }
            if (out[c * 32] != 0xee) { bad++; printf("wrote too much\n"); }
        }
    printf("%d digests, %d bad\n", tests, bad);
    long v[4] = {(long)d, 1 << 22, 4096, (long)out}; void *hdr[3] = {v, (void *)4, (void *)8};
    unsigned long best = ~0ul;
    for (int i = 0; i < 40; i++) { unsigned long a = cyc(); rt_ext_0100(hdr); unsigned long b = cyc(); if (b - a < best) best = b - a; }
    printf("4 MiB: %lu cycles, %.2f per byte\n", best, best / 4194304.0);
    best = ~0ul;
    for (int i = 0; i < 40; i++) { unsigned long a = cyc(); for (int j = 0; j < 1024; j++) CC_SHA256(d + j * 4096, 4096, out); unsigned long b = cyc(); if (b - a < best) best = b - a; }
    printf("CommonCrypto: %lu cycles, %.2f per byte\n", best, best / 4194304.0);
    return bad != 0;
}
