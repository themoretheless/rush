// Counts in bytes, folded before a counter can overflow: one compare and one add per 16 bytes.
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
fn lines(data: &[u8]) -> usize {
    let few = |c: &[u8]| c.iter().map(|&b| u8::from(b == b'\n')).sum::<u8>();
    data.chunks(192).map(|c| usize::from(few(c))).sum()
}

fn main() {
    let (seed, n, reps) = (arg(1) as u64, arg(2) as usize, arg(3) as usize);
    let mut rng = Rng(seed);
    let mut data: Vec<u8> = (0..n).map(|_| (rng.next() % 96) as u8 + 10).collect();
    let mut h = 0i64;
    for r in 0..reps {
        h = h.wrapping_mul(31).wrapping_add(lines(&data) as i64);
        data[r % n] = (h & 15) as u8;
    }
    println!("{h}");
}
