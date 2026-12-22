fn f(n: int) -> int { mut b = u8_buf(n + 1); mut c = 0; for i in 2..=n { if b[i] == 0 { c += 1; mut j = i * i; while j <= n { b[j] = 1; j += i } } }; return c }
f(2000000)
