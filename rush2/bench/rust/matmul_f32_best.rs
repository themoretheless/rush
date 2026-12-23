// Register-blocked kernel: 4 rows of A against a packed strip of 16 columns of B, fused multiply-add.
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

const MR: usize = 4;
const NR: usize = 16;

/// `strip` holds NR columns of B row after row; adds MR x NR dot products into `out`.
#[inline(always)]
fn kernel(rows: [&[f32]; MR], strip: &[[f32; NR]], out: &mut [[f32; NR]; MR]) {
    let mut acc = [[0.0; NR]; MR];
    for (k, line) in strip.iter().enumerate() {
        for (row, acc) in rows.iter().zip(&mut acc) {
            let x = row[k];
            for (o, y) in acc.iter_mut().zip(line) {
                *o = x.mul_add(*y, *o);
            }
        }
    }
    *out = acc;
}

#[inline(never)]
fn matmul(a: &[f32], b: &[f32], c: &mut [f32], n: usize, strip: &mut Vec<[f32; NR]>) {
    assert!(n % MR == 0 && n % NR == 0);
    for j in (0..n).step_by(NR) {
        strip.clear();
        strip.extend(b.chunks_exact(n).map(|r| <[f32; NR]>::try_from(&r[j..j + NR]).expect("NR columns")));
        for i in (0..n).step_by(MR) {
            let rows: [&[f32]; MR] = std::array::from_fn(|r| &a[(i + r) * n..][..n]);
            let mut out = [[0.0; NR]; MR];
            kernel(rows, strip, &mut out);
            for (r, line) in out.iter().enumerate() {
                c[(i + r) * n + j..][..NR].copy_from_slice(line);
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
    let mut strip = Vec::with_capacity(n);
    let mut h = 0i64;
    for r in 0..reps {
        matmul(&a, &b, &mut c, n, &mut strip);
        h = c.iter().step_by(97).fold(h, |h, x| h.wrapping_mul(31).wrapping_add(*x as i64));
        a[r % (n * n)] = (h & 63) as f32;
    }
    println!("{h}");
}
