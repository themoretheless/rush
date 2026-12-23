// Counting, running sums, small loops with several arrays, integer square root, dates
#include "kernel.h"

static KEEP void histogram(int64_t *count, const uint8_t *s, int64_t n) {
    for (int64_t i = 0; i < 256; i++) count[i] = 0;
    for (int64_t i = 0; i < n; i++) count[s[i]]++;
}

static KEEP void running(int64_t *a, int64_t n) {
    for (int64_t i = 1; i < n; i++) a[i] += a[i - 1];
}

static KEEP int64_t root(int64_t x) {
    int64_t r = 0, bit = (int64_t)1 << 30;
    while (bit > x) bit >>= 2;
    while (bit != 0) {
        if (x >= r + bit) {
            x -= r + bit;
            r = (r >> 1) + bit;
        } else {
            r >>= 1;
        }
        bit >>= 2;
    }
    return r;
}

static KEEP int64_t days(int64_t y, int64_t m, int64_t d) {
    y -= m <= 2;
    int64_t era = (y >= 0 ? y : y - 399) / 400;
    int64_t yoe = y - era * 400;
    int64_t doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1;
    int64_t doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    return era * 146097 + doe - 719468;
}

static KEEP int64_t digits(uint8_t *to, int64_t x) {
    uint8_t t[24];
    int64_t n = 0, k = 0;
    uint64_t u = x < 0 ? -(uint64_t)x : (uint64_t)x;
    do {
        t[n++] = (uint8_t)('0' + u % 10);
        u /= 10;
    } while (u);
    if (x < 0) to[k++] = '-';
    while (n > 0) to[k++] = t[--n];
    return k;
}

int main(void) {
    static uint8_t s[300];
    static int64_t count[256];
    for (int64_t i = 0; i < 300; i++) s[i] = (uint8_t)(i * i % 97);
    histogram(count, s, 300);
    running(count, 256);
    int64_t h = 0;
    for (int64_t i = 0; i < 256; i++) h = join(h, 7, count[i]);
    rt_test_print(h);
    rt_test_print(root(123456789));
    rt_test_print(days(2026, 12, 22));
    rt_test_print(days(1969, 1, 31));
    int64_t n = digits(s, -9007199254740993);
    h = n;
    for (int64_t i = 0; i < n; i++) h = join(h, 131, s[i]);
    rt_test_print(h);
    return 0;
}
