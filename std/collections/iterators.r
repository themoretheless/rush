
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
