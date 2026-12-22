fn f(n: int) -> int { mut s = 0.0; for i in 1..n { s += sqrt(float(i)) / 3.0 }; return int(s) }
f(5000000)
