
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
