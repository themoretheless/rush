// The same scene with sphere data in columns: eight discriminants a pass, one mask test for the misses.
// args: seed n w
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

struct Scene {
    x: Vec<[f64; L]>,
    y: Vec<[f64; L]>,
    z: Vec<[f64; L]>,
    c: Vec<[f64; L]>,
}

fn unit(v: [f64; 3]) -> [f64; 3] {
    let k = 1.0 / (v[0] * v[0] + v[1] * v[1] + v[2] * v[2]).sqrt();
    v.map(|a| a * k)
}

fn shade(d: [f64; 3], s: &Scene, light: [f64; 3]) -> f64 {
    let mut best = (f64::INFINITY, 0, 0);
    for (g, (((x, y), z), c)) in s.x.iter().zip(&s.y).zip(&s.z).zip(&s.c).enumerate() {
        let mut b = [0.0; L];
        let mut disc = [0.0; L];
        let mut any = 0u64;
        for l in 0..L {
            b[l] = z[l].mul_add(d[2], y[l].mul_add(d[1], x[l] * d[0]));
            disc[l] = b[l].mul_add(b[l], -c[l]);
            any |= u64::from(disc[l] >= 0.0);
        }
        if any == 0 {
            continue;
        }
        for l in 0..L {
            if disc[l] >= 0.0 {
                let t = b[l] - disc[l].sqrt();
                if t > 1e-6 && t < best.0 {
                    best = (t, g, l);
                }
            }
        }
    }
    let (t, g, l) = best;
    if t == f64::INFINITY {
        return 0.0;
    }
    let n = unit([d[0] * t - s.x[g][l], d[1] * t - s.y[g][l], d[2] * t - s.z[g][l]]);
    (n[0] * light[0] + n[1] * light[1] + n[2] * light[2]).max(0.0) + 0.1
}

fn main() {
    let (seed, n, w) = (arg(1) as u64, arg(2) as usize, arg(3));
    let mut rng = Rng(seed);
    let mut r = |scale: f64| ((rng.next() & 0xffff) as f64 / 32768.0 - 1.0) * scale;
    let groups = n.div_ceil(L);
    // Unused lanes keep an infinite constant term and can never be hit.
    let mut s = Scene {
        x: vec![[0.0; L]; groups],
        y: vec![[0.0; L]; groups],
        z: vec![[0.0; L]; groups],
        c: vec![[f64::INFINITY; L]; groups],
    };
    for i in 0..n {
        let (x, y, z) = (r(6.0), r(6.0), r(4.0) + 12.0);
        let radius = r(0.5) + 1.0;
        let (g, l) = (i / L, i % L);
        (s.x[g][l], s.y[g][l], s.z[g][l]) = (x, y, z);
        s.c[g][l] = x * x + y * y + z * z - radius * radius;
    }
    let light = unit([1.0, 1.0, -2.0]);
    let mut total = 0.0;
    for y in 0..w {
        for x in 0..w {
            let d = unit([x as f64 / w as f64 - 0.5, y as f64 / w as f64 - 0.5, 1.0]);
            total += shade(d, &s, light);
        }
    }
    println!("{}", (total * 1e6) as i64);
}
