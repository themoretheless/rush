// A ring for one sender and one receiver. Each side keeps its own position and a copy of the other
// one; the shared counters are written once for 64 messages and read only when the copy says full
// or empty, so the threads seldom touch the same cache line. The sender flushes at the end.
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

use std::sync::atomic::{
    AtomicI64, AtomicUsize,
    Ordering::{Acquire, Relaxed, Release},
};

const PLACES: usize = 1024;
const BATCH: usize = 64;

/// Wait a little inside the core, then let other threads run.
fn pause(turns: &mut u32) {
    *turns += 1;
    if *turns < 2000 { std::hint::spin_loop() } else { std::thread::yield_now() }
}

/// A counter alone in its cache lines.
#[derive(Default)]
#[repr(align(128))]
struct Counter(AtomicUsize);

struct Ring {
    places: Box<[AtomicI64; PLACES]>,
    sent: Counter,
    received: Counter,
}

/// Position, how much of it the other side was told, and what is known about the other side.
struct Sender<'a>(&'a Ring, usize, usize, usize);
struct Receiver<'a>(&'a Ring, usize, usize);

impl Sender<'_> {
    fn flush(&mut self) {
        self.0.sent.0.store(self.1, Release);
        self.2 = self.1;
    }
    #[inline]
    fn send(&mut self, x: i64) {
        if self.1 - self.3 == PLACES {
            self.flush();
            let mut turns = 0;
            while self.1 - self.3 == PLACES {
                pause(&mut turns);
                self.3 = self.0.received.0.load(Acquire);
            }
        }
        self.0.places[self.1 % PLACES].store(x, Relaxed);
        self.1 += 1;
        if self.1 - self.2 == BATCH {
            self.flush();
        }
    }
}

impl Receiver<'_> {
    #[inline]
    fn recv(&mut self) -> i64 {
        if self.1 == self.2 {
            self.0.received.0.store(self.1, Release);
            let mut turns = 0;
            while self.1 == self.2 {
                pause(&mut turns);
                self.2 = self.0.sent.0.load(Acquire);
            }
        }
        let x = self.0.places[self.1 % PLACES].load(Relaxed);
        self.1 += 1;
        x
    }
}

fn main() {
    let (seed, count) = (arg(1) as u64, arg(2));
    let ring = Ring {
        places: Box::new([const { AtomicI64::new(0) }; PLACES]),
        sent: Counter::default(),
        received: Counter::default(),
    };
    let h = std::thread::scope(|s| {
        s.spawn(|| {
            let (mut rng, mut tx) = (Rng(seed), Sender(&ring, 0, 0, 0));
            for _ in 0..count {
                tx.send(rng.next());
            }
            tx.flush();
        });
        let mut rx = Receiver(&ring, 0, 0);
        (0..count).fold(0i64, |h, _| h.wrapping_mul(31).wrapping_add(rx.recv()))
    });
    println!("{h}");
}
