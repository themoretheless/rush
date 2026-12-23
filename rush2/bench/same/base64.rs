// The algorithm of v1/base64.r line by line, sums wrap around as there.
fn arg(i: usize) -> i64 { std::env::args().nth(i).expect("missing argument").parse().expect("integer argument") }
const M: i64 = 6364136223846793005;
const C: i64 = 1442695040888963407;
fn encode(src: &[u8], n: usize, table: &[u8], out: &mut [u8]) -> usize {
    let groups = n / 3;
    for g in 0..groups {
        let (i, w) = (g * 3, g * 4);
        let v = ((src[i] as usize) << 16) + ((src[i + 1] as usize) << 8) + src[i + 2] as usize;
        out[w] = table[v >> 18];
        out[w + 1] = table[v >> 12 & 63];
        out[w + 2] = table[v >> 6 & 63];
        out[w + 3] = table[v & 63];
    }
    let i = groups * 3;
    let mut w = groups * 4;
    let rem = n - i;
    if rem > 0 {
        let mut v = (src[i] as usize) << 16;
        if rem == 2 { v += (src[i + 1] as usize) << 8 }
        out[w] = table[v >> 18];
        out[w + 1] = table[v >> 12 & 63];
        out[w + 2] = if rem == 2 { table[v >> 6 & 63] } else { 61 };
        out[w + 3] = 61;
        w += 4;
    }
    w
}
fn sample(out: &[u8], end: usize, h0: i64) -> i64 {
    let mut h = h0;
    let mut i = 0;
    while i < end { h = h.wrapping_mul(31).wrapping_add(out[i] as i64); i += 61 }
    h
}
fn main() {
    let (mut x, n, reps) = (arg(1), arg(2) as usize, arg(3) as usize);
    let table = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".to_vec();
    let (mut data, mut out) = (vec![0u8; n], vec![0u8; (n + 2) / 3 * 4]);
    for i in 0..n { x = x.wrapping_mul(M).wrapping_add(C); data[i] = (x >> 33) as u8 }
    let mut h = 0i64;
    for r in 0..reps {
        let end = encode(&data, n, &table, &mut out);
        h = sample(&out, end, h).wrapping_mul(31).wrapping_add(out[end - 1] as i64 * 7 + out[end - 2] as i64);
        data[r % n] = h as u8;
    }
    println!("{h}");
}
