fn f(n: int) -> int { mut a = array(1000, 0); mut s = 0; for k in 0..n { for i in 0..1000 { a[i] = a[i] + i; s += a[i] } }; return s }
f(3000)
