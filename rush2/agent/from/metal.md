# Coming from Metal

There is no shading language file, no pipeline and no command buffer: the body of a loop is the kernel.

| Metal | Rush |
| --- | --- |
| `kernel void f(device float* a [[buffer(0)]], uint i [[thread_position_in_grid]])` | `par(gpu) for i in 0..n { … }` in an ordinary function |
| `MTLDevice`, `MTLLibrary`, `MTLBuffer`, `commit`, `waitUntilCompleted` | nothing: memory is shared, a value that is read waits |
| `threadgroup` memory, barriers | a second loop, or a tensor operation |
| `atomic_fetch_add` | `total += x` on a variable outside of the loop: a sum |
| fragment and vertex functions for pictures | `render.raster(scene, w, h)`, or `par(gpu) for (y, x) in (0..h, 0..w) { img[y, x] = … }` |
| `half`, `packed_float3` | `f16`, `Vec3` (three `f32`) |

- `f32` is the type to use; there is no `f64` on this GPU, and the compiler says so.
- Every round writes its own places; what two rounds would write is an error of the compiler.
- An index out of range stops the program with its place, also on the GPU.

```rush
fn gradient(w: int, h: int) -> List<f32> requires w > 1 && h > 0 {
    mut img = [f32(0.0); w * h]
    par for (y, x) in (0..h, 0..w) { img[y * w + x] = f32(x) / f32(w - 1) }
    img
}

test "gradient" { let g = gradient(3, 2); assert g[0] == 0.0 && g[2] == 1.0 && g[4] == 0.5 }
```

The same with `par(gpu) for`.

In a cell the same loop runs on the cores, because its locked process does not reach the GPU; `rush run FILE` uses it.
