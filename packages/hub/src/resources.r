// Aspire-style Local Stack & Resource Orchestrator in Pure Rush 0.1.0.
// Supports stack JSON manifest (JsonReader), topological depends_on ordering,
// WaitFor TCP + HTTP 2xx healthchecks, process spawn/reap + live log & @@AIRBUG ingest,
// and automatic OTEL_* / SERVICES__* / CONNECTIONSTRINGS__* env injection with secret masking.

struct HubStack {
    meta: i64_buf,
    res: i64_buf,
    extra: i64_buf,
    text: u8_buf,
    logs: u8_buf,
    scratch: u8_buf,
}

// meta layout (8 i64):
//   [0]=res_count, [1]=max_res (32), [2]=hub_port, [3]=text_used, [4]=text_cap, [5]=log_stride (16384)
// res stride = 24 i64 per resource:
//   [0]=name_off, [1]=name_len, [2]=cmd_off, [3]=cmd_len,
//   [4]=args_off, [5]=args_len, [6]=argc,
//   [7]=port, [8]=scheme (0=http, 1=https, 2=tcp),
//   [9]=hc_kind (0=none, 1=tcp, 2=http), [10]=hc_path_off, [11]=hc_path_len,
//   [12]=deps_off, [13]=deps_len (comma-separated names),
//   [14]=env_off, [15]=env_len (NUL-separated KEY=VAL pairs),
//   [16]=pid, [17]=fd, [18]=state (0=stopped, 1=running, 2=exited, 3=failed),
//   [19]=health (0=unknown, 1=healthy, 2=unhealthy, 3=starting, 4=stopped),
//   [20]=exit_code, [21]=started_ms, [22]=log_used, [23]=log_lines

pub fn hub_stack_new(hub_port: int) -> HubStack {
    mut m = i64_buf(8)
    m[0] = 0
    m[1] = 32
    m[2] = hub_port
    m[3] = 0
    m[4] = 262144
    m[5] = 16384
    mut r = i64_buf(32 * 24)
    mut i = 0
    while i < 32 * 24 {
        r[i] = 0
        i += 1
    }
    mut k = 0
    while k < 32 {
        r[k * 24 + 17] = -1
        r[k * 24 + 20] = -1
        k += 1
    }
    mut ex = i64_buf(32 * 4)
    mut xi = 0
    while xi < 32 * 4 {
        ex[xi] = 0
        xi += 1
    }
    return HubStack {
        meta: m,
        res: r,
        extra: ex,
        text: u8_buf(262144),
        logs: u8_buf(32 * 16384),
        scratch: u8_buf(65536),
    }
}

pub fn hub_stack_count(stack: HubStack) -> int { return stack.meta[0] }
pub fn hub_stack_port(stack: HubStack) -> int { return stack.meta[2] }

pub fn hub_stack_set_port(mut stack: HubStack, port: int) {
    stack.meta[2] = port
}

pub fn hub_stack_running_count(stack: HubStack) -> int {
    mut c = 0
    let n = stack.meta[0]
    mut i = 0
    while i < n {
        if stack.res[i * 24 + 18] == 1 { c += 1 }
        i += 1
    }
    return c
}

fn hub_stack_put_bytes(mut stack: HubStack, src: u8_buf, off: int, n: int) -> int {
    if n <= 0 { return stack.meta[3] }
    let used = stack.meta[3]
    if used + n + 2 > stack.meta[4] { return -1 }
    buf_copy(stack.text, used, src, off, n)
    stack.meta[3] = used + n
    return used
}

fn hub_stack_append_nul_str(mut stack: HubStack, src: u8_buf, off: int, n: int) -> int {
    let used = stack.meta[3]
    if used + n + 2 > stack.meta[4] { return -1 }
    if n > 0 { buf_copy(stack.text, used, src, off, n) }
    stack.text[used + n] = 0
    stack.meta[3] = used + n + 1
    return used
}

pub fn hub_stack_find(stack: HubStack, buf: u8_buf, off: int, n: int) -> int {
    let cnt = stack.meta[0]
    mut i = 0
    while i < cnt {
        let base = i * 24
        let no = stack.res[base + 0]
        let nl = stack.res[base + 1]
        if nl == n && n > 0 {
            mut eq = 1
            mut j = 0
            while j < n {
                if stack.text[no + j] != buf[off + j] {
                    eq = 0
                    break
                }
                j += 1
            }
            if eq != 0 { return i }
        }
        i += 1
    }
    return -1
}

pub fn hub_stack_find_str(stack: HubStack, name: str) -> int {
    let nl = len(name)
    if nl <= 0 { return -1 }
    let cnt = stack.meta[0]
    mut i = 0
    while i < cnt {
        let base = i * 24
        if stack.res[base + 1] == nl && u8_eq(stack.text, stack.res[base + 0], nl, name) != 0 {
            return i
        }
        i += 1
    }
    return -1
}

// spec[0..11]:
//   [0]=name_off, [1]=name_len, [2]=cmd_off, [3]=cmd_len,
//   [4]=port, [5]=scheme, [6]=hc_kind,
//   [7]=hc_off, [8]=hc_len, [9]=deps_off, [10]=deps_len
pub fn hub_stack_add_bytes(mut stack: HubStack, buf: u8_buf, spec: i64_buf) -> int {
    let idx = stack.meta[0]
    let name_len = spec[1]
    if idx >= stack.meta[1] || name_len <= 0 { return -1 }
    let base = idx * 24

    let cmd_off = spec[2]
    let cmd_len = spec[3]
    let n_off = hub_stack_put_bytes(stack, buf, spec[0], name_len)
    if n_off < 0 { return -1 }
    let c_off = hub_stack_put_bytes(stack, buf, cmd_off, cmd_len)
    if c_off < 0 { return -1 }
    let hc_p = hub_stack_put_bytes(stack, buf, spec[7], spec[8])
    if hc_p < 0 { return -1 }
    let d_off = hub_stack_put_bytes(stack, buf, spec[9], spec[10])
    if d_off < 0 { return -1 }

    // Seed argv[0] = cmd + NUL
    let a_off = hub_stack_append_nul_str(stack, buf, cmd_off, cmd_len)
    if a_off < 0 { return -1 }

    stack.res[base + 0] = n_off
    stack.res[base + 1] = name_len
    stack.res[base + 2] = c_off
    stack.res[base + 3] = cmd_len
    stack.res[base + 4] = a_off
    stack.res[base + 5] = cmd_len + 1
    stack.res[base + 6] = 1
    stack.res[base + 7] = spec[4]
    stack.res[base + 8] = spec[5]
    stack.res[base + 9] = spec[6]
    stack.res[base + 10] = hc_p
    stack.res[base + 11] = spec[8]
    stack.res[base + 12] = d_off
    stack.res[base + 13] = spec[10]
    stack.res[base + 14] = stack.meta[3]
    stack.res[base + 15] = 0
    stack.res[base + 16] = 0
    stack.res[base + 17] = -1
    stack.res[base + 18] = 0
    stack.res[base + 19] = 4
    stack.res[base + 20] = -1
    stack.res[base + 21] = 0
    stack.res[base + 22] = 0
    stack.res[base + 23] = 0
    let xbase = idx * 4
    stack.extra[xbase + 0] = 0
    stack.extra[xbase + 1] = 0
    stack.extra[xbase + 2] = 0
    stack.extra[xbase + 3] = 0

    stack.meta[0] = idx + 1
    return idx
}

pub fn hub_stack_set_description_bytes(mut stack: HubStack, idx: int, buf: u8_buf, off: int, n: int) -> int {
    if idx < 0 || idx >= stack.meta[0] || n <= 0 { return -1 }
    let d_off = hub_stack_put_bytes(stack, buf, off, n)
    if d_off < 0 { return -1 }
    let xbase = idx * 4
    stack.extra[xbase + 0] = d_off
    stack.extra[xbase + 1] = n
    return 0
}

pub fn hub_stack_set_icon_bytes(mut stack: HubStack, idx: int, buf: u8_buf, off: int, n: int) -> int {
    if idx < 0 || idx >= stack.meta[0] || n <= 0 { return -1 }
    let i_off = hub_stack_put_bytes(stack, buf, off, n)
    if i_off < 0 { return -1 }
    let xbase = idx * 4
    stack.extra[xbase + 2] = i_off
    stack.extra[xbase + 3] = n
    return 0
}

pub fn hub_stack_add(
    mut stack: HubStack,
    name: str, cmd: str,
    port: int, scheme: int, hc_kind: int,
    hc_path: str, deps_csv: str
) -> int {
    let nl = len(name)
    let cl = len(cmd)
    let hl = len(hc_path)
    let dl = len(deps_csv)
    let total = nl + cl + hl + dl + 8
    mut tmp = u8_buf(total)
    mut p = 0
    u8_write_str(tmp, p, name); let no = p; p += nl
    u8_write_str(tmp, p, cmd); let co = p; p += cl
    u8_write_str(tmp, p, hc_path); let ho = p; p += hl
    u8_write_str(tmp, p, deps_csv); let doff = p
    mut spec = i64_buf(12)
    spec[0] = no; spec[1] = nl
    spec[2] = co; spec[3] = cl
    spec[4] = port; spec[5] = scheme; spec[6] = hc_kind
    spec[7] = ho; spec[8] = hl
    spec[9] = doff; spec[10] = dl
    return hub_stack_add_bytes(stack, tmp, spec)
}

pub fn hub_stack_add_arg_bytes(mut stack: HubStack, idx: int, buf: u8_buf, off: int, n: int) -> int {
    if idx < 0 || idx >= stack.meta[0] || n < 0 || off < 0 || off > len(buf) || n > len(buf) - off { return -1 }
    if n > 0 && u8_find_byte(buf, off, off + n, 0) >= 0 { return -1 }
    let base = idx * 24
    let a_off = stack.res[base + 4]
    let a_len = stack.res[base + 5]
    let used = stack.meta[3]
    if a_off + a_len != used {
        if used + a_len + n + 2 > stack.meta[4] { return -1 }
        if a_len > 0 { buf_copy(stack.text, used, stack.text, a_off, a_len) }
        stack.res[base + 4] = used
        stack.meta[3] = used + a_len
    }
    let appended = hub_stack_append_nul_str(stack, buf, off, n)
    if appended < 0 { return -1 }
    stack.res[base + 5] = a_len + n + 1
    stack.res[base + 6] = stack.res[base + 6] + 1
    return 0
}

pub fn hub_stack_add_arg(mut stack: HubStack, idx: int, arg: str) -> int {
    let al = len(arg)
    mut tmp = u8_buf(al + 4)
    if al > 0 { u8_write_str(tmp, 0, arg) }
    return hub_stack_add_arg_bytes(stack, idx, tmp, 0, al)
}

pub fn hub_stack_set_env_bytes(
    mut stack: HubStack, idx: int,
    k_buf: u8_buf, k_off: int, k_len: int,
    v_buf: u8_buf, v_off: int, v_len: int
) -> int {
    if idx < 0 || idx >= stack.meta[0] || k_len <= 0 || v_len < 0 { return -1 }
    if k_off < 0 || k_off > len(k_buf) || k_len > len(k_buf) - k_off { return -1 }
    if v_off < 0 || v_off > len(v_buf) || v_len > len(v_buf) - v_off { return -1 }
    if u8_find_byte(k_buf, k_off, k_off + k_len, 0) >= 0 || u8_find_byte(k_buf, k_off, k_off + k_len, 61) >= 0 { return -1 }
    if v_len > 0 && u8_find_byte(v_buf, v_off, v_off + v_len, 0) >= 0 { return -1 }
    let base = idx * 24
    let e_off = stack.res[base + 14]
    let e_len = stack.res[base + 15]
    let pair_len = k_len + 1 + v_len + 1
    mut used = stack.meta[3]
    if e_off + e_len != used {
        if used + e_len + pair_len + 2 > stack.meta[4] { return -1 }
        if e_len > 0 { buf_copy(stack.text, used, stack.text, e_off, e_len) }
        stack.res[base + 14] = used
        used += e_len
        stack.meta[3] = used
    } else if used + pair_len + 2 > stack.meta[4] {
        return -1
    }
    buf_copy(stack.text, used, k_buf, k_off, k_len)
    stack.text[used + k_len] = 61 // '='
    if v_len > 0 { buf_copy(stack.text, used + k_len + 1, v_buf, v_off, v_len) }
    stack.text[used + k_len + 1 + v_len] = 0
    stack.meta[3] = used + pair_len
    stack.res[base + 15] = e_len + pair_len
    return 0
}

pub fn hub_stack_set_env(mut stack: HubStack, idx: int, key: str, val: str) -> int {
    let kl = len(key)
    let vl = len(val)
    mut kb = u8_buf(kl + 2)
    mut vb = u8_buf(vl + 2)
    if kl > 0 { u8_write_str(kb, 0, key) }
    if vl > 0 { u8_write_str(vb, 0, val) }
    return hub_stack_set_env_bytes(stack, idx, kb, 0, kl, vb, 0, vl)
}

pub fn hub_is_secret_key(buf: u8_buf, off: int, n: int) -> int {
    if n < 3 || off < 0 || off > len(buf) || n > len(buf) - off { return 0 }
    mut found = 0
    region {
        mut up = u8_buf(n + 2)
        mut i = 0
        while i < n {
            mut c = buf[off + i]
            if c >= 97 && c <= 122 { c -= 32 }
            up[i] = c
            i += 1
        }
        if u8_find(up, 0, n, "PASSWORD") >= 0 ||
           u8_find(up, 0, n, "PASS") >= 0 ||
           u8_find(up, 0, n, "SECRET") >= 0 ||
           u8_find(up, 0, n, "TOKEN") >= 0 ||
           u8_find(up, 0, n, "KEY") >= 0 ||
           u8_find(up, 0, n, "DSN") >= 0 ||
           u8_find(up, 0, n, "AUTH") >= 0 ||
           u8_find(up, 0, n, "BEARER") >= 0 ||
           u8_find(up, 0, n, "COOKIE") >= 0 ||
           u8_find(up, 0, n, "PRIVATE") >= 0 ||
           u8_find(up, 0, n, "CREDENTIAL") >= 0 {
            found = 1
        }
    }
    return found
}

// A value of the form scheme://user:password@host carries credentials whatever its key is called.
pub fn hub_is_secret_value(buf: u8_buf, off: int, n: int) -> int {
    if n < 6 || off < 0 || off > len(buf) || n > len(buf) - off { return 0 }
    let end = off + n
    let sch = u8_find(buf, off, end, "://")
    if sch < 0 { return 0 }
    mut auth_end = u8_find_byte(buf, sch + 3, end, 47)
    if auth_end < 0 { auth_end = end }
    if u8_find_byte(buf, sch + 3, auth_end, 64) >= 0 { return 1 }
    return 0
}

pub fn hub_stack_load_json(mut stack: HubStack, src: u8_buf, off: int, n: int) -> int {
    mut r = jr_new(4096, 32)
    jr_reset(r, off, off + n)
    if jr_begin_obj(src, r) == 0 { return -1 }

    mut tmp = u8_buf(8192)
    mut args_buf = u8_buf(4096)
    mut args_offs = i64_buf(32)
    mut args_lens = i64_buf(32)
    mut env_buf = u8_buf(8192)
    mut env_koffs = i64_buf(32)
    mut env_klens = i64_buf(32)
    mut env_voffs = i64_buf(32)
    mut env_vlens = i64_buf(32)

    mut added = 0
    mut first_top = 1
    while jr_next_key(src, r, first_top) > 0 {
        first_top = 0
        if jr_key_eq(src, r, "resources") != 0 {
            if jr_begin_arr(src, r) == 0 { return -2 }
            mut first_item = 1
            while jr_next_elem(src, r, first_item) > 0 {
                first_item = 0
                if jr_begin_obj(src, r) == 0 { return -3 }

                mut name_off = 0; mut name_len = 0
                mut cmd_off = 512; mut cmd_len = 0
                mut hc_off = 1024; mut hc_len = 0
                mut deps_off = 2048; mut deps_len = 0
                mut desc_off = 4096; mut desc_len = 0
                mut icon_off = 5120; mut icon_len = 0
                mut port = 0
                mut scheme = 0
                mut hc_kind = 0
                mut argc_extra = 0
                mut args_pos = 0
                mut env_cnt = 0
                mut env_pos = 0

                mut first_f = 1
                while jr_next_key(src, r, first_f) > 0 {
                    first_f = 0
                    if jr_key_eq(src, r, "name") != 0 {
                        if jr_str(src, r) == 0 { return -4 }
                        name_len = jr_str_copy(src, r, tmp, name_off)
                    } else if jr_key_eq(src, r, "command") != 0 {
                        if jr_str(src, r) == 0 { return -4 }
                        cmd_len = jr_str_copy(src, r, tmp, cmd_off)
                    } else if jr_key_eq(src, r, "description") != 0 || jr_key_eq(src, r, "desc") != 0 {
                        if jr_str(src, r) == 0 { return -4 }
                        desc_len = jr_str_copy(src, r, tmp, desc_off)
                    } else if jr_key_eq(src, r, "icon") != 0 {
                        if jr_str(src, r) == 0 { return -4 }
                        icon_len = jr_str_copy(src, r, tmp, icon_off)
                    } else if jr_key_eq(src, r, "port") != 0 {
                        port = jr_i64(src, r)
                    } else if jr_key_eq(src, r, "scheme") != 0 {
                        if jr_str(src, r) == 0 { return -4 }
                        if jr_str_eq(src, r, "https") != 0 { scheme = 1 }
                        else if jr_str_eq(src, r, "tcp") != 0 { scheme = 2 }
                        else { scheme = 0 }
                    } else if jr_key_eq(src, r, "args") != 0 {
                        if jr_begin_arr(src, r) == 0 { return -4 }
                        mut fa = 1
                        while jr_next_elem(src, r, fa) > 0 {
                            fa = 0
                            if jr_str(src, r) == 0 { return -4 }
                            if argc_extra < 32 {
                                let al = jr_str_copy(src, r, args_buf, args_pos)
                                args_offs[argc_extra] = args_pos
                                args_lens[argc_extra] = al
                                args_pos += al
                                argc_extra += 1
                            }
                        }
                    } else if jr_key_eq(src, r, "depends_on") != 0 {
                        if jr_begin_arr(src, r) == 0 { return -4 }
                        mut fd_arr = 1
                        while jr_next_elem(src, r, fd_arr) > 0 {
                            if jr_str(src, r) == 0 { return -4 }
                            if fd_arr == 0 {
                                tmp[deps_off + deps_len] = 44 // ','
                                deps_len += 1
                            }
                            fd_arr = 0
                            deps_len += jr_str_copy(src, r, tmp, deps_off + deps_len)
                        }
                    } else if jr_key_eq(src, r, "healthcheck") != 0 {
                        if jr_begin_obj(src, r) == 0 { return -4 }
                        mut fh = 1
                        while jr_next_key(src, r, fh) > 0 {
                            fh = 0
                            if jr_key_eq(src, r, "kind") != 0 {
                                if jr_str(src, r) == 0 { return -4 }
                                if jr_str_eq(src, r, "http") != 0 { hc_kind = 2 }
                                else if jr_str_eq(src, r, "tcp") != 0 { hc_kind = 1 }
                                else { hc_kind = 0 }
                            } else if jr_key_eq(src, r, "path") != 0 {
                                if jr_str(src, r) == 0 { return -4 }
                                hc_len = jr_str_copy(src, r, tmp, hc_off)
                            } else {
                                if jr_skip_value(src, r) == 0 { return -4 }
                            }
                        }
                    } else if jr_key_eq(src, r, "env") != 0 {
                        if jr_begin_obj(src, r) == 0 { return -4 }
                        mut fe = 1
                        while jr_next_key(src, r, fe) > 0 {
                            fe = 0
                            if env_cnt < 32 {
                                let kl = jr_str_copy(src, r, env_buf, env_pos)
                                env_koffs[env_cnt] = env_pos
                                env_klens[env_cnt] = kl
                                env_pos += kl
                                if jr_str(src, r) == 0 { return -4 }
                                let vl = jr_str_copy(src, r, env_buf, env_pos)
                                env_voffs[env_cnt] = env_pos
                                env_vlens[env_cnt] = vl
                                env_pos += vl
                                env_cnt += 1
                            } else {
                                if jr_skip_value(src, r) == 0 { return -4 }
                            }
                        }
                    } else {
                        if jr_skip_value(src, r) == 0 { return -4 }
                    }
                }

                if name_len > 0 && cmd_len > 0 {
                    mut spec = i64_buf(12)
                    spec[0] = name_off; spec[1] = name_len
                    spec[2] = cmd_off; spec[3] = cmd_len
                    spec[4] = port; spec[5] = scheme; spec[6] = hc_kind
                    spec[7] = hc_off; spec[8] = hc_len
                    spec[9] = deps_off; spec[10] = deps_len
                    let r_idx = hub_stack_add_bytes(stack, tmp, spec)
                    if r_idx >= 0 {
                        added += 1
                        if desc_len > 0 {
                            hub_stack_set_description_bytes(stack, r_idx, tmp, desc_off, desc_len)
                        }
                        if icon_len > 0 {
                            hub_stack_set_icon_bytes(stack, r_idx, tmp, icon_off, icon_len)
                        }
                        mut ai = 0
                        while ai < argc_extra {
                            hub_stack_add_arg_bytes(stack, r_idx, args_buf, args_offs[ai], args_lens[ai])
                            ai += 1
                        }
                        mut ei = 0
                        while ei < env_cnt {
                            hub_stack_set_env_bytes(
                                stack, r_idx,
                                env_buf, env_koffs[ei], env_klens[ei],
                                env_buf, env_voffs[ei], env_vlens[ei]
                            )
                            ei += 1
                        }
                    }
                }
            }
        } else {
            if jr_skip_value(src, r) == 0 { return -5 }
        }
    }
    return added
}

fn hub_topo_visit(stack: HubStack, idx: int, mut state: i64_buf, mut out: i64_buf, mut out_n: i64_buf) {
    if state[idx] != 0 { return }
    state[idx] = 1
    let base = idx * 24
    let deps_off = stack.res[base + 12]
    let deps_len = stack.res[base + 13]
    mut p = deps_off
    let end = deps_off + deps_len
    while p < end {
        let comma = u8_find_byte(stack.text, p, end, 44)
        mut seg_end = comma
        if comma < 0 || comma >= end { seg_end = end }
        let d_idx = hub_stack_find(stack, stack.text, p, seg_end - p)
        if d_idx >= 0 {
            hub_topo_visit(stack, d_idx, state, out, out_n)
        }
        p = seg_end + 1
    }
    state[idx] = 2
    out[out_n[0]] = idx
    out_n[0] = out_n[0] + 1
}

pub fn hub_stack_topo_sort(stack: HubStack, mut order_out: i64_buf) -> int {
    let cnt = stack.meta[0]
    mut state = i64_buf(32)
    mut out_n = i64_buf(2)
    mut i = 0
    while i < cnt {
        state[i] = 0
        i += 1
    }
    out_n[0] = 0
    mut k = 0
    while k < cnt {
        if state[k] == 0 {
            hub_topo_visit(stack, k, state, order_out, out_n)
        }
        k += 1
    }
    return out_n[0]
}

fn hub_pack_upper_bytes(mut out: u8_buf, pos: int, src: u8_buf, off: int, n: int) -> int {
    mut i = 0
    while i < n {
        mut ch = src[off + i]
        if ch >= 97 && ch <= 122 {
            ch -= 32
        } else if !((ch >= 65 && ch <= 90) || (ch >= 48 && ch <= 57)) {
            ch = 95
        }
        out[pos + i] = ch
        i += 1
    }
    return pos + n
}

fn hub_pack_kv_prefix_val(mut out: u8_buf, pos: int, key: str, val: str) -> int {
    let kl = len(key)
    let vl = len(val)
    mut p = pos
    u8_write_str(out, p, key); p += kl
    out[p] = 61; p += 1
    if vl > 0 { u8_write_str(out, p, val); p += vl }
    out[p] = 0; p += 1
    return p
}

pub fn hub_build_spawn_packed(stack: HubStack, idx: int, mut out: u8_buf, cap: int, mut argc_out: i64_buf) -> int {
    if idx < 0 || idx >= stack.meta[0] { return -1 }
    let base = idx * 24
    let a_off = stack.res[base + 4]
    let a_len = stack.res[base + 5]
    let argc = stack.res[base + 6]
    if a_len + 1024 > cap { return -1 }

    // Copy packed NUL-terminated argv[0..argc]
    buf_copy(out, 0, stack.text, a_off, a_len)
    mut pos = a_len
    argc_out[0] = argc

    // Copy custom env pairs (already NUL-terminated KEY=VAL\0)
    let e_off = stack.res[base + 14]
    let e_len = stack.res[base + 15]
    if e_len > 0 && pos + e_len + 512 <= cap {
        buf_copy(out, pos, stack.text, e_off, e_len)
        pos += e_len
    }

    // Standard PATH + Hub / OTEL vars
    pos = hub_pack_kv_prefix_val(out, pos, "PATH", "/usr/local/bin:/usr/bin:/bin")

    // OTEL_SERVICE_NAME=<name>
    let no = stack.res[base + 0]
    let nl = stack.res[base + 1]
    if pos + 19 + nl > cap { return -1 }
    u8_write_str(out, pos, "OTEL_SERVICE_NAME="); pos += 18
    buf_copy(out, pos, stack.text, no, nl); pos += nl
    out[pos] = 0; pos += 1

    // RUSH_HUB_URL, AIRBUG_HUB & standard OTLP/HTTP JSON env vars
    let hub_port = stack.meta[2]
    if hub_port > 0 && pos + 256 <= cap {
        u8_write_str(out, pos, "RUSH_HUB_URL=http://127.0.0.1:"); pos += 30
        pos += u8_write_int(out, pos, hub_port)
        out[pos] = 0; pos += 1

        u8_write_str(out, pos, "AIRBUG_HUB=http://127.0.0.1:"); pos += 28
        pos += u8_write_int(out, pos, hub_port)
        out[pos] = 0; pos += 1

        u8_write_str(out, pos, "OTEL_EXPORTER_OTLP_ENDPOINT=http://127.0.0.1:"); pos += 45
        pos += u8_write_int(out, pos, hub_port)
        out[pos] = 0; pos += 1

        pos = hub_pack_kv_prefix_val(out, pos, "OTEL_EXPORTER_OTLP_PROTOCOL", "http/json")

        u8_write_str(out, pos, "SENTRY_DSN=http://rush@127.0.0.1:"); pos += 33
        pos += u8_write_int(out, pos, hub_port)
        u8_write_str(out, pos, "/1"); pos += 2
        out[pos] = 0; pos += 1

        pos = hub_pack_kv_prefix_val(out, pos, "SENTRY_ENVIRONMENT", "local")
    }

    // Service discovery across all stack resources: SERVICES__<NAME>__<SCHEME> & CONNECTIONSTRINGS__<NAME>
    let cnt = stack.meta[0]
    mut peer = 0
    while peer < cnt {
        let pbase = peer * 24
        let pp = stack.res[pbase + 7]
        let pno = stack.res[pbase + 0]
        let pnl = stack.res[pbase + 1]
        if pp > 0 && pnl >= 0 && pnl <= (cap - pos) / 2 && pos + 2 * pnl + 128 <= cap {
            let sch = stack.res[pbase + 8]
            u8_write_str(out, pos, "SERVICES__"); pos += 10
            pos = hub_pack_upper_bytes(out, pos, stack.text, pno, pnl)
            if sch == 1 {
                u8_write_str(out, pos, "__HTTPS=https://127.0.0.1:"); pos += 26
            } else if sch == 2 {
                u8_write_str(out, pos, "__TCP=127.0.0.1:"); pos += 16
            } else {
                u8_write_str(out, pos, "__HTTP=http://127.0.0.1:"); pos += 24
            }
            pos += u8_write_int(out, pos, pp)
            out[pos] = 0; pos += 1

            u8_write_str(out, pos, "CONNECTIONSTRINGS__"); pos += 19
            pos = hub_pack_upper_bytes(out, pos, stack.text, pno, pnl)
            if sch == 1 {
                u8_write_str(out, pos, "=https://127.0.0.1:"); pos += 19
            } else if sch == 2 {
                u8_write_str(out, pos, "=127.0.0.1:"); pos += 11
            } else {
                u8_write_str(out, pos, "=http://127.0.0.1:"); pos += 18
            }
            pos += u8_write_int(out, pos, pp)
            out[pos] = 0; pos += 1
        }
        peer += 1
    }

    return pos
}

pub fn hub_healthcheck_tcp(port: int, timeout_ms: int) -> int {
    if port <= 0 { return 1 }
    let fd = io_net_dial("127.0.0.1", port, timeout_ms)
    if fd < 0 { return 0 }
    io_close(fd)
    return 1
}

pub fn hub_healthcheck_http(port: int, path_buf: u8_buf, path_off: int, path_len: int, timeout_ms: int) -> int {
    if port <= 0 || path_len < 0 || path_len > 400 || path_off < 0 || path_off > len(path_buf) || path_len > len(path_buf) - path_off { return 0 }
    mut pi = 0
    while pi < path_len {
        let ch = path_buf[path_off + pi] & 255
        if ch <= 32 || ch >= 127 { return 0 }
        pi += 1
    }
    let fd = io_net_dial("127.0.0.1", port, timeout_ms)
    if fd < 0 { return 0 }
    mut ok = 0
    region {
        mut req = u8_buf(512)
        mut p = u8_write_str(req, 0, "GET ")
        if path_len > 0 {
            buf_copy(req, p, path_buf, path_off, path_len)
            p += path_len
        } else {
            req[p] = 47 // '/'
            p += 1
        }
        p += u8_write_str(req, p, " HTTP/1.1")
        req[p] = 13; req[p + 1] = 10; p += 2
        p += u8_write_str(req, p, "Host: 127.0.0.1")
        req[p] = 13; req[p + 1] = 10; p += 2
        p += u8_write_str(req, p, "Connection: close")
        req[p] = 13; req[p + 1] = 10; p += 2
        req[p] = 13; req[p + 1] = 10; p += 2

        mut off = 0
        mut write_ok = 1
        while off < p {
            let wn = io_net_write(fd, req, off, p - off, timeout_ms)
            if wn <= 0 { write_ok = 0; break }
            off += wn
        }

        if write_ok != 0 {
            mut resp = u8_buf(256)
            let rn = io_net_read(fd, resp, 0, 255, timeout_ms)
            if rn >= 12 && u8_eq(resp, 0, 7, "HTTP/1.") != 0 && resp[8] == 32 && resp[9] == 50 {
                ok = 1
            }
        }
    }
    io_close(fd)
    return ok
}

pub fn hub_resource_start(mut stack: HubStack, idx: int) -> int {
    if idx < 0 || idx >= stack.meta[0] { return -1 }
    let base = idx * 24
    if stack.res[base + 18] == 1 { return 0 }

    mut argc_buf = i64_buf(2)
    let total = hub_build_spawn_packed(stack, idx, stack.scratch, 65536, argc_buf)
    if total <= 0 { return -2 }
    let proc = io_spawn(stack.scratch, total, argc_buf[0])
    if proc < 0 {
        stack.res[base + 18] = 3
        stack.res[base + 19] = 2
        return proc
    }
    stack.res[base + 16] = proc >> 32
    stack.res[base + 17] = proc & 4294967295
    stack.res[base + 18] = 1
    stack.res[base + 19] = 3
    stack.res[base + 20] = -1
    stack.res[base + 21] = io_now_ms()
    return 0
}

pub fn hub_resource_drain_logs(mut stack: HubStack, mut st: HubStore, idx: int, timeout_ms: int) -> int {
    if idx < 0 || idx >= stack.meta[0] { return 0 }
    let base = idx * 24
    let fd = stack.res[base + 17]
    if fd < 0 { return 0 }

    mut total_read = 0
    region {
        mut pfd = u8_buf(8)
        pfd[0] = fd & 255
        pfd[1] = (fd >> 8) & 255
        pfd[2] = (fd >> 16) & 255
        pfd[3] = (fd >> 24) & 255
        pfd[4] = 1 // POLLIN

        mut wait_ms = timeout_ms
        let stride = stack.meta[5]
        let log_base = idx * stride
        mut rounds = 0
        while rounds < 16 {
            pfd[6] = 0
            pfd[7] = 0
            let ready = io_poll(pfd, 1, wait_ms)
            wait_ms = 0
            if ready <= 0 { break }
            let nr = io_read(fd, stack.scratch, 0, 4096)
            if nr <= 0 { break }
            total_read += nr

            // Auto-ingest @@AIRBUG|* lines emitted to stdout/stderr
            hub_ingest_bytes(st, stack.scratch, 0, nr)

            // Append to per-resource 16 KiB console buffer
            mut used = stack.res[base + 22]
            if used + nr > stride {
                used = 0
            }
            mut copy_n = nr
            if copy_n > stride { copy_n = stride }
            buf_copy(stack.logs, log_base + used, stack.scratch, 0, copy_n)
            stack.res[base + 22] = used + copy_n

            mut i = 0
            while i < nr {
                if stack.scratch[i] == 10 {
                    stack.res[base + 23] = stack.res[base + 23] + 1
                }
                i += 1
            }
            rounds += 1
        }
    }
    return total_read
}

pub fn hub_resource_check_health(mut stack: HubStack, idx: int) -> int {
    let base = idx * 24
    if stack.res[base + 18] != 1 { return stack.res[base + 19] }
    let hc = stack.res[base + 9]
    let port = stack.res[base + 7]
    if hc == 2 && port > 0 {
        if hub_healthcheck_http(port, stack.text, stack.res[base + 10], stack.res[base + 11], 150) != 0 {
            stack.res[base + 19] = 1
        } else {
            stack.res[base + 19] = 2
        }
    } else if port > 0 || hc == 1 {
        if hub_healthcheck_tcp(port, 120) != 0 {
            stack.res[base + 19] = 1
        } else {
            stack.res[base + 19] = 3
        }
    } else {
        stack.res[base + 19] = 1
    }
    return stack.res[base + 19]
}

pub fn hub_resource_poll(mut stack: HubStack, mut st: HubStore, idx: int, drain_ms: int) -> int {
    if idx < 0 || idx >= stack.meta[0] { return -1 }
    hub_resource_drain_logs(stack, st, idx, drain_ms)
    let base = idx * 24
    let pid = stack.res[base + 16]
    if pid > 0 && stack.res[base + 18] == 1 {
        let wst = io_reap(pid, 0)
        if wst != -35 {
            hub_resource_drain_logs(stack, st, idx, 0)
            let fd = stack.res[base + 17]
            if fd >= 0 {
                io_close(fd)
                stack.res[base + 17] = -1
            }
            stack.res[base + 16] = 0
            mut code = 0
            if (wst & 127) == 0 {
                code = (wst >> 8) & 255
            } else {
                code = 128 + (wst & 127)
            }
            stack.res[base + 20] = code
            if code == 0 {
                stack.res[base + 18] = 2 // exited
            } else {
                stack.res[base + 18] = 3 // failed
            }
            stack.res[base + 19] = 2 // unhealthy/exited
        } else {
            hub_resource_check_health(stack, idx)
        }
    }
    return stack.res[base + 18]
}

pub fn hub_resource_stop(mut stack: HubStack, idx: int) -> int {
    if idx < 0 || idx >= stack.meta[0] { return -1 }
    let base = idx * 24
    let pid = stack.res[base + 16]
    if pid > 0 {
        io_reap(pid, 1)
        stack.res[base + 16] = 0
    }
    let fd = stack.res[base + 17]
    if fd >= 0 {
        io_close(fd)
        stack.res[base + 17] = -1
    }
    stack.res[base + 18] = 0
    stack.res[base + 19] = 4
    return 0
}

pub fn hub_resource_restart(mut stack: HubStack, idx: int) -> int {
    hub_resource_stop(stack, idx)
    return hub_resource_start(stack, idx)
}

pub fn hub_wait_healthy(mut stack: HubStack, mut st: HubStore, idx: int, timeout_ms: int) -> int {
    let deadline = io_now_ms() + timeout_ms
    while io_now_ms() <= deadline {
        let st_code = hub_resource_poll(stack, st, idx, 25)
        let base = idx * 24
        if st_code != 1 { return 0 }
        if stack.res[base + 19] == 1 { return 1 }
        io_sleep(20)
    }
    return 0
}

pub fn hub_stack_start_all(mut stack: HubStack, mut st: HubStore, wait_ms: int) -> int {
    mut order = i64_buf(32)
    let n = hub_stack_topo_sort(stack, order)
    mut started = 0
    mut i = 0
    while i < n {
        let idx = order[i]
        if hub_resource_start(stack, idx) == 0 {
            started += 1
            let base = idx * 24
            if stack.res[base + 7] > 0 || stack.res[base + 9] != 0 {
                hub_wait_healthy(stack, st, idx, wait_ms)
            }
        }
        i += 1
    }
    return started
}

pub fn hub_stack_stop_all(mut stack: HubStack) -> int {
    mut order = i64_buf(32)
    let n = hub_stack_topo_sort(stack, order)
    mut i = n - 1
    while i >= 0 {
        hub_resource_stop(stack, order[i])
        i -= 1
    }
    return 0
}

pub fn hub_stack_poll_all(mut stack: HubStack, mut st: HubStore) -> int {
    let n = stack.meta[0]
    mut i = 0
    while i < n {
        if stack.res[i * 24 + 18] == 1 {
            hub_resource_poll(stack, st, i, 0)
        }
        i += 1
    }
    return 0
}

pub fn hub_write_resources_json(stack: HubStack, mut w: JsonWriter) -> int {
    jw_reset(w)
    jw_begin_obj(w)
    jw_key_raw(w, "schema"); jw_str(w, "rush.stack/1")
    jw_key_raw(w, "hub_port"); jw_i64(w, stack.meta[2])
    jw_key_raw(w, "total"); jw_i64(w, stack.meta[0])
    jw_key_raw(w, "resources")
    jw_begin_arr(w)

    let cnt = stack.meta[0]
    mut i = 0
    while i < cnt {
        let base = i * 24
        let state = stack.res[base + 18]
        let health = stack.res[base + 19]
        let port = stack.res[base + 7]
        let sch = stack.res[base + 8]

        jw_begin_obj(w)
        jw_key_raw(w, "name"); jw_str_bytes(w, stack.text, stack.res[base + 0], stack.res[base + 1])
        let xbase = i * 4
        jw_key_raw(w, "description"); jw_str_bytes(w, stack.text, stack.extra[xbase + 0], stack.extra[xbase + 1])
        jw_key_raw(w, "icon"); jw_str_bytes(w, stack.text, stack.extra[xbase + 2], stack.extra[xbase + 3])
        jw_key_raw(w, "command"); jw_str_bytes(w, stack.text, stack.res[base + 2], stack.res[base + 3])
        jw_key_raw(w, "port"); jw_i64(w, port)
        jw_key_raw(w, "pid"); jw_i64(w, stack.res[base + 16])
        jw_key_raw(w, "exit_code"); jw_i64(w, stack.res[base + 20])
        jw_key_raw(w, "log_bytes"); jw_i64(w, stack.res[base + 22])
        jw_key_raw(w, "log_lines"); jw_i64(w, stack.res[base + 23])

        jw_key_raw(w, "state")
        if state == 1 { jw_str(w, "running") }
        else if state == 2 { jw_str(w, "exited") }
        else if state == 3 { jw_str(w, "failed") }
        else { jw_str(w, "stopped") }

        jw_key_raw(w, "health")
        if health == 1 { jw_str(w, "healthy") }
        else if health == 2 { jw_str(w, "unhealthy") }
        else if health == 3 { jw_str(w, "starting") }
        else if health == 4 { jw_str(w, "stopped") }
        else { jw_str(w, "unknown") }

        jw_key_raw(w, "endpoint")
        if port > 0 {
            mut epl = 0
            if sch == 1 { epl = u8_write_str(w.scratch, 0, "https://127.0.0.1:") }
            else if sch == 2 { epl = u8_write_str(w.scratch, 0, "tcp://127.0.0.1:") }
            else { epl = u8_write_str(w.scratch, 0, "http://127.0.0.1:") }
            epl += u8_write_int(w.scratch, epl, port)
            jw_str_bytes(w, w.scratch, 0, epl)
        } else {
            jw_null(w)
        }

        // depends_on array
        jw_key_raw(w, "depends_on")
        jw_begin_arr(w)
        mut dp = stack.res[base + 12]
        let dend = dp + stack.res[base + 13]
        while dp < dend {
            let comma = u8_find_byte(stack.text, dp, dend, 44)
            mut seg_end = comma
            if comma < 0 || comma >= dend { seg_end = dend }
            if seg_end > dp {
                jw_str_bytes(w, stack.text, dp, seg_end - dp)
            }
            dp = seg_end + 1
        }
        jw_end_arr(w)

        // masked_env object (custom env with secrets masked + OTEL_SERVICE_NAME)
        jw_key_raw(w, "masked_env")
        jw_begin_obj(w)
        jw_key_raw(w, "OTEL_SERVICE_NAME")
        jw_str_bytes(w, stack.text, stack.res[base + 0], stack.res[base + 1])
        mut ep_off = stack.res[base + 14]
        let ep_end = ep_off + stack.res[base + 15]
        while ep_off < ep_end {
            let nul = u8_find_byte(stack.text, ep_off, ep_end, 0)
            mut pair_end = nul
            if nul < 0 || nul >= ep_end { pair_end = ep_end }
            let eqp = u8_find_byte(stack.text, ep_off, pair_end, 61)
            if eqp > ep_off && eqp < pair_end {
                let klen = eqp - ep_off
                let voff = eqp + 1
                let vlen = pair_end - voff
                jw_key_bytes(w, stack.text, ep_off, klen)
                if hub_is_secret_key(stack.text, ep_off, klen) != 0 || hub_is_secret_value(stack.text, voff, vlen) != 0 {
                    jw_str(w, "***MASKED***")
                } else {
                    jw_str_bytes(w, stack.text, voff, vlen)
                }
            }
            ep_off = pair_end + 1
        }
        jw_end_obj(w)

        jw_end_obj(w)
        i += 1
    }

    jw_end_arr(w)
    jw_end_obj(w)
    return jw_err(w)
}

pub fn hub_write_resource_logs_json(stack: HubStack, idx: int, mut w: JsonWriter) -> int {
    jw_reset(w)
    if idx < 0 || idx >= stack.meta[0] {
        jw_begin_obj(w)
        jw_key_raw(w, "ok"); jw_bool(w, 0)
        jw_key_raw(w, "error"); jw_str(w, "resource not found")
        jw_end_obj(w)
        return jw_err(w)
    }
    let base = idx * 24
    let used = stack.res[base + 22]
    let log_base = idx * stack.meta[5]
    jw_begin_obj(w)
    jw_key_raw(w, "ok"); jw_bool(w, 1)
    jw_key_raw(w, "name"); jw_str_bytes(w, stack.text, stack.res[base + 0], stack.res[base + 1])
    jw_key_raw(w, "lines"); jw_i64(w, stack.res[base + 23])
    jw_key_raw(w, "output"); jw_str_bytes(w, stack.logs, log_base, used)
    jw_end_obj(w)
    return jw_err(w)
}
