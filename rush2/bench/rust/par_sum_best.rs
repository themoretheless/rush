// The same sum on threads that live for the whole run, each the owner of its part of the array.
// args: seed n reps threads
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

use std::sync::mpsc::channel;

/// An element to change before the sum: index and value.
type Change = Option<(usize, i64)>;

fn main() {
    let (seed, n, reps, threads) = (arg(1) as u64, arg(2) as usize, arg(3) as usize, arg(4) as usize);
    let mut rng = Rng(seed);
    let size = n.div_ceil(threads);
    let mut h = 0i64;
    std::thread::scope(|s| {
        let (sums, results) = channel::<i64>();
        let orders: Vec<_> = (0..n)
            .step_by(size)
            .map(|start| {
                let mut part: Vec<i64> = (start..n.min(start + size)).map(|_| rng.next()).collect();
                let (order, orders) = channel::<Change>();
                let sums = sums.clone();
                s.spawn(move || {
                    for change in orders {
                        if let Some((i, x)) = change {
                            part[i] = x;
                        }
                        sums.send(part.iter().sum()).expect("main thread");
                    }
                });
                order
            })
            .collect();
        let mut change: Change = None;
        let mut changed = 0;
        for r in 0..reps {
            for (t, order) in orders.iter().enumerate() {
                order.send(change.filter(|_| t == changed)).expect("worker");
            }
            let total: i64 = results.iter().take(orders.len()).sum();
            h = h.wrapping_mul(31).wrapping_add(total);
            changed = r % n / size;
            change = Some((r % n % size, h & 1023));
        }
    });
    println!("{h}");
}
