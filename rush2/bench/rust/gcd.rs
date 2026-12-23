// Euclid's algorithm over pairs of 31-bit numbers: integer division latency.
// args: seed n
fn arg(i: usize) -> i64 {
    std::env::args().nth(i).expect("missing argument").parse().expect("integer argument")
}

struct Rng(u64);
impl Rng {
    fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        self.0 >> 33
    }
}

fn gcd(mut a: u64, mut b: u64) -> u64 {
    while b != 0 {
        (a, b) = (b, a % b);
    }
    a
}

fn main() {
    let (seed, n) = (arg(1), arg(2));
    let mut rng = Rng(seed as u64);
    let total: u64 = (0..n).map(|_| gcd(rng.next(), rng.next())).sum();
    println!("{total}");
}
