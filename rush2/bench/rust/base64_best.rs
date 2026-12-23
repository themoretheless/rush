// 48 bytes to 64 symbols a pass with NEON: de-interleave, shift, look up in a 64-byte table.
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

use std::arch::aarch64::*;

const ALPHABET: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

#[target_feature(enable = "neon")]
#[inline(never)]
fn encode(src: &[u8], out: &mut Vec<u8>) {
    out.clear();
    out.resize(src.len().div_ceil(3) * 4, 0);
    // SAFETY: the reference covers sixty-four readable bytes
    let table = unsafe { vld1q_u8_x4(ALPHABET.as_ptr()) };
    let low6 = vdupq_n_u8(0x3f);
    let (blocks, tail) = src.as_chunks::<48>();
    let (rows, rest) = out.as_chunks_mut::<64>();
    for (b, o) in blocks.iter().zip(rows.iter_mut()) {
        // SAFETY: b covers forty-eight readable bytes
        let uint8x16x3_t(x, y, z) = unsafe { vld3q_u8(b.as_ptr()) };
        let s0 = vshrq_n_u8::<2>(x);
        let s1 = vandq_u8(vsliq_n_u8::<4>(vshrq_n_u8::<4>(y), x), low6);
        let s2 = vandq_u8(vsliq_n_u8::<2>(vshrq_n_u8::<6>(z), y), low6);
        let s3 = vandq_u8(z, low6);
        let r = uint8x16x4_t(
            vqtbl4q_u8(table, s0),
            vqtbl4q_u8(table, s1),
            vqtbl4q_u8(table, s2),
            vqtbl4q_u8(table, s3),
        );
        // SAFETY: o covers sixty-four writable bytes
        unsafe { vst4q_u8(o.as_mut_ptr(), r) };
    }
    let rest = if rows.len() > blocks.len() { rows.last_mut().expect("row").as_mut_slice() } else { rest };
    let sym = |v: u32| ALPHABET[(v & 63) as usize];
    for (g, o) in tail.chunks(3).zip(rest.chunks_exact_mut(4)) {
        let v = u32::from(g[0]) << 16
            | u32::from(*g.get(1).unwrap_or(&0)) << 8
            | u32::from(*g.get(2).unwrap_or(&0));
        o.copy_from_slice(&[sym(v >> 18), sym(v >> 12), sym(v >> 6), sym(v)]);
        for pad in &mut o[1 + g.len()..] {
            *pad = b'=';
        }
    }
}

fn main() {
    let (seed, n, reps) = (arg(1) as u64, arg(2) as usize, arg(3) as usize);
    let mut rng = Rng(seed);
    let mut data: Vec<u8> = (0..n).map(|_| rng.next() as u8).collect();
    let mut out = Vec::new();
    let mut h = 0i64;
    for r in 0..reps {
        // SAFETY: every aarch64 target of this suite has NEON
        unsafe { encode(&data, &mut out) };
        h = out.iter().step_by(61).fold(h, |h, &b| h.wrapping_mul(31).wrapping_add(i64::from(b)));
        h = h.wrapping_mul(31).wrapping_add(i64::from(out[out.len() - 1]) * 7 + i64::from(out[out.len() - 2]));
        data[r % n] = h as u8;
    }
    println!("{h}");
}
