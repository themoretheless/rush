// Running sum of i64 into a second array: a chain of additions with one store each.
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
fn prefix_sum(a: &[i64], out: &mut [i64]) {
    let mut s = 0i64;
    for (o, x) in out.iter_mut().zip(a) {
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
