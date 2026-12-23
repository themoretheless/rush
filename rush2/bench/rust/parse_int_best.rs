// The same without line slices, UTF-8 or overflow checks: a multiply and an add per digit.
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
fn total(text: &[u8]) -> i64 {
    let mut sum = 0i64;
    let mut bytes = text.iter();
    while let Some(&first) = bytes.next() {
        let negative = first == b'-';
        let mut v = if negative { 0 } else { i64::from(first - b'0') };
        for &b in bytes.by_ref() {
            let d = b.wrapping_sub(b'0');
            if d > 9 {
                break;
            }
            v = v * 10 + i64::from(d);
        }
        sum = sum.wrapping_add(if negative { -v } else { v });
    }
    sum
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
        h = h.wrapping_mul(31).wrapping_add(total(&text.as_bytes()[starts[r % n]..]));
    }
    println!("{h}");
}
