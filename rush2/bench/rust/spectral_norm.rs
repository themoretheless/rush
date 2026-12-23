// Largest singular value of an implicit matrix: strict-order f64 sums over 1/(int expression).
// args: seed n rounds
fn arg(i: usize) -> i64 {
    std::env::args().nth(i).expect("missing argument").parse().expect("integer argument")
}

fn a(i: usize, j: usize) -> f64 {
    1.0 / ((i + j) * (i + j + 1) / 2 + i + 1) as f64
}

fn mul_a(v: &[f64], out: &mut [f64]) {
    for (i, o) in out.iter_mut().enumerate() {
        *o = v.iter().enumerate().map(|(j, x)| a(i, j) * x).sum();
    }
}

fn mul_at(v: &[f64], out: &mut [f64]) {
    for (i, o) in out.iter_mut().enumerate() {
        *o = v.iter().enumerate().map(|(j, x)| a(j, i) * x).sum();
    }
}

fn main() {
    let (seed, n, rounds) = (arg(1), arg(2) as usize, arg(3));
    let mut u: Vec<f64> = (0..n).map(|i| 1.0 + ((i as i64 * seed) % 7) as f64 * 0.01).collect();
    let mut v = vec![0.0; n];
    let mut t = vec![0.0; n];
    for _ in 0..rounds {
        mul_a(&u, &mut t);
        mul_at(&t, &mut v);
        mul_a(&v, &mut t);
        mul_at(&t, &mut u);
    }
    let uv: f64 = u.iter().zip(&v).map(|(a, b)| a * b).sum();
    let vv: f64 = v.iter().map(|b| b * b).sum();
    println!("{}", ((uv / vv).sqrt() * 1e12) as i64);
}
