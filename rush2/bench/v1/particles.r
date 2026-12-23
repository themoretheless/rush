// Array of structures: move every particle and reflect it from the walls of a cube.
// A mutable struct is a separate object behind a pointer, updated in place. The by-value form
// (readonly struct) rewrites all eight fields per element and is about 25% slower here.
// args: seed n steps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
struct Particle { x: float, y: float, z: float, vx: float, vy: float, vz: float, mass: float, hits: int }
fn step(mut ps: Particle[], n: int, dt: float) -> int {
  for i in 0..n {
    mut p = ps[i]
    p.x += p.vx * dt
    p.y += p.vy * dt
    p.z += p.vz * dt
    if p.x < 0.0 || p.x > 1.0 { p.vx = -p.vx; p.hits += 1 }
    if p.y < 0.0 || p.y > 1.0 { p.vy = -p.vy; p.hits += 1 }
    if p.z < 0.0 || p.z > 1.0 { p.vz = -p.vz; p.hits += 1 }
  }
  return 0
}
fn main(seed: int, n: int, steps: int) -> int {
  mut ps = array(n, Particle { x: 0.0, y: 0.0, z: 0.0, vx: 0.0, vy: 0.0, vz: 0.0, mass: 0.0, hits: 0 })
  mut s = seed
  for i in 0..n {
    mut p = Particle { x: 0.0, y: 0.0, z: 0.0, vx: 0.0, vy: 0.0, vz: 0.0, mass: 1.0 + float(i & 7), hits: 0 }
    s = s * 6364136223846793005 + 1442695040888963407; p.x = float((s >> 33) & 65535) / 65536.0
    s = s * 6364136223846793005 + 1442695040888963407; p.y = float((s >> 33) & 65535) / 65536.0
    s = s * 6364136223846793005 + 1442695040888963407; p.z = float((s >> 33) & 65535) / 65536.0
    s = s * 6364136223846793005 + 1442695040888963407; p.vx = float((s >> 33) & 65535) / 65536.0 - 0.5
    s = s * 6364136223846793005 + 1442695040888963407; p.vy = float((s >> 33) & 65535) / 65536.0 - 0.5
    s = s * 6364136223846793005 + 1442695040888963407; p.vz = float((s >> 33) & 65535) / 65536.0 - 0.5
    ps[i] = p
  }
  for k in 0..steps { step(ps, n, 0.0078125) }
  mut e = 0.0
  mut hits = 0
  for i in 0..n { let p = ps[i]; e += p.mass * (p.x + p.y + p.z); hits += p.hits }
  return int(e * 1000000.0) ^ hits
}
main(arg(0), arg(1), arg(2))
