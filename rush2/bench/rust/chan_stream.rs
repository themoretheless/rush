// One thread sends numbers, one receives them, through a bounded channel of 1024 places.
// args: seed count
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

use std::sync::mpsc::sync_channel;

fn main() {
    let (seed, count) = (arg(1) as u64, arg(2));
    let (tx, rx) = sync_channel::<i64>(1024);
    let h = std::thread::scope(|s| {
        s.spawn(move || {
            let mut rng = Rng(seed);
            for _ in 0..count {
                tx.send(rng.next()).expect("receiver");
            }
        });
        rx.into_iter().fold(0i64, |h, x| h.wrapping_mul(31).wrapping_add(x))
    });
    println!("{h}");
}
