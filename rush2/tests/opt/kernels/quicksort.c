// Quicksort with insertion sort for short pieces, and a binary search
#include "kernel.h"

static KEEP void sort(int64_t *a, int64_t lo, int64_t hi) {
    while (hi - lo > 12) {
        int64_t p = a[lo + (hi - lo) / 2], i = lo, j = hi - 1;
        while (i <= j) {
            while (a[i] < p) i++;
            while (a[j] > p) j--;
            if (i <= j) {
                int64_t t = a[i];
                a[i] = a[j];
                a[j] = t;
                i++;
                j--;
            }
        }
        if (j + 1 - lo < hi - i) {
            sort(a, lo, j + 1);
            lo = i;
        } else {
            sort(a, i, hi);
            hi = j + 1;
        }
    }
    for (int64_t i = lo + 1; i < hi; i++) {
        int64_t x = a[i], j = i;
        while (j > lo && a[j - 1] > x) {
            a[j] = a[j - 1];
            j--;
        }
        a[j] = x;
    }
}

static KEEP int64_t find(const int64_t *a, int64_t n, int64_t x) {
    int64_t lo = 0, hi = n;
    while (lo < hi) {
        int64_t mid = lo + (hi - lo) / 2;
        if (a[mid] < x) lo = mid + 1;
        else hi = mid;
    }
    return lo;
}

int main(void) {
    static int64_t a[500];
    for (int64_t i = 0; i < 500; i++) a[i] = i * 7919 % 10007;
    sort(a, 0, 500);
    int64_t h = 0;
    for (int64_t i = 0; i < 500; i++) h = join(h, 31, a[i]);
    rt_test_print(h);
    rt_test_print(find(a, 500, 5000));
    return 0;
}
