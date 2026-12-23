// Running sum of i64 into a second array, four elements a round.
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

/// Two vectors a round: the sums inside of four elements first, then the running sum, which enters every output once.
#[inline(never)]
fn prefix_sum(a: &[i64], out: &mut [i64]) {
    use std::arch::aarch64::*;
    let (fours, rest) = a.as_chunks::<4>();
    let (out_fours, out_rest) = out[..a.len()].as_chunks_mut::<4>();
    // SAFETY: every load and store is one half of an array of four
    let s = unsafe {
        let zero = vdupq_n_s64(0);
        let mut s = zero;
        for (o, x) in out_fours.iter_mut().zip(fours) {
            let (x, y) = (vld1q_s64(x.as_ptr()), vld1q_s64(x.as_ptr().add(2)));
            let x = vaddq_s64(x, vextq_s64::<1>(zero, x));
            let y = vaddq_s64(y, vextq_s64::<1>(zero, y));
            let y = vaddq_s64(y, vdupq_laneq_s64::<1>(x));
            vst1q_s64(o.as_mut_ptr(), vaddq_s64(s, x));
            vst1q_s64(o.as_mut_ptr().add(2), vaddq_s64(s, y));
            s = vaddq_s64(s, vdupq_laneq_s64::<1>(y));
        }
        vgetq_lane_s64::<0>(s)
    };
    let mut s = s;
    for (o, x) in out_rest.iter_mut().zip(rest) {
        s = s.wrapping_add(*x);
        *o = s;
    }
}

fn main() {
    let (seed, n, reps) = (arg(1) as u64, arg(2) as usize, arg(3) as usize);
    let mut rng = Rng(seed);
    let mut a: Vec<i64> = (0..n).map(|_| rng.next()).collect();
    let mut out = vec![0; n];
    let mut h = 0i64;
    for r in 0..reps {
        prefix_sum(&a, &mut out);
        h = h.wrapping_mul(31).wrapping_add(out[n - 1] ^ out[r % n]);
        a[r % n] = h & 0xfffff;
    }
    println!("{h}");
}
