// Random lookups in a sorted array of i64.
// args: seed n queries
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
fn find_all(sorted: &[i64], rng: &mut Rng, queries: i64) -> i64 {
    let mut h = 0i64;
    for _ in 0..queries {
        h += match sorted.binary_search(&rng.next()) {
            Ok(i) => i as i64 * 2,
            Err(i) => i as i64,
        };
    }
    h
}

fn main() {
    let (seed, n, queries) = (arg(1) as u64, arg(2), arg(3));
    let mut rng = Rng(seed);
    // Distinct values spread over the range of the generator
    let gap = (1 << 31) / n;
    let sorted: Vec<i64> = (0..n).map(|i| i * gap + rng.next() % gap).collect();
    println!("{}", find_all(&sorted, &mut rng, queries));
}
