// Sum of 64-bit integers: a reduction that may be split into lanes freely.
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
fn sum(a: &[i64]) -> i64 {
    a.iter().sum()
}

fn main() {
    let (seed, n, reps) = (arg(1) as u64, arg(2) as usize, arg(3) as usize);
    let mut rng = Rng(seed);
    let mut a: Vec<i64> = (0..n).map(|_| rng.next()).collect();
    let mut h = 0i64;
    for r in 0..reps {
        h = h.wrapping_mul(31).wrapping_add(sum(&a));
        a[r % n] = h & 0xfffff;
    }
    println!("{h}");
}
