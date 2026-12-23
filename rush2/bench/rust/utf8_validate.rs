// Strict UTF-8 validation of mixed text: runs of ASCII, Cyrillic, CJK and emoji.
// args: seed chars reps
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

/// Runs of 1..=16 characters from one script; half of the runs are ASCII.
fn text(rng: &mut Rng, chars: usize) -> Vec<u8> {
    let mut out = String::from(" ");
    let mut left = 0;
    let mut script = 0;
    for _ in 0..chars {
        if left == 0 {
            left = 1 + (rng.next() & 15);
            script = rng.next() & 7;
        }
        left -= 1;
        let x = rng.next() as u32;
        let c = match script {
            0..=3 => 0x20 + x % 95,
            4 | 5 => 0x410 + x % 64,
            6 => 0x4e00 + x % 0x5000,
            _ => 0x1f600 + x % 64,
        };
        out.push(char::from_u32(c).expect("scalar"));
    }
    out.into_bytes()
}

#[inline(never)]
fn valid(data: &[u8]) -> bool {
    std::str::from_utf8(data).is_ok()
}

fn main() {
    let (seed, chars, reps) = (arg(1) as u64, arg(2) as usize, arg(3));
    let mut rng = Rng(seed);
    let mut data = text(&mut rng, chars);
    let mut h = data.len() as i64;
    for _ in 0..reps {
        h = h.wrapping_mul(31).wrapping_add(i64::from(valid(&data)));
        data[0] = 32 + (h & 63) as u8;
    }
    println!("{h}");
}
