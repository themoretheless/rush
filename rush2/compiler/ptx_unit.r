// All kernels of a program for cards of NVIDIA: the twin of the end of msl_unit.r
//
//   ptx_kernels(ks, m)      after the lowering: the functions NAME$gpu are replaced by blobs and records (gpu_blob.r)
//   ptx_blob(...)           one kernel
//
// Checks are numbered from 0 in the order of a text, so the same loop at another place of the source has the same text

// Bytes of the environment of kernel i: behind the last of its fields, none of which is longer than 8 bytes
fn ptx_env_bytes(ks: GpuKernels, i: int) -> int {
    let end = if i + 1 < ks.first.n { ks.first.d[i + 1] } else { ks.off.n }
    mut n = 0
    for j in irange(ks.first.d[i], end) { n = max2(n, ks.off.d[j] + 8) }
    return n
}

// A text for each level with the conditions of the launch. The module is left as it was; bad, msg and pos of the result say what
// does not work in a kernel. A launch may use fewer than three indices
fn ptx_blob(mut r: GpuRange, mut m: Ir, fun: int, addresses: Ints, rounds: int, env: int, mut b: GpuBlob) -> Gpu {
    let mark = gpu_mark(m)
    gpu_blob_begin(b, GPU_CUDA())
    mut name = bytes_new(64)
    ptx_name(name, m.names, m.fun.name[fun])
    mut text = bytes_new(4096)
    mut level = 2
    while level >= 0 {
        mut k = gpu_new()
        mut p = ptx_new(80)
        gpu_prepare(r, k, m, fun, addresses, level, rounds)
        if k.bad == 0 && k.f >= 0 {
            text.n = 0
            if !ptx_kernel(p, m, k.f, m.fun.name[fun], env, 3, text) {
                k.bad = 1
                k.msg.n = 0
                put_slice(k.msg, m.msg.d, 0, m.msg.n)
                m.bad = 0
                m.msg.n = 0
            }
        }
        gpu_cut(m, mark)
        if k.bad != 0 { return k }
        if k.f >= 0 {
            gpu_blob_level(b, text, r.rows, r.count, p.t.site)
            if r.must.n == 0 { level = 0 }
        }
        level -= 1
    }
    gpu_blob_end(b, m, name)
    return gpu_new()
}

fn ptx_kernels(ks: GpuKernels, mut m: Ir) -> Gpu {
    mut r = gpu_range_new()
    mut addresses = ints_new(16)
    mut b = gpu_blob_new()
    for i in irange(0, ks.fun.n) {
        gpu_kernel_addresses(ks, i, addresses)
        mut k = ptx_blob(r, m, ks.fun.d[i], addresses, ks.rounds.d[i], ptx_env_bytes(ks, i), b)
        if k.bad != 0 { return k }
        gpu_kernel_data(ks, m, i, b.o)
    }
    return gpu_new()
}
