// Safety & Contracts CLI and helpers:
//   - Trustless proof certificate cache (.rush/proofs/cache.bin), always re-verified by cert.r
//   - `rush prove [FILE] [NAME] [--all] [--json]`
//   - `rush rights [FILE] [--json]`
//   - `rush audit [FILE] [--all] [--json]`
//   - `rush contracts lock [FILE]` and `rush check --contracts [FILE]`
//   - `--rights-file` loader for ~/.config/rush/rights.toml

// ---- proof certificate cache ----------------------------------------------------------------------------------------------------

fn proof_cache_dir(j: Job, mut out: Bytes) {
    if j.root.n > 0 { put_slice(out, j.root.d, 0, j.root.n) }
    put_str(out, ".rush/proofs")
}

fn proof_cache_path(j: Job) -> Bytes {
    mut p = bytes_new(j.root.n + 64)
    proof_cache_dir(j, p)
    put_str(p, "/cache.bin")
    return p
}

fn sf_mkdir(mut h: Host, path: Bytes) {
    mut z = bytes_new(path.n + 2)
    put_slice(z, path.d, 0, path.n)
    put(z, 0)
    host_c(h, "mkdir", host_addr(z.d), 448, 0, 0)
}

fn proof_cache_load(r: Rush, mut j: Job, mut o: Ob) {
    if (r.safety & SF_NO_CACHE()) != 0 { return }
    let p = proof_cache_path(j)
    let data = file_bytes(j.h, p)
    if data.n >= 0 { proofs_load(o, data) } else { proofs_load(o, bytes_new(8)) }
}

fn proof_cache_save(r: Rush, mut j: Job, mut o: Ob) {
    if (r.safety & SF_NO_CACHE()) != 0 || !o.p.ce.past.on || o.p.ce.past.lost == 0 { return }
    mut d1 = bytes_new(j.root.n + 16)
    if j.root.n > 0 { put_slice(d1, j.root.d, 0, j.root.n) }
    put_str(d1, ".rush")
    sf_mkdir(j.h, d1)
    mut d2 = bytes_new(j.root.n + 32)
    proof_cache_dir(j, d2)
    sf_mkdir(j.h, d2)
    mut out = bytes_new(4096)
    proofs_save(o, out)
    if out.n > 0 { file_write(j.h, proof_cache_path(j), out, 420) }
}

// ---- shared helpers -------------------------------------------------------------------------------------------------------------

fn sf_buf_eq(a: Bytes, b: Bytes) -> bool {
    if a.n != b.n { return false }
    for i in irange(0, a.n) { if a.d[i] != b.d[i] { return false } }
    return true
}

fn sf_has_bytes(hay: Bytes, needle: str) -> bool {
    let m = len(needle)
    if m == 0 { return true }
    if hay.n < m { return false }
    for i in irange(0, hay.n - m + 1) {
        mut same = true
        for j in irange(0, m) { if hay.d[i + j] != needle[j] { same = false ; break } }
        if same { return true }
    }
    return false
}

fn sf_starts(hay: Bytes, prefix: str) -> bool {
    let m = len(prefix)
    if hay.n < m { return false }
    for i in irange(0, m) { if hay.d[i] != prefix[i] { return false } }
    return true
}

fn sf_trim_into(src: u8_buf, from: int, to: int, mut out: Bytes) {
    mut a = from
    mut b = to
    while a < b && src[a] <= 32 { a += 1 }
    while b > a && src[b - 1] <= 32 { b -= 1 }
    // Collapse internal whitespace outside quotes into single spaces
    mut in_str = false
    mut esc = false
    mut space = false
    for i in irange(a, b) {
        let c = src[i]
        if in_str {
            put(out, c)
            if esc { esc = false }
            else if c == 92 { esc = true }
            else if c == 34 { in_str = false }
        } else if c <= 32 {
            space = true
        } else {
            if space { put(out, 32) ; space = false }
            put(out, c)
            if c == 34 { in_str = true }
        }
    }
}

fn sf_put_effect_word(mut o: Bytes, bit: int) {
    mut k = 0
    mut b = bit
    while b > 1 { b = b >> 1 ; k += 1 }
    let s = effect_words()
    mut i = 0
    while k > 0 && i < len(s) { if s[i] == 32 { k -= 1 } ; i += 1 }
    while i < len(s) && s[i] != 32 { put(o, s[i]) ; i += 1 }
}

fn sf_right_text(mut f: Front, d: int, bit: int, kind: int, val: int, mut out: Bytes) {
    sf_put_effect_word(out, bit)
    if kind == RT_TEXT() && val != 0 {
        put(out, 58)
        put_name(out, f.nm, val)
    } else if kind == RT_PARAM() && d > 0 {
        put(out, 40)
        put_str(out, "param ")
        let p = val & 1023
        if p < info(f, d, I_NPAR()) { put_name(out, f.nm, f.ast.a.d[param_node(f, d, p)]) } else { put_int(out, p) }
        put(out, 41)
    } else if kind == RT_OPEN() {
        put_str(out, ":<computed>")
    }
}

fn sf_has_line(list: Bytes, item: Bytes) -> bool {
    mut from = 0
    for i in irange(0, list.n) {
        if list.d[i] == 10 {
            if i - from == item.n {
                mut same = true
                for k in irange(0, item.n) { if list.d[from + k] != item.d[k] { same = false ; break } }
                if same { return true }
            }
            from = i + 1
        }
    }
    return false
}

fn sf_add_unique(mut list: Bytes, item: Bytes) {
    if item.n == 0 || sf_has_line(list, item) { return }
    put_slice(list, item.d, 0, item.n)
    put(list, 10)
}

fn sf_decl_full(mut f: Front, d: int, mut out: Bytes) {
    let own = f.de.own.d[d]
    if own != 0 {
        if f.de.kind.d[own] == D_IMPL() { type_text(f, info(f, own, I_SELF()), out) }
        else { put_name(out, f.nm, f.de.name.d[own]) }
        put(out, 46)
    }
    put_name(out, f.nm, f.de.name.d[d])
}

fn sf_is_user_fn(f: Front, d: int, all: bool) -> bool {
    let k = f.de.kind.d[d]
    if k != D_FN() && k != D_TEST() && k != D_BENCH() { return false }
    if !all && pkg_of(f, d) != 0 { return false }
    return f.de.state.d[d] >= 4 && dec(f.ast, f.de.node.d[d], R_BODY()) != 0
}

fn sf_node_spot(f: Front, n: int, mut out: Bytes) {
    put_place(out, f, f.ast.at.d[n], 0 - 1)
}

fn sf_decl_spot(f: Front, d: int, mut out: Bytes) {
    put_place(out, f, f.ast.at.d[f.de.node.d[d]], 0 - 1)
}

fn sf_attr_text(f: Front, d: int, attr_id: int, mut out: Bytes) {
    let a = attr_find(f, d, word(f, WD_ATTR() + attr_id))
    if a == 0 { return }
    let list = f.ast.b.d[a]
    if list_len(f.ast, list) == 0 { return }
    let w = f.ast.a.d[list_at(f.ast, list, 0)]
    if f.ast.k.d[w] == N_STR() { put_slice(out, f.src.lits.d, f.ast.a.d[w], f.ast.b.d[w]) }
}

fn sf_decl_flags(f: Front, d: int, mut out: Bytes) {
    let fl = dec(f.ast, f.de.node.d[d], R_FLAGS())
    if (fl & RF_PROVE()) != 0 { if out.n > 0 { put(out, 32) } ; put_str(out, "prove") }
    if (fl & RF_NOTRAP()) != 0 { if out.n > 0 { put(out, 32) } ; put_str(out, "notrap") }
    if (fl & RF_TOTAL()) != 0 { if out.n > 0 { put(out, 32) } ; put_str(out, "total") }
    if (fl & RF_NOALLOC()) != 0 { if out.n > 0 { put(out, 32) } ; put_str(out, "noalloc") }
    if (fl & RF_LEMMA()) != 0 { if out.n > 0 { put(out, 32) } ; put_str(out, "lemma") }
}

// ---- `rush prove [FILE] [NAME] [--all] [--json]` -------------------------------------------------------------------------------

fn rush_prove_cmd(r: Rush, mut j: Job) -> int {
    mut f = job_front(j, if r.all { 2 } else { 0 })
    if f.dg.errors.n > 0 {
        rush_tell(r, j, f, 2, false)
        return 1
    }
    mut o = ob_new(f)
    proof_cache_load(r, j, o)
    proofs_want(o, true)
    mut filter = bytes_new(64)
    if r.files.n > 1 { filter = arg_bytes(r.files.d[1]) }
    mut tot_p = 0
    mut tot_k = 0
    mut tot_o = 0
    mut tot_r = 0
    mut tot_t = 0
    mut out = bytes_new(4096)
    if r.json { j_obj(out) ; j_key(out, "functions") ; j_arr(out) }
    for d in irange(1, f.de.kind.n) {
        if !sf_is_user_fn(f, d, r.all) { continue }
        mut fn_name = bytes_new(64)
        sf_decl_full(f, d, fn_name)
        if filter.n > 0 && !name_has_bytes(fn_name, filter) { continue }
        let from = o.go.key.n
        prove_body(f, o, d)
        mut cp = 0
        mut ck = 0
        mut co = 0
        mut cr = 0
        mut ct = 0
        for i in irange(from, o.go.key.n) {
            let v = o.go.val.d[i]
            if v == OUT_PROVED() || v == OUT_IF() { cp += 1 }
            else if v == OUT_KEPT() { ck += 1 }
            else if v == OUT_OPEN() { co += 1 }
            else if v == OUT_REFUTED() { cr += 1 }
            else if v == OUT_TRUSTED() { ct += 1 }
        }
        tot_p += cp ; tot_k += ck ; tot_o += co ; tot_r += cr ; tot_t += ct
        if r.json {
            j_obj(out)
            j_kall(out, "name", fn_name)
            j_kint(out, "proved", cp)
            j_kint(out, "kept", ck)
            j_kint(out, "open", co)
            j_kint(out, "refuted", cr)
            j_kint(out, "trusted", ct)
            j_key(out, "goals")
            j_arr(out)
            for i2 in irange(from, o.go.key.n) {
                let v2 = o.go.val.d[i2]
                if v2 == OUT_PROVED() || v2 == OUT_IF() || v2 == OUT_TRUSTED() { continue }
                let n2 = o.go.key.d[i2] / 32
                let k2 = o.go.key.d[i2] & 31
                let g2 = o.go.who.d[i2]
                mut spot = bytes_new(64)
                sf_node_spot(f, n2, spot)
                mut expr = bytes_new(128)
                obs_piece(expr, f, n2)
                j_obj(out)
                j_kstr(out, "outcome", outcome_word(v2))
                j_kstr(out, "kind", go_word(k2))
                j_kall(out, "at", spot)
                j_kall(out, "expr", expr)
                if g2 >= 0 {
                    mut hint = bytes_new(128)
                    let hk = er_hint(f, o, g2, hint)
                    if hk > 0 {
                        mut hf = bytes_new(160)
                        put_str(hf, if hk == 1 { "requires " } else { "invariant " })
                        put_slice(hf, hint.d, 0, hint.n)
                        j_kall(out, "hint", hf)
                    }
                }
                j_end(out)
            }
            j_shut(out)
            j_end(out)
        } else {
            put_slice(out, fn_name.d, 0, fn_name.n)
            put_str(out, ": proved ") ; put_int(out, cp)
            if ck > 0 { put_str(out, ", kept ") ; put_int(out, ck) }
            if co > 0 { put_str(out, ", open ") ; put_int(out, co) }
            if cr > 0 { put_str(out, ", refuted ") ; put_int(out, cr) }
            if ct > 0 { put_str(out, ", trusted ") ; put_int(out, ct) }
            put(out, 10)
            for i3 in irange(from, o.go.key.n) {
                let v3 = o.go.val.d[i3]
                if v3 == OUT_PROVED() || v3 == OUT_IF() || v3 == OUT_TRUSTED() { continue }
                let n3 = o.go.key.d[i3] / 32
                let k3 = o.go.key.d[i3] & 31
                let g3 = o.go.who.d[i3]
                put_str(out, "  line ") ; put_int(out, line_of(f, f.ast.at.d[n3]))
                put(out, 32) ; put_str(out, outcome_word(v3))
                put(out, 32) ; put_str(out, go_word(k3))
                put(out, 32) ; obs_piece(out, f, n3)
                put(out, 10)
                if g3 >= 0 {
                    mut hint3 = bytes_new(128)
                    let hk3 = er_hint(f, o, g3, hint3)
                    if hk3 > 0 {
                        put_str(out, if hk3 == 1 { "    try: requires " } else { "    try: invariant " })
                        put_slice(out, hint3.d, 0, hint3.n)
                        put(out, 10)
                    }
                }
            }
        }
    }
    proof_cache_save(r, j, o)
    say_end(f)
    if r.json {
        j_shut(out)
        j_kint(out, "proved", tot_p)
        j_kint(out, "kept", tot_k)
        j_kint(out, "open", tot_o)
        j_kint(out, "refuted", tot_r)
        j_kint(out, "trusted", tot_t)
        j_kint(out, "cache_hits", o.p.ce.past.hits)
        j_kint(out, "cache_misses", o.p.ce.past.lost)
        j_end(out)
        put(out, 10)
    } else {
        put_str(out, "total: proved ") ; put_int(out, tot_p)
        put_str(out, ", kept ") ; put_int(out, tot_k)
        put_str(out, ", open ") ; put_int(out, tot_o)
        put_str(out, ", refuted ") ; put_int(out, tot_r)
        put_str(out, ", trusted ") ; put_int(out, tot_t)
        if o.p.ce.past.on {
            put_str(out, " (cache hits ") ; put_int(out, o.p.ce.past.hits)
            put_str(out, ", computed ") ; put_int(out, o.p.ce.past.lost)
            put(out, 41)
        }
        put(out, 10)
    }
    write_out(1, out)
    rush_times(r, j)
    return if tot_r > 0 || f.dg.errors.n > 0 { 1 } else { 0 }
}

fn name_has_bytes(hay: Bytes, part: Bytes) -> bool {
    if part.n == 0 { return true }
    if hay.n < part.n { return false }
    for i in irange(0, hay.n - part.n + 1) {
        mut same = true
        for k in irange(0, part.n) { if hay.d[i + k] != part.d[k] { same = false ; break } }
        if same { return true }
    }
    return false
}

// ---- `rush rights [FILE] [--json]` ---------------------------------------------------------------------------------------------

fn sf_collect_rights(mut f: Front, mut unique: Bytes, mut fns_out: Bytes, as_json: bool) {
    mut first_fn = true
    for d in irange(1, f.de.kind.n) {
        if f.de.kind.d[d] != D_FN() || pkg_of(f, d) != 0 { continue }
        let at = info(f, d, I_RIGHTS())
        let eff = info(f, d, I_EFFECTS())
        if at == 0 && (eff & EF_OUTER()) == 0 { continue }
        mut fn_name = bytes_new(64)
        sf_decl_full(f, d, fn_name)
        mut list = bytes_new(256)
        if at > 0 {
            let count = f.de.pool.d[at]
            for i in irange(0, count) {
                let p = at + 1 + 4 * i
                let bit = f.de.pool.d[p]
                let kind = f.de.pool.d[p + 1]
                let val = f.de.pool.d[p + 2]
                if !outer_bit(bit) { continue }
                mut one = bytes_new(128)
                sf_right_text(f, d, bit, kind, val, one)
                sf_add_unique(list, one)
                if kind == RT_TEXT() || kind == RT_ALL() { sf_add_unique(unique, one) }
                else {
                    mut kw = bytes_new(32)
                    sf_put_effect_word(kw, bit)
                    sf_add_unique(unique, kw)
                }
            }
        }
        if list.n == 0 { continue }
        if as_json {
            j_obj(fns_out)
            j_kall(fns_out, "name", fn_name)
            j_key(fns_out, "rights")
            j_arr(fns_out)
            sf_put_json_lines(fns_out, list)
            j_shut(fns_out)
            j_end(fns_out)
        } else {
            if !first_fn { }
            first_fn = false
            put_str(fns_out, "  ")
            put_slice(fns_out, fn_name.d, 0, fn_name.n)
            put_str(fns_out, ": ")
            sf_put_csv_lines(fns_out, list)
            put(fns_out, 10)
        }
    }
}

fn sf_put_json_lines(mut o: Bytes, lines: Bytes) {
    mut from = 0
    for i in irange(0, lines.n) {
        if lines.d[i] == 10 {
            if i > from {
                mut tmp = bytes_new(i - from)
                put_slice(tmp, lines.d, from, i - from)
                j_all(o, tmp)
            }
            from = i + 1
        }
    }
}

fn sf_put_csv_lines(mut o: Bytes, lines: Bytes) {
    mut from = 0
    mut first = true
    for i in irange(0, lines.n) {
        if lines.d[i] == 10 {
            if i > from {
                if !first { put_str(o, ", ") }
                first = false
                put_slice(o, lines.d, from, i - from)
            }
            from = i + 1
        }
    }
}

fn sf_put_allow_cmd(mut o: Bytes, unique: Bytes) {
    put_str(o, "--allow ")
    mut from = 0
    mut first = true
    for i in irange(0, unique.n) {
        if unique.d[i] == 10 {
            if i > from {
                if !first { put_str(o, " --allow ") }
                first = false
                put_slice(o, unique.d, from, i - from)
            }
            from = i + 1
        }
    }
}

fn rush_rights_cmd(r: Rush, mut j: Job) -> int {
    mut f = job_front(j, 0)
    if f.dg.errors.n > 0 { rush_tell(r, j, f, 2, false) ; return 1 }
    mut unique = bytes_new(512)
    mut fns_out = bytes_new(1024)
    if r.json { j_arr(fns_out) }
    sf_collect_rights(f, unique, fns_out, r.json)
    if r.json { j_shut(fns_out) }
    mut out = bytes_new(1024)
    if r.json {
        j_obj(out)
        j_key(out, "rights")
        j_arr(out)
        sf_put_json_lines(out, unique)
        j_shut(out)
        j_key(out, "functions")
        put_slice(out, fns_out.d, 0, fns_out.n)
        j_end(out)
        put(out, 10)
    } else {
        if unique.n == 0 {
            put_str(out, "rights: none (pure program)") ; put(out, 10)
        } else {
            put_str(out, "rights:") ; put(out, 10)
            put_slice(out, fns_out.d, 0, fns_out.n)
            put_str(out, "run with: ")
            sf_put_allow_cmd(out, unique)
            put(out, 10)
        }
    }
    write_out(1, out)
    rush_times(r, j)
    return 0
}

// ---- `rush audit [FILE] [--all] [--json]` --------------------------------------------------------------------------------------

fn sf_is_expose_call(f: Front, n: int, holder: int) -> bool {
    if f.ast.k.d[n] != N_CALL() || rk(f.ast.rf.d[n]) != RK_METHOD() { return false }
    let d = rnum(f.ast.rf.d[n])
    if d <= 0 || !name_is(f.nm, f.de.name.d[d], "expose") { return false }
    return holder == 0 || f.de.mod.d[d] == f.de.mod.d[holder]
}

fn sf_is_ptr_use(f: Front, n: int) -> bool {
    let k = f.ast.k.d[n]
    if k == N_NAME() || k == N_FIELD() {
        let r = f.ast.rf.d[n]
        if rk(r) == RK_DECL() {
            let d = rnum(r)
            if pkg_of(f, d) == 1 && name_is(f.nm, f.de.name.d[d], "Ptr") { return true }
        }
    }
    return false
}

fn rush_audit_cmd(r: Rush, mut j: Job) -> int {
    mut f = job_front(j, if r.all { 2 } else { 0 })
    if f.dg.errors.n > 0 { rush_tell(r, j, f, 2, false) ; return 1 }
    mut holder = 0
    for h in irange(1, f.de.kind.n) {
        if f.de.kind.d[h] == D_STRUCT() && pkg_of(f, h) == 1 && name_is(f.nm, f.de.name.d[h], "Secret") { holder = h }
    }
    mut trusted_b = bytes_new(512)
    mut extern_b = bytes_new(512)
    mut vartime_b = bytes_new(512)
    mut expose_b = bytes_new(512)
    mut promised_b = bytes_new(512)
    mut ptr_count = 0
    mut trusted_n = 0
    mut extern_n = 0
    mut vartime_n = 0
    mut expose_n = 0
    mut promised_n = 0
    if r.json { j_arr(trusted_b) ; j_arr(extern_b) ; j_arr(vartime_b) ; j_arr(expose_b) ; j_arr(promised_b) }

    for d in irange(1, f.de.kind.n) {
        if !r.all && pkg_of(f, d) != 0 { continue }
        let k = f.de.kind.d[d]
        if k != D_FN() && k != D_STRUCT() { continue }
        mut nm = bytes_new(64)
        sf_decl_full(f, d, nm)
        mut spot = bytes_new(64)
        sf_decl_spot(f, d, spot)
        if has_flag(f, d, DF_TRUSTED()) {
            trusted_n += 1
            mut reason = bytes_new(128)
            sf_attr_text(f, d, AT_TRUSTED(), reason)
            if r.json { j_obj(trusted_b) ; j_kall(trusted_b, "name", nm) ; j_kall(trusted_b, "at", spot) ; j_kall(trusted_b, "reason", reason) ; j_end(trusted_b) }
            else { put_str(trusted_b, "  ") ; put_slice(trusted_b, nm.d, 0, nm.n) ; put_str(trusted_b, " (") ; put_slice(trusted_b, spot.d, 0, spot.n) ; put_str(trusted_b, "): ") ; put_slice(trusted_b, reason.d, 0, reason.n) ; put(trusted_b, 10) }
        }
        if k == D_FN() && dec_has(f.ast, f.de.node.d[d], RF_EXTERN()) {
            extern_n += 1
            if r.json { j_obj(extern_b) ; j_kall(extern_b, "name", nm) ; j_kall(extern_b, "at", spot) ; j_end(extern_b) }
            else { put_str(extern_b, "  ") ; put_slice(extern_b, nm.d, 0, nm.n) ; put_str(extern_b, " (") ; put_slice(extern_b, spot.d, 0, spot.n) ; put(extern_b, 41) ; put(extern_b, 10) }
        }
        if has_flag(f, d, DF_VARTIME()) {
            vartime_n += 1
            mut vreason = bytes_new(128)
            sf_attr_text(f, d, AT_VARTIME(), vreason)
            if r.json { j_obj(vartime_b) ; j_kall(vartime_b, "name", nm) ; j_kall(vartime_b, "at", spot) ; j_kall(vartime_b, "reason", vreason) ; j_end(vartime_b) }
            else { put_str(vartime_b, "  ") ; put_slice(vartime_b, nm.d, 0, nm.n) ; put_str(vartime_b, " (") ; put_slice(vartime_b, spot.d, 0, spot.n) ; put_str(vartime_b, "): ") ; put_slice(vartime_b, vreason.d, 0, vreason.n) ; put(vartime_b, 10) }
        }
        if k == D_FN() {
            mut fls = bytes_new(64)
            sf_decl_flags(f, d, fls)
            if fls.n > 0 {
                promised_n += 1
                if r.json { j_obj(promised_b) ; j_kall(promised_b, "name", nm) ; j_kall(promised_b, "flags", fls) ; j_end(promised_b) }
                else { put_str(promised_b, "  ") ; put_slice(promised_b, nm.d, 0, nm.n) ; put_str(promised_b, " [") ; put_slice(promised_b, fls.d, 0, fls.n) ; put(promised_b, 93) ; put(promised_b, 10) }
            }
        }
    }
    for n in irange(f.src.own, f.ast.k.n) {
        if sf_is_ptr_use(f, n) { ptr_count += 1 }
        if sf_is_expose_call(f, n, holder) {
            let file = file_of(f, f.ast.at.d[n])
            if !r.all && !sec_file_mine(f, file) { continue }
            expose_n += 1
            mut es = bytes_new(64)
            sf_node_spot(f, n, es)
            if r.json { j_obj(expose_b) ; j_kall(expose_b, "at", es) ; j_end(expose_b) }
            else { put_str(expose_b, "  ") ; put_slice(expose_b, es.d, 0, es.n) ; put(expose_b, 10) }
        }
    }
    mut unique = bytes_new(512)
    mut rfn = bytes_new(512)
    if r.json { j_arr(rfn) }
    sf_collect_rights(f, unique, rfn, r.json)
    if r.json { j_shut(rfn) ; j_shut(trusted_b) ; j_shut(extern_b) ; j_shut(vartime_b) ; j_shut(expose_b) ; j_shut(promised_b) }

    mut out = bytes_new(2048)
    if r.json {
        j_obj(out)
        j_key(out, "trusted") ; put_slice(out, trusted_b.d, 0, trusted_b.n)
        j_key(out, "extern") ; put_slice(out, extern_b.d, 0, extern_b.n)
        j_key(out, "variable_time") ; put_slice(out, vartime_b.d, 0, vartime_b.n)
        j_key(out, "secret_expose") ; put_slice(out, expose_b.d, 0, expose_b.n)
        j_kint(out, "ptr_uses", ptr_count)
        j_key(out, "promised") ; put_slice(out, promised_b.d, 0, promised_b.n)
        j_key(out, "rights") ; j_arr(out) ; sf_put_json_lines(out, unique) ; j_shut(out)
        j_end(out)
        put(out, 10)
    } else {
        put_str(out, "audit:") ; put(out, 10)
        put_str(out, "  @trusted: ") ; put_int(out, trusted_n) ; put(out, 10) ; put_slice(out, trusted_b.d, 0, trusted_b.n)
        put_str(out, "  extern fn: ") ; put_int(out, extern_n) ; put(out, 10) ; put_slice(out, extern_b.d, 0, extern_b.n)
        put_str(out, "  @variable_time: ") ; put_int(out, vartime_n) ; put(out, 10) ; put_slice(out, vartime_b.d, 0, vartime_b.n)
        put_str(out, "  Secret.expose(): ") ; put_int(out, expose_n) ; put(out, 10) ; put_slice(out, expose_b.d, 0, expose_b.n)
        put_str(out, "  Ptr uses: ") ; put_int(out, ptr_count) ; put(out, 10)
        put_str(out, "  promised (prove/notrap/total/noalloc): ") ; put_int(out, promised_n) ; put(out, 10) ; put_slice(out, promised_b.d, 0, promised_b.n)
        put_str(out, "  rights: ")
        if unique.n == 0 { put_str(out, "none") ; put(out, 10) } else { sf_put_csv_lines(out, unique) ; put(out, 10) }
    }
    write_out(1, out)
    rush_times(r, j)
    return 0
}

// ---- `rush contracts lock` & `rush check --contracts` ---------------------------------------------------------------------------

struct ContractItem {
    is_struct: bool,
    name: Bytes,
    flags: Bytes,
    uses: Bytes,       // newline-separated normalized rights, or "none\n", or "open\n"
    reqs: Bytes,       // newline-separated normalized requires clauses
    enss: Bytes,       // newline-separated normalized ensures / invariant clauses
    decl: int          // declaration id in current Front (0 if loaded from lock)
}

fn contracts_lock_path(j: Job) -> Bytes {
    mut p = bytes_new(j.root.n + 32)
    if j.root.n > 0 { put_slice(p, j.root.d, 0, j.root.n) }
    put_str(p, "contracts.lock")
    return p
}

fn ct_read_decl(mut f: Front, d: int, mut out: Bytes) {
    let k = f.de.kind.d[d]
    let node = f.de.node.d[d]
    let list = dec(f.ast, node, R_CLAUSES())
    mut fl = bytes_new(64)
    if k == D_FN() { sf_decl_flags(f, d, fl) }
    mut has_clauses = fl.n > 0
    for i in irange(0, list_len(f.ast, list)) {
        let a = f.ast.a.d[list_at(f.ast, list, i)]
        if a == CL_REQUIRES() || a == CL_ENSURES() || a == CL_INVARIANT() || a == CL_USES() { has_clauses = true }
    }
    let is_pub = (dec(f.ast, node, R_FLAGS()) & RF_PUB()) != 0
    if !has_clauses && !(k == D_FN() && is_pub) { return }
    mut nm = bytes_new(64)
    sf_decl_full(f, d, nm)
    if k == D_STRUCT() { put_str(out, "struct ") } else { put_str(out, "fn ") }
    put_slice(out, nm.d, 0, nm.n)
    put(out, 10)
    if k == D_FN() {
        put_str(out, "  flags ")
        put_slice(out, fl.d, 0, fl.n)
        put(out, 10)
        let ucl = clause_uses(f, d)
        if ucl != 0 {
            let ulist = f.ast.c.d[ucl]
            if list_len(f.ast, ulist) == 0 {
                put_str(out, "  uses none") ; put(out, 10)
            } else {
                for i2 in irange(0, list_len(f.ast, ulist)) {
                    let up = list_at(f.ast, ulist, i2)
                    put_str(out, "  uses ")
                    sf_trim_into(f.src.text.d, f.ast.at.d[up], f.ast.to.d[up], out)
                    put(out, 10)
                }
            }
        }
        for i3 in irange(0, list_len(f.ast, list)) {
            let c = list_at(f.ast, list, i3)
            if f.ast.a.d[c] == CL_REQUIRES() {
                let e = f.ast.c.d[c]
                put_str(out, "  requires ")
                sf_trim_into(f.src.text.d, f.ast.at.d[e], f.ast.to.d[e], out)
                put(out, 10)
            }
        }
        for i4 in irange(0, list_len(f.ast, list)) {
            let c2 = list_at(f.ast, list, i4)
            if f.ast.a.d[c2] == CL_ENSURES() {
                let e2 = f.ast.c.d[c2]
                put_str(out, "  ensures ")
                sf_trim_into(f.src.text.d, f.ast.at.d[e2], f.ast.to.d[e2], out)
                put(out, 10)
            }
        }
    } else {
        for i5 in irange(0, list_len(f.ast, list)) {
            let c3 = list_at(f.ast, list, i5)
            if f.ast.a.d[c3] == CL_INVARIANT() {
                let e3 = f.ast.c.d[c3]
                put_str(out, "  invariant ")
                sf_trim_into(f.src.text.d, f.ast.at.d[e3], f.ast.to.d[e3], out)
                put(out, 10)
            }
        }
    }
}

fn ct_build_text(mut f: Front, mut out: Bytes) -> int {
    mut count = 0
    for d in irange(1, f.de.kind.n) {
        if pkg_of(f, d) != 0 { continue }
        let k = f.de.kind.d[d]
        if k != D_FN() && k != D_STRUCT() { continue }
        let before = out.n
        ct_read_decl(f, d, out)
        if out.n > before { count += 1 }
    }
    return count
}

fn rush_contracts_cmd(r: Rush, mut j: Job) -> int {
    mut f = job_front(j, 0)
    if f.dg.errors.n > 0 { rush_tell(r, j, f, 2, false) ; return 1 }
    mut text = bytes_new(2048)
    let count = ct_build_text(f, text)
    let lock_p = contracts_lock_path(j)
    let rc = file_write(j.h, lock_p, text, 420)
    if rc != 0 {
        mut e2 = bytes_new(128)
        put_str(e2, "error: cannot write contracts.lock") ; put(e2, 10)
        write_out(2, e2)
        return 1
    }
    mut msg = bytes_new(128)
    put_str(msg, "locked ") ; put_int(msg, count) ; put_str(msg, " contract(s) to ")
    put_slice(msg, lock_p.d, 0, lock_p.n) ; put(msg, 10)
    write_out(1, msg)
    return 0
}

// Extract section for `header` (e.g. "fn foo\n") from lock text. Returns false if missing.
fn ct_find_block(text: Bytes, header: Bytes, mut out: Bytes) -> bool {
    out.n = 0
    mut i = 0
    while i < text.n {
        mut end = i
        while end < text.n && text.d[end] != 10 { end += 1 }
        if end - i == header.n {
            mut same = true
            for k in irange(0, header.n) { if text.d[i + k] != header.d[k] { same = false ; break } }
            if same {
                mut p = end + 1
                while p < text.n && (text.d[p] == 32 || text.d[p] == 9) {
                    mut q = p
                    while q < text.n && text.d[q] != 10 { q += 1 }
                    put_slice(out, text.d, p, q - p)
                    put(out, 10)
                    p = q + 1
                }
                return true
            }
        }
        i = end + 1
    }
    return false
}

// Collect lines in block starting with prefix (e.g. "  requires "), stripped of prefix
fn ct_lines_of(block: Bytes, prefix: str, mut out: Bytes) {
    out.n = 0
    let m = len(prefix)
    mut from = 0
    for i in irange(0, block.n) {
        if block.d[i] == 10 {
            if i - from >= m {
                mut same = true
                for k in irange(0, m) { if block.d[from + k] != prefix[k] { same = false ; break } }
                if same {
                    put_slice(out, block.d, from + m, i - from - m)
                    put(out, 10)
                }
            }
            from = i + 1
        }
    }
}

fn ct_has_word(line: Bytes, word: str) -> bool {
    let m = len(word)
    mut i = 0
    while i < line.n {
        while i < line.n && line.d[i] <= 32 { i += 1 }
        mut e = i
        while e < line.n && line.d[e] > 32 { e += 1 }
        if e - i == m {
            mut same = true
            for k in irange(0, m) { if line.d[i + k] != word[k] { same = false ; break } }
            if same { return true }
        }
        i = e
    }
    return false
}

// Write `src` replacing standalone identifier `result` with `__rush_res`
fn sf_put_rename_result(mut out: Bytes, src: Bytes) {
    mut i = 0
    mut in_str = false
    mut esc = false
    while i < src.n {
        let c = src.d[i]
        if in_str {
            put(out, c)
            if esc { esc = false }
            else if c == 92 { esc = true }
            else if c == 34 { in_str = false }
            i += 1
        } else if c == 34 {
            in_str = true
            put(out, c)
            i += 1
        } else if i + 6 <= src.n && run_is(src.d, i, src.n, "result") && (i == 0 || !word_sign(src.d[i - 1])) && (i + 6 == src.n || !word_sign(src.d[i + 6])) {
            put_str(out, "__rush_res")
            i += 6
        } else {
            put(out, c)
            i += 1
        }
    }
}

// Try proving premise => goal in a synthetic scratch copy of the user's program.
// Returns 1 if proved, 0 otherwise (conservatively "not compared").
fn ct_proves_implication(mut j: Job, mut f: Front, d: int, premise: Bytes, goal: Bytes, is_ensures: bool) -> int {
    if f.de.kind.d[d] != D_FN() { return 0 }
    if sf_has_bytes(premise, "old(") || sf_has_bytes(goal, "old(") { return 0 }
    if info(f, d, I_GENS()) != 0 { return 0 }
    mut synth = bytes_new(1024)
    put(synth, 10) ; put_str(synth, "fn __rush_ct_cmp(")
    let np = info(f, d, I_NPAR())
    mut first = true
    for i in irange(0, np) {
        let pn = param_node(f, d, i)
        if !first { put_str(synth, ", ") }
        first = false
        put_name(synth, f.nm, f.ast.a.d[pn])
        put_str(synth, ": ")
        type_text(f, f.lo.ty.d[info(f, d, I_LOCALS()) + i], synth)
    }
    let rt = ty_head(f.ty, info(f, d, I_RESULT()))
    if is_ensures && rt != TY_UNIT() {
        if !first { put_str(synth, ", ") }
        put_str(synth, "__rush_res: ")
        type_text(f, rt, synth)
    }
    put_str(synth, ") requires ")
    if is_ensures { sf_put_rename_result(synth, premise) } else { put_slice(synth, premise.d, 0, premise.n) }
    put_str(synth, " { assert ")
    if is_ensures { sf_put_rename_result(synth, goal) } else { put_slice(synth, goal.d, 0, goal.n) }
    put_str(synth, " }") ; put(synth, 10)

    // Build scratch Job cloning current user files + appended synthetic function
    mut sj = job_new()
    sj.h = j.h
    sj.tab = j.tab
    sj.kept = j.kept
    sj.dotr = j.dotr
    sj.root = copy_of(j.root)
    sj.home = copy_of(j.home)
    if !job_library(sj, bytes_new(8), false) { return 0 }
    mut target_file = 0 - 1
    for fi in irange(j.lib, j.nfrom.n) {
        mut nm = bytes_new(j.nsize.d[fi])
        put_slice(nm, j.name.d, j.nfrom.d[fi], j.nsize.d[fi])
        mut tx = bytes_new(j.tsize.d[fi] + synth.n)
        put_slice(tx, j.text.d, j.tfrom.d[fi], j.tsize.d[fi])
        if fi == j.nfrom.n - 1 { put_slice(tx, synth.d, 0, synth.n) }
        let idx = job_file(sj, nm, tx)
        if fi == j.nfrom.n - 1 { target_file = idx }
    }
    if target_file < 0 { return 0 }
    mut sf = job_front(sj, 0)
    if sf.dg.errors.n > 0 { return 0 }
    let cmp_name = name_of_str(sf.nm, "__rush_ct_cmp")
    mut cmp_d = 0
    for sd in irange(1, sf.de.kind.n) {
        if sf.de.kind.d[sd] == D_FN() && sf.de.name.d[sd] == cmp_name && pkg_of(sf, sd) == 0 { cmp_d = sd }
    }
    if cmp_d == 0 { return 0 }
    mut so = ob_new(sf)
    proofs_want(so, true)
    prove_body(sf, so, cmp_d)
    for gi in irange(so.sm.from, so.go.key.n) {
        if (so.go.key.d[gi] & 31) == GO_ASSERT() {
            return if so.go.val.d[gi] == OUT_PROVED() { 1 } else { 0 }
        }
    }
    return 0
}

// Compare all clauses in `want` against `have` (every line in `want` must be in `have` or implied by `have`).
// d > 0: requires (want = cur_reqs, have = old_reqs); d < 0: ensures (want = old_enss, have = cur_enss); d == 0: invariant.
fn ct_check_clauses(mut j: Job, mut f: Front, d: int, header: Bytes, kind: str, want: Bytes, have: Bytes, mut report: Bytes) -> int {
    let is_ensures = d < 0
    let decl = if d < 0 { 0 - d } else { d }
    mut weaker = 0
    mut from = 0
    for i in irange(0, want.n) {
        if want.d[i] == 10 {
            if i > from {
                mut wline = bytes_new(i - from)
                put_slice(wline, want.d, from, i - from)
                if !sf_has_line(have, wline) {
                    // Build conjunction of `have` lines and try proving have => wline
                    mut conj = bytes_new(256)
                    mut hfrom = 0
                    mut hfirst = true
                    for k in irange(0, have.n) {
                        if have.d[k] == 10 {
                            if k > hfrom {
                                if !hfirst { put_str(conj, " && ") }
                                hfirst = false
                                put(conj, 40)
                                put_slice(conj, have.d, hfrom, k - hfrom)
                                put(conj, 41)
                            }
                            hfrom = k + 1
                        }
                    }
                    mut proved = 0
                    if conj.n > 0 && decl > 0 { proved = ct_proves_implication(j, f, decl, conj, wline, is_ensures) }
                    if proved == 1 {
                        put_str(report, "stronger ") ; put_slice(report, header.d, 0, header.n)
                        put_str(report, ": ") ; put_str(report, kind) ; put_str(report, " implied: ")
                        put_slice(report, wline.d, 0, wline.n) ; put(report, 10)
                    } else {
                        weaker += 1
                        put_str(report, "weaker   ") ; put_slice(report, header.d, 0, header.n)
                        put_str(report, ": ") ; put_str(report, kind) ; put_str(report, " changed (not proved implied): ")
                        put_slice(report, wline.d, 0, wline.n) ; put(report, 10)
                    }
                }
            }
            from = i + 1
        }
    }
    return weaker
}

fn ct_find_decl(mut f: Front, header: Bytes) -> int {
    mut is_s = sf_starts(header, "struct ")
    let skip = if is_s { 7 } else { 3 }
    mut target = bytes_new(header.n)
    put_slice(target, header.d, skip, header.n - skip)
    for d in irange(1, f.de.kind.n) {
        if pkg_of(f, d) != 0 { continue }
        if is_s && f.de.kind.d[d] != D_STRUCT() { continue }
        if !is_s && f.de.kind.d[d] != D_FN() { continue }
        mut nm = bytes_new(64)
        sf_decl_full(f, d, nm)
        if sf_buf_eq(nm, target) { return d }
    }
    return 0
}

fn rush_check_contracts(r: Rush, mut j: Job, mut f: Front) -> int {
    let lock_p = contracts_lock_path(j)
    let locked = file_bytes(j.h, lock_p)
    if locked.n < 0 {
        mut e = bytes_new(128)
        put_str(e, "error: no contracts.lock found; run `rush contracts lock` first") ; put(e, 10)
        write_out(2, e)
        return 1
    }
    mut cur_text = bytes_new(2048)
    ct_build_text(f, cur_text)
    mut report = bytes_new(2048)
    mut weaker = 0
    mut i = 0
    while i < locked.n {
        mut end = i
        while end < locked.n && locked.d[end] != 10 { end += 1 }
        if end > i && locked.d[i] != 32 && locked.d[i] != 9 {
            mut header = bytes_new(end - i)
            put_slice(header, locked.d, i, end - i)
            mut old_blk = bytes_new(512)
            mut new_blk = bytes_new(512)
            ct_find_block(locked, header, old_blk)
            if !ct_find_block(cur_text, header, new_blk) {
                weaker += 1
                put_str(report, "removed  ") ; put_slice(report, header.d, 0, header.n) ; put(report, 10)
            } else {
                let d = ct_find_decl(f, header)
                // Flags
                mut ofl = bytes_new(64)
                mut nfl = bytes_new(64)
                ct_lines_of(old_blk, "  flags ", ofl)
                ct_lines_of(new_blk, "  flags ", nfl)
                if ct_has_word(ofl, "prove") && !ct_has_word(nfl, "prove") { weaker += 1 ; put_str(report, "weaker   ") ; put_slice(report, header.d, 0, header.n) ; put_str(report, ": removed `prove`") ; put(report, 10) }
                if ct_has_word(ofl, "notrap") && !ct_has_word(nfl, "notrap") { weaker += 1 ; put_str(report, "weaker   ") ; put_slice(report, header.d, 0, header.n) ; put_str(report, ": removed `notrap`") ; put(report, 10) }
                if ct_has_word(ofl, "total") && !ct_has_word(nfl, "total") { weaker += 1 ; put_str(report, "weaker   ") ; put_slice(report, header.d, 0, header.n) ; put_str(report, ": removed `total`") ; put(report, 10) }
                if ct_has_word(ofl, "noalloc") && !ct_has_word(nfl, "noalloc") { weaker += 1 ; put_str(report, "weaker   ") ; put_slice(report, header.d, 0, header.n) ; put_str(report, ": removed `noalloc`") ; put(report, 10) }
                if !ct_has_word(ofl, "prove") && ct_has_word(nfl, "prove") { put_str(report, "stronger ") ; put_slice(report, header.d, 0, header.n) ; put_str(report, ": added `prove`") ; put(report, 10) }
                if !ct_has_word(ofl, "notrap") && ct_has_word(nfl, "notrap") { put_str(report, "stronger ") ; put_slice(report, header.d, 0, header.n) ; put_str(report, ": added `notrap`") ; put(report, 10) }
                if !ct_has_word(ofl, "total") && ct_has_word(nfl, "total") { put_str(report, "stronger ") ; put_slice(report, header.d, 0, header.n) ; put_str(report, ": added `total`") ; put(report, 10) }
                if !ct_has_word(ofl, "noalloc") && ct_has_word(nfl, "noalloc") { put_str(report, "stronger ") ; put_slice(report, header.d, 0, header.n) ; put_str(report, ": added `noalloc`") ; put(report, 10) }
                // Uses bounds
                mut ou = bytes_new(128)
                mut nu = bytes_new(128)
                ct_lines_of(old_blk, "  uses ", ou)
                ct_lines_of(new_blk, "  uses ", nu)
                if ou.n > 0 && nu.n == 0 {
                    weaker += 1
                    put_str(report, "weaker   ") ; put_slice(report, header.d, 0, header.n) ; put_str(report, ": removed `uses` bound") ; put(report, 10)
                } else if ou.n > 0 && !sf_has_line(nu, bytes_from_str("none")) {
                    mut ufrom = 0
                    for ui in irange(0, nu.n) {
                        if nu.d[ui] == 10 {
                            mut uline = bytes_new(ui - ufrom)
                            put_slice(uline, nu.d, ufrom, ui - ufrom)
                            if uline.n > 0 && !sf_has_line(ou, uline) {
                                weaker += 1
                                put_str(report, "weaker   ") ; put_slice(report, header.d, 0, header.n)
                                put_str(report, ": added right in `uses`: ") ; put_slice(report, uline.d, 0, uline.n) ; put(report, 10)
                            }
                            ufrom = ui + 1
                        }
                    }
                }
                // Requires: every current requires must be implied by old requires
                mut oreq = bytes_new(256)
                mut nreq = bytes_new(256)
                ct_lines_of(old_blk, "  requires ", oreq)
                ct_lines_of(new_blk, "  requires ", nreq)
                weaker += ct_check_clauses(j, f, d, header, "requires", nreq, oreq, report)
                // Ensures: every old ensures must be implied by new ensures
                mut oens = bytes_new(256)
                mut nens = bytes_new(256)
                ct_lines_of(old_blk, "  ensures ", oens)
                ct_lines_of(new_blk, "  ensures ", nens)
                weaker += ct_check_clauses(j, f, 0 - d, header, "ensures", oens, nens, report)
                // Invariant: every old invariant must be present in new invariants
                mut oinv = bytes_new(256)
                mut ninv = bytes_new(256)
                ct_lines_of(old_blk, "  invariant ", oinv)
                ct_lines_of(new_blk, "  invariant ", ninv)
                weaker += ct_check_clauses(j, f, 0, header, "invariant", oinv, ninv, report)
            }
        }
        i = end + 1
    }
    if report.n == 0 { put_str(report, "contracts: ok (unchanged)") ; put(report, 10) }
    else if weaker == 0 { put_str(report, "contracts: ok (no weaker contracts)") ; put(report, 10) }
    else { put_str(report, "contracts: FAILED (") ; put_int(report, weaker) ; put_str(report, " weaker/removed)") ; put(report, 10) }
    write_out(1, report)
    return if weaker > 0 { 1 } else { 0 }
}

fn bytes_from_str(s: str) -> Bytes {
    mut b = bytes_new(len(s) + 1)
    put_str(b, s)
    return b
}

// ---- `--rights-file`: load project grants from ~/.config/rush/rights.toml -------------------------------------------------------

fn rush_load_rights_file(p: RightPlaces, mut j: Job, mut t: Bytes) {
    if p.conf.n == 0 || p.root.n == 0 { return }
    mut path = bytes_new(p.conf.n + 32)
    put_slice(path, p.conf.d, 0, p.conf.n)
    put_str(path, "/rights.toml")
    let fd = file_open(j.h, path, 1)
    if fd < 0 { return }
    let me = host_c(j.h, "geteuid", 0, 0, 0, 0) & 4294967295
    let ok = host_c(j.h, "rt_fd_info", fd, host_addr_i(j.info), 0, 0) == 0 && j.info[0] == 1 && (j.info[9] & 18) == 0 && (j.info[10] == me || j.info[10] == 0)
    host_c(j.h, "rt_fd_close", fd, 0, 0, 0)
    if !ok { return }
    let data = file_bytes(j.h, path)
    if data.n <= 0 { return }
    // Minimal TOML reader for ["<root>"] / allow = ["..."]
    mut in_sec = false
    mut i = 0
    while i < data.n {
        mut e = i
        while e < data.n && data.d[e] != 10 { e += 1 }
        mut line = bytes_new(e - i)
        mut a = i
        while a < e && data.d[a] <= 32 { a += 1 }
        mut b = e
        while b > a && data.d[b - 1] <= 32 { b -= 1 }
        put_slice(line, data.d, a, b - a)
        if line.n > 2 && line.d[0] == 91 && line.d[line.n - 1] == 93 {
            // Section header [root] or ["root"]
            mut sa = 1
            mut sb = line.n - 1
            if sb - sa >= 2 && line.d[sa] == 34 && line.d[sb - 1] == 34 { sa += 1 ; sb -= 1 }
            while sb > sa && line.d[sb - 1] == 47 { sb -= 1 }
            in_sec = sb - sa == p.root.n
            if in_sec { for k in irange(0, p.root.n) { if line.d[sa + k] != p.root.d[k] { in_sec = false ; break } } }
        } else if in_sec && sf_starts(line, "allow") {
            mut k2 = 0
            while k2 < line.n && line.d[k2] != 91 { k2 += 1 }
            while k2 < line.n && line.d[k2] != 93 {
                if line.d[k2] == 34 {
                    mut q = k2 + 1
                    mut val = bytes_new(128)
                    while q < line.n && line.d[q] != 34 { put(val, line.d[q]) ; q += 1 }
                    if val.n > 0 { rush_allow(p, val, t) }
                    k2 = q + 1
                } else { k2 += 1 }
            }
        }
        i = e + 1
    }
}
