// Kernels as text of the Metal shading language, last part: the text around a kernel. See msl.r
//
// Every kernel has one argument, a structure: first what the launcher hands over (32 bytes: address of the record of failed
// checks, first round of this part in x, y, z, number of rounds of this part in x, y, z), then the environment.

fn ml(mut o: Bytes, s: str) {
    put_str(o, s)
    put(o, 10)
}

fn MSL_HEAD() -> int { return 32 }

// Once at the beginning of a text; several kernels can follow, each in a namespace of its own
fn msl_head(mut o: Bytes) {
    ml(o, "#include <metal_stdlib>")
    ml(o, "using namespace metal;")
    ml(o, "#pragma METAL fp math_mode(safe)")
    ml(o, "#pragma METAL fp contract(off)")
    // The language lets the compiler assume that numbers of two types never share memory. Here they may
    ml(o, "#define mem __attribute__((may_alias))")
    ml(o, "typedef uchar u8; typedef char i8; typedef ushort u16 mem; typedef short i16 mem; typedef uint u32 mem; typedef int i32 mem;")
    ml(o, "typedef long i64 mem; typedef half f16 mem; typedef ushort bf16 mem; typedef float f32 mem; typedef ulong f64 mem;")
    ml(o, "#undef mem")
}

fn msl_module(mut x: Msl, k: Gpu, m: Ir, mut o: Bytes) {
    // Names go through the buffer of the body, which is kept behind them
    put(o, 10)
    msl_struct(x, m, o)
    put(o, 10)
    msl_helpers(x, o)
    msl_tables(x, m, o)
    put_str(o, "kernel void ")
    msl_kernel_name(o, m, k.name)
    if x.axis.d[3] != 0 {
        ml(o, "(constant Env &e [[buffer(0)]], uint3 g [[thread_position_in_grid]], uint3 tid [[thread_position_in_threadgroup]], uint3 gid [[threadgroup_position_in_grid]], uint3 tgs [[threads_per_threadgroup]]) {")
        if (x.axis.d[3] & 2) != 0 {
            ml(o, "    threadgroup f32 rt_wg[4096];")
            ml(o, "    for (uint _wi = tid.x; _wi < 4096u; _wi += tgs.x) { rt_wg[_wi] = 0.0f; }")
            ml(o, "    threadgroup_barrier(mem_flags::mem_threadgroup);")
        }
    } else {
        ml(o, "(constant Env &e [[buffer(0)]], uint3 g [[thread_position_in_grid]]) {")
    }
    for i in irange(0, 3) {
        if (x.axis.d[i] & 1) != 0 {
            put_str(o, if x.axis.d[i] >= 2 { "    int " } else { "    uint " })
            put(o, 120 + i)
            put_str(o, " = g.")
            put(o, 120 + i)
            put_str(o, " + e.rt_")
            put(o, 120 + i)
            ml(o, ";")
        }
    }
    for a in irange(0, x.area.kind.n) {
        if x.area.kind.d[a] == GS_SLOT() {
            put_str(o, "    ")
            msl_array(x, m, o, a)
            ml(o, ";")
        }
    }
    put_slice(o, x.o.d, 0, x.o.n)
    ml(o, "}")
}

fn msl_kernel_name(mut o: Bytes, m: Ir, name: int) {
    put_str(o, "k_")
    let at = o.n
    msl_ident(o, m, name)
    // What the lowering puts behind the name of the function
    let n = o.n
    if n - at > 4 { if o.d[n - 4] == 95 && o.d[n - 3] == 103 && o.d[n - 2] == 112 && o.d[n - 1] == 117 { o.n = n - 4 } }
}

fn msl_struct(mut x: Msl, m: Ir, mut o: Bytes) {
    ml(o, "struct Env {")
    ml(o, "    device atomic_ulong *rt_trap;")
    ml(o, "    uint rt_x, rt_y, rt_z, rt_nx, rt_ny, rt_nz;")
    let body = x.o.n
    mut at = 0
    for g in irange(0, x.field.off.n) {
        if x.field.name.d[g] != 0 - 2 {
            let off = x.field.off.d[g]
            let f = x.field.fmt.d[g]
            if off > at {
                put_str(o, "    uchar pad")
                put_int(o, at)
                put(o, 91)
                put_int(o, off - at)
                ml(o, "];")
            }
            put_str(o, "    ")
            if x.field.ptr.d[g] > 0 {
                put_str(o, if x.field.ptr.d[g] == 1 { "device const " } else { "device " })
                put_str(o, ct_elem(if x.field.elem.d[g] < 0 { M_U8() } else { x.field.elem.d[g] }))
                put_str(o, " *")
            } else {
                put_str(o, ct_elem(f))
                put(o, 32)
            }
            msl_field_name(x, m, g)
            put_slice(o, x.o.d, body, x.o.n - body)
            x.o.n = body
            ml(o, ";")
            at = off + ct_size(f)
        }
    }
    ml(o, "};")
}

fn msl_array(mut x: Msl, m: Ir, mut o: Bytes, a: int) {
    let f = x.area.fmt.d[a]
    let body = x.o.n
    if f < 0 { put_str(o, "alignas(16) u8 ") } else {
        put_str(o, ct_elem(f))
        put(o, 32)
    }
    msl_area_name(x, a)
    put_slice(o, x.o.d, body, x.o.n - body)
    x.o.n = body
    put(o, 91)
    put_int(o, if f < 0 { x.area.bytes.d[a] } else { x.area.bytes.d[a] / ct_size(f) })
    put(o, 93)
}

// ---- constants ----------------------------------------------------------------------------------------------------------------
fn msl_tables(mut x: Msl, m: Ir, mut o: Bytes) {
    for a in irange(0, x.area.kind.n) {
        if x.area.kind.d[a] == GS_DATA() {
            put_str(o, "constant ")
            msl_array(x, m, o, a)
            ml(o, " = {")
            if x.area.dat.d[a] >= 0 { msl_rows(m, o, x.area.dat.d[a], x.area.fmt.d[a]) } else {
                // The pool: all constants in the order in which they were met
                mut first = true
                for b in irange(0, x.area.kind.n) {
                    if x.area.kind.d[b] == 0 - GS_DATA() {
                        if !first { ml(o, ",") }
                        first = false
                        msl_rows(m, o, x.area.dat.d[b], 0 - 1)
                        mut n = m.dat.size.d[x.area.dat.d[b]]
                        while (n & 15) != 0 {
                            put_str(o, ", 0")
                            n += 1
                        }
                    }
                }
            }
            put(o, 10)
            ml(o, "};")
        }
    }
}

fn msl_rows(m: Ir, mut o: Bytes, d: int, f: int) {
    let start = m.dat.start.d[d]
    let size = if f < 0 { 1 } else { ct_size(f) }
    let n = m.dat.size.d[d] / size
    if n == 0 { put_str(o, "0") }
    mut i = 0
    while i < n {
        mut v = 0
        mut j = size
        while j > 0 {
            j -= 1
            v = (v << 8) + (if m.dat.mode.d[d] == 0 { m.bytes.d[start + i * size + j] } else { 0 })
        }
        if i > 0 { put_str(o, if (i & 15) == 0 { "," } else { ", " }) }
        if i > 0 && (i & 15) == 0 { put(o, 10) }
        if f == M_F32() { mx_float(o, v, 0) } else if f == M_I8() { put_int(o, (v << 56) >> 56) } else if f == M_I16() { put_int(o, (v << 48) >> 48) } else if f == M_I32() { mx_signed(o, msl_s32(v), CT_INT(), 0) } else if f == M_I64() { mx_signed(o, v, CT_LONG(), 0) } else if f == M_F16() {
            put_str(o, "as_type<half>(ushort(")
            put_int(o, v)
            put_str(o, "))")
        } else if f == M_F64() || f == M_U32() {
            put_str(o, "0x")
            mx_hex(o, v)
            put_str(o, if f == M_U32() { "u" } else { "ul" })
        } else {
            put_int(o, v)
        }
        i += 1
    }
}

// ---- helpers ------------------------------------------------------------------------------------------------------------------
fn msl_uses_helper(x: Msl, bit: int) -> bool { return (x.at.need & bit) != 0 }

fn msl_helpers(x: Msl, mut o: Bytes) {
    if msl_uses_helper(x, MH_FAIL()) { mh_fail(o) }
    // No divisor may ever be 0, also where nobody takes the result: the compiler of the vendor moves a division in front of the
    // test and then counts on it that the test has passed (seen with x == 0 ? a : a % x in a loop, macOS 27.3)
    if msl_uses_helper(x, bor(MH_DIV(), MH_REM())) {
        ml(o, "// The compiler divides constants from 0xffffff80 on wrong (macOS 27.3), so a constant is divided in two steps")
        ml(o, "static uint divide(uint a, uint b) {")
        ml(o, "    if (!__builtin_constant_p(a)) return a / b;")
        ml(o, "    uint q = (a >> 1) / b * 2;")
        ml(o, "    return q + uint(a - q * b >= b);")
        ml(o, "}")
    }
    if msl_uses_helper(x, MH_DIV()) {
        ml(o, "// Division: x / 0 = 0, the smallest number / -1 is itself")
        ml(o, "static int div_any(int a, int b) { bool odd = uint(b) + 1 < 2; int q = a / (odd ? 1 : b); return odd ? int(0u - uint(a & b)) : q; }")
        ml(o, "static uint div_any(uint a, uint b) { uint q = divide(a, b | uint(b == 0)); return b == 0 ? 0 : q; }")
        ml(o, "static long div_any(long a, long b) { bool odd = ulong(b) + 1 < 2; long q = a / (odd ? 1 : b); return odd ? long(0ul - ulong(a & b)) : q; }")
        ml(o, "static ulong div_any(ulong a, ulong b) { ulong q = a / (b | ulong(b == 0)); return b == 0 ? 0 : q; }")
    }
    if msl_uses_helper(x, MH_REM()) {
        ml(o, "// Remainder: x % 0 = x")
        ml(o, "static int rem_any(int a, int b) { bool odd = uint(b) + 1 < 2; int r = a % (odd ? 1 : b); return odd ? a & ~b : r; }")
        ml(o, "static uint rem_any(uint a, uint b) { uint c = b | uint(b == 0); return b == 0 ? a : __builtin_constant_p(a) ? a - divide(a, c) * c : a % c; }")
        ml(o, "static long rem_any(long a, long b) { bool odd = ulong(b) + 1 < 2; long r = a % (odd ? 1 : b); return odd ? a & ~b : r; }")
        ml(o, "static ulong rem_any(ulong a, ulong b) { ulong r = a % (b | ulong(b == 0)); return b == 0 ? a : r; }")
    }
    if msl_uses_helper(x, MH_TOINT()) {
        ml(o, "// Towards zero, the nearest number that exists, 0 for NaN")
        ml(o, "static int to_int(float a) { return a >= 0x1p31f ? 2147483647 : a >= -0x1p31f ? int(a) : a != a ? 0 : -2147483647 - 1; }")
        ml(o, "static uint to_uint(float a) { return a >= 0x1p32f ? 4294967295u : a > 0.0f ? uint(a) : 0u; }")
        ml(o, "static long to_long(float a) { return a >= 0x1p63f ? 9223372036854775807L : a >= -0x1p63f ? long(a) : a != a ? 0L : -9223372036854775807L - 1; }")
        ml(o, "static ulong to_ulong(float a) { return a >= 0x1p64f ? 0xfffffffffffffffful : a > 0.0f ? ulong(a) : 0ul; }")
    }
    if msl_uses_helper(x, MH_FLUSH()) {
        ml(o, "// Numbers below 2^-126 count as zero")
        ml(o, "static float flush(float a) { return fabs(a) < 0x1p-126f ? as_type<float>(as_type<uint>(a) & 0x80000000u) : a; }")
    }
    if msl_uses_helper(x, MH_FMIN()) { ml(o, "static float fmin_any(float a, float b) { return flush(a == b ? as_type<float>(as_type<uint>(a) | as_type<uint>(b)) : fmin(a, b)); }") }
    if msl_uses_helper(x, MH_FMAX()) { ml(o, "static float fmax_any(float a, float b) { return flush(a == b ? as_type<float>(as_type<uint>(a) & as_type<uint>(b)) : fmax(a, b)); }") }
    if msl_uses_helper(x, MH_AWAY()) { ml(o, "static float round_away(float a) { return trunc(a + copysign(0x1.fffffep-2f, a)); }") }
    if msl_uses_helper(x, MH_BF16()) {
        ml(o, "static ushort bf16_of(float f) {")
        ml(o, "    uint a = as_type<uint>(f), h = a >> 16, r = a & 0xffff;")
        ml(o, "    if ((a & 0x7fffffff) > 0x7f800000) return ushort(h | 64);")
        ml(o, "    return ushort(h + uint(r > 0x8000 || (r == 0x8000 && (h & 1) != 0)));")
        ml(o, "}")
    }
    mh_integers(x, o)
    mh_memory(x, o)
}

// Each word of the record is changed by one atomic minimum with the number of the round above 32 bits of data. So all words
// belong to the lowest round that failed
fn mh_fail(mut o: Bytes) {
    ml(o, "// A check failed: the record keeps the round with the smallest number")
    ml(o, "static void fail(constant Env &e, uint3 g, uint site, ulong left, ulong right) {")
    ml(o, "    uint n = (g.z * e.rt_ny + g.y) * e.rt_nx + g.x;")
    ml(o, "#ifdef NO_ULONG_MIN")
    ml(o, "    uint a[5] = { site, uint(left), uint(left >> 32), uint(right), uint(right >> 32) };")
    ml(o, "    for (uint i = 0; i < 20; i++)")
    ml(o, "        atomic_fetch_min_explicit((device atomic_uint*)e.rt_trap + i, (n << 8) | ((a[i / 4] >> (i % 4 * 8)) & 255), memory_order_relaxed);")
    ml(o, "#else")
    ml(o, "    ulong r = ulong(n) << 32;")
    ml(o, "    atomic_min_explicit(e.rt_trap, r | site, memory_order_relaxed);")
    ml(o, "    atomic_min_explicit(e.rt_trap + 1, r | (left & 0xfffffffful), memory_order_relaxed);")
    ml(o, "    atomic_min_explicit(e.rt_trap + 2, r | (left >> 32), memory_order_relaxed);")
    ml(o, "    atomic_min_explicit(e.rt_trap + 3, r | (right & 0xfffffffful), memory_order_relaxed);")
    ml(o, "    atomic_min_explicit(e.rt_trap + 4, r | (right >> 32), memory_order_relaxed);")
    ml(o, "#endif")
    ml(o, "}")
}

fn mh_integers(x: Msl, mut o: Bytes) {
    if msl_uses_helper(x, MH_CLZ()) {
        // The compiler of the vendor looks only at the low half of a number that was one of 16 bits, and forgets the bits of
        // the sign above it (macOS 27.3). So both functions get only numbers that are not negative
        ml(o, "static int leading_zeros(int a) { return a < 0 ? 0 : clz(a); }")
        ml(o, "static uint leading_zeros(uint a) { return int(a) < 0 ? 0 : clz(a); }")
        ml(o, "static long leading_zeros(long a) { return a < 0 ? 0 : clz(a); }")
        ml(o, "static ulong leading_zeros(ulong a) { return long(a) < 0 ? 0 : clz(a); }")
    }
    if msl_uses_helper(x, MH_ONES()) {
        ml(o, "static int count_ones(int a) { int n = popcount(a ^ (a >> 31)); return a < 0 ? 32 - n : n; }")
        ml(o, "static uint count_ones(uint a) { return count_ones(int(a)); }")
        ml(o, "static long count_ones(long a) { long n = popcount(a ^ (a >> 63)); return a < 0 ? 64 - n : n; }")
        ml(o, "static ulong count_ones(ulong a) { return count_ones(long(a)); }")
    }
    if msl_uses_helper(x, MH_SWAP()) {
        ml(o, "static uint swap_bytes(uint a) { return as_type<uint>(as_type<uchar4>(a).wzyx); }")
        ml(o, "static ulong swap_bytes(ulong a) { return (ulong(swap_bytes(uint(a))) << 32) | swap_bytes(uint(a >> 32)); }")
    }
    if msl_uses_helper(x, MH_ABS()) {
        ml(o, "static uint abs_wrap(uint a) { return int(a) < 0 ? 0u - a : a; }")
        ml(o, "static ulong abs_wrap(ulong a) { return long(a) < 0 ? 0ul - a : a; }")
    }
    if msl_uses_helper(x, MH_ADD()) {
        ml(o, "static bool add_fits(int a, int b, thread int &r) { r = int(uint(a) + uint(b)); return ((a ^ r) & (b ^ r)) >= 0; }")
        ml(o, "static bool add_fits(uint a, uint b, thread uint &r) { r = a + b; return r >= a; }")
        ml(o, "static bool add_fits(long a, long b, thread long &r) { r = long(ulong(a) + ulong(b)); return ((a ^ r) & (b ^ r)) >= 0; }")
        ml(o, "static bool add_fits(ulong a, ulong b, thread ulong &r) { r = a + b; return r >= a; }")
    }
    if msl_uses_helper(x, MH_SUB()) {
        ml(o, "static bool sub_fits(int a, int b, thread int &r) { r = int(uint(a) - uint(b)); return ((a ^ b) & (a ^ r)) >= 0; }")
        ml(o, "static bool sub_fits(uint a, uint b, thread uint &r) { r = a - b; return a >= b; }")
        ml(o, "static bool sub_fits(long a, long b, thread long &r) { r = long(ulong(a) - ulong(b)); return ((a ^ b) & (a ^ r)) >= 0; }")
        ml(o, "static bool sub_fits(ulong a, ulong b, thread ulong &r) { r = a - b; return a >= b; }")
    }
    if msl_uses_helper(x, MH_MUL()) {
        ml(o, "static bool mul_fits(int a, int b, thread int &r) { r = int(uint(a) * uint(b)); return mulhi(a, b) == (r >> 31); }")
        ml(o, "static bool mul_fits(uint a, uint b, thread uint &r) { r = a * b; return mulhi(a, b) == 0; }")
        ml(o, "static bool mul_fits(long a, long b, thread long &r) { r = long(ulong(a) * ulong(b)); return mulhi(a, b) == (r >> 63); }")
        ml(o, "static bool mul_fits(ulong a, ulong b, thread ulong &r) { r = a * b; return mulhi(a, b) == 0; }")
    }
}

fn mh_space(i: int) -> str { return if i == 0 { "device " } else if i == 1 { "thread " } else { "constant " } }

fn mh_memory(x: Msl, mut o: Bytes) {
    if msl_uses_helper(x, MH_CAS()) {
        ml(o, "// The old value; the exchange of the machine may fail without a reason")
        ml(o, "static int cas(device atomic_int *p, int old, int fresh) {")
        ml(o, "    int now = old;")
        ml(o, "    while (!atomic_compare_exchange_weak_explicit(p, &now, fresh, memory_order_relaxed, memory_order_relaxed) && now == old) { }")
        ml(o, "    return now;")
        ml(o, "}")
        ml(o, "static uint cas(device atomic_uint *p, uint old, uint fresh) { return uint(cas((device atomic_int*)p, int(old), int(fresh))); }")
    }
    if msl_uses_helper(x, MH_WIDE()) {
        ml(o, "// 64 bits in two halves: right as long as nobody reads the number before all are done")
        ml(o, "static void add_wide(device atomic_uint *p, ulong v) {")
        ml(o, "    uint low = uint(v), old = atomic_fetch_add_explicit(p, low, memory_order_relaxed);")
        ml(o, "    uint high = uint(v >> 32) + uint(old + low < low);")
        ml(o, "    if (high != 0) atomic_fetch_add_explicit(p + 1, high, memory_order_relaxed);")
        ml(o, "}")
        ml(o, "static void and_wide(device atomic_uint *p, ulong v) { atomic_fetch_and_explicit(p, uint(v), memory_order_relaxed); atomic_fetch_and_explicit(p + 1, uint(v >> 32), memory_order_relaxed); }")
        ml(o, "static void or_wide(device atomic_uint *p, ulong v) { atomic_fetch_or_explicit(p, uint(v), memory_order_relaxed); atomic_fetch_or_explicit(p + 1, uint(v >> 32), memory_order_relaxed); }")
        ml(o, "static void xor_wide(device atomic_uint *p, ulong v) { atomic_fetch_xor_explicit(p, uint(v), memory_order_relaxed); atomic_fetch_xor_explicit(p + 1, uint(v >> 32), memory_order_relaxed); }")
    }
    for to in irange(0, 2) {
        for from in irange(0, 3) { if msl_uses_helper(x, MH_COPIES() << (to * 3 + from)) { mh_copy(o, to, from) } }
        if msl_uses_helper(x, MH_FILL() << to) { mh_fill(o, to) }
    }
}

fn mh_copy(mut o: Bytes, to: int, from: int) {
    ml(o, "// Copies n bytes, also when both areas overlap")
    put_str(o, "static void copy_")
    put(o, if to == 0 { 100 } else { 116 })
    put(o, if from == 0 { 100 } else if from == 1 { 116 } else { 99 })
    put(o, 40)
    put_str(o, mh_space(to))
    put_str(o, "u8 *to, ")
    put_str(o, mh_space(from))
    ml(o, "const u8 *from, long n) {")
    ml(o, if to == from { "    bool up = ulong(to) <= ulong(from);" } else { "    const bool up = true;" })
    ml(o, "    if (((ulong(to) | ulong(from) | ulong(n)) & 3) == 0) {")
    put_str(o, "        for (long i = 0; i < n; i += 4) { long j = up ? i : n - 4 - i; *(")
    put_str(o, mh_space(to))
    put_str(o, "u32*)(to + j) = *(")
    put_str(o, mh_space(from))
    ml(o, "const u32*)(from + j); }")
    ml(o, "    } else {")
    ml(o, "        for (long i = 0; i < n; i++) { long j = up ? i : n - 1 - i; to[j] = from[j]; }")
    ml(o, "    }")
    ml(o, "}")
}

fn mh_fill(mut o: Bytes, to: int) {
    put_str(o, "static void fill_")
    put(o, if to == 0 { 100 } else { 116 })
    put(o, 40)
    put_str(o, mh_space(to))
    ml(o, "u8 *to, u8 v, long n) { for (long i = 0; i < n; i++) to[i] = v; }")
}

// ---- all levels ---------------------------------------------------------------------------------------------------------------
// What rt_gpu_kernel wants: a text for each level (gpu_range.r) with the conditions of the launch. addresses = offsets of the
// addresses in the environment, rounds = most rounds of all loops of a thread that nobody can count before. The module is left as
// it was; bad, msg and pos of the result say what does not work in a kernel
fn msl_blob(mut x: Msl, mut r: GpuRange, mut m: Ir, fun: int, addresses: Ints, rounds: int, mut b: GpuBlob) -> Gpu {
    let mark = gpu_mark(m)
    gpu_blob_begin(b, GPU_METAL())
    mut name = bytes_new(64)
    mut text = bytes_new(4096)
    mut level = 2
    while level >= 0 {
        mut k = gpu_new()
        gpu_prepare(r, k, m, fun, addresses, level, rounds)
        if k.bad == 0 && k.f >= 0 {
            text.n = 0
            msl_head(text)
            msl_text(x, r, k, m, text)
        }
        gpu_cut(m, mark)
        if k.bad != 0 { return k }
        if k.f >= 0 {
            gpu_blob_level(b, text, r.rows, r.count, x.sites)
            name.n = 0
            msl_kernel_name(name, m, k.name)
            if r.must.n == 0 { level = 0 }
        }
        level -= 1
    }
    gpu_blob_end(b, m, name)
    return gpu_new()
}

// All kernels of a program: their functions are replaced by blobs and records (gpu_blob.r). bad, msg and pos of the result tell
// about the first kernel that does not work
fn msl_kernels(ks: GpuKernels, mut m: Ir) -> Gpu {
    mut x = msl_new()
    mut r = gpu_range_new()
    mut addresses = ints_new(16)
    mut b = gpu_blob_new()
    for i in irange(0, ks.fun.n) {
        x.names.n = 0
        mut j = ks.first.d[i]
        let end = if i + 1 < ks.first.n { ks.first.d[i + 1] } else { ks.off.n }
        while j < end {
            msl_label(x, ks.off.d[j], ks.name.d[j])
            j += 1
        }
        gpu_kernel_addresses(ks, i, addresses)
        mut k = msl_blob(x, r, m, ks.fun.d[i], addresses, ks.rounds.d[i], b)
        if k.bad != 0 { return k }
        gpu_kernel_data(ks, m, i, b.o)
    }
    return gpu_new()
}
