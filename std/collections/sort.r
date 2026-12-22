
// ===========================================================================
// Iterative Heapsort & Binary Search for i64_buf / f64_buf (#263)
// ===========================================================================

fn _i64_sift_down(mut a: i64_buf, start: int, end: int) -> int {
    mut root = start
    while root * 2 + 1 <= end {
        let child = root * 2 + 1
        mut swap_i = root
        if a[swap_i] < a[child] { swap_i = child }
        if child + 1 <= end && a[swap_i] < a[child + 1] { swap_i = child + 1 }
        if swap_i == root { return 0 }
        let tmp = a[root]
        a[root] = a[swap_i]
        a[swap_i] = tmp
        root = swap_i
    }
    return 0
}

/// Sorts `a[0..n]` ascending using iterative O(N log N) O(1)-space heapsort.
pub fn i64_sort(mut a: i64_buf, n0: int) -> int {
    mut n = n0
    if n > len(a) { n = len(a) }
    if n <= 1 { return 0 }
    mut start = (n - 2) / 2
    while start >= 0 {
        _i64_sift_down(a, start, n - 1)
        start -= 1
    }
    mut end = n - 1
    while end > 0 {
        let tmp = a[end]
        a[end] = a[0]
        a[0] = tmp
        end -= 1
        _i64_sift_down(a, 0, end)
    }
    return 0
}

/// Returns `1` if `a[0..n]` is sorted in non-decreasing order.
pub fn i64_is_sorted(a: i64_buf, n0: int) -> int {
    mut n = n0
    if n > len(a) { n = len(a) }
    mut i = 1
    while i < n {
        if a[i] < a[i - 1] { return 0 }
        i += 1
    }
    return 1
}

/// Returns first index `i` in `[0, n]` such that `a[i] >= target`.
pub fn i64_lower_bound(a: i64_buf, n0: int, target: int) -> int {
    mut n = n0
    if n > len(a) { n = len(a) }
    if n <= 0 { return 0 }
    mut lo = 0
    mut hi = n
    while lo < hi {
        let mid = lo + (hi - lo) / 2
        if a[mid] < target { lo = mid + 1 }
        else { hi = mid }
    }
    return lo
}

/// Returns first index `i` in `[0, n]` such that `a[i] > target`.
pub fn i64_upper_bound(a: i64_buf, n0: int, target: int) -> int {
    mut n = n0
    if n > len(a) { n = len(a) }
    if n <= 0 { return 0 }
    mut lo = 0
    mut hi = n
    while lo < hi {
        let mid = lo + (hi - lo) / 2
        if a[mid] <= target { lo = mid + 1 }
        else { hi = mid }
    }
    return lo
}

/// Returns an index where `a[i] == target`, or `-1` if absent (requires sorted `a`).
pub fn i64_binary_search(a: i64_buf, n0: int, target: int) -> int {
    mut n = n0
    if n > len(a) { n = len(a) }
    let i = i64_lower_bound(a, n, target)
    if i < n && a[i] == target { return i }
    return -1
}

/// Deduplicates a sorted `i64_buf` slice in place, returning the new length.
pub fn i64_dedup_sorted(mut a: i64_buf, n0: int) -> int {
    mut n = n0
    if n > len(a) { n = len(a) }
    if n <= 1 { if n < 0 { return 0 }; return n }
    mut w = 1
    mut r = 1
    while r < n {
        if a[r] != a[w - 1] {
            a[w] = a[r]
            w += 1
        }
        r += 1
    }
    return w
}

fn _f64_sift_down(mut a: f64_buf, start: int, end: int) -> int {
    mut root = start
    while root * 2 + 1 <= end {
        let child = root * 2 + 1
        mut swap_i = root
        if a[swap_i] < a[child] { swap_i = child }
        if child + 1 <= end && a[swap_i] < a[child + 1] { swap_i = child + 1 }
        if swap_i == root { return 0 }
        let tmp = a[root]
        a[root] = a[swap_i]
        a[swap_i] = tmp
        root = swap_i
    }
    return 0
}

/// Sorts `a[0..n]` ascending using iterative O(N log N) O(1)-space heapsort.
pub fn f64_sort(mut a: f64_buf, n0: int) -> int {
    mut n = n0
    if n > len(a) { n = len(a) }
    if n <= 1 { return 0 }
    mut start = (n - 2) / 2
    while start >= 0 {
        _f64_sift_down(a, start, n - 1)
        start -= 1
    }
    mut end = n - 1
    while end > 0 {
        let tmp = a[end]
        a[end] = a[0]
        a[0] = tmp
        end -= 1
        _f64_sift_down(a, 0, end)
    }
    return 0
}

/// Returns `1` if `a[0..n]` is sorted in non-decreasing order.
pub fn f64_is_sorted(a: f64_buf, n0: int) -> int {
    mut n = n0
    if n > len(a) { n = len(a) }
    mut i = 1
    while i < n {
        if a[i] < a[i - 1] { return 0 }
        i += 1
    }
    return 1
}

/// Returns an index where `a[i] == target`, or `-1` if absent (requires sorted `a`).
pub fn f64_binary_search(a: f64_buf, n0: int, target: float) -> int {
    mut n = n0
    if n > len(a) { n = len(a) }
    if n <= 0 { return -1 }
    mut lo = 0
    mut hi = n
    while lo < hi {
        let mid = lo + (hi - lo) / 2
        if a[mid] < target { lo = mid + 1 }
        else { hi = mid }
    }
    if lo < n && a[lo] == target { return lo }
    return -1
}
