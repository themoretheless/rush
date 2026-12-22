fn f(n: int) -> int { mut a = f64_buf(n); mut b = f64_buf(n); for i in 0..n { a[i] = float(i); b[i] = 0.5 }; mut s = 0.0; for k in 0..50 { for i in 0..n { s += a[i] * b[i] } }; return int(s) }
f(200000)
