// Euclid's algorithm over pairs of 31-bit numbers: integer division latency.
// The body of gcd is written inside the loop: a call would leave the loop backend's best code.
// args: seed n
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn total(seed: int, n: int) -> int {
  mut x = seed
  mut sum = 0
  for i in 0..n {
    x = x * 6364136223846793005 + 1442695040888963407
    mut a = (x >> 33) & 2147483647
    x = x * 6364136223846793005 + 1442695040888963407
    mut b = (x >> 33) & 2147483647
    while b != 0 { let t = a % b; a = b; b = t }
    sum += a
  }
  return sum
}
total(arg(0), arg(1))
