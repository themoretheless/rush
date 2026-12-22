fn f(n: int) -> int { mut s = 0; mut x = 7; for i in 0..n { x = x * 31 + i; s = s ^ (x >> 3) }; return s }
f(10000000)
