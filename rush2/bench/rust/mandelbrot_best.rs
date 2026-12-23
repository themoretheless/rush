// Eight pixels at a time in fixed arrays, which LLVM turns into NEON lanes.
// args: seed w max_iter
fn arg(i: usize) -> i64 {
    std::env::args().nth(i).expect("missing argument").parse().expect("integer argument")
}

const L: usize = 8;
type V = [f64; L];

fn map2(a: V, b: V, f: impl Fn(f64, f64) -> f64) -> V {
    std::array::from_fn(|i| f(a[i], b[i]))
}

fn escape(cr: V, ci: f64, limit: u32) -> u64 {
    let (mut zr, mut zi) = ([0.0; L], [0.0; L]);
    let mut count = [0u64; L];
    for _ in 0..limit {
        let r2 = map2(zr, zr, |a, b| a * b);
        let i2 = map2(zi, zi, |a, b| a * b);
        let mag = map2(r2, i2, |a, b| a + b);
        // A lane that has left never comes back: its value only grows or turns into NaN.
        let mut alive = 0;
        for i in 0..L {
            let inside = u64::from(mag[i] <= 4.0);
            count[i] += inside;
            alive |= inside;
        }
        if alive == 0 {
            break;
        }
        zi = map2(zr, zi, |a, b| 2.0 * a * b + ci);
        let re = map2(r2, i2, |a, b| a - b);
        zr = map2(re, cr, |a, b| a + b);
    }
    count.iter().sum()
}

fn main() {
    let (seed, w, limit) = (arg(1), arg(2) as usize, arg(3) as u32);
    let shift = (seed % 97) as f64 * 0.0001;
    let step = 2.5 / w as f64;
    let mut total = 0;
    assert_eq!(w % L, 0);
    for y in 0..w {
        let ci = y as f64 * step - 1.25 + shift;
        for x in (0..w).step_by(L) {
            let cr = std::array::from_fn(|i| (x + i) as f64 * step - 2.0 + shift);
            total += escape(cr, ci, limit);
        }
    }
    println!("{total}");
}
