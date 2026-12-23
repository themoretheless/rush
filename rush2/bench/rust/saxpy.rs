// y[i] += a * x[i] on f32. Whole numbers and a in {-1, 1, 2, -2}: no rounding anywhere.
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
fn saxpy(y: &mut [f32], x: &[f32], a: f32) {
    for (y, x) in y.iter_mut().zip(x) {
        *y += a * x;
    }
}

fn main() {
    let (seed, n, reps) = (arg(1) as u64, arg(2) as usize, arg(3) as usize);
    let mut rng = Rng(seed);
    let x: Vec<f32> = (0..n).map(|_| (rng.next() & 15) as f32).collect();
    let mut y: Vec<f32> = (0..n).map(|_| (rng.next() & 15) as f32).collect();
    let mut h = seed as i64;
    for r in 0..reps {
        let a = [1.0, 2.0, -1.0, -2.0][r & 3];
        saxpy(&mut y, &x, a);
        h = h.wrapping_mul(31).wrapping_add(y[r % n] as i64);
    }
    println!("{h}");
}
