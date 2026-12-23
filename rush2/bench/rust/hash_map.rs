// Insert n integer keys into a hash map that starts empty, then look up hits and misses.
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

use std::collections::HashMap;

fn main() {
    let (seed, n, reps) = (arg(1) as u64, arg(2), arg(3));
    let mut rng = Rng(seed);
    let mut h = 0i64;
    for _ in 0..reps {
        let salt = rng.next();
        let mut map: HashMap<i64, i64> = HashMap::new();
        for i in 0..n {
            *map.entry((i ^ salt).wrapping_mul(0x5bd1e995)).or_insert(0) += i;
        }
        let mut hits = 0;
        for i in 0..2 * n {
            if let Some(v) = map.get(&(i ^ salt).wrapping_mul(0x5bd1e995)) {
                hits += v & 7;
            }
        }
        h = h.wrapping_mul(31).wrapping_add(hits + map.len() as i64);
    }
    println!("{h}");
}
