// 3x4 affine transform of an array of f32 points, then normalisation: the vertex-shader shape.
// args: seed n reps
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

use std::ops::{Add, Mul};

#[derive(Clone, Copy)]
struct Vec3 {
    x: f32,
    y: f32,
    z: f32,
}

impl Add for Vec3 {
    type Output = Vec3;
    fn add(self, o: Vec3) -> Vec3 {
        Vec3 { x: self.x + o.x, y: self.y + o.y, z: self.z + o.z }
    }
}

impl Mul<f32> for Vec3 {
    type Output = Vec3;
    fn mul(self, k: f32) -> Vec3 {
        Vec3 { x: self.x * k, y: self.y * k, z: self.z * k }
    }
}

impl Vec3 {
    fn dot(self, o: Vec3) -> f32 {
        self.x * o.x + self.y * o.y + self.z * o.z
    }
    fn unit(self) -> Vec3 {
        self * (1.0 / self.dot(self).sqrt())
    }
}

struct Affine {
    x: Vec3,
    y: Vec3,
    z: Vec3,
    t: Vec3,
}

impl Affine {
    fn rotation(angle: f32, t: Vec3) -> Affine {
        let (s, c) = angle.sin_cos();
        Affine {
            x: Vec3 { x: c, y: s, z: 0.0 },
            y: Vec3 { x: -s, y: c, z: 0.0 },
            z: Vec3 { x: 0.0, y: 0.0, z: 1.0 },
            t,
        }
    }
    fn apply(&self, p: Vec3) -> Vec3 {
        self.x * p.x + self.y * p.y + self.z * p.z + self.t
    }
}

#[inline(never)]
fn transform(m: &Affine, points: &[Vec3], out: &mut [Vec3]) {
    for (o, p) in out.iter_mut().zip(points) {
        *o = m.apply(*p).unit();
    }
}

fn main() {
    let (seed, n, reps) = (arg(1) as u64, arg(2) as usize, arg(3) as usize);
    let mut rng = Rng(seed);
    let mut c = || (rng.next() & 0xffff) as f32 / 8192.0 - 4.0;
    let points: Vec<Vec3> = (0..n).map(|_| Vec3 { x: c(), y: c(), z: c() }).collect();
    let mut out = points.clone();
    let mut total = 0.0f64;
    for r in 0..reps {
        let shift = out[r % n].x * 0.125;
        let m = Affine::rotation(r as f32 * 0.001, Vec3 { x: shift, y: 5.0, z: 7.0 });
        transform(&m, &points, &mut out);
        total += f64::from(out[(r * 7) % n].dot(Vec3 { x: 1.0, y: 2.0, z: 3.0 }));
    }
    println!("{}", (total * 1e6) as i64);
}
