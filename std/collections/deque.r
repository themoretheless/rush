
/// # Double-Ended Ring Queue (`Deque<T>`)
///
/// Growable double-ended queue backed by a circular `T[]` ring buffer.
///
/// ## Fields
/// - `data: T[]` — backing circular element buffer
/// - `head: int` — zero-based ring index of the front element
/// - `len: int` — current element count
/// - `cap: int` — allocated ring buffer capacity
/// - `zero: T` — sentinel default element
struct Deque<T> { data: T[], head: int, len: int, cap: int, zero: T }

/// # Create Double-Ended Queue
///
/// Creates an empty `Deque<T>` with initial capacity `8`.
///
/// ## Params
/// - `zero: T` — sentinel default element
///
/// ## Returns
/// - `Deque<T>` — newly allocated empty deque
pub fn deque_new<T>(mut zero: T) -> Deque<T> {
    mut d = array(8, zero)
    mut z = d[0]
    return Deque<T> { data: d, head: 0, len: 0, cap: 8, zero: z }
}

/// Double-ended queue methods on `Deque<T>`.
impl<T> Deque<T> {
    /// Returns the number of elements stored in `self`.
    ///
    /// ## Params
    /// - `self: Deque<T>` — target deque
    ///
    /// ## Returns
    /// - `int` — element count
    fn len(self) -> int { return self.len }

    /// Checks whether the deque contains zero elements.
    ///
    /// ## Params
    /// - `self: Deque<T>` — target deque
    ///
    /// ## Returns
    /// - `int` — `1` if empty, `0` otherwise
    fn is_empty(self) -> int {
        if self.len == 0 { return 1 }
        return 0
    }

    /// Doubles ring capacity while linearizing active elements from index `0`.
    ///
    /// ## Params
    /// - `self: Deque<T>` — mutable target deque
    ///
    /// ## Returns
    /// - `int` — new capacity
    fn grow(mut self) -> int {
        mut nc = self.cap * 2
        if nc < 8 { nc = 8 }
        mut nd = array(nc, self.zero)
        if len(nd) != nc { return self.cap }
        if self.len > 0 {
            let first = self.cap - self.head
            if first >= self.len {
                array_copy(nd, 0, self.data, self.head, self.len)
            } else {
                array_copy(nd, 0, self.data, self.head, first)
                array_copy(nd, first, self.data, 0, self.len - first)
            }
        }
        self.data = nd
        self.head = 0
        self.cap = nc
        return nc
    }

    /// Appends `val` to the back of `self`.
    ///
    /// ## Params
    /// - `self: Deque<T>` — mutable target deque
    /// - `val: T` — value to append
    ///
    /// ## Returns
    /// - `int` — updated length of `self`
    fn push_back(mut self, mut val: T) -> int {
        if self.len >= self.cap {
            self.grow()
            if self.len >= self.cap { return self.len }
        }
        let tail = (self.head + self.len) & (self.cap - 1)
        self.data[tail] = val
        self.len += 1
        return self.len
    }

    /// Prepends `val` to the front of `self`.
    ///
    /// ## Params
    /// - `self: Deque<T>` — mutable target deque
    /// - `val: T` — value to prepend
    ///
    /// ## Returns
    /// - `int` — updated length of `self`
    fn push_front(mut self, mut val: T) -> int {
        if self.len >= self.cap {
            self.grow()
            if self.len >= self.cap { return self.len }
        }
        self.head = (self.head - 1) & (self.cap - 1)
        self.data[self.head] = val
        self.len += 1
        return self.len
    }

    /// Removes and returns the back element of `self`.
    ///
    /// ## Params
    /// - `self: Deque<T>` — mutable target deque
    ///
    /// ## Returns
    /// - `T` — removed back element
    ///
    /// ## Errors
    /// - `self.zero` — deque is empty
    fn pop_back(mut self) -> T {
        if self.len == 0 { return self.zero }
        self.len -= 1
        let idx = (self.head + self.len) & (self.cap - 1)
        mut out = self.data[idx]
        self.data[idx] = self.zero
        return out
    }

    /// Removes and returns the front element of `self`.
    ///
    /// ## Params
    /// - `self: Deque<T>` — mutable target deque
    ///
    /// ## Returns
    /// - `T` — removed front element
    ///
    /// ## Errors
    /// - `self.zero` — deque is empty
    fn pop_front(mut self) -> T {
        if self.len == 0 { return self.zero }
        mut out = self.data[self.head]
        self.data[self.head] = self.zero
        self.head = (self.head + 1) & (self.cap - 1)
        self.len -= 1
        return out
    }

    /// Returns the front element without removing it.
    ///
    /// ## Params
    /// - `self: Deque<T>` — target deque
    ///
    /// ## Returns
    /// - `T` — front element (or `self.zero` if empty)
    fn front(self) -> T {
        if self.len == 0 { return self.zero }
        return self.data[self.head]
    }

    /// Returns the back element without removing it.
    ///
    /// ## Params
    /// - `self: Deque<T>` — target deque
    ///
    /// ## Returns
    /// - `T` — back element (or `self.zero` if empty)
    fn back(self) -> T {
        if self.len == 0 { return self.zero }
        let idx = (self.head + self.len - 1) & (self.cap - 1)
        return self.data[idx]
    }

    /// Removes all elements from `self` while preserving allocated capacity.
    ///
    /// ## Params
    /// - `self: Deque<T>` — mutable target deque
    ///
    /// ## Returns
    /// - `int` — `0`
    fn clear(mut self) -> int {
        self.head = 0
        self.len = 0
        return 0
    }

    /// Creates a forward iterator from front to back of `self`.
    ///
    /// ## Params
    /// - `self: Deque<T>` — target deque
    ///
    /// ## Returns
    /// - `DequeIter<T>` — forward ring iterator
    fn iter(self) -> DequeIter<T> {
        mut d = array(1, self.zero)
        mut z = d[0]
        return DequeIter<T> {
            data: self.data,
            head: self.head,
            pos: 0,
            len: self.len,
            cap: self.cap,
            zero: z
        }
    }
}

/// # Deque Iterator (`DequeIter<T>`)
///
/// Forward cursor iterating a `Deque<T>` from front to back.
///
/// ## Fields
/// - `data: readonly T[]` — ring buffer storage
/// - `head: int` — starting ring offset
/// - `pos: int` — offset relative to `head`
/// - `len: int` — total element count
/// - `cap: int` — ring buffer capacity
/// - `zero: T` — sentinel default
struct DequeIter<T> { data: readonly T[], head: int, pos: int, len: int, cap: int, zero: T }

/// Forward iterator methods on `DequeIter<T>`.
impl<T> DequeIter<T> {
    /// Returns `1` if more elements remain in `self`.
    ///
    /// ## Params
    /// - `self: DequeIter<T>` — target iterator
    ///
    /// ## Returns
    /// - `int` — `1` if not exhausted, `0` otherwise
    fn has_next(self) -> int {
        if self.pos < self.len { return 1 }
        return 0
    }

    /// Advances the cursor and returns the next element.
    ///
    /// ## Params
    /// - `self: DequeIter<T>` — mutable target iterator
    ///
    /// ## Returns
    /// - `T` — next element (or `self.zero` when exhausted)
    fn next(mut self) -> T {
        if self.pos >= self.len { return self.zero }
        let idx = (self.head + self.pos) & (self.cap - 1)
        mut out = self.data[idx]
        self.pos += 1
        return out
    }
}
