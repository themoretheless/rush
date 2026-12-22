//! Raw buffer regression tests for the static ARM64 and x86_64 libraries.
#[repr(C)]
struct Buffer {
    data: *mut u8,
    len: i64,
    element_size: i64,
}

impl Buffer {
    fn new(bytes: &mut [u8]) -> Self {
        Self {
            data: bytes.as_mut_ptr(),
            len: bytes.len() as i64,
            element_size: 1,
        }
    }
}

fn word_table(data: &mut [i64]) -> Buffer {
    Buffer {
        data: data.as_mut_ptr().cast(),
        len: data.len() as i64,
        element_size: 8,
    }
}

#[repr(C)]
struct Literal {
    len: i64,
    bytes: [u8; 162],
}

unsafe extern "C" {
    fn rush_io_concat8(dst: *mut Buffer, off: i64, src: *const Buffer, spans: *const Buffer)
    -> i64;
    fn rush_io_gather8(
        raw: *const Buffer,
        spans: *const Buffer,
        ids: *const Buffer,
        start: i64,
        count: i64,
        out: *mut Buffer,
        x: *mut Buffer,
        y: *mut Buffer,
    ) -> i64;
    fn rush_io_ramp64(
        out: *mut Buffer,
        start: i64,
        count: i64,
        value: i64,
        step: i64,
        period: i64,
    ) -> i64;
    fn rush_io_token8(b: *const Buffer, start: i64, size: i64, token: *const Buffer) -> i64;
    fn rush_io_words8(b: *const Buffer, start: i64, size: i64, out: *mut Buffer) -> i64;
    fn rush_crc32_hash(s: *const u8, len: usize) -> u64;
    fn rush_asm_str_hash(s: *const Literal) -> u64;
    fn rush_asm_u8_hash(b: *const Buffer, off: i64, len: i64) -> u64;
    fn rush_asm_u8_eq(b: *const Buffer, off: i64, len: i64, s: *const Literal) -> i64;
    fn rush_asm_u8_write_str(b: *mut Buffer, off: i64, s: *const Literal) -> i64;
    fn rush_asm_u8_write_int(b: *mut Buffer, off: i64, value: i64) -> i64;
    fn rush_asm_u8_count_records(
        b: *const Buffer,
        end: i64,
        sep: i64,
        needle: *const Literal,
    ) -> i64;
    fn rush_asm_u8_gram_add(
        source: *const Buffer,
        start: i64,
        end: i64,
        width: i64,
        mask: i64,
        keys: *mut Buffer,
        counts: *mut Buffer,
        state: *mut Buffer,
    ) -> i64;
}

/// Writable pages, each between two that fault on any access.
struct Guarded {
    base: *mut std::ffi::c_void,
    page: usize,
    count: usize,
}

unsafe extern "C" {
    fn getpagesize() -> i32;
    fn mmap(
        addr: *mut std::ffi::c_void,
        len: usize,
        prot: i32,
        flags: i32,
        fd: i32,
        off: i64,
    ) -> *mut std::ffi::c_void;
    fn mprotect(addr: *mut std::ffi::c_void, len: usize, prot: i32) -> i32;
    fn munmap(addr: *mut std::ffi::c_void, len: usize) -> i32;
}

impl Guarded {
    fn new(count: usize) -> Self {
        Self::with_capacity(count, 1)
    }

    // Each usable range and each guard is a whole number of OS pages.
    fn with_capacity(count: usize, bytes: usize) -> Self {
        // SAFETY: a private anonymous mapping of its own; the open pages lie inside it.
        unsafe {
            let granule = getpagesize() as usize;
            let page = bytes.next_multiple_of(granule);
            let base = mmap(
                std::ptr::null_mut(),
                page * (2 * count + 1),
                0,
                0x1002,
                -1,
                0,
            );
            assert_ne!(base as usize, usize::MAX);
            let pages = Self { base, page, count };
            for i in 0..count {
                assert_eq!(mprotect(pages.start(i).cast(), page, 3), 0);
            }
            pages
        }
    }

    fn start(&self, i: usize) -> *mut u8 {
        assert!(i < self.count);
        self.base.cast::<u8>().wrapping_add(self.page * (2 * i + 1))
    }

    /// `len` elements of `size` bytes that touch the start or the end of page `i`.
    fn buffer(&self, i: usize, len: usize, size: usize, at_end: bool) -> Buffer {
        assert!(len * size <= self.page);
        let off = if at_end { self.page - len * size } else { 0 };
        Buffer {
            data: self.start(i).wrapping_add(off),
            len: len as i64,
            element_size: size as i64,
        }
    }
}

impl Drop for Guarded {
    fn drop(&mut self) {
        // SAFETY: this mapping is exclusively owned and all views are gone.
        unsafe { assert_eq!(munmap(self.base, self.page * (2 * self.count + 1)), 0) };
    }
}

/// Every other kernel over bytes at both ends of a page, for all short lengths:
/// one byte read or written past a buffer stops the test. The values themselves
/// are compared in tests/rush/kernel_checks.r.
#[test]
fn other_kernels_stay_inside_guarded_spans() {
    let slots = 256;
    // The three-plane gram state is 6144 bytes, larger than an Intel page.
    let pages = Guarded::with_capacity(6, 3 * slots * size_of::<i64>());
    // SAFETY: the buffers describe open pages that no Rust reference covers during a call.
    unsafe {
        let bytes = |i: usize, n: usize, at_end: bool| {
            let b = pages.buffer(i, n, 1, at_end);
            (
                b,
                std::slice::from_raw_parts_mut(pages.buffer(i, n, 1, at_end).data, n),
            )
        };
        for n in 0..=200usize {
            for at_end in [false, true] {
                let (text, raw) = bytes(0, n, at_end);
                for gap in [2, 5, 9, 300] {
                    for (i, b) in raw.iter_mut().enumerate() {
                        *b = if i % gap == gap - 1 {
                            b' '
                        } else {
                            b'a' + (i % 3) as u8
                        };
                    }
                    let words = raw
                        .split(|&b| b == b' ')
                        .filter(|w| (1..=7).contains(&w.len()))
                        .count();
                    let mut keys = pages.buffer(1, words, 8, at_end);
                    assert_eq!(rush_io_words8(&text, 0, n as i64, &mut keys), words as i64);
                    for width in [1usize, 4, 17] {
                        let (token, name) = bytes(2, width, at_end);
                        name.fill(b'a');
                        let found = raw.split(|&b| b == b' ').any(|w| w == &*name);
                        assert_eq!(rush_io_token8(&text, 0, n as i64, &token), i64::from(found));
                    }
                }
                let mut ramp = pages.buffer(1, n, 8, at_end);
                for period in [0, 1, 7] {
                    assert_eq!(
                        rush_io_ramp64(&mut ramp, 0, n as i64, 5, 3, period),
                        n as i64
                    );
                }
                for (width, mask) in [(1, 0), (2, 0), (3, 0), (1, 1), (2, 1), (3, 1)] {
                    let states = if mask == 0 { slots } else { 3 * slots };
                    let mut tables = [(1, slots), (2, slots), (3, states)].map(|(i, len)| {
                        let table = pages.buffer(i, len, 8, at_end);
                        table.data.write_bytes(0, len * 8);
                        table
                    });
                    let [keys, counts, state] = &mut tables;
                    let windows = (n as i64 - width + 1).max(0);
                    let got =
                        rush_asm_u8_gram_add(&text, 0, n as i64, width, mask, keys, counts, state);
                    assert_eq!(got, windows);
                }
                // A row of two spans: the tables end exactly at the guard as well
                let mut table = pages.buffer(1, 4, 8, at_end);
                let half = (n / 2) as i64;
                let row = [2, 0, half, (half << 32) + n as i64 - half];
                table.data.cast::<[i64; 4]>().write(row);
                let ids = pages.buffer(2, 1, 8, at_end);
                ids.data.cast::<i64>().write(0);
                let mut out = pages.buffer(3, n, 1, at_end);
                let mut x = pages.buffer(4, 2, 8, at_end);
                let mut y = pages.buffer(5, 2, 8, at_end);
                let got = rush_io_gather8(&text, &table, &ids, 0, 1, &mut out, &mut x, &mut y);
                assert_eq!(got, n as i64);
                table.len = 2;
                table
                    .data
                    .cast::<[i64; 2]>()
                    .write([half, (half << 32) + n as i64 - half]);
                assert_eq!(rush_io_concat8(&mut out, 0, &text, &table), n as i64);
            }
        }
    }
}

#[test]
fn concat8_stays_inside_guarded_spans() {
    // SAFETY: the views stay inside the two open pages of the mapping.
    unsafe {
        let pages = Guarded::new(2);
        let page = pages.page;
        let (src, dst) = (pages.start(0), pages.start(1));
        let input = std::slice::from_raw_parts_mut(src, page);
        let output = std::slice::from_raw_parts_mut(dst, page);
        for (i, byte) in input.iter_mut().enumerate() {
            *byte = (i * 73 + 19) as u8;
        }
        for n in (0..=257).chain([511, 512, 513, 4095, 4096, page - 1, page]) {
            for at_end in [false, true] {
                output.fill(0x5a);
                let off = if at_end { page - n } else { 0 };
                let source = Buffer {
                    data: src.add(off),
                    len: n as i64,
                    element_size: 1,
                };
                let mut target = Buffer {
                    data: dst.add(off),
                    len: n as i64,
                    element_size: 1,
                };
                let mut descriptors = [n as u64];
                let spans = Buffer {
                    data: descriptors.as_mut_ptr().cast(),
                    len: 1,
                    element_size: 8,
                };
                assert_eq!(rush_io_concat8(&mut target, 0, &source, &spans), n as i64);
                assert_eq!(&output[off..off + n], &input[off..off + n]);
                assert!(
                    output[..off]
                        .iter()
                        .chain(&output[off + n..])
                        .all(|&b| b == 0x5a)
                );
                if n != 0 {
                    output.fill(0x5a);
                    target.len -= 1;
                    assert_eq!(rush_io_concat8(&mut target, 0, &source, &spans), -22);
                    assert!(output.iter().all(|&b| b == 0x5a));
                    target.len += 1;
                    let short = Buffer {
                        len: n as i64 - 1,
                        ..source
                    };
                    assert_eq!(rush_io_concat8(&mut target, 0, &short, &spans), -22);
                    assert!(output.iter().all(|&b| b == 0x5a));
                }
            }
        }
    }
}

#[test]
fn concat8_preserves_prefix_before_invalid_descriptor() {
    let mut input = [1u8, 2, 3, 4];
    let mut output = [0x5a; 8];
    let source = Buffer::new(&mut input);
    let mut target = Buffer::new(&mut output);
    let mut descriptors = [2u64, (3 << 32) | 2];
    let mut spans = Buffer {
        data: descriptors.as_mut_ptr().cast(),
        len: 2,
        element_size: 8,
    };
    // SAFETY: distinct buffers and two readable descriptors; the second span is invalid.
    unsafe {
        assert_eq!(rush_io_concat8(&mut target, 1, &source, &spans), -22);
        assert_eq!(output, [0x5a, 1, 2, 0x5a, 0x5a, 0x5a, 0x5a, 0x5a]);
        assert_eq!(rush_io_concat8(&mut target, -1, &source, &spans), -22);
        assert_eq!(rush_io_concat8(&mut target, 0, &target, &spans), -22);
        spans.len = 0;
        assert_eq!(rush_io_concat8(&mut target, 8, &source, &spans), 8);
    }
}

#[test]
#[ignore = "manual throughput measurement"]
fn concat8_throughput() {
    use std::hint::black_box;
    unsafe extern "C" {
        fn clock_gettime_nsec_np(clock: i32) -> u64;
    }
    for n in [8usize, 16, 17, 32, 63, 64, 65, 128, 129, 1024, 16384] {
        let mut input: Vec<_> = (0..n + 16).map(|i| (i * 73 + 19) as u8).collect();
        let mut output = vec![0x5a; n + 16];
        let source = Buffer::new(&mut input);
        let mut target = Buffer::new(&mut output);
        let mut descriptors = [(3u64 << 32) | n as u64];
        let spans = Buffer {
            data: descriptors.as_mut_ptr().cast(),
            len: 1,
            element_size: 8,
        };
        let repeats = (256 * 1024 * 1024 / n).clamp(10_000, 2_000_000);
        for round in 0..9 {
            output.fill(0x5a);
            // SAFETY: 16 is Darwin CLOCK_THREAD_CPUTIME_ID, excluding preemption time.
            let start = unsafe { clock_gettime_nsec_np(16) };
            for _ in 0..repeats {
                // SAFETY: unaligned source and destination spans both fit their exclusive buffers.
                let end = unsafe {
                    rush_io_concat8(
                        black_box(&mut target),
                        5,
                        black_box(&source),
                        black_box(&spans),
                    )
                };
                assert_eq!(end, (n + 5) as i64);
                black_box(&output);
            }
            // SAFETY: the same thread CPU clock is sampled after the batch.
            let ns = (unsafe { clock_gettime_nsec_np(16) } - start) as f64 / repeats as f64;
            assert_eq!(&output[5..5 + n], &input[3..3 + n]);
            assert!(
                output[..5]
                    .iter()
                    .chain(&output[5 + n..])
                    .all(|&b| b == 0x5a)
            );
            if round != 0 {
                println!("concat8 n={n} round={round} ns={ns:.3}");
            }
        }
    }
}

#[test]
fn gather8_stays_inside_guarded_spans() {
    // SAFETY: the views stay inside the two open pages of the mapping.
    unsafe {
        let pages = Guarded::new(2);
        let page = pages.page;
        let (src, dst) = (pages.start(0), pages.start(1));
        let input = std::slice::from_raw_parts_mut(src, page);
        let output = std::slice::from_raw_parts_mut(dst, page);
        for (i, byte) in input.iter_mut().enumerate() {
            *byte = (i * 73 + 19) as u8;
        }
        for n in (0..=257).chain([511, 512, 513, 4095, 4096, page - 1, page]) {
            for source_at_end in [false, true] {
                output.fill(0x5a);
                let source_off = if source_at_end { page - n } else { 0 };
                let source = Buffer {
                    data: src,
                    len: page as i64,
                    element_size: 1,
                };
                let target_off = if n == 0 { 0 } else { page - n };
                let mut target = Buffer {
                    data: dst.add(target_off),
                    len: if n == 0 { page as i64 } else { n as i64 },
                    element_size: 1,
                };
                let mut descriptors = [1i64, 0, ((source_off as i64) << 32) | n as i64];
                let spans = word_table(&mut descriptors);
                let mut ids = [0i64];
                let ids = word_table(&mut ids);
                let mut offsets = [-1i64];
                let mut lengths = [-1i64];
                let (mut x, mut y) = (word_table(&mut offsets), word_table(&mut lengths));
                assert_eq!(
                    rush_io_gather8(&source, &spans, &ids, 0, 1, &mut target, &mut x, &mut y),
                    n as i64
                );
                assert_eq!(offsets, [0]);
                assert_eq!(lengths, [n as i64]);
                assert_eq!(
                    &output[target_off..target_off + n],
                    &input[source_off..source_off + n],
                    "n={n} source_off={source_off} target_off={target_off}"
                );
                assert!(
                    output[..target_off]
                        .iter()
                        .chain(&output[target_off + n..])
                        .all(|&b| b == 0x5a)
                );
                if n != 0 {
                    output.fill(0x5a);
                    offsets[0] = -1;
                    lengths[0] = -1;
                    target.len -= 1;
                    assert_eq!(
                        rush_io_gather8(&source, &spans, &ids, 0, 1, &mut target, &mut x, &mut y),
                        -22
                    );
                    assert!(output.iter().all(|&b| b == 0x5a));
                    assert_eq!(offsets, [-1]);
                    assert_eq!(lengths, [-1]);
                    target.len += 1;
                    descriptors[2] = ((source_off as i64) << 32) | (n + 1) as i64;
                    let spans = word_table(&mut descriptors);
                    assert_eq!(
                        rush_io_gather8(&source, &spans, &ids, 0, 1, &mut target, &mut x, &mut y),
                        -22
                    );
                    assert!(output.iter().all(|&b| b == 0x5a));
                    assert_eq!(offsets, [-1]);
                    assert_eq!(lengths, [-1]);
                }
            }
        }
    }
}

#[test]
#[ignore = "manual throughput measurement"]
fn gather8_throughput() {
    use std::hint::black_box;
    unsafe extern "C" {
        fn clock_gettime_nsec_np(clock: i32) -> u64;
    }
    const ROWS: usize = 256;
    for n in [8usize, 16, 17, 32, 63, 64, 65, 128, 129, 1024, 16384] {
        let mut input: Vec<_> = (0..ROWS * n).map(|i| (i * 73 + 19) as u8).collect();
        let mut output = vec![0x5a; ROWS * n];
        let source = Buffer::new(&mut input);
        let mut target = Buffer::new(&mut output);
        let mut descriptors = Vec::with_capacity(ROWS + 2);
        descriptors.extend([1i64, 0]);
        descriptors.extend((0..ROWS).map(|i| (((i * n) as i64) << 32) | n as i64));
        let mut ids: Vec<_> = (0..ROWS as i64).collect();
        let mut offsets = vec![0; ROWS];
        let mut lengths = vec![0; ROWS];
        let spans = word_table(&mut descriptors);
        let ids = word_table(&mut ids);
        let (mut x, mut y) = (word_table(&mut offsets), word_table(&mut lengths));
        let repeats = (64 * 1024 * 1024 / (ROWS * n)).clamp(100, 200_000);
        for round in 0..9 {
            output.fill(0x5a);
            // SAFETY: 16 is Darwin CLOCK_THREAD_CPUTIME_ID, excluding preemption time.
            let start = unsafe { clock_gettime_nsec_np(16) };
            for _ in 0..repeats {
                // SAFETY: all buffers are distinct, live, and large enough for every descriptor.
                let end = unsafe {
                    rush_io_gather8(
                        black_box(&source),
                        black_box(&spans),
                        black_box(&ids),
                        0,
                        ROWS as i64,
                        black_box(&mut target),
                        black_box(&mut x),
                        black_box(&mut y),
                    )
                };
                assert_eq!(end, (ROWS * n) as i64);
                black_box(&output);
            }
            // SAFETY: the same thread CPU clock is sampled after the batch.
            let ns = (unsafe { clock_gettime_nsec_np(16) } - start) as f64 / repeats as f64;
            assert_eq!(output, input);
            for i in 0..ROWS {
                assert_eq!(offsets[i], (i * n) as i64);
                assert_eq!(lengths[i], n as i64);
            }
            if round != 0 {
                println!(
                    "gather8 rows={ROWS} n={n} ns={ns:.3} per_row={:.3}",
                    ns / ROWS as f64
                );
            }
        }
    }
}

// Bitwise CRC32C reference, including the engine's length prefix and final mix.
fn reference(data: &[u8]) -> u64 {
    let prefix = ((data.len() as u64) ^ 0x9e37_79b9).to_le_bytes();
    let mut crc = u32::MAX;
    for &c in prefix.iter().chain(data) {
        crc ^= u32::from(c);
        for _ in 0..8 {
            crc = (crc >> 1) ^ (0x82f6_3b78 & (crc & 1).wrapping_neg());
        }
    }
    let word = u64::from(!crc);
    (word << 32) | word
}

#[test]
fn byte_operations_cover_all_tails_and_inexact_matches() {
    for n in 0..=160 {
        let mut literal = Literal {
            len: n as i64,
            bytes: [0; 162],
        };
        for (i, byte) in literal.bytes[..n].iter_mut().enumerate() {
            *byte = (i * 73 + n * 23) as u8;
        }
        let expected = reference(&literal.bytes[..n]);
        // SAFETY: the literal contains n bytes and a trailing zero.
        assert_eq!(unsafe { rush_asm_str_hash(&literal) }, expected);
        for start in [1usize, 2, 4, 8, 13, 16] {
            let mut data = [0x5a; 178];
            let mut b = Buffer::new(&mut data[..start + n]);
            let off = start as i64;
            // SAFETY: the buffer remains live and the literal cannot alias it.
            // Invalid ranges must fail without touching adjacent bytes.
            unsafe {
                assert_eq!(rush_asm_u8_write_str(&mut b, off + 1, &literal), -1);
                assert!(data.iter().all(|&v| v == 0x5a));
                assert_eq!(rush_asm_u8_write_str(&mut b, off, &literal), literal.len);
                assert_eq!(rush_asm_u8_eq(&b, off, literal.len, &literal), 1);
                assert_eq!(rush_asm_u8_eq(&b, off + 1, literal.len, &literal), 0);
                assert_eq!(rush_asm_u8_eq(&b, off, literal.len - 1, &literal), 0);
                assert_eq!(rush_crc32_hash(data[start..].as_ptr(), n), expected);
                assert_eq!(rush_asm_u8_hash(&b, off, literal.len), expected);
                assert_eq!(rush_asm_u8_hash(&b, off + 1, literal.len), 0);
                assert_eq!(rush_asm_u8_hash(&b, off, -1), 0);
                for (i, &expected_byte) in literal.bytes[..n].iter().enumerate() {
                    data[start + i] = expected_byte ^ 0x40;
                    assert_eq!(rush_asm_u8_eq(&b, off, literal.len, &literal), 0);
                    data[start + i] = expected_byte;
                }
            }
            assert_eq!(&data[start..start + n], &literal.bytes[..n]);
            assert!(
                data[..start]
                    .iter()
                    .chain(&data[start + n..])
                    .all(|&v| v == 0x5a)
            );
        }
    }
}

#[test]
fn decimal_format_matches_rust_and_short_writes_are_atomic() {
    let mut values = vec![i64::MIN, i64::MAX, i64::MIN + 1, 0];
    for power in 0..=18 {
        let n = 10i64.pow(power);
        for d in [-1, 0, 1] {
            values.extend([n + d, -n - d]);
        }
    }
    let mut seed = 173u64;
    for _ in 0..4096 {
        seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1);
        values.push(seed as i64);
    }
    values.extend(0..=10_000);
    for value in values {
        let expected = value.to_string();
        let mut data = [0xa5; 48];
        let start = (value as usize & 15) + 1;
        let end = start + expected.len();
        let mut b = Buffer::new(&mut data[..end]);
        let off = start as i64;
        // SAFETY: storage is exclusive and valid for the declared length.
        // The first calls must reject invalid destinations before writing.
        unsafe {
            for bad in [-1, i64::MAX, off + 1] {
                assert_eq!(rush_asm_u8_write_int(&mut b, bad, value), -1);
                assert_eq!(data, [0xa5; 48]);
            }
            assert_eq!(
                rush_asm_u8_write_int(&mut b, off, value),
                expected.len() as i64
            );
        }
        assert_eq!(&data[start..end], expected.as_bytes());
        assert!(data[..start].iter().chain(&data[end..]).all(|&v| v == 0xa5));
        // Also exercise short integers in a destination with spare capacity.
        data.fill(0xa5);
        let mut roomy = Buffer::new(&mut data);
        // SAFETY: offset and the longest i64 text both fit the buffer.
        unsafe {
            assert_eq!(
                rush_asm_u8_write_int(&mut roomy, off, value),
                expected.len() as i64
            );
        }
        assert_eq!(&data[start..end], expected.as_bytes());
        assert!(data[..start].iter().chain(&data[end..]).all(|&v| v == 0xa5));
    }
}

fn count_records(data: &[u8], len: i64, sep: i64, pat: &[u8]) -> i64 {
    let buf = Buffer {
        data: data.as_ptr().cast_mut(),
        len: data.len() as i64,
        element_size: 1,
    };
    let mut key = Literal {
        len: pat.len() as i64,
        bytes: [0; 162],
    };
    key.bytes[..pat.len()].copy_from_slice(pat);
    // SAFETY: input views remain live for the duration, len is clamped by API.
    unsafe { rush_asm_u8_count_records(&buf, len, sep, &key) }
}

fn check_records(data: &[u8], len: i64, sep: i64, pat: &[u8]) {
    let trunc = &data[..(len.max(0) as usize).min(data.len())];
    let records = trunc.split(|&b| b == sep as u8);
    let mut n = records
        .filter(|r| pat.is_empty() || r.windows(pat.len()).any(|w| w == pat))
        .count();
    if pat.is_empty() && (trunc.is_empty() || trunc.last() == Some(&(sep as u8))) {
        n -= 1;
    }
    assert_eq!(
        count_records(data, len, sep, pat),
        n as i64,
        "{data:?} len={len} sep={sep} pat={pat:?}"
    );
}

#[test]
fn record_counts_match_a_bytewise_scan() {
    // SAFETY: a null key or buffer must not be dereferenced.
    assert_eq!(
        unsafe { rush_asm_u8_count_records(std::ptr::null(), 8, 0, std::ptr::null()) },
        0
    );
    let mut seed = 0x0668a267e5d5846bu64;
    let mut next = || {
        seed ^= seed << 13;
        seed ^= seed >> 7;
        seed ^= seed << 17;
        seed
    };
    let mut num = 0;
    for length in 0..=240 {
        for k in 0..=17 {
            for offset in 0..8 {
                let mut data = [0u8; 256];
                let data = &mut data[offset..offset + length];
                let sep = next() as u8;
                let byte = sep.wrapping_add(1);
                let mut pat = [byte; 128];
                let pat = &mut pat[..k];
                if offset % 4 == 1 {
                    for x in pat.iter_mut() {
                        *x = next() as u8;
                    }
                }
                for c in data.iter_mut() {
                    *c = match next() % 10 {
                        0..=1 => sep,
                        2..=3 if offset % 4 == 1 => next() as u8,
                        _ => byte,
                    }
                }
                if offset % 4 == 0 {
                    data.fill(byte);
                }
                if offset % 4 == 2 {
                    data.fill(sep);
                }
                if offset % 4 == 3 && !pat.is_empty() && length > 0 {
                    pat[0] = sep;
                }
                if length >= k && length > 0 {
                    let start = next() as usize % (length - k + 1);
                    data[start..start + k].copy_from_slice(pat);
                    if length > k && offset > 2 {
                        data[length - k..].copy_from_slice(pat);
                    }
                }
                for len in [
                    i64::MIN,
                    -1,
                    0,
                    1,
                    length as i64 / 2,
                    length as i64 - 1,
                    length as i64,
                    i64::MAX,
                ] {
                    check_records(data, len, i64::from(sep) - 256, pat);
                    num += 1;
                }
            }
        }
    }
    for i in 0..50000 {
        let length = next() as usize % 3000;
        let mut data = vec![0; length];
        let k = next() as usize % if i % 4 == 0 { 129 } else { 9 };
        let period = [1, 2, 4, 8, 16, 256][i % 6];
        let mut pat = vec![0; k];
        for b in pat.iter_mut().chain(&mut data) {
            *b = (next() % period) as u8;
        }
        if k <= length {
            for _ in 0..i % 7 {
                let start = next() as usize % (length - k + 1);
                data[start..start + k].copy_from_slice(&pat);
            }
        }
        let sep = next() % period;
        check_records(&data, length as i64, sep as i64, &pat);
        num += 1;
    }
    let block = [b'a', 0].repeat(2_000_000);
    assert_eq!(
        std::hint::black_box(count_records(&block, i64::MAX, 0, b"a")),
        2_000_000
    );
    println!(
        "{num} differential record scans passed, including multi-block carries, sparse, repeated, truncated and empty records"
    );
}

#[test]
fn records_stay_inside_guarded_spans() {
    // SAFETY: the views stay inside the open page of the mapping.
    unsafe {
        let pages = Guarded::new(1);
        let page = pages.page;
        let ptr = pages.start(0);
        let storage = std::slice::from_raw_parts_mut(ptr, page);
        let sep = b'\n';
        let needle_lens = [0usize, 1, 2, 7, 8, 9, 16, 24, 64, 128];
        let data_lens = [
            0usize, 1, 7, 8, 15, 16, 17, 63, 64, 65, 71, 72, 73, 127, 128, 191, 192, 240, 512,
        ];
        let oracle = |slice: &[u8], len: i64, pat: &[u8]| -> i64 {
            let trunc = &slice[..(len.max(0) as usize).min(slice.len())];
            let mut n = trunc
                .split(|&b| b == sep)
                .filter(|r| pat.is_empty() || r.windows(pat.len()).any(|w| w == pat))
                .count();
            if pat.is_empty() && (trunc.is_empty() || trunc.last() == Some(&sep)) {
                n -= 1;
            }
            n as i64
        };
        let mut checks = 0usize;
        for &nlen in &needle_lens {
            let mut pat = vec![b'x'; nlen];
            for (i, b) in pat.iter_mut().enumerate() {
                *b = if i == 0 {
                    b'A'
                } else if i + 1 == nlen {
                    b'Z'
                } else {
                    b'a' + (i as u8 % 23)
                };
            }
            for variant in 0..3 {
                let mut key = Literal {
                    len: nlen as i64,
                    bytes: [0; 162],
                };
                if variant == 2 && nlen >= 2 {
                    pat[nlen / 2] = sep;
                }
                key.bytes[..nlen].copy_from_slice(&pat);
                for &dlen in &data_lens {
                    for at_end in [false, true] {
                        let off = if at_end { page - dlen } else { 0 };
                        let slice = &mut storage[off..off + dlen];
                        match variant {
                            0 => {
                                for (i, b) in slice.iter_mut().enumerate() {
                                    *b = if i % 19 == 18 {
                                        sep
                                    } else {
                                        b'b' + (i as u8 % 20)
                                    };
                                }
                                if nlen > 0 && dlen >= nlen {
                                    slice[dlen - nlen..].copy_from_slice(&pat);
                                }
                            }
                            1 => {
                                slice.fill(b'A');
                                if nlen > 0 && dlen >= nlen {
                                    for pos in (0..=dlen - nlen).step_by(nlen.max(1) + 1) {
                                        slice[pos..pos + nlen].copy_from_slice(&pat);
                                    }
                                    if dlen > nlen {
                                        slice[dlen - 1] = b'Z';
                                    }
                                }
                            }
                            _ => {
                                for (i, b) in slice.iter_mut().enumerate() {
                                    *b = if i % 7 == 6 { sep } else { b'q' };
                                }
                                if nlen > 0 && dlen >= nlen {
                                    slice[..nlen].copy_from_slice(&pat);
                                }
                            }
                        }
                        let buf = Buffer {
                            data: ptr.add(off),
                            len: dlen as i64,
                            element_size: 1,
                        };
                        let mid = (dlen / 2) as i64;
                        let minus = (dlen as i64 - 1).max(0);
                        let over = dlen as i64 + 64;
                        for &len in &[0i64, mid, minus, dlen as i64, over] {
                            let expected = oracle(slice, len, &pat);
                            let got = rush_asm_u8_count_records(&buf, len, i64::from(sep), &key);
                            assert_eq!(
                                got, expected,
                                "guard mismatch variant={variant} at_end={at_end} dlen={dlen} nlen={nlen} len={len}"
                            );
                            checks += 1;
                        }
                    }
                }
            }
        }
        // Also test a long 2 KiB region flush against the guard page to enter multi-block .Lrc_sparse/.Lrc_skip.
        for &nlen in &[8usize, 9, 16, 24, 64, 128] {
            let mut pat = vec![b'M'; nlen];
            pat[0] = b'A';
            pat[nlen - 1] = b'Z';
            let mut key = Literal {
                len: nlen as i64,
                bytes: [0; 162],
            };
            key.bytes[..nlen].copy_from_slice(&pat);
            let dlen = page;
            storage.fill(b'A');
            for pos in (0..dlen).step_by(31) {
                storage[pos] = b'Z';
            }
            for pos in (200..dlen).step_by(257) {
                storage[pos] = sep;
            }
            if dlen >= nlen {
                storage[dlen - nlen..].copy_from_slice(&pat);
            }
            let buf = Buffer {
                data: ptr,
                len: dlen as i64,
                element_size: 1,
            };
            let got = rush_asm_u8_count_records(&buf, dlen as i64, i64::from(sep), &key);
            assert_eq!(got, oracle(storage, dlen as i64, &pat));
            checks += 1;
        }
        println!("{checks} guard-page record checks passed");
    }
}

#[test]
fn record_grams_match_independent_counts_masks_and_prefixes() {
    // Includes every byte, zeroes, repeated windows in a single record,
    // truncated prefixes and more distinct keys than hash slots.
    let mut rows = vec![
        vec![],
        vec![0],
        vec![1, 2],
        vec![3; 23],
        vec![3; 5],
        vec![4; 31],
    ];
    rows.extend((0..450).map(|i| {
        (0..(i % 48))
            .map(|j| ((i * 19 + j * 73 + i * j) % 256) as u8)
            .collect()
    }));
    let mut input: Vec<u8> = rows.concat();
    let src = Buffer::new(&mut input);
    for width in 1..=3 {
        for slots in [1usize, 8, 256, 4096] {
            if width == 1 && slots < 256 {
                continue;
            }
            for extended in [false, true] {
                let mut keys = vec![0; slots];
                let mut counts = vec![0; slots];
                let mut state = vec![0; slots * if extended { 3 } else { 1 }];
                let (mut k, mut c, mut s) = (
                    word_table(&mut keys),
                    word_table(&mut counts),
                    word_table(&mut state),
                );
                let mut owners = vec![0; slots];
                let mut hits = vec![0; slots];
                let mut last = vec![0; slots];
                let mut masks = vec![0; slots];
                let mut spans = vec![0; slots];
                let mut start = 0;
                for (i, record) in rows.iter().enumerate() {
                    let end = start + record.len();
                    let bit = if extended { 1i64 << (i % 63) } else { 0 };
                    // SAFETY: the input and three distinct tables have the
                    // advertised sizes, stay allocated, and cannot overlap.
                    let n = unsafe {
                        rush_asm_u8_gram_add(
                            &src,
                            start as i64,
                            end as i64,
                            width as i64,
                            bit,
                            &mut k,
                            &mut c,
                            &mut s,
                        )
                    };
                    assert_eq!(n, record.windows(width).count() as i64);
                    for (j, gram) in record.windows(width).enumerate() {
                        let key = gram.iter().fold(0i64, |v, &b| v * 256 + i64::from(b));
                        let mut crc = 0u32;
                        for byte in key.to_le_bytes() {
                            crc ^= u32::from(byte);
                            for _ in 0..8 {
                                crc = (crc >> 1) ^ (0x82f6_3b78 & (crc & 1).wrapping_neg());
                            }
                        }
                        let slot = if width == 1 {
                            key as usize
                        } else {
                            crc as usize & (slots - 1)
                        };
                        masks[slot] |= bit;
                        if hits[slot] == 0 {
                            owners[slot] = key;
                            spans[slot] = ((start + j) * 16 + (record.len() - j).min(15)) as i64;
                        }
                        if owners[slot] != key {
                            continue;
                        }
                        if last[slot] != end as i64 {
                            last[slot] = end as i64;
                            hits[slot] += 1;
                        }
                        let repr = (spans[slot] >> 4) as usize;
                        let prefix = (spans[slot] & 15) as usize;
                        let common = input[repr..repr + prefix]
                            .iter()
                            .zip(&record[j..])
                            .take_while(|(a, b)| a == b)
                            .count();
                        spans[slot] = (repr * 16 + common) as i64;
                    }
                    start = end;
                }
                assert_eq!(keys, owners);
                assert_eq!(counts, hits);
                assert_eq!(state[..slots], last);
                if extended {
                    assert_eq!(state[slots..2 * slots], masks);
                    assert_eq!(state[2 * slots..], spans);
                }
            }
        }
    }
}

#[test]
fn invalid_gram_inputs_do_not_write_to_the_tables() {
    let mut bytes = *b"xxxx";
    let source = Buffer::new(&mut bytes);
    let mut keys = [0; 8];
    let mut counts = [0; 8];
    let mut state = [0; 24];
    let (mut k, mut c, mut s) = (
        word_table(&mut keys),
        word_table(&mut counts),
        word_table(&mut state),
    );
    // SAFETY: all raw pointers refer to live buffers. We shorten the
    // advertised lengths and try invalid ranges, widths and aliases.
    unsafe {
        for (a, b, width) in [
            (-1, 3, 2),
            (0, -1, 2),
            (1, 0, 2),
            (1, 5, 2),
            (1, 4, 0),
            (1, 4, 4),
            (1, i64::MAX, 1),
            (0, 4, 1),
        ] {
            assert_eq!(
                rush_asm_u8_gram_add(&source, a, b, width, 1, &mut k, &mut c, &mut s),
                -1
            );
        }
        assert_eq!(
            rush_asm_u8_gram_add(&source, 0, 4, 3, 1, &mut k, &mut k, &mut s),
            -1
        );
        s.len = 23;
        assert_eq!(
            rush_asm_u8_gram_add(&source, 0, 4, 3, 1, &mut k, &mut c, &mut s),
            -1
        );
        c.len = 7;
        assert_eq!(
            rush_asm_u8_gram_add(&source, 0, 4, 3, 0, &mut k, &mut c, &mut s),
            -1
        );
        k.len = 7;
        assert_eq!(
            rush_asm_u8_gram_add(&source, 0, 4, 2, 0, &mut k, &mut c, &mut s),
            -1
        );
    }
    assert_eq!(keys, [0; 8]);
    assert_eq!(counts, [0; 8]);
    assert_eq!(state, [0; 24]);
}
