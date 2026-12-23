// The few things a compiler needs from the machine: executable memory, C functions.
// This file is for the seed (Rush 1): asm() with a marker word becomes a call of
// _rt_ext_XXXX, see tools/build.sh and tools/host_arm64.S. Compiled by itself the
// compiler uses host2.r with the same functions.

fn host_addr(b: u8_buf) -> int { return asm(".word 0x0BAD0001", b, 0) }
fn host_addr_i(b: i64_buf) -> int { return asm(".word 0x0BAD0001", b, 0) }

// Lets a buffer show other memory: v[0] = its address, v[1] = number of elements. What the buffer
// showed before stands in v afterwards, so the same call again takes it back
fn host_window(b: u8_buf, v: i64_buf) -> int { return asm(".word 0x0BAD0101", b, v) }
fn host_window_i(b: i64_buf, v: i64_buf) -> int { return asm(".word 0x0BAD0101", b, v) }

// SHA-256 of every page of an area: v[0] = its address, v[1] = bytes, v[2] = bytes of a page
// (a multiple of 64), v[3] = where 32 bytes for each page go. The number of pages
fn host_sha256(v: i64_buf) -> int { return asm(".word 0x0BAD0100", v, 0) }

// v[0] = address, v[1..8] = integer arguments; the results stand in v[9] (x0), v[10] (x1), v[11] (bits of d0)
fn host_call(mut v: i64_buf) -> int { return asm(".word 0x0BAD0002", v, 0) }

// Address of a C function or 0. The name ends with a zero byte
fn host_find(name: u8_buf) -> int { return asm(".word 0x0BAD0003", name, 0) }

// Copies n bytes of memory: v[0] = to, v[1] = from, v[2] = n
fn host_copy(v: i64_buf) -> int { return asm(".word 0x0BAD0004", v, 0) }

// One floating point operation of the machine: v[0] = operation, v[1..3] = bits of the operands, v[4] = address for 54.
// Operations: (op - O_FADD) * 2 + 1 for f64, up to O_FNMA; from 32 sitof, uitof, ftosi, ftoui, each for
// (i32, f32), (i32, f64), (i64, f32), (i64, f64); 48 f32 to f64, 49 f64 to f32; 50 and 51 compare f32 and f64 (0 equal,
// 1 less, 2 greater, 3 not ordered); 52 f16 to f32, 53 f32 to f16; 54 calls a C function of one or two numbers
fn host_float(v: i64_buf) -> int { return asm(".word 0x0BAD0005", v, 0) }

// Does this compiler run on Windows? The seed does not
fn host_windows() -> bool { return false }

// The text of an f64 given by its bits, into a buffer of 64 bytes: its length, 0 = printf of C has to do it
fn host_number(bits: int, to: u8_buf) -> int { return 0 }

struct Host { args: i64_buf, name: Bytes }

fn host_new() -> Host { return Host { args: i64_buf(16), name: bytes_new(64) } }

// Calls a C function by name with up to four integers; -1 when it does not exist
fn host_c(mut h: Host, name: str, a: int, b: int, c: int, d: int) -> int { return host_c6(h, name, a, b, c, d, 0, 0) }

fn host_c6(mut h: Host, name: str, a: int, b: int, c: int, d: int, e: int, f: int) -> int {
    h.name.n = 0
    put_str(h.name, name)
    put(h.name, 0)
    let at = host_find(h.name.d)
    if at == 0 { return 0 - 1 }
    h.args[0] = at
    h.args[1] = a
    h.args[2] = b
    h.args[3] = c
    h.args[4] = d
    h.args[5] = e
    h.args[6] = f
    h.args[7] = 0
    h.args[8] = 0
    return host_call(h.args)
}
