fn fuzz_mail() -> int {
    let seed = fuzz_bytes("From: 'A, B' <a@b.c>, =?utf-8?B?w6k=?= <d@e.f>^To: g: x@y.z, w@v.u;^Subject: =?utf-8?Q?a=C3=A9_b?=^ s^Date: Tue, 22 Dec 2026 12:00:00 +0400^MIME-Version: 1.0^Content-Type: multipart/mixed; boundary='xx'^^--xx^Content-Type: text/plain; charset=utf-8^Content-Transfer-Encoding: quoted-printable^^a=3Db=^c^--xx^Content-Type: application/x; name*0*=utf-8; name*1=b^Content-Transfer-Encoding: base64^Content-Disposition: attachment; filename='q.bin'^^AAECAw==^--xx--^")
    mut m = mutator("<>@,;:'~()=?-_ ^*%x")
    mut files = 0
    for i in irange(0, 6000) {
        let n = mutate(m, seed)
        let p = mail_parse_message(m.data, 0, n)
        let _f = mail_parsed_from(p)
        let _s = mail_parsed_subject(p)
        let _d = mail_parsed_date_unix(p)
        let count = mail_parsed_attachment_count(p)
        for k in irange(0, count) { let _n = mail_parsed_attachment_filename(p, k) }
        files += count
        let text = str_from_u8(m.data, 0, n)
        let _a = mail_parse_addr_list(text)
        let _w = mail_rfc2047_decode(text)
        let _v = mail_rfc2231_decode_value(text)
    }
    return files
}
assert(fuzz_mail() > 1000, "hardly any attachment was found")
0
