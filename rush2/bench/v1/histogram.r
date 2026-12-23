// Byte histogram: a load, an add and a store that depend on the previous one when bytes repeat.
// args: seed n reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn histogram(data: u8_buf, n: int, mut counts: i64_buf) -> int {
  for i in 0..n { counts[data[i]] += 1 }
  return 0
}
fn main(seed: int, n: int, reps: int) -> int {
  mut data = u8_buf(n)
  mut counts = i64_buf(256)
  mut x = seed
  for i in 0..n { x = x * 6364136223846793005 + 1442695040888963407; data[i] = ((x >> 33) & 15) * ((x >> 37) & 15) }
  mut h = 0
  for r in 0..reps {
    histogram(data, n, counts)
    h = h * 31 + counts[r & 255]
    data[r % n] = h & 255
  }
  for i in 0..256 { h = h * 31 + counts[i] * i }
  return h
}
main(arg(0), arg(1), arg(2))
