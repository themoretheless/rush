// Many short owned strings: format a key, keep it, then compare and hash every one, then free all.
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

fn hash(s: &str) -> u64 {
    s.bytes().fold(5381, |h, b| h.wrapping_mul(33) ^ u64::from(b))
}

fn main() {
    let (seed, n, reps) = (arg(1) as u64, arg(2) as usize, arg(3));
    let mut rng = Rng(seed);
    let mut h = 0u64;
    for _ in 0..reps {
        let keys: Vec<String> = (0..n).map(|_| format!("user:{}/name", rng.next() & 0xfffff)).collect();
        let equal = keys.windows(2).filter(|w| w[0] == w[1]).count();
        for k in &keys {
            h = h.wrapping_mul(31).wrapping_add(hash(k));
        }
        h ^= equal as u64;
    }
    println!("{}", h as i64);
}
