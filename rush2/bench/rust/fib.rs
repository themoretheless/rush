// Naive double recursion that counts its own calls: cost of call, return and a compare.
// args: seed n
fn arg(i: usize) -> i64 {
    std::env::args().nth(i).expect("missing argument").parse().expect("integer argument")
}

fn calls(n: i64) -> i64 {
    if n < 2 { 1 } else { calls(n - 1) + calls(n - 2) + 1 }
}

fn main() {
    let (seed, n) = (arg(1), arg(2));
    println!("{}", calls(n) ^ seed);
}
