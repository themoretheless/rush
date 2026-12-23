// Two threads pass a number back and forth through two bounded channels.
// args: seed trips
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
    let (seed, trips) = (arg(1) as u64, arg(2));
    let mut rng = Rng(seed);
    let (ping, from_main) = sync_channel::<i64>(1);
    let (pong, from_peer) = sync_channel::<i64>(1);
    let mut h = 0i64;
    std::thread::scope(|s| {
        s.spawn(move || {
            for x in from_main {
                pong.send(x * 3 + 1).expect("main thread");
            }
        });
        for _ in 0..trips {
            ping.send((h ^ rng.next()) & 0xffff).expect("peer thread");
            h = h.wrapping_mul(31).wrapping_add(from_peer.recv().expect("peer thread"));
        }
        drop(ping);
    });
    println!("{h}");
}
