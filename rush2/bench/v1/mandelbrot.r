// Escape-time iteration over a w x w grid: scalar f64 arithmetic with an early exit.
// args: seed w max_iter
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn render(seed: int, w: int, limit: int) -> int {
  let shift = float(seed % 97) * 0.0001
  let step = 2.5 / float(w)
  mut total = 0
  for y in 0..w {
    let ci = float(y) * step - 1.25 + shift
    for x in 0..w {
      let cr = float(x) * step - 2.0 + shift
      mut zr = 0.0
      mut zi = 0.0
      mut i = 0
      while i < limit {
        let r2 = zr * zr
        let i2 = zi * zi
        if r2 + i2 > 4.0 { break }
        zi = 2.0 * zr * zi + ci
        zr = r2 - i2 + cr
        i += 1
      }
      total += i
    }
  }
  return total
}
render(arg(0), arg(1), arg(2))
