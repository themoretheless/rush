// The data of a kernel (gpu_blob.r) for the launcher in cuda.r: which of its texts fits a launch, and whether the loop is worth it
//
//   mut q = cuda_blobs_new()
//   cuda_blob(c, q, data)             data = a blob; its number, -1 = see c.msg. The same data has the same number
//   cuda_loop(c, q, i, job, always)  job as for cuda_launch. 1 = launched, 0 = the processor should run the loop, 2 = see c.msg
//   cuda_site(c, q)                   after cuda_wait gave 1: place in q.data of the row of the site (docs/runtime.md,
//                                     section 3), 0 = the launch was not made by cuda_loop

struct CudaBlobs { data: Bytes, row: Ints, vals: Ints, env: Bytes, rows: Bytes, text: Bytes, cost: int }       // operations of a round of the last launch
fn cuda_blobs_new() -> CudaBlobs {
    return CudaBlobs { data: bytes_new(65536), row: ints_new(64), vals: ints_new(256), env: bytes_new(4096), rows: bytes_new(4096), text: bytes_new(65536), cost: 0 }
}

// Rows of q.row: place in q.data, bytes, two hashes, the kernels of the three levels (-1 = not compiled yet)
fn CB_SIZE() -> int { return 7 }

fn cuda_blob_word(q: CudaBlobs, at: int) -> int { return get_u64(q.data, at) }

// Do n items of this size lie inside of the blob?
fn cuda_blob_part(bytes: int, at: int, n: int, size: int) -> bool { return at >= 0 && at <= bytes && n >= 0 && n <= (bytes - at) / size }

fn cuda_blob(mut c: Cuda, mut q: CudaBlobs, data: Bytes) -> int {
    let h1 = hash_bytes(data.d, 0, data.n, 7)
    let h2 = hash_bytes(data.d, 0, data.n, 1000003)
    mut r = 0
    while r < q.row.n {
        if q.row.d[r + 2] == h1 && q.row.d[r + 3] == h2 && q.row.d[r + 1] == data.n {
            mut i = 0
            while i < data.n && q.data.d[q.row.d[r] + i] == data.d[i] { i += 1 }
            if i == data.n { return r / CB_SIZE() }
        }
        r += CB_SIZE()
    }
    let at = q.data.n
    put_slice(q.data, data.d, 0, data.n)
    if !cuda_blob_good(q, at, data.n) {
        q.data.n = at
        cuda_say(c, "CUDA: this is not the data of a kernel for cards of NVIDIA; build the program again")
        return 0 - 1
    }
    ints_push(q.row, at)
    ints_push(q.row, data.n)
    ints_push(q.row, h1)
    ints_push(q.row, h2)
    for i in irange(0, 3) { ints_push(q.row, 0 - 1) }
    return r / CB_SIZE()
}

fn cuda_blob_good(q: CudaBlobs, at: int, bytes: int) -> bool {
    if bytes < GPU_BLOB_LEVELS() + GPU_LEVELS() * GPU_BLOB_LEVEL() { return false }
    let magic = "RushGPU1"
    for i in irange(0, 8) { if q.data.d[at + i] != magic[i] { return false } }
    let levels = get_u32(q.data, at + 20)
    if cuda_blob_word(q, at + 8) != bytes || get_u32(q.data, at + 16) != GPU_CUDA() || levels < 1 || levels > GPU_LEVELS() { return false }
    for i in irange(0, levels) {
        let level = at + GPU_BLOB_LEVELS() + i * GPU_BLOB_LEVEL()
        if !cuda_blob_part(bytes, cuda_blob_word(q, level), cuda_blob_word(q, level + 8), 1) { return false }
        if !cuda_blob_part(bytes, cuda_blob_word(q, level + 16), cuda_blob_word(q, level + 24), 16) { return false }
        if !cuda_blob_part(bytes, cuda_blob_word(q, level + 32), cuda_blob_word(q, level + 40), 4) { return false }
    }
    return true
}

// The first level whose conditions hold; q.vals has the numbers of its rows. -1 = none, which the compiler never makes
fn cuda_blob_level(mut c: Cuda, mut q: CudaBlobs, i: int, job: i64_buf) -> int {
    let at = q.row.d[i * CB_SIZE()]
    q.env.n = 0
    while q.env.n < job[1] { put(q.env, 0) }
    if job[1] > 0 { cuda_copy(c, host_addr(q.env.d), job[0], job[1]) }
    for l in irange(0, get_u32(q.data, at + 20)) {
        let level = at + GPU_BLOB_LEVELS() + l * GPU_BLOB_LEVEL()
        let count = cuda_blob_word(q, level + 24)
        q.rows.n = 0
        put_slice(q.rows, q.data.d, at + cuda_blob_word(q, level + 16), 16 * count)
        if gpu_rows_hold(q.rows, count, q.env, job[4], job[5], job[6], q.vals) { return l }
    }
    return 0 - 1
}

// The same limits as on Apple's machines: 10^7 operations, or 5 * 10^5 when the task has launches pending
fn cuda_blob_worth(c: Cuda, cost: int, job: i64_buf) -> bool {
    mut need = 10000000
    mut i = 0
    while i < c.parts.n {
        if c.parts.d[i + PA_TASK()] == job[7] { need = 500000 }
        i += PA_SIZE()
    }
    // cost * nx * ny * nz >= need, without products that do not fit
    mut left = (need + cost - 1) / cost
    left = (left + job[4] - 1) / job[4]
    left = (left + job[5] - 1) / job[5]
    return job[6] >= left
}

fn cuda_loop(mut c: Cuda, mut q: CudaBlobs, i: int, job: i64_buf, always: bool) -> int {
    let r = i * CB_SIZE()
    if i < 0 || r >= q.row.n || job[1] < 0 || job[1] > 8 * CUDA_ENV_WORDS() {
        cuda_say(c, "CUDA: there is no such kernel, or its environment is too large; the front end is wrong")
        return 2
    }
    if job[4] < 0 || job[5] < 0 || job[6] < 0 {
        cuda_say(c, "CUDA: a side of the grid is negative; the front end is wrong")
        return 2
    }
    if job[4] == 0 || job[5] == 0 || job[6] == 0 { return 1 }
    let l = cuda_blob_level(c, q, i, job)
    if l < 0 {
        cuda_say(c, "CUDA: no text of the kernel fits the launch; the front end is wrong")
        return 2
    }
    let level = q.row.d[r] + GPU_BLOB_LEVELS() + l * GPU_BLOB_LEVEL()
    let count = cuda_blob_word(q, level + 24)
    q.cost = if count > 0 { max2(q.vals.d[count - 1], 1) } else { 1 }
    if !always { if !cuda_blob_worth(c, q.cost, job) { return 0 } }
    if q.row.d[r + 4 + l] < 0 {
        q.text.n = 0
        put_slice(q.text, q.data.d, q.row.d[r] + cuda_blob_word(q, level), cuda_blob_word(q, level + 8))
        q.row.d[r + 4 + l] = cuda_kernel(c, q.text)
        if q.row.d[r + 4 + l] < 0 { return 2 }
    }
    c.s.label = 4 * i + l + 1
    let e = cuda_launch(c, q.row.d[r + 4 + l], job)
    c.s.label = 0
    return if e == 0 { 1 } else { 2 }
}

fn cuda_site(c: Cuda, q: CudaBlobs) -> int {
    let x = c.rec[6] - 1
    if x < 0 || (x / 4) * CB_SIZE() >= q.row.n { return 0 }
    let at = q.row.d[(x / 4) * CB_SIZE()]
    let level = at + GPU_BLOB_LEVELS() + (x & 3) * GPU_BLOB_LEVEL()
    if c.rec[0] >= cuda_blob_word(q, level + 40) { return 0 }
    return at + get_u32(q.data, at + 32) + get_u32(q.data, at + cuda_blob_word(q, level + 32) + 4 * c.rec[0])
}
