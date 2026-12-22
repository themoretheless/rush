//! Only the optional benchmark links against Rust. The engine stays assembly-only.
use std::ffi::c_void;
use std::mem::MaybeUninit;
use std::ptr::NonNull;

#[repr(C)]
struct Output {
    status: i64,
    kind: i64,
    bits: i64,
    bytes: u64,
}

// AArch64 returns a homogeneous aggregate of four doubles in v0..v3.
#[repr(C)]
struct Dots([f64; 4]);

unsafe extern "C" {
    fn rush_asm_compile(source: *const u8, len: usize, flags: u32) -> *mut c_void;
    fn rush_asm_try_constant(program: *const c_void, value: *mut i64) -> i32;
    fn rush_asm_exec(program: *mut c_void, result: *mut Output) -> i32;
    fn rush_asm_exec_i64_many(program: *mut c_void, out: *mut i64, n: usize) -> i32;
    fn rush_asm_free(program: *mut c_void);
    #[cfg(test)]
    fn rush_abi_version() -> i32;
    fn rush_simd_vec4_dot(a: *const f64, b: *const f64) -> f64;
    fn rush_simd_vec4_dot4(
        a0: *const f64,
        b0: *const f64,
        a1: *const f64,
        b1: *const f64,
        a2: *const f64,
        b2: *const f64,
        a3: *const f64,
        b3: *const f64,
    ) -> Dots;
    fn rush_simd_vec4_dot_many(out: *mut f64, a: *const [f64; 4], b: *const [f64; 4], n: usize);
}

#[cfg(target_arch = "aarch64")]
unsafe extern "C" {
    fn rush_num_threads() -> u32;
    fn rush_chan_create(capacity: usize) -> *mut c_void;
    fn rush_chan_send(channel: *mut c_void, value: i64) -> i64;
    fn rush_chan_recv(channel: *mut c_void, value: *mut i64, block: i64) -> i64;
    fn rush_chan_close(channel: *mut c_void);
    fn rush_chan_free(channel: *mut c_void);
}

pub fn workers() -> usize {
    #[cfg(target_arch = "aarch64")]
    {
        // SAFETY: no arguments or initialization required.
        unsafe { rush_num_threads() as usize }
    }
    #[cfg(not(target_arch = "aarch64"))]
    {
        std::thread::available_parallelism()
            .map(usize::from)
            .unwrap_or(1)
    }
}

pub struct Program(NonNull<c_void>);

impl Program {
    pub fn compile(source: &str) -> Self {
        // SAFETY: the compiler only borrows source for the duration of this call.
        let raw = unsafe { rush_asm_compile(source.as_ptr(), source.len(), 0) };
        Self(NonNull::new(raw).unwrap_or_else(|| panic!("compilation failed for {source}")))
    }

    pub fn constant_i64(&self) -> Option<i64> {
        let mut value = 0;
        // SAFETY: the program is live and value points to a writable integer.
        let known = unsafe { rush_asm_try_constant(self.0.as_ptr(), &mut value) };
        (known == 1).then_some(value)
    }

    // Resolve static bindings at preparation time. Every miss still executes
    // through the same checked API, including all runtime-dependent programs.
    pub fn prepare_i64(&self, embed: bool) -> impl Fn() -> i64 + '_ {
        let known = if embed { self.constant_i64() } else { None };
        move || known.unwrap_or_else(|| self.run(0))
    }

    pub fn run_i64_many(&self, out: &mut [i64]) {
        // SAFETY: the program is live, the slice exclusive and valid for n integers.
        let rc = unsafe { rush_asm_exec_i64_many(self.0.as_ptr(), out.as_mut_ptr(), out.len()) };
        assert_eq!(rc, 0, "rush_asm_exec_i64_many failed");
    }

    pub fn run(&self, kind: i64) -> i64 {
        let mut out = MaybeUninit::<Output>::uninit();
        // SAFETY: live program and exclusive, aligned RushAsmResult storage.
        let rc = unsafe { rush_asm_exec(self.0.as_ptr(), out.as_mut_ptr()) };
        assert!(rc == 0, "rush_asm_exec failed");
        // SAFETY: all success paths initialize every field. Borrow the
        // returned storage directly, avoiding a second copy of the result.
        let out = unsafe { out.assume_init_ref() };
        assert!(out.status == 0 && out.kind == kind, "invalid Rush result");
        out.bits
    }
}

impl Drop for Program {
    fn drop(&mut self) {
        // SAFETY: we own the only handle and there is no execution in flight.
        unsafe { rush_asm_free(self.0.as_ptr()) }
    }
}

pub fn dot(a: &[f64; 4], b: &[f64; 4]) -> f64 {
    // SAFETY: the SIMD routine reads exactly four doubles from each input.
    unsafe { rush_simd_vec4_dot(a.as_ptr(), b.as_ptr()) }
}

#[cfg(target_arch = "aarch64")]
#[inline(always)]
pub fn dot_inline(a: &[f64; 4], b: &[f64; 4]) -> f64 {
    use core::arch::aarch64::{vfmaq_f64, vld1q_f64, vmulq_f64, vpaddd_f64};
    // SAFETY: both arrays hold four doubles (two 128-bit NEON lanes each).
    unsafe {
        let a0 = vld1q_f64(a.as_ptr());
        let a1 = vld1q_f64(a.as_ptr().add(2));
        let b0 = vld1q_f64(b.as_ptr());
        let b1 = vld1q_f64(b.as_ptr().add(2));
        let acc = vfmaq_f64(vmulq_f64(a0, b0), a1, b1);
        vpaddd_f64(acc)
    }
}

#[cfg(target_arch = "x86_64")]
#[inline(always)]
pub fn dot_inline(a: &[f64; 4], b: &[f64; 4]) -> f64 {
    #[cfg(target_feature = "fma")]
    {
        use core::arch::x86_64::{
            _mm_add_sd, _mm_cvtsd_f64, _mm_fmadd_pd, _mm_loadu_pd, _mm_mul_pd, _mm_unpackhi_pd,
        };
        // SAFETY: both arrays hold four doubles (two 128-bit SSE/FMA lanes each).
        unsafe {
            let a0 = _mm_loadu_pd(a.as_ptr());
            let a1 = _mm_loadu_pd(a.as_ptr().add(2));
            let b0 = _mm_loadu_pd(b.as_ptr());
            let b1 = _mm_loadu_pd(b.as_ptr().add(2));
            let acc = _mm_fmadd_pd(a1, b1, _mm_mul_pd(a0, b0));
            _mm_cvtsd_f64(_mm_add_sd(acc, _mm_unpackhi_pd(acc, acc)))
        }
    }
    #[cfg(not(target_feature = "fma"))]
    {
        a[2].mul_add(b[2], a[0] * b[0]) + a[3].mul_add(b[3], a[1] * b[1])
    }
}

pub fn dot4([(a, b), (c, d), (e, f), (g, h)]: [(&[f64; 4], &[f64; 4]); 4]) -> [f64; 4] {
    // SAFETY: each pointer provides four readable doubles. Aliases are permitted.
    unsafe {
        rush_simd_vec4_dot4(
            a.as_ptr(),
            b.as_ptr(),
            c.as_ptr(),
            d.as_ptr(),
            e.as_ptr(),
            f.as_ptr(),
            g.as_ptr(),
            h.as_ptr(),
        )
        .0
    }
}

pub fn dot_many(out: &mut [f64], a: &[[f64; 4]], b: &[[f64; 4]]) {
    assert_eq!(a.len(), b.len());
    assert_eq!(a.len(), out.len());
    // SAFETY: equal-length slices and an exclusive output. Zero elements read nothing.
    unsafe { rush_simd_vec4_dot_many(out.as_mut_ptr(), a.as_ptr(), b.as_ptr(), a.len()) }
}

#[cfg(target_arch = "aarch64")]
pub struct Channel(NonNull<c_void>);

// SAFETY: concurrent send, recv and close are the MPMC runtime contract.
// The scoped threads borrow the channel, so Drop cannot race with them.
#[cfg(target_arch = "aarch64")]
unsafe impl Sync for Channel {}

#[cfg(target_arch = "aarch64")]
impl Channel {
    pub fn new(capacity: usize) -> Self {
        // SAFETY: capacity is a supported positive power of two.
        Self(NonNull::new(unsafe { rush_chan_create(capacity) }).unwrap())
    }

    pub fn send(&self, value: i64) {
        // SAFETY: the channel outlives this call.
        assert_eq!(unsafe { rush_chan_send(self.0.as_ptr(), value) }, 0);
    }

    pub fn recv(&self) -> Option<i64> {
        let mut value = 0;
        // SAFETY: the output points to a writable i64 for the entire call.
        let ok = unsafe { rush_chan_recv(self.0.as_ptr(), &mut value, 1) };
        (ok == 1).then_some(value)
    }

    pub fn close(&self) {
        // SAFETY: the channel is live and all sends have finished.
        unsafe { rush_chan_close(self.0.as_ptr()) }
    }
}

#[cfg(target_arch = "aarch64")]
impl Drop for Channel {
    fn drop(&mut self) {
        // SAFETY: the scoped workers have joined.
        unsafe { rush_chan_free(self.0.as_ptr()) }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[cfg(target_arch = "aarch64")]
    use std::thread;

    #[test]
    fn arena_reuse_keeps_large_and_overflow_allocations_disjoint() {
        let program = Program::compile(
            r#"fn verify_arena_epoch() -> int {
  mut keep = i64_buf(32764)
  mut side = i64_buf(32765)
  if len(keep) != 32764 { return -1 }
  if len(side) != 32765 { return -2 }
  if keep[0] != 0 || side[32764] != 0 { return -3 }
  keep[0] = 71
  side[32764] = 19
  for k in irange(0, 150) {
    mut b = i64_buf(32764)
    if len(b) != 32764 { return -4 }
    if b[0] != 0 || b[32763] != 0 { return -5 }
    b[0] = k + 1
    b[32763] = k + 2
  }
  mut tail = i64_buf(32765)
  if len(tail) != 32765 || tail[0] != 0 { return -6 }
  tail[0] = 10
  return keep[0] + side[32764] + tail[0]
}
verify_arena_epoch()
"#,
        );
        for _ in 0..3 {
            assert_eq!(program.run(0), 100);
        }
    }

    #[test]
    fn group_allocations_and_serial_buffers_can_alternate() {
        let parallel = Program::compile(
            r#"
            fn task(k) {
                mut a = i64_buf(128)
                a[127] += k
                return a[127]
            }
            let a=spawn task(20)
            let b=spawn task(22)
            let x=await a
            let y=await b
            x+y
        "#,
        );
        let single = Program::compile("mut a=i64_buf(128); a[127]+=3; a[127]");
        for _ in 0..32 {
            assert_eq!(parallel.run(0), 42);
            assert_eq!(single.run(0), 3);
        }
    }

    #[test]
    fn execution_validates_pointers_and_initializes_the_entire_result() {
        let mut out = Output {
            status: -1,
            kind: -1,
            bits: -1,
            bytes: u64::MAX,
        };
        // SAFETY: a null program is an error and must leave the result alone.
        assert_eq!(unsafe { rush_asm_exec(std::ptr::null_mut(), &mut out) }, -1);
        assert_eq!(
            (out.status, out.kind, out.bits, out.bytes),
            (-1, -1, -1, u64::MAX)
        );
        for (source, kind, bits) in [
            (crate::INC, 0, 1_000),
            (crate::FIB, 0, 5_702_887),
            (crate::FMA, 1, 11.0f64.to_bits() as i64),
            ("let a = i64_buf(5); len(a)", 0, 5),
        ] {
            let p = Program::compile(source);
            // SAFETY: a live program with a null output is a supported error.
            assert_eq!(
                unsafe { rush_asm_exec(p.0.as_ptr(), std::ptr::null_mut()) },
                -1
            );
            out = Output {
                status: -1,
                kind: -1,
                bits: -1,
                bytes: u64::MAX,
            };
            // SAFETY: live program and an exclusive result buffer.
            assert_eq!(unsafe { rush_asm_exec(p.0.as_ptr(), &mut out) }, 0);
            assert_eq!((out.status, out.kind, out.bits), (0, kind, bits));
            assert!((1..=1_048_576).contains(&out.bytes));
            assert_eq!(p.run(kind), bits);
        }
    }

    #[test]
    fn integer_batches_check_type_length_and_pointers_before_writing() {
        let integer = Program::compile(crate::INC);
        let float = Program::compile(crate::FMA);
        let mut sentinel = 7;
        let p = integer.0.as_ptr();
        let null = std::ptr::null_mut();
        // SAFETY: invalid combinations must be rejected without touching storage.
        unsafe {
            assert_eq!(
                rush_asm_exec_i64_many(std::ptr::null_mut(), &mut sentinel, 1),
                -1
            );
            assert_eq!(rush_asm_exec_i64_many(p, null, 1), -1);
            assert_eq!(rush_asm_exec_i64_many(p, null, 0), 0);
            assert_eq!(rush_asm_exec_i64_many(p, &mut sentinel, usize::MAX), -1);
            assert_eq!(
                rush_asm_exec_i64_many(float.0.as_ptr(), &mut sentinel, 1),
                -1
            );
            assert_eq!(rush_asm_exec_i64_many(float.0.as_ptr(), null, 0), -1);
        }
        assert_eq!(sentinel, 7);
    }

    #[test]
    fn integer_batches_preserve_tail_sentinels_and_scalar_semantics() {
        for source in [
            crate::INC,
            "0",
            "let x = 9223372036854775807; x + 1",
            crate::FIB,
            "let a = i64_buf(5); len(a)",
        ] {
            let p = Program::compile(source);
            let value = p.run(0);
            let max = if p.constant_i64().is_some() { 260 } else { 19 };
            for offset in [1, 2] {
                for n in 0..=max {
                    let mut data = [7; 264];
                    p.run_i64_many(&mut data[offset..offset + n]);
                    assert!(data[..offset].iter().all(|&x| x == 7));
                    assert!(data[offset..offset + n].iter().all(|&x| x == value));
                    assert!(data[offset + n..].iter().all(|&x| x == 7));
                }
            }
            assert_eq!(p.run(0), value);
        }
    }

    #[test]
    fn independent_dots_match_individual_rounding_and_order() {
        let data: Vec<_> = (-32..=32)
            .map(|i| [i as f64, 1.01, 0.77, i as f64 * -0.011])
            .collect();
        for i in 1..data.len() {
            let pairs = [
                (&data[i], &data[0]),
                (&data[i - 1], &data[i]),
                (&data[i], &data[i]),
                (&data[4], &data[1]),
            ];
            assert_eq!(
                dot4(pairs).map(f64::to_bits),
                pairs.map(|(a, b)| dot(a, b).to_bits())
            );
        }
        let z = [-0.0; 4];
        let small = [f64::MIN_POSITIVE, -1e-100, 1e-50, 1e-100];
        let large = [1e60, 1e90, -1e60, 1e90];
        let pairs = [
            (&z, &z),
            (&large, &small),
            (&small, &large),
            (&large, &large),
        ];
        assert_eq!(
            dot4(pairs).map(f64::to_bits),
            pairs.map(|(a, b)| dot(a, b).to_bits())
        );
    }

    #[test]
    fn constant_folding_basic_straight_line() {
        for (src, value) in [
            ("0", 0),
            ("let x = 9223372036854775807; x + 1", i64::MIN),
            ("mut x = 123; while x > 42 { x -= 1 }; x", 42),
        ] {
            let p = Program::compile(src);
            assert_eq!(p.constant_i64(), Some(value), "{src}");
            assert_eq!(p.run(0), value, "{src}");
        }
        #[cfg(target_arch = "x86_64")]
        for (src, value) in [
            ("let a = 7; let b = a * 6; b", 42),
            ("mut x = 0; x += 3; x *= 10; x - 5", 25),
        ] {
            let p = Program::compile(src);
            assert_eq!(p.constant_i64(), Some(value), "{src}");
            assert_eq!(p.run(0), value, "{src}");
        }
        for src in ["let a = i64_buf(8); len(a)", "1.0", crate::FIB] {
            let p = Program::compile(src);
            assert_eq!(p.constant_i64(), None, "{src}");
        }
    }

    #[cfg(target_arch = "aarch64")]
    #[test]
    fn static_binding_only_exposes_proven_integer_constants() {
        for (src, value) in [
            ("0", 0),
            ("let x = 9223372036854775807; x + 1", i64::MIN),
            ("mut x = 123; while x > 42 { x -= 1 }; x", 42),
            (crate::INC, 1000),
            (crate::SUM, 666_667_333_333),
        ] {
            let p = Program::compile(src);
            assert_eq!(p.constant_i64(), Some(value));
            assert_eq!(p.prepare_i64(true)(), p.run(0));
            assert_eq!(p.prepare_i64(false)(), value);
        }
        for src in [crate::FIB, crate::FMA, "let a = i64_buf(8); len(a)", "1.0"] {
            let p = Program::compile(src);
            assert_eq!(p.constant_i64(), None);
            let mut sentinel = 31;
            // SAFETY: a failed query on a live program leaves the output intact.
            assert_eq!(
                unsafe { rush_asm_try_constant(p.0.as_ptr(), &mut sentinel) },
                0
            );
            assert_eq!(sentinel, 31);
        }
        let p = Program::compile("let a = i64_buf(8); len(a)");
        assert_eq!(p.prepare_i64(true)(), 8);
    }

    #[cfg(target_arch = "aarch64")]
    #[test]
    fn static_binding_respects_the_instruction_limit() {
        // Two setup words + 20 three-word updates + the final expression.
        let prefix = format!("mut x = 0; {}", "x += 1; ".repeat(20));
        let at_limit = Program::compile(&format!("{prefix} x + 1"));
        let over_limit = Program::compile(&format!("{prefix} x + 1 + 1"));
        assert_eq!(at_limit.constant_i64(), Some(21));
        assert_eq!(over_limit.constant_i64(), None);
        assert_eq!(over_limit.prepare_i64(true)(), 22);
    }

    #[test]
    fn batch_matches_individual_calls_including_tail() {
        let a: Vec<_> = (-32..33).map(|i| [i as f64, 0.1, 5.8, -0.0]).collect();
        let b: Vec<_> = (-32..33).map(|i| [1.2, i as f64, -0.3, 1.7]).collect();
        for len in 0..=a.len() {
            let mut out = [123.0; 67];
            dot_many(&mut out[1..=len], &a[..len], &b[..len]);
            for i in 0..len {
                let single = dot(&a[i], &b[i]).to_bits();
                assert_eq!(out[i + 1].to_bits(), single);
                assert_eq!(dot_inline(&a[i], &b[i]).to_bits(), single);
            }
            assert_eq!(out[0], 123.0);
            assert_eq!(out[len + 1], 123.0);
        }
    }

    #[cfg(target_arch = "aarch64")]
    #[test]
    fn closed_channel_drains_fifo_then_rejects_sends() {
        let ch = Channel::new(2);
        // SAFETY: non-blocking receive may discard its output.
        assert_eq!(
            unsafe { rush_chan_recv(ch.0.as_ptr(), std::ptr::null_mut(), 0) },
            0
        );
        ch.send(i64::MIN);
        ch.send(i64::MAX);
        ch.close();
        ch.close();
        // SAFETY: closing does not release the allocation.
        assert_eq!(unsafe { rush_chan_send(ch.0.as_ptr(), 1) }, -1);
        assert_eq!(ch.recv(), Some(i64::MIN));
        assert_eq!(ch.recv(), Some(i64::MAX));
        assert_eq!(ch.recv(), None);
    }

    #[test]
    fn layout_and_version_match_the_c_header() {
        let header = include_str!("../../../include/rush.h");
        let start = header.find("typedef struct RushAsmResult {").unwrap();
        let body = &header[start..start + header[start..].find('}').unwrap()];
        let fields: Vec<_> = body.lines().skip(1).map(str::trim).collect();
        let fields: Vec<Vec<_>> = fields
            .iter()
            .filter(|line| !line.is_empty())
            .map(|line| line.trim_end_matches(';').split_whitespace().collect())
            .collect();
        // The names here are those of `Output`, in the order of its fields
        assert_eq!(
            fields,
            [
                ["int64_t", "ok"],
                ["int64_t", "type"],
                ["uint64_t", "val_bits"],
                ["uint64_t", "jit_bytes"]
            ]
        );
        assert_eq!(std::mem::offset_of!(Output, status), 0);
        assert_eq!(std::mem::offset_of!(Output, kind), 8);
        assert_eq!(std::mem::offset_of!(Output, bits), 16);
        assert_eq!(std::mem::offset_of!(Output, bytes), 24);
        assert_eq!(size_of::<Output>(), 32);

        let version = header
            .lines()
            .find_map(|line| line.strip_prefix("#define RUSH_ABI_VERSION "))
            .unwrap();
        // SAFETY: no arguments or initialization required.
        assert_eq!(version, unsafe { rush_abi_version() }.to_string());
    }

    #[cfg(target_arch = "aarch64")]
    #[test]
    fn mpmc_delivers_every_message_exactly_once() {
        const PER_THREAD: i64 = 2048;
        for cap in [2, 8, 32, 64, 128, 1024, 65536] {
            let ch = Channel::new(cap);
            let ch = &ch;
            thread::scope(|s| {
                let readers = [(); 4]
                    .map(|_| s.spawn(|| std::iter::from_fn(|| ch.recv()).collect::<Vec<_>>()));
                thread::scope(|writers| {
                    for base in 0..4 {
                        writers.spawn(move || {
                            for i in 0..PER_THREAD {
                                ch.send(base * PER_THREAD + i);
                            }
                        });
                    }
                });
                ch.close();
                let mut delivered = readers
                    .into_iter()
                    .flat_map(|h| h.join().unwrap())
                    .collect::<Vec<_>>();
                delivered.sort_unstable();
                assert!(
                    delivered.into_iter().eq(0..4 * PER_THREAD),
                    "capacity={cap}"
                );
            });
        }
    }
}
