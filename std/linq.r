//! Pipe-friendly .NET 11 LINQ query operators for `Vec<T>`, built on `collections` and `result`.

/// # Unary Functor Trait (`Fn1<A, R>`)
///
/// Monomorphized single-argument predicate or projection function object.
trait Fn1<A, R> {
    /// Applies the function to `a`.
    ///
    /// ## Params
    /// - `self` — functor instance
    /// - `a: A` — input value
    ///
    /// ## Returns
    /// - `R` — computed result
    fn call(self, a: A) -> R
}

/// # Binary Functor Trait (`Fn2<A, B, R>`)
///
/// Monomorphized two-argument accumulator or combiner function object.
trait Fn2<A, B, R> {
    /// Applies the function to `(a, b)`.
    ///
    /// ## Params
    /// - `self` — functor instance
    /// - `a: A` — first input (e.g. accumulator)
    /// - `b: B` — second input (e.g. element)
    ///
    /// ## Returns
    /// - `R` — combined result
    fn call(self, a: A, b: B) -> R
}

/// # Sequence Expansion Trait (`FnMany<T, U>`)
///
/// Monomorphized expansion functor mapping an element `T` to `Vec<U>` for `select_many`.
trait FnMany<T, U> {
    /// Expands `a` into a vector of `U`.
    ///
    /// ## Params
    /// - `self` — functor instance
    /// - `a: T` — input element
    ///
    /// ## Returns
    /// - `Vec<U>` — expanded sequence
    fn expand(self, a: T) -> Vec<U>
}

/// # Group/Chunk Forward Iterator (`GroupIter<T>`)
///
/// Forward cursor iterating elements of a `Group<K, V>` or `Chunk<T>` snapshot.
///
/// ## Fields
/// - `data: readonly T[]` — underlying read-only array storage
/// - `idx: int` — next element index
/// - `len: int` — element count
/// - `zero: T` — sentinel default
struct GroupIter<T> { data: readonly T[], idx: int, len: int, zero: T }

impl<T> GroupIter<T> {
    /// Returns `1` if more elements remain.
    ///
    /// ## Params
    /// - `self: GroupIter<T>` — cursor
    ///
    /// ## Returns
    /// - `int` — `1` if next exists, `0` otherwise
    fn has_next(self) -> int {
        if self.idx < self.len { return 1 }
        return 0
    }

    /// Advances the cursor and returns the next element.
    ///
    /// ## Params
    /// - `self: GroupIter<T>` — mutable cursor
    ///
    /// ## Returns
    /// - `T` — next element or `self.zero`
    fn next(mut self) -> T {
        if self.idx >= self.len { return self.zero }
        mut out = self.data[self.idx]
        self.idx += 1
        return out
    }
}

/// # Keyed Element Group (`Group<K, V>`)
///
/// Immutable group of elements sharing a common key produced by `group_by`.
///
/// ## Fields
/// - `key: K` — grouping key
/// - `data: readonly V[]` — grouped element array
/// - `len: int` — number of elements in the group
/// - `zero: V` — sentinel default
readonly struct Group<K, V> { pub key: K, data: readonly V[], len: int, zero: V }

impl<K, V> Group<K, V> {
    /// Returns the number of elements in the group.
    ///
    /// ## Params
    /// - `self: Group<K, V>` — target group
    ///
    /// ## Returns
    /// - `int` — group element count
    fn len(self) -> int { return self.len }

    /// Reads the element at index `i` (or `self.zero` if out of bounds).
    ///
    /// ## Params
    /// - `self: Group<K, V>` — target group
    /// - `i: int` — zero-based index
    ///
    /// ## Returns
    /// - `V` — element at `i`
    fn get(self, i: int) -> V {
        if i < 0 || i >= self.len { return self.zero }
        return self.data[i]
    }

    /// Returns a forward iterator over the elements of `self`.
    ///
    /// ## Params
    /// - `self: Group<K, V>` — target group
    ///
    /// ## Returns
    /// - `GroupIter<V>` — forward iterator
    fn iter(self) -> GroupIter<V> {
        mut d = array(1, self.zero)
        mut z = d[0]
        return GroupIter<V> { data: self.data, idx: 0, len: self.len, zero: z }
    }

    /// Copies group elements into a new mutable `Vec<V>`.
    ///
    /// ## Params
    /// - `self: Group<K, V>` — target group
    ///
    /// ## Returns
    /// - `Vec<V>` — copied vector
    fn to_vec(self) -> Vec<V> {
        mut d = array(1, self.zero)
        mut z = d[0]
        mut out = vec_with_cap(self.len, z)
        mut i = 0
        while i < self.len {
            mut item = self.data[i]
            out.push(item)
            i += 1
        }
        return out
    }
}

/// # Fixed-Size Slice Chunk (`Chunk<T>`)
///
/// Immutable slice chunk yielded by `chunk`.
///
/// ## Fields
/// - `data: readonly T[]` — chunk element array
/// - `len: int` — number of elements in this chunk
/// - `zero: T` — sentinel default
readonly struct Chunk<T> { data: readonly T[], len: int, zero: T }

impl<T> Chunk<T> {
    /// Returns the number of elements in the chunk.
    ///
    /// ## Params
    /// - `self: Chunk<T>` — target chunk
    ///
    /// ## Returns
    /// - `int` — chunk element count
    fn len(self) -> int { return self.len }

    /// Reads the element at index `i` (or `self.zero` if out of bounds).
    ///
    /// ## Params
    /// - `self: Chunk<T>` — target chunk
    /// - `i: int` — zero-based index
    ///
    /// ## Returns
    /// - `T` — element at `i`
    fn get(self, i: int) -> T {
        if i < 0 || i >= self.len { return self.zero }
        return self.data[i]
    }

    /// Returns a forward iterator over elements in `self`.
    ///
    /// ## Params
    /// - `self: Chunk<T>` — target chunk
    ///
    /// ## Returns
    /// - `GroupIter<T>` — forward iterator
    fn iter(self) -> GroupIter<T> {
        mut d = array(1, self.zero)
        mut z = d[0]
        return GroupIter<T> { data: self.data, idx: 0, len: self.len, zero: z }
    }

    /// Copies chunk elements into a new mutable `Vec<T>`.
    ///
    /// ## Params
    /// - `self: Chunk<T>` — target chunk
    ///
    /// ## Returns
    /// - `Vec<T>` — copied vector
    fn to_vec(self) -> Vec<T> {
        mut d = array(1, self.zero)
        mut z = d[0]
        mut out = vec_with_cap(self.len, z)
        mut i = 0
        while i < self.len {
            mut item = self.data[i]
            out.push(item)
            i += 1
        }
        return out
    }
}

/// # Key Occurrence Count (`KeyCount<K>`)
///
/// Key and frequency pair produced by `count_by`.
///
/// ## Fields
/// - `key: K` — grouped key
/// - `count: int` — occurrence count
readonly struct KeyCount<K> { pub key: K, pub count: int }

/// # Keyed Aggregate Result (`KeyAgg<K, A>`)
///
/// Key and accumulated value pair produced by `aggregate_by`.
///
/// ## Fields
/// - `key: K` — grouped key
/// - `value: A` — accumulated result
readonly struct KeyAgg<K, A> { pub key: K, pub value: A }

/// # Inner Join / Zip Pair (`JoinPair<A, B>`)
///
/// Paired elements from `join` or `zip`.
///
/// ## Fields
/// - `left: A` — element from left sequence
/// - `right: B` — element from right sequence
readonly struct JoinPair<A, B> { pub left: A, pub right: B }

/// # Left Outer Join Pair (`LeftJoinPair<A, B>`)
///
/// Element from left sequence paired with optional matching right element (`left_join`).
///
/// ## Fields
/// - `left: A` — left element
/// - `right: Option<B>` — matching right element or `Option.None`
readonly struct LeftJoinPair<A, B> { pub left: A, pub right: Option<B> }

/// # Right Outer Join Pair (`RightJoinPair<A, B>`)
///
/// Optional matching left element paired with right element (`right_join`).
///
/// ## Fields
/// - `left: Option<A>` — matching left element or `Option.None`
/// - `right: B` — right element
readonly struct RightJoinPair<A, B> { pub left: Option<A>, pub right: B }

/// # Group Join Item (`GroupJoinItem<A, B>`)
///
/// Outer left element paired with all matching right elements (`group_join`).
///
/// ## Fields
/// - `left: A` — left element
/// - `data: readonly B[]` — matching right elements array
/// - `len: int` — number of matching right elements
/// - `zero: B` — sentinel default
readonly struct GroupJoinItem<A, B> { pub left: A, data: readonly B[], len: int, zero: B }

impl<A, B> GroupJoinItem<A, B> {
    /// Returns the number of matching right elements.
    ///
    /// ## Params
    /// - `self: GroupJoinItem<A, B>` — group join item
    ///
    /// ## Returns
    /// - `int` — match count
    fn len(self) -> int { return self.len }

    /// Reads the matching right element at index `i` (or `self.zero` if out of bounds).
    ///
    /// ## Params
    /// - `self: GroupJoinItem<A, B>` — group join item
    /// - `i: int` — zero-based index
    ///
    /// ## Returns
    /// - `B` — matched element at `i`
    fn get(self, i: int) -> B {
        if i < 0 || i >= self.len { return self.zero }
        return self.data[i]
    }

    /// Returns a forward iterator over the matching right elements.
    ///
    /// ## Params
    /// - `self: GroupJoinItem<A, B>` — group join item
    ///
    /// ## Returns
    /// - `GroupIter<B>` — forward iterator
    fn iter(self) -> GroupIter<B> {
        mut d = array(1, self.zero)
        mut z = d[0]
        return GroupIter<B> { data: self.data, idx: 0, len: self.len, zero: z }
    }

    /// Copies matching right elements into a new mutable `Vec<B>`.
    ///
    /// ## Params
    /// - `self: GroupJoinItem<A, B>` — group join item
    ///
    /// ## Returns
    /// - `Vec<B>` — copied vector
    fn to_vec(self) -> Vec<B> {
        mut d = array(1, self.zero)
        mut z = d[0]
        mut out = vec_with_cap(self.len, z)
        mut i = 0
        while i < self.len {
            mut item = self.data[i]
            out.push(item)
            i += 1
        }
        return out
    }
}

/// # Join Query Builder (`JoinBuilder<A, B>`)
///
/// Fluent builder pairing left and right sequences for `join_inner`, `join_left`, `join_right`, or `join_group`.
///
/// ## Fields
/// - `left: readonly A[]` — left sequence snapshot
/// - `left_len: int` — left element count
/// - `zero_a: A` — left sentinel default
/// - `right: readonly B[]` — right sequence snapshot
/// - `right_len: int` — right element count
/// - `zero_b: B` — right sentinel default
struct JoinBuilder<A, B> {
    left: readonly Vec<A>,
    right: readonly Vec<B>
}

/// # Multi-Key Order Builder (`OrderBuilder<T>`)
///
/// Fluent builder supporting chained stable primary and secondary sort keys (`then_by_*`) before `order_to_vec`.
///
/// ## Fields
/// - `data: T[]` — element buffer
/// - `ranks: i64_buf` — equivalence class ranks from previous sort keys
/// - `len: int` — element count
/// - `zero: T` — sentinel default
struct OrderBuilder<T> { data: T[], ranks: i64_buf, len: int, zero: T }

/// # Indexed Element (`IndexedItem<T>`)
///
/// Zero-based index paired with an element (`index`).
///
/// ## Fields
/// - `index: int` — zero-based position
/// - `item: T` — element value
readonly struct IndexedItem<T> { pub index: int, pub item: T }

/// # Filter Elements (`where_vec`)
///
/// Filters elements of `v` where `pred.call(item) != 0`.
///
/// ## Params
/// - `v: Vec<T>` — source vector
/// - `pred: F` — predicate functor (`Fn1<T, int>`)
///
/// ## Returns
/// - `Vec<T>` — filtered elements in original order
pub fn where_vec<T, F: Fn1<T, int>>(v: Vec<T>, pred: F) -> Vec<T> {
    mut z = v.get(-1)
    mut out = vec_new(z)
    mut i = 0
    let n = v.len()
    while i < n {
        mut item = v.get(i)
        if pred.call(item) != 0 { out.push(item) }
        i += 1
    }
    return out
}

/// # Project Elements (`select`)
///
/// Maps each element of `v` via `sel.call(item)`.
///
/// ## Params
/// - `v: Vec<T>` — source vector
/// - `sel: F` — projection functor (`Fn1<T, U>`)
/// - `zero_u: U` — sentinel default for `Vec<U>`
///
/// ## Returns
/// - `Vec<U>` — projected elements
pub fn select<T, U, F: Fn1<T, U>>(v: Vec<T>, sel: F, mut zero_u: U) -> Vec<U> {
    let n = v.len()
    mut out = vec_with_cap(n, zero_u)
    mut i = 0
    while i < n {
        mut mapped = sel.call(v.get(i))
        out.push(mapped)
        i += 1
    }
    return out
}

/// # Flatten Projection (`select_many`)
///
/// Maps each element of `v` to a `Vec<U>` and concatenates the results.
///
/// ## Params
/// - `v: Vec<T>` — source vector
/// - `sel: F` — expansion functor (`FnMany<T, U>`)
/// - `zero_u: U` — sentinel default for `Vec<U>`
///
/// ## Returns
/// - `Vec<U>` — flattened vector
pub fn select_many<T, U, F: FnMany<T, U>>(v: Vec<T>, sel: F, mut zero_u: U) -> Vec<U> {
    mut out = vec_new(zero_u)
    mut i = 0
    let n = v.len()
    while i < n {
        let sub = sel.expand(v.get(i))
        mut j = 0
        let m = sub.len()
        while j < m {
            mut elem = sub.get(j)
            out.push(elem)
            j += 1
        }
        i += 1
    }
    return out
}

/// # First Element (`first`)
///
/// Returns `Option.Some` with the first element of `v`, or `Option.None` if empty.
///
/// ## Params
/// - `v: Vec<T>` — source vector
///
/// ## Returns
/// - `Option<T>` — first element if present
pub fn first<T>(v: Vec<T>) -> Option<T> {
    if v.len() == 0 { return Option<T>.None }
    return Option<T>.Some(v.get(0))
}

/// # First Matching Element (`first_where`)
///
/// Returns the first element of `v` satisfying `pred.call(item) != 0`.
///
/// ## Params
/// - `v: Vec<T>` — source vector
/// - `pred: F` — predicate functor (`Fn1<T, int>`)
///
/// ## Returns
/// - `Option<T>` — first match or `Option.None`
pub fn first_where<T, F: Fn1<T, int>>(v: Vec<T>, pred: F) -> Option<T> {
    mut i = 0
    let n = v.len()
    while i < n {
        let item = v.get(i)
        if pred.call(item) != 0 { return Option<T>.Some(item) }
        i += 1
    }
    return Option<T>.None
}

/// # Last Element (`last`)
///
/// Returns `Option.Some` with the last element of `v`, or `Option.None` if empty.
///
/// ## Params
/// - `v: Vec<T>` — source vector
///
/// ## Returns
/// - `Option<T>` — last element if present
pub fn last<T>(v: Vec<T>) -> Option<T> {
    let n = v.len()
    if n == 0 { return Option<T>.None }
    return Option<T>.Some(v.get(n - 1))
}

/// # Single Element (`single`)
///
/// Returns `Option.Some(v[0])` iff `v.len() == 1`, otherwise `Option.None`.
///
/// ## Params
/// - `v: Vec<T>` — source vector
///
/// ## Returns
/// - `Option<T>` — sole element when length is `1`
pub fn single<T>(v: Vec<T>) -> Option<T> {
    if v.len() != 1 { return Option<T>.None }
    return Option<T>.Some(v.get(0))
}

/// # Element At Index (`element_at`)
///
/// Safely accesses `v[idx]`, returning `Option.None` when out of bounds.
///
/// ## Params
/// - `v: Vec<T>` — source vector
/// - `idx: int` — zero-based index
///
/// ## Returns
/// - `Option<T>` — element at `idx` or `Option.None`
pub fn element_at<T>(v: Vec<T>, idx: int) -> Option<T> {
    if idx < 0 || idx >= v.len() { return Option<T>.None }
    return Option<T>.Some(v.get(idx))
}

/// # Any Element (`any_vec`)
///
/// Returns `1` if `v` contains at least one element, `0` otherwise.
///
/// ## Params
/// - `v: Vec<T>` — source vector
///
/// ## Returns
/// - `int` — `1` if non-empty, `0` if empty
pub fn any_vec<T>(v: Vec<T>) -> int {
    if v.len() > 0 { return 1 }
    return 0
}

/// # Any Matching Element (`any_where`)
///
/// Returns `1` if any element satisfies `pred`, `0` otherwise.
///
/// ## Params
/// - `v: Vec<T>` — source vector
/// - `pred: F` — predicate functor (`Fn1<T, int>`)
///
/// ## Returns
/// - `int` — `1` if at least one match exists, `0` otherwise
pub fn any_where<T, F: Fn1<T, int>>(v: Vec<T>, pred: F) -> int {
    mut i = 0
    let n = v.len()
    while i < n {
        if pred.call(v.get(i)) != 0 { return 1 }
        i += 1
    }
    return 0
}

/// # All Elements Match (`all_where`)
///
/// Returns `1` if all elements satisfy `pred` (vacuously `1` on empty `v`).
///
/// ## Params
/// - `v: Vec<T>` — source vector
/// - `pred: F` — predicate functor (`Fn1<T, int>`)
///
/// ## Returns
/// - `int` — `1` if all match, `0` otherwise
pub fn all_where<T, F: Fn1<T, int>>(v: Vec<T>, pred: F) -> int {
    mut i = 0
    let n = v.len()
    while i < n {
        if pred.call(v.get(i)) == 0 { return 0 }
        i += 1
    }
    return 1
}

/// # Count Elements (`count_vec`)
///
/// Returns `v.len()`.
///
/// ## Params
/// - `v: Vec<T>` — source vector
///
/// ## Returns
/// - `int` — element count
pub fn count_vec<T>(v: Vec<T>) -> int {
    return v.len()
}

/// # Count Matching Elements (`count_where`)
///
/// Counts elements satisfying `pred`.
///
/// ## Params
/// - `v: Vec<T>` — source vector
/// - `pred: F` — predicate functor (`Fn1<T, int>`)
///
/// ## Returns
/// - `int` — matching element count
pub fn count_where<T, F: Fn1<T, int>>(v: Vec<T>, pred: F) -> int {
    mut cnt = 0
    mut i = 0
    let n = v.len()
    while i < n {
        if pred.call(v.get(i)) != 0 { cnt += 1 }
        i += 1
    }
    return cnt
}

/// # Contains Element (`contains_vec`)
///
/// Checks whether `target` appears in `v` using structural equality (`eq`).
///
/// ## Params
/// - `v: Vec<T>` — source vector
/// - `target: T` — value to find
///
/// ## Returns
/// - `int` — `1` if found, `0` otherwise
pub fn contains_vec<T>(v: Vec<T>, target: T) -> int {
    mut i = 0
    let n = v.len()
    while i < n {
        if eq(v.get(i), target) { return 1 }
        i += 1
    }
    return 0
}

/// # Sequence Equality (`sequence_equal`)
///
/// Checks whether `a` and `b` have equal length and pairwise `eq` elements.
///
/// ## Params
/// - `a: Vec<T>` — first vector
/// - `b: Vec<T>` — second vector
///
/// ## Returns
/// - `int` — `1` if equal, `0` otherwise
pub fn sequence_equal<T>(a: Vec<T>, b: Vec<T>) -> int {
    let n = a.len()
    if n != b.len() { return 0 }
    mut i = 0
    while i < n {
        if !eq(a.get(i), b.get(i)) { return 0 }
        i += 1
    }
    return 1
}

/// # Take Prefix (`take`)
///
/// Returns up to the first `n` elements of `v`.
///
/// ## Params
/// - `v: Vec<T>` — source vector
/// - `n: int` — maximum element count to take
///
/// ## Returns
/// - `Vec<T>` — prefix vector
pub fn take<T>(v: Vec<T>, n: int) -> Vec<T> {
    mut z = v.get(-1)
    mut lim = n
    if lim < 0 { lim = 0 }
    if lim > v.len() { lim = v.len() }
    mut out = vec_with_cap(lim, z)
    mut i = 0
    while i < lim {
        mut item = v.get(i)
        out.push(item)
        i += 1
    }
    return out
}

/// # Skip Prefix (`skip`)
///
/// Skips up to the first `n` elements of `v` and returns the remainder.
///
/// ## Params
/// - `v: Vec<T>` — source vector
/// - `n: int` — number of leading elements to skip
///
/// ## Returns
/// - `Vec<T>` — remaining elements
pub fn skip<T>(v: Vec<T>, n: int) -> Vec<T> {
    mut z = v.get(-1)
    let len = v.len()
    mut start = n
    if start < 0 { start = 0 }
    if start > len { start = len }
    mut out = vec_with_cap(len - start, z)
    mut i = start
    while i < len {
        mut item = v.get(i)
        out.push(item)
        i += 1
    }
    return out
}

/// # Take Suffix (`take_last`)
///
/// Returns up to the last `n` elements of `v`.
///
/// ## Params
/// - `v: Vec<T>` — source vector
/// - `n: int` — maximum trailing count
///
/// ## Returns
/// - `Vec<T>` — suffix vector
pub fn take_last<T>(v: Vec<T>, n: int) -> Vec<T> {
    let len = v.len()
    mut cnt = n
    if cnt < 0 { cnt = 0 }
    if cnt > len { cnt = len }
    return skip(v, len - cnt)
}

/// # Skip Suffix (`skip_last`)
///
/// Omits up to the last `n` elements of `v`.
///
/// ## Params
/// - `v: Vec<T>` — source vector
/// - `n: int` — trailing count to omit
///
/// ## Returns
/// - `Vec<T>` — leading elements
pub fn skip_last<T>(v: Vec<T>, n: int) -> Vec<T> {
    let len = v.len()
    mut cnt = n
    if cnt < 0 { cnt = 0 }
    if cnt > len { cnt = len }
    return take(v, len - cnt)
}

/// # Take While Matching (`take_while`)
///
/// Takes elements from the start of `v` while `pred` returns non-zero.
///
/// ## Params
/// - `v: Vec<T>` — source vector
/// - `pred: F` — predicate functor (`Fn1<T, int>`)
///
/// ## Returns
/// - `Vec<T>` — matching prefix
pub fn take_while<T, F: Fn1<T, int>>(v: Vec<T>, pred: F) -> Vec<T> {
    mut z = v.get(-1)
    mut out = vec_new(z)
    mut i = 0
    let n = v.len()
    while i < n {
        mut item = v.get(i)
        if pred.call(item) == 0 { break }
        out.push(item)
        i += 1
    }
    return out
}

/// # Skip While Matching (`skip_while`)
///
/// Skips leading elements while `pred` returns non-zero and yields the rest.
///
/// ## Params
/// - `v: Vec<T>` — source vector
/// - `pred: F` — predicate functor (`Fn1<T, int>`)
///
/// ## Returns
/// - `Vec<T>` — remaining suffix
pub fn skip_while<T, F: Fn1<T, int>>(v: Vec<T>, pred: F) -> Vec<T> {
    mut z = v.get(-1)
    mut i = 0
    let n = v.len()
    while i < n {
        if pred.call(v.get(i)) == 0 { break }
        i += 1
    }
    mut out = vec_with_cap(n - i, z)
    while i < n {
        mut item = v.get(i)
        out.push(item)
        i += 1
    }
    return out
}

/// # Split Into Chunks (`chunk`)
///
/// Splits `v` into contiguous `Chunk<T>` slices of size at most `size` (clamped to `>= 1`).
///
/// ## Params
/// - `v: Vec<T>` — source vector
/// - `size: int` — chunk size
///
/// ## Returns
/// - `Vec<Chunk<T>>` — vector of chunks
pub fn chunk<T>(v: Vec<T>, size: int) -> Vec<Chunk<T>> {
    mut z = v.get(-1)
    mut d0 = array(1, z)
    mut sz = size
    if sz < 1 { sz = 1 }
    let n = v.len()
    let nchunks = if n > 0 { (n - 1) / sz + 1 } else { 0 }
    mut out = vec_with_cap(nchunks, Chunk<T> { data: d0, len: 0, zero: z })
    mut i = 0
    while i < n {
        mut rem = n - i
        if rem > sz { rem = sz }
        mut arr = array(rem, z)
        mut j = 0
        while j < rem {
            arr[j] = v.get(i + j)
            j += 1
        }
        out.push(Chunk<T> { data: arr, len: rem, zero: z })
        i += rem
    }
    return out
}

/// # Reverse Vector (`reverse`)
///
/// Returns elements of `v` in reverse order.
///
/// ## Params
/// - `v: Vec<T>` — source vector
///
/// ## Returns
/// - `Vec<T>` — reversed vector
pub fn reverse<T>(v: Vec<T>) -> Vec<T> {
    mut z = v.get(-1)
    let n = v.len()
    mut out = vec_with_cap(n, z)
    mut i = n - 1
    while i >= 0 {
        mut item = v.get(i)
        out.push(item)
        i -= 1
    }
    return out
}

/// # Concatenate Vectors (`concat_vec`)
///
/// Returns all elements of `a` followed by all elements of `b`.
///
/// ## Params
/// - `a: Vec<T>` — first vector
/// - `b: Vec<T>` — second vector
///
/// ## Returns
/// - `Vec<T>` — concatenated vector
pub fn concat_vec<T>(a: Vec<T>, b: Vec<T>) -> Vec<T> {
    mut z = a.get(-1)
    let na = a.len()
    let nb = b.len()
    mut out = vec_with_cap(na + nb, z)
    mut i = 0
    while i < na {
        mut item = a.get(i)
        out.push(item)
        i += 1
    }
    i = 0
    while i < nb {
        mut item = b.get(i)
        out.push(item)
        i += 1
    }
    return out
}

/// # Append Item (`append`)
///
/// Returns a copy of `v` with `item` appended at the end.
///
/// ## Params
/// - `v: Vec<T>` — source vector
/// - `item: T` — trailing element
///
/// ## Returns
/// - `Vec<T>` — extended vector
pub fn append<T>(v: Vec<T>, mut item: T) -> Vec<T> {
    mut z = v.get(-1)
    let n = v.len()
    mut out = vec_with_cap(n + 1, z)
    mut i = 0
    while i < n {
        mut cur = v.get(i)
        out.push(cur)
        i += 1
    }
    out.push(item)
    return out
}

/// # Prepend Item (`prepend`)
///
/// Returns a copy of `v` with `item` prepended at the start.
///
/// ## Params
/// - `v: Vec<T>` — source vector
/// - `item: T` — leading element
///
/// ## Returns
/// - `Vec<T>` — extended vector
pub fn prepend<T>(v: Vec<T>, mut item: T) -> Vec<T> {
    mut z = v.get(-1)
    let n = v.len()
    mut out = vec_with_cap(n + 1, z)
    out.push(item)
    mut i = 0
    while i < n {
        mut cur = v.get(i)
        out.push(cur)
        i += 1
    }
    return out
}

/// # Zip Sequences (`zip`)
///
/// Pairs corresponding elements of `a` and `b` up to `min(a.len(), b.len())`.
///
/// ## Params
/// - `a: Vec<A>` — first vector
/// - `b: Vec<B>` — second vector
///
/// ## Returns
/// - `Vec<JoinPair<A, B>>` — paired elements
pub fn zip<A, B>(a: Vec<A>, b: Vec<B>) -> Vec<JoinPair<A, B>> {
    mut za = a.get(-1)
    mut zb = b.get(-1)
    mut n = a.len()
    if b.len() < n { n = b.len() }
    mut out = vec_with_cap(n, JoinPair<A, B> { left: za, right: zb })
    mut i = 0
    while i < n {
        out.push(JoinPair<A, B> { left: a.get(i), right: b.get(i) })
        i += 1
    }
    return out
}

/// # Enumerate With Index (`index`)
///
/// Pairs each element of `v` with its zero-based index (.NET 9 `Index()`).
///
/// ## Params
/// - `v: Vec<T>` — source vector
///
/// ## Returns
/// - `Vec<IndexedItem<T>>` — indexed element pairs
pub fn index<T>(v: Vec<T>) -> Vec<IndexedItem<T>> {
    mut z = v.get(-1)
    let n = v.len()
    mut out = vec_with_cap(n, IndexedItem<T> { index: 0, item: z })
    mut i = 0
    while i < n {
        out.push(IndexedItem<T> { index: i, item: v.get(i) })
        i += 1
    }
    return out
}

/// # Integer Range (`range_vec`)
///
/// Generates `count` consecutive integers starting from `start`.
///
/// ## Params
/// - `start: int` — starting integer
/// - `count: int` — number of integers (`<= 0` yields empty vector)
///
/// ## Returns
/// - `Vec<int>` — integer sequence
pub fn range_vec(start: int, count: int) -> Vec<int> {
    mut cnt = count
    if cnt < 0 { cnt = 0 }
    mut out = vec_with_cap(cnt, 0)
    mut i = 0
    while i < cnt {
        out.push(start + i)
        i += 1
    }
    return out
}

/// # Repeat Element (`repeat_vec`)
///
/// Creates a `Vec<T>` containing `count` copies of `item`.
///
/// ## Params
/// - `item: T` — element to repeat
/// - `count: int` — number of repetitions (`<= 0` yields empty vector)
///
/// ## Returns
/// - `Vec<T>` — repeated vector
pub fn repeat_vec<T>(mut item: T, count: int) -> Vec<T> {
    mut cnt = count
    if cnt < 0 { cnt = 0 }
    mut out = vec_with_cap(cnt, item)
    mut i = 0
    while i < cnt {
        out.push(item)
        i += 1
    }
    return out
}

/// # Distinct Elements (`distinct`)
///
/// Removes duplicate elements while preserving first-occurrence order.
///
/// ## Params
/// - `v: Vec<T>` — source vector
///
/// ## Returns
/// - `Vec<T>` — deduplicated vector
pub fn distinct<T>(v: Vec<T>) -> Vec<T> {
    mut z = v.get(-1)
    let n = v.len()
    if n == 0 { return vec_new(z) }
    mut seen = set_with_cap(n * 2, z)
    mut out = vec_with_cap(n, z)
    mut i = 0
    while i < n {
        mut item = v.get(i)
        if seen.insert(item) == 1 { out.push(item) }
        i += 1
    }
    return out
}

/// # Distinct By Key (`distinct_by`)
///
/// Deduplicates `v` by extracted key `key_fn.call(item)` preserving first occurrence.
///
/// ## Params
/// - `v: Vec<T>` — source vector
/// - `key_fn: F` — key extractor (`Fn1<T, K>`)
/// - `zero_k: K` — key sentinel default
///
/// ## Returns
/// - `Vec<T>` — elements with unique keys
pub fn distinct_by<T, K, F: Fn1<T, K>>(v: Vec<T>, key_fn: F, mut zero_k: K) -> Vec<T> {
    mut z = v.get(-1)
    let n = v.len()
    if n == 0 { return vec_new(z) }
    mut seen = set_with_cap(n * 2, zero_k)
    mut out = vec_with_cap(n, z)
    mut i = 0
    while i < n {
        mut item = v.get(i)
        mut k = key_fn.call(item)
        if seen.insert(k) == 1 { out.push(item) }
        i += 1
    }
    return out
}

/// # Set Union (`union_vec`)
///
/// Produces distinct elements appearing in either `a` or `b`, in first-seen order.
///
/// ## Params
/// - `a: Vec<T>` — first vector
/// - `b: Vec<T>` — second vector
///
/// ## Returns
/// - `Vec<T>` — unique union
pub fn union_vec<T>(a: Vec<T>, b: Vec<T>) -> Vec<T> {
    mut z = a.get(-1)
    let na = a.len()
    let nb = b.len()
    let total = na + nb
    if total == 0 { return vec_new(z) }
    mut seen = set_with_cap(total * 2, z)
    mut out = vec_with_cap(total, z)
    mut i = 0
    while i < na {
        mut item = a.get(i)
        if seen.insert(item) == 1 { out.push(item) }
        i += 1
    }
    i = 0
    while i < nb {
        mut item = b.get(i)
        if seen.insert(item) == 1 { out.push(item) }
        i += 1
    }
    return out
}

/// # Set Intersection (`intersect`)
///
/// Produces distinct elements of `a` that also appear in `b`.
///
/// ## Params
/// - `a: Vec<T>` — first vector
/// - `b: Vec<T>` — second vector
///
/// ## Returns
/// - `Vec<T>` — unique intersection
pub fn intersect<T>(a: Vec<T>, b: Vec<T>) -> Vec<T> {
    mut z = a.get(-1)
    mut out = vec_new(z)
    let na = a.len()
    let nb = b.len()
    if na == 0 || nb == 0 { return out }
    mut set_b = set_with_cap(nb * 2, z)
    mut i = 0
    while i < nb {
        set_b.insert(b.get(i))
        i += 1
    }
    i = 0
    while i < na {
        mut item = a.get(i)
        if set_b.remove(item) != 0 { out.push(item) }
        i += 1
    }
    return out
}

/// # Set Difference (`except`)
///
/// Produces distinct elements of `a` that do not appear in `b`.
///
/// ## Params
/// - `a: Vec<T>` — first vector
/// - `b: Vec<T>` — exclusion vector
///
/// ## Returns
/// - `Vec<T>` — unique difference
pub fn except<T>(a: Vec<T>, b: Vec<T>) -> Vec<T> {
    mut z = a.get(-1)
    let na = a.len()
    let nb = b.len()
    mut out = vec_with_cap(na, z)
    if na == 0 { return out }
    mut set_b = set_with_cap((nb + na) * 2, z)
    mut i = 0
    while i < nb {
        set_b.insert(b.get(i))
        i += 1
    }
    i = 0
    while i < na {
        mut item = a.get(i)
        if set_b.insert(item) == 1 { out.push(item) }
        i += 1
    }
    return out
}

/// # Keyed Set Union (`union_by`)
///
/// Produces elements with distinct keys appearing in either `a` or `b`, preserving first occurrence.
///
/// ## Params
/// - `a: Vec<T>` — first vector
/// - `b: Vec<T>` — second vector
/// - `key_fn: F` — key selector (`Fn1<T, K>`)
/// - `zero_k: K` — key sentinel default
///
/// ## Returns
/// - `Vec<T>` — unique union by key
pub fn union_by<T, K, F: Fn1<T, K>>(a: Vec<T>, b: Vec<T>, key_fn: F, mut zero_k: K) -> Vec<T> {
    mut z = a.get(-1)
    let na = a.len()
    let nb = b.len()
    let total = na + nb
    if total == 0 { return vec_new(z) }
    mut seen = set_with_cap(total * 2, zero_k)
    mut out = vec_with_cap(total, z)
    mut i = 0
    while i < na {
        mut item = a.get(i)
        if seen.insert(key_fn.call(item)) == 1 { out.push(item) }
        i += 1
    }
    i = 0
    while i < nb {
        mut item = b.get(i)
        if seen.insert(key_fn.call(item)) == 1 { out.push(item) }
        i += 1
    }
    return out
}

fn _set_filter_by<T, K, F: Fn1<T, K>>(a: Vec<T>, b: Vec<T>, key_fn: F, mut zero_k: K, want_present: int) -> Vec<T> {
    mut z = a.get(-1)
    let na = a.len()
    let nb = b.len()
    mut out = vec_new(z)
    if na == 0 { return out }
    if want_present != 0 && nb == 0 { return out }
    let init_cap = if want_present != 0 { nb * 2 } else { (nb + na) * 2 }
    mut set_b = set_with_cap(init_cap, zero_k)
    mut i = 0
    while i < nb {
        set_b.insert(key_fn.call(b.get(i)))
        i += 1
    }
    i = 0
    while i < na {
        mut item = a.get(i)
        let k = key_fn.call(item)
        if want_present != 0 {
            if set_b.remove(k) != 0 { out.push(item) }
        } else {
            if set_b.insert(k) == 1 { out.push(item) }
        }
        i += 1
    }
    return out
}

/// # Keyed Set Intersection (`intersect_by`)
///
/// Produces distinct-by-key elements of `a` whose key also appears in `b`.
///
/// ## Params
/// - `a: Vec<T>` — first vector
/// - `b: Vec<T>` — second vector
/// - `key_fn: F` — key selector (`Fn1<T, K>`)
/// - `zero_k: K` — key sentinel default
///
/// ## Returns
/// - `Vec<T>` — unique intersection by key
pub fn intersect_by<T, K, F: Fn1<T, K>>(a: Vec<T>, b: Vec<T>, key_fn: F, mut zero_k: K) -> Vec<T> {
    return _set_filter_by(a, b, key_fn, zero_k, 1)
}

/// # Keyed Set Difference (`except_by`)
///
/// Produces distinct-by-key elements of `a` whose key does not appear in `b`.
///
/// ## Params
/// - `a: Vec<T>` — first vector
/// - `b: Vec<T>` — exclusion vector
/// - `key_fn: F` — key selector (`Fn1<T, K>`)
/// - `zero_k: K` — key sentinel default
///
/// ## Returns
/// - `Vec<T>` — unique difference by key
pub fn except_by<T, K, F: Fn1<T, K>>(a: Vec<T>, b: Vec<T>, key_fn: F, mut zero_k: K) -> Vec<T> {
    return _set_filter_by(a, b, key_fn, zero_k, 0)
}

/// # Default Fallback Sequence (`default_if_empty`)
///
/// Returns a copy of `v` if non-empty, or a single-element vector containing `default_val`.
///
/// ## Params
/// - `v: Vec<T>` — source vector
/// - `default_val: T` — fallback item when `v` is empty
///
/// ## Returns
/// - `Vec<T>` — non-empty vector
pub fn default_if_empty<T>(v: Vec<T>, mut default_val: T) -> Vec<T> {
    mut z = v.get(-1)
    let n = v.len()
    if n == 0 {
        mut out = vec_with_cap(1, z)
        out.push(default_val)
        return out
    }
    mut out = vec_with_cap(n, z)
    mut i = 0
    while i < n {
        out.push(v.get(i))
        i += 1
    }
    return out
}

/// # Deterministic Sequence Shuffle (`shuffle`)
///
/// Returns a Fisher-Yates shuffled copy of `v` seeded by `seed`.
///
/// ## Params
/// - `v: Vec<T>` — source vector
/// - `seed: int` — PRNG seed (uses non-zero fallback if `0`)
///
/// ## Returns
/// - `Vec<T>` — shuffled vector preserving all elements
pub fn shuffle<T>(v: Vec<T>, seed: int) -> Vec<T> {
    mut z = v.get(-1)
    let n = v.len()
    if n == 0 { return vec_new(z) }
    mut out = vec_with_cap(n, z)
    mut i = 0
    while i < n {
        out.push(v.get(i))
        i += 1
    }
    mut state = seed
    if state == 0 { state = 88172645463325252 }
    i = n - 1
    while i > 0 {
        state = state ^ (state << 13)
        state = state ^ (state >> 7)
        state = state ^ (state << 17)
        let r = state & 9223372036854775807
        let j = r % (i + 1)
        let tmp = out.get(i)
        out.set(i, out.get(j))
        out.set(j, tmp)
        i -= 1
    }
    return out
}

/// # Convert Vector To Set (`to_set`)
///
/// Inserts all elements of `v` into a `Set<T>`.
///
/// ## Params
/// - `v: Vec<T>` — source vector
///
/// ## Returns
/// - `Set<T>` — hash set of unique elements
pub fn to_set<T>(v: Vec<T>) -> Set<T> {
    mut z = v.get(-1)
    mut s = set_new(z)
    mut i = 0
    let n = v.len()
    while i < n {
        s.insert(v.get(i))
        i += 1
    }
    return s
}

/// # Fold / Aggregate (`aggregate`)
///
/// Left-folds `v` starting from `seed` using `acc_fn.call(acc, item)`.
///
/// ## Params
/// - `v: Vec<T>` — source vector
/// - `seed: A` — initial accumulator value
/// - `acc_fn: F` — accumulator functor (`Fn2<A, T, A>`)
///
/// ## Returns
/// - `A` — final accumulated value
pub fn aggregate<T, A, F: Fn2<A, T, A>>(v: Vec<T>, mut seed: A, acc_fn: F) -> A {
    mut acc = seed
    mut i = 0
    let n = v.len()
    while i < n {
        acc = acc_fn.call(acc, v.get(i))
        i += 1
    }
    return acc
}

/// # Sum Integers (`sum_int`)
///
/// Sums all elements of `v`.
///
/// ## Params
/// - `v: Vec<int>` — integer vector
///
/// ## Returns
/// - `int` — sum (`0` if empty)
pub fn sum_int(v: Vec<int>) -> int {
    mut total = 0
    mut i = 0
    let n = v.len()
    while i < n {
        total += v.get(i)
        i += 1
    }
    return total
}

/// # Sum Floats (`sum_float`)
///
/// Sums all floating-point elements of `v`.
///
/// ## Params
/// - `v: Vec<float>` — float vector
///
/// ## Returns
/// - `float` — sum (`0.0` if empty)
pub fn sum_float(v: Vec<float>) -> float {
    mut total = 0.0
    mut i = 0
    let n = v.len()
    while i < n {
        total += v.get(i)
        i += 1
    }
    return total
}

/// # Average Floats (`avg_float`)
///
/// Computes the arithmetic mean of `v` (returns `0.0` if empty).
///
/// ## Params
/// - `v: Vec<float>` — float vector
///
/// ## Returns
/// - `float` — mean value or `0.0`
pub fn avg_float(v: Vec<float>) -> float {
    let n = v.len()
    if n == 0 { return 0.0 }
    return sum_float(v) / float(n)
}

/// # Minimum Integer (`min_int`)
///
/// Returns the smallest integer in `v`, or `Option.None` if empty.
///
/// ## Params
/// - `v: Vec<int>` — integer vector
///
/// ## Returns
/// - `Option<int>` — minimum value
pub fn min_int(v: Vec<int>) -> Option<int> {
    let n = v.len()
    if n == 0 { return Option<int>.None }
    mut best = v.get(0)
    mut i = 1
    while i < n {
        let cur = v.get(i)
        if cur < best { best = cur }
        i += 1
    }
    return Option<int>.Some(best)
}

/// # Maximum Integer (`max_int`)
///
/// Returns the largest integer in `v`, or `Option.None` if empty.
///
/// ## Params
/// - `v: Vec<int>` — integer vector
///
/// ## Returns
/// - `Option<int>` — maximum value
pub fn max_int(v: Vec<int>) -> Option<int> {
    let n = v.len()
    if n == 0 { return Option<int>.None }
    mut best = v.get(0)
    mut i = 1
    while i < n {
        let cur = v.get(i)
        if cur > best { best = cur }
        i += 1
    }
    return Option<int>.Some(best)
}

/// # Minimum Float (`min_float`)
///
/// Returns the smallest float in `v`, or `Option.None` if empty.
///
/// ## Params
/// - `v: Vec<float>` — float vector
///
/// ## Returns
/// - `Option<float>` — minimum value
pub fn min_float(v: Vec<float>) -> Option<float> {
    let n = v.len()
    if n == 0 { return Option<float>.None }
    mut best = v.get(0)
    mut i = 1
    while i < n {
        let cur = v.get(i)
        if cur < best { best = cur }
        i += 1
    }
    return Option<float>.Some(best)
}

/// # Maximum Float (`max_float`)
///
/// Returns the largest float in `v`, or `Option.None` if empty.
///
/// ## Params
/// - `v: Vec<float>` — float vector
///
/// ## Returns
/// - `Option<float>` — maximum value
pub fn max_float(v: Vec<float>) -> Option<float> {
    let n = v.len()
    if n == 0 { return Option<float>.None }
    mut best = v.get(0)
    mut i = 1
    while i < n {
        let cur = v.get(i)
        if cur > best { best = cur }
        i += 1
    }
    return Option<float>.Some(best)
}

/// # Sum Integer Projections (`sum_by_int`)
///
/// Sums integer keys extracted via `sel.call(item)` across `v`.
///
/// ## Params
/// - `v: Vec<T>` — source vector
/// - `sel: F` — selector functor (`Fn1<T, int>`)
///
/// ## Returns
/// - `int` — sum of projected integers
pub fn sum_by_int<T, F: Fn1<T, int>>(v: Vec<T>, sel: F) -> int {
    mut total = 0
    mut i = 0
    let n = v.len()
    while i < n {
        total += sel.call(v.get(i))
        i += 1
    }
    return total
}

/// # Minimum Element By Integer Key (`min_by_int`)
///
/// Returns the first element minimizing `sel.call(item)`, or `Option.None` if empty.
///
/// ## Params
/// - `v: Vec<T>` — source vector
/// - `sel: F` — key selector (`Fn1<T, int>`)
///
/// ## Returns
/// - `Option<T>` — minimal element
pub fn min_by_int<T, F: Fn1<T, int>>(v: Vec<T>, sel: F) -> Option<T> {
    let n = v.len()
    if n == 0 { return Option<T>.None }
    mut best = v.get(0)
    mut best_k = sel.call(best)
    mut i = 1
    while i < n {
        let cur = v.get(i)
        let cur_k = sel.call(cur)
        if cur_k < best_k {
            best = cur
            best_k = cur_k
        }
        i += 1
    }
    return Option<T>.Some(best)
}

/// # Maximum Element By Integer Key (`max_by_int`)
///
/// Returns the first element maximizing `sel.call(item)`, or `Option.None` if empty.
///
/// ## Params
/// - `v: Vec<T>` — source vector
/// - `sel: F` — key selector (`Fn1<T, int>`)
///
/// ## Returns
/// - `Option<T>` — maximal element
pub fn max_by_int<T, F: Fn1<T, int>>(v: Vec<T>, sel: F) -> Option<T> {
    let n = v.len()
    if n == 0 { return Option<T>.None }
    mut best = v.get(0)
    mut best_k = sel.call(best)
    mut i = 1
    while i < n {
        let cur = v.get(i)
        let cur_k = sel.call(cur)
        if cur_k > best_k {
            best = cur
            best_k = cur_k
        }
        i += 1
    }
    return Option<T>.Some(best)
}

comptime fn _gen_order_by_ops(Suffix, KeyTy, BufFn) {
    fn _order_by_${Suffix}_pass<T>(src_arr: T[], src_keys: $BufFn, mut dst_arr: T[], mut dst_keys: $BufFn, n: int, width: int, desc: int) {
        mut left = 0
        while left < n {
            mut mid = left + width
            if mid > n { mid = n }
            mut right = left + width * 2
            if right > n { right = n }
            mut a = left
            mut b = mid
            mut dst = left
            while a < mid && b < right {
                let ka = src_keys[a]
                let kb = src_keys[b]
                mut take_a = 0
                if desc == 0 {
                    if ka <= kb || ka != ka { take_a = 1 }
                } else {
                    if ka >= kb || kb != kb { take_a = 1 }
                }
                if take_a != 0 {
                    dst_arr[dst] = src_arr[a]
                    dst_keys[dst] = ka
                    a += 1
                } else {
                    dst_arr[dst] = src_arr[b]
                    dst_keys[dst] = kb
                    b += 1
                }
                dst += 1
            }
            if a < mid {
                let rem = mid - a
                array_copy(dst_arr, dst, src_arr, a, rem)
                buf_copy(dst_keys, dst, src_keys, a, rem)
            } else if b < right {
                let rem = right - b
                array_copy(dst_arr, dst, src_arr, b, rem)
                buf_copy(dst_keys, dst, src_keys, b, rem)
            }
            left += width * 2
        }
    }

    fn _order_by_${Suffix}_impl<T, F: Fn1<T, $KeyTy>>(v: Vec<T>, key_fn: F, desc: int) -> Vec<T> {
        mut z = v.get(-1)
        let n = v.len()
        if n == 0 { return vec_new(z) }
        mut arr = array(n, z)
        mut keys = $BufFn(n)
        mut i = 0
        while i < n {
            let item = v.get(i)
            arr[i] = item
            keys[i] = key_fn.call(item)
            i += 1
        }
        mut tmp_arr = array(n, z)
        mut tmp_keys = $BufFn(n)
        mut width = 1
        mut flip = 0
        while width < n {
            if flip == 0 {
                _order_by_${Suffix}_pass(arr, keys, tmp_arr, tmp_keys, n, width, desc)
                flip = 1
            } else {
                _order_by_${Suffix}_pass(tmp_arr, tmp_keys, arr, keys, n, width, desc)
                flip = 0
            }
            width *= 2
        }
        mut out = vec_with_cap(n, z)
        i = 0
        if flip == 0 {
            while i < n {
                mut item = arr[i]
                out.push(item)
                i += 1
            }
        } else {
            while i < n {
                mut item = tmp_arr[i]
                out.push(item)
                i += 1
            }
        }
        return out
    }

    pub fn order_by_${Suffix}<T, F: Fn1<T, $KeyTy>>(v: Vec<T>, key_fn: F) -> Vec<T> {
        return _order_by_${Suffix}_impl(v, key_fn, 0)
    }

    pub fn order_by_${Suffix}_desc<T, F: Fn1<T, $KeyTy>>(v: Vec<T>, key_fn: F) -> Vec<T> {
        return _order_by_${Suffix}_impl(v, key_fn, 1)
    }
}

_gen_order_by_ops!(int, int, i64_buf)
_gen_order_by_ops!(float, float, f64_buf)

comptime fn _gen_order_builder_ops(Suffix, KeyTy, BufFn) {
    fn _order_builder_${Suffix}_pass<T>(src_arr: T[], src_ranks: i64_buf, src_keys: $BufFn, mut dst_arr: T[], mut dst_ranks: i64_buf, mut dst_keys: $BufFn, n: int, width_desc: int) {
        let width = width_desc >> 1
        let desc = width_desc & 1
        mut left = 0
        while left < n {
            mut mid = left + width
            if mid > n { mid = n }
            mut right = left + width * 2
            if right > n { right = n }
            mut ia = left
            mut ib = mid
            mut dst = left
            while ia < mid && ib < right {
                let ra = src_ranks[ia]
                let rb = src_ranks[ib]
                let ka = src_keys[ia]
                let kb = src_keys[ib]
                mut take_a = 0
                if ra < rb {
                    take_a = 1
                } else if ra == rb {
                    if desc == 0 {
                        if ka <= kb || ka != ka { take_a = 1 }
                    } else {
                        if ka >= kb || kb != kb { take_a = 1 }
                    }
                }
                if take_a != 0 {
                    dst_arr[dst] = src_arr[ia]
                    dst_ranks[dst] = ra
                    dst_keys[dst] = ka
                    ia += 1
                } else {
                    dst_arr[dst] = src_arr[ib]
                    dst_ranks[dst] = rb
                    dst_keys[dst] = kb
                    ib += 1
                }
                dst += 1
            }
            if ia < mid {
                let rem = mid - ia
                array_copy(dst_arr, dst, src_arr, ia, rem)
                buf_copy(dst_ranks, dst, src_ranks, ia, rem)
                buf_copy(dst_keys, dst, src_keys, ia, rem)
            } else if ib < right {
                let rem = right - ib
                array_copy(dst_arr, dst, src_arr, ib, rem)
                buf_copy(dst_ranks, dst, src_ranks, ib, rem)
                buf_copy(dst_keys, dst, src_keys, ib, rem)
            }
            left += width * 2
        }
    }

    fn _order_builder_${Suffix}_rank(src_ranks: i64_buf, src_keys: $BufFn, mut dst_ranks: i64_buf, n: int) {
        dst_ranks[0] = 0
        mut cur_rank = 0
        mut i = 1
        while i < n {
            let k = src_keys[i]
            let q = src_keys[i - 1]
            // NaN keys are equal to each other and sort before everything else
            if src_ranks[i] != src_ranks[i - 1] || (k != q && (k == k || q == q)) {
                cur_rank += 1
            }
            dst_ranks[i] = cur_rank
            i += 1
        }
    }

    fn _order_builder_${Suffix}_impl<T, F: Fn1<T, $KeyTy>>(b: OrderBuilder<T>, key_fn: F, desc: int) -> OrderBuilder<T> {
        let n = b.len
        mut z = b.zero
        if n <= 1 {
            mut cap = n
            if cap < 1 { cap = 1 }
            mut arr1 = array(cap, z)
            mut ranks1 = i64_buf(cap)
            if n == 1 { arr1[0] = b.data[0] }
            return OrderBuilder<T> { data: arr1, ranks: ranks1, len: n, zero: z }
        }
        if b.ranks[n - 1] == n - 1 {
            mut arr_fast = array(n, z)
            mut ranks_fast = i64_buf(n)
            array_copy(arr_fast, 0, b.data, 0, n)
            buf_copy(ranks_fast, 0, b.ranks, 0, n)
            return OrderBuilder<T> { data: arr_fast, ranks: ranks_fast, len: n, zero: z }
        }
        mut arr = array(n, z)
        mut ranks = i64_buf(n)
        mut keys = $BufFn(n)
        mut i = 0
        while i < n {
            let item = b.data[i]
            arr[i] = item
            ranks[i] = b.ranks[i]
            keys[i] = key_fn.call(item)
            i += 1
        }
        mut tmp_arr = array(n, z)
        mut tmp_ranks = i64_buf(n)
        mut tmp_keys = $BufFn(n)
        mut width = 1
        mut flip = 0
        while width < n {
            let wd = width * 2 + desc
            if flip == 0 {
                _order_builder_${Suffix}_pass(arr, ranks, keys, tmp_arr, tmp_ranks, tmp_keys, n, wd)
                flip = 1
            } else {
                _order_builder_${Suffix}_pass(tmp_arr, tmp_ranks, tmp_keys, arr, ranks, keys, n, wd)
                flip = 0
            }
            width *= 2
        }
        if flip == 0 {
            _order_builder_${Suffix}_rank(ranks, keys, tmp_ranks, n)
            return OrderBuilder<T> { data: arr, ranks: tmp_ranks, len: n, zero: z }
        } else {
            _order_builder_${Suffix}_rank(tmp_ranks, tmp_keys, ranks, n)
            return OrderBuilder<T> { data: tmp_arr, ranks: ranks, len: n, zero: z }
        }
    }

    pub fn then_by_${Suffix}<T, F: Fn1<T, $KeyTy>>(b: OrderBuilder<T>, key_fn: F) -> OrderBuilder<T> {
        return _order_builder_${Suffix}_impl(b, key_fn, 0)
    }

    pub fn then_by_${Suffix}_desc<T, F: Fn1<T, $KeyTy>>(b: OrderBuilder<T>, key_fn: F) -> OrderBuilder<T> {
        return _order_builder_${Suffix}_impl(b, key_fn, 1)
    }
}

_gen_order_builder_ops!(int, int, i64_buf)
_gen_order_builder_ops!(float, float, f64_buf)

/// # Start Multi-Key Order Builder (`order_builder`)
///
/// Wraps `v` in an `OrderBuilder<T>` for chaining `then_by_int`, `then_by_float`, and `order_to_vec`.
///
/// ## Params
/// - `v: Vec<T>` — source vector
///
/// ## Returns
/// - `OrderBuilder<T>` — initial builder with uniform rank `0`
pub fn order_builder<T>(v: Vec<T>) -> OrderBuilder<T> {
    mut z = v.get(-1)
    let n = v.len()
    mut cap = n
    if cap < 1 { cap = 1 }
    mut arr = array(cap, z)
    mut ranks = i64_buf(cap)
    mut i = 0
    while i < n {
        arr[i] = v.get(i)
        i += 1
    }
    return OrderBuilder<T> { data: arr, ranks: ranks, len: n, zero: z }
}

/// # Materialize Sorted Builder (`order_to_vec`)
///
/// Copies the ordered elements of `b` into a `Vec<T>`.
///
/// ## Params
/// - `b: OrderBuilder<T>` — completed order builder
///
/// ## Returns
/// - `Vec<T>` — sorted vector
pub fn order_to_vec<T>(b: OrderBuilder<T>) -> Vec<T> {
    mut z = b.zero
    if b.len <= 0 { return vec_new(z) }
    mut out = vec_with_cap(b.len, z)
    mut i = 0
    while i < b.len {
        mut item = b.data[i]
        out.push(item)
        i += 1
    }
    return out
}

/// # Group By Key (`group_by`)
///
/// Groups elements of `v` by `key_fn.call(item)` in O(N), preserving group and item order.
///
/// ## Params
/// - `v: Vec<T>` — source vector
/// - `key_fn: F` — key selector (`Fn1<T, K>`)
/// - `zero_k: K` — key sentinel default
///
/// ## Returns
/// - `Vec<Group<K, T>>` — ordered groups
pub fn group_by<T, K, F: Fn1<T, K>>(v: Vec<T>, key_fn: F, mut zero_k: K) -> Vec<Group<K, T>> {
    mut z = v.get(-1)
    mut d0 = array(1, z)
    mut out = vec_new(Group<K, T> { key: zero_k, data: d0, len: 0, zero: z })
    let n = v.len()
    if n == 0 { return out }

    mut gmap = map_new(zero_k, -1)
    mut gkeys = vec_new(zero_k)
    mut heads = vec_new(-1)
    mut tails = vec_new(-1)
    mut counts = vec_new(0)
    mut next_idx = i64_buf(n)

    mut i = 0
    while i < n {
        next_idx[i] = -1
        mut k = key_fn.call(v.get(i))
        mut g = gmap.get(k)
        if g < 0 {
            g = gkeys.len()
            gmap.insert(k, g)
            gkeys.push(k)
            heads.push(i)
            tails.push(i)
            counts.push(1)
        } else {
            let tail = tails.get(g)
            next_idx[tail] = i
            tails.set(g, i)
            counts.set(g, counts.get(g) + 1)
        }
        i += 1
    }

    let ng = gkeys.len()
    out.reserve(ng)
    mut g = 0
    while g < ng {
        let cnt = counts.get(g)
        mut arr = array(cnt, z)
        mut pos = 0
        mut cur = heads.get(g)
        while cur >= 0 {
            arr[pos] = v.get(cur)
            pos += 1
            cur = next_idx[cur]
        }
        out.push(Group<K, T> { key: gkeys.get(g), data: arr, len: cnt, zero: z })
        g += 1
    }
    return out
}

/// # Count By Key (.NET 9 `count_by`)
///
/// Counts occurrences per extracted key `key_fn.call(item)` in first-seen key order.
///
/// ## Params
/// - `v: Vec<T>` — source vector
/// - `key_fn: F` — key selector (`Fn1<T, K>`)
/// - `zero_k: K` — key sentinel default
///
/// ## Returns
/// - `Vec<KeyCount<K>>` — key-count pairs
pub fn count_by<T, K, F: Fn1<T, K>>(v: Vec<T>, key_fn: F, mut zero_k: K) -> Vec<KeyCount<K>> {
    mut out = vec_new(KeyCount<K> { key: zero_k, count: 0 })
    let n = v.len()
    if n == 0 { return out }
    mut gmap = map_new(zero_k, -1)
    mut gkeys = vec_new(zero_k)
    mut counts = vec_new(0)
    mut i = 0
    while i < n {
        mut k = key_fn.call(v.get(i))
        mut g = gmap.get(k)
        if g < 0 {
            g = gkeys.len()
            gmap.insert(k, g)
            gkeys.push(k)
            counts.push(1)
        } else {
            counts.set(g, counts.get(g) + 1)
        }
        i += 1
    }
    let ng = gkeys.len()
    out.reserve(ng)
    i = 0
    while i < ng {
        out.push(KeyCount<K> { key: gkeys.get(i), count: counts.get(i) })
        i += 1
    }
    return out
}

/// # Aggregate By Key (.NET 9 `aggregate_by`)
///
/// Groups by `key_fn` and folds each group starting from `seed` via `acc_fn`.
///
/// ## Params
/// - `v: Vec<T>` — source vector
/// - `key_fn: KF` — key selector (`Fn1<T, K>`)
/// - `seed: A` — initial accumulator value per key
/// - `acc_fn: AF` — accumulator functor (`Fn2<A, T, A>`)
/// - `zero_k: K` — key sentinel default
///
/// ## Returns
/// - `Vec<KeyAgg<K, A>>` — key-aggregate pairs
pub fn aggregate_by<T, K, A, KF: Fn1<T, K>, AF: Fn2<A, T, A>>(v: Vec<T>, key_fn: KF, mut seed: A, acc_fn: AF, mut zero_k: K) -> Vec<KeyAgg<K, A>> {
    mut out = vec_new(KeyAgg<K, A> { key: zero_k, value: seed })
    let n = v.len()
    if n == 0 { return out }
    mut gmap = map_new(zero_k, -1)
    mut gkeys = vec_new(zero_k)
    mut accs = vec_new(seed)
    mut i = 0
    while i < n {
        let item = v.get(i)
        mut k = key_fn.call(item)
        mut g = gmap.get(k)
        if g < 0 {
            g = gkeys.len()
            gmap.insert(k, g)
            gkeys.push(k)
            mut init_acc = acc_fn.call(seed, item)
            accs.push(init_acc)
        } else {
            mut next_acc = acc_fn.call(accs.get(g), item)
            accs.set(g, next_acc)
        }
        i += 1
    }
    let ng = gkeys.len()
    out.reserve(ng)
    i = 0
    while i < ng {
        out.push(KeyAgg<K, A> { key: gkeys.get(i), value: accs.get(i) })
        i += 1
    }
    return out
}

/// # Inner Equi-Join (`join`)
///
/// Hash equi-joins `a` and `b` on `ka.call(a[i]) == kb.call(b[j])`.
///
/// ## Params
/// - `a: Vec<A>` — left sequence
/// - `b: Vec<B>` — right sequence
/// - `ka: KA` — left key selector (`Fn1<A, K>`)
/// - `kb: KB` — right key selector (`Fn1<B, K>`)
/// - `zero_k: K` — key sentinel default
///
/// ## Returns
/// - `Vec<JoinPair<A, B>>` — matching pairs preserving left then right order
fn _build_key_chain<T, K, F: Fn1<T, K>>(seq: Vec<T>, kf: F, mut zero_k: K, mut head_map: Map<K, int>, mut next_idx: i64_buf) {
    mut j = seq.len() - 1
    while j >= 0 {
        mut k = kf.call(seq.get(j))
        next_idx[j] = head_map.get(k)
        head_map.insert(k, j)
        j -= 1
    }
}

pub fn join<A, B, K, KA: Fn1<A, K>, KB: Fn1<B, K>>(a: Vec<A>, b: Vec<B>, ka: KA, kb: KB, mut zero_k: K) -> Vec<JoinPair<A, B>> {
    mut za = a.get(-1)
    mut zb = b.get(-1)
    mut out = vec_new(JoinPair<A, B> { left: za, right: zb })
    let na = a.len()
    let nb = b.len()
    if na == 0 || nb == 0 { return out }

    mut head_map = map_with_cap(nb * 2, zero_k, -1)
    mut next_b = i64_buf(nb)
    _build_key_chain(b, kb, zero_k, head_map, next_b)

    mut i = 0
    while i < na {
        let la = a.get(i)
        let k = ka.call(la)
        mut cur = head_map.get(k)
        while cur >= 0 {
            out.push(JoinPair<A, B> { left: la, right: b.get(cur) })
            cur = next_b[cur]
        }
        i += 1
    }
    return out
}

/// # Left Outer Join (.NET 10 `left_join`)
///
/// Emits every left item paired with all matching right items, or `Option.None` if unmatched.
///
/// ## Params
/// - `a: Vec<A>` — left sequence
/// - `b: Vec<B>` — right sequence
/// - `ka: KA` — left key selector (`Fn1<A, K>`)
/// - `kb: KB` — right key selector (`Fn1<B, K>`)
/// - `zero_k: K` — key sentinel default
///
/// ## Returns
/// - `Vec<LeftJoinPair<A, B>>` — left-outer joined pairs
pub fn left_join<A, B, K, KA: Fn1<A, K>, KB: Fn1<B, K>>(a: Vec<A>, b: Vec<B>, ka: KA, kb: KB, mut zero_k: K) -> Vec<LeftJoinPair<A, B>> {
    mut za = a.get(-1)
    let na = a.len()
    let nb = b.len()
    mut out = vec_with_cap(na, LeftJoinPair<A, B> { left: za, right: Option<B>.None })
    if na == 0 { return out }
    if nb == 0 {
        mut i = 0
        while i < na {
            out.push(LeftJoinPair<A, B> { left: a.get(i), right: Option<B>.None })
            i += 1
        }
        return out
    }

    mut head_map = map_with_cap(nb * 2, zero_k, -1)
    mut next_b = i64_buf(nb)
    _build_key_chain(b, kb, zero_k, head_map, next_b)

    mut i = 0
    while i < na {
        let la = a.get(i)
        let k = ka.call(la)
        mut cur = head_map.get(k)
        if cur < 0 {
            out.push(LeftJoinPair<A, B> { left: la, right: Option<B>.None })
        } else {
            while cur >= 0 {
                out.push(LeftJoinPair<A, B> { left: la, right: Option<B>.Some(b.get(cur)) })
                cur = next_b[cur]
            }
        }
        i += 1
    }
    return out
}

/// # Right Outer Join (.NET 10 `right_join`)
///
/// Emits every right item paired with all matching left items, or `Option.None` if unmatched.
///
/// ## Params
/// - `a: Vec<A>` — left sequence
/// - `b: Vec<B>` — right sequence
/// - `ka: KA` — left key selector (`Fn1<A, K>`)
/// - `kb: KB` — right key selector (`Fn1<B, K>`)
/// - `zero_k: K` — key sentinel default
///
/// ## Returns
/// - `Vec<RightJoinPair<A, B>>` — right-outer joined pairs
pub fn right_join<A, B, K, KA: Fn1<A, K>, KB: Fn1<B, K>>(a: Vec<A>, b: Vec<B>, ka: KA, kb: KB, mut zero_k: K) -> Vec<RightJoinPair<A, B>> {
    mut zb = b.get(-1)
    let na = a.len()
    let nb = b.len()
    mut out = vec_with_cap(nb, RightJoinPair<A, B> { left: Option<A>.None, right: zb })
    if nb == 0 { return out }
    if na == 0 {
        mut j = 0
        while j < nb {
            out.push(RightJoinPair<A, B> { left: Option<A>.None, right: b.get(j) })
            j += 1
        }
        return out
    }

    mut head_map = map_with_cap(na * 2, zero_k, -1)
    mut next_a = i64_buf(na)
    _build_key_chain(a, ka, zero_k, head_map, next_a)

    mut j = 0
    while j < nb {
        let rb = b.get(j)
        let k = kb.call(rb)
        mut cur = head_map.get(k)
        if cur < 0 {
            out.push(RightJoinPair<A, B> { left: Option<A>.None, right: rb })
        } else {
            while cur >= 0 {
                out.push(RightJoinPair<A, B> { left: Option<A>.Some(a.get(cur)), right: rb })
                cur = next_a[cur]
            }
        }
        j += 1
    }
    return out
}

/// # Group Join (`group_join`)
///
/// Pairs every element of `a` with all matching elements of `b` sharing `ka.call(a[i]) == kb.call(b[j])`.
///
/// ## Params
/// - `a: Vec<A>` — outer left sequence
/// - `b: Vec<B>` — inner right sequence
/// - `ka: KA` — left key selector (`Fn1<A, K>`)
/// - `kb: KB` — right key selector (`Fn1<B, K>`)
/// - `zero_k: K` — key sentinel default
///
/// ## Returns
/// - `Vec<GroupJoinItem<A, B>>` — outer elements paired with matched sub-sequences
pub fn group_join<A, B, K, KA: Fn1<A, K>, KB: Fn1<B, K>>(a: Vec<A>, b: Vec<B>, ka: KA, kb: KB, mut zero_k: K) -> Vec<GroupJoinItem<A, B>> {
    mut za = a.get(-1)
    mut zb = b.get(-1)
    mut d0 = array(1, zb)
    let na = a.len()
    let nb = b.len()
    mut out = vec_with_cap(na, GroupJoinItem<A, B> { left: za, data: d0, len: 0, zero: zb })
    if na == 0 { return out }
    if nb == 0 {
        mut i = 0
        while i < na {
            mut e0 = array(1, zb)
            out.push(GroupJoinItem<A, B> { left: a.get(i), data: e0, len: 0, zero: zb })
            i += 1
        }
        return out
    }

    mut head_map = map_with_cap(nb * 2, zero_k, -1)
    mut next_b = i64_buf(nb)
    _build_key_chain(b, kb, zero_k, head_map, next_b)

    mut i = 0
    while i < na {
        let la = a.get(i)
        let k = ka.call(la)
        let head = head_map.get(k)
        mut cur = head
        mut cnt = 0
        while cur >= 0 {
            cnt += 1
            cur = next_b[cur]
        }
        mut cap = cnt
        if cap < 1 { cap = 1 }
        mut arr = array(cap, zb)
        if cnt > 0 {
            cur = head
            mut wi = 0
            while cur >= 0 {
                arr[wi] = b.get(cur)
                wi += 1
                cur = next_b[cur]
            }
        }
        out.push(GroupJoinItem<A, B> { left: la, data: arr, len: cnt, zero: zb })
        i += 1
    }
    return out
}

/// # Start Join Builder (`join_with`)
///
/// Wraps `a` and `b` in a fluent `JoinBuilder<A, B>` for `join_inner`, `join_left`, `join_right`, or `join_group`.
///
/// ## Params
/// - `a: Vec<A>` — left sequence
/// - `b: Vec<B>` — right sequence
///
/// ## Returns
/// - `JoinBuilder<A, B>` — join builder
pub fn join_with<A, B>(a: Vec<A>, b: Vec<B>) -> JoinBuilder<A, B> {
    return JoinBuilder<A, B> { left: a, right: b }
}

/// # Generated Join Builder Executors (`join_inner`, `join_left`, `join_right`, `join_group`)
comptime fn _gen_join_builder_op(MethodName, TargetFn, PairTy) {
    pub fn $MethodName<A, B, K, KA: Fn1<A, K>, KB: Fn1<B, K>>(jb: JoinBuilder<A, B>, ka: KA, kb: KB, mut zero_k: K) -> Vec<$PairTy<A, B>> {
        return $TargetFn(jb.left, jb.right, ka, kb, zero_k)
    }
}

_gen_join_builder_op!(join_inner, join, JoinPair)
_gen_join_builder_op!(join_left, left_join, LeftJoinPair)
_gen_join_builder_op!(join_right, right_join, RightJoinPair)
_gen_join_builder_op!(join_group, group_join, GroupJoinItem)
