// Tables filled row by row: distance of texts, longest common part, coins
#include "kernel.h"

static int64_t least(int64_t a, int64_t b) { return a < b ? a : b; }

static KEEP int64_t distance(const uint8_t *a, int64_t n, const uint8_t *b, int64_t m, int64_t *row) {
    for (int64_t j = 0; j <= m; j++) row[j] = j;
    for (int64_t i = 1; i <= n; i++) {
        int64_t corner = row[0];
        row[0] = i;
        for (int64_t j = 1; j <= m; j++) {
            int64_t up = row[j];
            int64_t cost = a[i - 1] == b[j - 1] ? 0 : 1;
            row[j] = least(least(up + 1, row[j - 1] + 1), corner + cost);
            corner = up;
        }
    }
    return row[m];
}

static KEEP int64_t ways(int64_t *w, int64_t total, const int64_t *coins, int64_t n) {
    for (int64_t i = 0; i <= total; i++) w[i] = 0;
    w[0] = 1;
    for (int64_t c = 0; c < n; c++)
        for (int64_t i = coins[c]; i <= total; i++) w[i] += w[i - coins[c]];
    return w[total];
}

int main(void) {
    static const uint8_t a[] = "the quick brown fox jumps", b[] = "that quack drowns foxes jump";
    static const int64_t coins[] = {1, 2, 5, 10, 20, 50, 100, 200};
    static int64_t row[256];
    rt_test_print(distance(a, sizeof a - 1, b, sizeof b - 1, row));
    rt_test_print(ways(row, 200, coins, 8));
    return 0;
}
