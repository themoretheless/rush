# All programs of bench/v2 against plain Rust and Rush 1

Least of 5 runs taken in turn, million cycles, 23 December 2026, with numbers read eight digits at a time and a search that halves twice in a round:
differences below 5 percent mean little.
Rush 2 with its checks (overflow, indices), Rust built with opt-level 3 for this processor, without overflow checks.
softmax agrees with the others within the tolerance of its workload.

| program | Rust | Rush 1 | Rush 2 | Rush 2 / Rust | Rush 2 / Rush 1 |
| --- | --- | --- | --- | --- | --- |
| aos_sum | 209 | 493 | 291 | 1.39 | 0.59 |
| base64 | 178 | 206 | 177 | 0.99 | 0.86 |
| binary_search | 219 | 277 | 215 | 0.98 | 0.78 |
| binary_trees | 477 | 173 | 91 | 0.19 | 0.53 |
| byte_count | 251 | 513 | 22 | 0.09 | 0.04 |
| chan_ping | 442 | 56 | 49 | 0.11 | 0.88 |
| chan_stream | 341 | 269 | 250 | 0.73 | 0.93 |
| collatz | 286 | 287 | 288 | 1.01 | 1.00 |
| dot_f32 | 330 | 388 | 32 | 0.10 | 0.08 |
| dot_f64 | 271 | 314 | 68 | 0.25 | 0.22 |
| fib | 231 | 636 | 277 | 1.20 | 0.44 |
| filter_count | 209 | 523 | 208 | 1.00 | 0.40 |
| format_float | 64 | 1221 | 24 | 0.38 | 0.02 |
| format_int | 703 | 185 | 175 | 0.25 | 0.95 |
| gcd | 282 | 307 | 278 | 0.99 | 0.91 |
| hash_map | 550 | 154 | 148 | 0.27 | 0.96 |
| histogram | 229 | 245 | 232 | 1.01 | 0.95 |
| json_scan | 262 | 358 | 271 | 1.03 | 0.76 |
| linked_list | 313 | 182 | 97 | 0.31 | 0.53 |
| mandelbrot | 337 | 351 | 312 | 0.93 | 0.89 |
| matmul_f32 | 201 | 417 | 61 | 0.30 | 0.15 |
| matmul_f64 | 219 | 225 | 70 | 0.32 | 0.31 |
| minmax | 210 | 739 | 184 | 0.88 | 0.25 |
| nbody | 295 | 419 | 295 | 1.00 | 0.70 |
| parse_int | 316 | 204 | 145 | 0.46 | 0.71 |
| popcount | 167 | 873 | 116 | 0.69 | 0.13 |
| prefix_sum | 257 | 260 | 179 | 0.70 | 0.69 |
| ray_sphere | 233 | 187 | 176 | 0.76 | 0.94 |
| sha256 | 190 | 305 | 177 | 0.93 | 0.58 |
| small_strings | 338 | 201 | 156 | 0.46 | 0.78 |
| softmax | 189 | 655 | 88 | 0.47 | 0.13 |
| sort_f64 | 239 | 343 | 183 | 0.77 | 0.53 |
| sort_i64 | 199 | 292 | 149 | 0.75 | 0.51 |
| spectral_norm | 285 | 307 | 243 | 0.85 | 0.79 |
| stencil | 245 | 284 | 243 | 0.99 | 0.86 |
| sum_f64 | 262 | 304 | 28 | 0.11 | 0.09 |
| sum_i64 | 180 | 717 | 144 | 0.80 | 0.20 |
| utf8_validate | 222 | 385 | 121 | 0.55 | 0.31 |
| vec3_transform | 210 | 424 | 212 | 1.01 | 0.50 |
| vec_growth | 196 | 283 | 154 | 0.79 | 0.54 |
| word_count | 267 | 217 | 183 | 0.69 | 0.84 |

## The same checks on both sides

Rust built with `-C overflow-checks=on`, everything else as above; Rush 2 is the same program. Least of 4 runs taken in turn, million cycles.

| program | Rust with checks | Rust without | Rush 2 | Rush 2 / Rust with checks |
| --- | --- | --- | --- | --- |
| aos_sum | 476 | 209 | 292 | 0.61 |
| base64 | 178 | 178 | 178 | 1.00 |
| binary_search | 217 | 216 | 215 | 0.99 |
| binary_trees | 493 | 481 | 90 | 0.18 |
| byte_count | 529 | 250 | 22 | 0.04 |
| chan_ping | 426 | 423 | 53 | 0.12 |
| chan_stream | 544 | 337 | 230 | 0.42 |
| collatz | 404 | 285 | 288 | 0.71 |
| dot_f32 | 329 | 330 | 32 | 0.10 |
| dot_f64 | 271 | 270 | 67 | 0.25 |
| fib | 419 | 231 | 276 | 0.66 |
| filter_count | 546 | 209 | 208 | 0.38 |
| format_float | 64 | 64 | 23 | 0.36 |
| format_int | 688 | 702 | 175 | 0.25 |
| gcd | 283 | 281 | 278 | 0.98 |
| hash_map | 548 | 548 | 151 | 0.28 |
| histogram | 248 | 229 | 231 | 0.93 |
| json_scan | 347 | 262 | 271 | 0.78 |
| linked_list | 314 | 317 | 97 | 0.31 |
| mandelbrot | 338 | 336 | 312 | 0.92 |
| matmul_f32 | 199 | 200 | 60 | 0.30 |
| matmul_f64 | 219 | 218 | 68 | 0.31 |
| minmax | 209 | 209 | 184 | 0.88 |
| nbody | 296 | 295 | 298 | 1.01 |
| parse_int | 311 | 314 | 143 | 0.46 |
| popcount | 452 | 168 | 117 | 0.26 |
| prefix_sum | 256 | 257 | 177 | 0.69 |
| sha256 | 186 | 191 | 177 | 0.95 |
| small_strings | 343 | 343 | 156 | 0.45 |
| softmax | 188 | 188 | 87 | 0.46 |
| sort_f64 | 241 | 239 | 184 | 0.76 |
| sort_i64 | 200 | 200 | 148 | 0.74 |
| spectral_norm | 270 | 285 | 241 | 0.89 |
| stencil | 244 | 246 | 242 | 0.99 |
| sum_f64 | 262 | 263 | 26 | 0.10 |
| sum_i64 | 714 | 181 | 145 | 0.20 |
| utf8_validate | 225 | 220 | 123 | 0.55 |
| vec3_transform | 209 | 209 | 212 | 1.01 |
| vec_growth | 194 | 195 | 154 | 0.79 |
| word_count | 269 | 266 | 183 | 0.68 |
