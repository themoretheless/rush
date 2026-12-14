use llm

// Two tokens, two KV heads, one key channel and one value channel per head.
// The first row remains in the cache while we append the second one.
let cache=kv_cache(8,2,1,1)
let key=f64_buf(2)
let value=f64_buf(2)
let query=f64_buf(2)
let out=f64_buf(2)
query[0]=1;query[1]=1
key[0]=1;key[1]=0
value[0]=2;value[1]=3
kv_step_into(cache,query,key,value,out)
key[0]=0;key[1]=1
value[0]=4;value[1]=9
kv_step_into(cache,query,key,value,out)
out[1]
