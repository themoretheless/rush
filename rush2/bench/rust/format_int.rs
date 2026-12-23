// Integers to decimal text, one per line, into a reused string.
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
fn format_all(xs: &[i64], out: &mut String) {
    out.clear();
    for x in xs {
        writeln!(out, "{x}").expect("memory");
    }
}

fn main() {
    let (seed, n, reps) = (arg(1) as u64, arg(2) as usize, arg(3) as usize);
    let mut rng = Rng(seed);
    let mut xs: Vec<i64> = (0..n)
        .map(|_| {
            let x = rng.next();
            if x & 1 == 0 { x >> (x & 31) } else { -x }
        })
        .collect();
    let mut out = String::new();
    let mut h = 0i64;
    for r in 0..reps {
        format_all(&xs, &mut out);
        h = h.wrapping_mul(31).wrapping_add(out.len() as i64);
        h = out.bytes().step_by(61).fold(h, |h, b| h.wrapping_mul(31).wrapping_add(i64::from(b)));
        xs[r % n] = h & 0xffffff;
    }
    println!("{h}");
}
