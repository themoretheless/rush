// mail/storage — Standard Maildir Local Mailbox Storage (cur/, new/, tmp/, atomic delivery & flag management).

fn maildir_join(a: str, b: str) -> str {
    let na = len(a)
    if na <= 0 { return b }
    if len(b) <= 0 { return a }
    mut ba = u8_buf(na + 2)
    let _w = u8_write_str(ba, 0, a)
    if (ba[na - 1] & 255) == 47 { return mail_cat2(a, b) }
    return mail_cat3(a, "/", b)
}

// A message file name, host part or subdirectory is a single path component: it must be
// non-empty and must not contain '/', NUL or "..", so it can never leave its Maildir directory.
fn maildir_name_unsafe(name: str) -> int {
    let n = len(name)
    if n <= 0 { return 1 }
    mut b = u8_buf(n + 2)
    let _w = u8_write_str(b, 0, name)
    if u8_find_byte(b, 0, n, 47) >= 0 || u8_find_byte(b, 0, n, 0) >= 0 { return 1 }
    if u8_find(b, 0, n, "..") >= 0 { return 1 }
    return 0
}

fn maildir_mk_once(path: str) -> int {
    if io_stat(path, 0) >= 0 { return 0 }
    return io_mkdir(path)
}

pub fn maildir_init(root: str) -> int {
    if maildir_mk_once(root) < 0 { return mail_err_write() }
    if maildir_mk_once(maildir_join(root, "tmp")) < 0 { return mail_err_write() }
    if maildir_mk_once(maildir_join(root, "new")) < 0 { return mail_err_write() }
    if maildir_mk_once(maildir_join(root, "cur")) < 0 { return mail_err_write() }
    return 0
}

fn maildir_sort_flags(flags: str) -> str {
    // Maildir spec requires ASCII-sorted unique flags (D, F, P, R, S, T)
    mut present = i64_buf(128)
    let n = len(flags)
    if n > 0 {
        mut fb = u8_buf(n + 2)
        let _w = u8_write_str(fb, 0, flags)
        mut i = 0
        while i < n {
            let c = fb[i] & 255
            if c >= 65 && c <= 90 { present[c] = 1 }
            i += 1
        }
    }
    mut out = mail_buf_new(16)
    mut ch = 65
    while ch <= 90 {
        if present[ch] != 0 { mail_buf_push(out, ch) }
        ch += 1
    }
    return mail_buf_to_str(out)
}

pub fn maildir_get_flags(filename: str) -> str {
    let n = len(filename)
    if n < 4 { return "" }
    mut b = u8_buf(n + 2)
    let _w = u8_write_str(b, 0, filename)
    let pos = u8_find(b, 0, n, ":2,")
    if pos < 0 { return "" }
    return str_from_u8(b, pos + 3, n - (pos + 3))
}

fn maildir_strip_info(filename: str) -> str {
    let n = len(filename)
    mut b = u8_buf(n + 2)
    if n > 0 { let _w = u8_write_str(b, 0, filename) }
    let pos = u8_find(b, 0, n, ":2,")
    if pos >= 0 { return str_from_u8(b, 0, pos) }
    return filename
}

pub fn maildir_deliver(root: str, host: str, raw_msg: u8_buf, off: int, n: int) -> str {
    if n < 0 || off < 0 || off + n > len(raw_msg) { return "" }
    mut h = host
    if len(h) == 0 { h = "localhost" }
    let ms = io_now_ms()
    let secs = ms / 1000
    let us = (ms % 1000) * 1000
    let ser = io_serial()

    mut kb = mail_buf_new(len(h) + 64)
    mail_buf_push_int(kb, secs)
    mail_buf_push_str(kb, ".M")
    mail_buf_push_int(kb, us)
    mail_buf_push(kb, 80) // 'P'
    mail_buf_push_int(kb, ser)
    mail_buf_push(kb, 46) // '.'
    mail_buf_push_str(kb, h)
    let key = mail_buf_to_str(kb)
    if maildir_name_unsafe(key) != 0 { return "" }

    let tmp_path = maildir_join(maildir_join(root, "tmp"), key)
    let new_path = maildir_join(maildir_join(root, "new"), key)
    let fd = io_open(tmp_path, 5)
    if fd < 0 { return "" }
    if io_truncate(fd, 0) != 0 { io_close(fd); return "" }
    mut pos = 0
    while pos < n {
        let w = io_write(fd, raw_msg, off + pos, n - pos)
        if w <= 0 { io_close(fd); let _u = io_unlink(tmp_path); return "" }
        pos += w
    }
    let _s = io_sync(fd)
    if io_close(fd) != 0 { let _u = io_unlink(tmp_path); return "" }
    if io_rename(tmp_path, new_path) != 0 { let _u = io_unlink(tmp_path); return "" }
    return key
}

fn maildir_list_subdir(root: str, subdir: str) -> MailStrList {
    mut list = mail_str_list_new(16)
    let dir = maildir_join(root, subdir)
    mut cap = 4096
    mut lb = u8_buf(cap)
    mut got = io_listdir(dir, lb)
    while got == -34 && cap < 1048576 {
        cap = cap * 2
        lb = u8_buf(cap)
        got = io_listdir(dir, lb)
    }
    if got <= 0 { return list }
    mut p = 0
    while p < got {
        let dtype = lb[p] & 255
        p += 1
        let nul = u8_find_byte(lb, p, got, 0)
        if nul < 0 { break }
        if nul > p && dtype != 4 {
            let name = str_from_u8(lb, p, nul - p)
            mail_str_list_push(list, name)
        }
        p = nul + 1
    }
    return list
}

pub fn maildir_list_new(root: str) -> MailStrList { return maildir_list_subdir(root, "new") }
pub fn maildir_list_cur(root: str) -> MailStrList { return maildir_list_subdir(root, "cur") }

pub fn maildir_move_to_cur(root: str, filename: str, flags: str) -> str {
    if maildir_name_unsafe(filename) != 0 { return "" }
    let base = maildir_strip_info(filename)
    let sorted = maildir_sort_flags(flags)
    let new_name = mail_cat3(base, ":2,", sorted)
    let src = maildir_join(maildir_join(root, "new"), filename)
    let dst = maildir_join(maildir_join(root, "cur"), new_name)
    if io_rename(src, dst) != 0 { return "" }
    return new_name
}

pub fn maildir_set_flags(root: str, cur_filename: str, new_flags: str) -> str {
    if maildir_name_unsafe(cur_filename) != 0 { return "" }
    let base = maildir_strip_info(cur_filename)
    let sorted = maildir_sort_flags(new_flags)
    let new_name = mail_cat3(base, ":2,", sorted)
    if mail_str_eq(cur_filename, new_name) != 0 { return cur_filename }
    let src = maildir_join(maildir_join(root, "cur"), cur_filename)
    let dst = maildir_join(maildir_join(root, "cur"), new_name)
    if io_rename(src, dst) != 0 { return "" }
    return new_name
}

pub fn maildir_read(root: str, subdir: str, filename: str, mut out: MailBuf) -> int {
    if maildir_name_unsafe(subdir) != 0 || maildir_name_unsafe(filename) != 0 { return mail_err_security() }
    let path = maildir_join(maildir_join(root, subdir), filename)
    let sz = io_stat(path, 0)
    if sz < 0 { return mail_err_read() }
    let fd = io_open(path, 0)
    if fd < 0 { return mail_err_read() }
    mail_buf_grow(out, sz + 4)
    mut pos = 0
    while pos < sz {
        let got = io_read(fd, out.data, out.len + pos, sz - pos)
        if got <= 0 { io_close(fd); return mail_err_read() }
        pos += got
    }
    io_close(fd)
    out.len += sz
    return sz
}
