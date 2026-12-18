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

    /// Creates an iterator over live `(key, val)` entries in `self`.
    ///
    /// ## Params
    /// - `self: Map<K, V>` — target map
    ///
    /// ## Returns
    /// - `MapIter<K, V>` — iterator yielding `MapEntry<K, V>` values
    fn iter(self) -> MapIter<K, V> {
        mut i = 0
        while i < self.cap && self.states[i] != 1 { i += 1 }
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

    /// Creates an iterator over all unique elements stored in `self`.
    ///
    /// ## Params
    /// - `self: Set<T>` — target set
    ///
    /// ## Returns
    /// - `SetIter<T>` — iterator positioned at the first occupied slot
    fn iter(self) -> SetIter<T> {
        mut i = 0
        while i < self.cap && self.states[i] != 1 { i += 1 }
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
        while self.idx < self.cap && self.states[self.idx] != 1 { self.idx += 1 }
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
        while self.idx < self.cap && self.states[self.idx] != 1 { self.idx += 1 }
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
        mut i = 0
        while i < self.len {
            let idx = (self.head + i) % self.cap
            nd[i] = self.data[idx]
            i += 1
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
        if self.len >= self.cap { self.grow() }
        let tail = (self.head + self.len) % self.cap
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
        if self.len >= self.cap { self.grow() }
        self.head = (self.head - 1 + self.cap) % self.cap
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
        let idx = (self.head + self.len) % self.cap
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
        self.head = (self.head + 1) % self.cap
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
        let idx = (self.head + self.len - 1) % self.cap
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
        let idx = (self.head + self.pos) % self.cap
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

