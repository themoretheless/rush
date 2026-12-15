struct H3Response { status: int, body: str, err: int }

fn h3_varint_len(v: int) -> int {
  if v < 64 { return 1 }
  if v < 16384 { return 2 }
  if v < 1073741824 { return 4 }
  return 8
}

fn h3_write_varint(mut buf: u8_buf, off: int, v: int) -> int {
  if v < 64 {
    buf[off] = v & 63
    return off + 1
  }
  if v < 16384 {
    buf[off] = ((v >> 8) & 63) + 64
    buf[off + 1] = v & 255
    return off + 2
  }
  if v < 1073741824 {
    buf[off] = ((v >> 24) & 63) + 128
    buf[off + 1] = (v >> 16) & 255
    buf[off + 2] = (v >> 8) & 255
    buf[off + 3] = v & 255
    return off + 4
  }
  buf[off] = ((v >> 56) & 63) + 192
  buf[off + 1] = (v >> 48) & 255
  buf[off + 2] = (v >> 40) & 255
  buf[off + 3] = (v >> 32) & 255
  buf[off + 4] = (v >> 24) & 255
  buf[off + 5] = (v >> 16) & 255
  buf[off + 6] = (v >> 8) & 255
  buf[off + 7] = v & 255
  return off + 8
}

fn h3_read_varint(buf: u8_buf, off: int, end: int, mut out: i64_buf) -> int {
  if off >= end { return -1 }
  let first = buf[off]
  let tag = (first >> 6) & 3
  let nbytes = 1 << tag
  if off + nbytes > end { return -1 }
  mut v = first & 63
  for i in irange(1, nbytes) {
    v = (v << 8) + buf[off + i]
  }
  out[0] = v
  return off + nbytes
}

fn qpack_encode_get(mut buf: u8_buf, off: int, host: str, path: str) -> int {
  mut p = off
  buf[p] = 0                  // Required Insert Count = 0
  buf[p + 1] = 0              // Delta Base = 0
  p += 2
  buf[p] = 209                // 0xC0 | 17: indexed static :method GET
  p += 1
  buf[p] = 215                // 0xC0 | 23: indexed static :scheme https
  p += 1
  buf[p] = 81                 // 0x50 | 1: literal with static name ref :path (idx 1)
  p += 1
  let plen = len(path)
  buf[p] = plen & 127
  p += 1
  p += u8_write_str(buf, p, path)
  buf[p] = 80                 // 0x50 | 0: literal with static name ref :authority (idx 0)
  p += 1
  let hlen = len(host)
  buf[p] = hlen & 127
  p += 1
  p += u8_write_str(buf, p, host)
  return p - off
}

fn qpack_static_status(idx: int) -> int {
  if idx == 24 { return 103 }
  if idx == 25 { return 200 }
  if idx == 26 { return 304 }
  if idx == 27 { return 404 }
  if idx == 28 { return 503 }
  if idx == 63 { return 100 }
  if idx == 64 { return 204 }
  if idx == 65 { return 206 }
  if idx == 66 { return 302 }
  if idx == 67 { return 400 }
  if idx == 68 { return 403 }
  if idx == 69 { return 421 }
  if idx == 70 { return 425 }
  if idx == 71 { return 500 }
  return 0
}

fn qpack_decode_status(buf: u8_buf, off: int, end: int) -> int {
  if off + 2 > end { return -1 }
  mut p = off + 2             // skip Required Insert Count & Delta Base
  mut found = 0
  while p < end {
    let b = buf[p]
    if (b & 128) != 0 {
      if (b & 64) == 0 { return -1 }
      mut idx = b & 63
      p += 1
      if idx == 63 {
        mut m = 0
        while p < end {
          let cb = buf[p]
          p += 1
          idx += (cb & 127) << m
          if (cb & 128) == 0 { break }
          m += 7
        }
      }
      let st = qpack_static_status(idx)
      if st > 0 { found = st }
    } else if (b & 192) == 64 {
      let nidx = b & 15
      p += 1
      if nidx == 15 {
        while p < end && (buf[p] & 128) != 0 { p += 1 }
        p += 1
      }
      if p >= end { return -1 }
      let vlen = buf[p] & 127
      p += 1
      if p + vlen > end { return -1 }
      if nidx == 0 && vlen == 3 {
        let d0 = buf[p] - 48
        let d1 = buf[p + 1] - 48
        let d2 = buf[p + 2] - 48
        if d0 >= 0 && d0 <= 9 && d1 >= 0 && d1 <= 9 && d2 >= 0 && d2 <= 9 {
          found = d0 * 100 + d1 * 10 + d2
        }
      }
      p += vlen
    } else {
      return found
    }
  }
  return found
}

fn h3_open_control_stream(qconn: int, timeout_ms: int) -> int {
  let cs = io_quic_stream(qconn, 1)
  if cs < 0 { return cs }
  mut buf = u8_buf(8)
  buf[0] = 0                  // HTTP/3 Control Stream type 0x00
  buf[1] = 4                  // SETTINGS frame type 0x04
  buf[2] = 0                  // length 0
  let wn = io_quic_write(cs, buf, 0, 3, 0, timeout_ms)
  if wn != 3 { io_quic_close(cs); return -32 }
  return cs
}

fn h3_get(qconn: int, host: str, path: str, timeout_ms: int) -> H3Response {
  let strm = io_quic_stream(qconn, 0)
  if strm < 0 { return H3Response { status: 0, body: "", err: strm } }

  mut hdrs = u8_buf(512)
  let qlen = qpack_encode_get(hdrs, 0, host, path)
  mut req = u8_buf(1024)
  mut p = h3_write_varint(req, 0, 1)      // HEADERS frame type 0x01
  p = h3_write_varint(req, p, qlen)
  for i in irange(0, qlen) { req[p + i] = hdrs[i] }
  let total_req = p + qlen

  let wn = io_quic_write(strm, req, 0, total_req, 1, timeout_ms)
  if wn < 0 {
    io_quic_close(strm)
    return H3Response { status: 0, body: "", err: wn }
  }

  let cap = 16384
  mut raw = u8_buf(cap)
  mut total = 0
  while total < cap {
    let n = io_quic_read(strm, raw, total, cap - total, timeout_ms)
    if n < 0 {
      io_quic_close(strm)
      return H3Response { status: 0, body: "", err: n }
    }
    if n == 0 { break }
    total += n
  }
  io_quic_close(strm)

  mut tmp = i64_buf(1)
  mut rp = 0
  mut status = 0
  mut body_buf = u8_buf(cap)
  mut body_len = 0
  while rp < total {
    rp = h3_read_varint(raw, rp, total, tmp)
    if rp < 0 { return H3Response { status: 0, body: "", err: -71 } }
    let ftype = tmp[0]
    rp = h3_read_varint(raw, rp, total, tmp)
    if rp < 0 { return H3Response { status: 0, body: "", err: -71 } }
    let flen = tmp[0]
    if rp + flen > total { return H3Response { status: 0, body: "", err: -71 } }
    if ftype == 1 {
      let s = qpack_decode_status(raw, rp, rp + flen)
      if s > 0 { status = s }
    } else if ftype == 0 {
      for k in irange(0, flen) { body_buf[body_len + k] = raw[rp + k] }
      body_len += flen
    }
    rp += flen
  }

  mut body = ""
  if body_len > 0 { body = io_string(body_buf, 0, body_len) }
  return H3Response { status: status, body: body, err: 0 }
}

fn h3_get_val(qconn: int, idx: int, timeout_ms: int) -> int {
  mut pb = u8_buf(32)
  pb[0] = 47                  // '/'
  let plen = 1 + u8_write_int(pb, 1, idx)
  let path = io_string(pb, 0, plen)
  let r = h3_get(qconn, "localhost", path, timeout_ms)
  if r.err != 0 || r.status != 200 { return -100000 }
  return int(io_parse(r.body))
}

fn h3_batch(qconn: int, start: int, count: int) -> int {
  if count <= 1 { return h3_get_val(qconn, start, 3000) }
  let mid = count / 2
  let a = spawn h3_batch(qconn, start, mid)
  let b = spawn h3_batch(qconn, start + mid, count - mid)
  return a + b
}

fn h3_srv_worker(strm: int, ch) -> int {
  mut req = u8_buf(4096)
  let n = io_quic_read(strm, req, 0, 4096, 3000)
  if n <= 0 { io_quic_close(strm); send(ch, 0); return 0 }
  if req[0] == 0 {
    // Control uni-stream: 0x00 followed by SETTINGS frame
    io_quic_close(strm)
    send(ch, 0)
    return 0
  }
  mut total = n
  while total < 4096 {
    let m = io_quic_read(strm, req, total, 4096 - total, 3000)
    if m <= 0 { break }
    total += m
  }
  mut tmp = i64_buf(1)
  mut rp = h3_read_varint(req, 0, total, tmp)
  if rp < 0 || tmp[0] != 1 { io_quic_close(strm); send(ch, -100); return -71 }
  rp = h3_read_varint(req, rp, total, tmp)
  if rp < 0 { io_quic_close(strm); send(ch, -100); return -71 }
  let qlen = tmp[0]
  mut path_val = 0
  for i in irange(rp, rp + qlen) {
    if req[i] == 47 {
      mut j = i + 1
      mut v = 0
      while j < rp + qlen && req[j] >= 48 && req[j] <= 57 {
        v = v * 10 + (req[j] - 48)
        j += 1
      }
      if j > i + 1 { path_val = v; break }
    }
  }

  io_sleep(40)

  mut bbuf = u8_buf(32)
  let blen = u8_write_int(bbuf, 0, path_val)
  mut resp = u8_buf(64)
  resp[0] = 1
  resp[1] = 3
  resp[2] = 0
  resp[3] = 0
  resp[4] = 217               // QPACK static :status 200
  resp[5] = 0
  resp[6] = blen & 127
  for k in irange(0, blen) { resp[7 + k] = bbuf[k] }

  let wn = io_quic_write(strm, resp, 0, 7 + blen, 1, 3000)
  io_quic_close(strm)
  if wn < 0 { send(ch, -100); return wn }
  send(ch, 1)
  return 1
}

fn h3_srv_accept_streams(conn: int, count: int) -> int {
  let ch = chan(32)
  for i in irange(0, count + 1) {
    let s = io_quic_accept_stream(conn, 3000)
    if s < 0 { return s }
    spawn h3_srv_worker(s, ch)
  }
  mut ok = 0
  for i in irange(0, count + 1) {
    ok += recv(ch)
  }
  return ok
}

if io_argc() >= 2 {
  let cert = io_arg(0)
  let key = io_arg(1)
  let sctx = io_quic_ctx(0, cert, key, "h3")
  let cctx = io_quic_ctx(2, "", "", "h3")
  let lis = io_quic_listen(sctx, "127.0.0.1", 0)
  let port = io_quic_port(lis)

  let qsrv_t = spawn { io_quic_accept(lis, 3000) }
  let qcli_t = spawn { io_quic_dial(cctx, "127.0.0.1", port, 3000) }
  let qsrv = await qsrv_t
  let qcli = await qcli_t
  let ctrl = h3_open_control_stream(qcli, 3000)

  let st = spawn h3_srv_accept_streams(qsrv, 8)
  let bt = spawn h3_batch(qcli, 1, 8)
  let s_res = await st
  let b_sum = await bt

  io_quic_close(ctrl)
  io_quic_close(qcli)
  io_quic_close(qsrv)
  io_quic_close(lis)
  io_quic_close(cctx)
  io_quic_close(sctx)
  if s_res == 8 && b_sum == 36 { 1337 } else { -1 }
} else {
  0
}
