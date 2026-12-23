// Longest Collatz chain among `n` starts from a seeded offset: unpredictable branch, shifts, adds.
// args: seed n
fn arg(i: usize) -> i64 {
    std::env::args().nth(i).expect("missing argument").parse().expect("integer argument")
}

fn chain(mut x: u64) -> u64 {
    let mut steps = 0;
    while x != 1 {
        x = if x % 2 == 0 { x / 2 } else { 3 * x + 1 };
        steps += 1;
    }
    steps
}

fn main() {
    let (seed, n) = (arg(1) as u64, arg(2) as u64);
    let first = seed % 1000 + 1;
    let (best, start) = (first..first + n)
        .map(|x| (chain(x), x))
        .fold((0, 0), |a, b| if b.0 > a.0 { b } else { a });
    println!("{}", best * 1_000_000_000 + start);
}
