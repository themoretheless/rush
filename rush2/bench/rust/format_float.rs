// Shortest text that reads back as the same f64, one per line, into a reused string.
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

use std::fmt::Write;

#[inline(never)]
fn format_all(xs: &[f64], out: &mut String) {
    out.clear();
    for x in xs {
        writeln!(out, "{x}").expect("memory");
    }
}

fn main() {
    let (seed, n, reps) = (arg(1) as u64, arg(2) as usize, arg(3) as usize);
    let mut rng = Rng(seed);
    // 1.0..=1001.0 with a random fraction: 15 to 17 digits, never an exponent.
    let mut unit = || rng.next() as f64 / 2147483648.0 * 1000.0 + 1.0;
    let mut xs: Vec<f64> = (0..n).map(|_| unit()).collect();
    let mut out = String::new();
    let mut h = 0i64;
    for r in 0..reps {
        format_all(&xs, &mut out);
        h = h.wrapping_mul(31).wrapping_add(out.len() as i64);
        h = out.bytes().step_by(61).fold(h, |h, b| h.wrapping_mul(31).wrapping_add(i64::from(b)));
        xs[r % n] = (h & 0xffffff) as f64 * 0.0001 + 1.0;
    }
    println!("{h}");
}
