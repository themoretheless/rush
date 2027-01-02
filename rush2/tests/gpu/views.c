// Metal has no native double. Preserve all 64 bits, including NaN payloads.
#include "launch.h"

int main(void) {
    if (rt_gpu_open()) { fprintf(stderr, "%s\n", rt_gpu_why()); return 1; }
    void *byte = kernel("bytes_view", HEAD "KERNEL(bytes_view) { uint i=g.x+e.rt_x;"
        " ((device uchar *)e.a)[i]=((device const uchar *)e.b)[i]; }\n", SITES, 2);
    void *word = kernel("words_view", HEAD "KERNEL(words_view) { uint i=g.x+e.rt_x;"
        " ((device ulong *)e.a)[i]=((device const ulong *)e.b)[i]; }\n", SITES, 2);
    if (!byte || !word) return 1;
    Region r = {0};
    puts("view,round,bytes,ms");
    for (int kind = 0; kind < 3; kind++) {
        i64 n = 65539, bytes = n * (kind ? 8 : 1);
        unsigned char *a = grab(&r, bytes + 32), *b = grab(&r, bytes + 32);
        Env e = { (u32 *)(a + 16), (u32 *)(b + 16), n, 0, 0 };
        for (int j = 0; j <= 5; j++) {
            memset(a, 0x55, bytes + 32);
            for (i64 i = 0; i < bytes; i++) b[i + 16] = (unsigned char)(i * 17 + j);
            if (kind == 2) {
                u64 bits[] = {0x8000000000000000ULL, 0x7ff8000000000042ULL, 1};
                memcpy(b + 16, bits, sizeof bits);
            }
            double t = now();
            launch(kind ? word : byte, &e, bytes, 4, bytes, n, 1, 1);
            rt_gpu_wait();
            double ms = now() - t;
            CHECK(!memcmp(a + 16, b + 16, bytes), "view %d, round %d", kind, j);
            for (int i = 0; i < 16; i++)
                CHECK(a[i] == 0x55 && a[bytes + 16 + i] == 0x55, "overrun %d", i);
            if (j) printf("%s,%d,%lld,%.6f\n", kind == 0 ? "u8" : kind == 1 ? "i64" : "f64", j, bytes, ms);
        }
    }
    rt_gpu_leave();
    rt_region_free(&r);
    return bad != 0;
}
