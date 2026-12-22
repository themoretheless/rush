//! Generic standard collections (`Vec<T>`, `Map<K, V>`, `Set<T>`).

/// # Dynamic Array (`Vec<T>`)
///
/// Growable generic dynamic array backed by a `T[]` buffer and default `zero` sentinel.
///
/// ## Fields
/// - `data: T[]` — heap-allocated element buffer
/// - `len: int` — active number of stored elements
/// - `cap: int` — allocated capacity of `data`
/// - `zero: T` — sentinel default returned or written for cleared slots
struct Vec<T> { data: T[], len: int, cap: int, zero: T }

/// # Create Dynamic Array
///
/// Creates an empty `Vec<T>` with initial capacity `4`.
///
/// ## Params
/// - `zero: T` — sentinel default value used for empty slots
///
/// ## Returns
/// - `Vec<T>` — newly allocated empty vector
pub fn vec_new<T>(mut zero: T) -> Vec<T> {
    mut d = array(4, zero)
    mut z = d[0]
    return Vec<T> { data: d, len: 0, cap: 4, zero: z }
}

/// # Create Preallocated Dynamic Array
///
/// Creates an empty `Vec<T>` preallocated for at least `cap` elements.
///
/// ## Params
/// - `cap: int` — minimum initial capacity (clamped to at least `1`)
/// - `zero: T` — sentinel default value used for empty slots
///
/// ## Returns
/// - `Vec<T>` — newly allocated empty vector
pub fn vec_with_cap<T>(cap: int, mut zero: T) -> Vec<T> {
    mut c = cap
    if c < 1 { c = 1 }
    mut d = array(c, zero)
    if len(d) != c { c = len(d) }
    mut z = d[0]
    return Vec<T> { data: d, len: 0, cap: c, zero: z }
}

/// Dynamic array methods on `Vec<T>`.
impl<T> Vec<T> {
    /// Returns the number of stored elements.
    ///
    /// ## Params
    /// - `self: Vec<T>` — target vector
    ///
    /// ## Returns
    /// - `int` — current element count
    fn len(self) -> int { return self.len }

    /// Returns the currently allocated buffer capacity.
    ///
    /// ## Params
    /// - `self: Vec<T>` — target vector
    ///
    /// ## Returns
    /// - `int` — buffer capacity in elements
    fn cap(self) -> int { return self.cap }

    /// Checks whether the vector contains zero elements.
    ///
    /// ## Params
    /// - `self: Vec<T>` — target vector
    ///
    /// ## Returns
    /// - `int` — `1` if empty, `0` otherwise
    fn is_empty(self) -> int {
        if self.len == 0 { return 1 }
        return 0
    }

    /// Ensures capacity for at least `need` elements, growing geometrically when needed.
    ///
    /// ## Params
    /// - `self: Vec<T>` — mutable target vector
    /// - `need: int` — minimum required element capacity
    ///
    /// ## Returns
    /// - `int` — resulting capacity after reservation; unchanged when memory runs out
    fn reserve(mut self, need: int) -> int {
        if need <= self.cap { return self.cap }
        mut nc = self.cap
        if nc < 4 { nc = 4 }
        while nc < need {
            if nc >= 2305843009213693952 { nc = need; break }
            nc = nc * 2
        }
        mut nd = array(nc, self.zero)
        if len(nd) != nc { return self.cap }
        if self.len > 0 { array_copy(nd, 0, self.data, 0, self.len) }
        self.data = nd
        self.cap = nc
        return nc
    }

    /// Appends `val` to the end of `self`, growing capacity if full.
    ///
    /// ## Params
    /// - `self: Vec<T>` — mutable target vector
    /// - `val: T` — value to append
    ///
    /// ## Returns
    /// - `int` — new length of `self`; unchanged when memory runs out
    fn push(mut self, mut val: T) -> int {
        if self.len >= self.cap {
            self.reserve(self.len + 1)
            if self.len >= self.cap { return self.len }
        }
        self.data[self.len] = val
        self.len += 1
        return self.len
    }

    /// Removes and returns the last element of `self`.
    ///
    /// ## Params
    /// - `self: Vec<T>` — mutable target vector
    ///
    /// ## Returns
    /// - `T` — removed tail element
    ///
    /// ## Errors
    /// - `self.zero` — vector is empty
    fn pop(mut self) -> T {
        if self.len == 0 { return self.zero }
        self.len -= 1
        mut out = self.data[self.len]
        self.data[self.len] = self.zero
        return out
    }

    /// Reads the element at index `i` with bounds checking.
    ///
    /// ## Params
    /// - `self: Vec<T>` — target vector
    /// - `i: int` — zero-based element index
    ///
    /// ## Returns
    /// - `T` — element at index `i`
    ///
    /// ## Errors
    /// - `self.zero` — index out of bounds
    fn get(self, i: int) -> T {
        if i < 0 || i >= self.len { return self.zero }
        return self.data[i]
    }

    /// Overwrites the element at valid index `i` with `val`.
    ///
    /// ## Params
    /// - `self: Vec<T>` — mutable target vector
    /// - `i: int` — zero-based element index
    /// - `val: T` — new element value
    ///
    /// ## Returns
    /// - `int` — `1` on success
    ///
    /// ## Errors
    /// - `0` — index out of bounds
    fn set(mut self, i: int, mut val: T) -> int {
        if i < 0 || i >= self.len { return 0 }
        self.data[i] = val
        return 1
    }

    /// Resets the vector length to `0` while keeping allocated capacity.
    ///
    /// ## Params
    /// - `self: Vec<T>` — mutable target vector
    ///
    /// ## Returns
    /// - `int` — `0`
    fn clear(mut self) -> int {
        self.len = 0
        return 0
    }

    /// Index-read operator (`vec[i]`).
    ///
    /// ## Params
    /// - `self: Vec<T>` — target vector
    /// - `i: int` — zero-based element index
    ///
    /// ## Returns
    /// - `T` — element at index `i`
    ///
    /// ## Errors
    /// - `self.zero` — index out of bounds
    fn op_index(self, i: int) -> T {
        if i < 0 || i >= self.len { return self.zero }
        return self.data[i]
    }

    /// Index-write operator (`vec[i] = val`), ignoring out-of-bounds indices.
    ///
    /// ## Params
    /// - `self: Vec<T>` — mutable target vector
    /// - `i: int` — zero-based element index
    /// - `val: T` — value to store
    ///
    /// ## Returns
    /// - `T` — `val`
    fn op_index_set(mut self, i: int, mut val: T) -> T {
        if i >= 0 && i < self.len { self.data[i] = val }
        return val
    }

    /// Creates a forward iterator over elements of `self`.
    ///
    /// ## Params
    /// - `self: Vec<T>` — target vector
    ///
    /// ## Returns
    /// - `VecIter<T>` — iterator positioned at index `0`
    fn iter(self) -> VecIter<T> {
        mut d = array(1, self.zero)
        mut z = d[0]
        return VecIter<T> { data: self.data, idx: 0, len: self.len, zero: z }
    }
}
