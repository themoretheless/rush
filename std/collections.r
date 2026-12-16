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
    /// - `int` — resulting capacity after reservation
    fn reserve(mut self, need: int) -> int {
        if need <= self.cap { return self.cap }
        mut nc = self.cap
        if nc < 4 { nc = 4 }
        while nc < need { nc = nc * 2 }
        mut nd = array(nc, self.zero)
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
    /// - `int` — new length of `self`
    fn push(mut self, mut val: T) -> int {
        self.reserve(self.len + 1)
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
        mut nc = new_cap
        if nc < 8 { nc = 8 }
        mut ns = u8_buf(nc)
        mut nk = array(nc, self.zero_k)
        mut nv = array(nc, self.zero_v)
        let mask = nc - 1
        mut i = 0
        while i < self.cap {
            if self.states[i] == 1 {
                mut k = self.keys[i]
                mut val = self.vals[i]
                mut idx = hash(k) & mask
                while ns[idx] == 1 {
                    idx = (idx + 1) & mask
                }
                ns[idx] = 1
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
    /// - `int` — `1` if `key` was inserted, `0` if existing entry was overwritten
    fn insert(mut self, mut key: K, mut val: V) -> int {
        if (self.used + 1) * 10 >= self.cap * 7 {
            if self.len * 2 < self.cap {
                self.rehash(self.cap)
            } else {
                self.rehash(self.cap * 2)
            }
        }
        let mask = self.cap - 1
        mut idx = hash(key) & mask
        mut first_tomb = -1
        while 1 {
            let st = self.states[idx]
            if st == 0 {
                mut dst = idx
                if first_tomb >= 0 { dst = first_tomb }
                if self.states[dst] == 0 { self.used += 1 }
                self.states[dst] = 1
                self.keys[dst] = key
                self.vals[dst] = val
                self.len += 1
                return 1
            }
            if st == 1 {
                if eq(self.keys[idx], key) {
                    self.vals[idx] = val
                    return 0
                }
            } else {
                if first_tomb < 0 { first_tomb = idx }
            }
            idx = (idx + 1) & mask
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
        mut idx = hash(key) & mask
        mut step = 0
        while step < self.cap {
            let st = self.states[idx]
            if st == 0 { return 0 }
            if st == 1 && eq(self.keys[idx], key) { return 1 }
            idx = (idx + 1) & mask
            step += 1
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
        mut idx = hash(key) & mask
        mut step = 0
        while step < self.cap {
            let st = self.states[idx]
            if st == 0 { return fallback }
            if st == 1 && eq(self.keys[idx], key) { return self.vals[idx] }
            idx = (idx + 1) & mask
            step += 1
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
        mut idx = hash(key) & mask
        mut step = 0
        while step < self.cap {
            let st = self.states[idx]
            if st == 0 { return 0 }
            if st == 1 && eq(self.keys[idx], key) {
                self.states[idx] = 2
                self.keys[idx] = self.zero_k
                self.vals[idx] = self.zero_v
                self.len -= 1
                return 1
            }
            idx = (idx + 1) & mask
            step += 1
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
        self.states = u8_buf(self.cap)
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
            if self.states[i] == 1 {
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
            if self.states[i] == 1 {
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
        mut nc = new_cap
        if nc < 8 { nc = 8 }
        mut ns = u8_buf(nc)
        mut nk = array(nc, self.zero)
        let mask = nc - 1
        mut i = 0
        while i < self.cap {
            if self.states[i] == 1 {
                mut k = self.keys[i]
                mut idx = hash(k) & mask
                while ns[idx] == 1 {
                    idx = (idx + 1) & mask
                }
                ns[idx] = 1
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
    /// - `int` — `1` if added, `0` if already present
    fn insert(mut self, mut key: T) -> int {
        if (self.used + 1) * 10 >= self.cap * 7 {
            if self.len * 2 < self.cap {
                self.rehash(self.cap)
            } else {
                self.rehash(self.cap * 2)
            }
        }
        let mask = self.cap - 1
        mut idx = hash(key) & mask
        mut first_tomb = -1
        while 1 {
            let st = self.states[idx]
            if st == 0 {
                mut dst = idx
                if first_tomb >= 0 { dst = first_tomb }
                if self.states[dst] == 0 { self.used += 1 }
                self.states[dst] = 1
                self.keys[dst] = key
                self.len += 1
                return 1
            }
            if st == 1 {
                if eq(self.keys[idx], key) { return 0 }
            } else {
                if first_tomb < 0 { first_tomb = idx }
            }
            idx = (idx + 1) & mask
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
        mut idx = hash(key) & mask
        mut step = 0
        while step < self.cap {
            let st = self.states[idx]
            if st == 0 { return 0 }
            if st == 1 && eq(self.keys[idx], key) { return 1 }
            idx = (idx + 1) & mask
            step += 1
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
        mut idx = hash(key) & mask
        mut step = 0
        while step < self.cap {
            let st = self.states[idx]
            if st == 0 { return 0 }
            if st == 1 && eq(self.keys[idx], key) {
                self.states[idx] = 2
                self.keys[idx] = self.zero
                self.len -= 1
                return 1
            }
            idx = (idx + 1) & mask
            step += 1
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
        self.states = u8_buf(self.cap)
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
            if self.states[i] == 1 {
                out[oi] = self.keys[i]
                oi += 1
            }
            i += 1
        }
        return out
    }
}
