// Functions that call themselves
#include "kernel.h"

static KEEP int64_t fib(int64_t n) { return n < 2 ? n : fib(n - 1) + fib(n - 2); }

static KEEP int64_t ackermann(int64_t m, int64_t n) {
    if (m == 0) return n + 1;
    if (n == 0) return ackermann(m - 1, 1);
    return ackermann(m - 1, ackermann(m, n - 1));
}

static KEEP int64_t gcd(int64_t a, int64_t b) { return b == 0 ? a : gcd(b, a % b); }

static KEEP int64_t power(int64_t x, int64_t n, int64_t m) {
    if (n == 0) return 1;
    int64_t h = power(x, n / 2, m);
    h = h * h % m;
    return n % 2 ? h * x % m : h;
}

int main(void) {
    rt_test_print(fib(18));
    rt_test_print(ackermann(2, 9));
    rt_test_print(gcd(1071 * 13, 462 * 13));
    rt_test_print(power(3, 1000, 1000003));
    return 0;
}
