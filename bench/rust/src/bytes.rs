//! Raw buffer regression tests for the static ARM64 library.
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

#[repr(C)]
struct Literal {
    len: i64,
    bytes: [u8; 162],
}

unsafe extern "C" {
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

fn word_table(data: &mut [i64]) -> Buffer {
    Buffer {
        data: data.as_mut_ptr().cast(),
        len: data.len() as i64,
        element_size: 8,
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
