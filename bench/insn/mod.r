fn f(n: int) -> int { mut s = 0; for i in 1..n { s += i % 7 + i / 10 }; return s }
f(5000000)
