// Start of a process, one argument read, one line printed. Subtracted from every other workload.
// args: seed
fn arg(i: usize) -> i64 {
    std::env::args().nth(i).expect("missing argument").parse().expect("integer argument")
}

fn main() {
    println!("{}", arg(1));
}
