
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
