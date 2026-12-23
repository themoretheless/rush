// Base64 encoding of a buffer into a reused one, symbols from a table.
// packages/encoding/src/base64.r picks every symbol with a chain of branches (see base64_lib.r).
// args: seed n reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn encode(src: u8_buf, n: int, table: u8_buf, mut out: u8_buf) -> int {
  let groups = n / 3
  for g in 0..groups {
    let i = g * 3
    let w = g * 4
    let v = (src[i] << 16) + (src[i + 1] << 8) + src[i + 2]
    out[w] = table[v >> 18]
    out[w + 1] = table[(v >> 12) & 63]
    out[w + 2] = table[(v >> 6) & 63]
    out[w + 3] = table[v & 63]
  }
  let i = groups * 3
  mut w = groups * 4
  let rem = n - i
  if rem > 0 {
    mut v = src[i] << 16
    if rem == 2 { v += src[i + 1] << 8 }
    out[w] = table[v >> 18]
    out[w + 1] = table[(v >> 12) & 63]
    out[w + 2] = 61
    if rem == 2 { out[w + 2] = table[(v >> 6) & 63] }
    out[w + 3] = 61
    w += 4
  }
  return w
}
fn sample(out: u8_buf, end: int, h0: int) -> int {
  mut h = h0
  mut i = 0
  while i < end { h = h * 31 + out[i]; i += 61 }
  return h
}
fn main(seed: int, n: int, reps: int) -> int {
  mut data = u8_buf(n)
  mut out = u8_buf((n + 2) / 3 * 4)
  mut table = u8_buf(64)
  u8_write_str(table, 0, "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/")
  mut x = seed
  for i in 0..n { x = x * 6364136223846793005 + 1442695040888963407; data[i] = (x >> 33) & 255 }
  mut h = 0
  for r in 0..reps {
    let end = encode(data, n, table, out)
    h = sample(out, end, h) * 31 + out[end - 1] * 7 + out[end - 2]
    data[r % n] = h & 255
  }
  return h
}
main(arg(0), arg(1), arg(2))
