// The same count with a multiply hash over eight bytes at a time, an open table and a byte scan.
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

/// Words of 2..=9 letters from a vocabulary of 4096; small numbers are drawn more often.
fn text(rng: &mut Rng, words: usize) -> Vec<u8> {
    let mut out = Vec::new();
    for _ in 0..words {
        let mut id = (rng.next() & 4095).min(rng.next() & 4095);
        let len = 2 + id % 8;
        for _ in 0..len {
            out.push(b'a' + (id % 26) as u8);
            id = id * 7 + 5;
        }
        out.push(b' ');
    }
    out
}

#[derive(Clone, Copy, Default)]
struct Slot<'a> {
    word: &'a [u8],
    count: i64,
}

fn hash(word: &[u8]) -> u64 {
    let mut h = word.len() as u64;
    let (whole, tail) = word.as_chunks::<8>();
    let mut last = [0; 8];
    last[..tail.len()].copy_from_slice(tail);
    for c in whole.iter().chain([&last]) {
        h = (h ^ u64::from_le_bytes(*c)).wrapping_mul(0x9e37_79b9_7f4a_7c15);
        h ^= h >> 32;
    }
    h
}

#[inline(never)]
fn count(text: &[u8]) -> i64 {
    let mut slots = vec![Slot::default(); 1024];
    let mut used = 0;
    for w in text.split(|&b| b == b' ').filter(|w| !w.is_empty()) {
        let mask = slots.len() - 1;
        let mut at = hash(w) as usize & mask;
        while slots[at].count != 0 && slots[at].word != w {
            at = (at + 1) & mask;
        }
        slots[at].word = w;
        slots[at].count += 1;
        if slots[at].count == 1 {
            used += 1;
            if used * 2 > slots.len() {
                slots = grow(&slots);
            }
        }
    }
    let sum: i64 = slots.iter().map(|s| s.count * s.count % 1009 * s.word.len() as i64).sum();
    used as i64 * 1_000_000 + sum
}

fn grow<'a>(old: &[Slot<'a>]) -> Vec<Slot<'a>> {
    let mut slots = vec![Slot::default(); old.len() * 2];
    let mask = slots.len() - 1;
    for s in old.iter().filter(|s| s.count != 0) {
        let mut at = hash(s.word) as usize & mask;
        while slots[at].count != 0 {
            at = (at + 1) & mask;
        }
        slots[at] = *s;
    }
    slots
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
