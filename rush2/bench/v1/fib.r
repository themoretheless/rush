// Naive double recursion that counts its own calls: cost of call, return and a compare.
// The "+ 1" keeps the recurrence folder of v1 (recurrence.inc) away: it would turn
// f(n-1) + f(n-2) into a linear loop and there would be no calls left to measure.
// args: seed n
fn arg(i: int) -> int { let s = io_arg(i); mut v = 0; for k in 0..len(s) { v = v * 10 + (s[k] - 48) }; return v }
fn calls(n: int) -> int {
  if n < 2 { return 1 }
  return calls(n - 1) + calls(n - 2) + 1
}
calls(arg(1)) ^ arg(0)
