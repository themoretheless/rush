// SHA-256 of a buffer with the SHA-2 instructions of the processor.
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

const K: [u32; 64] = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];

const START: [u32; 8] = [
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
];

/// Four rounds an instruction pair; the features are on through target-cpu=native.
#[target_feature(enable = "sha2")]
fn compress(state: &mut [u32; 8], block: &[u8; 64]) {
    use std::arch::aarch64::*;
    let word = |i: usize| -> uint32x4_t {
        let w: [u32; 4] = std::array::from_fn(|k| u32::from_be_bytes(block.as_chunks::<4>().0[i * 4 + k]));
        // SAFETY: w holds the sixteen bytes that are read
        unsafe { vld1q_u32(w.as_ptr()) }
    };
    // SAFETY: state and K hold the sixteen bytes that are read from each index
    let load = |s: &[u32]| unsafe { vld1q_u32(s[..4].as_ptr()) };
    let (abcd0, efgh0) = (load(&state[..4]), load(&state[4..]));
    let (mut abcd, mut efgh) = (abcd0, efgh0);
    let mut w = [word(0), word(1), word(2), word(3)];
    for i in 0..16 {
        let x = vaddq_u32(w[i & 3], load(&K[i * 4..]));
        if i < 12 {
            w[i & 3] = vsha256su1q_u32(vsha256su0q_u32(w[i & 3], w[(i + 1) & 3]), w[(i + 2) & 3], w[(i + 3) & 3]);
        }
        let before = abcd;
        abcd = vsha256hq_u32(abcd, efgh, x);
        efgh = vsha256h2q_u32(efgh, before, x);
    }
    // SAFETY: each half of state holds the sixteen bytes that are written
    unsafe {
        vst1q_u32(state[..4].as_mut_ptr(), vaddq_u32(abcd, abcd0));
        vst1q_u32(state[4..].as_mut_ptr(), vaddq_u32(efgh, efgh0));
    }
}

#[inline(never)]
#[target_feature(enable = "sha2")]
fn sha256(data: &[u8]) -> [u32; 8] {
    let mut state = START;
    let (blocks, tail) = data.as_chunks::<64>();
    for block in blocks {
        compress(&mut state, block);
    }
    let mut last = [0u8; 128];
    last[..tail.len()].copy_from_slice(tail);
    last[tail.len()] = 0x80;
    let end = if tail.len() < 56 { 64 } else { 128 };
    last[end - 8..end].copy_from_slice(&(data.len() as u64 * 8).to_be_bytes());
    for block in last[..end].as_chunks::<64>().0 {
        compress(&mut state, block);
    }
    state
}

fn digest(data: &[u8]) -> [u32; 8] {
    // SAFETY: every Apple and current ARM server core has the SHA-2 instructions
    unsafe { sha256(data) }
}

fn main() {
    let (seed, n, reps) = (arg(1) as u64, arg(2) as usize, arg(3) as usize);
    let mut rng = Rng(seed);
    let mut data: Vec<u8> = (0..n).map(|_| rng.next() as u8).collect();
    let mut h = 0i64;
    for r in 0..reps {
        h = digest(&data).iter().fold(h, |h, &x| h.wrapping_mul(31).wrapping_add(i64::from(x)));
        data[r % n] = h as u8;
    }
    println!("{h}");
}
