// Escape-time iteration over a w x w grid: scalar f64 arithmetic with an early exit.
// args: seed w max_iter
fn arg(i: usize) -> i64 {
    std::env::args().nth(i).expect("missing argument").parse().expect("integer argument")
}

fn escape(cr: f64, ci: f64, limit: u32) -> u32 {
    let (mut zr, mut zi) = (0.0, 0.0);
    for i in 0..limit {
        let (r2, i2) = (zr * zr, zi * zi);
        if r2 + i2 > 4.0 {
            return i;
        }
        zi = 2.0 * zr * zi + ci;
        zr = r2 - i2 + cr;
    }
    limit
}

fn main() {
    let (seed, w, limit) = (arg(1), arg(2), arg(3) as u32);
    let shift = (seed % 97) as f64 * 0.0001;
    let step = 2.5 / w as f64;
    let mut total = 0u64;
    for y in 0..w {
        let ci = y as f64 * step - 1.25 + shift;
        for x in 0..w {
            let cr = x as f64 * step - 2.0 + shift;
            total += u64::from(escape(cr, ci, limit));
        }
    }
    println!("{total}");
}
