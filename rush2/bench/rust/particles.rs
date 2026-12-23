// Array of structures: move every particle and reflect it from the walls of a cube.
// args: seed n steps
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

#[derive(Clone, Copy)]
struct Particle {
    x: f64,
    y: f64,
    z: f64,
    vx: f64,
    vy: f64,
    vz: f64,
    mass: f64,
    hits: i64,
}

#[inline(never)]
fn step(ps: &mut [Particle], dt: f64) {
    for p in ps {
        p.x += p.vx * dt;
        p.y += p.vy * dt;
        p.z += p.vz * dt;
        if p.x < 0.0 || p.x > 1.0 {
            p.vx = -p.vx;
            p.hits += 1;
        }
        if p.y < 0.0 || p.y > 1.0 {
            p.vy = -p.vy;
            p.hits += 1;
        }
        if p.z < 0.0 || p.z > 1.0 {
            p.vz = -p.vz;
            p.hits += 1;
        }
    }
}

fn main() {
    let (seed, n, steps) = (arg(1) as u64, arg(2) as usize, arg(3));
    let mut rng = Rng(seed);
    let mut unit = || (rng.next() & 0xffff) as f64 / 65536.0;
    let mut ps: Vec<Particle> = (0..n)
        .map(|i| Particle {
            x: unit(),
            y: unit(),
            z: unit(),
            vx: unit() - 0.5,
            vy: unit() - 0.5,
            vz: unit() - 0.5,
            mass: 1.0 + (i & 7) as f64,
            hits: 0,
        })
        .collect();
    for _ in 0..steps {
        step(&mut ps, 0.0078125);
    }
    let energy: f64 = ps.iter().map(|p| p.mass * (p.x + p.y + p.z)).sum();
    let hits: i64 = ps.iter().map(|p| p.hits).sum();
    println!("{}", (energy * 1e6) as i64 ^ hits);
}
