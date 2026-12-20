// RFC 2986 PKCS#10 CSR, RFC 5280 CRL v2, RFC 5652 CMS/PKCS#7 SignedData (detached)
// Pure Rush, reuses asn1.r, pem.r, x509.r, curve25519.r, p256.r, gost_sign.r, sha256.r, gost_streebog.r.

// ============================================================================
// RFC 2986 PKCS#10 Certificate Signing Requests (CSR)
// ============================================================================

struct X509Csr {
    valid: int,
    subject_cn: str,
    subject_dn: str,
    pub_key_alg_oid: str,
    pub_key_param_oid: str,
    pub_key: u8_buf,
    pub_key_len: int,
    sig_alg_oid: str,
    der: u8_buf,
    der_len: int,
    cri_off: int,
    cri_len: int,
    sig_off: int,
    sig_len: int
}

fn csr_empty() -> X509Csr {
    return X509Csr {
        valid: 0, subject_cn: "", subject_dn: "", pub_key_alg_oid: "", pub_key_param_oid: "",
        pub_key: u8_buf(0), pub_key_len: 0, sig_alg_oid: "",
        der: u8_buf(0), der_len: 0, cri_off: 0, cri_len: 0, sig_off: 0, sig_len: 0
    }
}

fn csr_wrap_and_pem(cri: Asn1Buf, alg_kind: int, sig: u8_buf, sig_len: int) -> str {
    // alg_kind: 0 = Ed25519, 1 = ECDSA-P256-SHA256, 2 = GOST3410-2012-256
    mut inner = asn1_buf_new(cri.len + sig_len + 64)
    asn1_write_raw(inner, cri.data, 0, cri.len)
    if alg_kind == 0 { x509_write_ed25519_alg_id(inner) }
    else if alg_kind == 1 { x509_write_p256_sha256_alg_id(inner) }
    else { x509_write_gost256_sig_alg_id(inner) }
    asn1_write_bit_string(inner, sig, 0, sig_len)
    mut wrap = asn1_buf_new(inner.len + 16)
    asn1_write_seq(wrap, inner)
    return pem_encode("CERTIFICATE REQUEST", wrap.data, 0, wrap.len)
}

pub fn csr_generate_ed25519(seed32: u8_buf, cn: str, org: str) -> str {
    if len(seed32) < 32 { return "" }
    mut pub32 = u8_buf(32)
    ed25519_public_key(seed32, pub32)
    mut cri_in = asn1_buf_new(len(cn) + len(org) + 192)
    asn1_write_int_i64(cri_in, 0) // version 0
    x509_write_name(cri_in, cn, org)
    mut spki = u8_buf(64)
    let sn = spki_encode_ed25519_der(pub32, spki, 0)
    asn1_write_raw(cri_in, spki, 0, sn)
    mut empty_attrs = asn1_buf_new(4)
    asn1_write_ctx(cri_in, 0, 1, empty_attrs)
    mut cri = asn1_buf_new(cri_in.len + 16)
    asn1_write_seq(cri, cri_in)
    mut sig64 = u8_buf(64)
    ed25519_sign(seed32, cri.data, 0, cri.len, sig64, 0)
    return csr_wrap_and_pem(cri, 0, sig64, 64)
}

pub fn csr_generate_p256(priv32: u8_buf, cn: str, org: str) -> str {
    if len(priv32) < 32 { return "" }
    mut pub65 = u8_buf(65)
    if p256_public_key(priv32, pub65) != 65 { return "" }
    mut cri_in = asn1_buf_new(len(cn) + len(org) + 256)
    asn1_write_int_i64(cri_in, 0)
    x509_write_name(cri_in, cn, org)
    mut spki = u8_buf(96)
    let sn = spki_encode_p256_der(pub65, spki, 0)
    asn1_write_raw(cri_in, spki, 0, sn)
    mut empty_attrs = asn1_buf_new(4)
    asn1_write_ctx(cri_in, 0, 1, empty_attrs)
    mut cri = asn1_buf_new(cri_in.len + 16)
    asn1_write_seq(cri, cri_in)
    mut sig64 = u8_buf(64)
    if p256_ecdsa_sign(priv32, cri.data, cri.len, sig64) != 64 { return "" }
    mut sig_der = u8_buf(80)
    let dn = p256_sig_to_der(sig64, sig_der, 0)
    if dn <= 0 { return "" }
    return csr_wrap_and_pem(cri, 1, sig_der, dn)
}

pub fn csr_generate_gost256(priv32: u8_buf, cn: str, org: str, inn: str, ogrn: str) -> str {
    if len(priv32) < 32 { return "" }
    mut pub64 = u8_buf(64)
    if gost3410_256_public_key(priv32, pub64) != 64 { return "" }
    mut cri_in = asn1_buf_new(len(cn) + len(org) + len(inn) + len(ogrn) + 320)
    asn1_write_int_i64(cri_in, 0)
    x509_write_ru_name(cri_in, cn, org, inn, ogrn, "")
    mut spki = u8_buf(112)
    let sn = spki_encode_gost256_der(pub64, spki, 0)
    asn1_write_raw(cri_in, spki, 0, sn)
    mut empty_attrs = asn1_buf_new(4)
    asn1_write_ctx(cri_in, 0, 1, empty_attrs)
    mut cri = asn1_buf_new(cri_in.len + 16)
    asn1_write_seq(cri, cri_in)
    mut sig64 = u8_buf(64)
    if gost3410_256_sign(priv32, cri.data, cri.len, sig64) != 64 { return "" }
    return csr_wrap_and_pem(cri, 2, sig64, 64)
}

pub fn csr_parse_der(raw_der: u8_buf, off: int, der_len: int) -> X509Csr {
    if der_len <= 0 || off < 0 || off + der_len > len(raw_der) { return csr_empty() }
    mut der = u8_buf(der_len)
    buf_copy(der, 0, raw_der, off, der_len)
    let outer = asn1_read_tlv(der, 0, der_len)
    if outer.ok == 0 || outer.tag != 48 || outer.next_off != der_len { return csr_empty() }
    let end_p = outer.val_off + outer.val_len

    let cri = asn1_read_tlv(der, outer.val_off, end_p)
    if cri.ok == 0 || cri.tag != 48 { return csr_empty() }
    let cri_end = cri.val_off + cri.val_len

    let ver = asn1_read_tlv(der, cri.val_off, cri_end)
    if ver.ok == 0 || ver.tag != 2 { return csr_empty() }
    let subj = asn1_read_tlv(der, ver.next_off, cri_end)
    if subj.ok == 0 || subj.tag != 48 { return csr_empty() }
    mut scn_b = u8_buf(256); mut sdn_b = u8_buf(1024); mut slens = i64_buf(2)
    x509_parse_dn(der, subj.val_off, subj.val_off + subj.val_len, scn_b, sdn_b, slens)

    let spki = asn1_read_tlv(der, subj.next_off, cri_end)
    if spki.ok == 0 || spki.tag != 48 { return csr_empty() }
    let spki_end = spki.val_off + spki.val_len
    let pk_alg = asn1_read_tlv(der, spki.val_off, spki_end)
    if pk_alg.ok == 0 || pk_alg.tag != 48 { return csr_empty() }
    let pk_oid_t = asn1_read_tlv(der, pk_alg.val_off, pk_alg.val_off + pk_alg.val_len)
    if pk_oid_t.ok == 0 || pk_oid_t.tag != 6 { return csr_empty() }
    let pk_oid = asn1_oid_to_str(der, pk_oid_t.val_off, pk_oid_t.val_len)
    let pk_param_oid = x509_extract_param_oid(der, pk_oid_t.next_off, pk_alg.val_off + pk_alg.val_len)
    let pk_bit = asn1_read_tlv(der, pk_alg.next_off, spki_end)
    if pk_bit.ok == 0 || pk_bit.tag != 3 || pk_bit.val_len < 1 { return csr_empty() }
    let pk_len = pk_bit.val_len - 1
    mut pk_bytes = u8_buf(pk_len)
    if pk_len > 0 { buf_copy(pk_bytes, 0, der, pk_bit.val_off + 1, pk_len) }

    let sig_alg = asn1_read_tlv(der, cri.next_off, end_p)
    if sig_alg.ok == 0 || sig_alg.tag != 48 { return csr_empty() }
    let sig_oid_t = asn1_read_tlv(der, sig_alg.val_off, sig_alg.val_off + sig_alg.val_len)
    if sig_oid_t.ok == 0 || sig_oid_t.tag != 6 { return csr_empty() }
    let sig_oid = asn1_oid_to_str(der, sig_oid_t.val_off, sig_oid_t.val_len)

    let sig_val = asn1_read_tlv(der, sig_alg.next_off, end_p)
    if sig_val.ok == 0 || sig_val.tag != 3 || sig_val.val_len < 1 || (der[sig_val.val_off] & 255) != 0 {
        return csr_empty()
    }
    return X509Csr {
        valid: 1,
        subject_cn: str_from_u8(scn_b, 0, slens[0]),
        subject_dn: str_from_u8(sdn_b, 0, slens[1]),
        pub_key_alg_oid: pk_oid,
        pub_key_param_oid: pk_param_oid,
        pub_key: pk_bytes,
        pub_key_len: pk_len,
        sig_alg_oid: sig_oid,
        der: der,
        der_len: der_len,
        cri_off: cri.hdr_off,
        cri_len: cri.next_off - cri.hdr_off,
        sig_off: sig_val.val_off + 1,
        sig_len: sig_val.val_len - 1
    }
}

pub fn csr_parse_pem(pem: str) -> X509Csr {
    let n = len(pem)
    if n <= 0 { return csr_empty() }
    mut der = u8_buf(n + 16)
    let dn = pem_decode_first(pem, "CERTIFICATE REQUEST", der, 0)
    if dn <= 0 { return csr_empty() }
    return csr_parse_der(der, 0, dn)
}

pub fn csr_verify(csr: X509Csr) -> int {
    if csr.valid == 0 { return 0 }
    if ct_eq_str(csr.sig_alg_oid, "1.3.101.112") == 1 {
        if ct_eq_str(csr.pub_key_alg_oid, "1.3.101.112") == 0 || csr.pub_key_len != 32 || csr.sig_len != 64 { return 0 }
        return ed25519_verify(csr.pub_key, csr.der, csr.cri_off, csr.cri_len, csr.der, csr.sig_off)
    }
    if ct_eq_str(csr.sig_alg_oid, "1.2.840.10045.4.3.2") == 1 {
        if ct_eq_str(csr.pub_key_alg_oid, "1.2.840.10045.2.1") == 0 || csr.pub_key_len != 65 { return 0 }
        if ct_eq_str(csr.pub_key_param_oid, "1.2.840.10045.3.1.7") == 0 { return 0 }
        mut sig64 = u8_buf(64)
        if p256_sig_from_der(csr.der, csr.sig_off, csr.sig_len, sig64) != 64 { return 0 }
        mut d32 = u8_buf(32)
        if sha256_bytes(csr.der, csr.cri_off, csr.cri_len, d32, 0) != 32 { return 0 }
        return p256_ecdsa_verify_digest(csr.pub_key, d32, 32, sig64)
    }
    if ct_eq_str(csr.sig_alg_oid, "1.2.643.7.1.1.3.2") == 1 {
        if ct_eq_str(csr.pub_key_alg_oid, "1.2.643.7.1.1.1.1") == 0 || csr.sig_len != 64 { return 0 }
        if ct_eq_str(csr.pub_key_param_oid, "1.2.643.7.1.2.1.1.2") == 0 && ct_eq_str(csr.pub_key_param_oid, "1.2.643.2.2.35.1") == 0 {
            return 0
        }
        let oct = asn1_read_tlv(csr.pub_key, 0, csr.pub_key_len)
        if oct.ok == 0 || oct.tag != 4 || oct.val_len != 64 { return 0 }
        mut pub64 = u8_buf(64); buf_copy(pub64, 0, csr.pub_key, oct.val_off, 64)
        mut msg = u8_buf(csr.cri_len); buf_copy(msg, 0, csr.der, csr.cri_off, csr.cri_len)
        mut sig64 = u8_buf(64); buf_copy(sig64, 0, csr.der, csr.sig_off, 64)
        return gost3410_256_verify(pub64, msg, csr.cri_len, sig64)
    }
    return 0
}

// Issue an X.509 v3 certificate from a verified CSR signed by an Ed25519 CA (supports Ed25519, P-256, GOST-256 subject keys).
pub fn csr_sign_ed25519(
    csr: X509Csr, ca_seed32: u8_buf, ca_cn: str, ca_org: str,
    serial: int, is_ca: int
) -> str {
    if csr.valid == 0 || csr_verify(csr) == 0 || len(ca_seed32) < 32 { return "" }
    mut ca_pub32 = u8_buf(32)
    ed25519_public_key(ca_seed32, ca_pub32)

    mut tbs_inner = asn1_buf_new(768)
    mut ver_inner = asn1_buf_new(8)
    asn1_write_int_i64(ver_inner, 2)
    asn1_write_ctx(tbs_inner, 0, 1, ver_inner)
    mut sv = serial
    if sv <= 0 { sv = 1 }
    asn1_write_int_i64(tbs_inner, sv)
    x509_write_ed25519_alg_id(tbs_inner)
    x509_write_name(tbs_inner, ca_cn, ca_org)
    mut val_seq = asn1_buf_new(64)
    asn1_write_time(val_seq, 1735689600)
    asn1_write_time(val_seq, 2051222400)
    asn1_write_seq(tbs_inner, val_seq)
    x509_write_name(tbs_inner, csr.subject_cn, ca_org)

    mut spki = u8_buf(128)
    mut spki_n = 0
    if ct_eq_str(csr.pub_key_alg_oid, "1.3.101.112") == 1 && csr.pub_key_len == 32 {
        spki_n = spki_encode_ed25519_der(csr.pub_key, spki, 0)
    } else if ct_eq_str(csr.pub_key_alg_oid, "1.2.840.10045.2.1") == 1 && csr.pub_key_len == 65 {
        spki_n = spki_encode_p256_der(csr.pub_key, spki, 0)
    } else if ct_eq_str(csr.pub_key_alg_oid, "1.2.643.7.1.1.1.1") == 1 {
        let oct = asn1_read_tlv(csr.pub_key, 0, csr.pub_key_len)
        if oct.ok == 0 || oct.tag != 4 || oct.val_len != 64 { return "" }
        mut pub64 = u8_buf(64); buf_copy(pub64, 0, csr.pub_key, oct.val_off, 64)
        spki_n = spki_encode_gost256_der(pub64, spki, 0)
    } else {
        return ""
    }
    asn1_write_raw(tbs_inner, spki, 0, spki_n)

    mut exts_seq = asn1_buf_new(384)
    mut bc_in = asn1_buf_new(16)
    if is_ca != 0 { asn1_write_bool(bc_in, 1) }
    mut bc_val = asn1_buf_new(16); asn1_write_seq(bc_val, bc_in)
    x509_write_ext(exts_seq, 85, 29, 19, 1, bc_val)
    mut ku_byte = 128
    if is_ca != 0 { ku_byte = 134 }
    mut ku_val = asn1_buf_new(16)
    asn1_write_raw_byte(ku_val, 3); asn1_write_raw_byte(ku_val, 2)
    if is_ca != 0 { asn1_write_raw_byte(ku_val, 1) } else { asn1_write_raw_byte(ku_val, 7) }
    asn1_write_raw_byte(ku_val, ku_byte)
    x509_write_ext(exts_seq, 85, 29, 15, 1, ku_val)
    x509_write_ski_aki_eku(exts_seq, csr.pub_key, csr.pub_key_len, ca_pub32, 32, is_ca)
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

// ============================================================================
// RFC 5280 CRL v2 (Certificate Revocation List)
// ============================================================================

struct X509Crl {
    valid: int,
    issuer_cn: str,
    issuer_dn: str,
    issuer_der_off: int,
    issuer_der_len: int,
    this_update: int,
    next_update: int,
    sig_alg_oid: str,
    revoked_csv: str,
    der: u8_buf,
    der_len: int,
    tbs_off: int,
    tbs_len: int,
    sig_off: int,
    sig_len: int
}

fn crl_empty() -> X509Crl {
    return X509Crl {
        valid: 0, issuer_cn: "", issuer_dn: "", issuer_der_off: 0, issuer_der_len: 0,
        this_update: 0, next_update: 0,
        sig_alg_oid: "", revoked_csv: "",
        der: u8_buf(0), der_len: 0, tbs_off: 0, tbs_len: 0, sig_off: 0, sig_len: 0
    }
}

fn pki_hex_nib(ch: int) -> int {
    if ch >= 48 && ch <= 57 { return ch - 48 }
    if ch >= 97 && ch <= 102 { return ch - 87 }
    if ch >= 65 && ch <= 70 { return ch - 55 }
    return -1
}

fn pki_parse_hex_bytes(src: u8_buf, off: int, n: int, mut out: u8_buf) -> int {
    if n <= 0 || (n % 2) != 0 || off < 0 || off > len(src) || n > len(src) - off { return 0 }
    let blen = n / 2
    if blen > len(out) { return 0 }
    mut i = 0
    while i < blen {
        let hi = pki_hex_nib(src[off + i * 2] & 255)
        let lo = pki_hex_nib(src[off + i * 2 + 1] & 255)
        if hi < 0 || lo < 0 { return 0 }
        out[i] = (hi << 4) + lo
        i += 1
    }
    return blen
}

pub fn crl_generate_ed25519(
    ca_seed32: u8_buf, ca_cn: str, ca_org: str,
    this_upd: int, next_upd: int, revoked_serials_csv: str
) -> str {
    if len(ca_seed32) < 32 { return "" }
    mut tbs_in = asn1_buf_new(512 + len(revoked_serials_csv) * 4)
    asn1_write_int_i64(tbs_in, 1) // version v2 (1)
    x509_write_ed25519_alg_id(tbs_in)
    x509_write_name(tbs_in, ca_cn, ca_org)
    asn1_write_time(tbs_in, this_upd)
    asn1_write_time(tbs_in, next_upd)

    if len(revoked_serials_csv) > 0 {
        mut rev_seq = asn1_buf_new(len(revoked_serials_csv) * 4 + 64)
        let rn = len(revoked_serials_csv)
        mut rb = u8_buf(rn + 2)
        u8_write_str(rb, 0, revoked_serials_csv)
        mut s = 0
        mut sb = u8_buf(64)
        while s < rn {
            let c = u8_find_byte(rb, s, rn, 44)
            mut e = c
            if e < 0 { e = rn }
            if e > s {
                let blen = pki_parse_hex_bytes(rb, s, e - s, sb)
                if blen > 0 {
                    mut entry = asn1_buf_new(blen + 32)
                    // Positive ASN.1 INTEGER
                    if (sb[0] & 128) != 0 {
                        mut tmp = u8_buf(blen + 1)
                        tmp[0] = 0
                        buf_copy(tmp, 1, sb, 0, blen)
                        asn1_write_tlv(entry, 2, tmp, 0, blen + 1)
                    } else {
                        asn1_write_tlv(entry, 2, sb, 0, blen)
                    }
                    asn1_write_time(entry, this_upd)
                    asn1_write_seq(rev_seq, entry)
                }
            }
            s = e + 1
        }
        if rev_seq.len > 0 { asn1_write_seq(tbs_in, rev_seq) }
    }

    mut tbs = asn1_buf_new(tbs_in.len + 16)
    asn1_write_seq(tbs, tbs_in)
    mut sig64 = u8_buf(64)
    ed25519_sign(ca_seed32, tbs.data, 0, tbs.len, sig64, 0)
    mut crl_in = asn1_buf_new(tbs.len + 96)
    asn1_write_raw(crl_in, tbs.data, 0, tbs.len)
    x509_write_ed25519_alg_id(crl_in)
    asn1_write_bit_string(crl_in, sig64, 0, 64)
    mut crl_der = asn1_buf_new(crl_in.len + 16)
    asn1_write_seq(crl_der, crl_in)
    return pem_encode("X509 CRL", crl_der.data, 0, crl_der.len)
}

pub fn crl_parse_pem(pem: str) -> X509Crl {
    let n = len(pem)
    if n <= 0 { return crl_empty() }
    mut der = u8_buf(n + 16)
    let dn = pem_decode_first(pem, "X509 CRL", der, 0)
    if dn <= 0 { return crl_empty() }
    let outer = asn1_read_tlv(der, 0, dn)
    if outer.ok == 0 || outer.tag != 48 || outer.next_off != dn { return crl_empty() }
    let end_p = outer.val_off + outer.val_len

    let tbs = asn1_read_tlv(der, outer.val_off, end_p)
    if tbs.ok == 0 || tbs.tag != 48 { return crl_empty() }
    let tbs_end = tbs.val_off + tbs.val_len
    mut p = tbs.val_off
    let t0 = asn1_read_tlv(der, p, tbs_end)
    if t0.ok == 0 { return crl_empty() }
    if t0.tag == 2 { p = t0.next_off } // optional version
    let alg = asn1_read_tlv(der, p, tbs_end)
    if alg.ok == 0 || alg.tag != 48 { return crl_empty() }
    p = alg.next_off
    let issuer = asn1_read_tlv(der, p, tbs_end)
    if issuer.ok == 0 || issuer.tag != 48 { return crl_empty() }
    let issuer_der_off = issuer.hdr_off
    let issuer_der_len = issuer.next_off - issuer.hdr_off
    mut icn_b = u8_buf(256); mut idn_b = u8_buf(1024); mut ilens = i64_buf(2)
    x509_parse_dn(der, issuer.val_off, issuer.val_off + issuer.val_len, icn_b, idn_b, ilens)
    let tu_t = asn1_read_tlv(der, issuer.next_off, tbs_end)
    if tu_t.ok == 0 { return crl_empty() }
    let this_upd = asn1_parse_time(tu_t.tag, der, tu_t.val_off, tu_t.val_len)
    mut next_upd = 0
    p = tu_t.next_off
    if p < tbs_end {
        let nu_t = asn1_read_tlv(der, p, tbs_end)
        if nu_t.ok != 0 && (nu_t.tag == 23 || nu_t.tag == 24) {
            next_upd = asn1_parse_time(nu_t.tag, der, nu_t.val_off, nu_t.val_len)
            if next_upd < 0 { return crl_empty() }
            p = nu_t.next_off
        }
    }
    if this_upd < 0 || (next_upd > 0 && next_upd < this_upd) { return crl_empty() }
    // Sized from the CRL so every revoked serial fits (two hex digits per DER byte).
    mut rev_b = u8_buf(2 * dn + 16); mut rev_p = 0
    if p < tbs_end {
        let rv = asn1_read_tlv(der, p, tbs_end)
        if rv.ok != 0 && rv.tag == 48 {
            mut rp = rv.val_off
            let re = rv.val_off + rv.val_len
            while rp < re {
                let ent = asn1_read_tlv(der, rp, re)
                if ent.ok == 0 || ent.tag != 48 { break }
                let ser = asn1_read_tlv(der, ent.val_off, ent.val_off + ent.val_len)
                if ser.ok != 0 && ser.tag == 2 {
                    let hx = crypto_bytes_to_hex(der, ser.val_off, ser.val_len)
                    mut hb = u8_buf(len(hx) + 2)
                    let hn = u8_write_str(hb, 0, hx)
                    rev_p = x509_append_csv(rev_b, rev_p, hb, 0, hn)
                    if rev_p < 0 { return crl_empty() }
                }
                rp = ent.next_off
            }
        }
    }

    let sig_alg = asn1_read_tlv(der, tbs.next_off, end_p)
    if sig_alg.ok == 0 || sig_alg.tag != 48 { return crl_empty() }
    // RFC 5280: tbsCertList.signature must match outer signatureAlgorithm byte-for-byte
    let alg_len = alg.next_off - alg.hdr_off
    let outer_alg_len = sig_alg.next_off - sig_alg.hdr_off
    if alg_len != outer_alg_len || ct_eq_buf(der, alg.hdr_off, der, sig_alg.hdr_off, alg_len) != 1 {
        return crl_empty()
    }
    let sig_oid_t = asn1_read_tlv(der, sig_alg.val_off, sig_alg.val_off + sig_alg.val_len)
    if sig_oid_t.ok == 0 || sig_oid_t.tag != 6 { return crl_empty() }
    let sig_oid = asn1_oid_to_str(der, sig_oid_t.val_off, sig_oid_t.val_len)
    let sig_val = asn1_read_tlv(der, sig_alg.next_off, end_p)
    if sig_val.ok == 0 || sig_val.tag != 3 || sig_val.val_len < 1 { return crl_empty() }
    return X509Crl {
        valid: 1,
        issuer_cn: str_from_u8(icn_b, 0, ilens[0]),
        issuer_dn: str_from_u8(idn_b, 0, ilens[1]),
        issuer_der_off: issuer_der_off,
        issuer_der_len: issuer_der_len,
        this_update: this_upd,
        next_update: next_upd,
        sig_alg_oid: sig_oid,
        revoked_csv: str_from_u8(rev_b, 0, rev_p),
        der: der, der_len: dn,
        tbs_off: tbs.hdr_off, tbs_len: tbs.next_off - tbs.hdr_off,
        sig_off: sig_val.val_off + 1, sig_len: sig_val.val_len - 1
    }
}

pub fn crl_verify(crl: X509Crl, ca_cert: X509Cert) -> int {
    if crl.valid == 0 || ca_cert.valid == 0 || ca_cert.is_ca == 0 { return 0 }
    if ca_cert.key_usage != 0 && (ca_cert.key_usage & 2) == 0 { return 0 } // require cRLSign
    if x509_der_dn_eq(crl.der, crl.issuer_der_off, crl.issuer_der_len, ca_cert.der, ca_cert.dn_spans[2], ca_cert.dn_spans[3]) == 0 {
        return 0
    }
    if ct_eq_str(crl.sig_alg_oid, "1.3.101.112") == 1 && ct_eq_str(ca_cert.pub_key_alg_oid, "1.3.101.112") == 1 {
        if ca_cert.pub_key_len != 32 || crl.sig_len != 64 { return 0 }
        return ed25519_verify(ca_cert.pub_key, crl.der, crl.tbs_off, crl.tbs_len, crl.der, crl.sig_off)
    }
    return 0
}

pub fn crl_verify_at(crl: X509Crl, ca_cert: X509Cert, now_unix_secs: int) -> int {
    if now_unix_secs <= 0 { return 0 }
    if crl_verify(crl, ca_cert) == 0 { return 0 }
    if crl.this_update < 0 || now_unix_secs < crl.this_update { return 0 }
    if crl.next_update > 0 && now_unix_secs > crl.next_update { return 0 }
    return 1
}

// Strict RFC 5280 chain check requiring explicit timestamp, valid CA/AKI/SKI/KU, and optional CRL revocation check.
pub fn x509_verify_chain_strict(leaf: X509Cert, ca: X509Cert, crl: X509Crl, host: str, now_unix_secs: int) -> int {
    if now_unix_secs <= 0 { return 0 }
    if x509_verify_chain(leaf, ca, host, now_unix_secs) == 0 { return 0 }
    // A CRL that did not parse says nothing about revocation: strict mode does not pass on it.
    // x509_verify_chain is the check for callers that have no CRL.
    if crl.valid == 0 { return 0 }
    if crl_verify_at(crl, ca, now_unix_secs) == 0 { return 0 }
    if crl_is_revoked(crl, leaf.serial_hex) != 0 { return 0 }
    return 1
}

pub fn crl_is_revoked(crl: X509Crl, serial_hex: str) -> int {
    if crl.valid == 0 || len(serial_hex) == 0 || len(crl.revoked_csv) == 0 { return 0 }
    let want = x509_normalize_hex_lower(serial_hex)
    let cn = len(crl.revoked_csv)
    mut cb = u8_buf(cn + 2)
    u8_write_str(cb, 0, crl.revoked_csv)
    mut s = 0
    while s < cn {
        let c = u8_find_byte(cb, s, cn, 44)
        mut e = c
        if e < 0 { e = cn }
        if e > s {
            let entry = x509_normalize_hex_lower(str_from_u8(cb, s, e - s))
            if ct_eq_str(entry, want) == 1 { return 1 }
        }
        s = e + 1
    }
    return 0
}

// ============================================================================
// RFC 5652 CMS / PKCS#7 SignedData (Detached)
// ============================================================================

struct CmsSigned {
    valid: int,
    digest_alg_oid: str,
    sig_alg_oid: str,
    sig: u8_buf,
    sig_len: int,
    signer_cert_der: u8_buf,
    signer_cert_len: int,
    has_signed_attrs: int,
    signed_attrs_set: u8_buf,
    signed_attrs_len: int,
    msg_digest: u8_buf,
    msg_digest_len: int
}

fn cms_empty() -> CmsSigned {
    return CmsSigned {
        valid: 0, digest_alg_oid: "", sig_alg_oid: "",
        sig: u8_buf(0), sig_len: 0, signer_cert_der: u8_buf(0), signer_cert_len: 0,
        has_signed_attrs: 0, signed_attrs_set: u8_buf(0), signed_attrs_len: 0,
        msg_digest: u8_buf(0), msg_digest_len: 0
    }
}

fn cms_encode_detached(signer_cert: X509Cert, is_gost: int, sig64: u8_buf) -> str {
    // Digest AlgorithmIdentifier
    mut dig_alg_in = asn1_buf_new(16)
    if is_gost != 0 {
        mut go = u8_buf(8)
        go[0] = 42; go[1] = 133; go[2] = 3; go[3] = 7; go[4] = 1; go[5] = 1; go[6] = 2; go[7] = 2 // 1.2.643.7.1.1.2.2
        asn1_write_oid_bytes(dig_alg_in, go, 8)
    } else {
        mut so = u8_buf(9)
        so[0] = 96; so[1] = 134; so[2] = 72; so[3] = 1; so[4] = 101; so[5] = 3
        so[6] = 4; so[7] = 2; so[8] = 1 // 2.16.840.1.101.3.4.2.1 (SHA-256)
        asn1_write_oid_bytes(dig_alg_in, so, 9)
    }
    mut dig_alg = asn1_buf_new(24)
    asn1_write_seq(dig_alg, dig_alg_in)

    // digestAlgorithms SET
    mut dig_set = asn1_buf_new(32)
    asn1_write_set(dig_set, dig_alg)

    // encapContentInfo (detached: eContentType = 1.2.840.113549.1.7.1, no eContent)
    mut eci_in = asn1_buf_new(16)
    mut oid_data = u8_buf(9)
    oid_data[0] = 42; oid_data[1] = 134; oid_data[2] = 72; oid_data[3] = 134; oid_data[4] = 247
    oid_data[5] = 13; oid_data[6] = 1; oid_data[7] = 7; oid_data[8] = 1
    asn1_write_oid_bytes(eci_in, oid_data, 9)
    mut eci = asn1_buf_new(24)
    asn1_write_seq(eci, eci_in)

    // certificates [0] IMPLICIT CertificateSet
    mut certs_in = asn1_buf_new(signer_cert.der_len + 8)
    asn1_write_raw(certs_in, signer_cert.der, 0, signer_cert.der_len)

    // SignerInfo
    mut si_in = asn1_buf_new(512)
    asn1_write_int_i64(si_in, 1) // version 1
    mut isn_in = asn1_buf_new(256)
    x509_write_name(isn_in, signer_cert.issuer_cn, "")
    mut ser_b = u8_buf(64)
    let ser_n = pki_parse_hex_bytes(u8_buf_from_str(signer_cert.serial_hex), 0, len(signer_cert.serial_hex), ser_b)
    if ser_n > 0 { asn1_write_tlv(isn_in, 2, ser_b, 0, ser_n) }
    else { asn1_write_int_i64(isn_in, 1) }
    asn1_write_seq(si_in, isn_in)
    asn1_write_raw(si_in, dig_alg.data, 0, dig_alg.len)
    if is_gost != 0 { x509_write_gost256_sig_alg_id(si_in) }
    else { x509_write_ed25519_alg_id(si_in) }
    asn1_write_octet_string(si_in, sig64, 0, 64)
    mut si = asn1_buf_new(si_in.len + 16)
    asn1_write_seq(si, si_in)
    mut si_set = asn1_buf_new(si.len + 16)
    asn1_write_set(si_set, si)

    // SignedData
    mut sd_in = asn1_buf_new(signer_cert.der_len + si_set.len + 128)
    asn1_write_int_i64(sd_in, 1)
    asn1_write_raw(sd_in, dig_set.data, 0, dig_set.len)
    asn1_write_raw(sd_in, eci.data, 0, eci.len)
    asn1_write_ctx(sd_in, 0, 1, certs_in)
    asn1_write_raw(sd_in, si_set.data, 0, si_set.len)
    mut sd = asn1_buf_new(sd_in.len + 16)
    asn1_write_seq(sd, sd_in)

    // ContentInfo
    mut ci_in = asn1_buf_new(sd.len + 32)
    mut oid_sd = u8_buf(9)
    oid_sd[0] = 42; oid_sd[1] = 134; oid_sd[2] = 72; oid_sd[3] = 134; oid_sd[4] = 247
    oid_sd[5] = 13; oid_sd[6] = 1; oid_sd[7] = 7; oid_sd[8] = 2 // 1.2.840.113549.1.7.2
    asn1_write_oid_bytes(ci_in, oid_sd, 9)
    asn1_write_ctx(ci_in, 0, 1, sd)
    mut ci = asn1_buf_new(ci_in.len + 16)
    asn1_write_seq(ci, ci_in)
    return pem_encode("CMS", ci.data, 0, ci.len)
}

fn u8_buf_from_str(s: str) -> u8_buf {
    mut b = u8_buf(len(s) + 2)
    if len(s) > 0 { u8_write_str(b, 0, s) }
    return b
}

pub fn cms_sign_detached_ed25519(seed32: u8_buf, signer_cert_pem: str, data: u8_buf, data_len: int) -> str {
    if len(seed32) < 32 || data_len < 0 || data_len > len(data) { return "" }
    let cert = x509_parse_pem(signer_cert_pem)
    if cert.valid == 0 { return "" }
    mut sig64 = u8_buf(64)
    ed25519_sign(seed32, data, 0, data_len, sig64, 0)
    return cms_encode_detached(cert, 0, sig64)
}

pub fn cms_sign_detached_gost256(priv32: u8_buf, signer_cert_pem: str, data: u8_buf, data_len: int) -> str {
    if len(priv32) < 32 || data_len < 0 || data_len > len(data) { return "" }
    let cert = x509_parse_pem(signer_cert_pem)
    if cert.valid == 0 { return "" }
    mut sig64 = u8_buf(64)
    if gost3410_256_sign(priv32, data, data_len, sig64) != 64 { return "" }
    return cms_encode_detached(cert, 1, sig64)
}

fn cms_build_signed_attrs_gost256(data: u8_buf, data_len: int) -> Asn1Buf {
    // contentType attribute (1.2.840.113549.1.9.3 = 1.2.840.113549.1.7.1)
    mut ct_oid = u8_buf(9)
    ct_oid[0] = 42; ct_oid[1] = 134; ct_oid[2] = 72; ct_oid[3] = 134; ct_oid[4] = 247
    ct_oid[5] = 13; ct_oid[6] = 1; ct_oid[7] = 9; ct_oid[8] = 3
    mut data_oid = u8_buf(9)
    data_oid[0] = 42; data_oid[1] = 134; data_oid[2] = 72; data_oid[3] = 134; data_oid[4] = 247
    data_oid[5] = 13; data_oid[6] = 1; data_oid[7] = 7; data_oid[8] = 1
    mut ct_val = asn1_buf_new(16)
    asn1_write_oid_bytes(ct_val, data_oid, 9)
    mut ct_in = asn1_buf_new(32)
    asn1_write_oid_bytes(ct_in, ct_oid, 9)
    asn1_write_set(ct_in, ct_val)
    mut ct_attr = asn1_buf_new(40)
    asn1_write_seq(ct_attr, ct_in)

    // messageDigest attribute (1.2.840.113549.1.9.4 = Streebog-256(data))
    mut md32 = u8_buf(32)
    streebog256_bytes(data, 0, data_len, md32, 0)
    mut md_oid = u8_buf(9)
    md_oid[0] = 42; md_oid[1] = 134; md_oid[2] = 72; md_oid[3] = 134; md_oid[4] = 247
    md_oid[5] = 13; md_oid[6] = 1; md_oid[7] = 9; md_oid[8] = 4
    mut md_val = asn1_buf_new(40)
    asn1_write_octet_string(md_val, md32, 0, 32)
    mut md_in = asn1_buf_new(64)
    asn1_write_oid_bytes(md_in, md_oid, 9)
    asn1_write_set(md_in, md_val)
    mut md_attr = asn1_buf_new(72)
    asn1_write_seq(md_attr, md_in)

    // Attributes body (sorted by DER: contentType 06..09 03 < messageDigest 06..09 04)
    mut attrs = asn1_buf_new(128)
    asn1_write_raw(attrs, ct_attr.data, 0, ct_attr.len)
    asn1_write_raw(attrs, md_attr.data, 0, md_attr.len)
    return attrs
}

// RFC 5652 sec 5.4 GOST-256 detached CMS SignedData WITH signedAttrs (contentType + messageDigest).
pub fn cms_sign_detached_attrs_gost256(priv32: u8_buf, signer_cert_pem: str, data: u8_buf, data_len: int) -> str {
    if len(priv32) < 32 || data_len < 0 || data_len > len(data) { return "" }
    let cert = x509_parse_pem(signer_cert_pem)
    if cert.valid == 0 { return "" }

    mut attrs_in = cms_build_signed_attrs_gost256(data, data_len)
    mut attrs_set = asn1_buf_new(attrs_in.len + 16)
    asn1_write_set(attrs_set, attrs_in)
    mut sig64 = u8_buf(64)
    if gost3410_256_sign(priv32, attrs_set.data, attrs_set.len, sig64) != 64 { return "" }

    mut dig_alg_in = asn1_buf_new(16)
    mut go = u8_buf(8)
    go[0] = 42; go[1] = 133; go[2] = 3; go[3] = 7; go[4] = 1; go[5] = 1; go[6] = 2; go[7] = 2
    asn1_write_oid_bytes(dig_alg_in, go, 8)
    mut dig_alg = asn1_buf_new(24); asn1_write_seq(dig_alg, dig_alg_in)
    mut dig_set = asn1_buf_new(32); asn1_write_set(dig_set, dig_alg)

    mut eci_in = asn1_buf_new(16)
    mut oid_data = u8_buf(9)
    oid_data[0] = 42; oid_data[1] = 134; oid_data[2] = 72; oid_data[3] = 134; oid_data[4] = 247
    oid_data[5] = 13; oid_data[6] = 1; oid_data[7] = 7; oid_data[8] = 1
    asn1_write_oid_bytes(eci_in, oid_data, 9)
    mut eci = asn1_buf_new(24); asn1_write_seq(eci, eci_in)

    mut certs_in = asn1_buf_new(cert.der_len + 8)
    asn1_write_raw(certs_in, cert.der, 0, cert.der_len)

    mut si_in = asn1_buf_new(640)
    asn1_write_int_i64(si_in, 1)
    mut isn_in = asn1_buf_new(256)
    x509_write_name(isn_in, cert.issuer_cn, "")
    mut ser_b = u8_buf(64)
    let ser_n = pki_parse_hex_bytes(u8_buf_from_str(cert.serial_hex), 0, len(cert.serial_hex), ser_b)
    if ser_n > 0 { asn1_write_tlv(isn_in, 2, ser_b, 0, ser_n) }
    else { asn1_write_int_i64(isn_in, 1) }
    asn1_write_seq(si_in, isn_in)
    asn1_write_raw(si_in, dig_alg.data, 0, dig_alg.len)
    // [0] IMPLICIT signedAttrs
    asn1_write_ctx(si_in, 0, 1, attrs_in)
    x509_write_gost256_sig_alg_id(si_in)
    asn1_write_octet_string(si_in, sig64, 0, 64)
    mut si = asn1_buf_new(si_in.len + 16); asn1_write_seq(si, si_in)
    mut si_set = asn1_buf_new(si.len + 16); asn1_write_set(si_set, si)

    mut sd_in = asn1_buf_new(cert.der_len + si_set.len + 128)
    asn1_write_int_i64(sd_in, 1)
    asn1_write_raw(sd_in, dig_set.data, 0, dig_set.len)
    asn1_write_raw(sd_in, eci.data, 0, eci.len)
    asn1_write_ctx(sd_in, 0, 1, certs_in)
    asn1_write_raw(sd_in, si_set.data, 0, si_set.len)
    mut sd = asn1_buf_new(sd_in.len + 16); asn1_write_seq(sd, sd_in)

    mut ci_in = asn1_buf_new(sd.len + 32)
    mut oid_sd = u8_buf(9)
    oid_sd[0] = 42; oid_sd[1] = 134; oid_sd[2] = 72; oid_sd[3] = 134; oid_sd[4] = 247
    oid_sd[5] = 13; oid_sd[6] = 1; oid_sd[7] = 7; oid_sd[8] = 2
    asn1_write_oid_bytes(ci_in, oid_sd, 9)
    asn1_write_ctx(ci_in, 0, 1, sd)
    mut ci = asn1_buf_new(ci_in.len + 16); asn1_write_seq(ci, ci_in)
    return pem_encode("CMS", ci.data, 0, ci.len)
}

fn cms_extract_msg_digest(der: u8_buf, off: int, end_p: int, mut md_out: u8_buf) -> int {
    mut p = off
    while p < end_p {
        let at = asn1_read_tlv(der, p, end_p)
        if at.ok == 0 || at.tag != 48 { break }
        let oid = asn1_read_tlv(der, at.val_off, at.val_off + at.val_len)
        if oid.ok != 0 && oid.tag == 6 && asn1_oid_eq(der, oid.val_off, oid.val_len, "1.2.840.113549.1.9.4") == 1 {
            let st = asn1_read_tlv(der, oid.next_off, at.val_off + at.val_len)
            if st.ok != 0 && st.tag == 49 {
                let oc = asn1_read_tlv(der, st.val_off, st.val_off + st.val_len)
                if oc.ok != 0 && oc.tag == 4 && oc.val_len <= len(md_out) {
                    buf_copy(md_out, 0, der, oc.val_off, oc.val_len)
                    return oc.val_len
                }
            }
        }
        p = at.next_off
    }
    return 0
}

pub fn cms_parse_pem(pem: str) -> CmsSigned {
    let n = len(pem)
    if n <= 0 { return cms_empty() }
    mut der = u8_buf(n + 16)
    let dn = pem_decode_first(pem, "CMS", der, 0)
    if dn <= 0 { return cms_empty() }
    let ci = asn1_read_tlv(der, 0, dn)
    if ci.ok == 0 || ci.tag != 48 { return cms_empty() }
    let ct_oid = asn1_read_tlv(der, ci.val_off, ci.val_off + ci.val_len)
    if ct_oid.ok == 0 || ct_oid.tag != 6 || asn1_oid_eq(der, ct_oid.val_off, ct_oid.val_len, "1.2.840.113549.1.7.2") == 0 {
        return cms_empty()
    }
    let ctx0 = asn1_read_tlv(der, ct_oid.next_off, ci.val_off + ci.val_len)
    if ctx0.ok == 0 || ctx0.tag != 160 { return cms_empty() }
    let sd = asn1_read_tlv(der, ctx0.val_off, ctx0.val_off + ctx0.val_len)
    if sd.ok == 0 || sd.tag != 48 { return cms_empty() }
    let sd_end = sd.val_off + sd.val_len

    let ver = asn1_read_tlv(der, sd.val_off, sd_end)
    if ver.ok == 0 || ver.tag != 2 { return cms_empty() }
    let dalgs = asn1_read_tlv(der, ver.next_off, sd_end)
    if dalgs.ok == 0 || dalgs.tag != 49 { return cms_empty() }
    let eci = asn1_read_tlv(der, dalgs.next_off, sd_end)
    if eci.ok == 0 || eci.tag != 48 { return cms_empty() }

    mut p = eci.next_off
    mut cert_der = u8_buf(0); mut cert_len = 0
    let copt = asn1_read_tlv(der, p, sd_end)
    if copt.ok != 0 && copt.tag == 160 {
        let cert_t = asn1_read_tlv(der, copt.val_off, copt.val_off + copt.val_len)
        if cert_t.ok != 0 && cert_t.tag == 48 {
            cert_len = cert_t.next_off - cert_t.hdr_off
            cert_der = u8_buf(cert_len)
            buf_copy(cert_der, 0, der, cert_t.hdr_off, cert_len)
        }
        p = copt.next_off
    }
    let si_set = asn1_read_tlv(der, p, sd_end)
    if si_set.ok == 0 || si_set.tag != 49 { return cms_empty() }
    let si = asn1_read_tlv(der, si_set.val_off, si_set.val_off + si_set.val_len)
    if si.ok == 0 || si.tag != 48 { return cms_empty() }
    let si_end = si.val_off + si.val_len

    let sver = asn1_read_tlv(der, si.val_off, si_end)
    if sver.ok == 0 || sver.tag != 2 { return cms_empty() }
    let sid = asn1_read_tlv(der, sver.next_off, si_end)
    if sid.ok == 0 { return cms_empty() }
    let dig_a = asn1_read_tlv(der, sid.next_off, si_end)
    if dig_a.ok == 0 || dig_a.tag != 48 { return cms_empty() }
    let dig_oid_t = asn1_read_tlv(der, dig_a.val_off, dig_a.val_off + dig_a.val_len)
    if dig_oid_t.ok == 0 || dig_oid_t.tag != 6 { return cms_empty() }
    let dig_oid = asn1_oid_to_str(der, dig_oid_t.val_off, dig_oid_t.val_len)

    // Optional [0] IMPLICIT signedAttrs (RFC 5652 sec 5.4)
    mut sip = dig_a.next_off
    mut has_sa = 0
    mut sa_set = u8_buf(0)
    mut sa_len = 0
    mut md_b = u8_buf(64)
    mut md_len = 0
    let sa_opt = asn1_read_tlv(der, sip, si_end)
    if sa_opt.ok != 0 && sa_opt.tag == 160 {
        has_sa = 1
        sa_len = sa_opt.next_off - sa_opt.hdr_off
        sa_set = u8_buf(sa_len)
        buf_copy(sa_set, 0, der, sa_opt.hdr_off, sa_len)
        sa_set[0] = 49 // re-tag [0] IMPLICIT -> SET (0x31) for signature verification
        md_len = cms_extract_msg_digest(der, sa_opt.val_off, sa_opt.val_off + sa_opt.val_len, md_b)
        if md_len <= 0 { return cms_empty() }
        sip = sa_opt.next_off
    }

    let sig_a = asn1_read_tlv(der, sip, si_end)
    if sig_a.ok == 0 || sig_a.tag != 48 { return cms_empty() }
    let sig_oid_t = asn1_read_tlv(der, sig_a.val_off, sig_a.val_off + sig_a.val_len)
    if sig_oid_t.ok == 0 || sig_oid_t.tag != 6 { return cms_empty() }
    let sig_oid = asn1_oid_to_str(der, sig_oid_t.val_off, sig_oid_t.val_len)

    let sig_oct = asn1_read_tlv(der, sig_a.next_off, si_end)
    if sig_oct.ok == 0 || sig_oct.tag != 4 { return cms_empty() }
    mut sig_b = u8_buf(sig_oct.val_len)
    buf_copy(sig_b, 0, der, sig_oct.val_off, sig_oct.val_len)

    return CmsSigned {
        valid: 1, digest_alg_oid: dig_oid, sig_alg_oid: sig_oid,
        sig: sig_b, sig_len: sig_oct.val_len,
        signer_cert_der: cert_der, signer_cert_len: cert_len,
        has_signed_attrs: has_sa, signed_attrs_set: sa_set, signed_attrs_len: sa_len,
        msg_digest: md_b, msg_digest_len: md_len
    }
}

pub fn cms_verify_detached(cms: CmsSigned, data: u8_buf, data_len: int) -> int {
    if cms.valid == 0 || cms.signer_cert_len <= 0 || data_len < 0 || data_len > len(data) { return 0 }
    let cert = x509_parse_der(cms.signer_cert_der, 0, cms.signer_cert_len)
    if cert.valid == 0 { return 0 }

    if cms.has_signed_attrs != 0 {
        if ct_eq_str(cms.digest_alg_oid, "1.2.643.7.1.1.2.2") == 1 {
            if cms.msg_digest_len != 32 { return 0 }
            mut want = u8_buf(32)
            streebog256_bytes(data, 0, data_len, want, 0)
            if ct_eq_buf(want, 0, cms.msg_digest, 0, 32) != 1 { return 0 }
        } else if ct_eq_str(cms.digest_alg_oid, "2.16.840.1.101.3.4.2.1") == 1 {
            if cms.msg_digest_len != 32 { return 0 }
            mut want = u8_buf(32)
            sha256_bytes(data, 0, data_len, want, 0)
            if ct_eq_buf(want, 0, cms.msg_digest, 0, 32) != 1 { return 0 }
        } else {
            return 0
        }
        if ct_eq_str(cms.sig_alg_oid, "1.3.101.112") == 1 && ct_eq_str(cert.pub_key_alg_oid, "1.3.101.112") == 1 {
            if cert.pub_key_len != 32 || cms.sig_len != 64 { return 0 }
            return ed25519_verify(cert.pub_key, cms.signed_attrs_set, 0, cms.signed_attrs_len, cms.sig, 0)
        }
        if ct_eq_str(cms.sig_alg_oid, "1.2.643.7.1.1.3.2") == 1 && ct_eq_str(cert.pub_key_alg_oid, "1.2.643.7.1.1.1.1") == 1 {
            if ct_eq_str(cert.pub_key_param_oid, "1.2.643.7.1.2.1.1.2") == 0 && ct_eq_str(cert.pub_key_param_oid, "1.2.643.2.2.35.1") == 0 {
                return 0
            }
            if cms.sig_len != 64 { return 0 }
            let oct = asn1_read_tlv(cert.pub_key, 0, cert.pub_key_len)
            if oct.ok == 0 || oct.tag != 4 || oct.val_len != 64 { return 0 }
            mut pub64 = u8_buf(64); buf_copy(pub64, 0, cert.pub_key, oct.val_off, 64)
            return gost3410_256_verify(pub64, cms.signed_attrs_set, cms.signed_attrs_len, cms.sig)
        }
        return 0
    }

    if ct_eq_str(cms.sig_alg_oid, "1.3.101.112") == 1 && ct_eq_str(cert.pub_key_alg_oid, "1.3.101.112") == 1 {
        if cert.pub_key_len != 32 || cms.sig_len != 64 { return 0 }
        return ed25519_verify(cert.pub_key, data, 0, data_len, cms.sig, 0)
    }
    if ct_eq_str(cms.sig_alg_oid, "1.2.643.7.1.1.3.2") == 1 && ct_eq_str(cert.pub_key_alg_oid, "1.2.643.7.1.1.1.1") == 1 {
        if ct_eq_str(cert.pub_key_param_oid, "1.2.643.7.1.2.1.1.2") == 0 && ct_eq_str(cert.pub_key_param_oid, "1.2.643.2.2.35.1") == 0 {
            return 0
        }
        if cms.sig_len != 64 { return 0 }
        let oct = asn1_read_tlv(cert.pub_key, 0, cert.pub_key_len)
        if oct.ok == 0 || oct.tag != 4 || oct.val_len != 64 { return 0 }
        mut pub64 = u8_buf(64); buf_copy(pub64, 0, cert.pub_key, oct.val_off, 64)
        return gost3410_256_verify(pub64, data, data_len, cms.sig)
    }
    return 0
}

// Verify detached CMS signature AND verify the embedded signer cert chains to trusted ca_cert with valid time and digitalSignature KU.
pub fn cms_verify_detached_trusted(cms: CmsSigned, data: u8_buf, data_len: int, ca_cert: X509Cert, now_unix_secs: int) -> int {
    if now_unix_secs <= 0 || cms.valid == 0 || ca_cert.valid == 0 || cms.signer_cert_len <= 0 { return 0 }
    let cert = x509_parse_der(cms.signer_cert_der, 0, cms.signer_cert_len)
    if cert.valid == 0 { return 0 }
    if cert.key_usage != 0 && (cert.key_usage & 128) == 0 { return 0 } // require digitalSignature
    mut trusted = 0
    if cert.der_len == ca_cert.der_len && ct_eq_buf(cert.der, 0, ca_cert.der, 0, cert.der_len) == 1 {
        if x509_is_valid_at(cert, now_unix_secs) == 1 && x509_verify_signature(cert, ca_cert) == 1 {
            trusted = 1
        }
    } else if x509_verify_chain(cert, ca_cert, "", now_unix_secs) == 1 {
        trusted = 1
    }
    if trusted == 0 { return 0 }
    return cms_verify_detached(cms, data, data_len)
}

// ============================================================================
// RFC 5958 Encrypted PKCS#8 (PBES2: PBKDF2-HMAC-SHA256 + AES-256-CBC)
// ============================================================================

pub fn pkcs8_encrypt_pem(plain_pkcs8_pem: str, password: str, salt16: u8_buf, iv16: u8_buf, iterations: int) -> str {
    if len(plain_pkcs8_pem) <= 0 || len(password) <= 0 || len(salt16) < 16 || len(iv16) < 16 || iterations < 1000 {
        return ""
    }
    mut pder = u8_buf(len(plain_pkcs8_pem) + 16)
    let p_len = pem_decode_first(plain_pkcs8_pem, "PRIVATE KEY", pder, 0)
    if p_len <= 0 { buf_fill(pder, 0); return "" }

    mut pass_b = u8_buf(len(password))
    u8_write_str(pass_b, 0, password)
    mut salt_exact = u8_buf(16)
    buf_copy(salt_exact, 0, salt16, 0, 16)
    mut key32 = u8_buf(32)
    if pbkdf2_hmac_sha256_bytes(pass_b, salt_exact, iterations, key32, 32) != 32 {
        buf_fill(pass_b, 0); buf_fill(key32, 0); buf_fill(pder, 0); return ""
    }
    buf_fill(pass_b, 0)

    mut ct = u8_buf(p_len + 32)
    let ct_len = aes_cbc_encrypt(key32, iv16, pder, p_len, ct)
    buf_fill(key32, 0); buf_fill(pder, 0)
    if ct_len <= 0 { buf_fill(ct, 0); return "" }

    // PRF: hmacWithSHA256 (1.2.840.113549.2.9) + NULL
    mut prf_oid = u8_buf(8)
    prf_oid[0] = 42; prf_oid[1] = 134; prf_oid[2] = 72; prf_oid[3] = 134; prf_oid[4] = 247; prf_oid[5] = 13; prf_oid[6] = 2; prf_oid[7] = 9
    mut prf_in = asn1_buf_new(24)
    asn1_write_oid_bytes(prf_in, prf_oid, 8)
    asn1_write_raw_byte(prf_in, 5); asn1_write_raw_byte(prf_in, 0) // NULL
    mut prf_seq = asn1_buf_new(32); asn1_write_seq(prf_seq, prf_in)

    // PBKDF2-params
    mut kdf_p_in = asn1_buf_new(80)
    asn1_write_octet_string(kdf_p_in, salt_exact, 0, 16)
    asn1_write_int_i64(kdf_p_in, iterations)
    asn1_write_raw(kdf_p_in, prf_seq.data, 0, prf_seq.len)
    mut kdf_p = asn1_buf_new(96); asn1_write_seq(kdf_p, kdf_p_in)

    mut kdf_oid = u8_buf(9)
    kdf_oid[0] = 42; kdf_oid[1] = 134; kdf_oid[2] = 72; kdf_oid[3] = 134; kdf_oid[4] = 247; kdf_oid[5] = 13; kdf_oid[6] = 1; kdf_oid[7] = 5; kdf_oid[8] = 12
    mut kdf_in = asn1_buf_new(128)
    asn1_write_oid_bytes(kdf_in, kdf_oid, 9)
    asn1_write_raw(kdf_in, kdf_p.data, 0, kdf_p.len)
    mut kdf_seq = asn1_buf_new(144); asn1_write_seq(kdf_seq, kdf_in)

    // encryptionScheme: aes256-CBC (2.16.840.1.101.3.4.1.42) + IV OCTET STRING(16)
    mut enc_oid = u8_buf(9)
    enc_oid[0] = 96; enc_oid[1] = 134; enc_oid[2] = 72; enc_oid[3] = 1; enc_oid[4] = 101; enc_oid[5] = 3; enc_oid[6] = 4; enc_oid[7] = 1; enc_oid[8] = 42
    mut enc_in = asn1_buf_new(48)
    asn1_write_oid_bytes(enc_in, enc_oid, 9)
    asn1_write_octet_string(enc_in, iv16, 0, 16)
    mut enc_seq = asn1_buf_new(64); asn1_write_seq(enc_seq, enc_in)

    // PBES2-params
    mut pbes2_p_in = asn1_buf_new(224)
    asn1_write_raw(pbes2_p_in, kdf_seq.data, 0, kdf_seq.len)
    asn1_write_raw(pbes2_p_in, enc_seq.data, 0, enc_seq.len)
    mut pbes2_p = asn1_buf_new(240); asn1_write_seq(pbes2_p, pbes2_p_in)

    mut pbes2_oid = u8_buf(9)
    pbes2_oid[0] = 42; pbes2_oid[1] = 134; pbes2_oid[2] = 72; pbes2_oid[3] = 134; pbes2_oid[4] = 247; pbes2_oid[5] = 13; pbes2_oid[6] = 1; pbes2_oid[7] = 5; pbes2_oid[8] = 13
    mut alg_in = asn1_buf_new(260)
    asn1_write_oid_bytes(alg_in, pbes2_oid, 9)
    asn1_write_raw(alg_in, pbes2_p.data, 0, pbes2_p.len)
    mut alg_seq = asn1_buf_new(280); asn1_write_seq(alg_seq, alg_in)

    mut epki_in = asn1_buf_new(alg_seq.len + ct_len + 32)
    asn1_write_raw(epki_in, alg_seq.data, 0, alg_seq.len)
    asn1_write_octet_string(epki_in, ct, 0, ct_len)
    mut epki = asn1_buf_new(epki_in.len + 16); asn1_write_seq(epki, epki_in)
    buf_fill(ct, 0)
    return pem_encode("ENCRYPTED PRIVATE KEY", epki.data, 0, epki.len)
}

pub fn pkcs8_decrypt_pem(enc_pem: str, password: str) -> str {
    if len(enc_pem) <= 0 || len(password) <= 0 { return "" }
    mut der = u8_buf(len(enc_pem) + 16)
    let dn = pem_decode_first(enc_pem, "ENCRYPTED PRIVATE KEY", der, 0)
    if dn <= 0 { return "" }
    let epki = asn1_read_tlv(der, 0, dn)
    if epki.ok == 0 || epki.tag != 48 || epki.next_off != dn { return "" }
    let alg = asn1_read_tlv(der, epki.val_off, epki.val_off + epki.val_len)
    if alg.ok == 0 || alg.tag != 48 { return "" }
    let pbes2_oid = asn1_read_tlv(der, alg.val_off, alg.val_off + alg.val_len)
    if pbes2_oid.ok == 0 || pbes2_oid.tag != 6 || asn1_oid_eq(der, pbes2_oid.val_off, pbes2_oid.val_len, "1.2.840.113549.1.5.13") == 0 {
        return ""
    }
    let pbes2_p = asn1_read_tlv(der, pbes2_oid.next_off, alg.val_off + alg.val_len)
    if pbes2_p.ok == 0 || pbes2_p.tag != 48 { return "" }
    let kdf = asn1_read_tlv(der, pbes2_p.val_off, pbes2_p.val_off + pbes2_p.val_len)
    if kdf.ok == 0 || kdf.tag != 48 { return "" }
    let kdf_oid = asn1_read_tlv(der, kdf.val_off, kdf.val_off + kdf.val_len)
    if kdf_oid.ok == 0 || kdf_oid.tag != 6 || asn1_oid_eq(der, kdf_oid.val_off, kdf_oid.val_len, "1.2.840.113549.1.5.12") == 0 {
        return ""
    }
    let kdf_p = asn1_read_tlv(der, kdf_oid.next_off, kdf.val_off + kdf.val_len)
    if kdf_p.ok == 0 || kdf_p.tag != 48 { return "" }
    let salt_t = asn1_read_tlv(der, kdf_p.val_off, kdf_p.val_off + kdf_p.val_len)
    if salt_t.ok == 0 || salt_t.tag != 4 || salt_t.val_len <= 0 { return "" }
    let iter_t = asn1_read_tlv(der, salt_t.next_off, kdf_p.val_off + kdf_p.val_len)
    if iter_t.ok == 0 || iter_t.tag != 2 || iter_t.val_len <= 0 || iter_t.val_len > 4 { return "" }
    if (der[iter_t.val_off] & 128) != 0 { return "" }
    mut iters = 0
    mut ii = 0
    while ii < iter_t.val_len {
        iters = (iters << 8) + (der[iter_t.val_off + ii] & 255)
        ii += 1
    }
    if iters < 1 || iters > 2000000 { return "" }
    // Strict PBKDF2-params check: optional keyLength must be 32, prf MUST be hmacWithSHA256 (1.2.840.113549.2.9)
    let kdf_end = kdf_p.val_off + kdf_p.val_len
    mut kp = iter_t.next_off
    if kp >= kdf_end { return "" }
    mut kt = asn1_read_tlv(der, kp, kdf_end)
    if kt.ok == 0 { return "" }
    if kt.tag == 2 {
        if kt.val_len != 1 || (der[kt.val_off] & 255) != 32 { return "" }
        kp = kt.next_off
        if kp >= kdf_end { return "" }
        kt = asn1_read_tlv(der, kp, kdf_end)
        if kt.ok == 0 { return "" }
    }
    if kt.tag != 48 || kt.next_off != kdf_end { return "" }
    let prf_oid = asn1_read_tlv(der, kt.val_off, kt.val_off + kt.val_len)
    if prf_oid.ok == 0 || prf_oid.tag != 6 || asn1_oid_eq(der, prf_oid.val_off, prf_oid.val_len, "1.2.840.113549.2.9") == 0 {
        return ""
    }

    let enc = asn1_read_tlv(der, kdf.next_off, pbes2_p.val_off + pbes2_p.val_len)
    if enc.ok == 0 || enc.tag != 48 { return "" }
    let enc_oid = asn1_read_tlv(der, enc.val_off, enc.val_off + enc.val_len)
    if enc_oid.ok == 0 || enc_oid.tag != 6 || asn1_oid_eq(der, enc_oid.val_off, enc_oid.val_len, "2.16.840.1.101.3.4.1.42") == 0 {
        return ""
    }
    let iv_t = asn1_read_tlv(der, enc_oid.next_off, enc.val_off + enc.val_len)
    if iv_t.ok == 0 || iv_t.tag != 4 || iv_t.val_len != 16 { return "" }

    let ct_t = asn1_read_tlv(der, alg.next_off, epki.val_off + epki.val_len)
    if ct_t.ok == 0 || ct_t.tag != 4 || ct_t.val_len <= 0 || ct_t.next_off != epki.val_off + epki.val_len { return "" }

    mut pass_b = u8_buf(len(password)); u8_write_str(pass_b, 0, password)
    mut salt_b = u8_buf(salt_t.val_len); buf_copy(salt_b, 0, der, salt_t.val_off, salt_t.val_len)
    mut iv16 = u8_buf(16); buf_copy(iv16, 0, der, iv_t.val_off, 16)
    mut ct_b = u8_buf(ct_t.val_len); buf_copy(ct_b, 0, der, ct_t.val_off, ct_t.val_len)
    mut key32 = u8_buf(32)
    if pbkdf2_hmac_sha256_bytes(pass_b, salt_b, iters, key32, 32) != 32 {
        buf_fill(pass_b, 0); buf_fill(key32, 0); return ""
    }
    buf_fill(pass_b, 0)
    mut pt = u8_buf(ct_t.val_len)
    let pt_len = aes_cbc_decrypt(key32, iv16, ct_b, ct_t.val_len, pt)
    buf_fill(key32, 0)
    if pt_len <= 0 { buf_fill(pt, 0); return "" }
    let pchk = asn1_read_tlv(pt, 0, pt_len)
    if pchk.ok == 0 || pchk.tag != 48 || pchk.next_off != pt_len {
        buf_fill(pt, 0)
        return ""
    }
    let s = pem_encode("PRIVATE KEY", pt, 0, pt_len)
    buf_fill(pt, 0)
    return s
}
