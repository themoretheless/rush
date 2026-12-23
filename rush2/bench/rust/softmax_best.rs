// The exponent as a degree-six polynomial over sixteen lanes instead of a libm call per value.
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

const L: usize = 16;

/// exp for x <= 0; anything below -87 gives zero.
#[inline(always)]
fn exp(x: [f32; L]) -> [f32; L] {
    std::array::from_fn(|l| {
        let x = x[l].max(-87.3);
        let k = (x * std::f32::consts::LOG2_E).round_ties_even();
        let r = k.mul_add(-1.428_606_8e-6, k.mul_add(-0.693_145_75, x));
        let p = 1.0 / 720.0f32;
        let p = p.mul_add(r, 1.0 / 120.0);
        let p = p.mul_add(r, 1.0 / 24.0);
        let p = p.mul_add(r, 1.0 / 6.0);
        let p = p.mul_add(r, 0.5);
        let p = p.mul_add(r, 1.0);
        let p = p.mul_add(r, 1.0);
        // k is in -126..=0, so the scale is a normal number
        p * f32::from_bits(((k as i32 + 127) as u32) << 23)
    })
}

#[inline(never)]
fn softmax(x: &[f32], out: &mut [f32]) {
    assert!(x.len() % L == 0 && x.len() == out.len());
    let mut max = [f32::NEG_INFINITY; L];
    for c in x.as_chunks::<L>().0 {
        for l in 0..L {
            max[l] = if c[l] > max[l] { c[l] } else { max[l] };
        }
    }
    let max = max.into_iter().fold(f32::NEG_INFINITY, f32::max);
    let mut sums = [0.0; L];
    for (c, o) in x.as_chunks::<L>().0.iter().zip(out.as_chunks_mut::<L>().0) {
        *o = exp(c.map(|x| x - max));
        for l in 0..L {
            sums[l] += o[l];
        }
    }
    let scale = 1.0 / sums.iter().sum::<f32>();
    for o in out {
        *o *= scale;
    }
}

fn main() {
    let (seed, n, reps) = (arg(1) as u64, arg(2) as usize, arg(3) as usize);
    let mut rng = Rng(seed);
    let mut x: Vec<f32> = (0..n).map(|_| (rng.next() & 0xffff) as f32 / 4096.0).collect();
    let mut out = vec![0.0; n];
    let mut total = 0.0f64;
    for r in 0..reps {
        softmax(&x, &mut out);
        total += f64::from(out[r % n]) * n as f64;
        x[(r * 13) % n] = (r & 15) as f32;
    }
    println!("{}", (total * 1e6) as i64);
}
