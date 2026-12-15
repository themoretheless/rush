struct H2Response { status: int, body: str, err: int }

fn h2_read_exact(tls: int, mut buf: u8_buf, off: int, want: int, timeout_ms: int) -> int {
  mut got = 0
  while got < want {
    let n = io_tls_net(tls, 1, buf, off + got, want - got, timeout_ms)
    if n <= 0 {
      if n == 0 { return -32 }
      return n
    }
    got += n
  }
  return got
}

fn h2_write_frame_hdr(mut buf: u8_buf, off: int, len: int, ftype: int, flags: int, sid: int) -> int {
  buf[off] = (len >> 16) & 255
  buf[off + 1] = (len >> 8) & 255
  buf[off + 2] = len & 255
  buf[off + 3] = ftype & 255
  buf[off + 4] = flags & 255
  buf[off + 5] = (sid >> 24) & 127
  buf[off + 6] = (sid >> 16) & 255
  buf[off + 7] = (sid >> 8) & 255
  buf[off + 8] = sid & 255
  return off + 9
}

fn h2_write_preface(mut buf: u8_buf) -> int {
  // PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n (24 bytes)
  mut p = u8_write_str(buf, 0, "PRI * HTTP/2.0")
  buf[p] = 13
  buf[p + 1] = 10
  buf[p + 2] = 13
  buf[p + 3] = 10
  p += 4
  p += u8_write_str(buf, p, "SM")
  buf[p] = 13
  buf[p + 1] = 10
  buf[p + 2] = 13
  buf[p + 3] = 10
  return p + 4
}

fn hpack_write_int(mut buf: u8_buf, off: int, prefix_bits: int, prefix_tag: int, val: int) -> int {
  let maxp = (1 << prefix_bits) - 1
  if val < maxp {
    buf[off] = prefix_tag + val
    return off + 1
  }
  buf[off] = prefix_tag + maxp
  mut p = off + 1
  mut v = val - maxp
  while v >= 128 {
    buf[p] = (v & 127) + 128
    v = v >> 7
    p += 1
  }
  buf[p] = v
  return p + 1
}

fn hpack_write_str(mut buf: u8_buf, off: int, s: str) -> int {
  let sl = len(s)
  mut p = hpack_write_int(buf, off, 7, 0, sl)
  p += u8_write_str(buf, p, s)
  return p
}

fn hpack_encode_get(mut buf: u8_buf, off: int, host: str, path: str) -> int {
  mut p = off
  buf[p] = 130                // indexed :method GET (static 2)
  p += 1
  buf[p] = 135                // indexed :scheme https (static 7)
  p += 1
  buf[p] = 4                  // literal without indexing, name static 4 (:path)
  p = hpack_write_str(buf, p + 1, path)
  buf[p] = 1                  // literal without indexing, name static 1 (:authority)
  p = hpack_write_str(buf, p + 1, host)
  return p - off
}

fn hpack_read_int(buf: u8_buf, off: int, end: int, prefix_bits: int, mut out: i64_buf) -> int {
  if off >= end { return -1 }
  let maxp = (1 << prefix_bits) - 1
  mut v = buf[off] & maxp
  mut p = off + 1
  if v < maxp {
    out[0] = v
    return p
  }
  mut m = 0
  while p < end {
    let b = buf[p]
    p += 1
    v += (b & 127) << m
    if (b & 128) == 0 {
      out[0] = v
      return p
    }
    m += 7
  }
  return -1
}

fn parse_3digits(buf: u8_buf, off: int) -> int {
  let d0 = buf[off] - 48
  let d1 = buf[off + 1] - 48
  let d2 = buf[off + 2] - 48
  if d0 < 0 || d0 > 9 || d1 < 0 || d1 > 9 || d2 < 0 || d2 > 9 { return -1 }
  return d0 * 100 + d1 * 10 + d2
}

fn hpack_static_status(idx: int) -> int {
  if idx == 8 { return 200 }
  if idx == 9 { return 204 }
  if idx == 10 { return 206 }
  if idx == 11 { return 304 }
  if idx == 12 { return 400 }
  if idx == 13 { return 404 }
  if idx == 14 { return 500 }
  return 0
}

fn hpack_decode_status(buf: u8_buf, off: int, end: int) -> int {
  mut p = off
  mut tmp = i64_buf(1)
  mut found = 0
  while p < end {
    let b = buf[p]
    if (b & 128) != 0 {
      p = hpack_read_int(buf, p, end, 7, tmp)
      if p < 0 { return -1 }
      let st = hpack_static_status(tmp[0])
      if st > 0 { found = st }
    } else if (b & 224) == 32 {
      p = hpack_read_int(buf, p, end, 5, tmp)
      if p < 0 { return -1 }
    } else {
      mut pb = 4
      if (b & 64) != 0 { pb = 6 }
      p = hpack_read_int(buf, p, end, pb, tmp)
      if p < 0 { return -1 }
      let name_idx = tmp[0]
      mut is_status = (name_idx >= 8 && name_idx <= 14)
      if name_idx == 0 {
        p = hpack_read_int(buf, p, end, 7, tmp)
        if p < 0 || p + tmp[0] > end { return -1 }
        if tmp[0] == 7 && u8_eq(buf, p, 7, ":status") { is_status = 1 }
        p += tmp[0]
      }
      if p >= end { return -1 }
      let huff = (buf[p] & 128) != 0
      p = hpack_read_int(buf, p, end, 7, tmp)
      if p < 0 || p + tmp[0] > end { return -1 }
      if is_status && !huff && tmp[0] == 3 {
        let s = parse_3digits(buf, p)
        if s > 0 { found = s }
      }
      p += tmp[0]
    }
  }
  return found
}

fn h2_send_ack(tls: int, ftype: int, mut payload: u8_buf, plen: int, timeout_ms: int) -> int {
  mut hdr = u8_buf(9)
  h2_write_frame_hdr(hdr, 0, plen, ftype, 1, 0)
  let r = io_tls_net(tls, 2, hdr, 0, 9, timeout_ms)
  if r < 0 { return r }
  if plen > 0 { return io_tls_net(tls, 2, payload, 0, plen, timeout_ms) }
  return 0
}

fn h2_send_win_upd(tls: int, sid: int, inc: int, timeout_ms: int) -> int {
  mut pkt = u8_buf(13)
  h2_write_frame_hdr(pkt, 0, 4, 8, 0, sid)
  pkt[9] = (inc >> 24) & 127
  pkt[10] = (inc >> 16) & 255
  pkt[11] = (inc >> 8) & 255
  pkt[12] = inc & 255
  return io_tls_net(tls, 2, pkt, 0, 13, timeout_ms)
}

fn h2_batch_sum(host: str, port: int, count: int, mode: int, ca: str, timeout_ms: int) -> int {
  let fd = io_net_dial(host, port, timeout_ms)
  if fd < 0 { return fd }
  let ctx = io_tls_make(mode, ca, "")
  if ctx < 0 { io_close(fd); return ctx }
  let tls = io_tls_start(ctx, fd, host)
  if tls < 0 { io_tls_free(ctx); io_close(fd); return tls }
  if io_tls_alpn(tls, "h2") != 0 {
    io_tls_free(tls); io_tls_free(ctx); io_close(fd); return -71
  }
  mut dummy = u8_buf(8)
  let hs = io_tls_net(tls, 0, dummy, 0, 0, timeout_ms)
  if hs != 1 {
    io_tls_free(tls); io_tls_free(ctx); io_close(fd); return -71
  }
  if str_hash(io_tls_proto(tls)) != str_hash("h2") {
    io_tls_free(tls); io_tls_free(ctx); io_close(fd); return -71
  }

  mut wbuf = u8_buf(4096)
  mut wp = h2_write_preface(wbuf)
  wp = h2_write_frame_hdr(wbuf, wp, 0, 4, 0, 0) // client SETTINGS (empty)
  if io_tls_net(tls, 2, wbuf, 0, wp, timeout_ms) < 0 {
    io_tls_free(tls); io_tls_free(ctx); io_close(fd); return -32
  }

  // Open `count` multiplexed streams on this single HTTP/2 connection
  mut pb = u8_buf(32)
  for i in irange(0, count) {
    let sid = i * 2 + 1
    pb[0] = 47                            // '/'
    let plen = 1 + u8_write_int(pb, 1, i + 1)
    let path = io_string(pb, 0, plen)
    let hlen = hpack_encode_get(wbuf, 9, host, path)
    h2_write_frame_hdr(wbuf, 0, hlen, 1, 5, sid) // HEADERS | END_STREAM | END_HEADERS
    if io_tls_net(tls, 2, wbuf, 0, 9 + hlen, timeout_ms) < 0 {
      io_tls_free(tls); io_tls_free(ctx); io_close(fd); return -32
    }
  }

  mut statuses = i64_buf(64)
  mut dlens = i64_buf(64)
  mut swin = i64_buf(64)
  mut conn_win = 0
  let slot_cap = 1024
  mut bodies = u8_buf(64 * 1024)
  mut rhdr = u8_buf(9)
  mut fbuf = u8_buf(16384)
  mut done_cnt = 0
  mut total_sum = 0

  while done_cnt < count {
    let rn = h2_read_exact(tls, rhdr, 0, 9, timeout_ms)
    if rn != 9 { io_tls_free(tls); io_tls_free(ctx); io_close(fd); return rn }
    let flen = (rhdr[0] << 16) + (rhdr[1] << 8) + rhdr[2]
    let ftype = rhdr[3]
    let flags = rhdr[4]
    let sid = ((rhdr[5] & 127) << 24) + (rhdr[6] << 16) + (rhdr[7] << 8) + rhdr[8]
    if flen > 16384 { io_tls_free(tls); io_tls_free(ctx); io_close(fd); return -71 }
    if flen > 0 {
      let pn = h2_read_exact(tls, fbuf, 0, flen, timeout_ms)
      if pn != flen { io_tls_free(tls); io_tls_free(ctx); io_close(fd); return pn }
    }

    if ftype == 4 {
      if (flags & 1) == 0 {
        if h2_send_ack(tls, 4, fbuf, 0, timeout_ms) < 0 {
          io_tls_free(tls); io_tls_free(ctx); io_close(fd); return -32
        }
      }
    } else if ftype == 6 {
      if (flags & 1) == 0 && flen == 8 {
        if h2_send_ack(tls, 6, fbuf, 8, timeout_ms) < 0 {
          io_tls_free(tls); io_tls_free(ctx); io_close(fd); return -32
        }
      }
    } else if ftype == 1 && sid > 0 {
      let idx = (sid - 1) >> 1
      mut off = 0
      mut end = flen
      if (flags & 8) != 0 {
        let pad = fbuf[0]
        off += 1
        end -= pad
      }
      if (flags & 32) != 0 { off += 5 }
      let st = hpack_decode_status(fbuf, off, end)
      if st > 0 { statuses[idx] = st }
      if (flags & 1) != 0 { done_cnt += 1 }
    } else if ftype == 0 && sid > 0 {
      let idx = (sid - 1) >> 1
      mut off = 0
      mut end = flen
      if (flags & 8) != 0 {
        let pad = fbuf[0]
        off += 1
        end -= pad
      }
      let dlen = end - off
      if dlen > 0 && idx < 64 {
        let cur = dlens[idx]
        if cur + dlen <= slot_cap {
          let dst_off = idx * slot_cap + cur
          for k in irange(0, dlen) { bodies[dst_off + k] = fbuf[off + k] }
          dlens[idx] = cur + dlen
        }
        conn_win += dlen
        if conn_win >= 16384 {
          h2_send_win_upd(tls, 0, conn_win, timeout_ms)
          conn_win = 0
        }
        if (flags & 1) == 0 {
          swin[idx] += dlen
          if swin[idx] >= 16384 {
            h2_send_win_upd(tls, sid, swin[idx], timeout_ms)
            swin[idx] = 0
          }
        }
      }
      if (flags & 1) != 0 { done_cnt += 1 }
    } else if ftype == 3 || ftype == 7 {
      io_tls_free(tls); io_tls_free(ctx); io_close(fd); return -71
    }
  }

  for i in irange(0, count) {
    if statuses[i] != 200 {
      io_tls_free(tls); io_tls_free(ctx); io_close(fd); return -statuses[i]
    }
    let body = io_string(bodies, i * slot_cap, dlens[i])
    total_sum += int(io_parse(body))
  }

  io_tls_net(tls, 4, dummy, 0, 0, timeout_ms)
  io_tls_free(tls)
  io_tls_free(ctx)
  io_close(fd)
  return total_sum
}

if io_argc() >= 3 {
  let host = io_arg(0)
  let port = int(io_parse(io_arg(1)))
  let count = int(io_parse(io_arg(2)))
  h2_batch_sum(host, port, count, 2, "", 5000)
} else {
  0
}
