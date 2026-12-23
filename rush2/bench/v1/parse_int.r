// Decimal integers, one per line, parsed and added up in one pass over the bytes.
// args: seed n reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn total(text: u8_buf, from: int, end: int) -> int {
  mut sum = 0
  mut i = from
  while i < end {
    mut sign = 1
    if text[i] == 45 { sign = -1; i += 1 }
    mut v = 0
    mut c = text[i]
    while c >= 48 && c <= 57 { v = v * 10 + c - 48; i += 1; c = text[i] }
    i += 1
    sum += v * sign
  }
  return sum
}
fn main(seed: int, n: int, reps: int) -> int {
  mut text = u8_buf(n * 12)
  mut starts = i64_buf(n)
  mut x = seed
  mut end = 0
  for i in 0..n {
    x = x * 6364136223846793005 + 1442695040888963407
    mut y = (x >> 33) & 2147483647
    if (y & 1) == 0 { y = y >> (y & 31) } else { y = -y }
    starts[i] = end
    end += u8_write_int(text, end, y)
    text[end] = 10
    end += 1
  }
  mut h = 0
  for r in 0..reps { h = h * 31 + total(text, starts[r % n], end) }
  return h
}
main(arg(0), arg(1), arg(2))
