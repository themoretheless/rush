// Game of life on a torus, a heap
#include "kernel.h"

enum { W = 16, H = 16 };

static KEEP void step(uint8_t *to, const uint8_t *from) {
    for (int64_t y = 0; y < H; y++)
        for (int64_t x = 0; x < W; x++) {
            int n = 0;
            for (int64_t dy = -1; dy <= 1; dy++)
                for (int64_t dx = -1; dx <= 1; dx++)
                    if (dx != 0 || dy != 0) n += from[((y + dy + H) % H) * W + (x + dx + W) % W];
            to[y * W + x] = n == 3 || (n == 2 && from[y * W + x]);
        }
}

static KEEP void sift(int64_t *h, int64_t n, int64_t i) {
    int64_t x = h[i];
    for (;;) {
        int64_t c = 2 * i + 1;
        if (c >= n) break;
        if (c + 1 < n && h[c + 1] > h[c]) c++;
        if (h[c] <= x) break;
        h[i] = h[c];
        i = c;
    }
    h[i] = x;
}

static KEEP void heapsort(int64_t *h, int64_t n) {
    for (int64_t i = n / 2 - 1; i >= 0; i--) sift(h, n, i);
    for (int64_t m = n - 1; m > 0; m--) {
        int64_t t = h[0];
        h[0] = h[m];
        h[m] = t;
        sift(h, m, 0);
    }
}

int main(void) {
    static uint8_t a[W * H], b[W * H];
    static int64_t h[100];
    for (int64_t i = 0; i < W * H; i++) a[i] = i * 7919 % 13 < 4;
    for (int i = 0; i < 2; i++) {
        step(b, a);
        step(a, b);
    }
    int64_t s = 0;
    for (int64_t i = 0; i < W * H; i++) s = join(s, 3, a[i]);
    rt_test_print(s);
    for (int64_t i = 0; i < 100; i++) h[i] = i * 7919 % 1009;
    heapsort(h, 100);
    s = 0;
    for (int64_t i = 0; i < 100; i++) s = join(s, 31, h[i]);
    rt_test_print(s);
    return 0;
}
