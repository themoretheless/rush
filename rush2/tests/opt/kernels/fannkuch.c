// Permutations and flips of their beginning
#include "kernel.h"

static KEEP int64_t fannkuch(int64_t n, int64_t *sum) {
    int32_t perm[12], first[12], count[12];
    int64_t most = 0, nr = 0, check = 0, r = n;
    for (int64_t i = 0; i < n; i++) first[i] = (int32_t)i;
    for (;;) {
        while (r != 1) {
            count[r - 1] = (int32_t)r;
            r--;
        }
        for (int64_t i = 0; i < n; i++) perm[i] = first[i];
        int64_t flips = 0;
        for (int32_t k = perm[0]; k != 0; k = perm[0]) {
            for (int32_t i = 0, j = k; i < j; i++, j--) {
                int32_t t = perm[i];
                perm[i] = perm[j];
                perm[j] = t;
            }
            flips++;
        }
        if (flips > most) most = flips;
        check += nr % 2 == 0 ? flips : -flips;
        for (;;) {
            if (r == n) {
                *sum = check;
                return most;
            }
            int32_t p0 = first[0];
            for (int64_t i = 0; i < r; i++) first[i] = first[i + 1];
            first[r] = p0;
            if (--count[r] > 0) break;
            r++;
        }
        nr++;
    }
}

int main(void) {
    int64_t sum;
    rt_test_print(fannkuch(6, &sum));
    rt_test_print(sum);
    return 0;
}
