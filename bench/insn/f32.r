fn f(a: f32_buf, b: f32_buf, mut c: f32_buf, n: int) -> int { for i in 0..n { c[i] = a[i] * 2.0 + b[i] }; return 0 }
let n = 4096
mut a = f32_buf(n)
mut b = f32_buf(n)
mut c = f32_buf(n)
for i in 0..n { a[i] = float(i); b[i] = 0.5 }
for k in 0..1000 { f(a, b, c, n) }
int(c[9])
