// Decimal integers, one per line, parsed and added up.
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
fn total(text: &str) -> i64 {
    text.lines().map(|l| l.parse::<i64>().expect("digits")).fold(0, i64::wrapping_add)
}

fn main() {
    let (seed, n, reps) = (arg(1) as u64, arg(2) as usize, arg(3) as usize);
    let mut rng = Rng(seed);
    let mut text = String::new();
    for _ in 0..n {
        let x = rng.next();
        writeln!(text, "{}", if x & 1 == 0 { x >> (x & 31) } else { -x }).expect("memory");
    }
    let mut h = 0i64;
    let starts: Vec<usize> = std::iter::once(0).chain(text.match_indices('\n').map(|(i, _)| i + 1)).collect();
    for r in 0..reps {
        h = h.wrapping_mul(31).wrapping_add(total(&text[starts[r % n]..]));
    }
    println!("{h}");
}
