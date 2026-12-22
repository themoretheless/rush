// X.509 v3 Certificate Parser, Verifier, Generator & RFC 8410 PKCS#8/SPKI (Pure Rush)

struct X509Cert {
    valid: int,
    version: int,
    serial_hex: str,
    sig_alg_oid: str,
    sig_alg_name: str,
    issuer_cn: str,
    issuer_dn: str,
    subject_cn: str,
    subject_dn: str,
    not_before: int,
    not_after: int,
    pub_key_alg_oid: str,
    pub_key_param_oid: str,
    pub_key: u8_buf,
    pub_key_len: int,
    dn_spans: i64_buf, // [issuer_der_off, issuer_der_len, subject_der_off, subject_der_len]
    is_ca: int,
    path_len: int,
    key_usage: int,
    san_dns: str,
    san_ips: str,
    eku: str,
    ski_hex: str,
    aki_hex: str,
    fingerprint_sha256: str,
    der: u8_buf,
    der_len: int,
    tbs_off: int,
    tbs_len: int,
    sig_off: int,
    sig_len: int,
}

fn x509_empty_cert() -> X509Cert {
    return X509Cert {
        valid: 0,
        version: 0,
        serial_hex: "",
        sig_alg_oid: "",
        sig_alg_name: "",
        issuer_cn: "",
        issuer_dn: "",
        subject_cn: "",
        subject_dn: "",
        not_before: 0,
        not_after: 0,
        pub_key_alg_oid: "",
        pub_key_param_oid: "",
        pub_key: u8_buf(0),
        pub_key_len: 0,
        dn_spans: i64_buf(4),
        is_ca: 0,
        path_len: -1,
        key_usage: 0,
        san_dns: "",
        san_ips: "",
        eku: "",
        ski_hex: "",
        aki_hex: "",
        fingerprint_sha256: "",
        der: u8_buf(0),
        der_len: 0,
        tbs_off: 0,
        tbs_len: 0,
        sig_off: 0,
        sig_len: 0,
    }
}

fn x509_sig_alg_label(oid: str) -> str {
    if oid == "1.3.101.112" { return "Ed25519" }
    if oid == "1.3.101.113" { return "Ed448" }
    if oid == "1.2.840.10045.4.3.2" { return "ECDSA-SHA256" }
    if oid == "1.2.840.10045.4.3.3" { return "ECDSA-SHA384" }
    if oid == "1.2.840.113549.1.1.11" { return "RSA-SHA256" }
    if oid == "1.2.840.113549.1.1.12" { return "RSA-SHA384" }
    if oid == "1.2.840.113549.1.1.13" { return "RSA-SHA512" }
    if oid == "1.2.643.7.1.1.3.2" { return "GOST3410-2012-256" }
    if oid == "1.2.643.7.1.1.3.3" { return "GOST3410-2012-512" }
    return oid
}

// Appends one entry whole or not at all. Returns the new length, or -1 when the entry does
// not fit: a list cut short could match a name, or miss a serial, that the signed data does
// not contain, so callers treat -1 as a parse failure.
fn x509_append_csv(mut dst: u8_buf, pos: int, src: u8_buf, off: int, n: int) -> int {
    mut p = pos
    if p < 0 || n < 0 || p + 1 + n > len(dst) { return -1 }
    if p > 0 && p < len(dst) {
        dst[p] = 44 // ','
        p += 1
    }
    mut i = 0
    while i < n && p < len(dst) {
        dst[p] = src[off + i] & 255
        p += 1
        i += 1
    }
    return p
}

fn x509_format_ipv4(buf: u8_buf, off: int) -> str {
    mut out = u8_buf(20)
    mut p = u8_write_int(out, 0, buf[off] & 255)
    out[p] = 46; p += 1
    p += u8_write_int(out, p, buf[off + 1] & 255)
    out[p] = 46; p += 1
    p += u8_write_int(out, p, buf[off + 2] & 255)
    out[p] = 46; p += 1
    p += u8_write_int(out, p, buf[off + 3] & 255)
    return str_from_u8(out, 0, p)
}

fn x509_format_ipv6(buf: u8_buf, off: int) -> str {
    mut hex = u8_buf(20)
    let _wh = u8_write_str(hex, 0, "0123456789abcdef")
    mut out = u8_buf(48)
    mut p = 0
    mut i = 0
    while i < 8 {
        if i > 0 { out[p] = 58; p += 1 }
        let b0 = buf[off + i * 2] & 255
        let b1 = buf[off + i * 2 + 1] & 255
        out[p] = hex[(b0 >> 4) & 15]
        out[p + 1] = hex[b0 & 15]
        out[p + 2] = hex[(b1 >> 4) & 15]
        out[p + 3] = hex[b1 & 15]
        p += 4
        i += 1
    }
    return str_from_u8(out, 0, p)
}

fn x509_parse_dn(buf: u8_buf, off: int, end: int, mut out_cn: u8_buf, mut out_dn: u8_buf, mut lens: i64_buf) {
    mut cn_p = 0
    mut dn_p = 0
    mut pos = off
    while pos < end {
        let rdn = asn1_read_tlv(buf, pos, end)
        if rdn.ok == 0 || rdn.tag != 49 { break } // SET
        mut rpos = rdn.val_off
        let rend = rdn.val_off + rdn.val_len
        while rpos < rend {
            let atv = asn1_read_tlv(buf, rpos, rend)
            if atv.ok == 0 || atv.tag != 48 { break } // SEQUENCE
            let oid_t = asn1_read_tlv(buf, atv.val_off, atv.val_off + atv.val_len)
            if oid_t.ok != 0 && oid_t.tag == 6 {
                let val_t = asn1_read_tlv(buf, oid_t.next_off, atv.val_off + atv.val_len)
                if val_t.ok != 0 {
                    let oid_s = asn1_oid_to_str(buf, oid_t.val_off, oid_t.val_len)
                    mut k = ""
                    if oid_s == "2.5.4.3" {
                        k = "CN="
                        cn_p = 0
                        mut ci = 0
                        while ci < val_t.val_len && cn_p < len(out_cn) {
                            out_cn[cn_p] = buf[val_t.val_off + ci] & 255
                            cn_p += 1
                            ci += 1
                        }
                    } else if oid_s == "2.5.4.10" { k = "O=" }
                    else if oid_s == "2.5.4.11" { k = "OU=" }
                    else if oid_s == "2.5.4.6" { k = "C=" }
                    else if oid_s == "1.2.643.3.131.1.1" { k = "INN=" }
                    else if oid_s == "1.2.643.100.1" { k = "OGRN=" }
                    else if oid_s == "1.2.643.100.3" { k = "SNILS=" }
                    else if oid_s == "1.2.643.100.4" { k = "INNLE=" }
                    else if oid_s == "1.2.643.100.5" { k = "OGRNIP=" }
                    else { k = "ATTR=" }
                    if dn_p > 0 && dn_p < len(out_dn) { out_dn[dn_p] = 44; dn_p += 1 }
                    if dn_p + len(k) < len(out_dn) {
                        dn_p += u8_write_str(out_dn, dn_p, k)
                    }
                    mut vi = 0
                    while vi < val_t.val_len && dn_p < len(out_dn) {
                        out_dn[dn_p] = buf[val_t.val_off + vi] & 255
                        dn_p += 1
                        vi += 1
                    }
                }
            }
            rpos = atv.next_off
        }
        pos = rdn.next_off
    }
    lens[0] = cn_p
    lens[1] = dn_p
    return 0
}

pub fn x509_fingerprint_sha256(der: u8_buf, off: int, n: int) -> str {
    if n <= 0 || off < 0 || off + n > len(der) { return "" }
    return sha256_hex(der, off, n)
}

pub fn x509_normalize_hex_lower(s: str) -> str {
    let n = len(s)
    if n <= 0 { return "" }
    mut out = u8_buf(n + 4)
    mut src = u8_buf(n + 4)
    u8_write_str(src, 0, s)
    mut w = 0
    mut i = 0
    while i < n {
        let ch = src[i] & 255
        if ch == 58 || ch == 32 || ch == 45 { i += 1; continue } // ignore ':', ' ', '-'
        if ch >= 65 && ch <= 70 { out[w] = ch + 32; w += 1 }
        else { out[w] = ch; w += 1 }
        i += 1
    }
    return str_from_u8(out, 0, w)
}

pub fn x509_pin_matches(cert_fp_hex: str, expected_pin_hex: str) -> int {
    let a = x509_normalize_hex_lower(cert_fp_hex)
    let b = x509_normalize_hex_lower(expected_pin_hex)
    if len(a) != 64 || len(b) != 64 { return 0 }
    return ct_eq_str(a, b)
}

// pathLenConstraint: a non-negative INTEGER in its shortest form, -1 for anything else.
// Values no chain can reach are all the same.
fn x509_path_len(der: u8_buf, off: int, n: int) -> int {
    if n < 1 || (der[off] & 128) != 0 { return -1 }
    if n > 1 && der[off] == 0 && (der[off + 1] & 128) == 0 { return -1 }
    if n > 4 { return 2147483647 }
    mut v = 0
    mut i = 0
    while i < n {
        v = (v << 8) + (der[off + i] & 255)
        i += 1
    }
    return v
}

// Remembers the OID of an extension in `seen` ([count, offset, length, ...]).
// Returns 0 when it occurred before (RFC 5280 sec 4.2) or there are absurdly many.
fn x509_ext_is_new(der: u8_buf, off: int, end: int, mut seen: i64_buf) -> int {
    let oid = asn1_read_tlv(der, off, end)
    if oid.ok == 0 || oid.tag != 6 { return 0 }
    let n = seen[0]
    if n * 2 + 2 >= len(seen) { return 0 }
    mut i = 0
    while i < n {
        if seen[i * 2 + 2] == oid.val_len {
            mut k = 0
            while k < oid.val_len && der[seen[i * 2 + 1] + k] == der[oid.val_off + k] { k += 1 }
            if k == oid.val_len { return 0 }
        }
        i += 1
    }
    seen[n * 2 + 1] = oid.val_off
    seen[n * 2 + 2] = oid.val_len
    seen[0] = n + 1
    return 1
}

// A malformed extension rejects the whole certificate (res[5]): RFC 5280 leaves no safe reading of it.
fn x509_parse_extensions(der: u8_buf, start_pos: int, tbs_end: int, mut dns_b: u8_buf, mut ip_b: u8_buf, mut res: i64_buf) {
    mut pos = start_pos
    mut seen = i64_buf(129) // 64 extensions
    while pos < tbs_end {
        let opt = asn1_read_tlv(der, pos, tbs_end)
        if opt.ok == 0 { res[5] = 1; return 0 }
        if opt.tag == 163 {
            let exts = asn1_read_tlv(der, opt.val_off, opt.val_off + opt.val_len)
            if exts.ok == 0 || exts.tag != 48 { res[5] = 1; return 0 }
            mut epos = exts.val_off
            let eend = exts.val_off + exts.val_len
            while epos < eend {
                let ext = asn1_read_tlv(der, epos, eend)
                if ext.ok == 0 || ext.tag != 48 { res[5] = 1; return 0 }
                if x509_ext_is_new(der, ext.val_off, ext.val_off + ext.val_len, seen) == 0 { res[5] = 1; return 0 }
                x509_parse_one_ext(der, ext.val_off, ext.val_off + ext.val_len, dns_b, ip_b, res)
                if res[5] != 0 { return 0 }
                epos = ext.next_off
            }
        }
        pos = opt.next_off
    }
    return 0
}

fn x509_is_known_ext_oid(oid: str) -> int {
    if oid == "2.5.29.19" { return 1 } // BasicConstraints
    if oid == "2.5.29.15" { return 1 } // KeyUsage
    if oid == "2.5.29.17" { return 1 } // SubjectAltName
    if oid == "2.5.29.37" { return 1 } // ExtendedKeyUsage
    if oid == "2.5.29.14" { return 1 } // SubjectKeyIdentifier
    if oid == "2.5.29.35" { return 1 } // AuthorityKeyIdentifier
    return 0
}

fn x509_parse_one_ext(der: u8_buf, off: int, xe: int, mut dns_b: u8_buf, mut ip_b: u8_buf, mut res: i64_buf) {
    let ex_oid_t = asn1_read_tlv(der, off, xe)
    if ex_oid_t.ok == 0 || ex_oid_t.tag != 6 { res[5] = 1; return 0 }
    let ex_oid = asn1_oid_to_str(der, ex_oid_t.val_off, ex_oid_t.val_len)
    mut critical = 0
    mut nt = asn1_read_tlv(der, ex_oid_t.next_off, xe)
    if nt.ok != 0 && nt.tag == 1 {
        if nt.val_len > 0 && (der[nt.val_off] & 255) != 0 { critical = 1 }
        nt = asn1_read_tlv(der, nt.next_off, xe)
    }
    if nt.ok == 0 || nt.tag != 4 { res[5] = 1; return 0 }
    // RFC 5280 sec 4.2: reject unknown critical extensions
    if critical != 0 && x509_is_known_ext_oid(ex_oid) == 0 {
        res[5] = 1
        return 0
    }
    let ev_off = nt.val_off
    let ev_end = nt.val_off + nt.val_len
    if ex_oid == "2.5.29.19" {
        let bc = asn1_read_tlv(der, ev_off, ev_end)
        if bc.ok == 0 || bc.tag != 48 { res[5] = 1; return 0 }
        if bc.val_len > 0 {
            mut bp = bc.val_off
            let be = bc.val_off + bc.val_len
            if bp < be {
                let bt = asn1_read_tlv(der, bp, be)
                if bt.ok == 0 { res[5] = 1; return 0 }
                if bt.tag == 1 {
                    if bt.val_len > 0 && (der[bt.val_off] & 255) != 0 { res[0] = 1 }
                    bp = bt.next_off
                }
                if bp < be {
                    let pt = asn1_read_tlv(der, bp, be)
                    if pt.ok == 0 || pt.tag != 2 { res[5] = 1; return 0 }
                    let limit = x509_path_len(der, pt.val_off, pt.val_len)
                    if limit < 0 { res[5] = 1; return 0 }
                    res[1] = limit
                }
            }
        }
    } else if ex_oid == "2.5.29.15" {
        let ku = asn1_read_tlv(der, ev_off, ev_end)
        if ku.ok == 0 || ku.tag != 3 || ku.val_len < 2 { res[5] = 1; return 0 }
        res[2] = der[ku.val_off + 1] & 255
    } else if ex_oid == "2.5.29.17" {
        let san = asn1_read_tlv(der, ev_off, ev_end)
        if san.ok == 0 || san.tag != 48 || san.val_len == 0 { res[5] = 1; return 0 }
        if san.val_len > 0 {
            mut sp = san.val_off
            let se = san.val_off + san.val_len
            while sp < se {
                let gn = asn1_read_tlv(der, sp, se)
                if gn.ok == 0 { res[5] = 1; return 0 }
                // A subjectAltName list that cannot be kept whole rejects the certificate (res[5]).
                if gn.tag == 130 {
                    res[3] = x509_append_csv(dns_b, res[3], der, gn.val_off, gn.val_len)
                    if res[3] < 0 { res[3] = 0; res[5] = 1; return 0 }
                } else if gn.tag == 135 {
                    if gn.val_len == 4 {
                        let ips = x509_format_ipv4(der, gn.val_off)
                        mut tmp = u8_buf(len(ips) + 2)
                        let wn = u8_write_str(tmp, 0, ips)
                        res[4] = x509_append_csv(ip_b, res[4], tmp, 0, wn)
                        if res[4] < 0 { res[4] = 0; res[5] = 1; return 0 }
                    } else if gn.val_len == 16 {
                        let ips = x509_format_ipv6(der, gn.val_off)
                        mut tmp = u8_buf(len(ips) + 2)
                        let wn = u8_write_str(tmp, 0, ips)
                        res[4] = x509_append_csv(ip_b, res[4], tmp, 0, wn)
                        if res[4] < 0 { res[4] = 0; res[5] = 1; return 0 }
                    } else {
                        res[5] = 1
                        return 0
                    }
                }
                sp = gn.next_off
            }
        }
    }
    return 0
}

fn x509_eku_label(oid: str) -> str {
    if oid == "1.3.6.1.5.5.7.3.1" { return "serverAuth" }
    if oid == "1.3.6.1.5.5.7.3.2" { return "clientAuth" }
    if oid == "1.3.6.1.5.5.7.3.3" { return "codeSigning" }
    if oid == "1.3.6.1.5.5.7.3.4" { return "emailProtection" }
    if oid == "1.3.6.1.5.5.7.3.8" { return "timeStamping" }
    return oid
}

fn x509_parse_one_ext_rfc5280(
    der: u8_buf, off: int, xe: int,
    mut eku_b: u8_buf, mut ski_b: u8_buf, mut aki_b: u8_buf, mut lens: i64_buf
) -> int {
    let ex_oid_t = asn1_read_tlv(der, off, xe)
    if ex_oid_t.ok == 0 || ex_oid_t.tag != 6 { return 0 }
    let ex_oid = asn1_oid_to_str(der, ex_oid_t.val_off, ex_oid_t.val_len)
    mut nt = asn1_read_tlv(der, ex_oid_t.next_off, xe)
    if nt.ok != 0 && nt.tag == 1 { nt = asn1_read_tlv(der, nt.next_off, xe) }
    if nt.ok == 0 || nt.tag != 4 { return 0 }
    let ev_off = nt.val_off
    let ev_end = nt.val_off + nt.val_len

    if ex_oid == "2.5.29.37" {
        let seq = asn1_read_tlv(der, ev_off, ev_end)
        if seq.ok == 0 || seq.tag != 48 || seq.val_len == 0 { lens[3] = 1; return 0 }
        if seq.val_len > 0 {
            mut p = seq.val_off
            let se = seq.val_off + seq.val_len
            while p < se {
                let ot = asn1_read_tlv(der, p, se)
                if ot.ok == 0 || ot.tag != 6 { lens[3] = 1; return 0 }
                let lbl = x509_eku_label(asn1_oid_to_str(der, ot.val_off, ot.val_len))
                mut tb = u8_buf(len(lbl) + 2)
                let wn = u8_write_str(tb, 0, lbl)
                let eku_n = x509_append_csv(eku_b, lens[0], tb, 0, wn)
                if eku_n < 0 { break }
                lens[0] = eku_n
                p = ot.next_off
            }
        }
    } else if ex_oid == "2.5.29.14" {
        let sk = asn1_read_tlv(der, ev_off, ev_end)
        if sk.ok == 0 || sk.tag != 4 { lens[3] = 1; return 0 }
        if sk.val_len > 0 {
            let hx = crypto_bytes_to_hex(der, sk.val_off, sk.val_len)
            lens[1] = u8_write_str(ski_b, 0, hx)
        }
    } else if ex_oid == "2.5.29.35" {
        let ak = asn1_read_tlv(der, ev_off, ev_end)
        if ak.ok == 0 || ak.tag != 48 { lens[3] = 1; return 0 }
        if ak.val_len > 0 {
            mut ap = ak.val_off
            let ae = ak.val_off + ak.val_len
            while ap < ae {
                let f = asn1_read_tlv(der, ap, ae)
                if f.ok == 0 { lens[3] = 1; return 0 }
                if f.tag == 128 && f.val_len > 0 {
                    let hx = crypto_bytes_to_hex(der, f.val_off, f.val_len)
                    lens[2] = u8_write_str(aki_b, 0, hx)
                    break
                }
                ap = f.next_off
            }
        }
    }
    return 0
}

fn x509_parse_ext_rfc5280(
    der: u8_buf, start_pos: int, tbs_end: int,
    mut eku_b: u8_buf, mut ski_b: u8_buf, mut aki_b: u8_buf, mut lens: i64_buf
) -> int {
    mut pos = start_pos
    while pos < tbs_end {
        let opt = asn1_read_tlv(der, pos, tbs_end)
        if opt.ok == 0 { break }
        if opt.tag == 163 {
            let exts = asn1_read_tlv(der, opt.val_off, opt.val_off + opt.val_len)
            if exts.ok != 0 && exts.tag == 48 {
                mut epos = exts.val_off
                let eend = exts.val_off + exts.val_len
                while epos < eend {
                    let ext = asn1_read_tlv(der, epos, eend)
                    if ext.ok == 0 || ext.tag != 48 { break }
                    x509_parse_one_ext_rfc5280(der, ext.val_off, ext.val_off + ext.val_len, eku_b, ski_b, aki_b, lens)
                    epos = ext.next_off
                }
            }
        }
        pos = opt.next_off
    }
    return 0
}

fn x509_extract_param_oid(der: u8_buf, off: int, end: int) -> str {
    if off >= end { return "" }
    let pt = asn1_read_tlv(der, off, end)
    if pt.ok == 0 { return "" }
    if pt.tag == 6 {
        return asn1_oid_to_str(der, pt.val_off, pt.val_len)
    }
    if pt.tag == 48 {
        let p0 = asn1_read_tlv(der, pt.val_off, pt.val_off + pt.val_len)
        if p0.ok != 0 && p0.tag == 6 {
            return asn1_oid_to_str(der, p0.val_off, p0.val_len)
        }
    }
    return ""
}

fn x509_der_dn_eq(a: u8_buf, a_off: int, a_len: int, b: u8_buf, b_off: int, b_len: int) -> int {
    if a_len <= 0 || a_len != b_len { return 0 }
    if a_off < 0 || a_off + a_len > len(a) || b_off < 0 || b_off + b_len > len(b) { return 0 }
    return ct_eq_buf(a, a_off, b, b_off, a_len)
}

fn x509_derive_serial(pub_b: u8_buf, pub_len: int, cn: str, ca_cn: str, mut out8: u8_buf) -> int {
    let cl = len(cn)
    let al = len(ca_cn)
    mut inp = u8_buf(pub_len + cl + al + 4)
    buf_copy(inp, 0, pub_b, 0, pub_len)
    if cl > 0 { u8_write_str(inp, pub_len, cn) }
    if al > 0 { u8_write_str(inp, pub_len + cl, ca_cn) }
    mut h = u8_buf(32)
    sha256_bytes(inp, 0, pub_len + cl + al, h, 0)
    buf_copy(out8, 0, h, 0, 8)
    // Always positive, non-zero, minimal 8-byte ASN.1 INTEGER (bit 7 = 0, bit 6 = 1 so no leading 0x00 needed)
    out8[0] = ((out8[0] & 63) + 64)
    buf_fill(h, 0)
    return 8
}

fn x509_write_serial_for(mut tbs_inner: Asn1Buf, pub_b: u8_buf, pub_len: int, cn: str, ca_cn: str) -> int {
    mut ser8 = u8_buf(8)
    x509_derive_serial(pub_b, pub_len, cn, ca_cn, ser8)
    return asn1_write_tlv(tbs_inner, 2, ser8, 0, 8)
}

pub fn x509_parse_der(raw_der: u8_buf, off: int, der_len: int) -> X509Cert {
    if der_len <= 0 || off < 0 || off + der_len > len(raw_der) { return x509_empty_cert() }
    mut der = u8_buf(der_len)
    buf_copy(der, 0, raw_der, off, der_len)

    let outer = asn1_read_tlv(der, 0, der_len)
    if outer.ok == 0 || outer.tag != 48 || outer.next_off != der_len {
        return x509_empty_cert()
    }
    let cert_end = outer.val_off + outer.val_len

    // 1. tbsCertificate
    let tbs = asn1_read_tlv(der, outer.val_off, cert_end)
    if tbs.ok == 0 || tbs.tag != 48 { return x509_empty_cert() }
    let tbs_off = tbs.hdr_off
    let tbs_len = tbs.next_off - tbs.hdr_off
    let tbs_end = tbs.val_off + tbs.val_len
    mut pos = tbs.val_off

    // 2. signatureAlgorithm
    let sig_alg = asn1_read_tlv(der, tbs.next_off, cert_end)
    if sig_alg.ok == 0 || sig_alg.tag != 48 { return x509_empty_cert() }
    let sig_alg_oid_t = asn1_read_tlv(der, sig_alg.val_off, sig_alg.val_off + sig_alg.val_len)
    if sig_alg_oid_t.ok == 0 || sig_alg_oid_t.tag != 6 { return x509_empty_cert() }
    let sig_alg_oid = asn1_oid_to_str(der, sig_alg_oid_t.val_off, sig_alg_oid_t.val_len)

    // 3. signatureValue (BIT STRING)
    let sig_val = asn1_read_tlv(der, sig_alg.next_off, cert_end)
    if sig_val.ok == 0 || sig_val.tag != 3 || sig_val.val_len < 1 { return x509_empty_cert() }
    if (der[sig_val.val_off] & 255) != 0 { return x509_empty_cert() }
    let sig_off = sig_val.val_off + 1
    let sig_len = sig_val.val_len - 1

    // Parse tbsCertificate fields
    mut version = 1
    let t0 = asn1_read_tlv(der, pos, tbs_end)
    if t0.ok == 0 { return x509_empty_cert() }
    if t0.tag == 160 { // [0] EXPLICIT Version
        let vt = asn1_read_tlv(der, t0.val_off, t0.val_off + t0.val_len)
        if vt.ok == 0 || vt.tag != 2 || vt.val_len != 1 { return x509_empty_cert() }
        version = (der[vt.val_off] & 255) + 1
        pos = t0.next_off
    }

    // serialNumber
    let ser = asn1_read_tlv(der, pos, tbs_end)
    if ser.ok == 0 || ser.tag != 2 { return x509_empty_cert() }
    let serial_hex = crypto_bytes_to_hex(der, ser.val_off, ser.val_len)
    pos = ser.next_off

    // tbs.signature must match outer signatureAlgorithm byte-for-byte (RFC 5280 sec 4.1.1.2)
    let tbs_sig = asn1_read_tlv(der, pos, tbs_end)
    if tbs_sig.ok == 0 || tbs_sig.tag != 48 { return x509_empty_cert() }
    let tbs_sig_len = tbs_sig.next_off - tbs_sig.hdr_off
    let outer_sig_len = sig_alg.next_off - sig_alg.hdr_off
    if tbs_sig_len != outer_sig_len || ct_eq_buf(der, tbs_sig.hdr_off, der, sig_alg.hdr_off, tbs_sig_len) != 1 {
        return x509_empty_cert()
    }
    pos = tbs_sig.next_off

    // issuer
    let issuer = asn1_read_tlv(der, pos, tbs_end)
    if issuer.ok == 0 || issuer.tag != 48 { return x509_empty_cert() }
    let issuer_der_off = issuer.hdr_off
    let issuer_der_len = issuer.next_off - issuer.hdr_off
    mut icn_b = u8_buf(256)
    mut idn_b = u8_buf(1024)
    mut ilens = i64_buf(2)
    x509_parse_dn(der, issuer.val_off, issuer.val_off + issuer.val_len, icn_b, idn_b, ilens)
    let issuer_cn = str_from_u8(icn_b, 0, ilens[0])
    let issuer_dn = str_from_u8(idn_b, 0, ilens[1])
    pos = issuer.next_off

    // validity
    let validity = asn1_read_tlv(der, pos, tbs_end)
    if validity.ok == 0 || validity.tag != 48 { return x509_empty_cert() }
    let nb_t = asn1_read_tlv(der, validity.val_off, validity.val_off + validity.val_len)
    if nb_t.ok == 0 { return x509_empty_cert() }
    let na_t = asn1_read_tlv(der, nb_t.next_off, validity.val_off + validity.val_len)
    if na_t.ok == 0 { return x509_empty_cert() }
    let not_before = asn1_parse_time(nb_t.tag, der, nb_t.val_off, nb_t.val_len)
    let not_after = asn1_parse_time(na_t.tag, der, na_t.val_off, na_t.val_len)
    if not_before < 0 || not_after < 0 || not_before > not_after { return x509_empty_cert() }
    pos = validity.next_off

    // subject
    let subject = asn1_read_tlv(der, pos, tbs_end)
    if subject.ok == 0 || subject.tag != 48 { return x509_empty_cert() }
    let subject_der_off = subject.hdr_off
    let subject_der_len = subject.next_off - subject.hdr_off
    mut scn_b = u8_buf(256)
    mut sdn_b = u8_buf(1024)
    mut slens = i64_buf(2)
    x509_parse_dn(der, subject.val_off, subject.val_off + subject.val_len, scn_b, sdn_b, slens)
    let subject_cn = str_from_u8(scn_b, 0, slens[0])
    let subject_dn = str_from_u8(sdn_b, 0, slens[1])
    pos = subject.next_off

    // subjectPublicKeyInfo
    let spki = asn1_read_tlv(der, pos, tbs_end)
    if spki.ok == 0 || spki.tag != 48 { return x509_empty_cert() }
    let spki_end = spki.val_off + spki.val_len
    let pk_alg = asn1_read_tlv(der, spki.val_off, spki_end)
    if pk_alg.ok == 0 || pk_alg.tag != 48 { return x509_empty_cert() }
    let pk_oid_t = asn1_read_tlv(der, pk_alg.val_off, pk_alg.val_off + pk_alg.val_len)
    if pk_oid_t.ok == 0 || pk_oid_t.tag != 6 { return x509_empty_cert() }
    let pk_alg_oid = asn1_oid_to_str(der, pk_oid_t.val_off, pk_oid_t.val_len)
    let pk_param_oid = x509_extract_param_oid(der, pk_oid_t.next_off, pk_alg.val_off + pk_alg.val_len)
    let pk_bit = asn1_read_tlv(der, pk_alg.next_off, spki_end)
    if pk_bit.ok == 0 || pk_bit.tag != 3 || pk_bit.val_len < 1 { return x509_empty_cert() }
    let pk_len = pk_bit.val_len - 1
    mut pk_bytes = u8_buf(pk_len)
    if pk_len > 0 { buf_copy(pk_bytes, 0, der, pk_bit.val_off + 1, pk_len) }
    pos = spki.next_off

    // Optional extensions [3] EXPLICIT
    // Sized from the certificate so every subjectAltName entry fits: a dNSName adds at most
    // its DER length, an iPAddress at most three text bytes per DER byte.
    mut dns_b = u8_buf(der_len + 16)
    mut ip_b = u8_buf(3 * der_len + 16)
    mut ext_res = i64_buf(6) // [is_ca, path_len, key_usage, dns_p, ip_p, unknown critical, malformed or SAN overflow]
    ext_res[1] = -1
    x509_parse_extensions(der, pos, tbs_end, dns_b, ip_b, ext_res)
    if ext_res[5] != 0 { return x509_empty_cert() } // reject unknown critical extension

    mut eku_b = u8_buf(256)
    mut ski_b = u8_buf(128)
    mut aki_b = u8_buf(128)
    mut rfc_lens = i64_buf(4) // [eku, ski, aki, malformed]
    x509_parse_ext_rfc5280(der, pos, tbs_end, eku_b, ski_b, aki_b, rfc_lens)
    if rfc_lens[3] != 0 { return x509_empty_cert() }

    mut dn_spans = i64_buf(4)
    dn_spans[0] = issuer_der_off
    dn_spans[1] = issuer_der_len
    dn_spans[2] = subject_der_off
    dn_spans[3] = subject_der_len
    let fp = x509_fingerprint_sha256(der, 0, der_len)
    return X509Cert {
        valid: 1,
        version: version,
        serial_hex: serial_hex,
        sig_alg_oid: sig_alg_oid,
        sig_alg_name: x509_sig_alg_label(sig_alg_oid),
        issuer_cn: issuer_cn,
        issuer_dn: issuer_dn,
        subject_cn: subject_cn,
        subject_dn: subject_dn,
        not_before: not_before,
        not_after: not_after,
        pub_key_alg_oid: pk_alg_oid,
        pub_key_param_oid: pk_param_oid,
        pub_key: pk_bytes,
        pub_key_len: pk_len,
        dn_spans: dn_spans,
        is_ca: ext_res[0],
        path_len: ext_res[1],
        key_usage: ext_res[2],
        san_dns: str_from_u8(dns_b, 0, ext_res[3]),
        san_ips: str_from_u8(ip_b, 0, ext_res[4]),
        eku: str_from_u8(eku_b, 0, rfc_lens[0]),
        ski_hex: str_from_u8(ski_b, 0, rfc_lens[1]),
        aki_hex: str_from_u8(aki_b, 0, rfc_lens[2]),
        fingerprint_sha256: fp,
        der: der,
        der_len: der_len,
        tbs_off: tbs_off,
        tbs_len: tbs_len,
        sig_off: sig_off,
        sig_len: sig_len,
    }
}

pub fn x509_parse_pem(pem: str) -> X509Cert {
    let n = len(pem)
    if n <= 0 { return x509_empty_cert() }
    mut der = u8_buf(n + 16)
    let dn = pem_decode_first(pem, "CERTIFICATE", der, 0)
    if dn <= 0 { return x509_empty_cert() }
    return x509_parse_der(der, 0, dn)
}

pub fn x509_is_valid_at(cert: X509Cert, unix_secs: int) -> int {
    if cert.valid == 0 { return 0 }
    if cert.not_before < 0 || cert.not_after < 0 { return 0 }
    if unix_secs >= cert.not_before && unix_secs <= cert.not_after { return 1 }
    return 0
}

fn x509_lower_eq_bytes(a: u8_buf, a_off: int, a_len: int, b: u8_buf, b_off: int, b_len: int) -> int {
    if a_len != b_len { return 0 }
    mut i = 0
    while i < a_len {
        mut ca = a[a_off + i] & 255
        mut cb = b[b_off + i] & 255
        if ca >= 65 && ca <= 90 { ca += 32 }
        if cb >= 65 && cb <= 90 { cb += 32 }
        if ca != cb { return 0 }
        i += 1
    }
    return 1
}

fn x509_is_ipv4_literal(buf: u8_buf, n: int) -> int {
    if n < 7 || n > 15 { return 0 }
    mut dots = 0
    mut i = 0
    while i < n {
        let c = buf[i] & 255
        if c == 46 { dots += 1 }
        else if c < 48 || c > 57 { return 0 }
        i += 1
    }
    if dots == 3 { return 1 }
    return 0
}

// RFC 6125 single-label wildcard DNS matching.
fn x509_dns_match(pat: u8_buf, p_off: int, p_len: int, host: u8_buf, h_len: int) -> int {
    if p_len == 0 || h_len == 0 { return 0 }
    if x509_lower_eq_bytes(pat, p_off, p_len, host, 0, h_len) == 1 { return 1 }
    if x509_is_ipv4_literal(host, h_len) != 0 || u8_find_byte(host, 0, h_len, 58) >= 0 { return 0 }
    if p_len >= 4 && (pat[p_off] & 255) == 42 && (pat[p_off + 1] & 255) == 46 {
        let suf_off = p_off + 2
        let suf_len = p_len - 2
        // Disallow trailing dot or leading dot or bare TLD suffix
        if (pat[suf_off] & 255) == 46 || (pat[suf_off + suf_len - 1] & 255) == 46 { return 0 }
        if u8_find_byte(pat, suf_off, suf_off + suf_len, 46) < 0 { return 0 }
        let dot = u8_find_byte(host, 0, h_len, 46)
        if dot <= 0 { return 0 }
        let h_suf_off = dot + 1
        let h_suf_len = h_len - h_suf_off
        return x509_lower_eq_bytes(pat, suf_off, suf_len, host, h_suf_off, h_suf_len)
    }
    return 0
}

fn x509_csv_match(csv: str, host: u8_buf, h_len: int, allow_wildcard: int) -> int {
    let n = len(csv)
    if n <= 0 { return 0 }
    mut b = u8_buf(n + 2)
    u8_write_str(b, 0, csv)
    mut s = 0
    while s < n {
        let comma = u8_find_byte(b, s, n, 44)
        mut e = comma
        if e < 0 { e = n }
        let elen = e - s
        if elen > 0 {
            if allow_wildcard != 0 {
                if x509_dns_match(b, s, elen, host, h_len) == 1 { return 1 }
            } else {
                if x509_lower_eq_bytes(b, s, elen, host, 0, h_len) == 1 { return 1 }
            }
        }
        s = e + 1
    }
    return 0
}

pub fn x509_matches_host(cert: X509Cert, host: str) -> int {
    if cert.valid == 0 || len(host) == 0 { return 0 }
    let hl = len(host)
    mut hb = u8_buf(hl + 2)
    u8_write_str(hb, 0, host)
    let has_san = len(cert.san_dns) > 0 || len(cert.san_ips) > 0
    if has_san {
        if x509_csv_match(cert.san_ips, hb, hl, 0) == 1 { return 1 }
        if x509_csv_match(cert.san_dns, hb, hl, 1) == 1 { return 1 }
        return 0
    }
    // Fallback to CN only when certificate carries no SAN entries (never split CN on comma).
    let cn = cert.subject_cn
    let cn_len = len(cn)
    if cn_len <= 0 { return 0 }
    mut cnb = u8_buf(cn_len + 1)
    let _wc = u8_write_str(cnb, 0, cn)
    if u8_find_byte(cnb, 0, cn_len, 44) >= 0 { return 0 }
    return x509_dns_match(cnb, 0, cn_len, hb, hl)
}

pub fn x509_verify_signature(cert: X509Cert, issuer: X509Cert) -> int {
    if cert.valid == 0 || issuer.valid == 0 { return 0 }
    if cert.sig_alg_oid == "1.3.101.112" {
        if issuer.pub_key_alg_oid != "1.3.101.112" { return 0 }
        if issuer.pub_key_len != 32 || cert.sig_len != 64 { return 0 }
        return ed25519_verify(issuer.pub_key, cert.der, cert.tbs_off, cert.tbs_len, cert.der, cert.sig_off)
    }
    if cert.sig_alg_oid == "1.2.840.10045.4.3.2" || cert.sig_alg_oid == "1.2.840.10045.4.3.3" {
        if issuer.pub_key_alg_oid != "1.2.840.10045.2.1" { return 0 }
        if issuer.pub_key_param_oid != "1.2.840.10045.3.1.7" { return 0 }
        if issuer.pub_key_len != 65 { return 0 }
        mut sig64 = u8_buf(64)
        if p256_sig_from_der(cert.der, cert.sig_off, cert.sig_len, sig64) != 64 { return 0 }
        if cert.sig_alg_oid == "1.2.840.10045.4.3.2" {
            mut d32 = u8_buf(32)
            if sha256_bytes(cert.der, cert.tbs_off, cert.tbs_len, d32, 0) != 32 { return 0 }
            return p256_ecdsa_verify_digest(issuer.pub_key, d32, 32, sig64)
        }
        mut d48 = u8_buf(48)
        if sha384_bytes(cert.der, cert.tbs_off, cert.tbs_len, d48, 0) != 48 { return 0 }
        return p256_ecdsa_verify_digest(issuer.pub_key, d48, 48, sig64)
    }
    if cert.sig_alg_oid == "1.2.643.7.1.1.3.2" {
        if issuer.pub_key_alg_oid != "1.2.643.7.1.1.1.1" { return 0 }
        if issuer.pub_key_param_oid != "1.2.643.7.1.2.1.1.2" && issuer.pub_key_param_oid != "1.2.643.2.2.35.1" {
            return 0
        }
        if cert.sig_len != 64 { return 0 }
        let oct = asn1_read_tlv(issuer.pub_key, 0, issuer.pub_key_len)
        if oct.ok == 0 || oct.tag != 4 || oct.val_len != 64 { return 0 }
        mut pub64 = u8_buf(64)
        buf_copy(pub64, 0, issuer.pub_key, oct.val_off, 64)
        mut tbs_b = u8_buf(cert.tbs_len)
        buf_copy(tbs_b, 0, cert.der, cert.tbs_off, cert.tbs_len)
        mut sig64 = u8_buf(64)
        buf_copy(sig64, 0, cert.der, cert.sig_off, 64)
        return gost3410_256_verify(pub64, tbs_b, cert.tbs_len, sig64)
    }
    if cert.sig_alg_oid == "1.2.643.7.1.1.3.3" {
        if issuer.pub_key_alg_oid != "1.2.643.7.1.1.1.2" { return 0 }
        if issuer.pub_key_param_oid != "1.2.643.7.1.2.1.2.1" { return 0 }
        if cert.sig_len != 128 { return 0 }
        let oct = asn1_read_tlv(issuer.pub_key, 0, issuer.pub_key_len)
        if oct.ok == 0 || oct.tag != 4 || oct.val_len != 128 { return 0 }
        mut pub128 = u8_buf(128)
        buf_copy(pub128, 0, issuer.pub_key, oct.val_off, 128)
        mut tbs_b = u8_buf(cert.tbs_len)
        buf_copy(tbs_b, 0, cert.der, cert.tbs_off, cert.tbs_len)
        mut sig128 = u8_buf(128)
        buf_copy(sig128, 0, cert.der, cert.sig_off, 128)
        return gost3410_512_verify(pub128, tbs_b, cert.tbs_len, sig128)
    }
    return 0
}

pub fn x509_verify_chain(leaf: X509Cert, ca: X509Cert, host: str, now_unix_secs: int) -> int {
    if leaf.valid == 0 || ca.valid == 0 { return 0 }
    if ca.is_ca == 0 { return 0 }
    if ca.key_usage != 0 && (ca.key_usage & 4) == 0 { return 0 } // require keyCertSign when KU present
    if x509_der_dn_eq(leaf.der, leaf.dn_spans[0], leaf.dn_spans[1], ca.der, ca.dn_spans[2], ca.dn_spans[3]) == 0 {
        return 0
    }
    if len(leaf.aki_hex) > 0 && len(ca.ski_hex) > 0 && ct_eq_str(leaf.aki_hex, ca.ski_hex) == 0 {
        return 0
    }
    if x509_verify_signature(leaf, ca) == 0 { return 0 }
    if now_unix_secs <= 0 { return 0 }
    if x509_is_valid_at(ca, now_unix_secs) == 0 { return 0 }
    if x509_is_valid_at(leaf, now_unix_secs) == 0 { return 0 }
    if len(host) > 0 {
        if x509_matches_host(leaf, host) == 0 { return 0 }
    }
    return 1
}

// RFC 5280 3-level chain verification: leaf -> inter -> root (checks CA flags, keyCertSign, pathLen, raw DER DN, AKI/SKI, signatures, validity, host).
pub fn x509_verify_chain_3(leaf: X509Cert, inter: X509Cert, root: X509Cert, host: str, now_unix_secs: int) -> int {
    if leaf.valid == 0 || inter.valid == 0 || root.valid == 0 { return 0 }
    if root.is_ca == 0 || inter.is_ca == 0 { return 0 }
    if root.key_usage != 0 && (root.key_usage & 4) == 0 { return 0 }
    if inter.key_usage != 0 && (inter.key_usage & 4) == 0 { return 0 }
    if root.path_len == 0 { return 0 }
    if x509_der_dn_eq(inter.der, inter.dn_spans[0], inter.dn_spans[1], root.der, root.dn_spans[2], root.dn_spans[3]) == 0 {
        return 0
    }
    if x509_der_dn_eq(leaf.der, leaf.dn_spans[0], leaf.dn_spans[1], inter.der, inter.dn_spans[2], inter.dn_spans[3]) == 0 {
        return 0
    }
    if len(inter.aki_hex) > 0 && len(root.ski_hex) > 0 && ct_eq_str(inter.aki_hex, root.ski_hex) == 0 { return 0 }
    if len(leaf.aki_hex) > 0 && len(inter.ski_hex) > 0 && ct_eq_str(leaf.aki_hex, inter.ski_hex) == 0 { return 0 }
    if x509_verify_signature(root, root) == 0 { return 0 }
    if x509_verify_signature(inter, root) == 0 { return 0 }
    if x509_verify_signature(leaf, inter) == 0 { return 0 }
    if now_unix_secs <= 0 { return 0 }
    if x509_is_valid_at(root, now_unix_secs) == 0 { return 0 }
    if x509_is_valid_at(inter, now_unix_secs) == 0 { return 0 }
    if x509_is_valid_at(leaf, now_unix_secs) == 0 { return 0 }
    if len(host) > 0 {
        if x509_matches_host(leaf, host) == 0 { return 0 }
    }
    return 1
}

// ============================================================================
// RFC 8410 Ed25519 PKCS#8 / SPKI & X.509 v3 Certificate Generator
// ============================================================================

fn x509_ed25519_oid() -> u8_buf {
    mut o = u8_buf(3)
    o[0] = 43; o[1] = 101; o[2] = 112 // 1.3.101.112
    return o
}

fn x509_write_ed25519_alg_id(mut b: Asn1Buf) {
    mut inner = asn1_buf_new(16)
    let oid = x509_ed25519_oid()
    asn1_write_oid_bytes(inner, oid, 3)
    return asn1_write_seq(b, inner)
}

pub fn pkcs8_encode_ed25519_der(seed32: u8_buf, mut out_der: u8_buf, out_off: int) -> int {
    if len(seed32) < 32 { return -22 }
    mut key_oct = asn1_buf_new(40)
    asn1_write_octet_string(key_oct, seed32, 0, 32)
    mut seq = asn1_buf_new(64)
    asn1_write_int_i64(seq, 0)
    x509_write_ed25519_alg_id(seq)
    asn1_write_octet_string(seq, key_oct.data, 0, key_oct.len)
    mut wrap = asn1_buf_new(64)
    asn1_write_seq(wrap, seq)
    buf_fill(key_oct.data, 0)
    buf_fill(seq.data, 0)
    if out_off < 0 || out_off > len(out_der) || wrap.len > len(out_der) - out_off {
        buf_fill(wrap.data, 0)
        return crypto_err_cap()
    }
    buf_copy(out_der, out_off, wrap.data, 0, wrap.len)
    buf_fill(wrap.data, 0)
    return wrap.len
}

pub fn pkcs8_encode_ed25519_pem(seed32: u8_buf) -> str {
    mut der = u8_buf(64)
    let n = pkcs8_encode_ed25519_der(seed32, der, 0)
    if n <= 0 { return "" }
    let s = pem_encode("PRIVATE KEY", der, 0, n)
    buf_fill(der, 0)
    return s
}

pub fn pkcs8_decode_ed25519_pem(pem: str, mut seed32: u8_buf) -> int {
    if len(seed32) < 32 { return -22 }
    mut der = u8_buf(len(pem) + 16)
    let n = pem_decode_first(pem, "PRIVATE KEY", der, 0)
    if n <= 0 { buf_fill(der, 0); return -22 }
    let seq = asn1_read_tlv(der, 0, n)
    if seq.ok == 0 || seq.tag != 48 { buf_fill(der, 0); return -22 }
    let ver = asn1_read_tlv(der, seq.val_off, seq.val_off + seq.val_len)
    if ver.ok == 0 || ver.tag != 2 { buf_fill(der, 0); return -22 }
    let alg = asn1_read_tlv(der, ver.next_off, seq.val_off + seq.val_len)
    if alg.ok == 0 || alg.tag != 48 { buf_fill(der, 0); return -22 }
    let oid = asn1_read_tlv(der, alg.val_off, alg.val_off + alg.val_len)
    if oid.ok == 0 || oid.tag != 6 || asn1_oid_eq(der, oid.val_off, oid.val_len, "1.3.101.112") == 0 {
        buf_fill(der, 0); return -22
    }
    let pk = asn1_read_tlv(der, alg.next_off, seq.val_off + seq.val_len)
    if pk.ok == 0 || pk.tag != 4 { buf_fill(der, 0); return -22 }
    let inner = asn1_read_tlv(der, pk.val_off, pk.val_off + pk.val_len)
    if inner.ok == 0 || inner.tag != 4 || inner.val_len != 32 { buf_fill(der, 0); return -22 }
    buf_copy(seed32, 0, der, inner.val_off, 32)
    buf_fill(der, 0)
    return 0
}

pub fn spki_encode_ed25519_der(pub32: u8_buf, mut out_der: u8_buf, out_off: int) -> int {
    if len(pub32) < 32 { return -22 }
    mut seq = asn1_buf_new(64)
    x509_write_ed25519_alg_id(seq)
    asn1_write_bit_string(seq, pub32, 0, 32)
    mut wrap = asn1_buf_new(64)
    asn1_write_seq(wrap, seq)
    buf_fill(seq.data, 0)
    if out_off < 0 || out_off > len(out_der) || wrap.len > len(out_der) - out_off {
        buf_fill(wrap.data, 0)
        return crypto_err_cap()
    }
    buf_copy(out_der, out_off, wrap.data, 0, wrap.len)
    buf_fill(wrap.data, 0)
    return wrap.len
}

pub fn spki_encode_ed25519_pem(pub32: u8_buf) -> str {
    mut der = u8_buf(64)
    let n = spki_encode_ed25519_der(pub32, der, 0)
    if n <= 0 { return "" }
    return pem_encode("PUBLIC KEY", der, 0, n)
}

pub fn spki_decode_ed25519_pem(pem: str, mut pub32: u8_buf) -> int {
    if len(pub32) < 32 { return -22 }
    mut der = u8_buf(len(pem) + 16)
    let n = pem_decode_first(pem, "PUBLIC KEY", der, 0)
    if n <= 0 { return -22 }
    let seq = asn1_read_tlv(der, 0, n)
    if seq.ok == 0 || seq.tag != 48 { return -22 }
    let alg = asn1_read_tlv(der, seq.val_off, seq.val_off + seq.val_len)
    if alg.ok == 0 || alg.tag != 48 { return -22 }
    let oid = asn1_read_tlv(der, alg.val_off, alg.val_off + alg.val_len)
    if oid.ok == 0 || oid.tag != 6 || asn1_oid_eq(der, oid.val_off, oid.val_len, "1.3.101.112") == 0 { return -22 }
    let bit = asn1_read_tlv(der, alg.next_off, seq.val_off + seq.val_len)
    if bit.ok == 0 || bit.tag != 3 || bit.val_len != 33 || (der[bit.val_off] & 255) != 0 { return -22 }
    buf_copy(pub32, 0, der, bit.val_off + 1, 32)
    return 0
}

fn x509_write_rdn_utf8(mut name_seq: Asn1Buf, oid_b0: int, oid_b1: int, oid_b2: int, val: str) {
    mut oid_b = u8_buf(3)
    oid_b[0] = oid_b0; oid_b[1] = oid_b1; oid_b[2] = oid_b2
    mut atv = asn1_buf_new(len(val) + 16)
    asn1_write_oid_bytes(atv, oid_b, 3)
    asn1_write_utf8(atv, val)
    mut atv_seq = asn1_buf_new(atv.len + 8)
    asn1_write_seq(atv_seq, atv)
    return asn1_write_set(name_seq, atv_seq)
}

fn x509_write_name(mut dst: Asn1Buf, cn: str, org: str) {
    mut seq = asn1_buf_new(len(cn) + len(org) + 64)
    if len(org) > 0 { x509_write_rdn_utf8(seq, 85, 4, 10, org) } // 2.5.4.10 O
    if len(cn) > 0 { x509_write_rdn_utf8(seq, 85, 4, 3, cn) }    // 2.5.4.3 CN
    return asn1_write_seq(dst, seq)
}

fn x509_parse_ipv4_bytes(s: u8_buf, off: int, n: int, mut out4: u8_buf) -> int {
    mut part = 0
    mut val = 0
    mut digits = 0
    mut i = 0
    while i < n {
        let ch = s[off + i] & 255
        if ch == 46 {
            if digits == 0 || part >= 3 || val > 255 { return 0 }
            out4[part] = val
            part += 1
            val = 0
            digits = 0
        } else if ch >= 48 && ch <= 57 {
            val = val * 10 + (ch - 48)
            digits += 1
            if val > 255 { return 0 }
        } else {
            return 0
        }
        i += 1
    }
    if digits == 0 || part != 3 || val > 255 { return 0 }
    out4[3] = val
    return 1
}

fn x509_write_ext(mut exts: Asn1Buf, oid_b0: int, oid_b1: int, oid_b2: int, critical: int, val_der: Asn1Buf) {
    mut oid_b = u8_buf(3)
    oid_b[0] = oid_b0; oid_b[1] = oid_b1; oid_b[2] = oid_b2
    mut ex = asn1_buf_new(val_der.len + 24)
    asn1_write_oid_bytes(ex, oid_b, 3)
    if critical != 0 { asn1_write_bool(ex, 1) }
    asn1_write_octet_string(ex, val_der.data, 0, val_der.len)
    return asn1_write_seq(exts, ex)
}

fn x509_write_ski_aki_eku(mut exts_seq: Asn1Buf, subj_pub: u8_buf, subj_len: int, ca_pub: u8_buf, ca_len: int, is_ca: int) -> int {
    // SKI (2.5.29.14) = first 20 bytes of SHA-256(subj_pub)
    mut sh = u8_buf(32)
    sha256_bytes(subj_pub, 0, subj_len, sh, 0)
    mut ski_val = asn1_buf_new(24)
    asn1_write_octet_string(ski_val, sh, 0, 20)
    x509_write_ext(exts_seq, 85, 29, 14, 0, ski_val)

    // AKI (2.5.29.35) = SEQUENCE { [0] IMPLICIT keyIdentifier }
    mut ah = u8_buf(32)
    sha256_bytes(ca_pub, 0, ca_len, ah, 0)
    mut aki_in = asn1_buf_new(24)
    asn1_write_tlv(aki_in, 128, ah, 0, 20)
    mut aki_val = asn1_buf_new(32)
    asn1_write_seq(aki_val, aki_in)
    x509_write_ext(exts_seq, 85, 29, 35, 0, aki_val)

    // EKU (2.5.29.37) for leaf certs: serverAuth (1.3.6.1.5.5.7.3.1) + clientAuth (1.3.6.1.5.5.7.3.2)
    if is_ca == 0 {
        mut oid1 = u8_buf(8)
        oid1[0] = 43; oid1[1] = 6; oid1[2] = 1; oid1[3] = 5; oid1[4] = 5; oid1[5] = 7; oid1[6] = 3; oid1[7] = 1
        mut oid2 = u8_buf(8)
        oid2[0] = 43; oid2[1] = 6; oid2[2] = 1; oid2[3] = 5; oid2[4] = 5; oid2[5] = 7; oid2[6] = 3; oid2[7] = 2
        mut eku_in = asn1_buf_new(32)
        asn1_write_oid_bytes(eku_in, oid1, 8)
        asn1_write_oid_bytes(eku_in, oid2, 8)
        mut eku_val = asn1_buf_new(40)
        asn1_write_seq(eku_val, eku_in)
        x509_write_ext(exts_seq, 85, 29, 37, 0, eku_val)
    }
    return 0
}

fn x509_write_san_exts(mut exts_seq: Asn1Buf, san_dns_csv: str, san_ip_csv: str) -> int {
    if len(san_dns_csv) == 0 && len(san_ip_csv) == 0 { return 0 }
    mut san_in = asn1_buf_new(128)
    if len(san_dns_csv) > 0 {
        let dn = len(san_dns_csv)
        mut db = u8_buf(dn + 2)
        u8_write_str(db, 0, san_dns_csv)
        mut s = 0
        while s < dn {
            let c = u8_find_byte(db, s, dn, 44)
            mut e = c
            if e < 0 { e = dn }
            if e > s { asn1_write_tlv(san_in, 130, db, s, e - s) }
            s = e + 1
        }
    }
    if len(san_ip_csv) > 0 {
        let ipn = len(san_ip_csv)
        mut ib = u8_buf(ipn + 2)
        u8_write_str(ib, 0, san_ip_csv)
        mut s = 0
        mut ip4 = u8_buf(4)
        while s < ipn {
            let c = u8_find_byte(ib, s, ipn, 44)
            mut e = c
            if e < 0 { e = ipn }
            if e > s && x509_parse_ipv4_bytes(ib, s, e - s, ip4) == 1 {
                asn1_write_tlv(san_in, 135, ip4, 0, 4)
            }
            s = e + 1
        }
    }
    if san_in.len > 0 {
        mut san_val = asn1_buf_new(san_in.len + 8)
        asn1_write_seq(san_val, san_in)
        x509_write_ext(exts_seq, 85, 29, 17, 0, san_val)
    }
    return 0
}

fn x509_write_p256_sha256_alg_id(mut b: Asn1Buf) -> int {
    // 1.2.840.10045.4.3.2 (ecdsa-with-SHA256)
    mut o = u8_buf(8)
    o[0] = 42; o[1] = 134; o[2] = 72; o[3] = 206; o[4] = 61; o[5] = 4; o[6] = 3; o[7] = 2
    mut inner = asn1_buf_new(16)
    asn1_write_oid_bytes(inner, o, 8)
    return asn1_write_seq(b, inner)
}

fn x509_write_gost256_sig_alg_id(mut b: Asn1Buf) -> int {
    // 1.2.643.7.1.1.3.2 (id-tc26-signwithdigest-gost3410-12-256), no params per RFC 9215
    mut o = u8_buf(8)
    o[0] = 42; o[1] = 133; o[2] = 3; o[3] = 7; o[4] = 1; o[5] = 1; o[6] = 3; o[7] = 2
    mut inner = asn1_buf_new(16)
    asn1_write_oid_bytes(inner, o, 8)
    return asn1_write_seq(b, inner)
}

fn x509_write_rdn_oid_utf8(mut name_seq: Asn1Buf, oid_bytes: u8_buf, oid_len: int, val: str) -> int {
    mut atv = asn1_buf_new(len(val) + 24)
    asn1_write_oid_bytes(atv, oid_bytes, oid_len)
    asn1_write_utf8(atv, val)
    mut atv_seq = asn1_buf_new(atv.len + 8)
    asn1_write_seq(atv_seq, atv)
    return asn1_write_set(name_seq, atv_seq)
}

fn x509_write_ru_name(mut dst: Asn1Buf, cn: str, org: str, inn: str, ogrn: str, snils: str) -> int {
    mut seq = asn1_buf_new(len(cn) + len(org) + len(inn) + len(ogrn) + len(snils) + 128)
    if len(org) > 0 { x509_write_rdn_utf8(seq, 85, 4, 10, org) }
    if len(cn) > 0 { x509_write_rdn_utf8(seq, 85, 4, 3, cn) }
    if len(inn) > 0 {
        mut o = u8_buf(8)
        o[0] = 42; o[1] = 133; o[2] = 3; o[3] = 3; o[4] = 129; o[5] = 3; o[6] = 1; o[7] = 1
        x509_write_rdn_oid_utf8(seq, o, 8, inn)
    }
    if len(ogrn) > 0 {
        mut o = u8_buf(5)
        o[0] = 42; o[1] = 133; o[2] = 3; o[3] = 100; o[4] = 1
        x509_write_rdn_oid_utf8(seq, o, 5, ogrn)
    }
    if len(snils) > 0 {
        mut o = u8_buf(5)
        o[0] = 42; o[1] = 133; o[2] = 3; o[3] = 100; o[4] = 3
        x509_write_rdn_oid_utf8(seq, o, 5, snils)
    }
    return asn1_write_seq(dst, seq)
}

pub fn x509_generate_signed_ed25519(
    leaf_pub32: u8_buf, leaf_cn: str, leaf_org: str,
    san_dns_csv: str, san_ip_csv: str, is_ca: int,
    ca_seed32: u8_buf, ca_cn: str
) -> str {
    let ca_org = leaf_org
    let not_before = 1735689600
    let not_after = 2051222400
    if len(leaf_pub32) < 32 || len(ca_seed32) < 32 { return "" }

    mut ca_pub32 = u8_buf(32)
    ed25519_public_key(ca_seed32, ca_pub32)

    mut tbs_inner = asn1_buf_new(640)
    mut ver_inner = asn1_buf_new(8)
    asn1_write_int_i64(ver_inner, 2)
    asn1_write_ctx(tbs_inner, 0, 1, ver_inner)
    x509_write_serial_for(tbs_inner, leaf_pub32, 32, leaf_cn, ca_cn)
    x509_write_ed25519_alg_id(tbs_inner)
    x509_write_name(tbs_inner, ca_cn, ca_org)
    mut val_seq = asn1_buf_new(64)
    asn1_write_time(val_seq, not_before)
    asn1_write_time(val_seq, not_after)
    asn1_write_seq(tbs_inner, val_seq)
    x509_write_name(tbs_inner, leaf_cn, leaf_org)
    mut spki_der = u8_buf(64)
    let spki_n = spki_encode_ed25519_der(leaf_pub32, spki_der, 0)
    asn1_write_raw(tbs_inner, spki_der, 0, spki_n)

    mut exts_seq = asn1_buf_new(384)
    mut bc_in = asn1_buf_new(16)
    if is_ca != 0 { asn1_write_bool(bc_in, 1) }
    mut bc_val = asn1_buf_new(16)
    asn1_write_seq(bc_val, bc_in)
    x509_write_ext(exts_seq, 85, 29, 19, 1, bc_val)

    mut ku_byte = 128
    if is_ca != 0 { ku_byte = 134 }
    mut ku_val = asn1_buf_new(16)
    asn1_write_raw_byte(ku_val, 3)
    asn1_write_raw_byte(ku_val, 2)
    if is_ca != 0 { asn1_write_raw_byte(ku_val, 1) } else { asn1_write_raw_byte(ku_val, 7) }
    asn1_write_raw_byte(ku_val, ku_byte)
    x509_write_ext(exts_seq, 85, 29, 15, 1, ku_val)

    x509_write_ski_aki_eku(exts_seq, leaf_pub32, 32, ca_pub32, 32, is_ca)
    x509_write_san_exts(exts_seq, san_dns_csv, san_ip_csv)

    mut exts_wrap = asn1_buf_new(exts_seq.len + 16)
    asn1_write_seq(exts_wrap, exts_seq)
    asn1_write_ctx(tbs_inner, 3, 1, exts_wrap)

    mut tbs = asn1_buf_new(tbs_inner.len + 16)
    asn1_write_seq(tbs, tbs_inner)

    mut sig64 = u8_buf(64)
    ed25519_sign(ca_seed32, tbs.data, 0, tbs.len, sig64, 0)

    mut cert_inner = asn1_buf_new(tbs.len + 96)
    asn1_write_raw(cert_inner, tbs.data, 0, tbs.len)
    x509_write_ed25519_alg_id(cert_inner)
    asn1_write_bit_string(cert_inner, sig64, 0, 64)

    mut cert_der = asn1_buf_new(cert_inner.len + 16)
    asn1_write_seq(cert_der, cert_inner)
    return pem_encode("CERTIFICATE", cert_der.data, 0, cert_der.len)
}

pub fn x509_generate_self_signed_ed25519(
    seed32: u8_buf, cn: str, org: str,
    san_dns_csv: str, san_ip_csv: str, is_ca: int
) -> str {
    if len(seed32) < 32 { return "" }
    mut pub32 = u8_buf(32)
    ed25519_public_key(seed32, pub32)
    return x509_generate_signed_ed25519(
        pub32, cn, org, san_dns_csv, san_ip_csv, is_ca,
        seed32, cn
    )
}

pub fn x509_generate_signed_p256(
    leaf_pub65: u8_buf, leaf_cn: str, leaf_org: str,
    san_dns_csv: str, san_ip_csv: str, is_ca: int,
    ca_priv32: u8_buf, ca_cn: str
) -> str {
    if len(leaf_pub65) < 65 || len(ca_priv32) < 32 { return "" }
    mut ca_pub65 = u8_buf(65)
    if p256_public_key(ca_priv32, ca_pub65) != 65 { return "" }

    mut tbs_inner = asn1_buf_new(768)
    mut ver_inner = asn1_buf_new(8)
    asn1_write_int_i64(ver_inner, 2)
    asn1_write_ctx(tbs_inner, 0, 1, ver_inner)
    x509_write_serial_for(tbs_inner, leaf_pub65, 65, leaf_cn, ca_cn)
    x509_write_p256_sha256_alg_id(tbs_inner)
    x509_write_name(tbs_inner, ca_cn, leaf_org)
    mut val_seq = asn1_buf_new(64)
    asn1_write_time(val_seq, 1735689600)
    asn1_write_time(val_seq, 2051222400)
    asn1_write_seq(tbs_inner, val_seq)
    x509_write_name(tbs_inner, leaf_cn, leaf_org)
    mut spki_der = u8_buf(96)
    let spki_n = spki_encode_p256_der(leaf_pub65, spki_der, 0)
    asn1_write_raw(tbs_inner, spki_der, 0, spki_n)

    mut exts_seq = asn1_buf_new(384)
    mut bc_in = asn1_buf_new(16)
    if is_ca != 0 { asn1_write_bool(bc_in, 1) }
    mut bc_val = asn1_buf_new(16)
    asn1_write_seq(bc_val, bc_in)
    x509_write_ext(exts_seq, 85, 29, 19, 1, bc_val)

    mut ku_byte = 128
    if is_ca != 0 { ku_byte = 134 }
    mut ku_val = asn1_buf_new(16)
    asn1_write_raw_byte(ku_val, 3)
    asn1_write_raw_byte(ku_val, 2)
    if is_ca != 0 { asn1_write_raw_byte(ku_val, 1) } else { asn1_write_raw_byte(ku_val, 7) }
    asn1_write_raw_byte(ku_val, ku_byte)
    x509_write_ext(exts_seq, 85, 29, 15, 1, ku_val)

    x509_write_ski_aki_eku(exts_seq, leaf_pub65, 65, ca_pub65, 65, is_ca)
    x509_write_san_exts(exts_seq, san_dns_csv, san_ip_csv)

    mut exts_wrap = asn1_buf_new(exts_seq.len + 16)
    asn1_write_seq(exts_wrap, exts_seq)
    asn1_write_ctx(tbs_inner, 3, 1, exts_wrap)

    mut tbs = asn1_buf_new(tbs_inner.len + 16)
    asn1_write_seq(tbs, tbs_inner)

    mut sig64 = u8_buf(64)
    if p256_ecdsa_sign(ca_priv32, tbs.data, tbs.len, sig64) != 64 { return "" }
    mut sig_der = u8_buf(80)
    let sig_n = p256_sig_to_der(sig64, sig_der, 0)
    if sig_n <= 0 { return "" }

    mut cert_inner = asn1_buf_new(tbs.len + 128)
    asn1_write_raw(cert_inner, tbs.data, 0, tbs.len)
    x509_write_p256_sha256_alg_id(cert_inner)
    asn1_write_bit_string(cert_inner, sig_der, 0, sig_n)

    mut cert_der = asn1_buf_new(cert_inner.len + 16)
    asn1_write_seq(cert_der, cert_inner)
    return pem_encode("CERTIFICATE", cert_der.data, 0, cert_der.len)
}

pub fn x509_generate_self_signed_p256(
    priv32: u8_buf, cn: str, org: str,
    san_dns_csv: str, san_ip_csv: str, is_ca: int
) -> str {
    if len(priv32) < 32 { return "" }
    mut pub65 = u8_buf(65)
    if p256_public_key(priv32, pub65) != 65 { return "" }
    return x509_generate_signed_p256(pub65, cn, org, san_dns_csv, san_ip_csv, is_ca, priv32, cn)
}

// RFC 9215 self-signed GOST R 34.10-2012 (256-bit) X.509 v3 cert with Russian DN OIDs (INN/OGRN/SNILS).
pub fn x509_generate_gost256(
    priv32: u8_buf, cn: str, org: str,
    inn: str, ogrn: str, snils: str, is_ca: int
) -> str {
    if len(priv32) < 32 { return "" }
    mut pub64 = u8_buf(64)
    if gost3410_256_public_key(priv32, pub64) != 64 { return "" }

    mut tbs_inner = asn1_buf_new(896)
    mut ver_inner = asn1_buf_new(8)
    asn1_write_int_i64(ver_inner, 2)
    asn1_write_ctx(tbs_inner, 0, 1, ver_inner)
    x509_write_serial_for(tbs_inner, pub64, 64, cn, org)
    x509_write_gost256_sig_alg_id(tbs_inner)
    x509_write_ru_name(tbs_inner, cn, org, inn, ogrn, snils)
    mut val_seq = asn1_buf_new(64)
    asn1_write_time(val_seq, 1735689600)
    asn1_write_time(val_seq, 2051222400)
    asn1_write_seq(tbs_inner, val_seq)
    x509_write_ru_name(tbs_inner, cn, org, inn, ogrn, snils)
    mut spki_der = u8_buf(112)
    let spki_n = spki_encode_gost256_der(pub64, spki_der, 0)
    asn1_write_raw(tbs_inner, spki_der, 0, spki_n)

    mut exts_seq = asn1_buf_new(384)
    mut bc_in = asn1_buf_new(16)
    if is_ca != 0 { asn1_write_bool(bc_in, 1) }
    mut bc_val = asn1_buf_new(16)
    asn1_write_seq(bc_val, bc_in)
    x509_write_ext(exts_seq, 85, 29, 19, 1, bc_val)

    mut ku_byte = 128
    if is_ca != 0 { ku_byte = 134 }
    mut ku_val = asn1_buf_new(16)
    asn1_write_raw_byte(ku_val, 3)
    asn1_write_raw_byte(ku_val, 2)
    if is_ca != 0 { asn1_write_raw_byte(ku_val, 1) } else { asn1_write_raw_byte(ku_val, 7) }
    asn1_write_raw_byte(ku_val, ku_byte)
    x509_write_ext(exts_seq, 85, 29, 15, 1, ku_val)

    x509_write_ski_aki_eku(exts_seq, pub64, 64, pub64, 64, is_ca)

    mut exts_wrap = asn1_buf_new(exts_seq.len + 16)
    asn1_write_seq(exts_wrap, exts_seq)
    asn1_write_ctx(tbs_inner, 3, 1, exts_wrap)

    mut tbs = asn1_buf_new(tbs_inner.len + 16)
    asn1_write_seq(tbs, tbs_inner)

    mut sig64 = u8_buf(64)
    if gost3410_256_sign(priv32, tbs.data, tbs.len, sig64) != 64 { return "" }

    mut cert_inner = asn1_buf_new(tbs.len + 128)
    asn1_write_raw(cert_inner, tbs.data, 0, tbs.len)
    x509_write_gost256_sig_alg_id(cert_inner)
    asn1_write_bit_string(cert_inner, sig64, 0, 64)

    mut cert_der = asn1_buf_new(cert_inner.len + 16)
    asn1_write_seq(cert_der, cert_inner)
    return pem_encode("CERTIFICATE", cert_der.data, 0, cert_der.len)
}
