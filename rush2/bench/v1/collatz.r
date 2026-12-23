// Longest Collatz chain among `n` starts from a seeded offset: unpredictable branch, shifts, adds.
// args: seed n
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn longest(first: int, n: int) -> int {
  mut best = 0
  mut start = 0
  for x0 in first..first + n {
    mut x = x0
    mut steps = 0
    while x != 1 {
      if (x & 1) == 0 { x = x >> 1 } else { x = 3 * x + 1 }
      steps += 1
    }
    if steps > best { best = steps; start = x0 }
  }
  return best * 1000000000 + start
}
longest(arg(0) % 1000 + 1, arg(1))
