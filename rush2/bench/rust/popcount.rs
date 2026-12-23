// Set bits in an array of 64-bit words.
// args: seed n reps
fn arg(i: usize) -> i64 {
    std::env::args().nth(i).expect("missing argument").parse().expect("integer argument")
}

#[inline(never)]
fn ones(a: &[u64]) -> u64 {
    a.iter().map(|x| u64::from(x.count_ones())).sum()
}

fn main() {
    let (seed, n, reps) = (arg(1) as u64, arg(2) as usize, arg(3) as usize);
    let mut x = seed;
    let mut a: Vec<u64> = (0..n)
        .map(|_| {
            x = x.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            x
        })
        .collect();
    let mut h = 0u64;
    for r in 0..reps {
        h = h.wrapping_mul(31).wrapping_add(ones(&a));
        a[r % n] ^= h;
    }
    println!("{}", h as i64);
}
