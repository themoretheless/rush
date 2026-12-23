// Sort random f64 values of both signs.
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

fn main() {
    let (seed, n, reps) = (arg(1) as u64, arg(2) as usize, arg(3));
    let mut rng = Rng(seed);
    let mut h = 0i64;
    for _ in 0..reps {
        let mut a: Vec<f64> = (0..n)
            .map(|_| ((rng.next() << 31) ^ rng.next()) as f64 / 4611686018427387904.0 * 2.0 - 1.0)
            .collect();
        a.sort_unstable_by(f64::total_cmp);
        assert!(a.is_sorted());
        h = a.iter().step_by(997).fold(h, |h, x| h.wrapping_mul(31).wrapping_add((x * 1e15) as i64));
    }
    println!("{h}");
}
