// Split a text on spaces and count every word in a hash map keyed by string slices.
// args: seed words reps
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

use std::collections::HashMap;

/// Words of 2..=9 letters from a vocabulary of 4096; small numbers are drawn more often.
fn text(rng: &mut Rng, words: usize) -> String {
    let mut out = String::new();
    for _ in 0..words {
        let mut id = (rng.next() & 4095).min(rng.next() & 4095);
        let len = 2 + id % 8;
        for _ in 0..len {
            out.push((b'a' + (id % 26) as u8) as char);
            id = id * 7 + 5;
        }
        out.push(' ');
    }
    out
}

#[inline(never)]
fn count(text: &str) -> i64 {
    let mut seen: HashMap<&str, i64> = HashMap::new();
    for w in text.split_ascii_whitespace() {
        *seen.entry(w).or_insert(0) += 1;
    }
    seen.len() as i64 * 1_000_000 + seen.iter().map(|(w, c)| c * c % 1009 * w.len() as i64).sum::<i64>()
}

fn main() {
    let (seed, words, reps) = (arg(1) as u64, arg(2) as usize, arg(3));
    let mut rng = Rng(seed);
    let text = text(&mut rng, words);
    let mut h = 0i64;
    for r in 0..reps as usize {
        h = h.wrapping_mul(31).wrapping_add(count(&text[..text.len() - r]));
    }
    println!("{h}");
}
