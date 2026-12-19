// Zero-alloc TOML orchestration manifest parser for Rush Hub (`hub.toml` / `Rush.toml`).
// Supports:
//   [hub]
//   port = 8790
//
//   [services.<name>]        (or [hub.<name>])
//   project = "api"
//   command = "build/api"    (optional; defaults to "build/<name>")
//   port = 18102
//   scheme = "http"          ("http" | "https" | "tcp")
//   health = "http:/health"  (or "tcp" | "none", or health_kind + health_path)
//   args = ["--flag", "val"]
//   depends_on = ["db"]
//
//   [services.<name>.env]    (or [hub.<name>.env])
//   KEY = "value"

struct _HtPending {
    meta: i64_buf,
    tmp: u8_buf,
    args_buf: u8_buf,
    args_offs: i64_buf,
    args_lens: i64_buf,
    env_buf: u8_buf,
    env_koffs: i64_buf,
    env_klens: i64_buf,
    env_voffs: i64_buf,
    env_vlens: i64_buf,
}

fn ht_pending_new() -> _HtPending {
    mut m = i64_buf(20)
    mut i = 0
    while i < 20 { m[i] = 0; i += 1 }
    return _HtPending {
        meta: m,
        tmp: u8_buf(8192),
        args_buf: u8_buf(4096),
        args_offs: i64_buf(32),
        args_lens: i64_buf(32),
        env_buf: u8_buf(8192),
        env_koffs: i64_buf(32),
        env_klens: i64_buf(32),
        env_voffs: i64_buf(32),
        env_vlens: i64_buf(32),
    }
}

fn ht_pending_reset(mut p: _HtPending) {
    mut i = 0
    while i < 20 { p.meta[i] = 0; i += 1 }
}

fn ht_is_ws(ch: int) -> int {
    if ch == 32 || ch == 9 || ch == 13 { return 1 }
    return 0
}

fn ht_trim_bounds(src: u8_buf, s0: int, e0: int, mut out: i64_buf) {
    mut s = s0
    mut e = e0
    while s < e && ht_is_ws(src[s]) != 0 { s += 1 }
    while e > s && ht_is_ws(src[e - 1]) != 0 { e -= 1 }
    out[0] = s
    out[1] = e
}

fn ht_strip_comment(src: u8_buf, s: int, e: int) -> int {
    mut quote = 0
    mut i = s
    while i < e {
        let ch = src[i]
        if quote == 0 {
            if ch == 34 || ch == 39 { quote = ch }
            else if ch == 35 { return i }
        } else {
            if ch == quote { quote = 0 }
        }
        i += 1
    }
    return e
}

fn ht_eq_lit(src: u8_buf, s: int, e: int, lit: str) -> int {
    let n = e - s
    if n != len(lit) { return 0 }
    if n == 0 { return 1 }
    return u8_eq(src, s, n, lit)
}

fn ht_starts_lit(src: u8_buf, s: int, e: int, lit: str) -> int {
    let nl = len(lit)
    if e - s < nl { return 0 }
    return u8_eq(src, s, nl, lit)
}

fn ht_ends_lit(src: u8_buf, s: int, e: int, lit: str) -> int {
    let nl = len(lit)
    if e - s < nl { return 0 }
    return u8_eq(src, e - nl, nl, lit)
}

fn ht_parse_i64(src: u8_buf, s: int, e: int) -> int {
    mut b = i64_buf(2)
    ht_trim_bounds(src, s, e, b)
    mut i = b[0]
    let end = b[1]
    if i >= end { return 0 }
    mut neg = 0
    if src[i] == 45 { neg = 1; i += 1 }
    mut acc = 0
    mut digits = 0
    while i < end {
        let ch = src[i]
        if ch < 48 || ch > 57 { break }
        acc = acc * 10 + (ch - 48)
        digits += 1
        i += 1
    }
    if digits == 0 { return 0 }
    if neg != 0 { return 0 - acc }
    return acc
}

fn ht_copy_val(src: u8_buf, s0: int, e0: int, mut dst: u8_buf, dst_off: int, max_n: int) -> int {
    mut b = i64_buf(2)
    ht_trim_bounds(src, s0, e0, b)
    mut s = b[0]
    mut e = b[1]
    if e - s >= 2 {
        let q0 = src[s]
        let q1 = src[e - 1]
        if (q0 == 34 && q1 == 34) || (q0 == 39 && q1 == 39) {
            s += 1
            e -= 1
        }
    }
    mut n = e - s
    if n < 0 { n = 0 }
    if n > max_n { n = max_n }
    if n > 0 { buf_copy(dst, dst_off, src, s, n) }
    return n
}

fn ht_find_byte(src: u8_buf, s: int, e: int, target: int) -> int {
    mut i = s
    while i < e {
        if src[i] == target { return i }
        i += 1
    }
    return -1
}

fn ht_parse_str_array(src: u8_buf, s0: int, e0: int, mut dst: u8_buf, mut offs: i64_buf, mut lens: i64_buf) -> int {
    let lb = ht_find_byte(src, s0, e0, 91) // '['
    let rb = ht_find_byte(src, s0, e0, 93) // ']'
    if lb < 0 || rb <= lb { return 0 }
    mut p = lb + 1
    mut cnt = 0
    mut pos = 0
    let max_bytes = len(dst)
    while p < rb && cnt < 32 {
        while p < rb && (ht_is_ws(src[p]) != 0 || src[p] == 44) { p += 1 }
        if p >= rb { break }
        let ch = src[p]
        mut es = p
        mut ee = p
        if ch == 34 || ch == 39 {
            es = p + 1
            p += 1
            while p < rb && src[p] != ch { p += 1 }
            ee = p
            if p < rb { p += 1 }
        } else {
            while p < rb && src[p] != 44 { p += 1 }
            mut tb = i64_buf(2)
            ht_trim_bounds(src, es, p, tb)
            es = tb[0]
            ee = tb[1]
        }
        let elen = ee - es
        if elen > 0 && pos + elen <= max_bytes {
            buf_copy(dst, pos, src, es, elen)
            offs[cnt] = pos
            lens[cnt] = elen
            pos += elen
            cnt += 1
        }
    }
    return cnt
}

fn ht_prefix_base_dir(mut tmp: u8_buf, src_off: int, src_len: int, dst_off: int, base_dir: str) -> int {
    let bl = len(base_dir)
    if bl == 0 || (src_len > 0 && tmp[src_off] == 47) {
        if src_len > 0 && dst_off != src_off {
            buf_copy(tmp, dst_off, tmp, src_off, src_len)
        }
        return src_len
    }
    mut p = 0
    u8_write_str(tmp, dst_off, base_dir)
    p += bl
    if tmp[dst_off + p - 1] != 47 {
        tmp[dst_off + p] = 47
        p += 1
    }
    if src_len > 0 {
        buf_copy(tmp, dst_off + p, tmp, src_off, src_len)
        p += src_len
    }
    return p
}

fn ht_flush_pending(mut stack: HubStack, mut p: _HtPending, base_dir: str) -> int {
    if p.meta[0] == 0 { return 0 }
    let name_len = p.meta[1]
    if name_len <= 0 {
        ht_pending_reset(p)
        return 0
    }

    // Resolve command at tmp[4096..]
    mut cmd_len = p.meta[2]
    mut final_cmd_off = 4096
    mut final_cmd_len = 0
    if cmd_len == 0 {
        // Default: <base_dir>/build/<name>
        mut raw_off = 512
        mut w = u8_write_str(p.tmp, raw_off, "build/")
        buf_copy(p.tmp, raw_off + w, p.tmp, 0, name_len)
        w += name_len
        final_cmd_len = ht_prefix_base_dir(p.tmp, raw_off, w, final_cmd_off, base_dir)
    } else {
        final_cmd_len = ht_prefix_base_dir(p.tmp, 512, cmd_len, final_cmd_off, base_dir)
    }

    mut spec = i64_buf(12)
    spec[0] = 0; spec[1] = name_len
    spec[2] = final_cmd_off; spec[3] = final_cmd_len
    spec[4] = p.meta[6]
    spec[5] = p.meta[7]
    spec[6] = p.meta[8]
    spec[7] = 2048; spec[8] = p.meta[4]
    spec[9] = 2560; spec[10] = p.meta[5]

    let r_idx = hub_stack_add_bytes(stack, p.tmp, spec)
    mut added = 0
    if r_idx >= 0 {
        added = 1
        if p.meta[13] > 0 {
            hub_stack_set_description_bytes(stack, r_idx, p.tmp, 5120, p.meta[13])
        }
        if p.meta[14] > 0 {
            hub_stack_set_icon_bytes(stack, r_idx, p.tmp, 6144, p.meta[14])
        }
        let argc = p.meta[9]
        mut ai = 0
        while ai < argc {
            hub_stack_add_arg_bytes(stack, r_idx, p.args_buf, p.args_offs[ai], p.args_lens[ai])
            ai += 1
        }
        let ec = p.meta[11]
        mut ei = 0
        while ei < ec {
            hub_stack_set_env_bytes(
                stack, r_idx,
                p.env_buf, p.env_koffs[ei], p.env_klens[ei],
                p.env_buf, p.env_voffs[ei], p.env_vlens[ei]
            )
            ei += 1
        }
    }
    ht_pending_reset(p)
    return added
}

fn ht_set_health_shorthand(mut p: _HtPending, val_buf: u8_buf, vl: int) {
    if vl >= 5 && u8_eq(val_buf, 0, 5, "http:") != 0 {
        p.meta[8] = 2
        let path_len = vl - 5
        if path_len > 0 {
            buf_copy(p.tmp, 2048, val_buf, 5, path_len)
            p.meta[4] = path_len
        } else {
            p.tmp[2048] = 47
            p.meta[4] = 1
        }
    } else if vl >= 3 && u8_eq(val_buf, 0, 3, "tcp") != 0 {
        p.meta[8] = 1
        p.meta[4] = 0
    } else if vl >= 4 && u8_eq(val_buf, 0, 4, "none") != 0 {
        p.meta[8] = 0
        p.meta[4] = 0
    }
}

fn ht_apply_service_kv(mut p: _HtPending, src: u8_buf, ks: int, ke: int, vs: int, ve: int) {
    if ht_eq_lit(src, ks, ke, "command") != 0 || ht_eq_lit(src, ks, ke, "cmd") != 0 {
        p.meta[2] = ht_copy_val(src, vs, ve, p.tmp, 512, 1000)
    } else if ht_eq_lit(src, ks, ke, "description") != 0 || ht_eq_lit(src, ks, ke, "desc") != 0 {
        p.meta[13] = ht_copy_val(src, vs, ve, p.tmp, 5120, 1000)
    } else if ht_eq_lit(src, ks, ke, "icon") != 0 {
        p.meta[14] = ht_copy_val(src, vs, ve, p.tmp, 6144, 64)
    } else if ht_eq_lit(src, ks, ke, "project") != 0 {
        p.meta[3] = ht_copy_val(src, vs, ve, p.tmp, 1536, 500)
    } else if ht_eq_lit(src, ks, ke, "port") != 0 {
        p.meta[6] = ht_parse_i64(src, vs, ve)
    } else if ht_eq_lit(src, ks, ke, "scheme") != 0 {
        mut sb = u8_buf(16)
        let sl = ht_copy_val(src, vs, ve, sb, 0, 15)
        if sl == 5 && u8_eq(sb, 0, 5, "https") != 0 { p.meta[7] = 1 }
        else if sl == 3 && u8_eq(sb, 0, 3, "tcp") != 0 { p.meta[7] = 2 }
        else { p.meta[7] = 0 }
    } else if ht_eq_lit(src, ks, ke, "health") != 0 {
        mut hb = u8_buf(512)
        let hl = ht_copy_val(src, vs, ve, hb, 0, 500)
        ht_set_health_shorthand(p, hb, hl)
    } else if ht_eq_lit(src, ks, ke, "health_kind") != 0 {
        mut hb = u8_buf(16)
        let hl = ht_copy_val(src, vs, ve, hb, 0, 15)
        if hl == 4 && u8_eq(hb, 0, 4, "http") != 0 { p.meta[8] = 2 }
        else if hl == 3 && u8_eq(hb, 0, 3, "tcp") != 0 { p.meta[8] = 1 }
        else { p.meta[8] = 0 }
    } else if ht_eq_lit(src, ks, ke, "health_path") != 0 {
        p.meta[4] = ht_copy_val(src, vs, ve, p.tmp, 2048, 500)
    } else if ht_eq_lit(src, ks, ke, "args") != 0 {
        let ac = ht_parse_str_array(src, vs, ve, p.args_buf, p.args_offs, p.args_lens)
        p.meta[9] = ac
    } else if ht_eq_lit(src, ks, ke, "depends_on") != 0 {
        mut db = u8_buf(2048)
        mut doffs = i64_buf(32)
        mut dlens = i64_buf(32)
        let dc = ht_parse_str_array(src, vs, ve, db, doffs, dlens)
        mut dp = 0
        mut i = 0
        while i < dc && dp + dlens[i] + 2 <= 1020 {
            if i > 0 { p.tmp[2560 + dp] = 44; dp += 1 }
            buf_copy(p.tmp, 2560 + dp, db, doffs[i], dlens[i])
            dp += dlens[i]
            i += 1
        }
        p.meta[5] = dp
    }
}

fn ht_add_pending_env(mut p: _HtPending, src: u8_buf, ks: int, ke: int, vs: int, ve: int) {
    let ec = p.meta[11]
    if ec >= 32 { return }
    mut pos = p.meta[12]
    let kl = ke - ks
    if kl <= 0 || pos + kl + 2 > 8192 { return }
    buf_copy(p.env_buf, pos, src, ks, kl)
    p.env_koffs[ec] = pos
    p.env_klens[ec] = kl
    pos += kl
    let vl = ht_copy_val(src, vs, ve, p.env_buf, pos, 8192 - pos)
    p.env_voffs[ec] = pos
    p.env_vlens[ec] = vl
    pos += vl
    p.meta[11] = ec + 1
    p.meta[12] = pos
}

fn ht_name_matches_pending(p: _HtPending, src: u8_buf, s: int, e: int) -> int {
    if p.meta[0] == 0 { return 0 }
    let n = e - s
    if n != p.meta[1] || n <= 0 { return 0 }
    mut i = 0
    while i < n {
        if p.tmp[i] != src[s + i] { return 0 }
        i += 1
    }
    return 1
}

/// Loads a TOML orchestration manifest (`hub.toml` or `Rush.toml`) into `stack`.
/// Relative `command` paths are resolved against `base_dir` (when non-empty).
pub fn hub_stack_load_toml(mut stack: HubStack, src: u8_buf, off: int, n: int, base_dir: str) -> int {
    let end_all = off + n
    mut p = ht_pending_new()
    mut tb = i64_buf(2)
    mut added = 0
    // sec_kind: 0=ignored, 1=[hub], 2=[services.<name>], 3=[services.<name>.env] (pending), 4=env on existing idx
    mut sec_kind = 0
    mut existing_env_idx = -1

    mut pos = off
    while pos < end_all {
        mut le = pos
        while le < end_all && src[le] != 10 { le += 1 }
        let no_cmt = ht_strip_comment(src, pos, le)
        ht_trim_bounds(src, pos, no_cmt, tb)
        let ls = tb[0]
        let ll = tb[1]
        pos = le + 1
        if ll <= ls { continue }

        if src[ls] == 91 && src[ll - 1] == 93 {
            ht_trim_bounds(src, ls + 1, ll - 1, tb)
            let hs = tb[0]
            let he = tb[1]
            if ht_eq_lit(src, hs, he, "hub") != 0 {
                added += ht_flush_pending(stack, p, base_dir)
                sec_kind = 1
                existing_env_idx = -1
            } else if ht_starts_lit(src, hs, he, "services.") != 0 || ht_starts_lit(src, hs, he, "hub.") != 0 {
                let prefix_len = if ht_starts_lit(src, hs, he, "services.") != 0 { 9 } else { 4 }
                let ns = hs + prefix_len
                if ht_ends_lit(src, ns, he, ".env") != 0 {
                    let env_name_end = he - 4
                    if ht_name_matches_pending(p, src, ns, env_name_end) != 0 {
                        sec_kind = 3
                        existing_env_idx = -1
                    } else {
                        added += ht_flush_pending(stack, p, base_dir)
                        let idx = hub_stack_find(stack, src, ns, env_name_end - ns)
                        if idx >= 0 {
                            sec_kind = 4
                            existing_env_idx = idx
                        } else {
                            sec_kind = 0
                            existing_env_idx = -1
                        }
                    }
                } else {
                    let extra_dot = ht_find_byte(src, ns, he, 46)
                    if extra_dot < 0 && he > ns {
                        added += ht_flush_pending(stack, p, base_dir)
                        ht_pending_reset(p)
                        mut nlen = he - ns
                        if nlen > 500 { nlen = 500 }
                        buf_copy(p.tmp, 0, src, ns, nlen)
                        p.meta[0] = 1
                        p.meta[1] = nlen
                        sec_kind = 2
                        existing_env_idx = -1
                    } else {
                        added += ht_flush_pending(stack, p, base_dir)
                        sec_kind = 0
                        existing_env_idx = -1
                    }
                }
            } else {
                added += ht_flush_pending(stack, p, base_dir)
                sec_kind = 0
                existing_env_idx = -1
            }
            continue
        }

        if sec_kind == 0 { continue }
        let eq = ht_find_byte(src, ls, ll, 61) // '='
        if eq <= ls { continue }
        ht_trim_bounds(src, ls, eq, tb)
        let ks = tb[0]
        let ke = tb[1]
        ht_trim_bounds(src, eq + 1, ll, tb)
        let vs = tb[0]
        let ve = tb[1]
        if ke <= ks { continue }

        if sec_kind == 1 {
            if ht_eq_lit(src, ks, ke, "port") != 0 {
                let hp = ht_parse_i64(src, vs, ve)
                if hp > 0 && hp < 65536 {
                    hub_stack_set_port(stack, hp)
                }
            }
        } else if sec_kind == 2 {
            ht_apply_service_kv(p, src, ks, ke, vs, ve)
        } else if sec_kind == 3 {
            ht_add_pending_env(p, src, ks, ke, vs, ve)
        } else if sec_kind == 4 && existing_env_idx >= 0 {
            mut vb = u8_buf(1024)
            let vl = ht_copy_val(src, vs, ve, vb, 0, 1020)
            hub_stack_set_env_bytes(stack, existing_env_idx, src, ks, ke - ks, vb, 0, vl)
        }
    }

    added += ht_flush_pending(stack, p, base_dir)
    return added
}

/// Auto-detects JSON (`{...}`) vs TOML (`hub.toml` / `Rush.toml`) orchestration manifest.
pub fn hub_stack_load_auto(mut stack: HubStack, src: u8_buf, off: int, n: int, base_dir: str) -> int {
    mut i = off
    let end = off + n
    while i < end {
        let ch = src[i]
        if ch != 32 && ch != 9 && ch != 10 && ch != 13 { break }
        i += 1
    }
    if i < end && src[i] == 123 {
        return hub_stack_load_json(stack, src, off, n)
    }
    return hub_stack_load_toml(stack, src, off, n, base_dir)
}
