fn f(n: int) -> int { mut a = f64_buf(n * n); mut b = f64_buf(n * n); mut c = f64_buf(n * n); for i in 0..n * n { a[i] = float(i % 7); b[i] = float(i % 5) }; for i in 0..n { for j in 0..n { mut s = 0.0; for k in 0..n { s += a[i * n + k] * b[k * n + j] }; c[i * n + j] = s } }; return int(c[n * n - 1]) }
f(200)
