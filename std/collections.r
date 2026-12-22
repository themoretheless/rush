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

/// # Open-Addressed Hash Map (`Map<K, V>`)
///
/// Linear-probing hash table mapping keys of type `K` to values of type `V`.
///
/// ## Fields
/// - `states: u8_buf` — slot state tags (`0` empty, `1` occupied, `2` tombstone)
/// - `keys: K[]` — key slot array
/// - `vals: V[]` — value slot array
/// - `len: int` — number of live entries
/// - `used: int` — occupied plus tombstone slots
/// - `cap: int` — power-of-two table capacity
/// - `zero_k: K` — key sentinel default
/// - `zero_v: V` — value sentinel default
struct Map<K, V> {
    states: u8_buf,
    keys: K[],
    vals: V[],
    len: int,
    used: int,
    cap: int,
    zero_k: K,
    zero_v: V
}

/// # Create Hash Map
///
/// Creates an empty `Map<K, V>` with initial capacity `8`.
///
/// ## Params
/// - `zero_k: K` — default sentinel key
/// - `zero_v: V` — default sentinel value
///
/// ## Returns
/// - `Map<K, V>` — newly allocated empty hash map
pub fn map_new<K, V>(mut zero_k: K, mut zero_v: V) -> Map<K, V> {
    mut ks = array(8, zero_k)
    mut zk = ks[0]
    mut vs = array(8, zero_v)
    mut zv = vs[0]
    return Map<K, V> {
        states: u8_buf(8),
        keys: ks,
        vals: vs,
        len: 0,
        used: 0,
        cap: 8,
        zero_k: zk,
        zero_v: zv
    }
}

/// Creates an empty `Map<K, V>` with power-of-two capacity at least `cap0` (minimum 8).
pub fn map_with_cap<K, V>(cap0: int, mut zero_k: K, mut zero_v: V) -> Map<K, V> {
    mut cap = 8
    while cap < cap0 {
        if cap > 536870912 { break }
        cap = cap * 2
    }
    mut st = u8_buf(cap)
    mut ks = array(cap, zero_k)
    mut vs = array(cap, zero_v)
    if len(st) != cap || len(ks) != cap || len(vs) != cap {
        // No room for a table that large: start small and grow while it lasts
        cap = 8
        st = u8_buf(cap)
        ks = array(cap, zero_k)
        vs = array(cap, zero_v)
    }
    mut zk = ks[0]
    mut zv = vs[0]
    return Map<K, V> {
        states: st,
        keys: ks,
        vals: vs,
        len: 0,
        used: 0,
        cap: cap,
        zero_k: zk,
        zero_v: zv
    }
}

/// Hash map methods on `Map<K, V>`.
impl<K, V> Map<K, V> {
    /// Returns the number of live entries in `self`.
    ///
    /// ## Params
    /// - `self: Map<K, V>` — target map
    ///
    /// ## Returns
    /// - `int` — live key-value pair count
    fn len(self) -> int { return self.len }

    /// Checks whether the map has no live entries.
    ///
    /// ## Params
    /// - `self: Map<K, V>` — target map
    ///
    /// ## Returns
    /// - `int` — `1` if empty, `0` otherwise
    fn is_empty(self) -> int {
        if self.len == 0 { return 1 }
        return 0
    }

    /// Rehashes all live entries into a fresh table of capacity `new_cap` (clamped to `>= 8`).
    ///
    /// ## Params
    /// - `self: Map<K, V>` — mutable target map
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
        mut nk = array(nc, self.zero_k)
        mut nv = array(nc, self.zero_v)
        if len(ns) != nc || len(nk) != nc || len(nv) != nc { return self.cap }
        let mask = nc - 1
        mut i = 0
        while i < self.cap {
            if self.states[i] >= 128 {
                mut k = self.keys[i]
                mut val = self.vals[i]
                let tag = self.states[i]
                mut idx = hash(k) & mask
                mut step = 0
                while ns[idx] >= 128 {
                    step += 1
                    idx = (idx + step) & mask
                }
                ns[idx] = tag
                nk[idx] = k
                nv[idx] = val
            }
            i += 1
        }
        self.states = ns
        self.keys = nk
        self.vals = nv
        self.used = self.len
        self.cap = nc
        return nc
    }

    /// Inserts or updates `key -> val`, resizing at 70% load.
    ///
    /// ## Params
    /// - `self: Map<K, V>` — mutable target map
    /// - `key: K` — entry key
    /// - `val: V` — entry value
    ///
    /// ## Returns
    /// - `int` — `1` if `key` was inserted, `0` if existing entry was overwritten, `-1` when memory runs out
    fn insert(mut self, mut key: K, mut val: V) -> int {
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
                self.vals[dst] = val
                self.len += 1
                return 1
            }
            if st >= 128 {
                if st == tag && eq(self.keys[idx], key) {
                    self.vals[idx] = val
                    return 0
                }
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
    /// - `self: Map<K, V>` — target map
    /// - `key: K` — key to probe
    ///
    /// ## Returns
    /// - `int` — `1` if present, `0` if absent
    fn contains(self, key: K) -> int {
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

    /// Looks up `key`, returning `fallback` when absent.
    ///
    /// ## Params
    /// - `self: Map<K, V>` — target map
    /// - `key: K` — key to probe
    /// - `fallback: V` — value returned if `key` is missing
    ///
    /// ## Returns
    /// - `V` — stored value or `fallback`
    fn get_or(self, key: K, mut fallback: V) -> V {
        let mask = self.cap - 1
        let h = hash(key)
        let tag = 128 + ((h >> 7) & 127)
        mut idx = h & mask
        mut step = 0
        while step < self.cap {
            let st = self.states[idx]
            if st == 0 { return fallback }
            if st == tag && eq(self.keys[idx], key) { return self.vals[idx] }
            step += 1
            idx = (idx + step) & mask
        }
        return fallback
    }

    /// Looks up `key`, returning `zero_v` sentinel when absent.
    ///
    /// ## Params
    /// - `self: Map<K, V>` — target map
    /// - `key: K` — key to probe
    ///
    /// ## Returns
    /// - `V` — stored value
    ///
    /// ## Errors
    /// - `self.zero_v` — key not found
    fn get(self, key: K) -> V {
        return self.get_or(key, self.zero_v)
    }

    /// Removes `key` from `self` by marking its slot as a tombstone.
    ///
    /// ## Params
    /// - `self: Map<K, V>` — mutable target map
    /// - `key: K` — key to delete
    ///
    /// ## Returns
    /// - `int` — `1` if removed, `0` if absent
    fn remove(mut self, key: K) -> int {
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
                self.keys[idx] = self.zero_k
                self.vals[idx] = self.zero_v
                self.len -= 1
                return 1
            }
            step += 1
            idx = (idx + step) & mask
        }
        return 0
    }

    /// Clears all entries and tombstones while preserving table capacity.
    ///
    /// ## Params
    /// - `self: Map<K, V>` — mutable target map
    ///
    /// ## Returns
    /// - `int` — `0`
    fn clear(mut self) -> int {
        buf_fill(self.states, 0)
        self.len = 0
        self.used = 0
        return 0
    }

    /// Collects all live keys into a newly allocated array.
    ///
    /// ## Params
    /// - `self: Map<K, V>` — target map
    ///
    /// ## Returns
    /// - `K[]` — array of `self.len` live keys in slot order
    fn keys(self) -> K[] {
        mut out = array(self.len, self.zero_k)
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

    /// Collects all live values into a newly allocated array.
    ///
    /// ## Params
    /// - `self: Map<K, V>` — target map
    ///
    /// ## Returns
    /// - `V[]` — array of `self.len` live values in slot order
    fn values(self) -> V[] {
        mut out = array(self.len, self.zero_v)
        mut oi = 0
        mut i = 0
        while i < self.cap {
            if self.states[i] >= 128 {
                out[oi] = self.vals[i]
                oi += 1
            }
            i += 1
        }
        return out
    }

    /// Index-read operator (`map[key]`).
    ///
    /// ## Params
    /// - `self: Map<K, V>` — target map
    /// - `key: K` — lookup key
    ///
    /// ## Returns
    /// - `V` — stored value
    ///
    /// ## Errors
    /// - `self.zero_v` — key not found
    fn op_index(self, key: K) -> V {
        return self.get(key)
    }

    /// Index-write operator (`map[key] = val`), inserting or updating the entry.
    ///
    /// ## Params
    /// - `self: Map<K, V>` — mutable target map
    /// - `key: K` — entry key
    /// - `val: V` — value to store
    ///
    /// ## Returns
    /// - `V` — `val`
    fn op_index_set(mut self, mut key: K, mut val: V) -> V {
        self.insert(key, val)
        return val
    }

    /// Creates an iterator over live `(key, val)` entries in `self`.
    ///
    /// ## Params
    /// - `self: Map<K, V>` — target map
    ///
    /// ## Returns
    /// - `MapIter<K, V>` — iterator yielding `MapEntry<K, V>` values
    fn iter(self) -> MapIter<K, V> {
        mut i = 0
        while i < self.cap && self.states[i] < 128 { i += 1 }
        mut dk = array(1, self.zero_k)
        mut zk = dk[0]
        mut dv = array(1, self.zero_v)
        mut zv = dv[0]
        return MapIter<K, V> {
            states: self.states,
            keys: self.keys,
            vals: self.vals,
            idx: i,
            cap: self.cap,
            zero_k: zk,
            zero_v: zv
        }
    }
}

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

/// # Iterator Trait (`Iterator`)
///
/// Sequential cursor protocol yielding elements of associated type `Item`.
trait Iterator {
    type Item
    fn has_next(self) -> int
    fn next(mut self) -> Item
}

/// # Hash Trait (`Hash`)
///
/// Deterministic 64-bit hash code trait.
trait Hash {
    fn hash_code(self) -> int
}

/// # Display Trait (`Display`)
///
/// Human-readable string formatting trait.
trait Display {
    fn fmt(self) -> str
}

/// # Equality Trait (`Eq<T>`)
///
/// Value equality comparison trait against `other: T`.
trait Eq<T> {
    fn equals(self, other: T) -> int
}

/// # Clone Trait (`Clone<T>`)
///
/// Explicit value duplication trait returning `T`.
trait Clone<T> {
    fn clone(self) -> T
}

/// # Vector Iterator (`VecIter<T>`)
///
/// Forward cursor iterating elements of a `Vec<T>` snapshot.
///
/// ## Fields
/// - `data: readonly T[]` — underlying array storage
/// - `idx: int` — next element index
/// - `len: int` — number of active elements
/// - `zero: T` — sentinel returned past end
struct VecIter<T> { data: readonly T[], idx: int, len: int, zero: T }

/// Forward iterator methods on `VecIter<T>`.
impl<T> VecIter<T> {
    /// Returns `1` if more elements remain in `self`.
    ///
    /// ## Params
    /// - `self: VecIter<T>` — target iterator
    ///
    /// ## Returns
    /// - `int` — `1` if `has_next`, `0` when exhausted
    fn has_next(self) -> int {
        if self.idx < self.len { return 1 }
        return 0
    }

    /// Advances the cursor and returns the next element.
    ///
    /// ## Params
    /// - `self: VecIter<T>` — mutable target iterator
    ///
    /// ## Returns
    /// - `T` — next element
    ///
    /// ## Errors
    /// - `self.zero` — iterator is exhausted
    fn next(mut self) -> T {
        if self.idx >= self.len { return self.zero }
        mut out = self.data[self.idx]
        self.idx += 1
        return out
    }
}

/// # Map Entry (`MapEntry<K, V>`)
///
/// Key-value pair yielded while iterating a `Map<K, V>`.
///
/// ## Fields
/// - `key: K` — entry key
/// - `val: V` — entry value
struct MapEntry<K, V> { pub key: K, pub val: V }

/// # Map Iterator (`MapIter<K, V>`)
///
/// Forward cursor yielding live entries of a `Map<K, V>`.
///
/// ## Fields
/// - `states: readonly u8_buf` — slot state array
/// - `keys: readonly K[]` — key slot array
/// - `vals: readonly V[]` — value slot array
/// - `idx: int` — current slot index (`cap` when exhausted)
/// - `cap: int` — hash table capacity
/// - `zero_k: K` — sentinel key
/// - `zero_v: V` — sentinel value
struct MapIter<K, V> {
    states: readonly u8_buf,
    keys: readonly K[],
    vals: readonly V[],
    idx: int,
    cap: int,
    zero_k: K,
    zero_v: V
}

/// Forward iterator methods on `MapIter<K, V>`.
impl<K, V> MapIter<K, V> {
    /// Returns `1` if another occupied entry remains in `self`.
    ///
    /// ## Params
    /// - `self: MapIter<K, V>` — target iterator
    ///
    /// ## Returns
    /// - `int` — `1` if more entries exist, `0` when exhausted
    fn has_next(self) -> int {
        if self.idx < self.cap { return 1 }
        return 0
    }

    /// Advances to the next occupied entry and returns `(key, val)`.
    ///
    /// ## Params
    /// - `self: MapIter<K, V>` — mutable target iterator
    ///
    /// ## Returns
    /// - `MapEntry<K, V>` — current entry pair
    ///
    /// ## Errors
    /// - `MapEntry { key: zero_k, val: zero_v }` — iterator is exhausted
    fn next(mut self) -> MapEntry<K, V> {
        if self.idx >= self.cap {
            mut zk = self.zero_k
            mut zv = self.zero_v
            return MapEntry<K, V> { key: zk, val: zv }
        }
        mut k = self.keys[self.idx]
        mut v = self.vals[self.idx]
        self.idx += 1
        while self.idx < self.cap && self.states[self.idx] < 128 { self.idx += 1 }
        return MapEntry<K, V> { key: k, val: v }
    }
}

/// # Set Iterator (`SetIter<T>`)
///
/// Forward cursor yielding live elements of a `Set<T>`.
///
/// ## Fields
/// - `states: readonly u8_buf` — slot state array
/// - `keys: readonly T[]` — element slot array
/// - `idx: int` — current slot index (`cap` when exhausted)
/// - `cap: int` — hash table capacity
/// - `zero: T` — sentinel default
struct SetIter<T> {
    states: readonly u8_buf,
    keys: readonly T[],
    idx: int,
    cap: int,
    zero: T
}

/// Forward iterator methods on `SetIter<T>`.
impl<T> SetIter<T> {
    /// Returns `1` if another occupied slot remains in `self`.
    ///
    /// ## Params
    /// - `self: SetIter<T>` — target iterator
    ///
    /// ## Returns
    /// - `int` — `1` if more elements exist, `0` when exhausted
    fn has_next(self) -> int {
        if self.idx < self.cap { return 1 }
        return 0
    }

    /// Advances to the next occupied slot and returns its element.
    ///
    /// ## Params
    /// - `self: SetIter<T>` — mutable target iterator
    ///
    /// ## Returns
    /// - `T` — next unique element
    ///
    /// ## Errors
    /// - `self.zero` — iterator is exhausted
    fn next(mut self) -> T {
        if self.idx >= self.cap { return self.zero }
        mut k = self.keys[self.idx]
        self.idx += 1
        while self.idx < self.cap && self.states[self.idx] < 128 { self.idx += 1 }
        return k
    }
}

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

/// # Thread-Safe Hash Map (`SyncMap<K, V>`)
///
/// Mutex-synchronized wrapper around `Map<K, V>` safe for concurrent access across spawned tasks.
///
/// ## Fields
/// - `lock: Mutex<Map<K, V>>` — pthread-backed mutex guarding the underlying `Map<K, V>`
/// - `zero_v: V` — sentinel default value returned on missing lookups
struct SyncMap<K, V> { lock: Mutex<Map<K, V>>, zero_v: V }

/// # Create Thread-Safe Hash Map
///
/// Creates an empty `SyncMap<K, V>` guarded by an internal `Mutex`.
///
/// ## Params
/// - `zero_k: K` — default sentinel key
/// - `zero_v: V` — default sentinel value
///
/// ## Returns
/// - `SyncMap<K, V>` — synchronized hash map handle
pub fn sync_map_new<K, V>(mut zero_k: K, mut zero_v: V) -> SyncMap<K, V> {
    mut inner = map_new<K, V>(zero_k, zero_v)
    mut zv = inner.zero_v
    mut lk = mutex(inner)
    return SyncMap<K, V> { lock: lk, zero_v: zv }
}

/// Thread-safe hash map methods on `SyncMap<K, V>`.
impl<K, V> SyncMap<K, V> {
    /// Returns the number of live entries under the mutex lock.
    ///
    /// ## Params
    /// - `self: SyncMap<K, V>` — target synchronized map
    ///
    /// ## Returns
    /// - `int` — live entry count
    fn len(self) -> int {
        return self.lock.lock(m => m.len())
    }

    /// Checks whether `self` has zero entries under the mutex lock.
    ///
    /// ## Params
    /// - `self: SyncMap<K, V>` — target synchronized map
    ///
    /// ## Returns
    /// - `int` — `1` if empty, `0` otherwise
    fn is_empty(self) -> int {
        return self.lock.lock(m => m.is_empty())
    }

    /// Thread-safely inserts or overwrites `key -> val`.
    ///
    /// ## Params
    /// - `self: SyncMap<K, V>` — target synchronized map
    /// - `key: K` — entry key
    /// - `val: V` — entry value
    ///
    /// ## Returns
    /// - `int` — `1` if newly inserted, `0` if overwritten
    fn insert(self, mut key: K, mut val: V) -> int {
        return self.lock.lock(m => m.insert(key, val))
    }

    /// Thread-safely checks whether `key` exists in `self`.
    ///
    /// ## Params
    /// - `self: SyncMap<K, V>` — target synchronized map
    /// - `key: K` — key to probe
    ///
    /// ## Returns
    /// - `int` — `1` if present, `0` otherwise
    fn contains(self, key: K) -> int {
        return self.lock.lock(m => m.contains(key))
    }

    /// Thread-safely looks up `key`, returning `fallback` if absent.
    ///
    /// ## Params
    /// - `self: SyncMap<K, V>` — target synchronized map
    /// - `key: K` — key to probe
    /// - `fallback: V` — value returned when `key` is missing
    ///
    /// ## Returns
    /// - `V` — stored value or `fallback`
    fn get_or(self, key: K, mut fallback: V) -> V {
        mut out = array(1, fallback)
        self.lock.lock(m => {
            out[0] = m.get_or(key, out[0])
            1
        })
        return out[0]
    }

    /// Thread-safely looks up `key`, returning `zero_v` sentinel if absent.
    ///
    /// ## Params
    /// - `self: SyncMap<K, V>` — target synchronized map
    /// - `key: K` — key to probe
    ///
    /// ## Returns
    /// - `V` — stored value (or `zero_v` if missing)
    fn get(self, key: K) -> V {
        mut z = self.zero_v
        return self.get_or(key, z)
    }

    /// Thread-safely removes `key` from `self`.
    ///
    /// ## Params
    /// - `self: SyncMap<K, V>` — target synchronized map
    /// - `key: K` — key to remove
    ///
    /// ## Returns
    /// - `int` — `1` if removed, `0` if absent
    fn remove(self, key: K) -> int {
        return self.lock.lock(m => m.remove(key))
    }

    /// Thread-safely clears all entries from `self`.
    ///
    /// ## Params
    /// - `self: SyncMap<K, V>` — target synchronized map
    ///
    /// ## Returns
    /// - `int` — `0`
    fn clear(self) -> int {
        return self.lock.lock(m => m.clear())
    }
}

/// Starts a fluent `Vec<T>` builder with sentinel `zero`.
///
/// ## Params
/// - `zero: T` — sentinel default value
///
/// ## Returns
/// - `Vec<T>` — empty vector builder
pub fn vec_builder<T>(mut zero: T) -> Vec<T> {
    return vec_new(zero)
}

/// Starts a preallocated fluent `Vec<T>` builder with capacity `cap`.
///
/// ## Params
/// - `cap: int` — minimum initial capacity
/// - `zero: T` — sentinel default value
///
/// ## Returns
/// - `Vec<T>` — empty preallocated vector builder
pub fn vec_builder_cap<T>(cap: int, mut zero: T) -> Vec<T> {
    return vec_with_cap(cap, zero)
}

/// Appends `item` to `v` and returns `v` for pipe chaining.
///
/// ## Params
/// - `v: Vec<T>` — mutable vector builder
/// - `item: T` — element to append
///
/// ## Returns
/// - `Vec<T>` — updated vector
pub fn vec_add<T>(mut v: Vec<T>, mut item: T) -> Vec<T> {
    v.push(item)
    return Vec<T> { data: v.data, len: v.len, cap: v.cap, zero: v.zero }
}

/// Starts a fluent `Map<K, V>` builder with sentinels `zero_k` and `zero_v`.
///
/// ## Params
/// - `zero_k: K` — default sentinel key
/// - `zero_v: V` — default sentinel value
///
/// ## Returns
/// - `Map<K, V>` — empty map builder
pub fn map_builder<K, V>(mut zero_k: K, mut zero_v: V) -> Map<K, V> {
    return map_new(zero_k, zero_v)
}

/// Inserts `(k, v)` into `m` and returns `m` for pipe chaining.
///
/// ## Params
/// - `m: Map<K, V>` — mutable map builder
/// - `k: K` — entry key
/// - `v: V` — entry value
///
/// ## Returns
/// - `Map<K, V>` — updated map
pub fn map_put<K, V>(mut m: Map<K, V>, mut k: K, mut v: V) -> Map<K, V> {
    m.insert(k, v)
    return Map<K, V> {
        states: m.states,
        keys: m.keys,
        vals: m.vals,
        len: m.len,
        used: m.used,
        cap: m.cap,
        zero_k: m.zero_k,
        zero_v: m.zero_v
    }
}

/// Starts a fluent `Set<T>` builder with sentinel `zero`.
///
/// ## Params
/// - `zero: T` — default sentinel element
///
/// ## Returns
/// - `Set<T>` — empty set builder
pub fn set_builder<T>(mut zero: T) -> Set<T> {
    return set_new(zero)
}

/// Inserts `item` into `s` and returns `s` for pipe chaining.
///
/// ## Params
/// - `s: Set<T>` — mutable set builder
/// - `item: T` — element to insert
///
/// ## Returns
/// - `Set<T>` — updated set
pub fn set_add<T>(mut s: Set<T>, mut item: T) -> Set<T> {
    s.insert(item)
    return Set<T> {
        states: s.states,
        keys: s.keys,
        len: s.len,
        used: s.used,
        cap: s.cap,
        zero: s.zero
    }
}

// ===========================================================================
// BytesBuf — Dynamic Byte & String Builder (#256)
// ===========================================================================

struct BytesBuf {
    data: u8_buf,
    len: int,
    cap: int
}

/// Allocates a `BytesBuf` with at least `cap0` bytes of capacity (minimum 16).
pub fn bytes_buf_with_cap(cap0: int) -> BytesBuf {
    mut cap = cap0
    if cap < 16 { cap = 16 }
    mut data = u8_buf(cap)
    let got = len(data)
    return BytesBuf {
        data: data,
        len: 0,
        cap: got
    }
}

/// Allocates a `BytesBuf` with default capacity (64 bytes).
pub fn bytes_buf_new() -> BytesBuf {
    return bytes_buf_with_cap(64)
}

/// Current number of written bytes in `b`.
pub fn bytes_buf_len(b: BytesBuf) -> int {
    return b.len
}

/// Current allocated capacity in bytes of `b`.
pub fn bytes_buf_cap(b: BytesBuf) -> int {
    return b.cap
}

/// Returns `1` if `b` has zero bytes, else `0`.
pub fn bytes_buf_is_empty(b: BytesBuf) -> int {
    if b.len == 0 { return 1 }
    return 0
}

/// Resets `b.len` to 0 while keeping its backing buffer for zero-alloc reuse.
pub fn bytes_buf_clear(mut b: BytesBuf) -> int {
    b.len = 0
    return 0
}

/// Ensures space for at least `extra` additional bytes. Returns `0` on success, `-1` on invalid size.
pub fn bytes_buf_reserve(mut b: BytesBuf, extra: int) -> int {
    if extra < 0 { return -1 }
    let need = b.len + extra
    if need < b.len { return -1 }
    if need <= b.cap { return 0 }
    mut ncap = b.cap
    if ncap < 16 { ncap = 16 }
    while ncap < need {
        if ncap > 536870912 { return -1 }
        ncap = ncap * 2
    }
    mut nb = u8_buf(ncap)
    if len(nb) < need { return -1 }
    if b.len > 0 {
        if buf_copy(nb, 0, b.data, 0, b.len) != b.len { return -1 }
    }
    b.data = nb
    b.cap = ncap
    return 0
}

/// Appends a single byte (`byte & 255`).
pub fn bytes_buf_push_u8(mut b: BytesBuf, byte: int) -> int {
    if bytes_buf_reserve(b, 1) != 0 { return -1 }
    b.data[b.len] = byte & 255
    b.len += 1
    return 0
}

/// Appends all UTF-8 bytes of `s`.
pub fn bytes_buf_push_str(mut b: BytesBuf, s: str) -> int {
    let n = len(s)
    if n == 0 { return 0 }
    if bytes_buf_reserve(b, n) != 0 { return -1 }
    u8_write_str(b.data, b.len, s)
    b.len += n
    return 0
}

/// Appends `n` bytes from `src[off..off+n]`.
pub fn bytes_buf_push_bytes(mut b: BytesBuf, src: u8_buf, off: int, n: int) -> int {
    if off < 0 || n < 0 || off > len(src) || n > len(src) - off { return -1 }
    if n == 0 { return 0 }
    if bytes_buf_reserve(b, n) != 0 { return -1 }
    if buf_copy(b.data, b.len, src, off, n) != n { return -1 }
    b.len += n
    return 0
}

/// Appends the base-10 decimal representation of `v` (including `INT64_MIN`).
pub fn bytes_buf_push_int(mut b: BytesBuf, v: int) -> int {
    if bytes_buf_reserve(b, 24) != 0 { return -1 }
    b.len += u8_write_int(b.data, b.len, v)
    return 0
}

/// Appends a 16-bit little-endian integer.
pub fn bytes_buf_push_u16_le(mut b: BytesBuf, v: int) -> int {
    if bytes_buf_reserve(b, 2) != 0 { return -1 }
    u8_put_le(b.data, b.len, 2, v)
    b.len += 2
    return 0
}

/// Appends a 32-bit little-endian integer.
pub fn bytes_buf_push_u32_le(mut b: BytesBuf, v: int) -> int {
    if bytes_buf_reserve(b, 4) != 0 { return -1 }
    u8_put_le(b.data, b.len, 4, v)
    b.len += 4
    return 0
}

/// Appends a 64-bit little-endian integer.
pub fn bytes_buf_push_u64_le(mut b: BytesBuf, v: int) -> int {
    if bytes_buf_reserve(b, 8) != 0 { return -1 }
    u8_put_le(b.data, b.len, 8, v)
    b.len += 8
    return 0
}

/// Appends a 32-bit big-endian integer.
pub fn bytes_buf_push_u32_be(mut b: BytesBuf, v: int) -> int {
    if bytes_buf_reserve(b, 4) != 0 { return -1 }
    b.data[b.len] = (v >> 24) & 255
    b.data[b.len + 1] = (v >> 16) & 255
    b.data[b.len + 2] = (v >> 8) & 255
    b.data[b.len + 3] = v & 255
    b.len += 4
    return 0
}

/// Zero-copy view of the backing byte buffer of `b`.
pub fn bytes_buf_data(b: BytesBuf) -> readonly u8_buf {
    return b.data
}

/// Adjusts written length `b.len` within `[0, b.cap]`. Returns `0` on success, `-1` if out of range.
pub fn bytes_buf_set_len(mut b: BytesBuf, n: int) -> int {
    if n < 0 || n > b.cap { return -1 }
    b.len = n
    return 0
}

/// Appends `n` zero bytes to `b`.
pub fn bytes_buf_push_zeros(mut b: BytesBuf, n: int) -> int {
    if n < 0 { return -1 }
    if n == 0 { return 0 }
    if bytes_buf_reserve(b, n) != 0 { return -1 }
    let start = b.len
    mut i = 0
    while i + 8 <= n {
        u8_put_le(b.data, start + i, 8, 0)
        i += 8
    }
    while i < n {
        b.data[start + i] = 0
        i += 1
    }
    b.len += n
    return 0
}

/// Removes the first `n` bytes from `b`, shifting remaining bytes to index `0`.
pub fn bytes_buf_shift_left(mut b: BytesBuf, n: int) -> int {
    if n <= 0 { return 0 }
    if n >= b.len {
        b.len = 0
        return 0
    }
    let rem = b.len - n
    buf_copy(b.data, 0, b.data, n, rem)
    b.len = rem
    return 0
}

/// Converts the written portion of `b` into a Rush `str`.
pub fn bytes_buf_to_str(b: BytesBuf) -> str {
    return str_from_u8(b.data, 0, b.len)
}

/// Copies the written portion of `b` into an exact-sized `u8_buf`.
pub fn bytes_buf_to_u8(b: BytesBuf) -> u8_buf {
    mut out = u8_buf(b.len)
    if b.len > 0 {
        buf_copy(out, 0, b.data, 0, b.len)
    }
    return out
}

// ===========================================================================
// RFC 3629 Strict UTF-8 Validation, Decoding, Encoding & Slicing (#258)
// ===========================================================================

/// Decodes one UTF-8 scalar value at `src[off..end]`.
/// Writes consumed byte width (1..4) into `out_step[0]` and returns codepoint,
/// or sets `out_step[0] = 0` and returns `-1` on invalid UTF-8.
pub fn utf8_decode_at(src: u8_buf, off: int, end: int, mut out_step: i64_buf) -> int {
    if off < 0 || end > len(src) || off >= end {
        out_step[0] = 0
        return -1
    }
    let b0 = src[off] & 255
    if b0 < 128 {
        out_step[0] = 1
        return b0
    }
    if b0 >= 194 && b0 <= 223 {
        if off + 2 > end { out_step[0] = 0; return -1 }
        let b1 = src[off + 1] & 255
        if (b1 & 192) != 128 { out_step[0] = 0; return -1 }
        out_step[0] = 2
        return ((b0 & 31) << 6) + (b1 & 63)
    }
    if b0 >= 224 && b0 <= 239 {
        if off + 3 > end { out_step[0] = 0; return -1 }
        let b1 = src[off + 1] & 255
        let b2 = src[off + 2] & 255
        if (b1 & 192) != 128 || (b2 & 192) != 128 { out_step[0] = 0; return -1 }
        if b0 == 224 && b1 < 160 { out_step[0] = 0; return -1 }
        if b0 == 237 && b1 >= 160 { out_step[0] = 0; return -1 }
        out_step[0] = 3
        return ((b0 & 15) << 12) + ((b1 & 63) << 6) + (b2 & 63)
    }
    if b0 >= 240 && b0 <= 244 {
        if off + 4 > end { out_step[0] = 0; return -1 }
        let b1 = src[off + 1] & 255
        let b2 = src[off + 2] & 255
        let b3 = src[off + 3] & 255
        if (b1 & 192) != 128 || (b2 & 192) != 128 || (b3 & 192) != 128 { out_step[0] = 0; return -1 }
        if b0 == 240 && b1 < 144 { out_step[0] = 0; return -1 }
        if b0 == 244 && b1 > 143 { out_step[0] = 0; return -1 }
        out_step[0] = 4
        return ((b0 & 7) << 18) + ((b1 & 63) << 12) + ((b2 & 63) << 6) + (b3 & 63)
    }
    out_step[0] = 0
    return -1
}

fn _utf8_step(src: u8_buf, off: int, end: int) -> int {
    let b0 = src[off] & 255
    if b0 < 128 { return 1 }
    if b0 >= 194 && b0 <= 223 {
        if off + 2 > end { return -1 }
        if (src[off + 1] & 192) != 128 { return -1 }
        return 2
    }
    if b0 >= 224 && b0 <= 239 {
        if off + 3 > end { return -1 }
        let b1 = src[off + 1] & 255
        let b2 = src[off + 2] & 255
        if (b1 & 192) != 128 || (b2 & 192) != 128 { return -1 }
        if b0 == 224 && b1 < 160 { return -1 }
        if b0 == 237 && b1 >= 160 { return -1 }
        return 3
    }
    if b0 >= 240 && b0 <= 244 {
        if off + 4 > end { return -1 }
        let b1 = src[off + 1] & 255
        let b2 = src[off + 2] & 255
        let b3 = src[off + 3] & 255
        if (b1 & 192) != 128 || (b2 & 192) != 128 || (b3 & 192) != 128 { return -1 }
        if b0 == 240 && b1 < 144 { return -1 }
        if b0 == 244 && b1 > 143 { return -1 }
        return 4
    }
    return -1
}

/// Returns `1` iff `src[off..off+n]` is strictly valid RFC 3629 UTF-8.
pub fn utf8_valid_bytes(src: u8_buf, off: int, n: int) -> int {
    if off < 0 || n < 0 || off > len(src) || n > len(src) - off { return 0 }
    let end = off + n
    mut p = off
    while p < end {
        if (src[p] & 255) < 128 {
            p += 1
        } else {
            let step = _utf8_step(src, p, end)
            if step < 0 { return 0 }
            p += step
        }
    }
    return 1
}

/// Returns `1` iff `s` is strictly valid RFC 3629 UTF-8.
pub fn utf8_valid_str(s: str) -> int {
    let n = len(s)
    if n == 0 { return 1 }
    mut b = u8_buf(n)
    u8_write_str(b, 0, s)
    return utf8_valid_bytes(b, 0, n)
}

/// Returns exact Unicode scalar count in `src[off..off+n]`, or `-1` if invalid UTF-8.
pub fn utf8_char_count_bytes(src: u8_buf, off: int, n: int) -> int {
    if off < 0 || n < 0 || off > len(src) || n > len(src) - off { return -1 }
    let end = off + n
    mut p = off
    mut count = 0
    while p < end {
        if (src[p] & 255) < 128 {
            p += 1
        } else {
            let step = _utf8_step(src, p, end)
            if step < 0 { return -1 }
            p += step
        }
        count += 1
    }
    return count
}

/// Returns exact Unicode scalar count in `s`, or `-1` if invalid UTF-8.
pub fn utf8_char_count(s: str) -> int {
    let n = len(s)
    if n == 0 { return 0 }
    mut b = u8_buf(n)
    u8_write_str(b, 0, s)
    return utf8_char_count_bytes(b, 0, n)
}

/// Encodes Unicode scalar value `cp` into `dst[off..]`.
/// Returns byte width (1..4), or `-1` on surrogate/out-of-range/short buffer.
pub fn utf8_encode_cp(cp: int, mut dst: u8_buf, off: int) -> int {
    if off < 0 || cp < 0 || cp > 1114111 || (cp >= 55296 && cp <= 57343) { return -1 }
    let cap = len(dst)
    if cp <= 127 {
        if off + 1 > cap { return -1 }
        dst[off] = cp
        return 1
    }
    if cp <= 2047 {
        if off + 2 > cap { return -1 }
        dst[off] = 192 + (cp >> 6)
        dst[off + 1] = 128 + (cp & 63)
        return 2
    }
    if cp <= 65535 {
        if off + 3 > cap { return -1 }
        dst[off] = 224 + (cp >> 12)
        dst[off + 1] = 128 + ((cp >> 6) & 63)
        dst[off + 2] = 128 + (cp & 63)
        return 3
    }
    if off + 4 > cap { return -1 }
    dst[off] = 240 + (cp >> 18)
    dst[off + 1] = 128 + ((cp >> 12) & 63)
    dst[off + 2] = 128 + ((cp >> 6) & 63)
    dst[off + 3] = 128 + (cp & 63)
    return 4
}

/// Returns `1` if `idx` lies on a UTF-8 character boundary within `src[off..off+n]`.
pub fn utf8_is_char_boundary(src: u8_buf, off: int, n: int, idx: int) -> int {
    if off < 0 || n < 0 || off > len(src) || n > len(src) - off { return 0 }
    if idx < 0 || idx > n { return 0 }
    if idx == 0 || idx == n { return 1 }
    if (src[off + idx] & 192) != 128 { return 1 }
    return 0
}

/// Returns substring of `s` covering Unicode scalar indices `[start_char, end_char)`.
/// Returns `""` for empty, inverted, or invalid UTF-8 inputs.
pub fn utf8_slice_chars(s: str, start_char: int, end_char: int) -> str {
    if start_char < 0 || end_char <= start_char { return "" }
    let n = len(s)
    if n == 0 { return "" }
    mut b = u8_buf(n)
    u8_write_str(b, 0, s)
    mut p = 0
    mut ci = 0
    mut byte_start = -1
    mut byte_end = -1
    while p < n {
        if ci == start_char { byte_start = p }
        if ci == end_char { byte_end = p; break }
        if (b[p] & 255) < 128 {
            p += 1
        } else {
            let step = _utf8_step(b, p, n)
            if step < 0 { return "" }
            p += step
        }
        ci += 1
    }
    if byte_start < 0 { return "" }
    if byte_end < 0 { byte_end = n }
    if byte_end <= byte_start { return "" }
    return str_from_u8(b, byte_start, byte_end - byte_start)
}

// ===========================================================================
// String Utilities (#261)
// ===========================================================================

/// Byte-exact string equality (`1` if equal, `0` otherwise).
pub fn str_equals(a: str, b: str) -> int {
    return str_eq(a, b)
}

/// Returns `1` if `s` starts with `prefix`.
pub fn str_starts_with(s: str, prefix: str) -> int {
    let ns = len(s)
    let np = len(prefix)
    if np == 0 { return 1 }
    if np > ns { return 0 }
    mut bs = u8_buf(ns)
    u8_write_str(bs, 0, s)
    return u8_eq(bs, 0, np, prefix)
}

/// Returns `1` if `s` ends with `suffix`.
pub fn str_ends_with(s: str, suffix: str) -> int {
    let ns = len(s)
    let nf = len(suffix)
    if nf == 0 { return 1 }
    if nf > ns { return 0 }
    mut bs = u8_buf(ns)
    u8_write_str(bs, 0, s)
    return u8_eq(bs, ns - nf, nf, suffix)
}

/// Returns first byte offset of `needle` inside `s`, or `-1` if absent.
pub fn str_index_of(s: str, needle: str) -> int {
    let ns = len(s)
    let nn = len(needle)
    if nn == 0 { return 0 }
    if nn > ns { return -1 }
    mut bs = u8_buf(ns)
    u8_write_str(bs, 0, s)
    return u8_find(bs, 0, ns, needle)
}

/// Returns last byte offset of `needle` inside `s`, or `-1` if absent.
pub fn str_last_index_of(s: str, needle: str) -> int {
    let ns = len(s)
    let nn = len(needle)
    if nn == 0 { return ns }
    if nn > ns { return -1 }
    mut bs = u8_buf(ns)
    u8_write_str(bs, 0, s)
    mut nb = u8_buf(nn)
    u8_write_str(nb, 0, needle)
    let b0 = nb[0] & 255
    mut i = ns - nn
    while i >= 0 {
        if (bs[i] & 255) == b0 && u8_eq(bs, i, nn, needle) != 0 { return i }
        i -= 1
    }
    return -1
}

/// Returns `1` if `s` contains `needle`.
pub fn str_contains(s: str, needle: str) -> int {
    if str_index_of(s, needle) >= 0 { return 1 }
    return 0
}

fn _is_ascii_ws(c: int) -> int {
    if c == 32 || c == 9 || c == 10 || c == 13 { return 1 }
    return 0
}

/// Trims leading ASCII whitespace (`' '`, `'\t'`, `'\n'`, `'\r'`).
pub fn str_trim_start(s: str) -> str {
    let n = len(s)
    if n == 0 { return "" }
    mut b = u8_buf(n)
    u8_write_str(b, 0, s)
    mut i = 0
    while i < n && _is_ascii_ws(b[i] & 255) != 0 { i += 1 }
    if i == 0 { return s }
    if i >= n { return "" }
    return str_from_u8(b, i, n - i)
}

/// Trims trailing ASCII whitespace (`' '`, `'\t'`, `'\n'`, `'\r'`).
pub fn str_trim_end(s: str) -> str {
    let n = len(s)
    if n == 0 { return "" }
    mut b = u8_buf(n)
    u8_write_str(b, 0, s)
    mut e = n
    while e > 0 && _is_ascii_ws(b[e - 1] & 255) != 0 { e -= 1 }
    if e == n { return s }
    if e <= 0 { return "" }
    return str_from_u8(b, 0, e)
}

/// Trims leading and trailing ASCII whitespace.
pub fn str_trim(s: str) -> str {
    let n = len(s)
    if n == 0 { return "" }
    mut b = u8_buf(n)
    u8_write_str(b, 0, s)
    mut i = 0
    while i < n && _is_ascii_ws(b[i] & 255) != 0 { i += 1 }
    mut e = n
    while e > i && _is_ascii_ws(b[e - 1] & 255) != 0 { e -= 1 }
    if i == 0 && e == n { return s }
    if e <= i { return "" }
    return str_from_u8(b, i, e - i)
}

/// Converts ASCII uppercase letters `A..Z` to lowercase `a..z`.
pub fn str_to_lower_ascii(s: str) -> str {
    let n = len(s)
    if n == 0 { return "" }
    mut b = u8_buf(n)
    u8_write_str(b, 0, s)
    mut i = 0
    while i < n {
        let c = b[i] & 255
        if c >= 65 && c <= 90 { b[i] = c + 32 }
        i += 1
    }
    return str_from_u8(b, 0, n)
}

/// Converts ASCII lowercase letters `a..z` to uppercase `A..Z`.
pub fn str_to_upper_ascii(s: str) -> str {
    let n = len(s)
    if n == 0 { return "" }
    mut b = u8_buf(n)
    u8_write_str(b, 0, s)
    mut i = 0
    while i < n {
        let c = b[i] & 255
        if c >= 97 && c <= 122 { b[i] = c - 32 }
        i += 1
    }
    return str_from_u8(b, 0, n)
}

/// Repeats `s` `count` times (returns `""` if `count <= 0` or `s` is empty).
pub fn str_repeat(s: str, count: int) -> str {
    let n = len(s)
    if n == 0 || count <= 0 { return "" }
    if count == 1 { return s }
    if count > 536870912 / n { return "" }
    let total = n * count
    mut out = u8_buf(total)
    u8_write_str(out, 0, s)
    mut written = n
    while written < total {
        mut chunk = written
        if chunk > total - written { chunk = total - written }
        buf_copy(out, written, out, 0, chunk)
        written += chunk
    }
    return str_from_u8(out, 0, total)
}

/// Parses a signed base-10 64-bit integer (including `INT64_MIN`).
/// Sets `out_ok[0] = 1` on success, `0` on empty/non-digit/overflow.
pub fn str_parse_int(s: str, mut out_ok: i64_buf) -> int {
    out_ok[0] = 0
    let n = len(s)
    if n == 0 { return 0 }
    mut b = u8_buf(n)
    u8_write_str(b, 0, s)
    mut i = 0
    mut neg = 0
    let first = b[0] & 255
    if first == 45 {
        neg = 1
        i = 1
    } else if first == 43 {
        i = 1
    }
    if i >= n { return 0 }
    // Accumulate as negative to handle INT64_MIN (-9223372036854775808) cleanly.
    let min_div10 = -922337203685477580
    let min_rem10 = -8
    mut acc = 0
    while i < n {
        let c = b[i] & 255
        if c < 48 || c > 57 { return 0 }
        let d = c - 48
        if acc < min_div10 { return 0 }
        if acc == min_div10 && (0 - d) < min_rem10 { return 0 }
        acc = acc * 10 - d
        i += 1
    }
    if neg == 0 {
        let min_i64 = -9223372036854775807 - 1
        if acc == min_i64 { return 0 }
        out_ok[0] = 1
        return 0 - acc
    }
    out_ok[0] = 1
    return acc
}

// ===========================================================================
// BitSet & RingBuf (#262)
// ===========================================================================

struct BitSet {
    words: i64_buf,
    nbits: int,
    nwords: int
}

/// Allocates a zero-initialized bitset of `nbits0` bits.
pub fn bitset_new(nbits0: int) -> BitSet {
    mut nbits = nbits0
    if nbits < 0 { nbits = 0 }
    if nbits > 1073741824 { nbits = 1073741824 }
    mut nwords = nbits / 64
    if (nbits & 63) != 0 { nwords += 1 }
    if nwords < 1 { nwords = 1 }
    return BitSet {
        words: i64_buf(nwords),
        nbits: nbits,
        nwords: nwords
    }
}

/// Sets bit `idx` to 1. Returns `1` on valid index, `0` if out of bounds.
pub fn bitset_set(mut bs: BitSet, idx: int) -> int {
    if idx < 0 || idx >= bs.nbits { return 0 }
    let w = idx >> 6
    let mask = 1 << (idx & 63)
    if (bs.words[w] & mask) == 0 {
        bs.words[w] = bs.words[w] + mask
    }
    return 1
}

/// Clears bit `idx` to 0. Returns `1` on valid index, `0` if out of bounds.
pub fn bitset_clear(mut bs: BitSet, idx: int) -> int {
    if idx < 0 || idx >= bs.nbits { return 0 }
    let w = idx >> 6
    let mask = 1 << (idx & 63)
    if (bs.words[w] & mask) != 0 {
        bs.words[w] = bs.words[w] - mask
    }
    return 1
}

/// Returns `1` if bit `idx` is set, else `0`.
pub fn bitset_test(bs: BitSet, idx: int) -> int {
    if idx < 0 || idx >= bs.nbits { return 0 }
    let w = idx >> 6
    let mask = 1 << (idx & 63)
    if (bs.words[w] & mask) != 0 { return 1 }
    return 0
}

/// Returns total number of set bits across `bs`.
pub fn bitset_count(bs: BitSet) -> int {
    mut total = 0
    mut i = 0
    while i < bs.nwords {
        mut x = bs.words[i]
        while x != 0 {
            x = x & (x - 1)
            total += 1
        }
        i += 1
    }
    return total
}

/// Clears all bits in `bs`.
pub fn bitset_clear_all(mut bs: BitSet) -> int {
    buf_fill(bs.words, 0)
    return 0
}

struct RingBuf {
    data: i64_buf,
    head: int,
    len: int,
    cap: int
}

/// Allocates a fixed-capacity FIFO ring buffer (minimum capacity 1).
pub fn ring_buf_new(cap0: int) -> RingBuf {
    mut cap = cap0
    if cap < 1 { cap = 1 }
    return RingBuf {
        data: i64_buf(cap),
        head: 0,
        len: 0,
        cap: cap
    }
}

pub fn ring_buf_len(r: RingBuf) -> int { return r.len }
pub fn ring_buf_cap(r: RingBuf) -> int { return r.cap }
pub fn ring_buf_is_empty(r: RingBuf) -> int { if r.len == 0 { return 1 }; return 0 }
pub fn ring_buf_is_full(r: RingBuf) -> int { if r.len >= r.cap { return 1 }; return 0 }

/// Pushes `val` to the back of `r`. Returns `1` on success, `0` if full.
pub fn ring_buf_push(mut r: RingBuf, val: int) -> int {
    if r.len >= r.cap { return 0 }
    mut tail = r.head + r.len
    if tail >= r.cap { tail = tail - r.cap }
    r.data[tail] = val
    r.len += 1
    return 1
}

/// Pops the front value from `r`, or returns `fallback` if empty.
pub fn ring_buf_pop(mut r: RingBuf, fallback: int) -> int {
    if r.len <= 0 { return fallback }
    let v = r.data[r.head]
    mut nh = r.head + 1
    if nh >= r.cap { nh = 0 }
    r.head = nh
    r.len -= 1
    return v
}

/// Returns the front value without removing it, or `fallback` if empty.
pub fn ring_buf_peek(r: RingBuf, fallback: int) -> int {
    if r.len <= 0 { return fallback }
    return r.data[r.head]
}

/// Removes all elements from `r` in O(1).
pub fn ring_buf_clear(mut r: RingBuf) -> int {
    r.head = 0
    r.len = 0
    return 0
}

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

// ===========================================================================
// RFC 4648 Base64 & Base64URL (#266)
// ===========================================================================

fn _b64_enc_char(v: int, url_safe: int) -> int {
    if v < 26 { return 65 + v }
    if v < 52 { return 71 + v }
    if v < 62 { return v - 4 }
    if v == 62 {
        if url_safe != 0 { return 45 }
        return 43
    }
    if url_safe != 0 { return 95 }
    return 47
}

fn _b64_dec_char(c: int, url_safe: int) -> int {
    if c >= 65 && c <= 90 { return c - 65 }
    if c >= 97 && c <= 122 { return c - 71 }
    if c >= 48 && c <= 57 { return c + 4 }
    if url_safe != 0 {
        if c == 45 { return 62 }
        if c == 95 { return 63 }
        return -1
    }
    if c == 43 { return 62 }
    if c == 47 { return 63 }
    return -1
}

fn _base64_encode_impl(src: u8_buf, off: int, n: int, url_safe: int, pad: int) -> str {
    if off < 0 || n < 0 || off + n > len(src) { return "" }
    if n == 0 { return "" }
    let out_cap = ((n + 2) / 3) * 4
    mut out = u8_buf(out_cap)
    mut i = off
    let end = off + n
    mut op = 0
    while i + 3 <= end {
        let b0 = src[i] & 255
        let b1 = src[i + 1] & 255
        let b2 = src[i + 2] & 255
        let trip = (b0 << 16) + (b1 << 8) + b2
        out[op] = _b64_enc_char((trip >> 18) & 63, url_safe)
        out[op + 1] = _b64_enc_char((trip >> 12) & 63, url_safe)
        out[op + 2] = _b64_enc_char((trip >> 6) & 63, url_safe)
        out[op + 3] = _b64_enc_char(trip & 63, url_safe)
        i += 3
        op += 4
    }
    let rem = end - i
    if rem == 1 {
        let b0 = src[i] & 255
        out[op] = _b64_enc_char((b0 >> 2) & 63, url_safe)
        out[op + 1] = _b64_enc_char((b0 & 3) << 4, url_safe)
        op += 2
        if pad != 0 {
            out[op] = 61
            out[op + 1] = 61
            op += 2
        }
    } else if rem == 2 {
        let b0 = src[i] & 255
        let b1 = src[i + 1] & 255
        out[op] = _b64_enc_char((b0 >> 2) & 63, url_safe)
        out[op + 1] = _b64_enc_char(((b0 & 3) << 4) + ((b1 >> 4) & 15), url_safe)
        out[op + 2] = _b64_enc_char((b1 & 15) << 2, url_safe)
        op += 3
        if pad != 0 {
            out[op] = 61
            op += 1
        }
    }
    return str_from_u8(out, 0, op)
}

/// Standard RFC 4648 Base64 encoding (`+`, `/`, `=` padding).
pub fn base64_encode(src: u8_buf, off: int, n: int) -> str {
    return _base64_encode_impl(src, off, n, 0, 1)
}

/// RFC 4648 Base64URL encoding (`-`, `_`, unpadded).
pub fn base64url_encode(src: u8_buf, off: int, n: int) -> str {
    return _base64_encode_impl(src, off, n, 1, 0)
}

fn _base64_decode_impl(s: str, mut dst: u8_buf, dst_off: int, url_safe: int) -> int {
    let n = len(s)
    if dst_off < 0 || dst_off > len(dst) { return -1 }
    if n == 0 { return 0 }
    if url_safe == 0 && (n % 4) != 0 { return -1 }
    if (n % 4) == 1 { return -1 }
    mut src = u8_buf(n)
    u8_write_str(src, 0, s)
    mut eff = n
    if eff >= 1 && src[eff - 1] == 61 { eff -= 1 }
    if eff >= 1 && src[eff - 1] == 61 { eff -= 1 }
    if (eff % 4) == 1 { return -1 }
    mut i = 0
    mut op = dst_off
    let cap = len(dst)
    while i + 4 <= eff {
        let v0 = _b64_dec_char(src[i] & 255, url_safe)
        let v1 = _b64_dec_char(src[i + 1] & 255, url_safe)
        let v2 = _b64_dec_char(src[i + 2] & 255, url_safe)
        let v3 = _b64_dec_char(src[i + 3] & 255, url_safe)
        if v0 < 0 || v1 < 0 || v2 < 0 || v3 < 0 { return -1 }
        if op + 3 > cap { return -1 }
        let trip = (v0 << 18) + (v1 << 12) + (v2 << 6) + v3
        dst[op] = (trip >> 16) & 255
        dst[op + 1] = (trip >> 8) & 255
        dst[op + 2] = trip & 255
        i += 4
        op += 3
    }
    let rem = eff - i
    if rem == 2 {
        let v0 = _b64_dec_char(src[i] & 255, url_safe)
        let v1 = _b64_dec_char(src[i + 1] & 255, url_safe)
        if v0 < 0 || v1 < 0 { return -1 }
        if op + 1 > cap { return -1 }
        dst[op] = ((v0 << 2) + (v1 >> 4)) & 255
        op += 1
    } else if rem == 3 {
        let v0 = _b64_dec_char(src[i] & 255, url_safe)
        let v1 = _b64_dec_char(src[i + 1] & 255, url_safe)
        let v2 = _b64_dec_char(src[i + 2] & 255, url_safe)
        if v0 < 0 || v1 < 0 || v2 < 0 { return -1 }
        if op + 2 > cap { return -1 }
        dst[op] = ((v0 << 2) + (v1 >> 4)) & 255
        dst[op + 1] = (((v1 & 15) << 4) + (v2 >> 2)) & 255
        op += 2
    }
    return op - dst_off
}

/// Strict standard RFC 4648 Base64 decoder. Returns decoded byte count or `-1`.
pub fn base64_decode(s: str, mut dst: u8_buf, dst_off: int) -> int {
    return _base64_decode_impl(s, dst, dst_off, 0)
}

/// RFC 4648 Base64URL decoder (accepts padded or unpadded). Returns byte count or `-1`.
pub fn base64url_decode(s: str, mut dst: u8_buf, dst_off: int) -> int {
    return _base64_decode_impl(s, dst, dst_off, 1)
}

// ===========================================================================
// Hex Codec (#267)
// ===========================================================================

fn _hex_digit(v: int, upper: int) -> int {
    let d = v & 15
    if d < 10 { return 48 + d }
    if upper != 0 { return 55 + d }
    return 87 + d
}

fn _hex_nibble(c: int) -> int {
    if c >= 48 && c <= 57 { return c - 48 }
    if c >= 65 && c <= 70 { return c - 55 }
    if c >= 97 && c <= 102 { return c - 87 }
    return -1
}

fn _hex_encode_impl(src: u8_buf, off: int, n: int, upper: int) -> str {
    if off < 0 || n < 0 || off + n > len(src) { return "" }
    if n == 0 { return "" }
    mut out = u8_buf(n * 2)
    mut i = 0
    while i < n {
        let b = src[off + i] & 255
        out[i * 2] = _hex_digit(b >> 4, upper)
        out[i * 2 + 1] = _hex_digit(b, upper)
        i += 1
    }
    return str_from_u8(out, 0, n * 2)
}

/// Encodes `src[off..off+n]` as lowercase hexadecimal.
pub fn hex_encode(src: u8_buf, off: int, n: int) -> str {
    return _hex_encode_impl(src, off, n, 0)
}

/// Encodes `src[off..off+n]` as uppercase hexadecimal.
pub fn hex_encode_upper(src: u8_buf, off: int, n: int) -> str {
    return _hex_encode_impl(src, off, n, 1)
}

/// Decodes even-length hexadecimal string `s` (case-insensitive) into `dst[dst_off..]`.
/// Returns decoded byte count or `-1` on invalid input/overflow.
pub fn hex_decode(s: str, mut dst: u8_buf, dst_off: int) -> int {
    let n = len(s)
    if dst_off < 0 || (n % 2) != 0 { return -1 }
    let out_n = n / 2
    if dst_off + out_n > len(dst) { return -1 }
    if out_n == 0 { return 0 }
    mut src = u8_buf(n)
    u8_write_str(src, 0, s)
    mut i = 0
    while i < out_n {
        let hi = _hex_nibble(src[i * 2] & 255)
        let lo = _hex_nibble(src[i * 2 + 1] & 255)
        if hi < 0 || lo < 0 { return -1 }
        dst[dst_off + i] = (hi << 4) + lo
        i += 1
    }
    return out_n
}

// ===========================================================================
// Deterministic PRNG: SplitMix64 + Xoshiro256** + Fisher-Yates (#268)
// ===========================================================================

fn _lshr64(x: int, k: int) -> int {
    if k <= 0 { return x }
    if k >= 64 { return 0 }
    let mask = (1 << (64 - k)) - 1
    return (x >> k) & mask
}

fn _rotl64(x: int, k: int) -> int {
    let l = x << k
    let r = _lshr64(x, 64 - k)
    return l ^ r
}

fn _splitmix64(x0: int) -> int {
    mut z = x0
    z = (z ^ _lshr64(z, 30)) * (-4658895280553007687)
    z = (z ^ _lshr64(z, 27)) * (-7723592293110705685)
    return z ^ _lshr64(z, 31)
}

struct Rng {
    s0: int,
    s1: int,
    s2: int,
    s3: int
}

/// Seeds a deterministic Xoshiro256** PRNG using 4 SplitMix64 rounds.
pub fn rng_seed(seed: int) -> Rng {
    let inc = -7046029254386353131
    let a = seed + inc
    let b = a + inc
    let c = b + inc
    let d = c + inc
    return Rng {
        s0: _splitmix64(a),
        s1: _splitmix64(b),
        s2: _splitmix64(c),
        s3: _splitmix64(d)
    }
}

/// Advances `r` and returns a pseudo-random 64-bit integer.
pub fn rng_next_u64(mut r: Rng) -> int {
    let res = _rotl64(r.s1 * 5, 7) * 9
    let t = r.s1 << 17
    r.s2 = r.s2 ^ r.s0
    r.s3 = r.s3 ^ r.s1
    r.s1 = r.s1 ^ r.s2
    r.s0 = r.s0 ^ r.s3
    r.s2 = r.s2 ^ t
    r.s3 = _rotl64(r.s3, 45)
    return res
}

/// Returns a pseudo-random integer in `[lo, hi)` (returns `lo` if `hi <= lo`).
pub fn rng_range(mut r: Rng, lo: int, hi: int) -> int {
    if hi <= lo { return lo }
    let span = hi - lo
    if span < 0 {
        // Wider than half of all integers: at least every second draw fits
        mut w = rng_next_u64(r)
        while w < lo || w >= hi { w = rng_next_u64(r) }
        return w
    }
    let v = rng_next_u64(r) & 9223372036854775807
    return lo + (v % span)
}

/// Returns a uniform pseudo-random float in `[0.0, 1.0)`.
pub fn rng_next_f64(mut r: Rng) -> float {
    let bits = _lshr64(rng_next_u64(r), 11)
    return float(bits) / 9007199254740992.0
}

/// Shuffles `a[0..n]` in-place using Fisher-Yates.
pub fn rng_shuffle_i64(mut r: Rng, mut a: i64_buf, n0: int) -> int {
    mut n = n0
    if n > len(a) { n = len(a) }
    if n <= 1 { return 0 }
    mut i = n - 1
    while i > 0 {
        let j = rng_range(r, 0, i + 1)
        let tmp = a[i]
        a[i] = a[j]
        a[j] = tmp
        i -= 1
    }
    return 0
}

// ===========================================================================
// POSIX Path Manipulation (#269)
// ===========================================================================

/// Returns `1` if `p` starts with `'/'`.
pub fn path_is_abs(p: str) -> int {
    let n = len(p)
    if n == 0 { return 0 }
    mut b = u8_buf(n)
    u8_write_str(b, 0, p)
    if b[0] == 47 { return 1 }
    return 0
}

/// Joins two path segments without duplicating `'/'`.
pub fn path_join(a: str, b: str) -> str {
    let na = len(a)
    let nb = len(b)
    if nb == 0 { return a }
    if na == 0 || path_is_abs(b) != 0 { return b }
    mut ba = u8_buf(na)
    u8_write_str(ba, 0, a)
    mut bb = bytes_buf_with_cap(na + nb + 1)
    bytes_buf_push_str(bb, a)
    if ba[na - 1] != 47 {
        bytes_buf_push_u8(bb, 47)
    }
    bytes_buf_push_str(bb, b)
    return bytes_buf_to_str(bb)
}

/// Returns parent directory of `p` (`"/"` for root, `"."` if no `'/'`).
pub fn path_dirname(p: str) -> str {
    let n = len(p)
    if n == 0 { return "." }
    mut b = u8_buf(n)
    u8_write_str(b, 0, p)
    mut end = n
    while end > 1 && b[end - 1] == 47 { end -= 1 }
    if end == 1 && b[0] == 47 { return "/" }
    mut s = end - 1
    while s >= 0 && b[s] != 47 { s -= 1 }
    if s < 0 { return "." }
    while s > 1 && b[s - 1] == 47 { s -= 1 }
    if s == 0 { return "/" }
    return str_from_u8(b, 0, s)
}

/// Returns final path component of `p` (`"/"` for root).
pub fn path_basename(p: str) -> str {
    let n = len(p)
    if n == 0 { return "" }
    mut b = u8_buf(n)
    u8_write_str(b, 0, p)
    mut end = n
    while end > 1 && b[end - 1] == 47 { end -= 1 }
    if end == 1 && b[0] == 47 { return "/" }
    mut s = end - 1
    while s >= 0 && b[s] != 47 { s -= 1 }
    return str_from_u8(b, s + 1, end - (s + 1))
}

/// Returns extension after the last `'.'` in the basename (ignoring leading dot).
pub fn path_extension(p: str) -> str {
    let base = path_basename(p)
    let n = len(base)
    if n <= 1 { return "" }
    mut b = u8_buf(n)
    u8_write_str(b, 0, base)
    mut i = n - 1
    while i > 0 {
        if b[i] == 46 {
            if i == n - 1 { return "" }
            return str_from_u8(b, i + 1, n - (i + 1))
        }
        i -= 1
    }
    return ""
}

/// Returns basename without its final `.ext` suffix (preserving leading dot).
pub fn path_stem(p: str) -> str {
    let base = path_basename(p)
    let n = len(base)
    if n <= 1 { return base }
    mut b = u8_buf(n)
    u8_write_str(b, 0, base)
    mut i = n - 1
    while i > 0 {
        if b[i] == 46 {
            return str_from_u8(b, 0, i)
        }
        i -= 1
    }
    return base
}

/// Lexically normalizes POSIX path `p` (collapses `//`, strips `.`, resolves `..`).
pub fn path_normalize(p: str) -> str {
    let n = len(p)
    if n == 0 { return "." }
    mut b = u8_buf(n)
    u8_write_str(b, 0, p)
    mut is_abs = 0
    if b[0] == 47 { is_abs = 1 }
    mut seg_off = i64_buf(n + 1)
    mut seg_len = i64_buf(n + 1)
    mut seg_is_dd = u8_buf(n + 1)
    mut depth = 0
    mut i = 0
    while i < n {
        while i < n && b[i] == 47 { i += 1 }
        if i >= n { break }
        let start = i
        while i < n && b[i] != 47 { i += 1 }
        let sl = i - start
        if sl == 1 && b[start] == 46 {
            // skip "."
        } else if sl == 2 && b[start] == 46 && b[start + 1] == 46 {
            if depth > 0 && seg_is_dd[depth - 1] == 0 {
                depth -= 1
            } else if is_abs == 0 {
                seg_off[depth] = start
                seg_len[depth] = sl
                seg_is_dd[depth] = 1
                depth += 1
            }
        } else {
            seg_off[depth] = start
            seg_len[depth] = sl
            seg_is_dd[depth] = 0
            depth += 1
        }
    }
    if depth == 0 {
        if is_abs != 0 { return "/" }
        return "."
    }
    mut out = bytes_buf_with_cap(n + 2)
    if is_abs != 0 { bytes_buf_push_u8(out, 47) }
    mut k = 0
    while k < depth {
        if k > 0 { bytes_buf_push_u8(out, 47) }
        bytes_buf_push_bytes(out, b, seg_off[k], seg_len[k])
        k += 1
    }
    return bytes_buf_to_str(out)
}

// ===========================================================================
// String Formatting, Splitting & Padding (#270)
// ===========================================================================

/// Replaces all non-overlapping occurrences of `from` in `s` with `to`.
pub fn str_replace(s: str, from: str, to: str) -> str {
    let ns = len(s)
    let nf = len(from)
    if nf == 0 || nf > ns { return s }
    mut bs = u8_buf(ns)
    u8_write_str(bs, 0, s)
    mut out = bytes_buf_with_cap(ns)
    mut i = 0
    while i < ns {
        if i + nf <= ns && u8_eq(bs, i, nf, from) != 0 {
            bytes_buf_push_str(out, to)
            i += nf
        } else {
            bytes_buf_push_u8(out, bs[i] & 255)
            i += 1
        }
    }
    return bytes_buf_to_str(out)
}

/// Counts parts when splitting `s` by `sep` (returns `1` if `sep` is empty).
pub fn str_split_count(s: str, sep: str) -> int {
    let ns = len(s)
    let np = len(sep)
    if np == 0 || np > ns { return 1 }
    mut bs = u8_buf(ns)
    u8_write_str(bs, 0, s)
    mut cnt = 1
    mut i = 0
    while i + np <= ns {
        if u8_eq(bs, i, np, sep) != 0 {
            cnt += 1
            i += np
        } else {
            i += 1
        }
    }
    return cnt
}

/// Returns the 0-based `idx`-th part of `s` split by `sep`, or `""` if out of range.
pub fn str_split_get(s: str, sep: str, idx: int) -> str {
    if idx < 0 { return "" }
    let ns = len(s)
    let np = len(sep)
    if np == 0 {
        if idx == 0 { return s }
        return ""
    }
    mut bs = u8_buf(ns)
    u8_write_str(bs, 0, s)
    mut cur = 0
    mut start = 0
    mut i = 0
    while i + np <= ns {
        if u8_eq(bs, i, np, sep) != 0 {
            if cur == idx { return str_from_u8(bs, start, i - start) }
            cur += 1
            i += np
            start = i
        } else {
            i += 1
        }
    }
    if cur == idx { return str_from_u8(bs, start, ns - start) }
    return ""
}

/// Splits `s` by `sep` into all its parts in one pass. An empty `sep` gives `s` alone.
pub fn str_split(s: str, sep: str) -> Vec<str> {
    mut parts = vec_new("")
    let ns = len(s)
    let np = len(sep)
    if np == 0 { parts.push(s); return parts }
    mut b = u8_buf(ns + 1)
    if ns > 0 { u8_write_str(b, 0, s) }
    mut start = 0
    mut i = 0
    while i + np <= ns {
        if u8_eq(b, i, np, sep) != 0 {
            parts.push(str_from_u8(b, start, i - start))
            i += np
            start = i
        } else {
            i += 1
        }
    }
    parts.push(str_from_u8(b, start, ns - start))
    return parts
}

/// Pads `s` on the left with `pad_byte` up to byte length `width`.
pub fn str_pad_left(s: str, width: int, pad_byte: int) -> str {
    let n = len(s)
    if width <= n { return s }
    mut bb = bytes_buf_with_cap(width)
    mut i = 0
    while i < width - n {
        bytes_buf_push_u8(bb, pad_byte)
        i += 1
    }
    bytes_buf_push_str(bb, s)
    return bytes_buf_to_str(bb)
}

/// Pads `s` on the right with `pad_byte` up to byte length `width`.
pub fn str_pad_right(s: str, width: int, pad_byte: int) -> str {
    let n = len(s)
    if width <= n { return s }
    mut bb = bytes_buf_with_cap(width)
    bytes_buf_push_str(bb, s)
    mut i = 0
    while i < width - n {
        bytes_buf_push_u8(bb, pad_byte)
        i += 1
    }
    return bytes_buf_to_str(bb)
}

/// Formats 64-bit integer `v` as lowercase hexadecimal with `"0x"` prefix.
pub fn str_format_hex(v: int) -> str {
    if v == 0 { return "0x0" }
    mut tmp = u8_buf(20)
    mut x = v
    mut n = 0
    while x != 0 {
        tmp[n] = _hex_digit(x & 15, 0)
        n += 1
        x = _lshr64(x, 4)
    }
    mut bb = bytes_buf_with_cap(n + 2)
    bytes_buf_push_str(bb, "0x")
    mut i = n - 1
    while i >= 0 {
        bytes_buf_push_u8(bb, tmp[i] & 255)
        i -= 1
    }
    return bytes_buf_to_str(bb)
}

// ===========================================================================
// RFC 4180 CSV Escaper & Line Parser (#272)
// ===========================================================================

/// Escapes `s` per RFC 4180 (quotes and doubles `"` iff `,`, `"`, LF, or CR present).
pub fn csv_escape_field(s: str) -> str {
    let n = len(s)
    if n == 0 { return "" }
    mut b = u8_buf(n)
    u8_write_str(b, 0, s)
    mut need_q = 0
    mut i = 0
    while i < n {
        let c = b[i] & 255
        if c == 44 || c == 34 || c == 10 || c == 13 { need_q = 1; break }
        i += 1
    }
    if need_q == 0 { return s }
    mut bb = bytes_buf_with_cap(n + 4)
    bytes_buf_push_u8(bb, 34)
    i = 0
    while i < n {
        let c = b[i] & 255
        if c == 34 {
            bytes_buf_push_u8(bb, 34)
            bytes_buf_push_u8(bb, 34)
        } else {
            bytes_buf_push_u8(bb, c)
        }
        i += 1
    }
    bytes_buf_push_u8(bb, 34)
    return bytes_buf_to_str(bb)
}

/// Counts fields in a single RFC 4180 CSV record line (quote-aware).
pub fn csv_field_count(line: str) -> int {
    let n = len(line)
    if n == 0 { return 1 }
    mut b = u8_buf(n)
    u8_write_str(b, 0, line)
    mut cnt = 1
    mut in_q = 0
    mut i = 0
    while i < n {
        let c = b[i] & 255
        if in_q != 0 {
            if c == 34 {
                if i + 1 < n && (b[i + 1] & 255) == 34 { i += 1 }
                else { in_q = 0 }
            }
        } else {
            if c == 34 { in_q = 1 }
            else if c == 44 { cnt += 1 }
        }
        i += 1
    }
    return cnt
}

// Reads one field of `b` from `i` and returns the position of the comma after it
// or `n`. Its text goes to `out` when `keep` is 1.
fn _csv_field(b: u8_buf, n: int, start: int, mut out: BytesBuf, keep: int) -> int {
    mut i = start
    if i < n && (b[i] & 255) == 34 {
        i += 1
        while i < n {
            let c = b[i] & 255
            if c == 34 {
                if i + 1 >= n || (b[i + 1] & 255) != 34 { i += 1; break }
                i += 1
            }
            if keep != 0 { bytes_buf_push_u8(out, c) }
            i += 1
        }
        while i < n && (b[i] & 255) != 44 { i += 1 }
        return i
    }
    while i < n && (b[i] & 255) != 44 {
        if keep != 0 { bytes_buf_push_u8(out, b[i] & 255) }
        i += 1
    }
    return i
}

/// Extracts the 0-based `idx`-th field from an RFC 4180 CSV line (unquoting `""` -> `"`).
/// To read all fields use `csv_fields`, which scans the line once.
pub fn csv_get_field(line: str, idx: int) -> str {
    if idx < 0 { return "" }
    let n = len(line)
    mut b = u8_buf(n + 1)
    if n > 0 { u8_write_str(b, 0, line) }
    mut out = bytes_buf_new()
    mut i = 0
    for k in 0..idx {
        i = _csv_field(b, n, i, out, 0) + 1
        if i > n { return "" }
    }
    _csv_field(b, n, i, out, 1)
    return bytes_buf_to_str(out)
}

/// Splits an RFC 4180 CSV line into all its fields in one pass (unquoting `""` -> `"`).
pub fn csv_fields(line: str) -> Vec<str> {
    let n = len(line)
    mut b = u8_buf(n + 1)
    if n > 0 { u8_write_str(b, 0, line) }
    mut fields = vec_new("")
    mut out = bytes_buf_new()
    mut i = 0
    while i <= n {
        out.len = 0
        i = _csv_field(b, n, i, out, 1) + 1
        fields.push(bytes_buf_to_str(out))
    }
    return fields
}

// ===========================================================================
// CLI Flag Helpers (#273)
// ===========================================================================

/// Returns `1` if `arg` is a short/long CLI flag (`-x`, `--name`, `--k=v`).
pub fn cli_is_flag(arg: str) -> int {
    let n = len(arg)
    if n < 2 { return 0 }
    mut b = u8_buf(n)
    u8_write_str(b, 0, arg)
    if b[0] != 45 { return 0 }
    if n == 2 && b[1] == 45 { return 0 }
    return 1
}

/// Extracts flag name (`"--port=8080"` -> `"port"`, `"-v"` -> `"v"`, positional -> `""`).
pub fn cli_flag_name(arg: str) -> str {
    if cli_is_flag(arg) == 0 { return "" }
    let n = len(arg)
    mut b = u8_buf(n)
    u8_write_str(b, 0, arg)
    mut start = 1
    if n >= 3 && b[1] == 45 { start = 2 }
    mut end = start
    while end < n && b[end] != 61 { end += 1 }
    return str_from_u8(b, start, end - start)
}

/// Extracts flag inline value (`"--port=8080"` -> `"8080"`, otherwise `""`).
pub fn cli_flag_val(arg: str) -> str {
    if cli_is_flag(arg) == 0 { return "" }
    let n = len(arg)
    mut b = u8_buf(n)
    u8_write_str(b, 0, arg)
    mut i = 0
    while i < n {
        if b[i] == 61 {
            return str_from_u8(b, i + 1, n - (i + 1))
        }
        i += 1
    }
    return ""
}

// ===========================================================================
// RFC 3986 URL Percent-Encoding / Decoding (#274)
// ===========================================================================

fn _url_is_unreserved(c: int) -> int {
    if c >= 65 && c <= 90 { return 1 }
    if c >= 97 && c <= 122 { return 1 }
    if c >= 48 && c <= 57 { return 1 }
    if c == 45 || c == 95 || c == 46 || c == 126 { return 1 }
    return 0
}

/// Percent-encodes `s` per RFC 3986 using uppercase `%XX` for non-unreserved bytes.
pub fn url_encode(s: str) -> str {
    let n = len(s)
    if n == 0 { return "" }
    mut b = u8_buf(n)
    u8_write_str(b, 0, s)
    mut out = bytes_buf_with_cap(n * 2)
    mut i = 0
    while i < n {
        let c = b[i] & 255
        if _url_is_unreserved(c) != 0 {
            bytes_buf_push_u8(out, c)
        } else {
            bytes_buf_push_u8(out, 37)
            bytes_buf_push_u8(out, _hex_digit(c >> 4, 1))
            bytes_buf_push_u8(out, _hex_digit(c, 1))
        }
        i += 1
    }
    return bytes_buf_to_str(out)
}

/// Decodes RFC 3986 `%XX` sequences in `s`. Sets `out_ok[0] = 1` on success, `0` on invalid `%`.
pub fn url_decode(s: str, mut out_ok: i64_buf) -> str {
    out_ok[0] = 0
    let n = len(s)
    if n == 0 { out_ok[0] = 1; return "" }
    mut b = u8_buf(n)
    u8_write_str(b, 0, s)
    mut out = bytes_buf_with_cap(n)
    mut i = 0
    while i < n {
        let c = b[i] & 255
        if c == 37 {
            if i + 2 >= n { return "" }
            let hi = _hex_nibble(b[i + 1] & 255)
            let lo = _hex_nibble(b[i + 2] & 255)
            if hi < 0 || lo < 0 { return "" }
            bytes_buf_push_u8(out, (hi << 4) + lo)
            i += 3
        } else {
            bytes_buf_push_u8(out, c)
            i += 1
        }
    }
    out_ok[0] = 1
    return bytes_buf_to_str(out)
}

