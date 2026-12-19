// Pure.DI graph validation: duplicate checks, target resolution, cycle detection,
// transitive scope propagation, captive dependency rejection, and root checks.

fn _di_pow2_cap(n: int) -> int {
    mut cap = 16
    let need = n * 2 + 4
    while cap < need { cap = cap * 2 }
    return cap
}

fn _di_pair_hash(pool: u8_buf, c_off: int, c_len: int, t_off: int, t_len: int) -> int {
    let h1 = u8_hash(pool, c_off, c_len)
    if t_len <= 0 { return h1 }
    let h2 = u8_hash(pool, t_off, t_len)
    return (h1 * 1099511628211) ^ h2
}

struct _DiHashTab {
    kind: i64_buf,
    idx: i64_buf,
    mask: int
}

fn _di_lookup_target_indexed(
    sp: DiSpec,
    c_off: int, c_len: int,
    t_off: int, t_len: int,
    ht: _DiHashTab,
    mut out: i64_buf
) -> int {
    mut slot = _di_pair_hash(sp.pool, c_off, c_len, t_off, t_len) & ht.mask
    while 1 {
        let sk = ht.kind[slot]
        if sk == 0 { return 5 }
        let idx = ht.idx[slot]
        if sk == 1 {
            if di_pool_eq(sp, sp.args.ty_off[idx], sp.args.ty_len[idx], c_off, c_len) != 0 &&
               di_pool_eq(sp, sp.args.tag_off[idx], sp.args.tag_len[idx], t_off, t_len) != 0 {
                out[0] = 1
                out[1] = idx
                return 0
            }
        } else if sk == 2 {
            if di_pool_eq(sp, sp.binds.contract_off[idx], sp.binds.contract_len[idx], c_off, c_len) != 0 &&
               di_pool_eq(sp, sp.binds.tag_off[idx], sp.binds.tag_len[idx], t_off, t_len) != 0 {
                out[0] = 2
                out[1] = idx
                return 0
            }
        } else {
            // sk == 3: ambiguous entry stored with first matching arg index
            if di_pool_eq(sp, sp.args.ty_off[idx], sp.args.ty_len[idx], c_off, c_len) != 0 &&
               di_pool_eq(sp, sp.args.tag_off[idx], sp.args.tag_len[idx], t_off, t_len) != 0 {
                return 10
            }
        }
        slot = (slot + 1) & ht.mask
    }
    return 5
}

fn _di_lookup_target(
    sp: DiSpec,
    c_off: int, c_len: int,
    t_off: int, t_len: int,
    mut out: i64_buf
) -> int {
    mut matches = 0
    mut hit_kind = 0
    mut hit_idx = -1

    let na = sp.meta[0]
    mut ai = 0
    while ai < na {
        if di_pool_eq(sp, sp.args.ty_off[ai], sp.args.ty_len[ai], c_off, c_len) != 0 &&
           di_pool_eq(sp, sp.args.tag_off[ai], sp.args.tag_len[ai], t_off, t_len) != 0 {
            matches += 1
            if matches > 1 { return 10 }
            hit_kind = 1
            hit_idx = ai
        }
        ai += 1
    }

    let nb = sp.meta[1]
    mut bi = 0
    while bi < nb {
        if di_pool_eq(sp, sp.binds.contract_off[bi], sp.binds.contract_len[bi], c_off, c_len) != 0 &&
           di_pool_eq(sp, sp.binds.tag_off[bi], sp.binds.tag_len[bi], t_off, t_len) != 0 {
            matches += 1
            if matches > 1 { return 10 }
            hit_kind = 2
            hit_idx = bi
        }
        bi += 1
    }

    if matches == 0 { return 5 }
    out[0] = hit_kind
    out[1] = hit_idx
    return 0
}

fn _di_record_cycle(mut sp: DiSpec, stack: i64_buf, depth: int, target: int) -> int {
    mut start_k = 0
    while start_k <= depth && stack[start_k] != target { start_k += 1 }
    mut plen = 0
    mut k = start_k
    while k <= depth && plen < 63 {
        sp.err_path[plen] = stack[k]
        plen += 1
        k += 1
    }
    if plen < 64 {
        sp.err_path[plen] = target
        plen += 1
    }
    sp.meta[14] = plen
    return 0
}

fn _di_record_captive_chain(mut sp: DiSpec, start_bi: int) -> int {
    mut plen = 0
    mut cur = start_bi
    while cur >= 0 && plen < 64 {
        sp.err_path[plen] = cur
        plen += 1
        let lt = sp.binds.lifetime[cur]
        let fl = sp.binds.flags[cur]
        if lt == 1 || (lt == 0 && (fl & 1) != 0) { break }
        mut next_bi = -1
        mut di = sp.binds.dfirst[cur]
        while di >= 0 {
            if sp.deps.target_kind[di] == 2 {
                let ti = sp.deps.target_idx[di]
                if sp.binds.needs_scope[ti] != 0 {
                    next_bi = ti
                    break
                }
            }
            di = sp.deps.next[di]
        }
        cur = next_bi
    }
    sp.meta[14] = plen
    return 0
}

fn _di_dfs_binding(mut sp: DiSpec, bi: int, mut stack: i64_buf, depth: int) -> int {
    let st = sp.binds.dfs_state[bi]
    if st == 2 { return 0 }
    if st == 1 {
        _di_record_cycle(sp, stack, depth - 1, bi)
        return di_set_err(sp, 6, bi, 0)
    }
    if depth >= 256 { return di_set_err(sp, 6, bi, 0) }
    stack[depth] = bi
    sp.binds.dfs_state[bi] = 1

    mut has_scoped = 0
    mut needs_scope = 0
    let lt = sp.binds.lifetime[bi]
    let fl = sp.binds.flags[bi]
    if lt == 1 {
        has_scoped = 1
        needs_scope = 1
    } else if lt == 0 && (fl & 1) != 0 {
        needs_scope = 1
    }

    mut di = sp.binds.dfirst[bi]
    while di >= 0 {
        if sp.deps.target_kind[di] == 2 {
            let ti = sp.deps.target_idx[di]
            let err = _di_dfs_binding(sp, ti, stack, depth + 1)
            if err != 0 { return err }
            if sp.binds.has_scoped[ti] != 0 { has_scoped = 1 }
            if sp.binds.needs_scope[ti] != 0 { needs_scope = 1 }
        }
        di = sp.deps.next[di]
    }

    sp.binds.has_scoped[bi] = has_scoped
    sp.binds.needs_scope[bi] = needs_scope
    sp.binds.dfs_state[bi] = 2
    return 0
}

// Validates and resolves all bindings, arguments, and roots in `sp`.
// Returns 0 on success or positive error code (`di_err_*`).
pub fn di_resolve(mut sp: DiSpec) -> int {
    sp.meta[8] = 0
    sp.meta[9] = -1
    sp.meta[10] = 0
    sp.meta[11] = 0
    sp.meta[12] = 0
    sp.meta[13] = 0
    sp.meta[14] = 0
    sp.meta[15] = 0
    sp.meta[16] = -1

    // 1. Require composition name
    if sp.meta[7] <= 0 {
        return di_set_err(sp, 3, -1, 0)
    }

    let na = sp.meta[0]
    let nb = sp.meta[1]
    let nr = sp.meta[3]

    // 2. Build open-addressing hash index for bindings (duplicate check + O(1) target lookup)
    let ht_cap = _di_pow2_cap(na + nb)
    let ht_mask = ht_cap - 1
    mut ht_kind = i64_buf(ht_cap)
    mut ht_idx = i64_buf(ht_cap)

    mut i = 0
    while i < nb {
        let c_off = sp.binds.contract_off[i]
        let c_len = sp.binds.contract_len[i]
        let t_off = sp.binds.tag_off[i]
        let t_len = sp.binds.tag_len[i]
        mut slot = _di_pair_hash(sp.pool, c_off, c_len, t_off, t_len) & ht_mask
        while ht_kind[slot] != 0 {
            let prev = ht_idx[slot]
            if di_pool_eq(sp, sp.binds.contract_off[prev], sp.binds.contract_len[prev], c_off, c_len) != 0 &&
               di_pool_eq(sp, sp.binds.tag_off[prev], sp.binds.tag_len[prev], t_off, t_len) != 0 {
                return di_set_err(sp, 4, i, 0)
            }
            slot = (slot + 1) & ht_mask
        }
        ht_kind[slot] = 2
        ht_idx[slot] = i
        i += 1
    }

    // 2b. Insert args into index (marking colliding (type, tag) pairs as ambiguous sk=3)
    i = 0
    while i < na {
        let c_off = sp.args.ty_off[i]
        let c_len = sp.args.ty_len[i]
        let t_off = sp.args.tag_off[i]
        let t_len = sp.args.tag_len[i]
        mut slot = _di_pair_hash(sp.pool, c_off, c_len, t_off, t_len) & ht_mask
        mut found_dup = 0
        while ht_kind[slot] != 0 {
            let sk = ht_kind[slot]
            let prev = ht_idx[slot]
            if sk == 1 &&
               di_pool_eq(sp, sp.args.ty_off[prev], sp.args.ty_len[prev], c_off, c_len) != 0 &&
               di_pool_eq(sp, sp.args.tag_off[prev], sp.args.tag_len[prev], t_off, t_len) != 0 {
                ht_kind[slot] = 3
                found_dup = 1
                break
            }
            if sk == 2 &&
               di_pool_eq(sp, sp.binds.contract_off[prev], sp.binds.contract_len[prev], c_off, c_len) != 0 &&
               di_pool_eq(sp, sp.binds.tag_off[prev], sp.binds.tag_len[prev], t_off, t_len) != 0 {
                ht_kind[slot] = 3
                ht_idx[slot] = i
                found_dup = 1
                break
            }
            if sk == 3 &&
               di_pool_eq(sp, sp.args.ty_off[prev], sp.args.ty_len[prev], c_off, c_len) != 0 &&
               di_pool_eq(sp, sp.args.tag_off[prev], sp.args.tag_len[prev], t_off, t_len) != 0 {
                found_dup = 1
                break
            }
            slot = (slot + 1) & ht_mask
        }
        if found_dup == 0 {
            ht_kind[slot] = 1
            ht_idx[slot] = i
        }
        i += 1
    }

    // 3. Check duplicate root names in O(R) via open-addressing hash table
    let rt_cap = _di_pow2_cap(nr)
    let rt_mask = rt_cap - 1
    mut rt_idx = i64_buf(rt_cap)
    buf_fill(rt_idx, -1)
    i = 0
    while i < nr {
        let r_off = sp.roots.name_off[i]
        let r_len = sp.roots.name_len[i]
        mut slot = u8_hash(sp.pool, r_off, r_len) & rt_mask
        while rt_idx[slot] >= 0 {
            let prev = rt_idx[slot]
            if di_pool_eq(sp, sp.roots.name_off[prev], sp.roots.name_len[prev], r_off, r_len) != 0 {
                return di_set_err(sp, 13, i, 0)
            }
            slot = (slot + 1) & rt_mask
        }
        rt_idx[slot] = i
        i += 1
    }

    // 4. Resolve all binding dependencies in O(1) expected time
    let ht = _DiHashTab { kind: ht_kind, idx: ht_idx, mask: ht_mask }
    mut out = i64_buf(4)
    i = 0
    while i < nb {
        sp.binds.dfs_state[i] = 0
        sp.binds.has_scoped[i] = 0
        sp.binds.needs_scope[i] = 0
        mut di = sp.binds.dfirst[i]
        while di >= 0 {
            let err = _di_lookup_target_indexed(
                sp,
                sp.deps.contract_off[di], sp.deps.contract_len[di],
                sp.deps.tag_off[di], sp.deps.tag_len[di],
                ht,
                out
            )
            if err != 0 {
                sp.meta[15] = 0
                sp.meta[16] = di
                return di_set_err(sp, err, i, di)
            }
            sp.deps.target_kind[di] = out[0]
            sp.deps.target_idx[di] = out[1]
            di = sp.deps.next[di]
        }
        i += 1
    }

    // 5. Resolve all root targets in O(1) expected time
    i = 0
    while i < nr {
        let err = _di_lookup_target_indexed(
            sp,
            sp.roots.contract_off[i], sp.roots.contract_len[i],
            sp.roots.tag_off[i], sp.roots.tag_len[i],
            ht,
            out
        )
        if err != 0 {
            sp.meta[15] = 1
            sp.meta[16] = i
            return di_set_err(sp, err, i, 0)
        }
        sp.roots.target_kind[i] = out[0]
        sp.roots.target_idx[i] = out[1]
        i += 1
    }

    // 6. DFS cycle detection & transitive scope propagation
    mut stack = i64_buf(256)
    i = 0
    while i < nb {
        let err = _di_dfs_binding(sp, i, stack, 0)
        if err != 0 { return err }
        i += 1
    }

    // 7. Captive dependency check + determine scope/threadsafe flags
    mut has_scope_struct = 0
    mut has_ts_disp = 0
    i = 0
    while i < nb {
        let lt = sp.binds.lifetime[i]
        let fl = sp.binds.flags[i]
        if lt == 2 && (sp.binds.has_scoped[i] != 0 || sp.binds.needs_scope[i] != 0) {
            _di_record_captive_chain(sp, i)
            return di_set_err(sp, 7, i, 0)
        }
        if sp.binds.needs_scope[i] != 0 { has_scope_struct = 1 }
        if lt == 2 && (fl & 1) != 0 && (fl & 2) != 0 { has_ts_disp = 1 }
        i += 1
    }

    // 8. Check non-scoped roots do not depend on scoped or scope-disposable bindings
    i = 0
    while i < nr {
        if sp.roots.is_scoped[i] != 0 {
            has_scope_struct = 1
        } else if sp.roots.target_kind[i] == 2 {
            let bi = sp.roots.target_idx[i]
            if sp.binds.needs_scope[bi] != 0 {
                return di_set_err(sp, 9, i, bi)
            }
        }
        i += 1
    }

    sp.meta[12] = has_scope_struct
    sp.meta[13] = has_ts_disp
    sp.meta[11] = 1
    return 0
}
