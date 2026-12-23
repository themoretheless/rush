// Product of two n x n matrices of f32, row-major, loop order i-k-j so the inner loop is an axpy.
// Whole numbers: no rounding.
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
fn matmul(a: &[f32], b: &[f32], c: &mut [f32], n: usize) {
    c.fill(0.0);
    for (row, out) in a.chunks_exact(n).zip(c.chunks_exact_mut(n)) {
        for (&x, line) in row.iter().zip(b.chunks_exact(n)) {
            for (o, &y) in out.iter_mut().zip(line) {
                *o += x * y;
            }
        }
    }
}

fn main() {
    let (seed, n, reps) = (arg(1) as u64, arg(2) as usize, arg(3) as usize);
    let mut rng = Rng(seed);
    let mut a: Vec<f32> = (0..n * n).map(|_| (rng.next() & 63) as f32).collect();
    let b: Vec<f32> = (0..n * n).map(|_| (rng.next() & 63) as f32).collect();
    let mut c = vec![0.0; n * n];
    let mut h = 0i64;
    for r in 0..reps {
        matmul(&a, &b, &mut c, n);
        h = c.iter().step_by(97).fold(h, |h, x| h.wrapping_mul(31).wrapping_add(*x as i64));
        a[r % (n * n)] = (h & 63) as f32;
    }
    println!("{h}");
}
