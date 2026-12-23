// Structure of arrays with branch-free reflection: every axis is a loop LLVM vectorizes.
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
fn axis(x: &mut [f64], v: &mut [f64], hits: &mut [i64], dt: f64) {
    for ((x, v), h) in x.iter_mut().zip(v).zip(hits) {
        *x += *v * dt;
        let out = (*x < 0.0) | (*x > 1.0);
        *v = if out { -*v } else { *v };
        *h += i64::from(out);
    }
}

fn main() {
    let (seed, n, steps) = (arg(1) as u64, arg(2) as usize, arg(3));
    let mut rng = Rng(seed);
    let mut unit = || (rng.next() & 0xffff) as f64 / 65536.0;
    let mut x = [vec![0.0; n], vec![0.0; n], vec![0.0; n]];
    let mut v = [vec![0.0; n], vec![0.0; n], vec![0.0; n]];
    let mut mass = vec![0.0; n];
    let mut hits = vec![0i64; n];
    for i in 0..n {
        for a in &mut x {
            a[i] = unit();
        }
        for a in &mut v {
            a[i] = unit() - 0.5;
        }
        mass[i] = 1.0 + (i & 7) as f64;
    }
    for _ in 0..steps {
        for (x, v) in x.iter_mut().zip(&mut v) {
            axis(x, v, &mut hits, 0.0078125);
        }
    }
    let energy: f64 = (0..n).map(|i| mass[i] * (x[0][i] + x[1][i] + x[2][i])).sum();
    println!("{}", (energy * 1e6) as i64 ^ hits.iter().sum::<i64>());
}
