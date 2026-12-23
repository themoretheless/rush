// Sum of f64 with sixteen running lanes: the reordering the strict form forbids.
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

const L: usize = 16;

#[inline(never)]
fn sum(a: &[f64]) -> f64 {
    let mut lanes = [0.0; L];
    let (chunks, tail) = a.as_chunks::<L>();
    for c in chunks {
        for l in 0..L {
            lanes[l] += c[l];
        }
    }
    lanes.iter().chain(tail).sum()
}

fn main() {
    let (seed, n, reps) = (arg(1) as u64, arg(2) as usize, arg(3) as usize);
    let mut rng = Rng(seed);
    let mut a: Vec<f64> = (0..n).map(|_| (rng.next() & 0xfffff) as f64).collect();
    let mut h = 0i64;
    for r in 0..reps {
        h = h.wrapping_mul(31).wrapping_add(sum(&a) as i64);
        a[r % n] = (h & 0xfffff) as f64;
    }
    println!("{h}");
}
