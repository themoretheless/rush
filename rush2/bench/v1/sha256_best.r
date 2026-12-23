// SHA-256 by the host library behind io_sha256.
// args: seed n reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn main(seed: int, n: int, reps: int) -> int {
  mut data = u8_buf(n)
  mut x = seed
  for i in 0..n { x = x * 6364136223846793005 + 1442695040888963407; data[i] = (x >> 33) & 255 }
  mut out = u8_buf(32)
  mut h = 0
  for r in 0..reps {
    io_sha256(data, 0, n, out)
    for i in 0..8 { h = h * 31 + (out[i * 4] << 24) + (out[i * 4 + 1] << 16) + (out[i * 4 + 2] << 8) + out[i * 4 + 3] }
    data[r % n] = h & 255
  }
  return h
}
main(arg(0), arg(1), arg(2))
