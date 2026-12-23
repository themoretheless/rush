// Softmax of a vector of f32 logits: maximum, exponent, sum, scale.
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
fn softmax(x: &[f32], out: &mut [f32]) {
    let max = x.iter().copied().fold(f32::NEG_INFINITY, f32::max);
    let mut sum = 0.0;
    for (o, x) in out.iter_mut().zip(x) {
        *o = (x - max).exp();
        sum += *o;
    }
    let scale = 1.0 / sum;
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
