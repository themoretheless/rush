// Pure.DI graph specification, string pool, builder API, and error diagnostics.

pub fn di_transient() -> int { return 0 }
pub fn di_scoped() -> int { return 1 }
pub fn di_singleton() -> int { return 2 }

pub fn di_flag_none() -> int { return 0 }
pub fn di_flag_disposable() -> int { return 1 }
pub fn di_flag_threadsafe() -> int { return 2 }

pub fn di_ok() -> int { return 0 }
pub fn di_err_syntax() -> int { return 2 }
pub fn di_err_missing_comp() -> int { return 3 }
pub fn di_err_duplicate_binding() -> int { return 4 }
pub fn di_err_missing_dep() -> int { return 5 }
pub fn di_err_cycle() -> int { return 6 }
pub fn di_err_captive_dep() -> int { return 7 }
pub fn di_err_cap() -> int { return 8 }
pub fn di_err_scoped_in_root() -> int { return 9 }
pub fn di_err_ambiguous() -> int { return 10 }
pub fn di_err_unknown_factory() -> int { return 11 }
pub fn di_err_unknown_impl() -> int { return 12 }
pub fn di_err_duplicate_root() -> int { return 13 }
pub fn di_err_unknown_override() -> int { return 14 }
pub fn di_err_unknown_base() -> int { return 15 }

pub fn di_target_none() -> int { return 0 }
pub fn di_target_arg() -> int { return 1 }
pub fn di_target_binding() -> int { return 2 }

// DiSpec.meta indices:
//   0 = n_args, 1 = n_bindings, 2 = n_deps, 3 = n_roots, 4 = n_injs
//   5 = pool_len, 6 = comp_off, 7 = comp_len
//   8 = err, 9 = err_idx, 10 = err_pos
//   11 = resolved, 12 = has_scope_struct, 13 = has_threadsafe_disp
//   14 = err_path_len, 15 = err_dep_is_root, 16 = err_dep_idx
// Sub-tables keep every struct comfortably below the compiler's 32-field limit.
struct DiArgs {
    name_off: i64_buf,
    name_len: i64_buf,
    ty_off: i64_buf,
    ty_len: i64_buf,
    tag_off: i64_buf,
    tag_len: i64_buf
}

struct DiBindings {
    contract_off: i64_buf,
    contract_len: i64_buf,
    impl_off: i64_buf,
    impl_len: i64_buf,
    factory_off: i64_buf,
    factory_len: i64_buf,
    tag_off: i64_buf,
    tag_len: i64_buf,
    lifetime: i64_buf,
    flags: i64_buf,
    dfirst: i64_buf,
    dlast: i64_buf,
    dcount: i64_buf,
    has_scoped: i64_buf,
    needs_scope: i64_buf,
    dfs_state: i64_buf
}

struct DiDeps {
    field_off: i64_buf,
    field_len: i64_buf,
    contract_off: i64_buf,
    contract_len: i64_buf,
    tag_off: i64_buf,
    tag_len: i64_buf,
    target_kind: i64_buf,
    target_idx: i64_buf,
    next: i64_buf
}

struct DiRoots {
    name_off: i64_buf,
    name_len: i64_buf,
    contract_off: i64_buf,
    contract_len: i64_buf,
    tag_off: i64_buf,
    tag_len: i64_buf,
    is_scoped: i64_buf,
    target_kind: i64_buf,
    target_idx: i64_buf
}

struct DiInjects {
    owner_off: i64_buf,
    owner_len: i64_buf,
    field_off: i64_buf,
    field_len: i64_buf,
    tag_off: i64_buf,
    tag_len: i64_buf
}

struct DiSpec {
    pool: u8_buf,
    pool_cap: int,
    args: DiArgs,
    binds: DiBindings,
    deps: DiDeps,
    roots: DiRoots,
    injs: DiInjects,
    err_path: i64_buf,
    meta: i64_buf,
    max_args: int,
    max_bindings: int,
    max_deps: int,
    max_roots: int,
    max_injs: int
}

pub fn di_spec_new(max_bindings: int, max_deps: int, max_roots: int) -> DiSpec {
    mut mb = max_bindings
    if mb < 4 { mb = 4 }
    mut md = max_deps
    if md < 8 { md = 8 }
    mut mr = max_roots
    if mr < 4 { mr = 4 }
    let ma = mb
    let mi = md
    mut pcap = (mb + md + mr) * 48
    if pcap < 4096 { pcap = 4096 }

    return DiSpec {
        pool: u8_buf(pcap),
        pool_cap: pcap,
        args: DiArgs {
            name_off: i64_buf(ma),
            name_len: i64_buf(ma),
            ty_off: i64_buf(ma),
            ty_len: i64_buf(ma),
            tag_off: i64_buf(ma),
            tag_len: i64_buf(ma)
        },
        binds: DiBindings {
            contract_off: i64_buf(mb),
            contract_len: i64_buf(mb),
            impl_off: i64_buf(mb),
            impl_len: i64_buf(mb),
            factory_off: i64_buf(mb),
            factory_len: i64_buf(mb),
            tag_off: i64_buf(mb),
            tag_len: i64_buf(mb),
            lifetime: i64_buf(mb),
            flags: i64_buf(mb),
            dfirst: i64_buf(mb),
            dlast: i64_buf(mb),
            dcount: i64_buf(mb),
            has_scoped: i64_buf(mb),
            needs_scope: i64_buf(mb),
            dfs_state: i64_buf(mb)
        },
        deps: DiDeps {
            field_off: i64_buf(md),
            field_len: i64_buf(md),
            contract_off: i64_buf(md),
            contract_len: i64_buf(md),
            tag_off: i64_buf(md),
            tag_len: i64_buf(md),
            target_kind: i64_buf(md),
            target_idx: i64_buf(md),
            next: i64_buf(md)
        },
        roots: DiRoots {
            name_off: i64_buf(mr),
            name_len: i64_buf(mr),
            contract_off: i64_buf(mr),
            contract_len: i64_buf(mr),
            tag_off: i64_buf(mr),
            tag_len: i64_buf(mr),
            is_scoped: i64_buf(mr),
            target_kind: i64_buf(mr),
            target_idx: i64_buf(mr)
        },
        injs: DiInjects {
            owner_off: i64_buf(mi),
            owner_len: i64_buf(mi),
            field_off: i64_buf(mi),
            field_len: i64_buf(mi),
            tag_off: i64_buf(mi),
            tag_len: i64_buf(mi)
        },
        err_path: i64_buf(64),
        meta: i64_buf(20),
        max_args: ma,
        max_bindings: mb,
        max_deps: md,
        max_roots: mr,
        max_injs: mi
    }
}

pub fn di_spec_reset(mut sp: DiSpec) -> int {
    mut i = 0
    while i < 20 {
        sp.meta[i] = 0
        i += 1
    }
    return 0
}

fn di_set_err(mut sp: DiSpec, code: int, idx: int, pos: int) -> int {
    sp.meta[8] = code
    sp.meta[9] = idx
    sp.meta[10] = pos
    sp.meta[11] = 0
    return code
}

fn di_pool_grow(mut sp: DiSpec, extra: int) -> int {
    let cur = sp.meta[5]
    if cur + extra <= sp.pool_cap { return 0 }
    mut nc = sp.pool_cap
    if nc < 1024 { nc = 1024 }
    while nc < cur + extra { nc = nc * 2 }
    mut np = u8_buf(nc)
    if cur > 0 { buf_copy(np, 0, sp.pool, 0, cur) }
    sp.pool = np
    sp.pool_cap = nc
    return 0
}

fn di_pool_push_str(mut sp: DiSpec, s: str) -> int {
    let n = len(s)
    if n <= 0 { return sp.meta[5] }
    di_pool_grow(sp, n)
    let off = sp.meta[5]
    let w = u8_write_str(sp.pool, off, s)
    sp.meta[5] = off + w
    return off
}

fn di_pool_push_slice(mut sp: DiSpec, src: u8_buf, src_off: int, n: int) -> int {
    if n <= 0 { return sp.meta[5] }
    di_pool_grow(sp, n)
    let off = sp.meta[5]
    buf_copy(sp.pool, off, src, src_off, n)
    sp.meta[5] = off + n
    return off
}

fn di_bytes_eq(a: u8_buf, aoff: int, alen: int, b: u8_buf, boff: int, blen: int) -> int {
    return cg_slice_eq(a, aoff, alen, b, boff, blen)
}

fn di_pool_eq(sp: DiSpec, off1: int, len1: int, off2: int, len2: int) -> int {
    return di_bytes_eq(sp.pool, off1, len1, sp.pool, off2, len2)
}

pub fn di_set_composition(mut sp: DiSpec, name: str) -> int {
    let n = len(name)
    if n <= 0 { return di_set_err(sp, 2, -1, 0) }
    sp.meta[6] = di_pool_push_str(sp, name)
    sp.meta[7] = n
    sp.meta[11] = 0
    return 0
}

fn di_set_composition_slice(mut sp: DiSpec, src: u8_buf, off: int, n: int) -> int {
    if n <= 0 { return di_set_err(sp, 2, -1, off) }
    sp.meta[6] = di_pool_push_slice(sp, src, off, n)
    sp.meta[7] = n
    sp.meta[11] = 0
    return 0
}

pub fn di_add_arg(mut sp: DiSpec, name: str, ty: str, tag: str) -> int {
    let ai = sp.meta[0]
    if ai >= sp.max_args { return 0 - di_set_err(sp, 8, ai, 0) }
    sp.args.name_off[ai] = di_pool_push_str(sp, name)
    sp.args.name_len[ai] = len(name)
    sp.args.ty_off[ai] = di_pool_push_str(sp, ty)
    sp.args.ty_len[ai] = len(ty)
    sp.args.tag_off[ai] = di_pool_push_str(sp, tag)
    sp.args.tag_len[ai] = len(tag)
    sp.meta[0] = ai + 1
    sp.meta[11] = 0
    return ai
}

fn di_add_arg_slices(mut sp: DiSpec, src: u8_buf, sl: i64_buf) -> int {
    // sl: [0]=n_off, [1]=n_len, [2]=t_off, [3]=t_len, [4]=g_off, [5]=g_len
    let ai = sp.meta[0]
    if ai >= sp.max_args { return 0 - di_set_err(sp, 8, ai, sl[0]) }
    sp.args.name_off[ai] = di_pool_push_slice(sp, src, sl[0], sl[1])
    sp.args.name_len[ai] = sl[1]
    sp.args.ty_off[ai] = di_pool_push_slice(sp, src, sl[2], sl[3])
    sp.args.ty_len[ai] = sl[3]
    sp.args.tag_off[ai] = di_pool_push_slice(sp, src, sl[4], sl[5])
    sp.args.tag_len[ai] = sl[5]
    sp.meta[0] = ai + 1
    sp.meta[11] = 0
    return ai
}

pub fn di_bind(
    mut sp: DiSpec,
    contract: str,
    impl_ty: str,
    lifetime: int,
    flags: int,
    factory: str,
    tag: str
) -> int {
    let bi = sp.meta[1]
    if bi >= sp.max_bindings { return 0 - di_set_err(sp, 8, bi, 0) }
    let coff = di_pool_push_str(sp, contract)
    let clen = len(contract)
    sp.binds.contract_off[bi] = coff
    sp.binds.contract_len[bi] = clen
    if len(impl_ty) > 0 {
        sp.binds.impl_off[bi] = di_pool_push_str(sp, impl_ty)
        sp.binds.impl_len[bi] = len(impl_ty)
    } else {
        sp.binds.impl_off[bi] = coff
        sp.binds.impl_len[bi] = clen
    }
    sp.binds.factory_off[bi] = di_pool_push_str(sp, factory)
    sp.binds.factory_len[bi] = len(factory)
    sp.binds.tag_off[bi] = di_pool_push_str(sp, tag)
    sp.binds.tag_len[bi] = len(tag)
    sp.binds.lifetime[bi] = lifetime
    sp.binds.flags[bi] = flags
    sp.binds.dfirst[bi] = -1
    sp.binds.dlast[bi] = -1
    sp.binds.dcount[bi] = 0
    sp.binds.has_scoped[bi] = 0
    sp.binds.needs_scope[bi] = 0
    sp.binds.dfs_state[bi] = 0
    sp.meta[1] = bi + 1
    sp.meta[11] = 0
    return bi
}

fn di_bind_slices(mut sp: DiSpec, src: u8_buf, sl: i64_buf) -> int {
    // sl: [0]=c_off, [1]=c_len, [2]=i_off, [3]=i_len, [4]=lifetime, [5]=flags,
    //     [6]=f_off, [7]=f_len, [8]=g_off, [9]=g_len
    let bi = sp.meta[1]
    if bi >= sp.max_bindings { return 0 - di_set_err(sp, 8, bi, sl[0]) }
    let p_coff = di_pool_push_slice(sp, src, sl[0], sl[1])
    sp.binds.contract_off[bi] = p_coff
    sp.binds.contract_len[bi] = sl[1]
    if sl[3] > 0 {
        sp.binds.impl_off[bi] = di_pool_push_slice(sp, src, sl[2], sl[3])
        sp.binds.impl_len[bi] = sl[3]
    } else {
        sp.binds.impl_off[bi] = p_coff
        sp.binds.impl_len[bi] = sl[1]
    }
    sp.binds.factory_off[bi] = di_pool_push_slice(sp, src, sl[6], sl[7])
    sp.binds.factory_len[bi] = sl[7]
    sp.binds.tag_off[bi] = di_pool_push_slice(sp, src, sl[8], sl[9])
    sp.binds.tag_len[bi] = sl[9]
    sp.binds.lifetime[bi] = sl[4]
    sp.binds.flags[bi] = sl[5]
    sp.binds.dfirst[bi] = -1
    sp.binds.dlast[bi] = -1
    sp.binds.dcount[bi] = 0
    sp.binds.has_scoped[bi] = 0
    sp.binds.needs_scope[bi] = 0
    sp.binds.dfs_state[bi] = 0
    sp.meta[1] = bi + 1
    sp.meta[11] = 0
    return bi
}

fn di_find_binding(sp: DiSpec, c_off: int, c_len: int, t_off: int, t_len: int) -> int {
    let nb = sp.meta[1]
    mut bi = 0
    while bi < nb {
        if di_pool_eq(sp, sp.binds.contract_off[bi], sp.binds.contract_len[bi], c_off, c_len) != 0 &&
           di_pool_eq(sp, sp.binds.tag_off[bi], sp.binds.tag_len[bi], t_off, t_len) != 0 {
            return bi
        }
        bi += 1
    }
    return -1
}

pub fn di_override(
    mut sp: DiSpec,
    contract: str,
    impl_ty: str,
    lifetime: int,
    flags: int,
    factory: str,
    tag: str
) -> int {
    let nb = sp.meta[1]
    let clen = len(contract)
    let tlen = len(tag)
    mut bi = -1
    mut i = 0
    while i < nb {
        if sp.binds.contract_len[i] == clen && sp.binds.tag_len[i] == tlen &&
           u8_eq(sp.pool, sp.binds.contract_off[i], clen, contract) != 0 &&
           u8_eq(sp.pool, sp.binds.tag_off[i], tlen, tag) != 0 {
            bi = i
            break
        }
        i += 1
    }
    if bi < 0 { return 0 - di_set_err(sp, 14, -1, 0) }
    if len(impl_ty) > 0 {
        sp.binds.impl_off[bi] = di_pool_push_str(sp, impl_ty)
        sp.binds.impl_len[bi] = len(impl_ty)
    } else {
        sp.binds.impl_off[bi] = sp.binds.contract_off[bi]
        sp.binds.impl_len[bi] = sp.binds.contract_len[bi]
    }
    sp.binds.factory_off[bi] = di_pool_push_str(sp, factory)
    sp.binds.factory_len[bi] = len(factory)
    sp.binds.lifetime[bi] = lifetime
    sp.binds.flags[bi] = flags
    sp.binds.dfirst[bi] = -1
    sp.binds.dlast[bi] = -1
    sp.binds.dcount[bi] = 0
    sp.binds.has_scoped[bi] = 0
    sp.binds.needs_scope[bi] = 0
    sp.binds.dfs_state[bi] = 0
    sp.meta[11] = 0
    return bi
}

fn di_override_slices(mut sp: DiSpec, src: u8_buf, sl: i64_buf) -> int {
    // sl: [0]=c_off, [1]=c_len, [2]=i_off, [3]=i_len, [4]=lifetime, [5]=flags,
    //     [6]=f_off, [7]=f_len, [8]=g_off, [9]=g_len
    let nb = sp.meta[1]
    mut bi = -1
    mut i = 0
    while i < nb {
        if di_bytes_eq(sp.pool, sp.binds.contract_off[i], sp.binds.contract_len[i], src, sl[0], sl[1]) != 0 &&
           di_bytes_eq(sp.pool, sp.binds.tag_off[i], sp.binds.tag_len[i], src, sl[8], sl[9]) != 0 {
            bi = i
            break
        }
        i += 1
    }
    if bi < 0 { return 0 - di_set_err(sp, 14, -1, sl[0]) }
    if sl[3] > 0 {
        sp.binds.impl_off[bi] = di_pool_push_slice(sp, src, sl[2], sl[3])
        sp.binds.impl_len[bi] = sl[3]
    } else {
        sp.binds.impl_off[bi] = sp.binds.contract_off[bi]
        sp.binds.impl_len[bi] = sp.binds.contract_len[bi]
    }
    sp.binds.factory_off[bi] = di_pool_push_slice(sp, src, sl[6], sl[7])
    sp.binds.factory_len[bi] = sl[7]
    sp.binds.lifetime[bi] = sl[4]
    sp.binds.flags[bi] = sl[5]
    sp.binds.dfirst[bi] = -1
    sp.binds.dlast[bi] = -1
    sp.binds.dcount[bi] = 0
    sp.binds.has_scoped[bi] = 0
    sp.binds.needs_scope[bi] = 0
    sp.binds.dfs_state[bi] = 0
    sp.meta[11] = 0
    return bi
}

fn di_link_dep(mut sp: DiSpec, bi: int, di: int) -> int {
    sp.deps.target_kind[di] = 0
    sp.deps.target_idx[di] = -1
    sp.deps.next[di] = -1
    if sp.binds.dfirst[bi] < 0 {
        sp.binds.dfirst[bi] = di
        sp.binds.dlast[bi] = di
    } else {
        let prev = sp.binds.dlast[bi]
        sp.deps.next[prev] = di
        sp.binds.dlast[bi] = di
    }
    sp.binds.dcount[bi] = sp.binds.dcount[bi] + 1
    sp.meta[2] = di + 1
    sp.meta[11] = 0
    return di
}

pub fn di_bind_add_dep(
    mut sp: DiSpec,
    bi: int,
    field_name: str,
    dep_contract: str,
    dep_tag: str
) -> int {
    if bi < 0 || bi >= sp.meta[1] { return 0 - di_set_err(sp, 2, bi, 0) }
    let di = sp.meta[2]
    if di >= sp.max_deps { return 0 - di_set_err(sp, 8, bi, 0) }
    sp.deps.field_off[di] = di_pool_push_str(sp, field_name)
    sp.deps.field_len[di] = len(field_name)
    sp.deps.contract_off[di] = di_pool_push_str(sp, dep_contract)
    sp.deps.contract_len[di] = len(dep_contract)
    sp.deps.tag_off[di] = di_pool_push_str(sp, dep_tag)
    sp.deps.tag_len[di] = len(dep_tag)
    return di_link_dep(sp, bi, di)
}

fn di_bind_add_dep_slices(mut sp: DiSpec, bi: int, src: u8_buf, sl: i64_buf) -> int {
    // sl: [0]=fn_off, [1]=fn_len, [2]=c_off, [3]=c_len, [4]=tag_pool_off, [5]=tag_pool_len
    if bi < 0 || bi >= sp.meta[1] { return 0 - di_set_err(sp, 2, bi, sl[0]) }
    let di = sp.meta[2]
    if di >= sp.max_deps { return 0 - di_set_err(sp, 8, bi, sl[0]) }
    sp.deps.field_off[di] = di_pool_push_slice(sp, src, sl[0], sl[1])
    sp.deps.field_len[di] = sl[1]
    sp.deps.contract_off[di] = di_pool_push_slice(sp, src, sl[2], sl[3])
    sp.deps.contract_len[di] = sl[3]
    sp.deps.tag_off[di] = sl[4]
    sp.deps.tag_len[di] = sl[5]
    return di_link_dep(sp, bi, di)
}

pub fn di_add_inject(mut sp: DiSpec, owner: str, field_name: str, tag: str) -> int {
    let ii = sp.meta[4]
    if ii >= sp.max_injs { return 0 - di_set_err(sp, 8, ii, 0) }
    sp.injs.owner_off[ii] = di_pool_push_str(sp, owner)
    sp.injs.owner_len[ii] = len(owner)
    sp.injs.field_off[ii] = di_pool_push_str(sp, field_name)
    sp.injs.field_len[ii] = len(field_name)
    sp.injs.tag_off[ii] = di_pool_push_str(sp, tag)
    sp.injs.tag_len[ii] = len(tag)
    sp.meta[4] = ii + 1
    sp.meta[11] = 0
    return ii
}

fn di_add_inject_slices(
    mut sp: DiSpec,
    src: u8_buf,
    o_off: int, o_len: int,
    f_off: int, f_len: int,
    g_off: int, g_len: int
) -> int {
    let ii = sp.meta[4]
    if ii >= sp.max_injs { return 0 - di_set_err(sp, 8, ii, o_off) }
    sp.injs.owner_off[ii] = di_pool_push_slice(sp, src, o_off, o_len)
    sp.injs.owner_len[ii] = o_len
    sp.injs.field_off[ii] = di_pool_push_slice(sp, src, f_off, f_len)
    sp.injs.field_len[ii] = f_len
    sp.injs.tag_off[ii] = di_pool_push_slice(sp, src, g_off, g_len)
    sp.injs.tag_len[ii] = g_len
    sp.meta[4] = ii + 1
    sp.meta[11] = 0
    return ii
}

pub fn di_add_root(
    mut sp: DiSpec,
    name: str,
    contract: str,
    tag: str,
    is_scoped: int
) -> int {
    let ri = sp.meta[3]
    if ri >= sp.max_roots { return 0 - di_set_err(sp, 8, ri, 0) }
    sp.roots.name_off[ri] = di_pool_push_str(sp, name)
    sp.roots.name_len[ri] = len(name)
    sp.roots.contract_off[ri] = di_pool_push_str(sp, contract)
    sp.roots.contract_len[ri] = len(contract)
    sp.roots.tag_off[ri] = di_pool_push_str(sp, tag)
    sp.roots.tag_len[ri] = len(tag)
    if is_scoped != 0 { sp.roots.is_scoped[ri] = 1 } else { sp.roots.is_scoped[ri] = 0 }
    sp.roots.target_kind[ri] = 0
    sp.roots.target_idx[ri] = -1
    sp.meta[3] = ri + 1
    sp.meta[11] = 0
    return ri
}

fn di_add_root_slices(mut sp: DiSpec, src: u8_buf, sl: i64_buf, is_scoped: int) -> int {
    // sl: [0]=n_off, [1]=n_len, [2]=c_off, [3]=c_len, [4]=g_off, [5]=g_len
    let ri = sp.meta[3]
    if ri >= sp.max_roots { return 0 - di_set_err(sp, 8, ri, sl[0]) }
    sp.roots.name_off[ri] = di_pool_push_slice(sp, src, sl[0], sl[1])
    sp.roots.name_len[ri] = sl[1]
    sp.roots.contract_off[ri] = di_pool_push_slice(sp, src, sl[2], sl[3])
    sp.roots.contract_len[ri] = sl[3]
    sp.roots.tag_off[ri] = di_pool_push_slice(sp, src, sl[4], sl[5])
    sp.roots.tag_len[ri] = sl[5]
    if is_scoped != 0 { sp.roots.is_scoped[ri] = 1 } else { sp.roots.is_scoped[ri] = 0 }
    sp.roots.target_kind[ri] = 0
    sp.roots.target_idx[ri] = -1
    sp.meta[3] = ri + 1
    sp.meta[11] = 0
    return ri
}

pub fn di_arg_count(sp: DiSpec) -> int { return sp.meta[0] }
pub fn di_binding_count(sp: DiSpec) -> int { return sp.meta[1] }
pub fn di_dep_count(sp: DiSpec) -> int { return sp.meta[2] }
pub fn di_root_count(sp: DiSpec) -> int { return sp.meta[3] }
pub fn di_err(sp: DiSpec) -> int { return sp.meta[8] }
pub fn di_err_idx(sp: DiSpec) -> int { return sp.meta[9] }
pub fn di_err_pos(sp: DiSpec) -> int { return sp.meta[10] }

fn di_emit_err_chain(mut o: CgOut, sp: DiSpec) -> int {
    let plen = sp.meta[14]
    mut k = 0
    while k < plen {
        if k > 0 { cg_emit_str(o, " -> ") }
        let bi = sp.err_path[k]
        if bi >= 0 && bi < sp.meta[1] {
            cg_emit_slice(o, sp.pool, sp.binds.contract_off[bi], sp.binds.contract_len[bi])
        }
        k += 1
    }
    return 0
}

pub fn di_format_error(sp: DiSpec, mut out: u8_buf, cap: int) -> int {
    mut o = cg_out_new(out, cap)
    let code = sp.meta[8]
    let idx = sp.meta[9]
    let pos = sp.meta[10]
    if code == 0 {
        cg_emit_str(o, "ok")
        return cg_out_len(o)
    }
    cg_emit_str(o, "di error (code=")
    cg_emit_int(o, code)
    cg_emit_str(o, "): ")
    if code == 2 { cg_emit_str(o, "syntax error at byte "); cg_emit_int(o, pos) }
    else if code == 3 { cg_emit_str(o, "missing // @di composition <Name>") }
    else if code == 4 {
        cg_emit_str(o, "duplicate binding for ")
        if idx >= 0 && idx < sp.meta[1] {
            cg_emit_slice(o, sp.pool, sp.binds.contract_off[idx], sp.binds.contract_len[idx])
        }
    }
    else if code == 5 {
        let is_root = sp.meta[15]
        let dep_i = sp.meta[16]
        cg_emit_str(o, "missing dependency '")
        if is_root != 0 && dep_i >= 0 && dep_i < sp.meta[3] {
            cg_emit_slice(o, sp.pool, sp.roots.contract_off[dep_i], sp.roots.contract_len[dep_i])
            cg_emit_str(o, "' required by root '")
            cg_emit_slice(o, sp.pool, sp.roots.name_off[dep_i], sp.roots.name_len[dep_i])
            cg_emit_str(o, "'")
        } else if dep_i >= 0 && dep_i < sp.meta[2] {
            cg_emit_slice(o, sp.pool, sp.deps.contract_off[dep_i], sp.deps.contract_len[dep_i])
            cg_emit_str(o, "'")
            if idx >= 0 && idx < sp.meta[1] {
                cg_emit_str(o, " required by '")
                cg_emit_slice(o, sp.pool, sp.binds.contract_off[idx], sp.binds.contract_len[idx])
                cg_emit_str(o, "'")
            }
        } else {
            cg_emit_str(o, "?'")
        }
    }
    else if code == 6 {
        if sp.meta[14] > 0 {
            cg_emit_str(o, "dependency cycle: ")
            di_emit_err_chain(o, sp)
        } else {
            cg_emit_str(o, "dependency cycle involving ")
            if idx >= 0 && idx < sp.meta[1] {
                cg_emit_slice(o, sp.pool, sp.binds.contract_off[idx], sp.binds.contract_len[idx])
            }
        }
    }
    else if code == 7 {
        if sp.meta[14] > 0 {
            cg_emit_str(o, "captive dependency: ")
            di_emit_err_chain(o, sp)
        } else {
            cg_emit_str(o, "captive dependency: singleton ")
            if idx >= 0 && idx < sp.meta[1] {
                cg_emit_slice(o, sp.pool, sp.binds.contract_off[idx], sp.binds.contract_len[idx])
            }
            cg_emit_str(o, " cannot depend on scoped or scope-disposable binding")
        }
    }
    else if code == 8 { cg_emit_str(o, "capacity overflow") }
    else if code == 9 {
        cg_emit_str(o, "non-scoped root ")
        if idx >= 0 && idx < sp.meta[3] {
            cg_emit_slice(o, sp.pool, sp.roots.name_off[idx], sp.roots.name_len[idx])
        }
        cg_emit_str(o, " depends on scoped or scope-disposable binding (use scoped_root)")
    }
    else if code == 10 { cg_emit_str(o, "ambiguous dependency match") }
    else if code == 11 {
        cg_emit_str(o, "unknown factory function ")
        if idx >= 0 && idx < sp.meta[1] {
            cg_emit_slice(o, sp.pool, sp.binds.factory_off[idx], sp.binds.factory_len[idx])
        }
    }
    else if code == 12 {
        cg_emit_str(o, "unknown impl struct ")
        if idx >= 0 && idx < sp.meta[1] {
            cg_emit_slice(o, sp.pool, sp.binds.impl_off[idx], sp.binds.impl_len[idx])
        }
    }
    else if code == 13 {
        cg_emit_str(o, "duplicate root name ")
        if idx >= 0 && idx < sp.meta[3] {
            cg_emit_slice(o, sp.pool, sp.roots.name_off[idx], sp.roots.name_len[idx])
        }
    }
    else if code == 14 { cg_emit_str(o, "override target binding not found") }
    else if code == 15 { cg_emit_str(o, "unknown base composition in extends") }
    else { cg_emit_str(o, "unknown error") }
    return cg_out_len(o)
}
