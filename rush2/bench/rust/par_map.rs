// Apply an integer mixing function to every element of an array, in place, over scoped threads.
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

fn mix(mut x: u64) -> u64 {
    for _ in 0..8 {
        x = x.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        x ^= x >> 33;
    }
    x
}

fn par_map(a: &mut [u64], threads: usize) {
    std::thread::scope(|s| {
        for part in a.chunks_mut(a.len().div_ceil(threads)) {
            s.spawn(move || {
                for x in part {
                    *x = mix(*x);
                }
            });
        }
    });
}

fn main() {
    let (seed, n, reps, threads) = (arg(1) as u64, arg(2) as usize, arg(3), arg(4) as usize);
    let mut rng = Rng(seed);
    let mut a: Vec<u64> = (0..n).map(|_| rng.next() as u64).collect();
    for _ in 0..reps {
        par_map(&mut a, threads);
    }
    let h = a.iter().fold(0u64, |h, x| h.wrapping_mul(31).wrapping_add(*x));
    println!("{}", h as i64);
}
