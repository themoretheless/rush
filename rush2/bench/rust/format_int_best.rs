// Two digits at a time from a table, straight into a byte buffer: the itoa crate's method.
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

const PAIRS: [[u8; 2]; 100] = {
    let mut t = [[0; 2]; 100];
    let mut i = 0;
    while i < 100 {
        t[i] = [b'0' + (i / 10) as u8, b'0' + (i % 10) as u8];
        i += 1;
    }
    t
};

fn write(out: &mut Vec<u8>, x: i64) {
    let mut buf = [0u8; 21];
    let mut at = 20;
    buf[20] = b'\n';
    let mut v = x.unsigned_abs();
    while v >= 100 {
        at -= 2;
        buf[at..at + 2].copy_from_slice(&PAIRS[(v % 100) as usize]);
        v /= 100;
    }
    if v >= 10 {
        at -= 2;
        buf[at..at + 2].copy_from_slice(&PAIRS[v as usize]);
    } else {
        at -= 1;
        buf[at] = b'0' + v as u8;
    }
    if x < 0 {
        at -= 1;
        buf[at] = b'-';
    }
    out.extend_from_slice(&buf[at..]);
}

#[inline(never)]
fn format_all(xs: &[i64], out: &mut Vec<u8>) {
    out.clear();
    for &x in xs {
        write(out, x);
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
    let mut out = Vec::new();
    let mut h = 0i64;
    for r in 0..reps {
        format_all(&xs, &mut out);
        h = h.wrapping_mul(31).wrapping_add(out.len() as i64);
        h = out.iter().step_by(61).fold(h, |h, &b| h.wrapping_mul(31).wrapping_add(i64::from(b)));
        xs[r % n] = h & 0xffffff;
    }
    println!("{h}");
}
