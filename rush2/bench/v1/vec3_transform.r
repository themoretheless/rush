// 3x4 affine transform of an array of points, then normalisation: the vertex-shader shape.
// v1 has no f32 fields, so a point is three f64: twice the memory and half the lanes of Rust's f32.
// args: seed n reps
use math
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
readonly struct P3 { x: float, y: float, z: float }
fn transform(points: P3[], mut out: P3[], n: int, s: float, c: float, tx: float, ty: float, tz: float) -> int {
  for i in 0..n {
    let p = points[i]
    let x = c * p.x - s * p.y + tx
    let y = s * p.x + c * p.y + ty
    let z = p.z + tz
    let k = 1.0 / sqrt(x * x + y * y + z * z)
    out[i] = P3 { x: x * k, y: y * k, z: z * k }
  }
  return 0
}
fn main(seed: int, n: int, reps: int) -> int {
  mut points = array(n, P3 { x: 0.0, y: 0.0, z: 0.0 })
  mut out = array(n, P3 { x: 0.0, y: 0.0, z: 0.0 })
  mut s = seed
  for i in 0..n {
    s = s * 6364136223846793005 + 1442695040888963407; let x = float((s >> 33) & 65535) / 8192.0 - 4.0
    s = s * 6364136223846793005 + 1442695040888963407; let y = float((s >> 33) & 65535) / 8192.0 - 4.0
    s = s * 6364136223846793005 + 1442695040888963407; let z = float((s >> 33) & 65535) / 8192.0 - 4.0
    points[i] = P3 { x: x, y: y, z: z }
    out[i] = P3 { x: x, y: y, z: z }
  }
  mut total = 0.0
  for r in 0..reps {
    let shift = out[r % n].x * 0.125
    let a = float(r) * 0.001
    transform(points, out, n, sin(a), cos(a), shift, 5.0, 7.0)
    let q = out[r * 7 % n]
    total += q.x + 2.0 * q.y + 3.0 * q.z
  }
  return int(total * 1000000.0)
}
main(arg(0), arg(1), arg(2))
