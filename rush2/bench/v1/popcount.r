// Set bits in an array of 64-bit words. v1 has no count-ones operation, so the classic
// SWAR sum is written out. Every arithmetic shift is masked, which makes it a logical one.
// args: seed n reps
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn ones(a: i64_buf, n: int) -> int {
  mut s = 0
  for i in 0..n {
    mut x = a[i]
    x = x - ((x >> 1) & 0x5555555555555555)
    x = (x & 0x3333333333333333) + ((x >> 2) & 0x3333333333333333)
    x = (x + (x >> 4)) & 0x0f0f0f0f0f0f0f0f
    s += (x * 0x0101010101010101) >> 56
  }
  return s
}
fn main(seed: int, n: int, reps: int) -> int {
  mut a = i64_buf(n)
  mut x = seed
  for i in 0..n { x = x * 6364136223846793005 + 1442695040888963407; a[i] = x }
  mut h = 0
  for r in 0..reps {
    h = h * 31 + ones(a, n)
    a[r % n] = a[r % n] ^ h
  }
  return h
}
main(arg(0), arg(1), arg(2))
