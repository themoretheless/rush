// Binary GCD (Stein) with count-trailing-zeros: no division at all.
// args: seed n
fn arg(i: usize) -> i64 {
    std::env::args().nth(i).expect("missing argument").parse().expect("integer argument")
}

struct Rng(u64);
impl Rng {
    fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        self.0 >> 33
    }
}

fn gcd(mut a: u64, mut b: u64) -> u64 {
    if a == 0 || b == 0 {
        return a | b;
    }
    let shift = (a | b).trailing_zeros();
    a >>= a.trailing_zeros();
    b >>= b.trailing_zeros();
    while a != b {
        // a and b are odd here, so the difference is even and not zero
        let d = a.abs_diff(b);
        a = a.min(b);
        b = d >> d.trailing_zeros();
    }
    a << shift
}

fn main() {
    let (seed, n) = (arg(1), arg(2));
    let mut rng = Rng(seed as u64);
    let total: u64 = (0..n).map(|_| gcd(rng.next(), rng.next())).sum();
    println!("{total}");
}
