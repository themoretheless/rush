// --- Native + Pure-Rush Gzip / Deflate / Zstd Transparent Decompression ---

struct HttpDecompressState {
    buf: u8_buf,
    tmp: u8_buf
}

struct HttpDecompressHandler {
    max_decompressed_bytes: int,
    accept_val: str,
    st: Mutex<HttpDecompressState>
}

pub fn http_decompress_handler_max(max_bytes: int) -> HttpDecompressHandler {
    mut m = max_bytes
    if m <= 0 { m = 4194304 }
    return HttpDecompressHandler {
        max_decompressed_bytes: m,
        accept_val: "gzip, deflate",
        st: mutex(HttpDecompressState {
            buf: u8_buf(65536),
            tmp: u8_buf(64)
        })
    }
}

pub fn http_decompress_handler() -> HttpDecompressHandler {
    return http_decompress_handler_max(4194304)
}

fn http_decompress_resp_locked(mut st: HttpDecompressState, mut ctx: HttpContext, max_bytes: int) -> int {
    let idx = http_resp_header_find(ctx.ex, "content-encoding")
    if idx < 0 { return 0 }
    let voff = ctx.ex.hdr_voff[idx]
    let vlen = ctx.ex.hdr_vlen[idx]
    if vlen <= 0 { return 0 }
    let blen = ctx.body_len()
    if blen <= 0 { return 0 }
    let boff = ctx.body_off()
    mut max_fit = ctx.ex.resp_cap - boff
    if max_bytes < max_fit { max_fit = max_bytes }
    if max_fit <= 0 {
        let _e = ctx.set_err(http_err_decompress())
        return -1
    }

    // Collect comma-separated coding tokens (RFC 9110 §8.4: decode rightmost -> leftmost)
    mut ks = i64_buf(8)
    mut tok_cnt = 0
    mut tb = i64_buf(4)
    mut p = voff
    let vend = voff + vlen
    while p < vend {
        mut com = u8_find_byte(ctx.ex.resp_buf, p, vend, 44)
        if com < 0 { com = vend }
        let cl = http_trim_bounds(ctx.ex.resp_buf, p, com, tb)
        if cl > 0 {
            let cs = tb[0]
            mut k = -1
            if http_ascii_eq_ci_buf(ctx.ex.resp_buf, cs, cl, st.tmp, "gzip") != 0 ||
               http_ascii_eq_ci_buf(ctx.ex.resp_buf, cs, cl, st.tmp, "x-gzip") != 0 {
                k = 1
            } else if http_ascii_eq_ci_buf(ctx.ex.resp_buf, cs, cl, st.tmp, "deflate") != 0 {
                k = 2
            } else if http_ascii_eq_ci_buf(ctx.ex.resp_buf, cs, cl, st.tmp, "zstd") != 0 {
                k = 3
            } else if http_ascii_eq_ci_buf(ctx.ex.resp_buf, cs, cl, st.tmp, "identity") != 0 {
                k = 0
            }
            if k < 0 { return 0 }
            if k > 0 {
                if tok_cnt >= 8 {
                    let _e = ctx.set_err(http_err_decompress())
                    ctx.ex.meta[3] = 0
                    return -1
                }
                ks[tok_cnt] = k
                tok_cnt += 1
            }
        }
        p = com + 1
    }
    if tok_cnt == 0 { return 0 }

    if len(st.buf) < max_fit {
        st.buf = u8_buf(max_fit)
    }

    mut cur_src = ctx.ex.resp_buf
    mut cur_off = boff
    mut cur_len = blen
    mut cur_dec = 0
    mut ti = tok_cnt - 1
    while ti >= 0 {
        let k = ks[ti]
        mut dst = st.buf
        if ti < tok_cnt - 1 {
            dst = u8_buf(max_fit)
        }
        if k == 1 {
            cur_dec = http_gzip_decode(cur_src, cur_off, cur_len, dst, max_fit)
        } else if k == 2 {
            cur_dec = http_deflate_decode(cur_src, cur_off, cur_len, dst, max_fit)
        } else {
            let est = io_zstd(21, cur_src, cur_off, cur_len, dst)
            if est < 0 || est > max_fit {
                let _e = ctx.set_err(http_err_decompress())
                ctx.ex.meta[3] = 0
                return -1
            }
            cur_dec = io_zstd(1, cur_src, cur_off, cur_len, dst)
        }
        if cur_dec < 0 || cur_dec > max_fit {
            let _e = ctx.set_err(http_err_decompress())
            ctx.ex.meta[3] = 0
            return -1
        }
        if ti > 0 {
            cur_src = dst
            cur_off = 0
            cur_len = cur_dec
        } else if ti < tok_cnt - 1 {
            buf_copy(st.buf, 0, dst, 0, cur_dec)
        }
        ti -= 1
    }

    if ctx.replace_body_bytes(st.buf, 0, cur_dec) != 0 {
        let _e = ctx.set_err(http_err_decompress())
        ctx.ex.meta[3] = 0
        return -1
    }
    return 0
}

impl HttpHandler for HttpDecompressHandler {
    fn on_request(mut self, mut ctx: HttpContext) -> int {
        if ctx.meta[20] == 0 {
            let _h = ctx.set_header("Accept-Encoding", self.accept_val)
        }
        return 0
    }

    fn on_response(mut self, mut ctx: HttpContext) -> int {
        if ctx.err() != 0 || ctx.is_short_circuit() != 0 { return 0 }
        let mb = self.max_decompressed_bytes
        let _rc = self.st.lock(st => http_decompress_resp_locked(st, ctx, mb))
        return 0
    }
}

