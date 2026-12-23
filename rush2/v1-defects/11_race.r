struct H { b: i64_buf }
fn keep(mut b: i64_buf) -> H { return H { b } }
mut b = i64_buf(1)
mut h1 = keep(b)
mut h2 = keep(b)
let t1 = spawn { for i in 0..1000000 { h1.b[0] = h1.b[0] + 1 }; 0 }
let t2 = spawn { for i in 0..1000000 { h2.b[0] = h2.b[0] + 1 }; 0 }
await t1 + await t2
b[0]
