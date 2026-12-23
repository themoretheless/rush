// The algorithm of v1/prefix_sum.r line by line, sums wrap around as there.
fn arg(i: usize) -> i64 { std::env::args().nth(i).expect("missing argument").parse().expect("integer argument") }
const M: i64 = 6364136223846793005;
const C: i64 = 1442695040888963407;
fn prefix_sum(a: &[i64], out: &mut [i64], n: usize) {
    let mut s = 0i64;
    for i in 0..n { s = s.wrapping_add(a[i]); out[i] = s }
}
fn main() {
    let (mut x, n, reps) = (arg(1), arg(2) as usize, arg(3) as usize);
    let (mut a, mut out) = (vec![0i64; n], vec![0i64; n]);
    for i in 0..n { x = x.wrapping_mul(M).wrapping_add(C); a[i] = x >> 33 & 2147483647 }
    let mut h = 0i64;
    for r in 0..reps {
        prefix_sum(&a, &mut out, n);
        h = h.wrapping_mul(31).wrapping_add(out[n - 1] ^ out[r % n]);
        a[r % n] = h & 1048575;
    }
    println!("{h}");
}
