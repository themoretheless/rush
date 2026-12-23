// Push into a vector that starts empty: capacity check, growth by reallocation, release.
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
fn collect(rng: &mut Rng, n: usize) -> Vec<i64> {
    let mut v = Vec::new();
    for _ in 0..n {
        let x = rng.next();
        if x & 7 != 0 {
            v.push(x);
        }
    }
    v
}

fn main() {
    let (seed, n, reps) = (arg(1) as u64, arg(2) as usize, arg(3));
    let mut rng = Rng(seed);
    let mut h = 0i64;
    for _ in 0..reps {
        let v = collect(&mut rng, n);
        h = h.wrapping_mul(31).wrapping_add(v.len() as i64 + v[v.len() / 2]);
    }
    println!("{h}");
}
