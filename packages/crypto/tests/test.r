// Unit tests for crypto (SHA-256/512, HMAC, HKDF, PBKDF2, MD5, CRC-32, Adler-32,
// ChaCha20-Poly1305, XChaCha20-Poly1305, AES-128/256-GCM, X25519, Ed25519, PEM, ASN.1, X.509)

fn hex_nibble(ch: int) -> int {
    if ch >= 48 && ch <= 57 { return ch - 48 }
    if ch >= 97 && ch <= 102 { return ch - 87 }
    if ch >= 65 && ch <= 70 { return ch - 55 }
    return -1
}

fn hex_to_buf(s: str) -> u8_buf {
    let n = len(s) / 2
    mut src = u8_buf(len(s) + 2)
    u8_write_str(src, 0, s)
    mut out = u8_buf(n)
    mut i = 0
    while i < n {
        let hi = hex_nibble(src[i * 2] & 255)
        let lo = hex_nibble(src[i * 2 + 1] & 255)
        out[i] = ((hi << 4) + lo) & 255
        i += 1
    }
    return out
}

fn buf_to_hex_t(b: u8_buf, off: int, n: int) -> str {
    mut hex = u8_buf(20)
    u8_write_str(hex, 0, "0123456789abcdef")
    mut out = u8_buf(n * 2 + 4)
    mut i = 0
    while i < n {
        let bv = b[off + i] & 255
        out[i * 2] = hex[(bv >> 4) & 15]
        out[i * 2 + 1] = hex[bv & 15]
        i += 1
    }
    return str_from_u8(out, 0, n * 2)
}

fn test_curve25519_clamping_regression() -> int {
    // Regression: byte 31 with bit 6 already set (0x40/0x7f/0xff) must clamp cleanly without carry into bit 7
    mut x_clamp_a = u8_buf(32); buf_fill(x_clamp_a, 17); x_clamp_a[31] = 127 // 0x7f
    mut x_clamp_b = u8_buf(32); buf_fill(x_clamp_b, 17); x_clamp_b[31] = 63 + 64 // (0x7f & 63) + 64 == 0x7f
    mut x_clamp_c = u8_buf(32); buf_fill(x_clamp_c, 17); x_clamp_c[31] = 255 // 0xff -> 0x7f
    mut x_cp_a = u8_buf(32); mut x_cp_b = u8_buf(32); mut x_cp_c = u8_buf(32)
    x25519_public_key(x_clamp_a, x_cp_a)
    x25519_public_key(x_clamp_b, x_cp_b)
    x25519_public_key(x_clamp_c, x_cp_c)
    if ct_eq_buf(x_cp_a, 0, x_cp_b, 0, 32) != 1 || ct_eq_buf(x_cp_a, 0, x_cp_c, 0, 32) != 1 { return 69 }
    // Both 0x40 and 0x80 clamp to 0x40 (not carried 0x80)
    mut x_c40 = u8_buf(32); buf_fill(x_c40, 17); x_c40[31] = 64
    mut x_cp40 = u8_buf(32)
    x25519_public_key(x_c40, x_cp40)
    mut x_c40_e = u8_buf(32); buf_fill(x_c40_e, 17); x_c40_e[31] = 128
    mut x_cp40_e = u8_buf(32)
    x25519_public_key(x_c40_e, x_cp40_e)
    if ct_eq_buf(x_cp40, 0, x_cp40_e, 0, 32) != 1 { return 69 }

    // Regression: Ed25519 seed [62; 32] (SHA-512 byte 31 has bit 6 set) matches OpenSSL
    mut ed_s62 = u8_buf(32); buf_fill(ed_s62, 62)
    mut ed_p62 = u8_buf(32)
    if ed25519_public_key(ed_s62, ed_p62) != 0 { return 78 }
    if buf_to_hex_t(ed_p62, 0, 32) != "f95c6a5dff031fac7b1a6a54b6610caeb83b39f7e8a66be16ff5faa4a511ed2d" { return 79 }
    return 0
}

// 0 when both passes over the extensions accept them. `hex` holds the
// extensions themselves; the enclosing SEQUENCE and [3] are added here.
fn ext_error(hex: str, mut res: i64_buf) -> int {
    let n = len(hex) / 2
    mut der = u8_buf(n + 8)
    der[0] = 163; der[1] = n + 2
    der[2] = 48; der[3] = n
    mut i = 0
    while i < n {
        mut hi = hex[i * 2]
        mut lo = hex[i * 2 + 1]
        if hi > 57 { hi -= 87 } else { hi -= 48 }
        if lo > 57 { lo -= 87 } else { lo -= 48 }
        der[4 + i] = hi * 16 + lo
        i += 1
    }
    mut a = u8_buf(256)
    mut b = u8_buf(256)
    mut c = u8_buf(256)
    mut lens = i64_buf(4)
    buf_fill(res, 0)
    res[1] = 0 - 1
    x509_parse_extensions(der, 0, n + 4, a, b, res)
    if res[5] != 0 { return 1 }
    x509_parse_ext_rfc5280(der, 0, n + 4, a, b, c, lens)
    if lens[3] != 0 { return 2 }
    return 0
}

fn test_x509_extensions() -> int {
    mut r = i64_buf(6)
    // basicConstraints: cA with pathLenConstraint 0, 1, 200, 300, a huge one
    if ext_error("300f0603551d1304083006" + "0101ff020100", r) != 0 || r[0] != 1 || r[1] != 0 { return 110 }
    if ext_error("30100603551d1304093007" + "0101ff020200c8", r) != 0 || r[1] != 200 { return 111 }
    if ext_error("30100603551d1304093007" + "0101ff0202012c", r) != 0 || r[1] != 300 { return 112 }
    if ext_error("30140603551d13040d300b" + "0101ff0206010000000000", r) != 0 || r[1] != 2147483647 { return 113 }
    // Zero in two bytes, negative and empty are no limits
    if ext_error("30100603551d1304093007" + "0101ff02020000", r) != 1 { return 114 }
    if ext_error("300f0603551d1304083006" + "0101ff0201ff", r) != 1 { return 115 }
    if ext_error("300e0603551d1304073005" + "0101ff0200", r) != 1 { return 116 }
    // keyUsage, extendedKeyUsage, key identifiers: whole, then damaged
    let ku = "300b0603551d0f040403020106"
    if ext_error(ku, r) != 0 || r[2] != 6 { return 117 }
    if ext_error("300b0603551d0f040404020106", r) != 1 || ext_error("300a0603551d0f0403030100", r) != 1 { return 118 }
    if ext_error("30130603551d25040c300a06082b06010505070301", r) != 0 { return 119 }
    if ext_error("30130603551d25040c300a04082b06010505070301", r) != 2 || ext_error("30090603551d2504023000", r) != 2 { return 120 }
    if ext_error("300b0603551d0e040404020102", r) != 0 || ext_error("300b0603551d0e040403020102", r) != 2 { return 121 }
    if ext_error("300d0603551d230406300480020102", r) != 0 || ext_error("300d0603551d230406310480020102", r) != 2 { return 122 }
    if ext_error("300d0603551d230406300480090102", r) != 2 { return 123 }
    // The same extension twice
    let san = "300d0603551d11040630048202" + "6162"
    if ext_error(ku + san, r) != 0 || ext_error(san + ku + san, r) != 1 || ext_error(ku + ku, r) != 1 { return 124 }
    return 0
}

fn test_pem_x509(ed_s1: u8_buf, ed_p1: u8_buf, ed_p2: u8_buf) -> int {
    // PEM + PKCS#8 + SPKI round-trip
    let pkcs8_pem = pkcs8_encode_ed25519_pem(ed_s1)
    mut dec_s1 = u8_buf(32)
    if pkcs8_decode_ed25519_pem(pkcs8_pem, dec_s1) != 0 { return 80 }
    if ct_eq_buf(ed_s1, 0, dec_s1, 0, 32) != 1 { return 81 }

    let spki_pem = spki_encode_ed25519_pem(ed_p1)
    mut dec_p1 = u8_buf(32)
    if spki_decode_ed25519_pem(spki_pem, dec_p1) != 0 { return 82 }
    if ct_eq_buf(ed_p1, 0, dec_p1, 0, 32) != 1 { return 83 }

    // X.509 v3 CA & leaf generation, parsing, SAN/wildcard, pinning & chain verification
    let ca_pem = x509_generate_self_signed_ed25519(
        ed_s1, "Rush Root CA", "Rush", "", "", 1
    )
    let ca_cert = x509_parse_pem(ca_pem)
    if ca_cert.valid != 1 || ca_cert.is_ca != 1 || ca_cert.version != 3 { return 90 }
    if ca_cert.subject_cn != "Rush Root CA" { return 91 }
    if x509_verify_signature(ca_cert, ca_cert) != 1 { return 92 }

    let leaf_pem = x509_generate_signed_ed25519(
        ed_p2, "api.rush.local", "Rush", "api.rush.local,*.svc.local", "127.0.0.1", 0,
        ed_s1, "Rush Root CA"
    )
    let leaf_cert = x509_parse_pem(leaf_pem)
    if leaf_cert.valid != 1 || leaf_cert.is_ca != 0 { return 93 }
    if leaf_cert.sig_alg_name != "Ed25519" { return 94 }
    if x509_verify_chain(leaf_cert, ca_cert, "api.rush.local", 1767225600) != 1 { return 95 }
    if x509_verify_chain(leaf_cert, ca_cert, "foo.svc.local", 1767225600) != 1 { return 96 }
    if x509_verify_chain(leaf_cert, ca_cert, "127.0.0.1", 1767225600) != 1 { return 97 }
    // Negative checks: wrong host, multi-label wildcard, expired, wrong CA
    if x509_verify_chain(leaf_cert, ca_cert, "evil.example", 1767225600) != 0 { return 98 }
    if x509_verify_chain(leaf_cert, ca_cert, "a.b.svc.local", 1767225600) != 0 { return 99 }
    if x509_verify_chain(leaf_cert, ca_cert, "api.rush.local", 2100000000) != 0 { return 100 }
    if x509_verify_chain(leaf_cert, leaf_cert, "api.rush.local", 1767225600) != 0 { return 101 }
    if x509_pin_matches(leaf_cert.fingerprint_sha256, leaf_cert.fingerprint_sha256) != 1 { return 102 }
    if x509_pin_matches(leaf_cert.fingerprint_sha256, ca_cert.fingerprint_sha256) != 0 { return 103 }

    // Tampered leaf cert DER must fail signature check
    mut bad_der = u8_buf(leaf_cert.der_len)
    buf_copy(bad_der, 0, leaf_cert.der, 0, leaf_cert.der_len)
    bad_der[leaf_cert.tbs_off + leaf_cert.tbs_len - 1] = bad_der[leaf_cert.tbs_off + leaf_cert.tbs_len - 1] ^ 1
    let bad_cert = x509_parse_der(bad_der, 0, leaf_cert.der_len)
    if x509_verify_signature(bad_cert, ca_cert) != 0 { return 104 }

    // A damaged known extension rejects the certificate: subjectAltName, basicConstraints.
    // The byte after OID, OCTET STRING tag and length is the tag of the value.
    mut at = 0
    mut damaged = 0
    while at + 8 < leaf_cert.der_len {
        let known = leaf_cert.der[at] == 6 && leaf_cert.der[at + 1] == 3 && leaf_cert.der[at + 2] == 85 && leaf_cert.der[at + 3] == 29
        if known && (leaf_cert.der[at + 4] == 17 || leaf_cert.der[at + 4] == 19) {
            mut q = at + 5
            if leaf_cert.der[q] == 1 { q += 3 }
            if leaf_cert.der[q] == 4 {
                buf_copy(bad_der, 0, leaf_cert.der, 0, leaf_cert.der_len)
                bad_der[q + 2] = 49
                let broken = x509_parse_der(bad_der, 0, leaf_cert.der_len)
                if broken.valid != 0 { return 105 }
                damaged += 1
            }
        }
        at += 1
    }
    if damaged < 1 { return 106 }
    let rc_ext = test_x509_extensions()
    if rc_ext != 0 { return rc_ext }
    return 0
}

fn run_tests() -> int {
    if sha256_str("") != "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855" { return 1 }
    if sha256_str("abc") != "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" { return 2 }
    if md5_str("") != "d41d8cd98f00b204e9800998ecf8427e" { return 3 }
    if md5_str("abc") != "900150983cd24fb0d6963f7d28e17f72" { return 4 }

    mut b1 = u8_buf(16)
    let _w1 = u8_write_str(b1, 0, "123456789")
    if crc32(b1, 0, 9) != 3421780262 { return 5 } // 0xCBF43926

    mut b2 = u8_buf(16)
    let _w2 = u8_write_str(b2, 0, "Wikipedia")
    if adler32(b2, 0, 9) != 300286872 { return 6 } // 0x11E60398

    // Constant-time comparison
    if ct_eq_str("secret", "secret") != 1 { return 7 }
    if ct_eq_str("secret", "xecret") != 0 { return 8 }
    if ct_eq_str("secret", "secreX") != 0 { return 9 }
    if ct_eq_str("", "") != 1 { return 10 }
    if ct_eq_str("ab", "abc") != 0 { return 11 }
    mut ca = u8_buf(8)
    mut cb = u8_buf(8)
    let _wca = u8_write_str(ca, 0, "abcdef")
    let _wcb = u8_write_str(cb, 0, "abcdef")
    if ct_eq_buf(ca, 0, cb, 0, 6) != 1 { return 12 }
    cb[5] = 122
    if ct_eq_buf(ca, 0, cb, 0, 6) != 0 { return 13 }

    // RFC 4231 Test Case 1
    mut k1 = u8_buf(20)
    buf_fill(k1, 11)
    mut m1 = u8_buf(16)
    let _wm1 = u8_write_str(m1, 0, "Hi There")
    if hmac_sha256_hex(k1, 0, 20, m1, 0, 8) != "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7" { return 14 }
    if hmac_sha256_str("Jefe", "what do ya want for nothing?") != "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843" { return 15 }

    mut k3 = u8_buf(20)
    buf_fill(k3, 170)
    mut m3 = u8_buf(50)
    buf_fill(m3, 221)
    if hmac_sha256_hex(k3, 0, 20, m3, 0, 50) != "773ea91e36800e46854db8ebd09181a72959098b3ef8c122d9635514ced565fe" { return 16 }

    mut k6 = u8_buf(131)
    buf_fill(k6, 170)
    mut m6 = u8_buf(64)
    let _wm6 = u8_write_str(m6, 0, "Test Using Larger Than Block-Size Key - Hash Key First")
    if hmac_sha256_hex(k6, 0, 131, m6, 0, 54) != "60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54" { return 17 }

    // RFC 5869 HKDF-SHA256
    mut ikm1 = u8_buf(22)
    buf_fill(ikm1, 11)
    mut salt1 = u8_buf(13)
    mut si = 0
    while si < 13 { salt1[si] = si; si += 1 }
    mut info1 = u8_buf(10)
    mut ii = 0
    while ii < 10 { info1[ii] = 240 + ii; ii += 1 }
    mut prk1 = u8_buf(32)
    if hkdf_sha256_extract(salt1, 0, 13, ikm1, 0, 22, prk1, 0) != 32 { return 18 }
    if prk1[0] != 7 || prk1[1] != 119 || prk1[2] != 9 || prk1[3] != 54 || prk1[31] != 229 { return 19 }
    if hkdf_sha256_hex(salt1, ikm1, info1, 42) != "3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865" { return 20 }
    mut empty_b = u8_buf(0)
    if hkdf_sha256_hex(empty_b, ikm1, empty_b, 42) != "8da4e775a563c18f715f802a063c5a31b8a11f5c5ee1879ec3454e5f3c738d2d9d201395faa4b61a96c8" { return 21 }

    // PBKDF2-HMAC-SHA256
    if pbkdf2_hmac_sha256_hex("password", "salt", 1, 32) != "120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b" { return 22 }
    if pbkdf2_hmac_sha256_hex("password", "salt", 2, 32) != "ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43" { return 23 }

    // FIPS 180-4 SHA-512
    if sha512_str("") != "cf83e1357eefb8bdf1542850d66d8007d620e4050b5715dc83f4a921d36ce9ce47d0d13c5d85f2b0ff8318d2877eec2f63b931bd47417a81a538327af927da3e" { return 30 }
    if sha512_str("abc") != "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f" { return 31 }
    // RFC 4231 Test Case 2 HMAC-SHA512
    mut jk = u8_buf(8); u8_write_str(jk, 0, "Jefe")
    mut jm = u8_buf(32); u8_write_str(jm, 0, "what do ya want for nothing?")
    if hmac_sha512_hex(jk, 0, 4, jm, 0, 28) != "164b7a7bfcf819e2e395fbe73b56e0a387bd64222e831fd610270cd7ea2505549758bf75c05a994a6d034f65f8f0e6fdcaeab1a34d4a6b4b636e070a38bce737" { return 32 }

    // RFC 8439 §2.5 Poly1305
    let pkey = hex_to_buf("85d6be7857556d337f4452fe42d506a80103808afb0db2fd4abff6af4149f51b")
    mut pmsg = u8_buf(40)
    let pml = u8_write_str(pmsg, 0, "Cryptographic Forum Research Group")
    mut ptag = u8_buf(16)
    if poly1305_mac(pkey, pmsg, 0, pml, ptag, 0) != 16 { return 40 }
    if buf_to_hex_t(ptag, 0, 16) != "a8061dc1305136c6c22b8baf0c0127a9" { return 41 }

    // RFC 8439 §2.8.2 ChaCha20-Poly1305
    let cck = hex_to_buf("808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f")
    let ccn = hex_to_buf("070000004041424344454647")
    let cca = hex_to_buf("50515253c0c1c2c3c4c5c6c7")
    mut ccpt = u8_buf(128)
    let ccpt_len = u8_write_str(ccpt, 0, "Ladies and Gentlemen of the class of '99: If I could offer you only one tip for the future, sunscreen would be it.")
    mut ccct = u8_buf(ccpt_len + 16)
    if chacha20_poly1305_seal(cck, ccn, cca, 12, ccpt, 0, ccpt_len, ccct) != ccpt_len + 16 { return 42 }
    if buf_to_hex_t(ccct, ccpt_len, 16) != "1ae10b594f09e26a7e902ecbd0600691" { return 43 }
    mut ccdec = u8_buf(ccpt_len)
    if chacha20_poly1305_open(cck, ccn, cca, 12, ccct, 0, ccpt_len + 16, ccdec) != ccpt_len { return 44 }
    if ct_eq_buf(ccpt, 0, ccdec, 0, ccpt_len) != 1 { return 45 }
    // Tamper tag
    ccct[ccpt_len] = ccct[ccpt_len] ^ 1
    if chacha20_poly1305_open(cck, ccn, cca, 12, ccct, 0, ccpt_len + 16, ccdec) != -5 { return 46 }
    if ccdec[0] != 0 { return 47 } // failed open must zeroize output

    // XChaCha20-Poly1305 round-trip + tamper
    let xcn = hex_to_buf("404142434445464748494a4b4c4d4e4f5051525354555657")
    mut xcct = u8_buf(ccpt_len + 16)
    if xchacha20_poly1305_seal(cck, xcn, cca, 12, ccpt, 0, ccpt_len, xcct) != ccpt_len + 16 { return 48 }
    mut xcdec = u8_buf(ccpt_len)
    if xchacha20_poly1305_open(cck, xcn, cca, 12, xcct, 0, ccpt_len + 16, xcdec) != ccpt_len { return 49 }
    if ct_eq_buf(ccpt, 0, xcdec, 0, ccpt_len) != 1 { return 50 }
    xcct[0] = xcct[0] ^ 255
    if xchacha20_poly1305_open(cck, xcn, cca, 12, xcct, 0, ccpt_len + 16, xcdec) != -5 { return 51 }

    // NIST SP 800-38D AES-128-GCM Test Case 2 (empty AAD, 16B zero PT)
    let ak128 = u8_buf(16)
    let an12 = u8_buf(12)
    let apt0 = u8_buf(16)
    mut act = u8_buf(32)
    if aes128_gcm_seal(ak128, an12, empty_b, 0, apt0, 16, act) != 32 { return 52 }
    if buf_to_hex_t(act, 0, 32) != "0388dace60b6a392f328c2b971b2fe78ab6e47d42cec13bdf53a67b21257bddf" { return 53 }
    mut adec = u8_buf(16)
    if aes128_gcm_open(ak128, an12, empty_b, 0, act, 32, adec) != 16 { return 54 }
    if ct_eq_buf(apt0, 0, adec, 0, 16) != 1 { return 55 }
    act[15] = act[15] ^ 1
    if aes128_gcm_open(ak128, an12, empty_b, 0, act, 32, adec) != -5 { return 56 }

    // NIST SP 800-38D AES-256-GCM Test Case 14
    let ak256 = u8_buf(32)
    mut act2 = u8_buf(32)
    if aes256_gcm_seal(ak256, an12, empty_b, 0, apt0, 16, act2) != 32 { return 57 }
    if buf_to_hex_t(act2, 0, 32) != "cea7403d4d606b6e074ec5d3baf39d18d0d1c8a799996bf0265b98b5d48ab919" { return 58 }
    mut adec2 = u8_buf(16)
    if aes256_gcm_open(ak256, an12, empty_b, 0, act2, 32, adec2) != 16 { return 59 }

    // RFC 7748 §6.1 X25519
    let x_a_priv = hex_to_buf("77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a")
    let x_b_priv = hex_to_buf("5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb")
    mut x_a_pub = u8_buf(32)
    mut x_b_pub = u8_buf(32)
    if x25519_public_key(x_a_priv, x_a_pub) != 0 { return 60 }
    if x25519_public_key(x_b_priv, x_b_pub) != 0 { return 61 }
    if buf_to_hex_t(x_a_pub, 0, 32) != "8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a" { return 62 }
    if buf_to_hex_t(x_b_pub, 0, 32) != "de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f" { return 63 }
    mut ss1 = u8_buf(32)
    mut ss2 = u8_buf(32)
    if x25519_shared_secret(x_a_priv, x_b_pub, ss1) != 0 { return 64 }
    if x25519_shared_secret(x_b_priv, x_a_pub, ss2) != 0 { return 65 }
    if buf_to_hex_t(ss1, 0, 32) != "4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742" { return 66 }
    if ct_eq_buf(ss1, 0, ss2, 0, 32) != 1 { return 67 }
    // Low-order zero peer key must be rejected
    let zero32 = u8_buf(32)
    if x25519_shared_secret(x_a_priv, zero32, ss1) != -5 { return 68 }
    let cr = test_curve25519_clamping_regression()
    if cr != 0 { return cr }

    // RFC 8032 §7.1 Ed25519 Test Vector 1 (empty msg)
    let ed_s1 = hex_to_buf("9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60")
    mut ed_p1 = u8_buf(32)
    if ed25519_public_key(ed_s1, ed_p1) != 0 { return 70 }
    if buf_to_hex_t(ed_p1, 0, 32) != "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a" { return 71 }
    mut ed_sig1 = u8_buf(64)
    if ed25519_sign(ed_s1, empty_b, 0, 0, ed_sig1, 0) != 0 { return 72 }
    if buf_to_hex_t(ed_sig1, 0, 64) != "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b" { return 73 }
    if ed25519_verify(ed_p1, empty_b, 0, 0, ed_sig1, 0) != 1 { return 74 }
    ed_sig1[0] = ed_sig1[0] ^ 1
    if ed25519_verify(ed_p1, empty_b, 0, 0, ed_sig1, 0) != 0 { return 75 }

    // RFC 8032 §7.1 Test Vector 2 (1-byte 0x72)
    let ed_s2 = hex_to_buf("4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb")
    mut ed_p2 = u8_buf(32)
    ed25519_public_key(ed_s2, ed_p2)
    mut ed_m2 = u8_buf(1); ed_m2[0] = 114 // 0x72
    mut ed_sig2 = u8_buf(64)
    ed25519_sign(ed_s2, ed_m2, 0, 1, ed_sig2, 0)
    if buf_to_hex_t(ed_sig2, 0, 64) != "92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00" { return 76 }
    if ed25519_verify(ed_p2, ed_m2, 0, 1, ed_sig2, 0) != 1 { return 77 }

    if test_pem_x509(ed_s1, ed_p1, ed_p2) != 0 { return 170 }
    return test_rfc_and_gost(ed_s1, ed_s2)
}

fn test_rfc_and_gost(ed_s1: u8_buf, ed_s2: u8_buf) -> int {
    let r_a = test_sha384_and_aes_modes()
    if r_a != 0 { return r_a }
    let r_s = test_gost_streebog()
    if r_s != 0 { return r_s }
    let r_c = test_gost_ciphers_and_mgm()
    if r_c != 0 { return r_c }
    let r_g = test_p256_and_gost_sign()
    if r_g != 0 { return r_g }
    let r_p = test_pki_csr_crl_cms_gost_x509(ed_s1, ed_s2)
    if r_p != 0 { return r_p }
    let r_e = test_pem_and_der_writers(ed_s1)
    if r_e != 0 { return r_e }
    let r_s1 = test_sec_x509_and_der(ed_s1, ed_s2)
    if r_s1 != 0 { return r_s1 }
    return test_sec_cms_and_pkcs8(ed_s1, ed_s2)
}

fn hex_is(b: u8_buf, n: int, want: str) -> bool {
    let w = hex_to_buf(want)
    return len(w) == n && ct_eq_buf(b, 0, w, 0, n) == 1
}

fn test_pem_and_der_writers(ed_s1: u8_buf) -> int {
    mut a = asn1_buf_new(8)
    asn1_write_null(a)
    asn1_write_printable(a, "RU")
    asn1_write_ia5(a, "a@b")
    asn1_write_ia5(a, "")
    if !hex_is(a.data, a.len, "05001302525516036140621600") { return 251 }

    // Several blocks in one text, with text in between
    let one = pem_encode_str("FIRST", "hello")
    let two = pem_encode_str("SECOND KIND", "0123456789012345678901234567890123456789012345678901234567890")
    mut line = u8_buf(1)
    line[0] = 10
    let nl = str_from_u8(line, 0, 1)
    if one != "-----BEGIN FIRST-----" + nl + "aGVsbG8=" + nl + "-----END FIRST-----" + nl { return 252 }
    let all = one + "a comment" + nl + two
    if pem_count_blocks(all) != 2 || pem_count_blocks("") != 0 || pem_count_blocks("-----BEGIN X-----") != 0 { return 253 }
    if pem_block_label(all, 0) != "FIRST" || pem_block_label(all, 1) != "SECOND KIND" { return 254 }
    if pem_block_label(all, 2) != "" || pem_block_label(all, -1) != "" { return 255 }
    mut out = u8_buf(80)
    if pem_decode_block(all, 0, out, 1) != 5 || u8_eq(out, 1, 5, "hello") == 0 { return 256 }
    if pem_decode_block(all, 1, out, 0) != 61 || u8_eq(out, 50, 11, "01234567890") == 0 { return 257 }
    if pem_decode_block(all, 2, out, 0) != 0 { return 258 }

    // Keys of P-256 and GOST: the DER inside is what `openssl pkey` reads back
    let priv = hex_to_buf("c9afa9d845ba75166b5c215767b1d6934e50c3db36e89b127b8a622b120f6721")
    mut pub = u8_buf(65)
    if p256_public_key(priv, pub) != 65 { return 259 }
    mut der = u8_buf(160)
    if pem_decode_block(spki_encode_p256_pem(pub), 0, der, 0) != 91 { return 260 }
    if !hex_is(der, 27, "3059301306072a8648ce3d020106082a8648ce3d03010703420004") { return 261 }
    if ct_eq_buf(der, 26, pub, 0, 65) != 1 { return 262 }
    if pem_decode_block(pkcs8_encode_p256_pem(priv, pub), 0, der, 0) != 138 { return 263 }
    if ct_eq_buf(der, 36, priv, 0, 32) != 1 || ct_eq_buf(der, 73, pub, 0, 65) != 1 { return 264 }
    if pkcs8_encode_p256_pem(u8_buf(31), pub) != "" || pkcs8_encode_p256_pem(priv, u8_buf(64)) != "" { return 265 }

    mut gpub = u8_buf(64)
    if gost3410_256_public_key(priv, gpub) == 64 { return 266 } // not below the order of that curve
    let gpriv = hex_to_buf("7a929ade789bb9be10ed359dd39a72c11b60961f49397eee1d19ce9891ec3b28")
    if gost3410_256_public_key(gpriv, gpub) != 64 { return 266 }
    let gspki = spki_encode_gost256_pem(gpub)
    if pem_block_label(gspki, 0) != "PUBLIC KEY" || pem_decode_block(gspki, 0, der, 0) != 106 { return 267 }
    if ct_eq_buf(der, 42, gpub, 0, 64) != 1 { return 268 }
    // The outer length covers the two parts and nothing behind them
    let whole = asn1_read_tlv(der, 0, 106)
    let alg = asn1_read_tlv(der, whole.val_off, 106)
    if whole.next_off != 106 || asn1_read_tlv(der, alg.next_off, 106).next_off != 106 { return 274 }
    let gkey = pkcs8_encode_gost256_pem(gpriv)
    if pem_block_label(gkey, 0) != "PRIVATE KEY" || pem_decode_block(gkey, 0, der, 0) != 76 { return 269 }
    // The key itself is little-endian there
    for i in irange(0, 32) { if der[44 + i] != gpriv[31 - i] { return 270 } }
    if pkcs8_encode_gost256_pem(u8_buf(31)) != "" { return 271 }

    let csr = csr_parse_pem(csr_generate_ed25519(ed_s1, "ed.rush.local", "RushOrg"))
    if csr.valid != 1 || csr_verify(csr) != 1 { return 272 }
    if csr_generate_ed25519(u8_buf(31), "x", "y") != "" { return 273 }
    return 0
}

fn test_sha384_and_aes_modes() -> int {
    // FIPS 180-4 SHA-384 & RFC 4231 HMAC-SHA384
    if sha384_str("") != "38b060a751ac96384cd9327eb1b1e36a21fdb71114be07434c0cc7bf63f6e1da274edebfe76f65fbd51ad2f14898b95b" { return 101 }
    if sha384_str("abc") != "cb00753f45a35e8bb5a03d699ac65007272c32ab0eded1631a8b605a43ff5bed8086072ba1e7cc2358baeca134c825a7" { return 102 }
    let hk = hex_to_buf("0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b")
    mut hm = u8_buf(16); u8_write_str(hm, 0, "Hi There")
    if hmac_sha384_hex(hk, 0, 20, hm, 0, 8) != "afd03944d84895626b0825f4ab46907f15f9dadbe4101ec682aa034c7cebc59cfaea9ea9076ede7f4af152e8b2fa9cb6" { return 103 }

    // FIPS 197 AES-128 block decrypt round-trip
    let k16 = hex_to_buf("000102030405060708090a0b0c0d0e0f")
    let pt16 = hex_to_buf("00112233445566778899aabbccddeeff")
    mut ct16 = u8_buf(16); mut dec16 = u8_buf(16)
    if aes_encrypt_block(k16, 16, pt16, 0, ct16, 0) != 16 { return 104 }
    if buf_to_hex_t(ct16, 0, 16) != "69c4e0d86a7b0430d8cdb78070b4c55a" { return 105 }
    if aes_decrypt_block(k16, 16, ct16, 0, dec16, 0) != 16 { return 106 }
    if ct_eq_buf(pt16, 0, dec16, 0, 16) != 1 { return 107 }

    // RFC 3602 AES-CBC PKCS#7 round-trip + bad-pad rejection
    let iv16 = hex_to_buf("0102030405060708090a0b0c0d0e0f10")
    mut msg = u8_buf(24); u8_write_str(msg, 0, "hello rush aes-cbc!")
    mut cbc = u8_buf(48); mut cbc_dec = u8_buf(48)
    let cn = aes_cbc_encrypt(k16, iv16, msg, 19, cbc)
    if cn != 32 { return 108 }
    if aes_cbc_decrypt(k16, iv16, cbc, cn, cbc_dec) != 19 { return 109 }
    if ct_eq_buf(msg, 0, cbc_dec, 0, 19) != 1 { return 110 }
    cbc[cn - 1] = (cbc[cn - 1] & 255) ^ 1
    if aes_cbc_decrypt(k16, iv16, cbc, cn, cbc_dec) != -5 { return 111 }

    // RFC 3686 AES-CTR symmetry
    mut ctr_ct = u8_buf(24); mut ctr_pt = u8_buf(24)
    if aes_ctr_xor(k16, iv16, msg, 19, ctr_ct) != 19 { return 112 }
    if aes_ctr_xor(k16, iv16, ctr_ct, 19, ctr_pt) != 19 { return 113 }
    if ct_eq_buf(msg, 0, ctr_pt, 0, 19) != 1 { return 114 }

    // RFC 3394 AES-KW 128-bit KEK + tamper reject
    mut kw_ct = u8_buf(32); mut kw_dec = u8_buf(24)
    if aes_kw_wrap(k16, pt16, 16, kw_ct) != 24 { return 115 }
    if buf_to_hex_t(kw_ct, 0, 24) != "1fa68b0a8112b447aef34bd8fb5a7b829d3e862371d2cfe5" { return 116 }
    if aes_kw_unwrap(k16, kw_ct, 24, kw_dec) != 16 { return 117 }
    if ct_eq_buf(pt16, 0, kw_dec, 0, 16) != 1 { return 118 }
    kw_ct[0] = (kw_ct[0] & 255) ^ 1
    if aes_kw_unwrap(k16, kw_ct, 24, kw_dec) != -5 { return 119 }
    return 0
}

fn test_gost_streebog() -> int {
    // RFC 6986 / RFC 7836 Streebog-256 & 512 empty, M1, HMAC, KDF
    if streebog256_str("") != "3f539a213e97c802cc229d474c6aa32a825a360b2a933a949fd925208d9ce1bb" { return 121 }
    if streebog512_str("") != "8e945da209aa869f0455928529bcae4679e9873ab707b55315f56ceb98bef0a7362f715528356ee83cda5f2aac4c6ad2ba3a715c1bcd81cb8e9f90bf4c1c1a8a" { return 122 }
    if streebog256_str("012345678901234567890123456789012345678901234567890123456789012") != "9d151eefd8590b89daa6ba6cb74af9275dd051026bb149a452fd84e5e57b5500" { return 123 }
    if streebog512_str("012345678901234567890123456789012345678901234567890123456789012") != "1b54d01a4af5b9d5cc3d86d68d285462b19abc2475222f35c085122be4ba1ffa00ad30f8767b3a82384c6574f024c311e2a481332b08ef7f41797891c1646f48" { return 124 }
    let sk = hex_to_buf("000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f")
    let st = hex_to_buf("0126bdb87800af214341456563780100")
    mut m256 = u8_buf(32); mut m512 = u8_buf(64)
    if hmac_streebog256_bytes(sk, 0, 32, st, 0, 16, m256) != 32 { return 125 }
    if buf_to_hex_t(m256, 0, 32) != "a1aa5f7de402d7b3d323f2991c8d4534013137010a83754fd0af6d7cd4922ed9" { return 126 }
    if hmac_streebog512_bytes(sk, 0, 32, st, 0, 16, m512) != 64 { return 127 }
    if buf_to_hex_t(m512, 0, 64) != "a59bab22ecae19c65fbde6e5f4e9f5d8549d31f037f9df9b905500e171923a773d5f1530f2ed7e964cb2eedc29e9ad2f3afe93b2814f79f5000ffc0366c251e6" { return 128 }
    let lbl = hex_to_buf("26bdb878")
    let seed = hex_to_buf("af21434145656378")
    mut kdf = u8_buf(32)
    if kdf_gostr3411_2012_256(sk, lbl, 4, seed, 8, kdf) != 32 { return 129 }
    if buf_to_hex_t(kdf, 0, 32) != "a1aa5f7de402d7b3d323f2991c8d4534013137010a83754fd0af6d7cd4922ed9" { return 130 }
    return 0
}

fn test_gost_ciphers_and_mgm() -> int {
    // Kuznyechik RFC 7801 + modes
    let kk = hex_to_buf("8899aabbccddeeff0011223344556677fedcba98765432100123456789abcdef")
    let kpt = hex_to_buf("1122334455667700ffeeddccbbaa9988")
    mut kct = u8_buf(16); mut kdec = u8_buf(16)
    if kuznyechik_encrypt_block(kk, kpt, 0, kct, 0) != 16 { return 131 }
    if buf_to_hex_t(kct, 0, 16) != "7f679d90bebc24305a468d42b9d4edcd" { return 132 }
    if kuznyechik_decrypt_block(kk, kct, 0, kdec, 0) != 16 { return 133 }
    if ct_eq_buf(kpt, 0, kdec, 0, 16) != 1 { return 134 }

    mut abc = u8_buf(24); u8_write_str(abc, 0, "abc")
    mut kom = u8_buf(16)
    kuznyechik_omac(kk, abc, 3, kom)
    if buf_to_hex_t(kom, 0, 16) != "0668434ab481e52262417c700fd3e2d4" { return 135 }
    mut iv8 = hex_to_buf("1234567890abcdef")
    mut kctr = u8_buf(24); mut kctr_pt = u8_buf(24)
    kuznyechik_ctr(kk, iv8, abc, 3, kctr)
    kuznyechik_ctr(kk, iv8, kctr, 3, kctr_pt)
    if ct_eq_buf(abc, 0, kctr_pt, 0, 3) != 1 { return 136 }
    mut kcbc = u8_buf(32); mut kcbc_pt = u8_buf(32)
    let kcn = kuznyechik_cbc_encrypt(kk, kpt, abc, 3, kcbc)
    if kcn != 16 { return 137 }
    if kuznyechik_cbc_decrypt(kk, kpt, kcbc, kcn, kcbc_pt) != 3 { return 138 }
    if ct_eq_buf(abc, 0, kcbc_pt, 0, 3) != 1 { return 139 }

    // Magma RFC 8891 + CTR + OMAC
    let mk = hex_to_buf("ffeeddccbbaa99887766554433221100f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff")
    let mpt = hex_to_buf("fedcba9876543210")
    mut mct = u8_buf(8); mut mdec = u8_buf(8)
    if magma_encrypt_block(mk, mpt, 0, mct, 0) != 8 { return 140 }
    if buf_to_hex_t(mct, 0, 8) != "4ee901e5c2d8ca3d" { return 141 }
    if magma_decrypt_block(mk, mct, 0, mdec, 0) != 8 { return 142 }
    if ct_eq_buf(mpt, 0, mdec, 0, 8) != 1 { return 143 }
    mut mom = u8_buf(8)
    magma_omac(mk, abc, 3, mom)
    if buf_to_hex_t(mom, 0, 8) != "84fa377658175fd0" { return 144 }
    let iv4 = hex_to_buf("12345678")
    mut mctr = u8_buf(8); mut mctr_pt = u8_buf(8)
    magma_ctr(mk, iv4, abc, 3, mctr)
    magma_ctr(mk, iv4, mctr, 3, mctr_pt)
    if ct_eq_buf(abc, 0, mctr_pt, 0, 3) != 1 { return 145 }

    // RFC 9058 MGM-Kuznyechik Example 1 + tamper reject
    let icn = hex_to_buf("1122334455667700ffeeddccbbaa9988")
    let aad = hex_to_buf("0202020202020202010101010101010104040404040404040303030303030303ea0505050505050505")
    let mp = hex_to_buf("1122334455667700ffeeddccbbaa998800112233445566778899aabbcceeff0a112233445566778899aabbcceeff0a002233445566778899aabbcceeff0a0011aabbcc")
    mut mout = u8_buf(len(mp) + 16); mut mopen = u8_buf(len(mp))
    let mn = kuznyechik_mgm_seal(kk, icn, aad, len(aad), mp, len(mp), mout)
    if mn != len(mp) + 16 { return 146 }
    if buf_to_hex_t(mout, len(mp), 16) != "cf5d656f40c34f5c46e8bb0e29fcdb4c" { return 147 }
    if kuznyechik_mgm_open(kk, icn, aad, len(aad), mout, mn, mopen) != len(mp) { return 148 }
    if ct_eq_buf(mp, 0, mopen, 0, len(mp)) != 1 { return 149 }
    mout[len(mp)] = (mout[len(mp)] & 255) ^ 1
    if kuznyechik_mgm_open(kk, icn, aad, len(aad), mout, mn, mopen) != -5 { return 150 }
    return 0
}

fn test_p256_and_gost_sign() -> int {
    let pa = hex_to_buf("c9afa9d845ba75166b5c215767b1d6934e50c3db36e89b127b8a622b120f6721")
    let pb = hex_to_buf("1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef")
    mut qa = u8_buf(65); mut qb = u8_buf(65)
    if p256_public_key(pa, qa) != 65 || p256_public_key(pb, qb) != 65 { return 151 }
    mut sa = u8_buf(32); mut sb = u8_buf(32)
    if p256_ecdh(pa, qb, sa) != 32 || p256_ecdh(pb, qa, sb) != 32 { return 152 }
    if ct_eq_buf(sa, 0, sb, 0, 32) != 1 { return 153 }
    mut msg = u8_buf(16); u8_write_str(msg, 0, "sample")
    mut sig = u8_buf(64)
    if p256_ecdsa_sign(pa, msg, 6, sig) != 64 { return 154 }
    if p256_ecdsa_verify(qa, msg, 6, sig) != 1 { return 155 }
    mut sder = u8_buf(80); mut sig2 = u8_buf(64)
    let dn = p256_sig_to_der(sig, sder, 0)
    if p256_sig_from_der(sder, 0, dn, sig2) != 64 || ct_eq_buf(sig, 0, sig2, 0, 64) != 1 { return 156 }
    sig[0] = (sig[0] & 255) ^ 1
    if p256_ecdsa_verify(qa, msg, 6, sig) != 0 { return 157 }

    // GOST-256 RFC 7091 §7.1/§7.2 + VKO + GOST-512
    let gd = hex_to_buf("7a929ade789bb9be10ed359dd39a72c11b60961f49397eee1d19ce9891ec3b28")
    mut gq = u8_buf(64)
    if gost3410_256_public_key(gd, gq) != 64 { return 158 }
    let e_be = hex_to_buf("2dfbc1b372d89a1188c09c52e0eec61fce52032ab1022e8e67ece6672b043ee5")
    mut e_le = u8_buf(32)
    mut i = 0
    while i < 32 { e_le[i] = e_be[31 - i] & 255; i += 1 }
    let rfc_sig = hex_to_buf("01456c64ba4642a1653c235a98a60249bcd6d3f746b631df928014f6c5bf9c4041aa28d2f1ab148280cd9ed56feda41974053554a42767b83ad043fd39dc0493")
    if gost3410_256_verify_digest(gq, e_le, rfc_sig) != 1 { return 159 }
    let gd2 = hex_to_buf("00112233445566778899aabbccddeeff0123456789abcdef0123456789abcdef")
    mut gq2 = u8_buf(64); gost3410_256_public_key(gd2, gq2)
    let ukm = hex_to_buf("0102030405060708")
    mut v1 = u8_buf(32); mut v2 = u8_buf(32)
    if gost_vko_256(gd, gq2, ukm, 8, v1) != 32 || gost_vko_256(gd2, gq, ukm, 8, v2) != 32 { return 160 }
    if ct_eq_buf(v1, 0, v2, 0, 32) != 1 { return 161 }

    let g5d = hex_to_buf("0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef112233445566778899aabbccddeeff00112233445566778899aabbccddeeff01")
    mut g5q = u8_buf(128); mut g5s = u8_buf(128)
    if gost3410_512_public_key(g5d, g5q) != 128 { return 162 }
    if gost3410_512_sign(g5d, msg, 6, g5s) != 128 { return 163 }
    if gost3410_512_verify(g5q, msg, 6, g5s) != 1 { return 164 }
    return 0
}

fn test_pki_csr_crl_cms_gost_x509(root_s: u8_buf, inter_s: u8_buf) -> int {
    // 1. 3-level Ed25519 chain (leaf -> inter -> root) with SKI/AKI/EKU
    let root_pem = x509_generate_self_signed_ed25519(root_s, "Root CA", "RushOrg", "", "", 1)
    mut inter_p = u8_buf(32); ed25519_public_key(inter_s, inter_p)
    let inter_pem = x509_generate_signed_ed25519(inter_p, "Inter CA", "RushOrg", "", "", 1, root_s, "Root CA")
    let leaf_s = hex_to_buf("1111111111111111111111111111111111111111111111111111111111111111")
    mut leaf_p = u8_buf(32); ed25519_public_key(leaf_s, leaf_p)
    let leaf_pem = x509_generate_signed_ed25519(leaf_p, "api.rush.local", "RushOrg", "api.rush.local", "127.0.0.1", 0, inter_s, "Inter CA")
    let root_c = x509_parse_pem(root_pem)
    let inter_c = x509_parse_pem(inter_pem)
    let leaf_c = x509_parse_pem(leaf_pem)
    if len(leaf_c.ski_hex) != 40 || len(leaf_c.aki_hex) != 40 { return 171 }
    if ct_eq_str(leaf_c.aki_hex, inter_c.ski_hex) != 1 { return 172 }
    if ct_eq_str(leaf_c.eku, "serverAuth,clientAuth") != 1 { return 173 }
    if x509_verify_chain_3(leaf_c, inter_c, root_c, "api.rush.local", 1740000000) != 1 { return 174 }
    if x509_verify_chain_3(leaf_c, root_c, inter_c, "api.rush.local", 1740000000) != 0 { return 175 }

    // 2. P-256 self-signed X.509 cert + CSR
    let p_priv = hex_to_buf("c9afa9d845ba75166b5c215767b1d6934e50c3db36e89b127b8a622b120f6721")
    let p_pem = x509_generate_self_signed_p256(p_priv, "p256.rush.local", "RushOrg", "p256.rush.local", "", 1)
    let p_c = x509_parse_pem(p_pem)
    if p_c.valid != 1 || x509_verify_signature(p_c, p_c) != 1 { return 176 }
    let p_csr_pem = csr_generate_p256(p_priv, "svc.rush.local", "RushOrg")
    let p_csr = csr_parse_pem(p_csr_pem)
    if p_csr.valid != 1 || csr_verify(p_csr) != 1 { return 177 }

    // 3. GOST-256 X.509 cert (RFC 9215, INN/OGRN/SNILS) + CSR + issued cert
    let g_priv = hex_to_buf("7a929ade789bb9be10ed359dd39a72c11b60961f49397eee1d19ce9891ec3b28")
    let g_pem = x509_generate_gost256(g_priv, "gost.ru", "OOO Rush", "7707083893", "1027700132195", "11223344595", 1)
    let g_c = x509_parse_pem(g_pem)
    if g_c.valid != 1 || x509_verify_signature(g_c, g_c) != 1 { return 178 }
    let g_csr_pem = csr_generate_gost256(g_priv, "gost-svc.ru", "OOO Rush", "7707083893", "1027700132195")
    let g_csr = csr_parse_pem(g_csr_pem)
    if g_csr.valid != 1 || csr_verify(g_csr) != 1 { return 179 }
    let issued_pem = csr_sign_ed25519(g_csr, root_s, "Root CA", "RushOrg", 7, 0)
    let issued_c = x509_parse_pem(issued_pem)
    if issued_c.valid != 1 || x509_verify_signature(issued_c, root_c) != 1 { return 180 }

    // 4. RFC 5280 CRL v2
    let crl_pem = crl_generate_ed25519(root_s, "Root CA", "RushOrg", 1735689600, 1767225600, "01,0a0b,ff")
    let crl = crl_parse_pem(crl_pem)
    if crl.valid != 1 || crl_verify(crl, root_c) != 1 { return 181 }
    if crl_is_revoked(crl, "0a0b") != 1 || crl_is_revoked(crl, "00ff") != 1 || crl_is_revoked(crl, "02") != 0 { return 182 }

    // 5. RFC 5652 CMS SignedData detached (Ed25519 & GOST-256)
    mut doc = u8_buf(32); u8_write_str(doc, 0, "Contract #42 payload")
    let cms_ed_pem = cms_sign_detached_ed25519(leaf_s, leaf_pem, doc, 20)
    let cms_ed = cms_parse_pem(cms_ed_pem)
    if cms_ed.valid != 1 || cms_verify_detached(cms_ed, doc, 20) != 1 { return 183 }
    let cms_g_pem = cms_sign_detached_gost256(g_priv, g_pem, doc, 20)
    let cms_g = cms_parse_pem(cms_g_pem)
    if cms_g.valid != 1 || cms_verify_detached(cms_g, doc, 20) != 1 { return 184 }
    doc[0] = (doc[0] & 255) ^ 1
    if cms_verify_detached(cms_ed, doc, 20) != 0 || cms_verify_detached(cms_g, doc, 20) != 0 { return 185 }
    return 0
}

fn test_sec_x509_and_der(root_s: u8_buf, leaf_s: u8_buf) -> int {
    // 1. Unique non-1 8-byte serials on generated certs
    let root_pem = x509_generate_self_signed_ed25519(root_s, "Root CA", "RushOrg", "", "", 1)
    mut leaf_p = u8_buf(32); ed25519_public_key(leaf_s, leaf_p)
    let leaf_pem = x509_generate_signed_ed25519(leaf_p, "api.rush.local", "RushOrg", "api.rush.local", "", 0, root_s, "Root CA")
    let root_c = x509_parse_pem(root_pem)
    let leaf_c = x509_parse_pem(leaf_pem)
    if len(root_c.serial_hex) != 16 || len(leaf_c.serial_hex) != 16 { return 201 }
    if ct_eq_str(root_c.serial_hex, leaf_c.serial_hex) == 1 { return 202 }

    // 2. tbs.signature != outer.signatureAlgorithm must be rejected by x509_parse_der
    mut bad_der = u8_buf(root_c.der_len)
    buf_copy(bad_der, 0, root_c.der, 0, root_c.der_len)
    // Flip last byte of outer signatureAlgorithm OID (right before sig BIT STRING)
    let sig_bit_hdr = root_c.sig_off - 3
    bad_der[sig_bit_hdr - 1] = (bad_der[sig_bit_hdr - 1] & 255) ^ 1
    if x509_parse_der(bad_der, 0, root_c.der_len).valid != 0 { return 203 }

    // 3. Unknown critical=TRUE extension must be rejected by x509_parse_der
    // Craft minimal v3 cert DER carrying OID 2.5.29.30 (NameConstraints) critical=TRUE
    mut crit_ext = hex_to_buf("300c0603551d1e0101ff04023000")
    mut tbs_in = asn1_buf_new(256)
    mut v = asn1_buf_new(8); asn1_write_int_i64(v, 2); asn1_write_ctx(tbs_in, 0, 1, v)
    asn1_write_int_i64(tbs_in, 5)
    x509_write_ed25519_alg_id(tbs_in)
    x509_write_name(tbs_in, "Crit", "Org")
    mut val_s = asn1_buf_new(64); asn1_write_time(val_s, 1735689600); asn1_write_time(val_s, 2051222400); asn1_write_seq(tbs_in, val_s)
    x509_write_name(tbs_in, "Crit", "Org")
    mut spki = u8_buf(64); let sn = spki_encode_ed25519_der(leaf_p, spki, 0); asn1_write_raw(tbs_in, spki, 0, sn)
    mut ex_s = asn1_buf_new(32); asn1_write_raw(ex_s, crit_ext, 0, len(crit_ext))
    mut ex_w = asn1_buf_new(48); asn1_write_seq(ex_w, ex_s); asn1_write_ctx(tbs_in, 3, 1, ex_w)
    mut tbs = asn1_buf_new(tbs_in.len + 16); asn1_write_seq(tbs, tbs_in)
    mut sig64 = u8_buf(64); ed25519_sign(leaf_s, tbs.data, 0, tbs.len, sig64, 0)
    mut c_in = asn1_buf_new(tbs.len + 96); asn1_write_raw(c_in, tbs.data, 0, tbs.len); x509_write_ed25519_alg_id(c_in); asn1_write_bit_string(c_in, sig64, 0, 64)
    mut c_der = asn1_buf_new(c_in.len + 16); asn1_write_seq(c_der, c_in)
    if x509_parse_der(c_der.data, 0, c_der.len).valid != 0 { return 204 }

    // 4. Raw DER DN blocks comma-injection spoofing
    let spoof_pem = x509_generate_signed_ed25519(leaf_p, "api.rush.local", "RushOrg", "api.rush.local", "", 0, root_s, "Root CA,O=Evil")
    let spoof_c = x509_parse_pem(spoof_pem)
    if x509_verify_chain(spoof_c, root_c, "api.rush.local", 1740000000) != 0 { return 205 }

    // 5. Wrong curve param OID in SPKI (secp384r1 instead of prime256v1) must be rejected
    let p_priv = hex_to_buf("c9afa9d845ba75166b5c215767b1d6934e50c3db36e89b127b8a622b120f6721")
    let p_pem = x509_generate_self_signed_p256(p_priv, "p256.local", "Org", "p256.local", "", 1)
    mut p_c = x509_parse_pem(p_pem)
    p_c.pub_key_param_oid = "1.3.132.0.34"
    if x509_verify_signature(p_c, p_c) != 0 { return 206 }

    // 6. Strict CRL freshness, revocation & mandatory timestamp in x509_verify_chain_strict
    let crl_pem = crl_generate_ed25519(root_s, "Root CA", "RushOrg", 1735689600, 1740000000, leaf_c.serial_hex)
    let crl = crl_parse_pem(crl_pem)
    if crl.valid != 1 { return 207 }
    if crl_verify_at(crl, root_c, 1750000000) != 0 { return 208 } // expired CRL
    if crl_verify_at(crl, root_c, 1736000000) != 1 { return 209 }
    if x509_verify_chain_strict(leaf_c, root_c, crl, "api.rush.local", 0) != 0 { return 210 } // now <= 0 rejected
    if x509_verify_chain_strict(leaf_c, root_c, crl, "api.rush.local", 1736000000) != 0 { return 211 } // revoked leaf rejected

    let other_crl = crl_parse_pem(crl_generate_ed25519(root_s, "Root CA", "RushOrg", 1735689600, 1740000000, "0badcafe"))
    if x509_verify_chain_strict(leaf_c, root_c, other_crl, "api.rush.local", 1736000000) != 1 { return 217 } // not on the list
    let broken_crl = crl_parse_pem("-----BEGIN X509 CRL-----")
    if broken_crl.valid != 0 { return 218 }
    if x509_verify_chain_strict(leaf_c, root_c, broken_crl, "api.rush.local", 1736000000) != 0 { return 219 } // unreadable CRL is not "no CRL"

    // 7. Strict ECDSA DER parsing (reject negative integer & non-minimal leading 0x00) + high-S reject
    mut neg_der = hex_to_buf("3006020180020101")
    mut tmp64 = u8_buf(64)
    if p256_sig_from_der(neg_der, 0, len(neg_der), tmp64) != -1 { return 212 }
    mut pad_der = hex_to_buf("300702020001020101")
    if p256_sig_from_der(pad_der, 0, len(pad_der), tmp64) != -1 { return 213 }
    mut qa = u8_buf(65); p256_public_key(p_priv, qa)
    mut d32 = u8_buf(32); sha256_bytes(neg_der, 0, 4, d32, 0)
    mut ps = u8_buf(64); p256_ecdsa_sign_digest(p_priv, d32, 32, ps)
    if p256_ecdsa_verify_digest_strict(qa, d32, 32, ps) != 1 { return 214 }
    // Flip s -> n - s (malleable high-S): regular verify accepts, strict verify MUST reject
    let n_mod = hex_to_buf("ffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551")
    mut br = 0
    mut i = 31
    while i >= 0 {
        let diff = (n_mod[i] & 255) - (ps[32 + i] & 255) - br
        if diff < 0 { ps[32 + i] = diff + 256; br = 1 } else { ps[32 + i] = diff; br = 0 }
        i -= 1
    }
    if p256_ecdsa_verify_digest(qa, d32, 32, ps) != 1 { return 215 }
    if p256_ecdsa_verify_digest_strict(qa, d32, 32, ps) != 0 { return 216 }
    return 0
}

fn test_sec_cms_and_pkcs8(root_s: u8_buf, leaf_s: u8_buf) -> int {
    // 1. CMS GOST-256 with RFC 5652 signedAttrs + tamper reject
    let g_priv = hex_to_buf("7a929ade789bb9be10ed359dd39a72c11b60961f49397eee1d19ce9891ec3b28")
    let g_pem = x509_generate_gost256(g_priv, "gost.ru", "OOO Rush", "7707083893", "1027700132195", "11223344595", 1)
    let g_c = x509_parse_pem(g_pem)
    mut doc = u8_buf(32); u8_write_str(doc, 0, "SignedAttrs payload!")
    let cms_sa_pem = cms_sign_detached_attrs_gost256(g_priv, g_pem, doc, 20)
    let cms_sa = cms_parse_pem(cms_sa_pem)
    if cms_sa.valid != 1 || cms_sa.has_signed_attrs != 1 { return 221 }
    if cms_verify_detached(cms_sa, doc, 20) != 1 { return 222 }
    if cms_verify_detached_trusted(cms_sa, doc, 20, g_c, 1740000000) != 1 { return 223 }
    let root_pem = x509_generate_self_signed_ed25519(root_s, "Root CA", "RushOrg", "", "", 1)
    let root_c = x509_parse_pem(root_pem)
    if cms_verify_detached_trusted(cms_sa, doc, 20, root_c, 1740000000) != 0 { return 224 } // untrusted CA rejected
    doc[0] = (doc[0] & 255) ^ 1
    if cms_verify_detached(cms_sa, doc, 20) != 0 { return 225 }

    // 2. Encrypted PKCS#8 (PBES2: PBKDF2-HMAC-SHA256 + AES-256-CBC) round-trip + wrong-password reject
    let plain_pem = pkcs8_encode_ed25519_pem(leaf_s)
    let salt = hex_to_buf("0102030405060708090a0b0c0d0e0f10")
    let iv = hex_to_buf("1112131415161718191a1b1c1d1e1f20")
    let enc_pem = pkcs8_encrypt_pem(plain_pem, "s3cr3t-pass", salt, iv, 1000)
    if len(enc_pem) <= 0 { return 226 }
    let dec_pem = pkcs8_decrypt_pem(enc_pem, "s3cr3t-pass")
    if ct_eq_str(dec_pem, plain_pem) != 1 { return 227 }
    if len(pkcs8_decrypt_pem(enc_pem, "wrong-pass")) != 0 { return 228 }

    // 3. Reject PBES2 with tampered PRF OID (hmacWithSHA256 -> hmacWithSHA1) and trailing garbage
    mut ed = u8_buf(len(enc_pem) + 16)
    let en = pem_decode_first(enc_pem, "ENCRYPTED PRIVATE KEY", ed, 0)
    if en <= 0 { return 229 }
    // Locate hmacWithSHA256 OID tail (02 09 -> 02 07)
    mut idx = 0
    mut found = -1
    while idx + 2 < en {
        if (ed[idx] & 255) == 13 && (ed[idx + 1] & 255) == 2 && (ed[idx + 2] & 255) == 9 {
            found = idx + 2
            break
        }
        idx += 1
    }
    if found < 0 { return 230 }
    ed[found] = 7
    let bad_prf_pem = pem_encode("ENCRYPTED PRIVATE KEY", ed, 0, en)
    if len(pkcs8_decrypt_pem(bad_prf_pem, "s3cr3t-pass")) != 0 { return 231 }
    ed[found] = 9
    mut trail = u8_buf(en + 2); buf_copy(trail, 0, ed, 0, en); trail[en] = 0
    let trail_pem = pem_encode("ENCRYPTED PRIVATE KEY", trail, 0, en + 1)
    if len(pkcs8_decrypt_pem(trail_pem, "s3cr3t-pass")) != 0 { return 232 }

    // 4. Reject inverted validity on X.509 cert (not_before > not_after) and CRL (next_update < this_update)
    let inv_crl_pem = crl_generate_ed25519(root_s, "Root CA", "RushOrg", 1767225600, 1735689600, "")
    if crl_parse_pem(inv_crl_pem).valid != 0 { return 233 }
    mut leaf_p = u8_buf(32); ed25519_public_key(leaf_s, leaf_p)
    mut inv_tbs_in = asn1_buf_new(256)
    mut vv = asn1_buf_new(8); asn1_write_int_i64(vv, 2); asn1_write_ctx(inv_tbs_in, 0, 1, vv)
    asn1_write_int_i64(inv_tbs_in, 9); x509_write_ed25519_alg_id(inv_tbs_in); x509_write_name(inv_tbs_in, "Bad", "Org")
    mut vs = asn1_buf_new(64); asn1_write_time(vs, 2051222400); asn1_write_time(vs, 1735689600); asn1_write_seq(inv_tbs_in, vs)
    x509_write_name(inv_tbs_in, "Bad", "Org")
    mut spk = u8_buf(64); let sn = spki_encode_ed25519_der(leaf_p, spk, 0); asn1_write_raw(inv_tbs_in, spk, 0, sn)
    mut itbs = asn1_buf_new(inv_tbs_in.len + 16); asn1_write_seq(itbs, inv_tbs_in)
    mut isig = u8_buf(64); ed25519_sign(leaf_s, itbs.data, 0, itbs.len, isig, 0)
    mut ic_in = asn1_buf_new(itbs.len + 96); asn1_write_raw(ic_in, itbs.data, 0, itbs.len); x509_write_ed25519_alg_id(ic_in); asn1_write_bit_string(ic_in, isig, 0, 64)
    mut ic_der = asn1_buf_new(ic_in.len + 16); asn1_write_seq(ic_der, ic_in)
    if x509_parse_der(ic_der.data, 0, ic_der.len).valid != 0 { return 234 }

    // 5. Complete projective RCB edge scalars (k=1, k=q-1 => (Gx, -Gy)) on P-256 and GOST-256
    let k1 = hex_to_buf("0000000000000000000000000000000000000000000000000000000000000001")
    let pk_qm1 = hex_to_buf("ffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632550")
    mut p1 = u8_buf(65); mut pq = u8_buf(65)
    if p256_public_key(k1, p1) != 65 || p256_public_key(pk_qm1, pq) != 65 { return 235 }
    if ct_eq_buf(p1, 1, pq, 1, 32) != 1 { return 236 } // same X coordinate
    if ct_eq_buf(p1, 33, pq, 33, 32) != 0 { return 237 } // negated Y coordinate
    let gk_qm1 = hex_to_buf("8000000000000000000000000000000150fe8a1892976154c59cfc193accf5b2")
    mut g1 = u8_buf(64); mut gq = u8_buf(64)
    if gost3410_256_public_key(k1, g1) != 64 || gost3410_256_public_key(gk_qm1, gq) != 64 { return 238 }
    if ct_eq_buf(g1, 0, gq, 0, 32) != 1 { return 239 } // same X_le coordinate
    if ct_eq_buf(g1, 32, gq, 32, 32) != 0 { return 240 } // negated Y_le coordinate
    return 0
}

run_tests()
