fn g(a: int, b: int) -> int { return a * 31 + b }
fn f(n: int) -> int { mut s = 7; for i in 0..n { s = g(s, i) ^ i }; return s }
f(5000000)
