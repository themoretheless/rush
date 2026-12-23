// What programs of the tests print with, for runs on the machine itself
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

void rt_test_print(int64_t x) { printf("%lld\n", (long long)x); }
void rt_test_print_f64(double x) {
    uint64_t bits;
    memcpy(&bits, &x, 8);
    printf("%016llx\n", (unsigned long long)bits);
}
void *rt_test_alloc(int64_t n) { return malloc((size_t)n); }
