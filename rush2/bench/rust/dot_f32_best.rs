// Dot product of f32 with thirty-two running lanes of fused multiply-add.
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

const L: usize = 32;

#[inline(never)]
fn dot(a: &[f32], b: &[f32]) -> f32 {
    let mut lanes = [0.0; L];
    let (ca, ta) = a.as_chunks::<L>();
    let (cb, tb) = b.as_chunks::<L>();
    for (x, y) in ca.iter().zip(cb) {
        for l in 0..L {
            lanes[l] = x[l].mul_add(y[l], lanes[l]);
        }
    }
    lanes.iter().sum::<f32>() + ta.iter().zip(tb).map(|(x, y)| x * y).sum::<f32>()
}

fn main() {
    let (seed, n, reps) = (arg(1) as u64, arg(2) as usize, arg(3) as usize);
    let mut rng = Rng(seed);
    let mut a: Vec<f32> = (0..n).map(|_| (rng.next() & 15) as f32).collect();
    let b: Vec<f32> = (0..n).map(|_| (rng.next() & 15) as f32).collect();
    let mut h = 0i64;
    for r in 0..reps {
        h = h.wrapping_mul(31).wrapping_add(dot(&a, &b) as i64);
        a[r % n] = (h & 15) as f32;
    }
    println!("{h}");
}
