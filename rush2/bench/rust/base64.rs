// Base64 encoding of a buffer into a reused one.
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

const ALPHABET: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

#[inline(never)]
fn encode(src: &[u8], out: &mut Vec<u8>) {
    out.clear();
    out.reserve(src.len().div_ceil(3) * 4);
    let sym = |v: u32| ALPHABET[(v & 63) as usize];
    let (groups, tail) = src.as_chunks::<3>();
    for g in groups {
        let v = u32::from_be_bytes([0, g[0], g[1], g[2]]);
        out.extend_from_slice(&[sym(v >> 18), sym(v >> 12), sym(v >> 6), sym(v)]);
    }
    match *tail {
        [a] => {
            let v = u32::from(a) << 16;
            out.extend_from_slice(&[sym(v >> 18), sym(v >> 12), b'=', b'=']);
        }
        [a, b] => {
            let v = u32::from(a) << 16 | u32::from(b) << 8;
            out.extend_from_slice(&[sym(v >> 18), sym(v >> 12), sym(v >> 6), b'=']);
        }
        _ => {}
    }
}

fn main() {
    let (seed, n, reps) = (arg(1) as u64, arg(2) as usize, arg(3) as usize);
    let mut rng = Rng(seed);
    let mut data: Vec<u8> = (0..n).map(|_| rng.next() as u8).collect();
    let mut out = Vec::new();
    let mut h = 0i64;
    for r in 0..reps {
        encode(&data, &mut out);
        h = out.iter().step_by(61).fold(h, |h, &b| h.wrapping_mul(31).wrapping_add(i64::from(b)));
        h = h.wrapping_mul(31).wrapping_add(i64::from(out[out.len() - 1]) * 7 + i64::from(out[out.len() - 2]));
        data[r % n] = h as u8;
    }
    println!("{h}");
}
