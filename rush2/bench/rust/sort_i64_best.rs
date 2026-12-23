// Least-significant-digit radix sort, eleven bits a pass, passes with one bucket skipped.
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

const BITS: u32 = 11;
const PASSES: usize = 6;
const BUCKETS: usize = 1 << BITS;

fn digit(x: i64, pass: usize) -> usize {
    // The sign bit is flipped so that negative keys come first.
    ((x as u64 ^ 1 << 63) >> (BITS as usize * pass)) as usize & (BUCKETS - 1)
}

fn radix_sort(a: &mut Vec<i64>, spare: &mut Vec<i64>) {
    spare.resize(a.len(), 0);
    let mut counts = vec![[0u32; BUCKETS]; PASSES];
    for &x in a.iter() {
        for (pass, c) in counts.iter_mut().enumerate() {
            c[digit(x, pass)] += 1;
        }
    }
    for (pass, c) in counts.iter_mut().enumerate() {
        if c.iter().any(|&k| k as usize == a.len()) {
            continue;
        }
        let mut at = 0;
        for k in c.iter_mut() {
            at += std::mem::replace(k, at);
        }
        for &x in a.iter() {
            let slot = &mut c[digit(x, pass)];
            spare[*slot as usize] = x;
            *slot += 1;
        }
        std::mem::swap(a, spare);
    }
}

fn main() {
    let (seed, n, reps) = (arg(1) as u64, arg(2) as usize, arg(3));
    let mut rng = Rng(seed);
    let mut spare = Vec::new();
    let mut h = 0i64;
    for _ in 0..reps {
        let mut a: Vec<i64> = (0..n).map(|_| (rng.next() << 31) ^ rng.next()).collect();
        radix_sort(&mut a, &mut spare);
        assert!(a.is_sorted());
        h = a.iter().step_by(997).fold(h, |h, x| h.wrapping_mul(31).wrapping_add(*x));
    }
    println!("{h}");
}
