// Turn every value into an integer whose order is the total order of floats, then radix sort.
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

const BITS: usize = 11;
const PASSES: usize = 6;
const BUCKETS: usize = 1 << BITS;

fn key(x: f64) -> u64 {
    let b = x.to_bits();
    b ^ (((b as i64 >> 63) as u64) | 1 << 63)
}

fn value(k: u64) -> f64 {
    f64::from_bits(k ^ ((((k ^ 1 << 63) as i64 >> 63) as u64) | 1 << 63))
}

fn digit(k: u64, pass: usize) -> usize {
    (k >> (BITS * pass)) as usize & (BUCKETS - 1)
}

fn sort(a: &mut [f64], keys: &mut Vec<u64>, spare: &mut Vec<u64>) {
    keys.clear();
    spare.resize(a.len(), 0);
    let mut counts = vec![[0u32; BUCKETS]; PASSES];
    keys.extend(a.iter().map(|&x| key(x)));
    for &k in keys.iter() {
        for (pass, c) in counts.iter_mut().enumerate() {
            c[digit(k, pass)] += 1;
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
        for &k in keys.iter() {
            let slot = &mut c[digit(k, pass)];
            spare[*slot as usize] = k;
            *slot += 1;
        }
        std::mem::swap(keys, spare);
    }
    for (x, &k) in a.iter_mut().zip(keys.iter()) {
        *x = value(k);
    }
}

fn main() {
    let (seed, n, reps) = (arg(1) as u64, arg(2) as usize, arg(3));
    let mut rng = Rng(seed);
    let (mut keys, mut spare) = (Vec::new(), Vec::new());
    let mut h = 0i64;
    for _ in 0..reps {
        let mut a: Vec<f64> = (0..n)
            .map(|_| ((rng.next() << 31) ^ rng.next()) as f64 / 4611686018427387904.0 * 2.0 - 1.0)
            .collect();
        sort(&mut a, &mut keys, &mut spare);
        assert!(a.is_sorted());
        h = a.iter().step_by(997).fold(h, |h, x| h.wrapping_mul(31).wrapping_add((x * 1e15) as i64));
    }
    println!("{h}");
}
