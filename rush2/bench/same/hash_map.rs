// The algorithm of v1/hash_map.r line by line, sums wrap around as there.
fn arg(i: usize) -> i64 { std::env::args().nth(i).expect("missing argument").parse().expect("integer argument") }
const M: i64 = 6364136223846793005;
const C: i64 = 1442695040888963407;
fn slot(key: i64, mask: usize) -> usize { (key.wrapping_mul(0x1e3779b97f4a7c15) >> 40) as usize & mask }
fn grow(t: &[i64], bigger: &mut [i64], mask: usize) {
    for i in 0..t.len() >> 1 {
        let key = t[i * 2];
        if key != 0 {
            let mut at = slot(key, mask);
            while bigger[at * 2] != 0 { at = at + 1 & mask }
            bigger[at * 2] = key;
            bigger[at * 2 + 1] = t[i * 2 + 1];
        }
    }
}
fn insert(t: &mut [i64], cap: usize, from: i64, n: i64, salt: i64, used: &mut usize) -> i64 {
    let mask = cap - 1;
    let limit = (cap >> 2) * 3;
    let mut i = from;
    while i < n && *used < limit {
        let key = (i ^ salt).wrapping_mul(1540483477).wrapping_mul(2).wrapping_add(1);
        let mut at = slot(key, mask);
        let mut seen = t[at * 2];
        while seen != 0 && seen != key { at = at + 1 & mask; seen = t[at * 2] }
        *used += (seen == 0) as usize;
        t[at * 2] = key;
        t[at * 2 + 1] = t[at * 2 + 1].wrapping_add(i);
        i += 1;
    }
    i
}
fn look_up(t: &[i64], mask: usize, n: i64, salt: i64) -> i64 {
    let mut hits = 0i64;
    for i in 0..2 * n {
        let key = (i ^ salt).wrapping_mul(1540483477).wrapping_mul(2).wrapping_add(1);
        let mut at = slot(key, mask);
        let mut seen = t[at * 2];
        while seen != 0 && seen != key { at = at + 1 & mask; seen = t[at * 2] }
        hits += t[at * 2 + 1] & 7;
    }
    hits
}
fn once(n: i64, salt: i64) -> i64 {
    let (mut cap, mut used) = (16usize, 0usize);
    let mut t = vec![0i64; cap * 2];
    let mut i = insert(&mut t, cap, 0, n, salt, &mut used);
    while i < n {
        cap *= 2;
        let mut bigger = vec![0i64; cap * 2];
        grow(&t, &mut bigger, cap - 1);
        t = bigger;
        i = insert(&mut t, cap, i, n, salt, &mut used);
    }
    look_up(&t, cap - 1, n, salt) + used as i64
}
fn main() {
    let (mut x, n, reps) = (arg(1), arg(2), arg(3));
    let mut h = 0i64;
    for _ in 0..reps {
        x = x.wrapping_mul(M).wrapping_add(C);
        h = h.wrapping_mul(31).wrapping_add(once(n, x >> 33 & 2147483647));
    }
    println!("{h}");
}
