fn f(b: i64_buf, n: int, v: int) -> int { for i in 0..n { if b[i] == v { return i } }; return 0 - 1 }
f(i64_buf(5000000), 5000000, 9)
