// Queens on a board, with bits and with an array
#include "kernel.h"

static KEEP int64_t queens_bits(int64_t all, int64_t cols, int64_t left, int64_t right) {
    if (cols == all) return 1;
    int64_t free = all & ~(cols | left | right), c = 0;
    while (free) {
        int64_t bit = free & -free;
        free ^= bit;
        c += queens_bits(all, cols | bit, (left | bit) << 1, (right | bit) >> 1);
    }
    return c;
}

static KEEP int64_t queens(int64_t *at, int64_t row, int64_t n) {
    if (row == n) return 1;
    int64_t c = 0;
    for (int64_t col = 0; col < n; col++) {
        int ok = 1;
        for (int64_t i = 0; i < row && ok; i++) {
            int64_t d = at[i] - col;
            if (d == 0 || d == row - i || d == i - row) ok = 0;
        }
        if (ok) {
            at[row] = col;
            c += queens(at, row + 1, n);
        }
    }
    return c;
}

int main(void) {
    int64_t at[8];
    rt_test_print(queens_bits(255, 0, 0, 0));
    rt_test_print(queens(at, 0, 6));
    return 0;
}
