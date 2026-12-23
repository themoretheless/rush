// Byte histogram: a load, an add and a store that depend on the previous one when bytes repeat.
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
fn histogram(data: &[u8], counts: &mut [u64; 256]) {
    for &b in data {
        counts[b as usize] += 1;
    }
}

fn main() {
    let (seed, n, reps) = (arg(1) as u64, arg(2) as usize, arg(3) as usize);
    let mut rng = Rng(seed);
    // Skewed on purpose: the product of two small numbers repeats often.
    let mut data: Vec<u8> = (0..n).map(|_| { let x = rng.next(); ((x & 15) * (x >> 4 & 15)) as u8 }).collect();
    let mut counts = [0u64; 256];
    let mut h = 0u64;
    for r in 0..reps {
        histogram(&data, &mut counts);
        h = h.wrapping_mul(31).wrapping_add(counts[r & 255]);
        data[r % n] = h as u8;
    }
    let sum = counts.iter().enumerate().fold(h, |h, (i, c)| h.wrapping_mul(31).wrapping_add(c * i as u64));
    println!("{}", sum as i64);
}
