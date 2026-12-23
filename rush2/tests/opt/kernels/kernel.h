// Common to the kernels: what they print with, and functions that stay functions so that their code can be read
#include <stdint.h>

#define KEEP __attribute__((noinline))

void rt_test_print(int64_t x);
void rt_test_print_f64(double x);
void *rt_test_alloc(int64_t bytes);

// One number for many; it may wrap around
static inline int64_t join(int64_t h, int64_t factor, int64_t x) { return (int64_t)((uint64_t)h * (uint64_t)factor + (uint64_t)x); }
