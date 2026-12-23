// Jacobi step on an n x n grid of f64: mean of four neighbours, two grids swapped every step.
// args: seed n steps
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
fn step(src: &[f64], dst: &mut [f64], n: usize) {
    let rows = src.windows(3 * n).step_by(n);
    for (w, out) in rows.zip(dst[n..].chunks_exact_mut(n)) {
        let (up, rest) = w.split_at(n);
        let (mid, down) = rest.split_at(n);
        for j in 1..n - 1 {
            out[j] = (up[j] + down[j] + mid[j - 1] + mid[j + 1]) * 0.25;
        }
    }
}

fn main() {
    let (seed, n, steps) = (arg(1) as u64, arg(2) as usize, arg(3));
    let mut rng = Rng(seed);
    let mut a: Vec<f64> = (0..n * n).map(|_| (rng.next() & 0xfff) as f64).collect();
    let mut b = a.clone();
    for _ in 0..steps {
        step(&a, &mut b, n);
        std::mem::swap(&mut a, &mut b);
    }
    let total: f64 = a.iter().sum();
    println!("{}", (total * 1024.0) as i64);
}
