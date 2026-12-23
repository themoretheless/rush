// How many i64 values lie in a half-open interval: a data-dependent condition, no branch needed.
// args: seed n reps
fn arg(i: usize) -> i64 {
    std::env::args().nth(i).expect("missing argument").parse().expect("integer argument")
}

/// Upper 31 bits of a 64-bit linear congruential generator, the same in every implementation.
struct Rng(u64);
impl Rng {
    fn next(&mut self) -> i64 {
        self.0 = self.0.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        (self.0 >> 33) as i64
    }
}

#[inline(never)]
fn within(a: &[i64], lo: i64, hi: i64) -> usize {
    a.iter().filter(|&&x| x >= lo && x < hi).count()
}

fn main() {
    let (seed, n, reps) = (arg(1) as u64, arg(2) as usize, arg(3) as usize);
    let mut rng = Rng(seed);
    let mut a: Vec<i64> = (0..n).map(|_| rng.next()).collect();
    let mut h = 0i64;
    for r in 0..reps {
        let lo = h & 0x3fffffff;
        h = h.wrapping_mul(31).wrapping_add(within(&a, lo, lo + 0x40000000) as i64);
        a[r % n] = h & 0x7fffffff;
    }
    println!("{h}");
}
