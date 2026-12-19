//! Zero-dependency FIPS 180-4 SHA-512, RFC 8032 Ed25519 signatures,
//! RFC 7468 PEM, RFC 8410 PKCS#8/SPKI, X.509 v3 certificates, and detached
//! package signatures for `rush pkg`.

use std::fmt;
use std::fs::{self, File};
use std::io::Read;
use std::path::Path;
use std::sync::OnceLock;

use crate::core::{PackageId, Version};
use crate::hash::{ContentHash, Sha256};

/// Error returned by cryptographic, PEM, ASN.1, or X.509 operations.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CryptoError {
    /// Human-readable reason.
    pub message: String,
}

impl CryptoError {
    fn new(msg: impl Into<String>) -> Self {
        Self {
            message: msg.into(),
        }
    }
}

impl fmt::Display for CryptoError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.message)
    }
}

impl std::error::Error for CryptoError {}

// ============================================================================
// FIPS 180-4 SHA-512
// ============================================================================

const SHA512_IV: [u64; 8] = [
    0x6a09e667f3bcc908,
    0xbb67ae8584caa73b,
    0x3c6ef372fe94f82b,
    0xa54ff53a5f1d36f1,
    0x510e527fade682d1,
    0x9b05688c2b3e6c1f,
    0x1f83d9abfb41bd6b,
    0x5be0cd19137e2179,
];

const SHA512_K: [u64; 80] = [
    0x428a2f98d728ae22, 0x7137449123ef65cd, 0xb5c0fbcfec4d3b2f, 0xe9b5dba58189dbbc,
    0x3956c25bf348b538, 0x59f111f1b605d019, 0x923f82a4af194f9b, 0xab1c5ed5da6d8118,
    0xd807aa98a3030242, 0x12835b0145706fbe, 0x243185be4ee4b28c, 0x550c7dc3d5ffb4e2,
    0x72be5d74f27b896f, 0x80deb1fe3b1696b1, 0x9bdc06a725c71235, 0xc19bf174cf692694,
    0xe49b69c19ef14ad2, 0xefbe4786384f25e3, 0x0fc19dc68b8cd5b5, 0x240ca1cc77ac9c65,
    0x2de92c6f592b0275, 0x4a7484aa6ea6e483, 0x5cb0a9dcbd41fbd4, 0x76f988da831153b5,
    0x983e5152ee66dfab, 0xa831c66d2db43210, 0xb00327c898fb213f, 0xbf597fc7beef0ee4,
    0xc6e00bf33da88fc2, 0xd5a79147930aa725, 0x06ca6351e003826f, 0x142929670a0e6e70,
    0x27b70a8546d22ffc, 0x2e1b21385c26c926, 0x4d2c6dfc5ac42aed, 0x53380d139d95b3df,
    0x650a73548baf63de, 0x766a0abb3c77b2a8, 0x81c2c92e47edaee6, 0x92722c851482353b,
    0xa2bfe8a14cf10364, 0xa81a664bbc423001, 0xc24b8b70d0f89791, 0xc76c51a30654be30,
    0xd192e819d6ef5218, 0xd69906245565a910, 0xf40e35855771202a, 0x106aa07032bbd1b8,
    0x19a4c116b8d2d0c8, 0x1e376c085141ab53, 0x2748774cdf8eeb99, 0x34b0bcb5e19b48a8,
    0x391c0cb3c5c95a63, 0x4ed8aa4ae3418acb, 0x5b9cca4f7763e373, 0x682e6ff3d6b2b8a3,
    0x748f82ee5defb2fc, 0x78a5636f43172f60, 0x84c87814a1f0ab72, 0x8cc702081a6439ec,
    0x90befffa23631e28, 0xa4506cebde82bde9, 0xbef9a3f7b2c67915, 0xc67178f2e372532b,
    0xca273eceea26619c, 0xd186b8c721c0c207, 0xeada7dd6cde0eb1e, 0xf57d4f7fee6ed178,
    0x06f067aa72176fba, 0x0a637dc5a2c898a6, 0x113f9804bef90dae, 0x1b710b35131c471b,
    0x28db77f523047d84, 0x32caab7b40c72493, 0x3c9ebe0a15c9bebc, 0x431d67c49c100d4c,
    0x4cc5d4becb3e42b6, 0x597f299cfc657e2a, 0x5fcb6fab3ad6faec, 0x6c44198c4a475817,
];

struct Sha512State {
    h: [u64; 8],
    buf: [u8; 128],
    buf_len: usize,
    total_len: u128,
}

impl Sha512State {
    const fn new() -> Self {
        Self {
            h: SHA512_IV,
            buf: [0u8; 128],
            buf_len: 0,
            total_len: 0,
        }
    }

    fn compress(h: &mut [u64; 8], block: &[u8]) {
        let mut w = [0u64; 80];
        for i in 0..16 {
            w[i] = u64::from_be_bytes(block[i * 8..i * 8 + 8].try_into().unwrap());
        }
        for i in 16..80 {
            let s0 = w[i - 15].rotate_right(1) ^ w[i - 15].rotate_right(8) ^ (w[i - 15] >> 7);
            let s1 = w[i - 2].rotate_right(19) ^ w[i - 2].rotate_right(61) ^ (w[i - 2] >> 6);
            w[i] = w[i - 16]
                .wrapping_add(s0)
                .wrapping_add(w[i - 7])
                .wrapping_add(s1);
        }
        let [mut a, mut b, mut c, mut d, mut e, mut f, mut g, mut hv] = *h;
        for i in 0..80 {
            let s1 = e.rotate_right(14) ^ e.rotate_right(18) ^ e.rotate_right(41);
            let ch = (e & f) ^ ((!e) & g);
            let t1 = hv
                .wrapping_add(s1)
                .wrapping_add(ch)
                .wrapping_add(SHA512_K[i])
                .wrapping_add(w[i]);
            let s0 = a.rotate_right(28) ^ a.rotate_right(34) ^ a.rotate_right(39);
            let maj = (a & b) ^ (a & c) ^ (b & c);
            let t2 = s0.wrapping_add(maj);
            hv = g;
            g = f;
            f = e;
            e = d.wrapping_add(t1);
            d = c;
            c = b;
            b = a;
            a = t1.wrapping_add(t2);
        }
        h[0] = h[0].wrapping_add(a);
        h[1] = h[1].wrapping_add(b);
        h[2] = h[2].wrapping_add(c);
        h[3] = h[3].wrapping_add(d);
        h[4] = h[4].wrapping_add(e);
        h[5] = h[5].wrapping_add(f);
        h[6] = h[6].wrapping_add(g);
        h[7] = h[7].wrapping_add(hv);
    }

    fn update(&mut self, mut data: &[u8]) {
        self.total_len += data.len() as u128;
        if self.buf_len > 0 {
            let need = 128 - self.buf_len;
            if data.len() < need {
                self.buf[self.buf_len..self.buf_len + data.len()].copy_from_slice(data);
                self.buf_len += data.len();
                return;
            }
            self.buf[self.buf_len..128].copy_from_slice(&data[..need]);
            Self::compress(&mut self.h, &self.buf);
            self.buf_len = 0;
            data = &data[need..];
        }
        while data.len() >= 128 {
            Self::compress(&mut self.h, &data[..128]);
            data = &data[128..];
        }
        if !data.is_empty() {
            self.buf[..data.len()].copy_from_slice(data);
            self.buf_len = data.len();
        }
    }

    fn finalize(mut self) -> [u8; 64] {
        let bit_len = self.total_len * 8;
        self.buf[self.buf_len] = 0x80;
        self.buf_len += 1;
        if self.buf_len > 112 {
            self.buf[self.buf_len..128].fill(0);
            Self::compress(&mut self.h, &self.buf);
            self.buf_len = 0;
        }
        self.buf[self.buf_len..112].fill(0);
        self.buf[112..128].copy_from_slice(&bit_len.to_be_bytes());
        Self::compress(&mut self.h, &self.buf);

        let mut out = [0u8; 64];
        for (i, word) in self.h.iter().enumerate() {
            out[i * 8..i * 8 + 8].copy_from_slice(&word.to_be_bytes());
        }
        out
    }
}

/// Computes the 64-byte FIPS 180-4 SHA-512 digest of `data`.
pub fn sha512(data: &[u8]) -> [u8; 64] {
    let mut s = Sha512State::new();
    s.update(data);
    s.finalize()
}

// ============================================================================
// Constant-time helpers & Hex
// ============================================================================

fn ct_eq(a: &[u8], b: &[u8]) -> bool {
    if a.len() != b.len() {
        return false;
    }
    let mut diff = 0u8;
    for (&x, &y) in a.iter().zip(b.iter()) {
        diff |= x ^ y;
    }
    diff == 0
}

fn to_hex(bytes: &[u8]) -> String {
    const HEX: &[u8; 16] = b"0123456789abcdef";
    let mut out = String::with_capacity(bytes.len() * 2);
    for &b in bytes {
        out.push(HEX[(b >> 4) as usize] as char);
        out.push(HEX[(b & 0x0f) as usize] as char);
    }
    out
}

fn from_hex(s: &str) -> Result<Vec<u8>, CryptoError> {
    if !s.len().is_multiple_of(2) {
        return Err(CryptoError::new("hex string must have even length"));
    }
    let raw = s.as_bytes();
    let mut out = Vec::with_capacity(raw.len() / 2);
    for i in (0..raw.len()).step_by(2) {
        let hi = hex_nibble(raw[i])?;
        let lo = hex_nibble(raw[i + 1])?;
        out.push((hi << 4) | lo);
    }
    Ok(out)
}

fn hex_nibble(b: u8) -> Result<u8, CryptoError> {
    match b {
        b'0'..=b'9' => Ok(b - b'0'),
        b'a'..=b'f' => Ok(b - b'a' + 10),
        b'A'..=b'F' => Ok(b - b'A' + 10),
        _ => Err(CryptoError::new(format!("invalid hex char '{}'", b as char))),
    }
}

// ============================================================================
// RFC 8032 Ed25519 (TweetNaCl-style 16x i64 limbs mod 2^255 - 19)
// ============================================================================

type Fe = [i64; 16];

const FE_ZERO: Fe = [0; 16];
const FE_ONE: Fe = [1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
const ED_D: Fe = [
    30883, 4953, 19914, 30187, 55467, 16705, 2637, 112, 59544, 30585, 16505, 36039, 65139, 11119,
    27886, 20995,
];
const ED_D2: Fe = [
    61785, 9906, 39828, 60374, 45398, 33411, 5274, 224, 53552, 61171, 33010, 6542, 64743, 22239,
    55772, 9222,
];
const ED_SQRTM1: Fe = [
    41136, 18958, 6951, 50414, 58488, 44335, 6150, 12099, 55207, 15867, 153, 11085, 57099, 20417,
    9344, 11139,
];
const ED_BX: Fe = [
    54554, 36645, 11616, 51542, 42930, 38181, 51040, 26924, 56412, 64982, 57905, 49316, 21502,
    52590, 14035, 8553,
];
const ED_BY: Fe = [
    26200, 26214, 26214, 26214, 26214, 26214, 26214, 26214, 26214, 26214, 26214, 26214, 26214,
    26214, 26214, 26214,
];
const ED_L: [i64; 32] = [
    237, 211, 245, 92, 26, 99, 18, 88, 214, 156, 247, 162, 222, 249, 222, 20, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 16,
];

fn fe_add(a: &Fe, b: &Fe) -> Fe {
    let mut o = [0i64; 16];
    for i in 0..16 {
        o[i] = a[i] + b[i];
    }
    o
}

fn fe_sub(a: &Fe, b: &Fe) -> Fe {
    let mut o = [0i64; 16];
    for i in 0..16 {
        o[i] = a[i] - b[i];
    }
    o
}

fn fe_car(o: &mut Fe) {
    for i in 0..16 {
        o[i] += 65536;
        let c = o[i] >> 16;
        if i < 15 {
            o[i + 1] += c - 1;
        } else {
            o[0] += 38 * (c - 1);
        }
        o[i] -= c << 16;
    }
}

fn fe_mul(a: &Fe, b: &Fe) -> Fe {
    let mut t = [0i64; 31];
    for i in 0..16 {
        for j in 0..16 {
            t[i + j] += a[i] * b[j];
        }
    }
    for i in 0..15 {
        t[i] += 38 * t[i + 16];
    }
    let mut o = [0i64; 16];
    o.copy_from_slice(&t[..16]);
    fe_car(&mut o);
    fe_car(&mut o);
    o
}

fn fe_sq(a: &Fe) -> Fe {
    let mut t = [0i64; 31];
    for i in 0..16 {
        let ai = a[i];
        t[i * 2] += ai * ai;
        let ai2 = ai * 2;
        for j in (i + 1)..16 {
            t[i + j] += ai2 * a[j];
        }
    }
    for i in 0..15 {
        t[i] += 38 * t[i + 16];
    }
    let mut o = [0i64; 16];
    o.copy_from_slice(&t[..16]);
    fe_car(&mut o);
    fe_car(&mut o);
    o
}

#[inline]
fn fe_sqn(a: &Fe, n: usize) -> Fe {
    let mut c = fe_sq(a);
    for _ in 1..n {
        c = fe_sq(&c);
    }
    c
}

fn fe_cswap(p: &mut Fe, q: &mut Fe, b: u8) {
    let mask = -(i64::from(b & 1));
    for i in 0..16 {
        let t = mask & (p[i] ^ q[i]);
        p[i] ^= t;
        q[i] ^= t;
    }
}

fn fe_from_bytes(s: &[u8; 32]) -> Fe {
    let mut o = [0i64; 16];
    for i in 0..16 {
        o[i] = i64::from(s[2 * i]) + (i64::from(s[2 * i + 1]) << 8);
    }
    o[15] &= 0x7fff;
    o
}

fn fe_to_bytes(n: &Fe) -> [u8; 32] {
    let mut t = *n;
    let mut m = [0i64; 16];
    fe_car(&mut t);
    fe_car(&mut t);
    fe_car(&mut t);
    for _ in 0..2 {
        m[0] = t[0] - 0xffed;
        for i in 1..15 {
            m[i] = t[i] - 0xffff - ((m[i - 1] >> 16) & 1);
            m[i - 1] &= 0xffff;
        }
        m[15] = t[15] - 0x7fff - ((m[14] >> 16) & 1);
        let b = ((m[15] >> 16) & 1) as u8;
        m[14] &= 0xffff;
        fe_cswap(&mut t, &mut m, 1 - b);
    }
    let mut o = [0u8; 32];
    for i in 0..16 {
        o[2 * i] = (t[i] & 0xff) as u8;
        o[2 * i + 1] = ((t[i] >> 8) & 0xff) as u8;
    }
    o
}

fn fe_chain_250(z1: &Fe) -> (Fe, Fe) {
    let z2 = fe_sq(z1);
    let t0 = fe_sqn(&z2, 2);
    let z9 = fe_mul(&t0, z1);
    let z11 = fe_mul(&z9, &z2);
    let t1 = fe_sq(&z11);
    let z_2_5_0 = fe_mul(&t1, &z9);
    let z_2_10_0 = fe_mul(&fe_sqn(&z_2_5_0, 5), &z_2_5_0);
    let z_2_20_0 = fe_mul(&fe_sqn(&z_2_10_0, 10), &z_2_10_0);
    let z_2_40_0 = fe_mul(&fe_sqn(&z_2_20_0, 20), &z_2_20_0);
    let z_2_50_0 = fe_mul(&fe_sqn(&z_2_40_0, 10), &z_2_10_0);
    let z_2_100_0 = fe_mul(&fe_sqn(&z_2_50_0, 50), &z_2_50_0);
    let z_2_200_0 = fe_mul(&fe_sqn(&z_2_100_0, 100), &z_2_100_0);
    let z_2_250_0 = fe_mul(&fe_sqn(&z_2_200_0, 50), &z_2_50_0);
    (z11, z_2_250_0)
}

fn fe_inv(i: &Fe) -> Fe {
    let (z11, z250) = fe_chain_250(i);
    fe_mul(&fe_sqn(&z250, 5), &z11)
}

fn fe_pow2523(i: &Fe) -> Fe {
    let (_, z250) = fe_chain_250(i);
    fe_mul(&fe_sqn(&z250, 2), i)
}

fn fe_is_zero(a: &Fe) -> bool {
    ct_eq(&fe_to_bytes(a), &[0u8; 32])
}

fn fe_parity(a: &Fe) -> u8 {
    fe_to_bytes(a)[0] & 1
}

#[derive(Clone, Copy)]
struct EdPoint {
    x: Fe,
    y: Fe,
    z: Fe,
    t: Fe,
}

impl EdPoint {
    fn neutral() -> Self {
        Self {
            x: FE_ZERO,
            y: FE_ONE,
            z: FE_ONE,
            t: FE_ZERO,
        }
    }

    fn base() -> Self {
        Self {
            x: ED_BX,
            y: ED_BY,
            z: FE_ONE,
            t: fe_mul(&ED_BX, &ED_BY),
        }
    }

    fn base_table() -> &'static [Self; 16] {
        static TAB: OnceLock<[EdPoint; 16]> = OnceLock::new();
        TAB.get_or_init(|| Self::build_tab16(&Self::base()))
    }

    fn build_tab16(q: &Self) -> [Self; 16] {
        let mut tab = [Self::neutral(); 16];
        let mut acc = *q;
        for entry in tab.iter_mut().skip(1) {
            *entry = acc;
            acc = acc.add(q);
        }
        tab
    }

    fn select_tab16(tab: &[Self; 16], nib: u8) -> Self {
        let mut sel = [0i64; 64];
        for (idx, pt) in tab.iter().enumerate() {
            let eq = ((idx as i64 ^ i64::from(nib)) - 1) >> 63;
            for i in 0..16 {
                sel[i] ^= pt.x[i] & eq;
                sel[16 + i] ^= pt.y[i] & eq;
                sel[32 + i] ^= pt.z[i] & eq;
                sel[48 + i] ^= pt.t[i] & eq;
            }
        }
        Self {
            x: sel[0..16].try_into().unwrap(),
            y: sel[16..32].try_into().unwrap(),
            z: sel[32..48].try_into().unwrap(),
            t: sel[48..64].try_into().unwrap(),
        }
    }

    fn negate(&self) -> Self {
        Self {
            x: fe_sub(&FE_ZERO, &self.x),
            y: self.y,
            z: self.z,
            t: fe_sub(&FE_ZERO, &self.t),
        }
    }

    fn double(&self) -> Self {
        let a = fe_sq(&self.x);
        let b = fe_sq(&self.y);
        let c = fe_sq(&self.z);
        let c = fe_add(&c, &c);
        let e = fe_sub(&fe_sub(&fe_sq(&fe_add(&self.x, &self.y)), &a), &b);
        let g = fe_sub(&b, &a);
        let f = fe_sub(&c, &g);
        let h = fe_add(&a, &b);
        Self {
            x: fe_mul(&e, &f),
            y: fe_mul(&g, &h),
            t: fe_mul(&e, &h),
            z: fe_mul(&f, &g),
        }
    }

    fn add(&self, q: &Self) -> Self {
        let a = fe_mul(&fe_sub(&self.y, &self.x), &fe_sub(&q.y, &q.x));
        let b = fe_mul(&fe_add(&self.x, &self.y), &fe_add(&q.x, &q.y));
        let c = fe_mul(&fe_mul(&self.t, &q.t), &ED_D2);
        let d = fe_mul(&self.z, &q.z);
        let d = fe_add(&d, &d);
        let e = fe_sub(&b, &a);
        let f = fe_sub(&d, &c);
        let g = fe_add(&d, &c);
        let h = fe_add(&b, &a);
        Self {
            x: fe_mul(&e, &f),
            y: fe_mul(&h, &g),
            t: fe_mul(&e, &h),
            z: fe_mul(&f, &g),
        }
    }

    fn scalarmult_tab16(tab: &[Self; 16], s: &[u8; 32]) -> Self {
        let mut p = Self::neutral();
        let mut first = true;
        for &byte in s.iter().rev() {
            for shift in [4u8, 0u8] {
                let nib = (byte >> shift) & 0x0f;
                let chosen = Self::select_tab16(tab, nib);
                if first {
                    p = chosen;
                    first = false;
                } else {
                    p = p.double().double().double().double().add(&chosen);
                }
            }
        }
        p
    }

    fn scalarmult_base(s: &[u8; 32]) -> Self {
        Self::scalarmult_tab16(Self::base_table(), s)
    }

    fn eq_projective(&self, other: &Self) -> bool {
        fe_is_zero(&fe_sub(&fe_mul(&self.x, &other.z), &fe_mul(&other.x, &self.z)))
            && fe_is_zero(&fe_sub(&fe_mul(&self.y, &other.z), &fe_mul(&other.y, &self.z)))
    }

    fn pack(&self) -> [u8; 32] {
        let zi = fe_inv(&self.z);
        let tx = fe_mul(&self.x, &zi);
        let ty = fe_mul(&self.y, &zi);
        let mut out = fe_to_bytes(&ty);
        out[31] = (out[31] & 0x7f) | (fe_parity(&tx) << 7);
        out
    }

    fn unpack(s: &[u8; 32]) -> Option<Self> {
        let sign = (s[31] >> 7) & 1;
        let ry = fe_from_bytes(s);
        let mut orig = *s;
        orig[31] &= 0x7f;
        if !ct_eq(&fe_to_bytes(&ry), &orig) {
            return None;
        }
        let y2 = fe_sq(&ry);
        let den = fe_add(&fe_mul(&y2, &ED_D), &FE_ONE);
        let num = fe_sub(&y2, &FE_ONE);
        let v3 = fe_mul(&fe_sq(&den), &den);
        let v7 = fe_mul(&fe_sq(&v3), &den);
        let mut rx = fe_mul(&fe_mul(&num, &v3), &fe_pow2523(&fe_mul(&num, &v7)));
        let chk = fe_mul(&fe_sq(&rx), &den);
        if !fe_is_zero(&fe_sub(&chk, &num)) {
            if !fe_is_zero(&fe_add(&chk, &num)) {
                return None;
            }
            rx = fe_mul(&rx, &ED_SQRTM1);
        }
        if fe_is_zero(&rx) && sign == 1 {
            return None;
        }
        if fe_parity(&rx) != sign {
            rx = fe_sub(&FE_ZERO, &rx);
        }
        Some(Self {
            x: rx,
            y: ry,
            z: FE_ONE,
            t: fe_mul(&rx, &ry),
        })
    }
}

fn scalar_is_canonical(s: &[u8; 32]) -> bool {
    for i in (0..32).rev() {
        let sb = i64::from(s[i]);
        if sb < ED_L[i] {
            return true;
        }
        if sb > ED_L[i] {
            return false;
        }
    }
    false
}

fn mod_l(x: &mut [i64; 64]) -> [u8; 32] {
    for i in (32..64).rev() {
        let mut carry = 0i64;
        for j in (i - 32)..(i - 12) {
            x[j] += carry - 16 * x[i] * ED_L[j - (i - 32)];
            carry = (x[j] + 128) >> 8;
            x[j] -= carry << 8;
        }
        x[i - 12] += carry;
        x[i] = 0;
    }
    let mut carry = 0i64;
    for j in 0..32 {
        x[j] += carry - (x[31] >> 4) * ED_L[j];
        carry = x[j] >> 8;
        x[j] &= 0xff;
    }
    for j in 0..32 {
        x[j] -= carry * ED_L[j];
    }
    let mut out = [0u8; 32];
    for i in 0..32 {
        x[i + 1] += x[i] >> 8;
        out[i] = (x[i] & 0xff) as u8;
    }
    let mut x2 = [0i64; 64];
    for i in 0..32 {
        x2[i] = i64::from(out[i]);
    }
    let mut c2 = 0i64;
    for j in 0..32 {
        x2[j] += c2 - (x2[31] >> 4) * ED_L[j];
        c2 = x2[j] >> 8;
        x2[j] &= 0xff;
    }
    for j in 0..32 {
        x2[j] -= c2 * ED_L[j];
    }
    for i in 0..32 {
        x2[i + 1] += x2[i] >> 8;
        out[i] = (x2[i] & 0xff) as u8;
    }
    out
}

fn mod_l_bytes(b: &[u8; 64]) -> [u8; 32] {
    let mut x = [0i64; 64];
    for i in 0..64 {
        x[i] = i64::from(b[i]);
    }
    mod_l(&mut x)
}

fn expand_seed(seed: &[u8; 32]) -> [u8; 64] {
    let mut d = sha512(seed);
    d[0] &= 248;
    d[31] = (d[31] & 127) | 64;
    d
}

/// Ed25519 signature (64 bytes).
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct Ed25519Signature([u8; 64]);

impl Ed25519Signature {
    /// Creates a signature from raw 64 bytes.
    pub const fn from_bytes(bytes: [u8; 64]) -> Self {
        Self(bytes)
    }

    /// Returns the raw 64-byte signature.
    pub const fn as_bytes(&self) -> &[u8; 64] {
        &self.0
    }

    /// Encodes the signature as `"ed25519:<128-hex>"`.
    pub fn to_prefixed_hex(&self) -> String {
        format!("ed25519:{}", to_hex(&self.0))
    }

    /// Parses a signature from `"ed25519:<128-hex>"`.
    pub fn from_prefixed_hex(s: &str) -> Result<Self, CryptoError> {
        let hex = s
            .strip_prefix("ed25519:")
            .ok_or_else(|| CryptoError::new("expected 'ed25519:' signature prefix"))?;
        let bytes = from_hex(hex)?;
        if bytes.len() != 64 {
            return Err(CryptoError::new("Ed25519 signature must be 64 bytes"));
        }
        let mut arr = [0u8; 64];
        arr.copy_from_slice(&bytes);
        Ok(Self(arr))
    }
}

/// Ed25519 public verifying key (32 bytes).
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct Ed25519VerifyingKey([u8; 32]);

impl Ed25519VerifyingKey {
    /// Creates a verifying key from raw 32 bytes.
    pub const fn from_bytes(bytes: [u8; 32]) -> Self {
        Self(bytes)
    }

    /// Returns the raw 32-byte public key.
    pub const fn as_bytes(&self) -> &[u8; 32] {
        &self.0
    }

    /// Returns the canonical key identifier (`sha256:<64-hex>` of raw public key bytes).
    pub fn key_id(&self) -> String {
        ContentHash::from_bytes(Sha256::digest(&self.0)).to_string()
    }

    /// Strictly verifies an Ed25519 signature per RFC 8032.
    pub fn verify(&self, msg: &[u8], sig: &Ed25519Signature) -> Result<(), CryptoError> {
        let s_bytes: [u8; 32] = sig.0[32..64].try_into().unwrap();
        if !scalar_is_canonical(&s_bytes) {
            return Err(CryptoError::new("non-canonical Ed25519 signature scalar"));
        }
        let r_bytes: [u8; 32] = sig.0[0..32].try_into().unwrap();
        let a_pt = EdPoint::unpack(&self.0)
            .ok_or_else(|| CryptoError::new("invalid Ed25519 public key encoding"))?;
        let r_pt = EdPoint::unpack(&r_bytes)
            .ok_or_else(|| CryptoError::new("invalid Ed25519 signature R point"))?;

        let mut kh = Sha512State::new();
        kh.update(&r_bytes);
        kh.update(&self.0);
        kh.update(msg);
        let k = mod_l_bytes(&kh.finalize());

        // Shamir 4-bit double-scalar multiplication: acc = s*B - k*A, verified projectively against R.
        let btab = EdPoint::base_table();
        let neg_atab = EdPoint::build_tab16(&a_pt.negate());
        let mut acc = EdPoint::neutral();
        let mut first = true;
        for bi in (0..32).rev() {
            for shift in [4u8, 0u8] {
                if !first {
                    acc = acc.double().double().double().double();
                }
                first = false;
                let sn = ((s_bytes[bi] >> shift) & 0x0f) as usize;
                let kn = ((k[bi] >> shift) & 0x0f) as usize;
                if sn != 0 {
                    acc = acc.add(&btab[sn]);
                }
                if kn != 0 {
                    acc = acc.add(&neg_atab[kn]);
                }
            }
        }
        if acc.eq_projective(&r_pt) {
            Ok(())
        } else {
            Err(CryptoError::new("Ed25519 signature verification failed"))
        }
    }

    /// Encodes the public key as RFC 8410 SPKI PEM (`BEGIN PUBLIC KEY`).
    pub fn to_spki_pem(&self) -> String {
        let alg = der_seq(&der_oid(&[43, 101, 112]));
        let mut inner = Vec::with_capacity(44);
        inner.extend_from_slice(&alg);
        inner.extend_from_slice(&der_bit_string(&self.0));
        pem_encode("PUBLIC KEY", &der_seq(&inner))
    }

    /// Decodes an Ed25519 public key from RFC 8410 SPKI PEM.
    pub fn from_spki_pem(pem: &str) -> Result<Self, CryptoError> {
        let der = pem_decode_first(pem, "PUBLIC KEY")?;
        let (seq_tag, seq_val, _) = der_read_tlv(&der, 0)?;
        if seq_tag != 0x30 {
            return Err(CryptoError::new("expected SPKI SEQUENCE"));
        }
        let (alg_tag, alg_val, rest) = der_read_tlv(seq_val, 0)?;
        if alg_tag != 0x30 {
            return Err(CryptoError::new("expected SPKI AlgorithmIdentifier"));
        }
        let (oid_tag, oid_val, _) = der_read_tlv(alg_val, 0)?;
        if oid_tag != 0x06 || oid_val != [43, 101, 112] {
            return Err(CryptoError::new("SPKI key is not Ed25519 (1.3.101.112)"));
        }
        let (bit_tag, bit_val, _) = der_read_tlv(rest, 0)?;
        if bit_tag != 0x03 || bit_val.len() != 33 || bit_val[0] != 0 {
            return Err(CryptoError::new("invalid Ed25519 SPKI BIT STRING"));
        }
        let mut out = [0u8; 32];
        out.copy_from_slice(&bit_val[1..33]);
        Ok(Self(out))
    }

    /// Loads an Ed25519 verifying key from either a `PUBLIC KEY` PEM or an X.509 `CERTIFICATE` PEM.
    pub fn from_pem_key_or_cert(pem: &str) -> Result<Self, CryptoError> {
        if pem.contains("-----BEGIN CERTIFICATE-----") {
            let cert = parse_x509_pem(pem)?;
            Ok(cert.public_key)
        } else {
            Self::from_spki_pem(pem)
        }
    }
}

/// Ed25519 private signing key (32-byte seed).
#[derive(Clone)]
pub struct Ed25519SigningKey([u8; 32]);

impl fmt::Debug for Ed25519SigningKey {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("Ed25519SigningKey([REDACTED])")
    }
}

impl Ed25519SigningKey {
    /// Generates a new Ed25519 signing key using OS entropy (`/dev/urandom`).
    pub fn generate() -> Result<Self, CryptoError> {
        let mut f = File::open("/dev/urandom")
            .map_err(|e| CryptoError::new(format!("failed to open /dev/urandom: {e}")))?;
        let mut seed = [0u8; 32];
        f.read_exact(&mut seed)
            .map_err(|e| CryptoError::new(format!("failed to read OS entropy: {e}")))?;
        Ok(Self(seed))
    }

    /// Creates a signing key from a 32-byte seed.
    pub const fn from_seed(seed: [u8; 32]) -> Self {
        Self(seed)
    }

    /// Derives the corresponding public verifying key.
    pub fn verifying_key(&self) -> Ed25519VerifyingKey {
        let d = expand_seed(&self.0);
        let a: [u8; 32] = d[0..32].try_into().unwrap();
        Ed25519VerifyingKey(EdPoint::scalarmult_base(&a).pack())
    }

    /// Signs `msg` deterministically per RFC 8032.
    pub fn sign(&self, msg: &[u8]) -> Ed25519Signature {
        let d = expand_seed(&self.0);
        let a: [u8; 32] = d[0..32].try_into().unwrap();
        let pub_bytes = EdPoint::scalarmult_base(&a).pack();

        let mut rh = Sha512State::new();
        rh.update(&d[32..64]);
        rh.update(msg);
        let r = mod_l_bytes(&rh.finalize());
        let r_enc = EdPoint::scalarmult_base(&r).pack();

        let mut kh = Sha512State::new();
        kh.update(&r_enc);
        kh.update(&pub_bytes);
        kh.update(msg);
        let k = mod_l_bytes(&kh.finalize());

        let mut x = [0i64; 64];
        for i in 0..32 {
            x[i] = i64::from(r[i]);
        }
        for i in 0..32 {
            for j in 0..32 {
                x[i + j] += i64::from(k[i]) * i64::from(a[j]);
            }
        }
        let s = mod_l(&mut x);
        let mut sig = [0u8; 64];
        sig[0..32].copy_from_slice(&r_enc);
        sig[32..64].copy_from_slice(&s);
        Ed25519Signature(sig)
    }

    /// Encodes the signing key as RFC 8410 PKCS#8 PEM (`BEGIN PRIVATE KEY`).
    pub fn to_pkcs8_pem(&self) -> String {
        let alg = der_seq(&der_oid(&[43, 101, 112]));
        let inner_key = der_octet_string(&self.0);
        let mut seq_in = Vec::with_capacity(50);
        seq_in.extend_from_slice(&der_int_u64(0));
        seq_in.extend_from_slice(&alg);
        seq_in.extend_from_slice(&der_octet_string(&inner_key));
        pem_encode("PRIVATE KEY", &der_seq(&seq_in))
    }

    /// Decodes an Ed25519 signing key from RFC 8410 PKCS#8 PEM.
    pub fn from_pkcs8_pem(pem: &str) -> Result<Self, CryptoError> {
        let der = pem_decode_first(pem, "PRIVATE KEY")?;
        let (seq_tag, seq_val, _) = der_read_tlv(&der, 0)?;
        if seq_tag != 0x30 {
            return Err(CryptoError::new("expected PKCS#8 SEQUENCE"));
        }
        let (ver_tag, _, rest) = der_read_tlv(seq_val, 0)?;
        if ver_tag != 0x02 {
            return Err(CryptoError::new("expected PKCS#8 version INTEGER"));
        }
        let (alg_tag, alg_val, rest) = der_read_tlv(rest, 0)?;
        if alg_tag != 0x30 {
            return Err(CryptoError::new("expected PKCS#8 AlgorithmIdentifier"));
        }
        let (oid_tag, oid_val, _) = der_read_tlv(alg_val, 0)?;
        if oid_tag != 0x06 || oid_val != [43, 101, 112] {
            return Err(CryptoError::new("PKCS#8 key is not Ed25519 (1.3.101.112)"));
        }
        let (pk_tag, pk_val, _) = der_read_tlv(rest, 0)?;
        if pk_tag != 0x04 {
            return Err(CryptoError::new("expected PKCS#8 privateKey OCTET STRING"));
        }
        let (in_tag, in_val, _) = der_read_tlv(pk_val, 0)?;
        if in_tag != 0x04 || in_val.len() != 32 {
            return Err(CryptoError::new("expected 32-byte Ed25519 seed OCTET STRING"));
        }
        let mut seed = [0u8; 32];
        seed.copy_from_slice(in_val);
        Ok(Self(seed))
    }
}

// ============================================================================
// RFC 7468 PEM & ASN.1 DER
// ============================================================================

const B64_ALPHA: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

fn b64_encode(data: &[u8]) -> String {
    let mut out = String::with_capacity(data.len().div_ceil(3) * 4);
    for chunk in data.chunks(3) {
        let b0 = u32::from(chunk[0]);
        let b1 = if chunk.len() > 1 { u32::from(chunk[1]) } else { 0 };
        let b2 = if chunk.len() > 2 { u32::from(chunk[2]) } else { 0 };
        let triple = (b0 << 16) | (b1 << 8) | b2;
        out.push(B64_ALPHA[((triple >> 18) & 63) as usize] as char);
        out.push(B64_ALPHA[((triple >> 12) & 63) as usize] as char);
        out.push(if chunk.len() > 1 {
            B64_ALPHA[((triple >> 6) & 63) as usize] as char
        } else {
            '='
        });
        out.push(if chunk.len() > 2 {
            B64_ALPHA[(triple & 63) as usize] as char
        } else {
            '='
        });
    }
    out
}

fn b64_val(b: u8) -> Option<i8> {
    match b {
        b'A'..=b'Z' => Some((b - b'A') as i8),
        b'a'..=b'z' => Some((b - b'a' + 26) as i8),
        b'0'..=b'9' => Some((b - b'0' + 52) as i8),
        b'+' => Some(62),
        b'/' => Some(63),
        b'=' => Some(-2),
        _ => None,
    }
}

fn b64_decode(s: &str) -> Result<Vec<u8>, CryptoError> {
    let mut q = [0i8; 4];
    let mut qn = 0usize;
    let mut out = Vec::new();
    let mut done_pad = false;
    for b in s.bytes() {
        if matches!(b, b'\n' | b'\r' | b' ' | b'\t') {
            continue;
        }
        if done_pad {
            return Err(CryptoError::new("unexpected trailing base64 data"));
        }
        let v = b64_val(b).ok_or_else(|| CryptoError::new("invalid base64 character"))?;
        q[qn] = v;
        qn += 1;
        if qn == 4 {
            if q[0] < 0 || q[1] < 0 {
                return Err(CryptoError::new("invalid base64 padding"));
            }
            out.push((((q[0] as u8) << 2) | ((q[1] as u8) >> 4)) & 0xff);
            if q[2] == -2 {
                if q[3] != -2 {
                    return Err(CryptoError::new("invalid base64 padding"));
                }
                done_pad = true;
            } else {
                out.push((((q[1] as u8 & 0x0f) << 4) | ((q[2] as u8) >> 2)) & 0xff);
                if q[3] == -2 {
                    done_pad = true;
                } else {
                    out.push((((q[2] as u8 & 0x03) << 6) | (q[3] as u8)) & 0xff);
                }
            }
            qn = 0;
        }
    }
    if qn != 0 {
        return Err(CryptoError::new("truncated base64 block"));
    }
    Ok(out)
}

fn pem_encode(label: &str, der: &[u8]) -> String {
    let b64 = b64_encode(der);
    let mut out = format!("-----BEGIN {label}-----\n");
    for chunk in b64.as_bytes().chunks(64) {
        out.push_str(std::str::from_utf8(chunk).expect("ascii b64"));
        out.push('\n');
    }
    out.push_str(&format!("-----END {label}-----\n"));
    out
}

fn pem_decode_first(pem: &str, label: &str) -> Result<Vec<u8>, CryptoError> {
    let start_marker = format!("-----BEGIN {label}-----");
    let end_marker = format!("-----END {label}-----");
    let s = pem
        .find(&start_marker)
        .ok_or_else(|| CryptoError::new(format!("missing PEM header '{start_marker}'")))?;
    let body_start = s + start_marker.len();
    let e = pem[body_start..]
        .find(&end_marker)
        .ok_or_else(|| CryptoError::new(format!("missing PEM footer '{end_marker}'")))?;
    b64_decode(&pem[body_start..body_start + e])
}

fn der_len(n: usize, out: &mut Vec<u8>) {
    if n < 128 {
        out.push(n as u8);
    } else if n < 256 {
        out.push(0x81);
        out.push(n as u8);
    } else if n < 65536 {
        out.push(0x82);
        out.push((n >> 8) as u8);
        out.push(n as u8);
    } else {
        out.push(0x83);
        out.push((n >> 16) as u8);
        out.push((n >> 8) as u8);
        out.push(n as u8);
    }
}

fn der_tlv(tag: u8, val: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(val.len() + 5);
    out.push(tag);
    der_len(val.len(), &mut out);
    out.extend_from_slice(val);
    out
}

fn der_seq(inner: &[u8]) -> Vec<u8> {
    der_tlv(0x30, inner)
}
fn der_set(inner: &[u8]) -> Vec<u8> {
    der_tlv(0x31, inner)
}
fn der_oid(val: &[u8]) -> Vec<u8> {
    der_tlv(0x06, val)
}
fn der_octet_string(val: &[u8]) -> Vec<u8> {
    der_tlv(0x04, val)
}
fn der_utf8(s: &str) -> Vec<u8> {
    der_tlv(0x0c, s.as_bytes())
}

fn der_bit_string(val: &[u8]) -> Vec<u8> {
    let mut inner = Vec::with_capacity(val.len() + 1);
    inner.push(0);
    inner.extend_from_slice(val);
    der_tlv(0x03, &inner)
}

fn der_int_u64(v: u64) -> Vec<u8> {
    let bytes = v.to_be_bytes();
    let mut i = 0;
    while i + 1 < bytes.len() && bytes[i] == 0 {
        i += 1;
    }
    let slice = &bytes[i..];
    if slice[0] & 0x80 != 0 {
        let mut padded = Vec::with_capacity(slice.len() + 1);
        padded.push(0);
        padded.extend_from_slice(slice);
        der_tlv(0x02, &padded)
    } else {
        der_tlv(0x02, slice)
    }
}

fn unix_to_civil(ts: u64) -> (i64, u32, u32, u32, u32, u32) {
    let days = (ts / 86_400) as i64;
    let sod = (ts % 86_400) as u32;
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = (z - era * 146_097) as u64;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365;
    let y = yoe as i64 + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = (doy - (153 * mp + 2) / 5 + 1) as u32;
    let m = if mp < 10 { mp + 3 } else { mp - 9 } as u32;
    let yr = if m <= 2 { y + 1 } else { y };
    (yr, m, d, sod / 3600, (sod % 3600) / 60, sod % 60)
}

fn der_time(unix_secs: u64) -> Vec<u8> {
    let (yr, mo, da, hh, mi, se) = unix_to_civil(unix_secs);
    if (1950..=2049).contains(&yr) {
        let s = format!("{:02}{mo:02}{da:02}{hh:02}{mi:02}{se:02}Z", yr % 100);
        der_tlv(0x17, s.as_bytes())
    } else {
        let s = format!("{yr:04}{mo:02}{da:02}{hh:02}{mi:02}{se:02}Z");
        der_tlv(0x18, s.as_bytes())
    }
}

fn der_read_tlv(buf: &[u8], off: usize) -> Result<(u8, &[u8], &[u8]), CryptoError> {
    if off + 2 > buf.len() {
        return Err(CryptoError::new("truncated DER TLV"));
    }
    let tag = buf[off];
    let l0 = buf[off + 1];
    let (vlen, hdr) = if l0 < 128 {
        (l0 as usize, 2usize)
    } else if l0 == 0x80 {
        return Err(CryptoError::new("indefinite DER length forbidden"));
    } else {
        let nb = (l0 & 0x7f) as usize;
        if nb > 4 || off + 2 + nb > buf.len() {
            return Err(CryptoError::new("invalid DER length header"));
        }
        if buf[off + 2] == 0 {
            return Err(CryptoError::new("non-minimal DER length"));
        }
        let mut v = 0usize;
        for i in 0..nb {
            v = (v << 8) | buf[off + 2 + i] as usize;
        }
        if v < 128 {
            return Err(CryptoError::new("non-minimal long DER length"));
        }
        (v, 2 + nb)
    };
    let vs = off + hdr;
    let ve = vs
        .checked_add(vlen)
        .ok_or_else(|| CryptoError::new("DER length overflow"))?;
    if ve > buf.len() {
        return Err(CryptoError::new("truncated DER value"));
    }
    Ok((tag, &buf[vs..ve], &buf[ve..]))
}

// ============================================================================
// X.509 v3 Ed25519 Certificate
// ============================================================================

/// Parsed X.509 v3 Ed25519 certificate.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct X509Certificate {
    /// Subject Common Name (`CN`).
    pub subject_cn: String,
    /// Issuer Common Name (`CN`).
    pub issuer_cn: String,
    /// Subject Ed25519 verifying key.
    pub public_key: Ed25519VerifyingKey,
    /// SHA-256 fingerprint of the DER-encoded certificate.
    pub fingerprint_sha256: ContentHash,
    /// Raw `tbsCertificate` DER bytes.
    pub tbs_der: Vec<u8>,
    /// Signature bytes over `tbs_der`.
    pub signature: Ed25519Signature,
}

impl X509Certificate {
    /// Verifies that this certificate is validly self-signed by its own public key.
    pub fn verify_self_signed(&self) -> Result<(), CryptoError> {
        self.public_key.verify(&self.tbs_der, &self.signature)
    }
}

fn der_name(cn: &str, org: &str) -> Vec<u8> {
    let mut inner = Vec::new();
    if !org.is_empty() {
        let mut atv = der_oid(&[85, 4, 10]);
        atv.extend_from_slice(&der_utf8(org));
        inner.extend_from_slice(&der_set(&der_seq(&atv)));
    }
    if !cn.is_empty() {
        let mut atv = der_oid(&[85, 4, 3]);
        atv.extend_from_slice(&der_utf8(cn));
        inner.extend_from_slice(&der_set(&der_seq(&atv)));
    }
    der_seq(&inner)
}

/// Generates a self-signed RFC 8410 Ed25519 X.509 v3 certificate in PEM format.
pub fn generate_self_signed_cert(
    key: &Ed25519SigningKey,
    cn: &str,
    org: &str,
    not_before: u64,
    not_after: u64,
) -> String {
    let pub_key = key.verifying_key();
    let alg = der_seq(&der_oid(&[43, 101, 112]));
    let mut spki_in = alg.clone();
    spki_in.extend_from_slice(&der_bit_string(pub_key.as_bytes()));
    let spki = der_seq(&spki_in);

    let name = der_name(cn, org);
    let mut validity = der_time(not_before);
    validity.extend_from_slice(&der_time(not_after));

    let mut exts = Vec::new();
    let bc_val = der_seq(&[0x01, 0x01, 0xff]);
    let mut bc = der_oid(&[85, 29, 19]);
    bc.extend_from_slice(&[0x01, 0x01, 0xff]);
    bc.extend_from_slice(&der_octet_string(&bc_val));
    exts.extend_from_slice(&der_seq(&bc));

    let mut tbs_in = der_tlv(0xa0, &der_int_u64(2));
    tbs_in.extend_from_slice(&der_int_u64(1));
    tbs_in.extend_from_slice(&alg);
    tbs_in.extend_from_slice(&name);
    tbs_in.extend_from_slice(&der_seq(&validity));
    tbs_in.extend_from_slice(&name);
    tbs_in.extend_from_slice(&spki);
    tbs_in.extend_from_slice(&der_tlv(0xa3, &der_seq(&exts)));

    let tbs = der_seq(&tbs_in);
    let sig = key.sign(&tbs);

    let mut cert_in = tbs;
    cert_in.extend_from_slice(&alg);
    cert_in.extend_from_slice(&der_bit_string(sig.as_bytes()));
    pem_encode("CERTIFICATE", &der_seq(&cert_in))
}

fn parse_dn_cn(dn_val: &[u8]) -> String {
    let mut cn = String::new();
    let mut rem = dn_val;
    while !rem.is_empty() {
        let Ok((set_tag, set_val, next)) = der_read_tlv(rem, 0) else {
            break;
        };
        if set_tag != 0x31 {
            break;
        }
        let mut rrem = set_val;
        while !rrem.is_empty() {
            let Ok((atv_tag, atv_val, rnext)) = der_read_tlv(rrem, 0) else {
                break;
            };
            if atv_tag == 0x30
                && let Ok((ot, ov, vr)) = der_read_tlv(atv_val, 0)
                && ot == 0x06
                && ov == [85, 4, 3]
                && let Ok((_, vv, _)) = der_read_tlv(vr, 0)
            {
                cn = String::from_utf8_lossy(vv).to_string();
            }
            rrem = rnext;
        }
        rem = next;
    }
    cn
}

/// Parses an X.509 v3 Ed25519 certificate from PEM format.
pub fn parse_x509_pem(pem: &str) -> Result<X509Certificate, CryptoError> {
    let der = pem_decode_first(pem, "CERTIFICATE")?;
    let (cert_tag, cert_val, tail) = der_read_tlv(&der, 0)?;
    if cert_tag != 0x30 || !tail.is_empty() {
        return Err(CryptoError::new("expected single X.509 CERTIFICATE SEQUENCE"));
    }
    let (tbs_tag, tbs_val, after_tbs) = der_read_tlv(cert_val, 0)?;
    if tbs_tag != 0x30 {
        return Err(CryptoError::new("expected tbsCertificate SEQUENCE"));
    }
    let tbs_len = cert_val.len() - after_tbs.len();
    let tbs_der = cert_val[..tbs_len].to_vec();

    let (alg_tag, alg_val, after_alg) = der_read_tlv(after_tbs, 0)?;
    if alg_tag != 0x30 {
        return Err(CryptoError::new("expected signatureAlgorithm SEQUENCE"));
    }
    let (oid_tag, oid_val, _) = der_read_tlv(alg_val, 0)?;
    if oid_tag != 0x06 || oid_val != [43, 101, 112] {
        return Err(CryptoError::new("only Ed25519 X.509 certificates are supported"));
    }
    let (sig_tag, sig_val, _) = der_read_tlv(after_alg, 0)?;
    if sig_tag != 0x03 || sig_val.len() != 65 || sig_val[0] != 0 {
        return Err(CryptoError::new("invalid Ed25519 certificate signature"));
    }
    let mut sig_arr = [0u8; 64];
    sig_arr.copy_from_slice(&sig_val[1..65]);

    // Walk tbsCertificate fields
    let mut p = tbs_val;
    if let Ok((0xa0, _, rest)) = der_read_tlv(p, 0) {
        p = rest; // version
    }
    let (_, _, p) = der_read_tlv(p, 0)?; // serial
    let (_, _, p) = der_read_tlv(p, 0)?; // signature alg
    let (_, issuer_val, p) = der_read_tlv(p, 0)?; // issuer
    let (_, _, p) = der_read_tlv(p, 0)?; // validity
    let (_, subject_val, p) = der_read_tlv(p, 0)?; // subject
    let (spki_tag, spki_val, _) = der_read_tlv(p, 0)?; // SPKI
    if spki_tag != 0x30 {
        return Err(CryptoError::new("expected subjectPublicKeyInfo SEQUENCE"));
    }
    let (_, pk_alg_val, spki_rest) = der_read_tlv(spki_val, 0)?;
    let (pk_oid_tag, pk_oid_val, _) = der_read_tlv(pk_alg_val, 0)?;
    if pk_oid_tag != 0x06 || pk_oid_val != [43, 101, 112] {
        return Err(CryptoError::new("certificate public key is not Ed25519"));
    }
    let (pk_bit_tag, pk_bit_val, _) = der_read_tlv(spki_rest, 0)?;
    if pk_bit_tag != 0x03 || pk_bit_val.len() != 33 || pk_bit_val[0] != 0 {
        return Err(CryptoError::new("invalid certificate Ed25519 public key"));
    }
    let mut pub_arr = [0u8; 32];
    pub_arr.copy_from_slice(&pk_bit_val[1..33]);

    Ok(X509Certificate {
        subject_cn: parse_dn_cn(subject_val),
        issuer_cn: parse_dn_cn(issuer_val),
        public_key: Ed25519VerifyingKey(pub_arr),
        fingerprint_sha256: ContentHash::from_bytes(Sha256::digest(&der)),
        tbs_der,
        signature: Ed25519Signature(sig_arr),
    })
}

/// Parses a verifying key from a SPKI PEM or X.509 certificate PEM file.
pub fn parse_verifying_key_or_cert_pem(pem: &str) -> Result<Ed25519VerifyingKey, CryptoError> {
    Ed25519VerifyingKey::from_pem_key_or_cert(pem)
}

// ============================================================================
// Detached Package Signatures (JSON)
// ============================================================================

/// Detached cryptographic signature for a Rush package directory.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PackageSignature {
    /// Package identifier.
    pub package: PackageId,
    /// Package version string (if declared in `rush.pkg`).
    pub version: Option<Version>,
    /// Canonical Merkle source tree digest.
    pub content_hash: ContentHash,
    /// Public API snapshot digest.
    pub api_hash: ContentHash,
    /// Signer public key identifier (`sha256:<64-hex>`).
    pub signer_key_id: String,
    /// Optional embedded X.509 certificate PEM.
    pub cert_pem: Option<String>,
    /// Prefixed hex Ed25519 signature (`ed25519:<128-hex>`).
    pub signature: String,
}

pub(crate) fn pkg_sig_message(
    package: &PackageId,
    version: Option<&Version>,
    content_hash: &ContentHash,
    api_hash: &ContentHash,
) -> Vec<u8> {
    use std::io::Write;
    let mut out = Vec::with_capacity(192);
    out.extend_from_slice(b"rush-pkg-sig-v1\0");
    let _ = write!(out, "{package}\0");
    if let Some(v) = version {
        let _ = write!(out, "{v}");
    }
    let _ = write!(out, "\0{content_hash}\0{api_hash}");
    out
}

/// Builds the domain-separated message signed for a registry release entry.
pub fn release_sig_message(
    package: &PackageId,
    version: &Version,
    content_hash: &ContentHash,
    api_hash: &ContentHash,
    published_at_secs: u64,
) -> Vec<u8> {
    format!(
        "rush-pkg-release-v1\0{package}\0{version}\0{content_hash}\0{api_hash}\0{published_at_secs}"
    )
    .into_bytes()
}

fn json_esc(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for ch in s.chars() {
        match ch {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c => out.push(c),
        }
    }
    out
}

fn json_get_str(raw: &str, key: &str) -> Option<String> {
    let pat = format!("\"{key}\"");
    let start = raw.find(&pat)? + pat.len();
    let rest = raw[start..].trim_start().strip_prefix(':')?.trim_start();
    let rest = rest.strip_prefix('"')?;
    let mut out = String::new();
    let mut chars = rest.chars();
    while let Some(c) = chars.next() {
        if c == '"' {
            return Some(out);
        }
        if c == '\\' {
            match chars.next()? {
                '"' => out.push('"'),
                '\\' => out.push('\\'),
                'n' => out.push('\n'),
                'r' => out.push('\r'),
                't' => out.push('\t'),
                other => out.push(other),
            }
        } else {
            out.push(c);
        }
    }
    None
}

impl PackageSignature {
    /// Serializes the signature document as formatted JSON.
    pub fn to_json_string(&self) -> String {
        let ver = match &self.version {
            Some(v) => format!("\"{v}\""),
            None => "null".to_string(),
        };
        let cert = match &self.cert_pem {
            Some(c) => format!("\"{}\"", json_esc(c)),
            None => "null".to_string(),
        };
        format!(
            "{{\n  \"package\": \"{}\",\n  \"version\": {ver},\n  \"content_hash\": \"{}\",\n  \"api_hash\": \"{}\",\n  \"signer_key_id\": \"{}\",\n  \"cert_pem\": {cert},\n  \"signature\": \"{}\"\n}}\n",
            json_esc(&self.package.to_string()),
            self.content_hash,
            self.api_hash,
            json_esc(&self.signer_key_id),
            json_esc(&self.signature)
        )
    }

    /// Parses a detached [`PackageSignature`] JSON document.
    pub fn from_json_str(raw: &str) -> Result<Self, CryptoError> {
        let pkg_s = json_get_str(raw, "package")
            .ok_or_else(|| CryptoError::new("signature JSON missing 'package'"))?;
        let package = pkg_s
            .parse::<PackageId>()
            .map_err(|e| CryptoError::new(format!("invalid package id '{pkg_s}': {e}")))?;
        let version = match json_get_str(raw, "version") {
            Some(v) if !v.is_empty() => Some(
                v.parse::<Version>()
                    .map_err(|e| CryptoError::new(format!("invalid version '{v}': {e}")))?,
            ),
            _ => None,
        };
        let ch_s = json_get_str(raw, "content_hash")
            .ok_or_else(|| CryptoError::new("signature JSON missing 'content_hash'"))?;
        let content_hash = ch_s
            .parse::<ContentHash>()
            .map_err(|e| CryptoError::new(format!("invalid content_hash: {e}")))?;
        let ah_s = json_get_str(raw, "api_hash")
            .ok_or_else(|| CryptoError::new("signature JSON missing 'api_hash'"))?;
        let api_hash = ah_s
            .parse::<ContentHash>()
            .map_err(|e| CryptoError::new(format!("invalid api_hash: {e}")))?;
        let signer_key_id = json_get_str(raw, "signer_key_id")
            .ok_or_else(|| CryptoError::new("signature JSON missing 'signer_key_id'"))?;
        let cert_pem = json_get_str(raw, "cert_pem").filter(|s| !s.is_empty());
        let signature = json_get_str(raw, "signature")
            .ok_or_else(|| CryptoError::new("signature JSON missing 'signature'"))?;
        Ok(Self {
            package,
            version,
            content_hash,
            api_hash,
            signer_key_id,
            cert_pem,
            signature,
        })
    }
}

/// Signs a package directory and returns a detached [`PackageSignature`].
pub fn sign_package_dir(
    dir: &Path,
    signing_key: &Ed25519SigningKey,
    cert_pem: Option<String>,
) -> Result<PackageSignature, CryptoError> {
    let files = crate::store::read_dir_tree(dir).map_err(|e| CryptoError::new(e.to_string()))?;
    let manifest = crate::manifest::PackageManifest::parse_from_tree(&files)
        .map_err(|e| CryptoError::new(format!("{e:?}")))?;
    let content_hash = crate::hash::hash_source_tree(&files);
    let api_snap =
        crate::surface::extract_api_snapshot(&manifest, manifest.version.api_epoch(), &files);
    let api_hash = api_snap.api_hash();
    let msg = pkg_sig_message(&manifest.name, Some(&manifest.version), &content_hash, &api_hash);
    let sig = signing_key.sign(&msg);
    let vk = signing_key.verifying_key();
    if let Some(ref c) = cert_pem {
        let parsed = parse_x509_pem(c)?;
        if parsed.public_key != vk {
            return Err(CryptoError::new(
                "certificate public key does not match signing key",
            ));
        }
    }
    Ok(PackageSignature {
        package: manifest.name,
        version: Some(manifest.version),
        content_hash,
        api_hash,
        signer_key_id: vk.key_id(),
        cert_pem,
        signature: sig.to_prefixed_hex(),
    })
}

/// Verifies a detached [`PackageSignature`] against a package directory and trusted key.
pub fn verify_package_dir_signature(
    dir: &Path,
    sig_doc: &PackageSignature,
    trusted_key: &Ed25519VerifyingKey,
) -> Result<(), CryptoError> {
    let files = crate::store::read_dir_tree(dir).map_err(|e| CryptoError::new(e.to_string()))?;
    let manifest = crate::manifest::PackageManifest::parse_from_tree(&files)
        .map_err(|e| CryptoError::new(format!("{e:?}")))?;
    let content_hash = crate::hash::hash_source_tree(&files);
    let api_snap =
        crate::surface::extract_api_snapshot(&manifest, manifest.version.api_epoch(), &files);
    let api_hash = api_snap.api_hash();

    if sig_doc.package != manifest.name {
        return Err(CryptoError::new("signature package name mismatch"));
    }
    if sig_doc.content_hash != content_hash {
        return Err(CryptoError::new("package content_hash mismatch (tampered?)"));
    }
    if sig_doc.api_hash != api_hash {
        return Err(CryptoError::new("package api_hash mismatch"));
    }
    if sig_doc.signer_key_id != trusted_key.key_id() {
        return Err(CryptoError::new("signature signer_key_id does not match trusted key"));
    }
    let sig = Ed25519Signature::from_prefixed_hex(&sig_doc.signature)?;
    let msg = pkg_sig_message(&manifest.name, Some(&manifest.version), &content_hash, &api_hash);
    trusted_key.verify(&msg, &sig)
}

/// Atomically writes PEM text to disk via a temp sibling file and rename.
pub fn write_pem_file(path: &Path, content: &str) -> Result<(), CryptoError> {
    crate::store::write_atomic_file(path, content.as_bytes())
        .map_err(|e| CryptoError::new(format!("failed to write '{}': {e}", path.display())))
}

/// Atomically writes secret PEM material (e.g., private keys) with `0o600` permissions on Unix.
pub fn write_secret_pem_file(path: &Path, content: &str) -> Result<(), CryptoError> {
    use std::io::Write;
    let parent = path.parent().filter(|p| !p.as_os_str().is_empty());
    if let Some(dir) = parent {
        fs::create_dir_all(dir)
            .map_err(|e| CryptoError::new(format!("failed to create '{}': {e}", dir.display())))?;
    }
    let tmp_dir = parent.unwrap_or_else(|| Path::new("."));
    let nanos = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    let tmp = tmp_dir.join(format!(".tmp-key-{}-{nanos}", std::process::id()));
    let write_res = (|| -> std::io::Result<()> {
        let mut opts = fs::OpenOptions::new();
        opts.write(true).create_new(true);
        #[cfg(unix)]
        {
            use std::os::unix::fs::OpenOptionsExt;
            opts.mode(0o600);
        }
        let mut f = opts.open(&tmp)?;
        f.write_all(content.as_bytes())?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            f.set_permissions(fs::Permissions::from_mode(0o600))?;
        }
        f.sync_all()?;
        Ok(())
    })();
    if let Err(e) = write_res {
        let _ = fs::remove_file(&tmp);
        return Err(CryptoError::new(format!("failed to write '{}': {e}", path.display())));
    }
    if let Err(e) = fs::rename(&tmp, path) {
        let _ = fs::remove_file(&tmp);
        return Err(CryptoError::new(format!("failed to rename into '{}': {e}", path.display())));
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rfc8032_ed25519_vectors_and_tamper() {
        let s1: [u8; 32] = from_hex("9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60")
            .unwrap()
            .try_into()
            .unwrap();
        let sk1 = Ed25519SigningKey::from_seed(s1);
        let pk1 = sk1.verifying_key();
        assert_eq!(
            to_hex(pk1.as_bytes()),
            "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a"
        );
        let sig1 = sk1.sign(b"");
        assert_eq!(
            to_hex(sig1.as_bytes()),
            "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b"
        );
        assert!(pk1.verify(b"", &sig1).is_ok());
        let mut bad = *sig1.as_bytes();
        bad[0] ^= 1;
        assert!(pk1.verify(b"", &Ed25519Signature::from_bytes(bad)).is_err());

        let s2: [u8; 32] = from_hex("4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb")
            .unwrap()
            .try_into()
            .unwrap();
        let sk2 = Ed25519SigningKey::from_seed(s2);
        let sig2 = sk2.sign(&[0x72]);
        assert_eq!(
            to_hex(sig2.as_bytes()),
            "92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00"
        );
        assert!(sk2.verifying_key().verify(&[0x72], &sig2).is_ok());
    }

    #[test]
    fn pkcs8_spki_and_x509_round_trip() {
        let sk = Ed25519SigningKey::from_seed([7u8; 32]);
        let pk = sk.verifying_key();
        let sk_pem = sk.to_pkcs8_pem();
        let sk_dec = Ed25519SigningKey::from_pkcs8_pem(&sk_pem).unwrap();
        assert_eq!(sk_dec.verifying_key(), pk);

        let pk_pem = pk.to_spki_pem();
        let pk_dec = Ed25519VerifyingKey::from_spki_pem(&pk_pem).unwrap();
        assert_eq!(pk_dec, pk);

        let cert_pem = generate_self_signed_cert(&sk, "rush-signer", "Rush", 1_735_689_600, 2_051_222_400);
        let cert = parse_x509_pem(&cert_pem).unwrap();
        assert_eq!(cert.subject_cn, "rush-signer");
        assert_eq!(cert.issuer_cn, "rush-signer");
        assert_eq!(cert.public_key, pk);
        assert!(cert.verify_self_signed().is_ok());
        assert_eq!(parse_verifying_key_or_cert_pem(&cert_pem).unwrap(), pk);
    }
}
