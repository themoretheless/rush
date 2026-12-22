struct HttpQuery {
    buf: u8_buf,
    pos: int,
    has_q: int
}

pub fn http_query(base_path: str) -> HttpQuery {
    let bl = len(base_path)
    mut cap = 2048
    if bl * 2 + 512 > cap { cap = bl * 2 + 512 }
    mut buf = u8_buf(cap)
    mut pos = 0
    if bl > 0 { pos = u8_write_str(buf, 0, base_path) }
    mut hq = 0
    if pos > 0 && u8_find_byte(buf, 0, pos, 63) >= 0 { hq = 1 }
    return HttpQuery { buf: buf, pos: pos, has_q: hq }
}

fn http_query_ensure(mut buf: u8_buf, cur_pos: int, need: int) -> u8_buf {
    let cap = len(buf)
    if cur_pos + need <= cap { return buf }
    mut ncap = cap * 2
    while ncap < cur_pos + need { ncap = ncap * 2 }
    mut nb = u8_buf(ncap)
    if cur_pos > 0 { buf_copy(nb, 0, buf, 0, cur_pos) }
    return nb
}

impl HttpQuery {
    pub fn add(mut self, key: str, val: str) -> HttpQuery {
        let kl = len(key)
        let vl = len(val)
        let worst = 2 + (kl + vl) * 3 + 8
        mut dst = http_query_ensure(self.buf, self.pos, worst)
        mut p = self.pos
        if self.has_q == 0 { dst[p] = 63 } else { dst[p] = 38 }
        p += 1
        if kl > 0 {
            mut ksrc = u8_buf(kl + 2)
            let _wk = u8_write_str(ksrc, 0, key)
            let ek = http_url_encode_into(ksrc, 0, kl, dst, p)
            if ek > 0 { p += ek }
        }
        dst[p] = 61
        p += 1
        if vl > 0 {
            mut vsrc = u8_buf(vl + 2)
            let _wv = u8_write_str(vsrc, 0, val)
            let ev = http_url_encode_into(vsrc, 0, vl, dst, p)
            if ev > 0 { p += ev }
        }
        return HttpQuery { buf: dst, pos: p, has_q: 1 }
    }

    pub fn add_int(mut self, key: str, val: int) -> HttpQuery {
        let kl = len(key)
        let worst = 2 + kl * 3 + 32
        mut dst = http_query_ensure(self.buf, self.pos, worst)
        mut p = self.pos
        if self.has_q == 0 { dst[p] = 63 } else { dst[p] = 38 }
        p += 1
        if kl > 0 {
            mut ksrc = u8_buf(kl + 2)
            let _wk = u8_write_str(ksrc, 0, key)
            let ek = http_url_encode_into(ksrc, 0, kl, dst, p)
            if ek > 0 { p += ek }
        }
        dst[p] = 61
        p += 1
        p += u8_write_int(dst, p, val)
        return HttpQuery { buf: dst, pos: p, has_q: 1 }
    }

    pub fn len(self) -> int { return self.pos }

    pub fn build(self) -> str {
        if self.pos <= 0 { return "" }
        return str_from_u8(self.buf, 0, self.pos)
    }
}

// ---------------------------------------------------------------------------

pub fn http_basename(path: str) -> str {
    let n = len(path)
    if n <= 0 { return "" }
    mut buf = u8_buf(n + 4)
    let _w = u8_write_str(buf, 0, path)
    mut last_sep = -1
    mut i = 0
    while i < n {
        let c = buf[i] & 255
        if c == 47 || c == 92 { last_sep = i }
        i += 1
    }
    let start = last_sep + 1
    let blen = n - start
    if blen <= 0 { return "" }
    if u8_eq(buf, start, blen, ".") != 0 || u8_eq(buf, start, blen, "..") != 0 {
        return ""
    }
    return str_from_u8(buf, start, blen)
}

pub fn http_mime_from_ext(path_or_name: str) -> str {
    let n = len(path_or_name)
    if n <= 0 { return "application/octet-stream" }
    mut buf = u8_buf(n + 4)
    let _w = u8_write_str(buf, 0, path_or_name)
    mut dot = -1
    mut i = 0
    while i < n {
        let c = buf[i] & 255
        if c == 46 { dot = i }
        else if c == 47 || c == 92 { dot = -1 }
        i += 1
    }
    if dot < 0 { return "application/octet-stream" }
    let elen = n - (dot + 1)
    if elen <= 0 || elen > 16 { return "application/octet-stream" }
    mut scratch = u8_buf(32)
    let off = dot + 1
    if http_ascii_eq_ci_buf(buf, off, elen, scratch, "json") != 0 { return "application/json; charset=utf-8" }
    if http_ascii_eq_ci_buf(buf, off, elen, scratch, "yaml") != 0 ||
       http_ascii_eq_ci_buf(buf, off, elen, scratch, "yml") != 0 { return "application/yaml; charset=utf-8" }
    if http_ascii_eq_ci_buf(buf, off, elen, scratch, "xml") != 0 { return "application/xml; charset=utf-8" }
    if http_ascii_eq_ci_buf(buf, off, elen, scratch, "txt") != 0 ||
       http_ascii_eq_ci_buf(buf, off, elen, scratch, "log") != 0 ||
       http_ascii_eq_ci_buf(buf, off, elen, scratch, "md") != 0 { return "text/plain; charset=utf-8" }
    if http_ascii_eq_ci_buf(buf, off, elen, scratch, "html") != 0 ||
       http_ascii_eq_ci_buf(buf, off, elen, scratch, "htm") != 0 { return "text/html; charset=utf-8" }
    if http_ascii_eq_ci_buf(buf, off, elen, scratch, "css") != 0 { return "text/css; charset=utf-8" }
    if http_ascii_eq_ci_buf(buf, off, elen, scratch, "js") != 0 ||
       http_ascii_eq_ci_buf(buf, off, elen, scratch, "mjs") != 0 { return "application/javascript; charset=utf-8" }
    if http_ascii_eq_ci_buf(buf, off, elen, scratch, "csv") != 0 { return "text/csv; charset=utf-8" }
    if http_ascii_eq_ci_buf(buf, off, elen, scratch, "pdf") != 0 { return "application/pdf" }
    if http_ascii_eq_ci_buf(buf, off, elen, scratch, "zip") != 0 { return "application/zip" }
    if http_ascii_eq_ci_buf(buf, off, elen, scratch, "gz") != 0 ||
       http_ascii_eq_ci_buf(buf, off, elen, scratch, "gzip") != 0 { return "application/gzip" }
    if http_ascii_eq_ci_buf(buf, off, elen, scratch, "tar") != 0 { return "application/x-tar" }
    if http_ascii_eq_ci_buf(buf, off, elen, scratch, "png") != 0 { return "image/png" }
    if http_ascii_eq_ci_buf(buf, off, elen, scratch, "jpg") != 0 ||
       http_ascii_eq_ci_buf(buf, off, elen, scratch, "jpeg") != 0 { return "image/jpeg" }
    if http_ascii_eq_ci_buf(buf, off, elen, scratch, "gif") != 0 { return "image/gif" }
    if http_ascii_eq_ci_buf(buf, off, elen, scratch, "webp") != 0 { return "image/webp" }
    if http_ascii_eq_ci_buf(buf, off, elen, scratch, "svg") != 0 { return "image/svg+xml" }
    if http_ascii_eq_ci_buf(buf, off, elen, scratch, "ico") != 0 { return "image/x-icon" }
    if http_ascii_eq_ci_buf(buf, off, elen, scratch, "mp4") != 0 { return "video/mp4" }
    if http_ascii_eq_ci_buf(buf, off, elen, scratch, "mp3") != 0 { return "audio/mpeg" }
    if http_ascii_eq_ci_buf(buf, off, elen, scratch, "wasm") != 0 { return "application/wasm" }
    return "application/octet-stream"
}

pub fn http_content_disposition_filename(header_val: str) -> str {
    let n = len(header_val)
    if n <= 0 { return "" }
    mut buf = u8_buf(n + 8)
    let _w = u8_write_str(buf, 0, header_val)
    mut scratch = u8_buf(64)
    mut tb = i64_buf(4)
    mut ext_name = ""
    mut std_name = ""

    mut cur = 0
    while cur < n {
        mut nxt = u8_find_byte(buf, cur, n, 59)
        if nxt < 0 { nxt = n }
        if http_trim_bounds(buf, cur, nxt, tb) > 0 {
            let ps = tb[0]
            let pe = tb[1]
            let eq = u8_find_byte(buf, ps, pe, 61)
            if eq > ps {
                let _kn = http_trim_bounds(buf, ps, eq, tb)
                let ks = tb[0]
                let kl = tb[1] - tb[0]
                let _vn = http_trim_bounds(buf, eq + 1, pe, tb)
                let vs = tb[0]
                let ve = tb[1]
                if http_ascii_eq_ci_buf(buf, ks, kl, scratch, "filename*") != 0 && vs < ve {
                    mut ds = vs
                    mut q2 = vs
                    while q2 + 1 < ve {
                        if buf[q2] == 39 && buf[q2 + 1] == 39 {
                            ds = q2 + 2
                            break
                        }
                        q2 += 1
                    }
                    if ds < ve {
                        mut dec_b = u8_buf(ve - ds + 4)
                        let dl = http_url_decode_into(buf, ds, ve - ds, dec_b, 0)
                        if dl > 0 {
                            ext_name = http_basename(str_from_u8(dec_b, 0, dl))
                        }
                    }
                } else if http_ascii_eq_ci_buf(buf, ks, kl, scratch, "filename") != 0 && vs < ve {
                    mut qs = vs
                    mut qe = ve
                    if buf[qs] == 34 {
                        qs += 1
                        let qclose = u8_find_byte(buf, qs, qe, 34)
                        if qclose >= 0 { qe = qclose }
                    }
                    if qs < qe {
                        std_name = http_basename(str_from_u8(buf, qs, qe - qs))
                    }
                }
            }
        }
        cur = nxt + 1
    }
    if len(ext_name) > 0 { return ext_name }
    return std_name
}


// --- HttpContent, HttpForm, HttpMultipart, and File Helpers ---

fn http_read_file_buf(path: str, mut out_len: i64_buf) -> u8_buf {
    out_len[0] = -1
    let st_sz = io_stat(path, 0)
    if st_sz < 0 {
        out_len[0] = http_err_io()
        return u8_buf(1)
    }
    let fd = io_open(path, 0)
    if fd < 0 {
        out_len[0] = http_err_io()
        return u8_buf(1)
    }
    mut cap = st_sz
    if cap < 64 { cap = 64 }
    mut buf = u8_buf(cap + 4)
    mut tot = 0
    while tot < st_sz {
        let nr = io_read(fd, buf, tot, st_sz - tot)
        if nr < 0 {
            io_close(fd)
            out_len[0] = http_err_io()
            return u8_buf(1)
        }
        if nr == 0 { break }
        tot += nr
    }
    io_close(fd)
    out_len[0] = tot
    return buf
}

fn http_write_file_fd_all(fd: int, src: u8_buf, off: int, n: int) -> int {
    mut written = 0
    while written < n {
        let nw = io_write(fd, src, off + written, n - written)
        if nw <= 0 { return http_err_io() }
        written += nw
    }
    return written
}

fn http_write_file_path(path: str, src: u8_buf, off: int, n: int) -> int {
    let fd = io_open(path, 5)
    if fd < 0 { return http_err_io() }
    if io_truncate(fd, 0) < 0 {
        io_close(fd)
        return http_err_io()
    }
    if n > 0 {
        let w = http_write_file_fd_all(fd, src, off, n)
        if w < 0 {
            io_close(fd)
            return w
        }
    }
    io_close(fd)
    return n
}

struct HttpContent {
    buf: u8_buf,
    off: int,
    len: int,
    content_type: str,
    content_encoding: str
}

pub fn http_bytes(
    mut src: u8_buf,
    off: int,
    n: int,
    content_type: str
) -> HttpContent {
    mut ct = content_type
    if len(ct) == 0 { ct = "application/octet-stream" }
    return HttpContent { buf: src, off: off, len: n, content_type: ct, content_encoding: "" }
}

pub fn http_text(body: str) -> HttpContent {
    let n = len(body)
    mut cap = n + 4
    if cap < 8 { cap = 8 }
    mut buf = u8_buf(cap)
    if n > 0 { let _w = u8_write_str(buf, 0, body) }
    return HttpContent { buf: buf, off: 0, len: n, content_type: "text/plain; charset=utf-8", content_encoding: "" }
}

pub fn http_json(body: str) -> HttpContent {
    let n = len(body)
    mut cap = n + 4
    if cap < 8 { cap = 8 }
    mut buf = u8_buf(cap)
    if n > 0 { let _w = u8_write_str(buf, 0, body) }
    return HttpContent { buf: buf, off: 0, len: n, content_type: "application/json; charset=utf-8", content_encoding: "" }
}

pub fn http_json_bytes(mut src: u8_buf, off: int, n: int) -> HttpContent {
    return HttpContent { buf: src, off: off, len: n, content_type: "application/json; charset=utf-8", content_encoding: "" }
}

pub fn http_file_content(file_path: str) -> HttpContent {
    mut ol = i64_buf(2)
    mut buf = http_read_file_buf(file_path, ol)
    let flen = ol[0]
    if flen < 0 {
        return HttpContent { buf: u8_buf(1), off: 0, len: http_err_io(), content_type: "", content_encoding: "" }
    }
    return HttpContent {
        buf: buf,
        off: 0,
        len: flen,
        content_type: http_mime_from_ext(file_path),
        content_encoding: ""
    }
}

impl HttpContent {
    pub fn len(self) -> int { return self.len }
    pub fn content_type(self) -> str { return self.content_type }
    pub fn content_encoding(self) -> str { return self.content_encoding }
    pub fn is_valid(self) -> int { if self.len >= 0 { return 1 }; return 0 }

    pub fn gzip(mut self) -> HttpContent {
        if self.len < 0 {
            return HttpContent { buf: u8_buf(1), off: 0, len: self.len, content_type: self.content_type, content_encoding: "gzip" }
        }
        mut cap = (self.len * 9) / 8 + 64
        if cap < 128 { cap = 128 }
        mut out = u8_buf(cap)
        let gz_n = http_gzip_encode(self.buf, self.off, self.len, out, 0)
        return HttpContent { buf: out, off: 0, len: gz_n, content_type: self.content_type, content_encoding: "gzip" }
    }

    pub fn deflate(mut self) -> HttpContent {
        if self.len < 0 {
            return HttpContent { buf: u8_buf(1), off: 0, len: self.len, content_type: self.content_type, content_encoding: "deflate" }
        }
        mut cap = (self.len * 9) / 8 + 64
        if cap < 128 { cap = 128 }
        mut out = u8_buf(cap)
        let df_n = http_deflate_encode(self.buf, self.off, self.len, out, 0)
        return HttpContent { buf: out, off: 0, len: df_n, content_type: self.content_type, content_encoding: "deflate" }
    }
}

struct HttpForm {
    buf: u8_buf,
    pos: int,
    count: int
}

pub fn http_form() -> HttpForm {
    return HttpForm { buf: u8_buf(2048), pos: 0, count: 0 }
}

impl HttpForm {
    pub fn field(mut self, name: str, val: str) -> HttpForm {
        let kl = len(name)
        let vl = len(val)
        let worst = 2 + (kl + vl) * 3 + 8
        mut dst = http_query_ensure(self.buf, self.pos, worst)
        mut p = self.pos
        if self.count > 0 { dst[p] = 38; p += 1 }
        if kl > 0 {
            mut ks = u8_buf(kl + 2)
            let _wk = u8_write_str(ks, 0, name)
            let ek = http_url_encode_into(ks, 0, kl, dst, p)
            if ek > 0 { p += ek }
        }
        dst[p] = 61
        p += 1
        if vl > 0 {
            mut vs = u8_buf(vl + 2)
            let _wv = u8_write_str(vs, 0, val)
            let ev = http_url_encode_into(vs, 0, vl, dst, p)
            if ev > 0 { p += ev }
        }
        return HttpForm { buf: dst, pos: p, count: self.count + 1 }
    }

    pub fn field_int(mut self, name: str, val: int) -> HttpForm {
        let kl = len(name)
        let worst = 2 + kl * 3 + 32
        mut dst = http_query_ensure(self.buf, self.pos, worst)
        mut p = self.pos
        if self.count > 0 { dst[p] = 38; p += 1 }
        if kl > 0 {
            mut ks = u8_buf(kl + 2)
            let _wk = u8_write_str(ks, 0, name)
            let ek = http_url_encode_into(ks, 0, kl, dst, p)
            if ek > 0 { p += ek }
        }
        dst[p] = 61
        p += 1
        p += u8_write_int(dst, p, val)
        return HttpForm { buf: dst, pos: p, count: self.count + 1 }
    }

    pub fn build(mut self) -> HttpContent {
        return HttpContent {
            buf: self.buf,
            off: 0,
            len: self.pos,
            content_type: "application/x-www-form-urlencoded",
            content_encoding: ""
        }
    }
}

struct HttpMultipart {
    boundary: str,
    buf: u8_buf,
    pos: int,
    err: int
}

pub fn http_multipart_boundary(boundary: str) -> HttpMultipart {
    mut b = boundary
    if len(b) == 0 { b = "----RushBoundary7f3a" }
    if http_has_ctl(b) != 0 {
        return HttpMultipart { boundary: "", buf: u8_buf(1), pos: 0, err: http_err_proto() }
    }
    return HttpMultipart { boundary: b, buf: u8_buf(8192), pos: 0, err: 0 }
}

pub fn http_multipart() -> HttpMultipart {
    mut rnd = u8_buf(16)
    let _rc = io_random(rnd, 0, 16)
    mut b = u8_buf(64)
    mut p = u8_write_str(b, 0, "----RushBoundary")
    mut i = 0
    while i < 16 {
        let v = rnd[i] & 255
        let hi = v >> 4
        let lo = v & 15
        if hi < 10 { b[p] = 48 + hi } else { b[p] = 87 + hi }
        if lo < 10 { b[p + 1] = 48 + lo } else { b[p + 1] = 87 + lo }
        p += 2
        i += 1
    }
    buf_fill(rnd, 0)
    return HttpMultipart { boundary: str_from_u8(b, 0, p), buf: u8_buf(8192), pos: 0, err: 0 }
}

fn http_mp_write_file_header(
    mut dst: u8_buf,
    pos: int,
    boundary: str,
    field_name: str,
    filename: str,
    ct: str
) -> int {
    mut p = pos
    dst[p] = 45; dst[p + 1] = 45; p += 2
    p += u8_write_str(dst, p, boundary)
    p = http_write_crlf(dst, p)
    p += u8_write_str(dst, p, "Content-Disposition: form-data; name=")
    dst[p] = 34; p += 1
    if len(field_name) > 0 { p += u8_write_str(dst, p, field_name) }
    dst[p] = 34; p += 1
    p += u8_write_str(dst, p, "; filename=")
    dst[p] = 34; p += 1
    if len(filename) > 0 { p += u8_write_str(dst, p, filename) }
    dst[p] = 34; p += 1
    p = http_write_crlf(dst, p)
    p += u8_write_str(dst, p, "Content-Type: ")
    p += u8_write_str(dst, p, ct)
    p = http_write_crlf(dst, p)
    p = http_write_crlf(dst, p)
    return p
}

impl HttpMultipart {
    pub fn field(mut self, name: str, val: str) -> HttpMultipart {
        if self.err != 0 {
            return HttpMultipart { boundary: self.boundary, buf: self.buf, pos: self.pos, err: self.err }
        }
        if http_has_ctl(name) != 0 {
            return HttpMultipart { boundary: self.boundary, buf: self.buf, pos: self.pos, err: http_err_proto() }
        }
        let bl = len(self.boundary)
        let nl = len(name)
        let vl = len(val)
        mut dst = http_query_ensure(self.buf, self.pos, bl + nl + vl + 128)
        mut p = self.pos
        dst[p] = 45; dst[p + 1] = 45; p += 2
        p += u8_write_str(dst, p, self.boundary)
        p = http_write_crlf(dst, p)
        p += u8_write_str(dst, p, "Content-Disposition: form-data; name=")
        dst[p] = 34; p += 1
        if nl > 0 { p += u8_write_str(dst, p, name) }
        dst[p] = 34; p += 1
        p = http_write_crlf(dst, p)
        p = http_write_crlf(dst, p)
        if vl > 0 { p += u8_write_str(dst, p, val) }
        p = http_write_crlf(dst, p)
        return HttpMultipart { boundary: self.boundary, buf: dst, pos: p, err: self.err }
    }

    pub fn file_bytes(
        mut self,
        field_name: str,
        filename: str,
        content_type: str,
        src: u8_buf,
        off: int,
        n: int
    ) -> HttpMultipart {
        if self.err != 0 {
            return HttpMultipart { boundary: self.boundary, buf: self.buf, pos: self.pos, err: self.err }
        }
        mut bname = http_basename(filename)
        if len(bname) == 0 { bname = "file.bin" }
        mut ct = content_type
        if len(ct) == 0 { ct = http_mime_from_ext(bname) }
        if http_has_ctl(field_name) != 0 || http_has_ctl(bname) != 0 || http_has_ctl(ct) != 0 {
            return HttpMultipart { boundary: self.boundary, buf: self.buf, pos: self.pos, err: http_err_proto() }
        }
        let need = len(self.boundary) + len(field_name) + len(bname) + len(ct) + n + 192
        mut dst = http_query_ensure(self.buf, self.pos, need)
        mut p = http_mp_write_file_header(dst, self.pos, self.boundary, field_name, bname, ct)
        if n > 0 {
            buf_copy(dst, p, src, off, n)
            p += n
        }
        p = http_write_crlf(dst, p)
        return HttpMultipart { boundary: self.boundary, buf: dst, pos: p, err: self.err }
    }

    pub fn file_text(
        mut self,
        field_name: str,
        filename: str,
        content_type: str,
        text: str
    ) -> HttpMultipart {
        if self.err != 0 {
            return HttpMultipart { boundary: self.boundary, buf: self.buf, pos: self.pos, err: self.err }
        }
        let tl = len(text)
        mut cap = tl + 4
        if cap < 8 { cap = 8 }
        mut tb = u8_buf(cap)
        if tl > 0 { let _w = u8_write_str(tb, 0, text) }
        return self.file_bytes(field_name, filename, content_type, tb, 0, tl)
    }

    pub fn file(mut self, field_name: str, file_path: str) -> HttpMultipart {
        if self.err != 0 {
            return HttpMultipart { boundary: self.boundary, buf: self.buf, pos: self.pos, err: self.err }
        }
        mut ol = i64_buf(2)
        let fbuf = http_read_file_buf(file_path, ol)
        let flen = ol[0]
        if flen < 0 {
            return HttpMultipart { boundary: self.boundary, buf: u8_buf(1), pos: self.pos, err: http_err_io() }
        }
        mut bname = http_basename(file_path)
        if len(bname) == 0 { bname = "file.bin" }
        let ct = http_mime_from_ext(file_path)
        return self.file_bytes(field_name, bname, ct, fbuf, 0, flen)
    }

    pub fn build(mut self) -> HttpContent {
        let ct = "multipart/form-data; boundary=" + self.boundary
        if self.err != 0 {
            return HttpContent { buf: self.buf, off: 0, len: self.err, content_type: ct, content_encoding: "" }
        }
        let bl = len(self.boundary)
        mut dst = http_query_ensure(self.buf, self.pos, bl + 16)
        mut p = self.pos
        dst[p] = 45; dst[p + 1] = 45; p += 2
        p += u8_write_str(dst, p, self.boundary)
        dst[p] = 45; dst[p + 1] = 45; p += 2
        p = http_write_crlf(dst, p)
        return HttpContent { buf: dst, off: 0, len: p, content_type: ct, content_encoding: "" }
    }
}

// --- Incoming Multipart/Form-Data Parser (RFC 7578) ---

struct HttpMultipartParsed {
    src: u8_buf,
    count: int,
    name_off: i64_buf,
    name_len: i64_buf,
    file_off: i64_buf,
    file_len: i64_buf,
    ct_off: i64_buf,
    ct_len: i64_buf,
    body_off: i64_buf,
    body_len: i64_buf
}

pub fn http_multipart_extract_boundary(content_type: str) -> str {
    let n = len(content_type)
    if n <= 0 { return "" }
    mut buf = u8_buf(n + 8)
    let _w = u8_write_str(buf, 0, content_type)
    mut scratch = u8_buf(32)
    mut tb = i64_buf(4)
    mut cur = 0
    while cur < n {
        mut nxt = u8_find_byte(buf, cur, n, 59)
        if nxt < 0 { nxt = n }
        if http_trim_bounds(buf, cur, nxt, tb) > 0 {
            let ps = tb[0]
            let pe = tb[1]
            let eq = u8_find_byte(buf, ps, pe, 61)
            if eq > ps {
                let _kn = http_trim_bounds(buf, ps, eq, tb)
                if http_ascii_eq_ci_buf(buf, tb[0], tb[1] - tb[0], scratch, "boundary") != 0 {
                    let _vn = http_trim_bounds(buf, eq + 1, pe, tb)
                    mut vs = tb[0]
                    mut ve = tb[1]
                    if vs < ve && buf[vs] == 34 {
                        vs += 1
                        let qc = u8_find_byte(buf, vs, ve, 34)
                        if qc >= 0 { ve = qc }
                    } else {
                        mut k = vs
                        while k < ve && (buf[k] & 255) > 32 { k += 1 }
                        ve = k
                    }
                    if vs < ve { return str_from_u8(buf, vs, ve - vs) }
                }
            }
        }
        cur = nxt + 1
    }
    return ""
}

fn http_mp_parse_cd_attr(
    buf: u8_buf,
    vs: int,
    ve: int,
    mut scratch: u8_buf,
    target_key: str,
    mut out_span: i64_buf
) -> int {
    out_span[0] = 0
    out_span[1] = 0
    mut tb = i64_buf(4)
    mut cur = vs
    while cur < ve {
        mut nxt = u8_find_byte(buf, cur, ve, 59)
        if nxt < 0 { nxt = ve }
        if http_trim_bounds(buf, cur, nxt, tb) > 0 {
            let ps = tb[0]
            let pe = tb[1]
            let eq = u8_find_byte(buf, ps, pe, 61)
            if eq > ps {
                let _kn = http_trim_bounds(buf, ps, eq, tb)
                if http_ascii_eq_ci_buf(buf, tb[0], tb[1] - tb[0], scratch, target_key) != 0 {
                    let _vn = http_trim_bounds(buf, eq + 1, pe, tb)
                    mut qs = tb[0]
                    mut qe = tb[1]
                    if qs < qe && buf[qs] == 34 {
                        qs += 1
                        let qc = u8_find_byte(buf, qs, qe, 34)
                        if qc >= 0 { qe = qc }
                    }
                    out_span[0] = qs
                    out_span[1] = qe - qs
                    return 1
                }
            }
        }
        cur = nxt + 1
    }
    return 0
}

pub fn http_multipart_parse(src: u8_buf, off: int, n: int, boundary: str) -> HttpMultipartParsed {
    let cap = 64
    mut noff = i64_buf(cap); mut nlen = i64_buf(cap)
    mut foff = i64_buf(cap); mut flen = i64_buf(cap)
    mut coff = i64_buf(cap); mut clen = i64_buf(cap)
    mut boff = i64_buf(cap); mut blen = i64_buf(cap)
    mut cnt = 0
    if n <= 0 || len(boundary) == 0 || off + n > len(src) {
        return HttpMultipartParsed {
            src: u8_buf(1), count: 0,
            name_off: i64_buf(1), name_len: i64_buf(1),
            file_off: i64_buf(1), file_len: i64_buf(1),
            ct_off: i64_buf(1), ct_len: i64_buf(1),
            body_off: i64_buf(1), body_len: i64_buf(1)
        }
    }

    mut pbuf = u8_buf(n + 4)
    buf_copy(pbuf, 0, src, off, n)
    let delim = "--" + boundary
    let dlen = len(delim)
    let end = n
    mut scratch = u8_buf(64)
    mut sp = i64_buf(4)
    mut tb = i64_buf(4)

    mut pos = u8_find(pbuf, 0, end, delim)
    while pos >= 0 && cnt < cap {
        mut p = pos + dlen
        if p + 2 <= end && pbuf[p] == 45 && pbuf[p + 1] == 45 { break }
        if p + 2 <= end && pbuf[p] == 13 && pbuf[p + 1] == 10 { p += 2 }
        else { break }

        let hdr_end = http_find_crlfcrlf(pbuf, p, end)
        if hdr_end < 0 { break }
        let body_start = hdr_end + 4

        let nxt = u8_find(pbuf, body_start, end, delim)
        if nxt < 0 { break }
        mut body_end = nxt
        if body_end - 2 >= body_start && pbuf[body_end - 2] == 13 && pbuf[body_end - 1] == 10 {
            body_end -= 2
        }

        mut hp = p
        while hp < hdr_end {
            mut nl = http_find_crlf(pbuf, hp, hdr_end)
            if nl < 0 { nl = hdr_end }
            let col = u8_find_byte(pbuf, hp, nl, 58)
            if col > hp {
                let _kn = http_trim_bounds(pbuf, hp, col, tb)
                let ks = tb[0]
                let kl = tb[1] - tb[0]
                let _vn = http_trim_bounds(pbuf, col + 1, nl, tb)
                let vs = tb[0]
                let ve = tb[1]
                if http_ascii_eq_ci_buf(pbuf, ks, kl, scratch, "content-disposition") != 0 {
                    if http_mp_parse_cd_attr(pbuf, vs, ve, scratch, "name", sp) != 0 {
                        noff[cnt] = sp[0]; nlen[cnt] = sp[1]
                    }
                    if http_mp_parse_cd_attr(pbuf, vs, ve, scratch, "filename", sp) != 0 {
                        foff[cnt] = sp[0]; flen[cnt] = sp[1]
                    }
                } else if http_ascii_eq_ci_buf(pbuf, ks, kl, scratch, "content-type") != 0 {
                    coff[cnt] = vs; clen[cnt] = ve - vs
                }
            }
            hp = nl + 2
        }
        boff[cnt] = body_start
        blen[cnt] = body_end - body_start
        cnt += 1
        pos = nxt
    }

    return HttpMultipartParsed {
        src: pbuf, count: cnt,
        name_off: noff, name_len: nlen,
        file_off: foff, file_len: flen,
        ct_off: coff, ct_len: clen,
        body_off: boff, body_len: blen
    }
}

impl HttpMultipartParsed {
    pub fn count(self) -> int { return self.count }
    pub fn name(self, idx: int) -> str {
        if idx < 0 || idx >= self.count || self.name_len[idx] <= 0 { return "" }
        return str_from_u8(self.src, self.name_off[idx], self.name_len[idx])
    }
    pub fn filename(self, idx: int) -> str {
        if idx < 0 || idx >= self.count || self.file_len[idx] <= 0 { return "" }
        return str_from_u8(self.src, self.file_off[idx], self.file_len[idx])
    }
    pub fn content_type(self, idx: int) -> str {
        if idx < 0 || idx >= self.count || self.ct_len[idx] <= 0 { return "" }
        return str_from_u8(self.src, self.ct_off[idx], self.ct_len[idx])
    }
    pub fn body_off(self, idx: int) -> int {
        if idx < 0 || idx >= self.count { return 0 }
        return self.body_off[idx]
    }
    pub fn body_len(self, idx: int) -> int {
        if idx < 0 || idx >= self.count { return 0 }
        return self.body_len[idx]
    }
    pub fn body(self, idx: int) -> str {
        if idx < 0 || idx >= self.count || self.body_len[idx] <= 0 { return "" }
        return str_from_u8(self.src, self.body_off[idx], self.body_len[idx])
    }
}

// --- HTTP/1.1 Streaming Chunked Upload & Response Copy Helpers ---


fn http_write_hex_int(mut dst: u8_buf, off: int, val: int) -> int {
    if val <= 0 {
        dst[off] = 48
        return 1
    }
    mut n = val
    mut k = 0
    while n > 0 {
        n = n >> 4
        k += 1
    }
    n = val
    mut i = k - 1
    while i >= 0 {
        let d = n & 15
        if d < 10 { dst[off + i] = 48 + d } else { dst[off + i] = 87 + d }
        n = n >> 4
        i -= 1
    }
    return k
}

fn http_wire_write_chunk(
    fd: int,
    tls: int,
    src: u8_buf,
    n: int,
    mut cbuf: u8_buf,
    mut ex: HttpExchange,
    mut ct: CancelToken,
    cts: HttpCts
) -> int {
    if n <= 0 { return 0 }
    if n + 32 > len(cbuf) { return http_err_cap() }
    mut hp = http_write_hex_int(cbuf, 0, n)
    hp = http_write_crlf(cbuf, hp)
    buf_copy(cbuf, hp, src, 0, n)
    hp += n
    hp = http_write_crlf(cbuf, hp)
    return http_wire_write_span_ct(fd, tls, cbuf, hp, ex, ct, cts)
}

fn http_h1_upload_stream(
    c: HttpClient,
    mut ex: HttpExchange,
    cts: HttpCts,
    spec: HttpUploadStreamSpec
) -> int {
    if http_has_ctl(spec.path) != 0 || http_has_ctl(spec.ct) != 0 || http_has_ctl(c.cfg.host) != 0 {
        return http_err_proto()
    }
    let f_fd = io_open(spec.file_path, 0)
    if f_fd < 0 { return http_err_io() }

    mut ct = cancel_token(0)
    let t_start = clock_ns()
    let total_deadline = t_start + c.cfg.total_timeout_ms * 1000000
    mut lease_out = ex.lease_tmp
    mut rel_out = ex.rel_tmp
    mut lease_rc = -1
    while 1 {
        let lnow = clock_ns()
        if lnow >= total_deadline { io_close(f_fd); return http_err_timeout() }
        lease_rc = c.factory.pool.lock(st => http_pool_lease_step_locked(st, c, lnow, 1, lease_out))
        if lease_rc == 2 {
            http_close_conn(ex.lease_tmp[0], ex.lease_tmp[1])
        } else if lease_rc == -1 {
            io_sleep(1)
        } else {
            break
        }
    }
    if lease_rc == -2 { io_close(f_fd); return http_err_circuit_open() }

    mut fd = ex.lease_tmp[0]
    mut tls = ex.lease_tmp[1]
    let created_ns = ex.lease_tmp[2]
    mut err = 0
    if fd < 0 {
        let cmo = http_rem_timeout_ms(total_deadline, c.cfg.connect_timeout_ms)
        if cmo <= 0 { err = http_err_timeout() }
        else {
            fd = http_dial_origin_or_proxy(c, cmo)
            if fd < 0 { err = http_err_dial() }
            else if c.cfg.is_tls != 0 {
                if c.factory.tls_ctx <= 0 { err = http_err_tls() }
                else {
                    tls = io_tls_start(c.factory.tls_ctx, fd, c.cfg.host)
                    if tls <= 0 || io_tls_net(tls, 0, ex.req_buf, 0, 0, cmo) != 1 { err = http_err_tls() }
                    else if http_verify_tls_pin(tls, c.factory.pin_sha256) == 0 { err = http_err_tls() }
                }
            }
        }
    }

    if err == 0 {
        let mstr = http_method_str(spec.method)
        let sp_len = len(spec.path)
        let ch_len = len(c.cfg.host)
        let custom_len = ex.meta[5]
        let sct_len = len(spec.ct)
        let est = len(mstr) + sp_len + ch_len + custom_len + sct_len + 160
        if est > ex.req_cap {
            err = http_err_cap()
        } else {
            mut p = u8_write_str(ex.req_buf, 0, mstr)
            if sp_len == 0 { ex.req_buf[p] = 47; p += 1 }
            else { p += u8_write_str(ex.req_buf, p, spec.path) }
            p += u8_write_str(ex.req_buf, p, " HTTP/1.1")
            p = http_write_crlf(ex.req_buf, p)
            p += u8_write_str(ex.req_buf, p, "Host: ")
            p += u8_write_str(ex.req_buf, p, c.cfg.host)
            if (c.cfg.is_tls == 0 && c.cfg.port != 80) || (c.cfg.is_tls != 0 && c.cfg.port != 443) {
                ex.req_buf[p] = 58
                p += 1 + u8_write_int(ex.req_buf, p + 1, c.cfg.port)
            }
            p = http_write_crlf(ex.req_buf, p)
            p += u8_write_str(ex.req_buf, p, "Connection: keep-alive")
            p = http_write_crlf(ex.req_buf, p)
            if custom_len > 0 {
                buf_copy(ex.req_buf, p, ex.custom_hdrs, 0, custom_len)
                p += custom_len
            }
            if sct_len > 0 {
                p += u8_write_str(ex.req_buf, p, "Content-Type: ")
                p += u8_write_str(ex.req_buf, p, spec.ct)
                p = http_write_crlf(ex.req_buf, p)
            }
            p += u8_write_str(ex.req_buf, p, "Transfer-Encoding: chunked")
            p = http_write_crlf(ex.req_buf, p)
            p = http_write_crlf(ex.req_buf, p)

            ex.meta[20] = total_deadline
            let wh = http_wire_write_ex_ct(fd, tls, ex, p, ct, cts)
            if wh < 0 { err = wh }
        }

        mut cbuf = u8_buf(16448)
        if err == 0 && spec.pre_len > 0 {
            let wp = http_wire_write_chunk(fd, tls, spec.pre, spec.pre_len, cbuf, ex, ct, cts)
            if wp < 0 { err = wp }
        }

        if err == 0 {
            mut rbuf = u8_buf(16384)
            while 1 {
                let nr = io_read(f_fd, rbuf, 0, 16384)
                if nr < 0 { err = http_err_io(); break }
                if nr == 0 { break }
                let wc = http_wire_write_chunk(fd, tls, rbuf, nr, cbuf, ex, ct, cts)
                if wc < 0 { err = wc; break }
            }
        }

        if err == 0 && spec.post_len > 0 {
            let wp2 = http_wire_write_chunk(fd, tls, spec.post, spec.post_len, cbuf, ex, ct, cts)
            if wp2 < 0 { err = wp2 }
        }

        if err == 0 {
            cbuf[0] = 48
            let f1 = http_write_crlf(cbuf, 1)
            let f2 = http_write_crlf(cbuf, f1)
            let wf = http_wire_write_span_ct(fd, tls, cbuf, f2, ex, ct, cts)
            if wf < 0 { err = wf }
        }

        if err == 0 {
            ex.meta[21] = 0
            err = http_execute_attempt_ct(c, fd, tls, spec.method, 0, ex, ct, cts)
        }
    }
    io_close(f_fd)

    mut keep_i = 0
    if err == 0 && ex.exec_tmp[0] != 0 { keep_i = 1 }
    rel_out[0] = fd
    rel_out[1] = tls
    rel_out[2] = created_ns
    rel_out[3] = clock_ns()
    rel_out[4] = keep_i
    rel_out[5] = 0
    c.factory.pool.lock(st => http_pool_release_locked(st, c, rel_out))
    if rel_out[0] >= 0 || rel_out[1] > 0 {
        http_close_conn(rel_out[0], rel_out[1])
    }
    ex.meta[1] = err
    return err
}

fn http_hop_copy_resp(mut dst: HttpExchange, src: HttpExchange) -> int {
    let boff = src.meta[2]
    let blen = src.meta[3]
    let total = boff + blen
    if total > dst.resp_cap {
        dst.resp_buf = u8_buf(total + 1024)
        dst.resp_cap = total + 1024
    }
    if total > 0 { buf_copy(dst.resp_buf, 0, src.resp_buf, 0, total) }
    mut hc = src.meta[4]
    if hc > dst.max_hdrs { hc = dst.max_hdrs }
    mut i = 0
    while i < hc {
        dst.hdr_noff[i] = src.hdr_noff[i]
        dst.hdr_nlen[i] = src.hdr_nlen[i]
        dst.hdr_voff[i] = src.hdr_voff[i]
        dst.hdr_vlen[i] = src.hdr_vlen[i]
        i += 1
    }
    i = 0
    while i <= 14 {
        dst.meta[i] = src.meta[i]
        i += 1
    }
    dst.meta[4] = hc
    return 0
}

