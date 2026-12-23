// The algorithm of v1/binary_search.r line by line, sums wrap around as there.
fn arg(i: usize) -> i64 { std::env::args().nth(i).expect("missing argument").parse().expect("integer argument") }
const M: i64 = 6364136223846793005;
const C: i64 = 1442695040888963407;
fn find_all(a: &[i64], n: usize, x0: i64, queries: i64) -> i64 {
    let (mut x, mut h) = (x0, 0i64);
    for _ in 0..queries {
        x = x.wrapping_mul(M).wrapping_add(C);
        let key = x >> 33 & 2147483647;
        let (mut base, mut size) = (0usize, n);
        while size > 1 {
            let half = size >> 1;
            if a[base + half] <= key { base += half }
            size -= half;
        }
        base += (a[base] < key) as usize;
        h = h.wrapping_add(base as i64);
        if base < n && a[base] == key { h = h.wrapping_add(base as i64) }
    }
    h
}
fn main() {
    let (mut x, n, queries) = (arg(1), arg(2), arg(3));
    let gap = 2147483648 / n;
    let mut a = vec![0i64; n as usize];
    for i in 0..n { x = x.wrapping_mul(M).wrapping_add(C); a[i as usize] = i * gap + (x >> 33 & 2147483647) % gap }
    println!("{}", find_all(&a, n as usize, x, queries));
}
