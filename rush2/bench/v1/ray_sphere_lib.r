use math
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
readonly struct Sphere { c: Vec3, r: float }
fn hit(s: Sphere, dir: Vec3) -> float {
  let b = dot3(s.c, dir)
  let c = dot3(s.c, s.c) - s.r * s.r
  let disc = b * b - c
  if disc < 0.0 { return -1.0 }
  return b - sqrt(disc)
}
fn shade(dir: Vec3, spheres: Sphere[], n: int, light: Vec3) -> float {
  mut best = 1.0e300
  mut h = -1
  for i in 0..n {
    let t = hit(spheres[i], dir)
    if t > 0.000001 && t < best { best = t; h = i }
  }
  if h < 0 { return 0.0 }
  mut l = dot3(unit3(dir * best - spheres[h].c), light)
  if l < 0.0 { l = 0.0 }
  return l + 0.1
}
fn render(spheres: Sphere[], n: int, w: int) -> float {
  let light = unit3(vec3(1, 1, -2))
  mut total = 0.0
  for y in 0..w {
    total += region {
      mut row = 0.0
      for x in 0..w {
        let dir = unit3(vec3(float(x) / float(w) - 0.5, float(y) / float(w) - 0.5, 1.0))
        row += shade(dir, spheres, n, light)
      }
      row
    }
  }
  return total
}
fn main(seed: int, n: int, w: int) -> int {
  mut spheres = array(n, Sphere { c: vec3(0, 0, 0), r: 0.0 })
  mut s = seed
  for i in 0..n {
    s = s * 6364136223846793005 + 1442695040888963407; let x = (float((s >> 33) & 65535) / 32768.0 - 1.0) * 6.0
    s = s * 6364136223846793005 + 1442695040888963407; let y = (float((s >> 33) & 65535) / 32768.0 - 1.0) * 6.0
    s = s * 6364136223846793005 + 1442695040888963407; let z = (float((s >> 33) & 65535) / 32768.0 - 1.0) * 4.0 + 12.0
    s = s * 6364136223846793005 + 1442695040888963407; let r = (float((s >> 33) & 65535) / 32768.0 - 1.0) * 0.5 + 1.0
    spheres[i] = Sphere { c: vec3(x, y, z), r: r }
  }
  return int(render(spheres, n, w) * 1000000.0)
}
main(arg(0), arg(1), arg(2))
