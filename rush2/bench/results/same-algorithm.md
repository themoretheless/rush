# One algorithm, three languages

The programs of `bench/same` repeat `bench/v1` line by line: the same tables, the same loops, sums that wrap around as in Rust without
overflow checks. The Rust side of stencil, popcount, aos_sum and fib is the plain program of `bench/rust`.
Least of 9 runs taken in turn, million cycles, 23 December 2026, on a busy machine: differences below 3 percent mean nothing.
`bench/tools/three.sh` measures.

| program | Rust | Rush 1 | Rush 2 | Rush 2 / Rust | Rush 2 / Rush 1 |
| --- | --- | --- | --- | --- | --- |
| prefix_sum | 258 | 264 | 180 | 0.70 | 0.68 |
| popcount | 167 | 869 | 109 | 0.65 | 0.13 |
| binary_search | 260 | 276 | 228 | 0.88 | 0.82 |
| hash_map | 138 | 155 | 120 | 0.87 | 0.77 |
| stencil | 248 | 287 | 254 | 1.02 | 0.89 |
| base64 | 159 | 203 | 163 | 1.03 | 0.80 |
| collatz | 285 | 286 | 284 | 0.99 | 0.99 |
| aos_sum | 207 | 488 | 211 | 1.02 | 0.43 |
| nbody | 275 | 416 | 282 | 1.02 | 0.68 |
| fib | 266 | 637 | 269 | 1.01 | 0.42 |
