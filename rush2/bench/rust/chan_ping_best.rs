// The same exchange over one atomic slot in each direction, a waiting side spins before it yields:
// what a channel costs when both ends belong to one thread each and nobody sleeps.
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

use std::sync::atomic::{
    AtomicI64, AtomicUsize,
    Ordering::{Acquire, Relaxed, Release},
};

/// Wait a little inside the core, then let other threads run.
fn pause(turns: &mut u32) {
    *turns += 1;
    if *turns < 2000 { std::hint::spin_loop() } else { std::thread::yield_now() }
}

/// One place; the sides take turns, so a message can never overwrite another one.
#[derive(Default)]
#[repr(align(128))]
struct Slot {
    sent: AtomicUsize,
    value: AtomicI64,
}

impl Slot {
    fn send(&self, number: usize, x: i64) {
        self.value.store(x, Relaxed);
        self.sent.store(number + 1, Release);
    }
    fn recv(&self, number: usize) -> i64 {
        let mut turns = 0;
        while self.sent.load(Acquire) <= number {
            pause(&mut turns);
        }
        self.value.load(Relaxed)
    }
}

fn main() {
    let (seed, trips) = (arg(1) as u64, arg(2) as usize);
    let mut rng = Rng(seed);
    let (ping, pong) = (Slot::default(), Slot::default());
    let mut h = 0i64;
    std::thread::scope(|s| {
        s.spawn(|| {
            for i in 0..trips {
                pong.send(i, ping.recv(i) * 3 + 1);
            }
        });
        for i in 0..trips {
            ping.send(i, (h ^ rng.next()) & 0xffff);
            h = h.wrapping_mul(31).wrapping_add(pong.recv(i));
        }
    });
    println!("{h}");
}
