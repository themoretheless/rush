fn f(n: int) -> int { let t = "the quick brown fox jumps over"; mut s = 0; for k in 0..n { for i in 0..30 { s = s * 31 + t[i] } }; return s }
f(150000)
