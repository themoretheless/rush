
/// # Binary Min-Heap (`Heap<T>`)
///
/// Array-backed binary min-heap for ordered numeric types (`int`, `float`).
///
/// ## Fields
/// - `data: T[]` — heap-ordered element array
/// - `len: int` — active element count
/// - `cap: int` — allocated capacity
/// - `zero: T` — sentinel default
struct Heap<T> { data: T[], len: int, cap: int, zero: T }

/// # Create Min-Heap
///
/// Creates an empty `Heap<T>` with initial capacity `8`.
///
/// ## Params
/// - `zero: T` — sentinel default value
///
/// ## Returns
/// - `Heap<T>` — newly allocated empty min-heap
pub fn heap_new<T>(mut zero: T) -> Heap<T> {
    mut d = array(8, zero)
    mut z = d[0]
    return Heap<T> { data: d, len: 0, cap: 8, zero: z }
}

/// Binary min-heap methods on `Heap<T>`.
impl<T> Heap<T> {
    /// Returns the number of elements in `self`.
    ///
    /// ## Params
    /// - `self: Heap<T>` — target heap
    ///
    /// ## Returns
    /// - `int` — active element count
    fn len(self) -> int { return self.len }

    /// Checks whether the heap contains zero elements.
    ///
    /// ## Params
    /// - `self: Heap<T>` — target heap
    ///
    /// ## Returns
    /// - `int` — `1` if empty, `0` otherwise
    fn is_empty(self) -> int {
        if self.len == 0 { return 1 }
        return 0
    }

    /// Inserts `val` into `self` and restores min-heap ordering.
    ///
    /// ## Params
    /// - `self: Heap<T>` — mutable target heap
    /// - `val: T` — value to insert
    ///
    /// ## Returns
    /// - `int` — new element count
    fn push(mut self, mut val: T) -> int {
        if self.len >= self.cap {
            mut nc = self.cap * 2
            if nc < 8 { nc = 8 }
            mut nd = array(nc, self.zero)
            if len(nd) != nc { return self.len }
            if self.len > 0 { array_copy(nd, 0, self.data, 0, self.len) }
            self.data = nd
            self.cap = nc
        }
        mut i = self.len
        self.data[i] = val
        self.len += 1
        while i > 0 {
            let p = (i - 1) / 2
            if self.data[p] > self.data[i] {
                mut tmp = self.data[p]
                self.data[p] = self.data[i]
                self.data[i] = tmp
                i = p
            } else {
                break
            }
        }
        return self.len
    }

    /// Returns the smallest element without removing it.
    ///
    /// ## Params
    /// - `self: Heap<T>` — target heap
    ///
    /// ## Returns
    /// - `T` — minimum element (or `self.zero` if empty)
    fn peek(self) -> T {
        if self.len == 0 { return self.zero }
        return self.data[0]
    }

    /// Removes and returns the smallest element in `self`.
    ///
    /// ## Params
    /// - `self: Heap<T>` — mutable target heap
    ///
    /// ## Returns
    /// - `T` — minimum element
    ///
    /// ## Errors
    /// - `self.zero` — heap is empty
    fn pop(mut self) -> T {
        if self.len == 0 { return self.zero }
        mut out = self.data[0]
        self.len -= 1
        if self.len == 0 {
            self.data[0] = self.zero
            return out
        }
        self.data[0] = self.data[self.len]
        self.data[self.len] = self.zero
        mut i = 0
        while 1 {
            let l = i * 2 + 1
            if l >= self.len { break }
            mut best = l
            let r = l + 1
            if r < self.len && self.data[r] < self.data[l] { best = r }
            if self.data[best] < self.data[i] {
                mut tmp = self.data[i]
                self.data[i] = self.data[best]
                self.data[best] = tmp
                i = best
            } else {
                break
            }
        }
        return out
    }

    /// Clears all elements from `self` while keeping allocated capacity.
    ///
    /// ## Params
    /// - `self: Heap<T>` — mutable target heap
    ///
    /// ## Returns
    /// - `int` — `0`
    fn clear(mut self) -> int {
        self.len = 0
        return 0
    }
}
