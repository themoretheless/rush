// Sum of a large i64 array over four scoped threads, started for every sum.
// args: seed n reps threads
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

fn par_sum(a: &[i64], threads: usize) -> i64 {
    std::thread::scope(|s| {
        let parts: Vec<_> = a
            .chunks(a.len().div_ceil(threads))
            .map(|part| s.spawn(move || part.iter().sum::<i64>()))
            .collect();
        parts.into_iter().map(|p| p.join().expect("worker")).sum()
    })
}

fn main() {
    let (seed, n, reps, threads) = (arg(1) as u64, arg(2) as usize, arg(3), arg(4) as usize);
    let mut rng = Rng(seed);
    let mut a: Vec<i64> = (0..n).map(|_| rng.next()).collect();
    let mut h = 0i64;
    for r in 0..reps as usize {
        h = h.wrapping_mul(31).wrapping_add(par_sum(&a, threads));
        a[r % n] = h & 1023;
    }
    println!("{h}");
}
