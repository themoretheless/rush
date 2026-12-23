// Nearest hit of w x w camera rays against n spheres, Lambert shading: small vector structs by value.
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

use std::ops::{Add, Mul, Sub};

#[derive(Clone, Copy)]
struct Vec3 {
    x: f64,
    y: f64,
    z: f64,
}

impl Add for Vec3 {
    type Output = Vec3;
    fn add(self, o: Vec3) -> Vec3 {
        Vec3 { x: self.x + o.x, y: self.y + o.y, z: self.z + o.z }
    }
}
impl Sub for Vec3 {
    type Output = Vec3;
    fn sub(self, o: Vec3) -> Vec3 {
        Vec3 { x: self.x - o.x, y: self.y - o.y, z: self.z - o.z }
    }
}
impl Mul<f64> for Vec3 {
    type Output = Vec3;
    fn mul(self, k: f64) -> Vec3 {
        Vec3 { x: self.x * k, y: self.y * k, z: self.z * k }
    }
}
impl Vec3 {
    fn dot(self, o: Vec3) -> f64 {
        self.x * o.x + self.y * o.y + self.z * o.z
    }
    fn unit(self) -> Vec3 {
        self * (1.0 / self.dot(self).sqrt())
    }
}

#[derive(Clone, Copy)]
struct Sphere {
    center: Vec3,
    radius: f64,
}

impl Sphere {
    /// Distance along the unit ray from the origin to the first hit.
    fn hit(&self, dir: Vec3) -> Option<f64> {
        let b = self.center.dot(dir);
        let c = self.center.dot(self.center) - self.radius * self.radius;
        let disc = b * b - c;
        if disc < 0.0 {
            return None;
        }
        let t = b - disc.sqrt();
        (t > 1e-6).then_some(t)
    }
}

fn shade(dir: Vec3, spheres: &[Sphere], light: Vec3) -> f64 {
    let mut nearest: Option<(f64, &Sphere)> = None;
    for s in spheres {
        if let Some(t) = s.hit(dir)
            && nearest.is_none_or(|(best, _)| t < best)
        {
            nearest = Some((t, s));
        }
    }
    match nearest {
        Some((t, s)) => (dir * t - s.center).unit().dot(light).max(0.0) + 0.1,
        None => 0.0,
    }
}

fn main() {
    let (seed, n, w) = (arg(1) as u64, arg(2) as usize, arg(3));
    let mut rng = Rng(seed);
    let mut c = |scale: f64| ((rng.next() & 0xffff) as f64 / 32768.0 - 1.0) * scale;
    let spheres: Vec<Sphere> = (0..n)
        .map(|_| Sphere {
            center: Vec3 { x: c(6.0), y: c(6.0), z: c(4.0) + 12.0 },
            radius: c(0.5) + 1.0,
        })
        .collect();
    let light = Vec3 { x: 1.0, y: 1.0, z: -2.0 }.unit();
    let mut total = 0.0;
    for y in 0..w {
        for x in 0..w {
            let dir = Vec3 {
                x: x as f64 / w as f64 - 0.5,
                y: y as f64 / w as f64 - 0.5,
                z: 1.0,
            }
            .unit();
            total += shade(dir, &spheres, light);
        }
    }
    println!("{}", (total * 1e6) as i64);
}
