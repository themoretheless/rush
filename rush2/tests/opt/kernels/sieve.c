// Primes below a limit
#include "kernel.h"

static KEEP int64_t primes(uint8_t *mark, int64_t n) {
    for (int64_t i = 0; i < n; i++) mark[i] = 1;
    mark[0] = 0;
    mark[1] = 0;
    for (int64_t i = 2; i * i < n; i++)
        if (mark[i])
            for (int64_t j = i * i; j < n; j += i) mark[j] = 0;
    int64_t c = 0;
    for (int64_t i = 0; i < n; i++) c += mark[i];
    return c;
}

int main(void) {
    static uint8_t mark[5000];
    rt_test_print(primes(mark, 5000));
    return 0;
}
