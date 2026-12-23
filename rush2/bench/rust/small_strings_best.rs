// One buffer for all the bytes, spans instead of strings, digits written by hand.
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

fn hash(s: &[u8]) -> u64 {
    s.iter().fold(5381, |h, &b| h.wrapping_mul(33) ^ u64::from(b))
}

fn push_number(out: &mut Vec<u8>, mut v: u32) {
    let mut digits = [0u8; 10];
    let mut at = digits.len();
    loop {
        at -= 1;
        digits[at] = b'0' + (v % 10) as u8;
        v /= 10;
        if v == 0 {
            break;
        }
    }
    out.extend_from_slice(&digits[at..]);
}

fn main() {
    let (seed, n, reps) = (arg(1) as u64, arg(2) as usize, arg(3));
    let mut rng = Rng(seed);
    let mut bytes = Vec::with_capacity(n * 20);
    let mut ends = Vec::with_capacity(n + 1);
    let mut h = 0u64;
    for _ in 0..reps {
        bytes.clear();
        ends.clear();
        ends.push(0);
        for _ in 0..n {
            bytes.extend_from_slice(b"user:");
            push_number(&mut bytes, (rng.next() & 0xfffff) as u32);
            bytes.extend_from_slice(b"/name");
            ends.push(bytes.len());
        }
        let equal =
            ends.windows(3).filter(|e| bytes[e[0]..e[1]] == bytes[e[1]..e[2]]).count();
        for e in ends.windows(2) {
            h = h.wrapping_mul(31).wrapping_add(hash(&bytes[e[0]..e[1]]));
        }
        h ^= equal as u64;
    }
    println!("{}", h as i64);
}
