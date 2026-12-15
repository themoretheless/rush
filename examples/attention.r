use llm

// One query, three positions and two visible tokens. The largest logit
// belongs to a future token and must not influence this step.
mut q = f64_buf(2)
q[0] = 2
mut keys = f64_buf(6)
keys[0] = 1
keys[3] = 1
keys[4] = 1000
mut values = f64_buf(6)
values[0] = -1
values[1] = 2
values[2] = 1
values[3] = 0
values[4] = 1000
let result = attention(q, matrix(3,2,keys), matrix(3,2,values), 2)
argmax(softmax(result))
