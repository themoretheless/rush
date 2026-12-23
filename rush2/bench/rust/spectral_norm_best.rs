// The same sums split into eight running lanes: division runs two or four at a time.
// args: seed n rounds
fn arg(i: usize) -> i64 {
    std::env::args().nth(i).expect("missing argument").parse().expect("integer argument")
}

const L: usize = 8;

/// `at(i, j)` is the integer denominator, exact in f64 for any size used here.
fn mul(v: &[f64], out: &mut [f64], at: impl Fn(f64, f64) -> f64) {
    assert_eq!(v.len() % L, 0);
    for (i, o) in out.iter_mut().enumerate() {
        let i = i as f64;
        let mut lanes = [0.0; L];
        let mut j: [f64; L] = std::array::from_fn(|l| l as f64);
        for c in v.chunks_exact(L) {
            for l in 0..L {
                lanes[l] += c[l] / at(i, j[l]);
                j[l] += L as f64;
            }
        }
        *o = lanes.iter().sum();
    }
}

fn denominator(i: f64, j: f64) -> f64 {
    let s = i + j;
    s * (s + 1.0) * 0.5 + i + 1.0
}

fn main() {
    let (seed, n, rounds) = (arg(1), arg(2) as usize, arg(3));
    let mut u: Vec<f64> = (0..n).map(|i| 1.0 + ((i as i64 * seed) % 7) as f64 * 0.01).collect();
    let mut v = vec![0.0; n];
    let mut t = vec![0.0; n];
    for _ in 0..rounds {
        mul(&u, &mut t, denominator);
        mul(&t, &mut v, |i, j| denominator(j, i));
        mul(&v, &mut t, denominator);
        mul(&t, &mut u, |i, j| denominator(j, i));
    }
    let uv: f64 = u.iter().zip(&v).map(|(a, b)| a * b).sum();
    let vv: f64 = v.iter().map(|b| b * b).sum();
    println!("{}", ((uv / vv).sqrt() * 1e12) as i64);
}
