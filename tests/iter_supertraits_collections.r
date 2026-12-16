use collections

// 1. Supertraits: trait B: A and trait C: A + B
trait Named {
    fn tag(self) -> int
}

trait Weighted: Named {
    fn weight(self) -> int
}

trait Scored: Named + Weighted {
    fn score(self) -> int {
        return self.tag() * 10 + self.weight()
    }
}

struct Node { id: int, w: int }

impl Named for Node {
    fn tag(self) -> int { return self.id }
}

impl Weighted for Node {
    fn weight(self) -> int { return self.w }
}

impl Scored for Node {}

// 2. Standard traits: Hash, Display, Eq<T>, Clone<T>, Iterator
struct Point { x: int, y: int }

impl Hash for Point {
    fn hash_code(self) -> int { return self.x * 31 + self.y }
}

impl Display for Point {
    fn fmt(self) -> str { return "Point" }
}

impl Eq<Point> for Point {
    fn equals(self, other: Point) -> int {
        if self.x == other.x && self.y == other.y { return 1 }
        return 0
    }
}

impl Clone<Point> for Point {
    fn clone(self) -> Point { return Point { x: self.x, y: self.y } }
}

// 3. Custom Iterator struct with `impl Iterator`
struct CounterIter { cur: int, stop: int }

impl Iterator for CounterIter {
    type Item = int
    fn has_next(self) -> int {
        if self.cur < self.stop { return 1 }
        return 0
    }
    fn next(mut self) -> int {
        let v = self.cur
        self.cur += 1
        return v
    }
}

fn check_super<T: Scored>(x: T) -> int {
    return x.score()
}

fn check_traits<T: Hash + Display + Eq<T> + Clone<T>>(a: T, b: T) -> int {
    mut c = a.clone()
    if c.equals(a) == 0 || c.equals(b) != 0 { return -1 }
    return a.hash_code() + len(a.fmt())
}

fn check_iter_assoc<I: Iterator>(mut it: I) -> I::Item {
    return it.next()
}

// Test runner returning 1337 on full pass
fn main_test() -> int {
    // Supertraits + default method on Scored + generic bound
    let nd = Node { id: 4, w: 7 }
    if check_super(nd) != 47 { return 1 }

    // Standard traits Eq, Clone, Hash, Display
    let p1 = Point { x: 2, y: 5 }
    let p2 = Point { x: 3, y: 5 }
    if check_traits(p1, p2) != (2 * 31 + 5 + 5) { return 2 }

    // Custom Iterator + associated type + for x in custom_iter
    mut ci0 = CounterIter { cur: 10, stop: 13 }
    if check_iter_assoc(ci0) != 10 { return 3 }
    mut sum_ci = 0
    for x in CounterIter { cur: 1, stop: 6 } {
        if x == 4 { break }
        sum_ci += x
    }
    if sum_ci != 6 { return 4 }

    // for x in T[] (int[], float[], str[]) and i64_buf
    mut ai = array(4, 0)
    ai[0] = 10; ai[1] = 20; ai[2] = 30; ai[3] = 40
    mut sum_ai = 0
    for x in ai { sum_ai += x }
    if sum_ai != 100 { return 5 }

    mut af = array(3, 0.0)
    af[0] = 1.5; af[1] = 2.5; af[2] = 3.0
    mut sum_af = 0.0
    for f in af { sum_af += f }
    if int(sum_af * 10.0) != 70 { return 6 }

    mut astr = array(2, "")
    astr[0] = "ab"; astr[1] = "cde"
    mut str_lens = 0
    for s in astr { str_lens += len(s) }
    if str_lens != 5 { return 7 }

    // for x in Vec<T>
    mut v = vec_new(0)
    v.push(3); v.push(5); v.push(7)
    mut sum_v = 0
    for x in v { sum_v += x }
    if sum_v != 15 { return 8 }

    // for e in Map<str, int>
    mut mp = map_new("", 0)
    mp["alpha"] = 11
    mp["beta"] = 22
    mp["gamma"] = 33
    mp.remove("beta")
    mut sum_m = 0
    mut keys_len = 0
    for e in mp {
        sum_m += e.val
        keys_len += len(e.key)
    }
    if sum_m != 44 || keys_len != 10 { return 9 }

    // for x in Set<int>
    mut st = set_new(0)
    st.insert(7); st.insert(9); st.insert(7); st.insert(14)
    st.remove(9)
    mut sum_s = 0
    for x in st { sum_s += x }
    if sum_s != 21 { return 10 }

    // Deque<T>: wraparound, grow, push/pop front & back, for x in Deque
    mut dq = deque_new(0)
    mut k = 0
    while k < 10 {
        dq.push_back(k)
        if k < 5 { dq.push_front(100 + k) }
        k += 1
    }
    if dq.len() != 15 { return 11 }
    if dq.pop_front() != 104 || dq.pop_back() != 9 { return 12 }
    if dq.front() != 103 || dq.back() != 8 { return 13 }
    mut sum_dq = 0
    for x in dq { sum_dq += x }
    // remaining: 103+102+101+100 = 406, plus 0..8 = 36 => 442
    if sum_dq != 442 { return 14 }

    // Heap<int>: min-heap ordering
    mut hp = heap_new(0)
    hp.push(40); hp.push(5); hp.push(25); hp.push(1); hp.push(17)
    hp.push(9); hp.push(30); hp.push(2); hp.push(11)
    if hp.peek() != 1 { return 15 }
    mut prev = -1
    mut sum_h = 0
    while !hp.is_empty() {
        let cur = hp.pop()
        if cur < prev { return 16 }
        prev = cur
        sum_h += cur
    }
    if sum_h != (40 + 5 + 25 + 1 + 17 + 9 + 30 + 2 + 11) { return 17 }

    // SyncMap<K, V> across spawned tasks + SyncMap<int, str>
    let sm = sync_map_new(0, 0)
    mut w0 = spawn {
        mut i = 0
        while i < 20 { sm.insert(i, i * 2); i += 1 }
        1
    }
    mut w1 = spawn {
        mut i = 20
        while i < 40 { sm.insert(i, i * 2); i += 1 }
        1
    }
    await w0
    await w1
    if sm.len() != 40 || sm.get(15) != 30 || sm.get(39) != 78 || sm.contains(99) != 0 { return 18 }
    sm.remove(15)
    if sm.len() != 39 || sm.contains(15) != 0 { return 19 }

    let ss = sync_map_new(0, "")
    ss.insert(7, "rush")
    if !str_eq(ss.get(7), "rush") || !str_eq(ss.get_or(8, "none"), "none") { return 20 }

    return 1337
}

main_test()
