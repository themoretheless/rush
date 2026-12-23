// Dot product of f64 in strict order. Whole numbers below 2^12: the sum is exact in any order.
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
fn dot(a: &[f64], b: &[f64]) -> f64 {
    a.iter().zip(b).map(|(x, y)| x * y).sum()
}

fn main() {
    let (seed, n, reps) = (arg(1) as u64, arg(2) as usize, arg(3) as usize);
    let mut rng = Rng(seed);
    let mut a: Vec<f64> = (0..n).map(|_| (rng.next() & 0xfff) as f64).collect();
    let b: Vec<f64> = (0..n).map(|_| (rng.next() & 0xfff) as f64).collect();
    let mut h = 0i64;
    for r in 0..reps {
        h = h.wrapping_mul(31).wrapping_add(dot(&a, &b) as i64);
        a[r % n] = (h & 0xfff) as f64;
    }
    println!("{h}");
}
