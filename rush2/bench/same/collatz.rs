// The algorithm of v1/collatz.r line by line, sums wrap around as there.
fn arg(i: usize) -> i64 { std::env::args().nth(i).expect("missing argument").parse().expect("integer argument") }
fn longest(first: i64, n: i64) -> i64 {
    let (mut best, mut start) = (0i64, 0i64);
    for x0 in first..first + n {
        let mut x = x0;
        let mut steps = 0i64;
        while x != 1 {
            if x & 1 == 0 { x >>= 1 } else { x = x.wrapping_mul(3).wrapping_add(1) }
            steps = steps.wrapping_add(1);
        }
        if steps > best { best = steps; start = x0 }
    }
    best * 1000000000 + start
}
fn main() { println!("{}", longest(arg(1) % 1000 + 1, arg(2))) }
