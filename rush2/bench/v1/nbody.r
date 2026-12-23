// Five-body gravity, symplectic Euler: scalar f64 with sqrt and division.
// One flat f64_buf per quantity: a T[] of a mutable struct holds pointers, and a write of a
// readonly struct element rewrites all seven fields.
// args: seed steps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn energy(x: f64_buf, y: f64_buf, z: f64_buf, vx: f64_buf, vy: f64_buf, vz: f64_buf, m: f64_buf) -> float {
  mut e = 0.0
  for i in 0..5 {
    e = e + 0.5 * m[i] * (vx[i] * vx[i] + vy[i] * vy[i] + vz[i] * vz[i])
    for j in i + 1..5 {
      let dx = x[i] - x[j]
      let dy = y[i] - y[j]
      let dz = z[i] - z[j]
      e = e - m[i] * m[j] / sqrt(dx * dx + dy * dy + dz * dz)
    }
  }
  return e
}
fn run(mut x: f64_buf, mut y: f64_buf, mut z: f64_buf, mut vx: f64_buf, mut vy: f64_buf, mut vz: f64_buf, m: f64_buf, steps: int) -> int {
  let dt = 0.01
  for s in 0..steps {
    for i in 0..5 {
      let xi = x[i]
      let yi = y[i]
      let zi = z[i]
      let mi = m[i]
      mut ax = vx[i]
      mut ay = vy[i]
      mut az = vz[i]
      for j in i + 1..5 {
        let dx = xi - x[j]
        let dy = yi - y[j]
        let dz = zi - z[j]
        let d2 = dx * dx + dy * dy + dz * dz
        let mag = dt / (d2 * sqrt(d2))
        let mj = m[j] * mag
        let mk = mi * mag
        ax = ax - dx * mj
        ay = ay - dy * mj
        az = az - dz * mj
        vx[j] = vx[j] + dx * mk
        vy[j] = vy[j] + dy * mk
        vz[j] = vz[j] + dz * mk
      }
      vx[i] = ax
      vy[i] = ay
      vz[i] = az
    }
    for i in 0..5 {
      x[i] = x[i] + dt * vx[i]
      y[i] = y[i] + dt * vy[i]
      z[i] = z[i] + dt * vz[i]
    }
  }
  return 0
}
fn main(seed: int, steps: int) -> int {
  let pi = 3.141592653589793
  let solar = 4.0 * pi * pi
  let days = 365.24
  mut x = f64_buf[0.0, 4.84143144246472090e+00, 8.34336671824457987e+00, 1.28943695621391310e+01, 1.53796971148509165e+01]
  mut y = f64_buf[0.0, -1.16032004402742839e+00, 4.12479856412430479e+00, -1.51111514016986312e+01, -2.59193146099879641e+01]
  mut z = f64_buf[0.0, -1.03622044471123109e-01, -4.03523417114321381e-01, -2.23307578892655734e-01, 1.79258772950371181e-01]
  mut vx = f64_buf[0.0, 1.66007664274403694e-03, -2.76742510726241309e-03, 2.96460137564761618e-03, 2.68067772490389322e-03]
  mut vy = f64_buf[0.0, 7.69901118419740425e-03, 4.99852801234917238e-03, 2.37847173959480950e-03, 1.62824170038242295e-03]
  mut vz = f64_buf[0.0, -6.90460016972063023e-05, 2.30417297573763929e-05, -2.96589568540237556e-05, -9.51592254519715870e-05]
  mut m = f64_buf[1.0, 9.54791938424326609e-04, 2.85885980666130812e-04, 4.36624404335156298e-05, 5.15138902046611451e-05]
  mut px = 0.0
  mut py = 0.0
  mut pz = 0.0
  x[1] = x[1] + float(seed % 100) * 0.000001
  for i in 0..5 {
    m[i] = m[i] * solar
    vx[i] = vx[i] * days
    vy[i] = vy[i] * days
    vz[i] = vz[i] * days
    px = px + vx[i] * m[i]
    py = py + vy[i] * m[i]
    pz = pz + vz[i] * m[i]
  }
  vx[0] = -px / solar
  vy[0] = -py / solar
  vz[0] = -pz / solar
  run(x, y, z, vx, vy, vz, m, steps)
  return int(energy(x, y, z, vx, vy, vz, m) * 1000000000000.0)
}
main(arg(0), arg(1))
