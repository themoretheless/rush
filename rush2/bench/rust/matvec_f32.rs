// Dense f32 matrix times vector, one dot product a row, the core of a transformer layer.
// Values 0..=7 keep every sum exact in f32.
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
fn matvec(w: &[f32], x: &[f32], out: &mut [f32]) {
    for (row, o) in w.chunks_exact(x.len()).zip(out) {
        *o = row.iter().zip(x).map(|(a, b)| a * b).sum();
    }
}

fn main() {
    let (seed, n, reps) = (arg(1) as u64, arg(2) as usize, arg(3) as usize);
    let mut rng = Rng(seed);
    let w: Vec<f32> = (0..n * n).map(|_| (rng.next() & 7) as f32).collect();
    let mut x: Vec<f32> = (0..n).map(|_| (rng.next() & 7) as f32).collect();
    let mut out = vec![0.0; n];
    let mut h = 0i64;
    for r in 0..reps {
        matvec(&w, &x, &mut out);
        h = out.iter().step_by(17).fold(h, |h, x| h.wrapping_mul(31).wrapping_add(*x as i64));
        x[r % n] = (h & 7) as f32;
    }
    println!("{h}");
}
