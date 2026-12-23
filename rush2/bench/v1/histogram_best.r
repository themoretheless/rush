// Byte histogram with four tables: equal neighbours no longer wait for each other's store.
// args: seed n reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn histogram(data: u8_buf, n: int, mut parts: i64_buf, mut counts: i64_buf) -> int {
  buf_fill(parts, 0)
  let quads = n >> 2
  for q in 0..quads {
    let i = q * 4
    parts[data[i]] += 1
    parts[256 + data[i + 1]] += 1
    parts[512 + data[i + 2]] += 1
    parts[768 + data[i + 3]] += 1
  }
  for i in quads * 4..n { parts[data[i]] += 1 }
  for i in 0..256 { counts[i] = counts[i] + parts[i] + parts[256 + i] + parts[512 + i] + parts[768 + i] }
  return 0
}
fn main(seed: int, n: int, reps: int) -> int {
  mut data = u8_buf(n)
  mut counts = i64_buf(256)
  mut parts = i64_buf(1024)
  mut x = seed
  for i in 0..n { x = x * 6364136223846793005 + 1442695040888963407; data[i] = ((x >> 33) & 15) * ((x >> 37) & 15) }
  mut h = 0
  for r in 0..reps {
    histogram(data, n, parts, counts)
    h = h * 31 + counts[r & 255]
    data[r % n] = h & 255
  }
  for i in 0..256 { h = h * 31 + counts[i] * i }
  return h
}
main(arg(0), arg(1), arg(2))
