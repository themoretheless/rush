// Eight interleaved branch-free searches: the loads of different queries overlap in time.
// args: seed n queries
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

const L: usize = 8;

#[inline(never)]
fn find_all(sorted: &[i64], rng: &mut Rng, queries: i64) -> i64 {
    let mut h = 0i64;
    let mut left = queries as usize;
    while left > 0 {
        let lanes = left.min(L);
        let mut keys = [0i64; L];
        keys[..lanes].fill_with(|| rng.next());
        let mut base = [0usize; L];
        let mut size = sorted.len();
        while size > 1 {
            let half = size / 2;
            for l in 0..L {
                base[l] = if sorted[base[l] + half - 1] < keys[l] { base[l] + half } else { base[l] };
            }
            size -= half;
        }
        for l in 0..lanes {
            // base is the first index not below the key, except for a key above everything
            let i = base[l] + usize::from(sorted[base[l]] < keys[l]);
            h += if sorted.get(i) == Some(&keys[l]) { i as i64 * 2 } else { i as i64 };
        }
        left -= lanes;
    }
    h
}

fn main() {
    let (seed, n, queries) = (arg(1) as u64, arg(2), arg(3));
    let mut rng = Rng(seed);
    let gap = (1 << 31) / n;
    let sorted: Vec<i64> = (0..n).map(|i| i * gap + rng.next() % gap).collect();
    println!("{}", find_all(&sorted, &mut rng, queries));
}
