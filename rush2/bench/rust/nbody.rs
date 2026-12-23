// Five-body gravity, symplectic Euler: scalar f64 with sqrt and division, structs in a small array.
// args: seed steps
fn arg(i: usize) -> i64 {
    std::env::args().nth(i).expect("missing argument").parse().expect("integer argument")
}

const DAYS: f64 = 365.24;
const SOLAR_MASS: f64 = 4.0 * std::f64::consts::PI * std::f64::consts::PI;

struct Body {
    x: [f64; 3],
    v: [f64; 3],
    mass: f64,
}

fn planets() -> [Body; 5] {
    let day = |v: [f64; 3]| v.map(|c| c * DAYS);
    [
        Body { x: [0.0; 3], v: [0.0; 3], mass: SOLAR_MASS },
        Body {
            x: [4.84143144246472090e+00, -1.16032004402742839e+00, -1.03622044471123109e-01],
            v: day([1.66007664274403694e-03, 7.69901118419740425e-03, -6.90460016972063023e-05]),
            mass: 9.54791938424326609e-04 * SOLAR_MASS,
        },
        Body {
            x: [8.34336671824457987e+00, 4.12479856412430479e+00, -4.03523417114321381e-01],
            v: day([-2.76742510726241309e-03, 4.99852801234917238e-03, 2.30417297573763929e-05]),
            mass: 2.85885980666130812e-04 * SOLAR_MASS,
        },
        Body {
            x: [1.28943695621391310e+01, -1.51111514016986312e+01, -2.23307578892655734e-01],
            v: day([2.96460137564761618e-03, 2.37847173959480950e-03, -2.96589568540237556e-05]),
            mass: 4.36624404335156298e-05 * SOLAR_MASS,
        },
        Body {
            x: [1.53796971148509165e+01, -2.59193146099879641e+01, 1.79258772950371181e-01],
            v: day([2.68067772490389322e-03, 1.62824170038242295e-03, -9.51592254519715870e-05]),
            mass: 5.15138902046611451e-05 * SOLAR_MASS,
        },
    ]
}

fn offset_momentum(bodies: &mut [Body; 5]) {
    for k in 0..3 {
        let p: f64 = bodies.iter().map(|b| b.v[k] * b.mass).sum();
        bodies[0].v[k] = -p / SOLAR_MASS;
    }
}

fn energy(bodies: &[Body; 5]) -> f64 {
    let mut e = 0.0;
    for (i, b) in bodies.iter().enumerate() {
        e += 0.5 * b.mass * b.v.iter().map(|v| v * v).sum::<f64>();
        for c in &bodies[i + 1..] {
            let d2: f64 = (0..3).map(|k| (b.x[k] - c.x[k]).powi(2)).sum();
            e -= b.mass * c.mass / d2.sqrt();
        }
    }
    e
}

fn advance(bodies: &mut [Body; 5], dt: f64) {
    let mut rest = &mut bodies[..];
    while let Some((b, others)) = rest.split_first_mut() {
        for c in others.iter_mut() {
            let d = [b.x[0] - c.x[0], b.x[1] - c.x[1], b.x[2] - c.x[2]];
            let d2 = d[0] * d[0] + d[1] * d[1] + d[2] * d[2];
            let mag = dt / (d2 * d2.sqrt());
            let (mb, mc) = (b.mass * mag, c.mass * mag);
            for k in 0..3 {
                b.v[k] -= d[k] * mc;
                c.v[k] += d[k] * mb;
            }
        }
        rest = others;
    }
    for b in bodies {
        for k in 0..3 {
            b.x[k] += dt * b.v[k];
        }
    }
}

fn main() {
    let (seed, steps) = (arg(1), arg(2));
    let mut bodies = planets();
    bodies[1].x[0] += (seed % 100) as f64 * 1e-6;
    offset_momentum(&mut bodies);
    for _ in 0..steps {
        advance(&mut bodies, 0.01);
    }
    println!("{}", (energy(&bodies) * 1e12) as i64);
}
