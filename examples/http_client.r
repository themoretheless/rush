struct HttpResponse { status: int, body: str, err: int }

fn write_crlf(mut buf: u8_buf, off: int) -> int {
  buf[off] = 13
  buf[off + 1] = 10
  return off + 2
}

fn find_crlfcrlf(buf: u8_buf, total: int) -> int {
  if total < 4 { return -1 }
  let lim = total - 3
  for i in irange(0, lim) {
    if buf[i] == 13 && buf[i + 1] == 10 && buf[i + 2] == 13 && buf[i + 3] == 10 {
      return i
    }
  }
  return -1
}

fn parse_http_status(buf: u8_buf, limit: int) -> int {
  let sp = u8_find_byte(buf, 0, limit, 32)
  if sp < 0 || sp + 4 > limit { return -1 }
  let d0 = buf[sp + 1] - 48
  let d1 = buf[sp + 2] - 48
  let d2 = buf[sp + 3] - 48
  if d0 < 0 || d0 > 9 || d1 < 0 || d1 > 9 || d2 < 0 || d2 > 9 { return -1 }
  return d0 * 100 + d1 * 10 + d2
}

fn build_get_req(mut buf: u8_buf, host: str, path: str) -> int {
  mut p = u8_write_str(buf, 0, "GET ")
  p += u8_write_str(buf, p, path)
  p += u8_write_str(buf, p, " HTTP/1.1")
  p = write_crlf(buf, p)
  p += u8_write_str(buf, p, "Host: ")
  p += u8_write_str(buf, p, host)
  p = write_crlf(buf, p)
  p += u8_write_str(buf, p, "Connection: close")
  p = write_crlf(buf, p)
  return write_crlf(buf, p)
}

fn http_get(host: str, port: int, path: str, timeout_ms: int) -> HttpResponse {
  let fd = io_net_dial(host, port, timeout_ms)
  if fd < 0 { return HttpResponse { status: 0, body: "", err: fd } }

  mut req = u8_buf(1024)
  let req_len = build_get_req(req, host, path)
  let wn = io_net_write(fd, req, 0, req_len, timeout_ms)
  if wn < 0 {
    io_close(fd)
    return HttpResponse { status: 0, body: "", err: wn }
  }

  let cap = 16384
  mut resp = u8_buf(cap)
  mut total = 0
  while total < cap {
    let n = io_net_read(fd, resp, total, cap - total, timeout_ms)
    if n < 0 {
      io_close(fd)
      return HttpResponse { status: 0, body: "", err: n }
    }
    if n == 0 { break }
    total += n
  }
  io_close(fd)

  let hdr_end = find_crlfcrlf(resp, total)
  if hdr_end < 0 { return HttpResponse { status: 0, body: "", err: -22 } }
  let st = parse_http_status(resp, hdr_end)
  if st < 0 { return HttpResponse { status: 0, body: "", err: -22 } }

  let body_off = hdr_end + 4
  let body_len = total - body_off
  mut body = ""
  if body_len > 0 { body = io_string(resp, body_off, body_len) }
  return HttpResponse { status: st, body: body, err: 0 }
}

fn handle_conn(c: int, val: int) -> int {
  mut rbuf = u8_buf(1024)
  let rn = io_net_read(c, rbuf, 0, 1024, 3000)
  if rn < 0 { io_close(c); return rn }
  io_sleep(25)
  mut wbuf = u8_buf(256)
  mut p = u8_write_str(wbuf, 0, "HTTP/1.1 200 OK")
  p = write_crlf(wbuf, p)
  p += u8_write_str(wbuf, p, "Connection: close")
  p = write_crlf(wbuf, p)
  p = write_crlf(wbuf, p)
  p += u8_write_int(wbuf, p, val)
  let wn = io_net_write(c, wbuf, 0, p, 3000)
  io_close(c)
  return wn
}

fn serve_two(srv: int, v1: int, v2: int) -> int {
  let c1 = io_net_accept(srv, 3000)
  if c1 < 0 { return c1 }
  let h1 = spawn handle_conn(c1, v1)
  let c2 = io_net_accept(srv, 3000)
  if c2 < 0 { return c2 }
  let h2 = spawn handle_conn(c2, v2)
  if h1 >= 0 && h2 >= 0 { return 0 }
  return -1
}

fn main() -> int {
  if io_argc() >= 3 {
    let host = io_arg(0)
    let port = int(io_parse(io_arg(1)))
    let path = io_arg(2)
    let r = http_get(host, port, path, 3000)
    if r.err != 0 { return r.err }
    return r.status * 10000 + int(io_parse(r.body))
  }

  let srv = io_listen("127.0.0.1", 0, 16)
  if srv < 0 { return -1 }
  let port = io_socket(srv, 1)

  let srv_res = spawn serve_two(srv, 600, 737)
  let r1 = spawn http_get("127.0.0.1", port, "/a", 3000)
  let r2 = spawn http_get("127.0.0.1", port, "/b", 3000)

  let ok = (srv_res == 0 && r1.err == 0 && r2.err == 0 && r1.status == 200 && r2.status == 200)
  let sum = int(io_parse(r1.body)) + int(io_parse(r2.body))
  io_close(srv)
  if ok && sum == 1337 { return 1337 }
  return -2
}

main()
