// Nearest hit of w x w camera rays against n spheres, Lambert shading. Vector math is written out:
// a vec3 operator allocates its result, and an Option<float> would be a heap object.
// args: seed n w
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
readonly struct Sphere { x: float, y: float, z: float, r: float }
fn render(spheres: Sphere[], n: int, w: int) -> float {
  let k = 1.0 / sqrt(6.0)
  let lx = k
  let ly = k
  let lz = -2.0 * k
  mut total = 0.0
  for y in 0..w {
    for x in 0..w {
      mut dx = float(x) / float(w) - 0.5
      mut dy = float(y) / float(w) - 0.5
      mut dz = 1.0
      let q = 1.0 / sqrt(dx * dx + dy * dy + dz * dz)
      dx = dx * q
      dy = dy * q
      dz = dz * q
      mut best = 1.0e300
      mut hit = -1
      for i in 0..n {
        let s = spheres[i]
        let b = s.x * dx + s.y * dy + s.z * dz
        let c = s.x * s.x + s.y * s.y + s.z * s.z - s.r * s.r
        let disc = b * b - c
        if disc >= 0.0 {
          let t = b - sqrt(disc)
          if t > 0.000001 && t < best { best = t; hit = i }
        }
      }
      if hit >= 0 {
        let s = spheres[hit]
        mut nx = dx * best - s.x
        mut ny = dy * best - s.y
        mut nz = dz * best - s.z
        let u = 1.0 / sqrt(nx * nx + ny * ny + nz * nz)
        mut l = (nx * lx + ny * ly + nz * lz) * u
        if l < 0.0 { l = 0.0 }
        total += l + 0.1
      }
    }
  }
  return total
}
fn main(seed: int, n: int, w: int) -> int {
  mut spheres = array(n, Sphere { x: 0.0, y: 0.0, z: 0.0, r: 0.0 })
  mut s = seed
  for i in 0..n {
    s = s * 6364136223846793005 + 1442695040888963407; let x = (float((s >> 33) & 65535) / 32768.0 - 1.0) * 6.0
    s = s * 6364136223846793005 + 1442695040888963407; let y = (float((s >> 33) & 65535) / 32768.0 - 1.0) * 6.0
    s = s * 6364136223846793005 + 1442695040888963407; let z = (float((s >> 33) & 65535) / 32768.0 - 1.0) * 4.0 + 12.0
    s = s * 6364136223846793005 + 1442695040888963407; let r = (float((s >> 33) & 65535) / 32768.0 - 1.0) * 0.5 + 1.0
    spheres[i] = Sphere { x: x, y: y, z: z, r: r }
  }
  return int(render(spheres, n, w) * 1000000.0)
}
main(arg(0), arg(1), arg(2))
