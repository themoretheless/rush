
/// # Open-Addressed Hash Set (`Set<T>`)
///
/// Linear-probing hash set storing unique elements of type `T`.
///
/// ## Fields
/// - `states: u8_buf` — slot state tags (`0` empty, `1` occupied, `2` tombstone)
/// - `keys: T[]` — element slot array
/// - `len: int` — number of live elements
/// - `used: int` — occupied plus tombstone slots
/// - `cap: int` — power-of-two table capacity
/// - `zero: T` — sentinel default value
struct Set<T> {
    states: u8_buf,
    keys: T[],
    len: int,
    used: int,
    cap: int,
    zero: T
}

/// # Create Hash Set
///
/// Creates an empty `Set<T>` with initial capacity `8`.
///
/// ## Params
/// - `zero: T` — sentinel default value
///
/// ## Returns
/// - `Set<T>` — newly allocated empty hash set
pub fn set_new<T>(mut zero: T) -> Set<T> {
    mut ks = array(8, zero)
    mut z = ks[0]
    return Set<T> {
        states: u8_buf(8),
        keys: ks,
        len: 0,
        used: 0,
        cap: 8,
        zero: z
    }
}

/// Creates an empty `Set<T>` with power-of-two capacity at least `cap0` (minimum 8).
pub fn set_with_cap<T>(cap0: int, mut zero: T) -> Set<T> {
    mut cap = 8
    while cap < cap0 {
        if cap > 536870912 { break }
        cap = cap * 2
    }
    mut st = u8_buf(cap)
    mut ks = array(cap, zero)
    if len(st) != cap || len(ks) != cap {
        cap = 8
        st = u8_buf(cap)
        ks = array(cap, zero)
    }
    mut z = ks[0]
    return Set<T> {
        states: st,
        keys: ks,
        len: 0,
        used: 0,
        cap: cap,
        zero: z
    }
}

/// Hash set methods on `Set<T>`.
impl<T> Set<T> {
    /// Returns the number of elements in `self`.
    ///
    /// ## Params
    /// - `self: Set<T>` — target set
    ///
    /// ## Returns
    /// - `int` — unique element count
    fn len(self) -> int { return self.len }

    /// Checks whether the set contains zero elements.
    ///
    /// ## Params
    /// - `self: Set<T>` — target set
    ///
    /// ## Returns
    /// - `int` — `1` if empty, `0` otherwise
    fn is_empty(self) -> int {
        if self.len == 0 { return 1 }
        return 0
    }

    /// Rehashes all live elements into a fresh table of capacity `new_cap` (clamped to `>= 8`).
    ///
    /// ## Params
    /// - `self: Set<T>` — mutable target set
    /// - `new_cap: int` — target power-of-two capacity
    ///
    /// ## Returns
    /// - `int` — resulting table capacity
    fn rehash(mut self, new_cap: int) -> int {
        mut min_cap = 8
        if self.len > 0 && self.len <= 2305843009213693952 {
            let twice = self.len * 2
            if twice > min_cap { min_cap = twice }
        }
        mut want = new_cap
        if want < min_cap { want = min_cap }
        mut nc = 8
        while nc < want && nc < 2305843009213693952 { nc = nc * 2 }
        mut ns = u8_buf(nc)
        mut nk = array(nc, self.zero)
        if len(ns) != nc || len(nk) != nc { return self.cap }
        let mask = nc - 1
        mut i = 0
        while i < self.cap {
            if self.states[i] >= 128 {
                mut k = self.keys[i]
                let tag = self.states[i]
                mut idx = hash(k) & mask
                mut step = 0
                while ns[idx] >= 128 {
                    step += 1
                    idx = (idx + step) & mask
                }
                ns[idx] = tag
                nk[idx] = k
            }
            i += 1
        }
        self.states = ns
        self.keys = nk
        self.used = self.len
        self.cap = nc
        return nc
    }

    /// Inserts `key` into `self`, resizing at 70% load.
    ///
    /// ## Params
    /// - `self: Set<T>` — mutable target set
    /// - `key: T` — element to insert
    ///
    /// ## Returns
    /// - `int` — `1` if added, `0` if already present, `-1` when memory runs out
    fn insert(mut self, mut key: T) -> int {
        if (self.used + 1) * 10 >= self.cap * 7 {
            if self.len * 2 < self.cap {
                self.rehash(self.cap)
            } else {
                self.rehash(self.cap * 2)
            }
            if self.used + 1 >= self.cap { return -1 }
        }
        let mask = self.cap - 1
        let h = hash(key)
        let tag = 128 + ((h >> 7) & 127)
        mut idx = h & mask
        mut step = 0
        mut first_tomb = -1
        while 1 {
            let st = self.states[idx]
            if st == 0 {
                mut dst = idx
                if first_tomb >= 0 { dst = first_tomb }
                if self.states[dst] == 0 { self.used += 1 }
                self.states[dst] = tag
                self.keys[dst] = key
                self.len += 1
                return 1
            }
            if st >= 128 {
                if st == tag && eq(self.keys[idx], key) { return 0 }
            } else {
                if first_tomb < 0 { first_tomb = idx }
            }
            step += 1
            idx = (idx + step) & mask
        }
        return 0
    }

    /// Checks whether `key` exists in `self`.
    ///
    /// ## Params
    /// - `self: Set<T>` — target set
    /// - `key: T` — element to probe
    ///
    /// ## Returns
    /// - `int` — `1` if present, `0` if absent
    fn contains(self, key: T) -> int {
        let mask = self.cap - 1
        let h = hash(key)
        let tag = 128 + ((h >> 7) & 127)
        mut idx = h & mask
        mut step = 0
        while step < self.cap {
            let st = self.states[idx]
            if st == 0 { return 0 }
            if st == tag && eq(self.keys[idx], key) { return 1 }
            step += 1
            idx = (idx + step) & mask
        }
        return 0
    }

    /// Removes `key` from `self` by marking its slot as a tombstone.
    ///
    /// ## Params
    /// - `self: Set<T>` — mutable target set
    /// - `key: T` — element to remove
    ///
    /// ## Returns
    /// - `int` — `1` if removed, `0` if absent
    fn remove(mut self, key: T) -> int {
        let mask = self.cap - 1
        let h = hash(key)
        let tag = 128 + ((h >> 7) & 127)
        mut idx = h & mask
        mut step = 0
        while step < self.cap {
            let st = self.states[idx]
            if st == 0 { return 0 }
            if st == tag && eq(self.keys[idx], key) {
                self.states[idx] = 2
                self.keys[idx] = self.zero
                self.len -= 1
                return 1
            }
            step += 1
            idx = (idx + step) & mask
        }
        return 0
    }

    /// Clears all elements and tombstones while preserving table capacity.
    ///
    /// ## Params
    /// - `self: Set<T>` — mutable target set
    ///
    /// ## Returns
    /// - `int` — `0`
    fn clear(mut self) -> int {
        buf_fill(self.states, 0)
        self.len = 0
        self.used = 0
        return 0
    }

    /// Collects all elements of `self` into a newly allocated array.
    ///
    /// ## Params
    /// - `self: Set<T>` — target set
    ///
    /// ## Returns
    /// - `T[]` — array of `self.len` unique elements in slot order
    fn values(self) -> T[] {
        mut out = array(self.len, self.zero)
        mut oi = 0
        mut i = 0
        while i < self.cap {
            if self.states[i] >= 128 {
                out[oi] = self.keys[i]
                oi += 1
            }
            i += 1
        }
        return out
    }

    /// Creates an iterator over all unique elements stored in `self`.
    ///
    /// ## Params
    /// - `self: Set<T>` — target set
    ///
    /// ## Returns
    /// - `SetIter<T>` — iterator positioned at the first occupied slot
    fn iter(self) -> SetIter<T> {
        mut i = 0
        while i < self.cap && self.states[i] < 128 { i += 1 }
        mut d = array(1, self.zero)
        mut z = d[0]
        return SetIter<T> {
            states: self.states,
            keys: self.keys,
            idx: i,
            cap: self.cap,
            zero: z
        }
    }
}
