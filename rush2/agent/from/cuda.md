# Coming from CUDA

There is no kernel language: the body of a loop runs on the GPU, on NVIDIA cards and on Macs, and gives the same result as without the GPU.

| CUDA | Rush |
| --- | --- |
| `__global__ void f(float* a, int n)` with `threadIdx`, `blockIdx` | `par(gpu) for i in 0..n { … }` in an ordinary function |
| `cudaMalloc`, `cudaMemcpy`, streams, `cudaDeviceSynchronize` | nothing: memory moves by itself, a value that is read waits |
| `__shared__` and `__syncthreads()` | a second loop, or a tensor operation |
| `atomicAdd(&total, x)` | `total += x` on a variable outside of the loop: a sum |
| `dim3`, block sizes | chosen by the compiler; indices with names: `for (y, x) in (0..h, 0..w)` |
| `__device__` functions | every function without files, network and printing |

- Every round writes its own places: `out[i] = …`. Two rounds that write the same place are an error of the compiler, not a race.
- No `break`, `return` or `?` out of the loop. A failed check inside stops the program with its place.
- `f64` works where the card has it; Macs have none: use `f32`.
- Machine text of a kernel: `rush asm`, sizes and timing: `dev.search("kernel")` says what this build can show.

```rush
fn saxpy(a: f32, xs: [f32], ys: [f32]) -> List<f32> requires xs.len() == ys.len() {
    mut out = [f32(0.0); xs.len()]
    par for i in 0..xs.len() { out[i] = a * xs[i] + ys[i] }
    out
}

test "saxpy" { assert saxpy(2.0, [1.0, 2.0], [10.0, 20.0]) == [12.0, 24.0] }
```

The same with `par(gpu) for`. Matrices: `let c[i, j] = sum[k](a[i, k] * b[k, j])` (rush://card/library, tensors).

In a cell the same loop runs on the cores, because its locked process does not reach the GPU; `rush run FILE` uses it.
