fn f(n: int) -> int { mut b = i64_buf(n); for i in 0..n { b[i] = i * 7 }; mut s = 0; for k in 0..50 { for i in 0..n { s += b[i] ^ k } }; return s }
f(200000)
