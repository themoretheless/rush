// Runtime checks for dimension parameters of functions, structures and tensors.

// Each path has a length, a parameter index (-1 for a single value),
// field indices leading to a Shape<s>, and an axis. A step of -1 visits
// every element of a sequence. A step -(2 + v) followed by a field
// visits that field only when variant v is active.
struct DimWalk { param: int, axis: int, path: Ints, paths: Ints, owners: Ints }

fn dim_walk(t: int, axis: int) -> DimWalk {
    return DimWalk { param: t, axis: axis, path: ints_new(4), paths: ints_new(8), owners: ints_new(4) }
}

fn dim_paths(mut f: Front, ty: int, mut walk: DimWalk) {
    let h = if f.ty.kind.d[ty] == K_MUT() { f.ty.a.d[ty] } else { ty }
    if walk.path.n >= DEEPEST_ARGS() || !ty_has(f, h, walk.param) { return }
    let k = f.ty.kind.d[h]
    let d = f.ty.a.d[h]
    if k == K_TUPLE() {
        for i in irange(0, tl_len(f.ty, d)) {
            ints_push(walk.path, i)
            dim_paths(f, tl_at(f.ty, d, i), walk)
            walk.path.n -= 1
        }
        return
    }
    if k == K_ARR() || k == K_RUN() || k == K_MRUN() || of_lang(f, h, LANG_LIST()) {
        ints_push(walk.path, 0 - 1)
        dim_paths(f, run_elem(f, h), walk)
        walk.path.n -= 1
        return
    }
    if k != K_NOM() { return }
    // A recursive type can be reached again through a list or enum.
    // Keep distinct siblings (e.g. the query and key layers).
    for i in irange(0, walk.owners.n) { if walk.owners.d[i] == h { return } }
    ints_push(walk.owners, h)
    if f.de.kind.d[d] == D_STRUCT() { dim_fields(f, h, d, walk) }
    if f.de.kind.d[d] == D_ENUM() {
        for i in irange(0, info(f, d, I_NFIELDS())) {
            let rec = variant_rec(f, d, i)
            for j in irange(0, f.de.pool.d[rec + VI_NFIELDS()]) {
                let field = f.de.pool.d[rec + VI_FIELDS()] + j * FI_SIZE()
                ints_push(walk.path, 0 - 2 - i)
                ints_push(walk.path, j)
                dim_paths(f, field_type(f, h, d, field), walk)
                walk.path.n -= 2
            }
        }
    }
    walk.owners.n -= 1
}

fn dim_fields(mut f: Front, h: int, d: int, mut walk: DimWalk) {
    let t = walk.param
    let axis = walk.axis
    let count = info(f, d, I_NFIELDS())
    // Tensor, and also a recorded tensor, stores its shape directly.
    // The rank alone after substitution no longer identifies the axes.
    for i in irange(0, count) {
        let raw = f.de.pool.d[field_rec(f, d, i) + FI_TYPE()]
        if f.ty.kind.d[raw] != K_ARR() || f.ty.a.d[raw] != TY_INT() { continue }
        let rank = f.ty.b.d[raw]
        if f.ty.kind.d[rank] != K_RANK() { continue }
        let dims = ty_subst(f.ty, f.ty.a.d[rank], info(f, d, I_GENS()), f.ty.b.d[h])
        // A whole shape s contributes one comparison for each of its
        // dynamic axes. A single dimension n may occur on several axes.
        if dims != t && f.ty.kind.d[dims] != K_DIMS() { continue }
        let axes = f.ty.a.d[dims]
        let many = if dims == t { 1 } else { tl_len(f.ty, axes) }
        for j in irange(0, many) {
            if dims != t && tl_at(f.ty, axes, j) != t { continue }
            ints_push(walk.paths, walk.path.n + 1)
            for k in irange(0, walk.path.n) { ints_push(walk.paths, walk.path.d[k]) }
            ints_push(walk.paths, i)
            ints_push(walk.paths, if dims == t { axis } else { j })
        }
    }
    for i in irange(0, count) {
        let ft = field_type(f, h, d, field_rec(f, d, i))
        ints_push(walk.path, i)
        dim_paths(f, ft, walk)
        walk.path.n -= 1
    }
}

fn dim_args(mut f: Front, d: int, t: int, axis: int) -> Ints {
    let types = info(f, d, I_PARAMS())
    mut walk = dim_walk(t, axis)
    for i in irange(0, tl_len(f.ty, types)) {
        ints_push(walk.path, i)
        dim_paths(f, tl_at(f.ty, types, i), walk)
        walk.path.n = 0
    }
    return walk.paths
}

fn dim_value(mut f: Front, ty: int, t: int, axis: int) -> Ints {
    mut walk = dim_walk(t, axis)
    ints_push(walk.path, 0 - 1)
    dim_paths(f, ty, walk)
    return walk.paths
}

// Prefer an unconditional source of the size. Without one, the first
// present axis in a sequence or active variant can bind the dimension.
fn dim_anchor(paths: Ints) -> int {
    mut w = 0
    while w < paths.n {
        let end = w + 1 + paths.d[w]
        mut j = w + 2
        while j < end && paths.d[j] >= 0 { j += 1 }
        if j == end { return w }
        w = end + 1
    }
    return 0 - 1
}

fn dim_root(mut f: Front, mut g: Low, paths: Ints, w: int, d: int, q: int) -> int {
    if q >= 0 { return q }
    let i = paths.d[w + 1]
    let rf = f.ast.rf.d[list_at(f.ast, dec(f.ast, f.de.node.d[d], R_PARAMS()), i)]
    let r = if rk(rf) == RK_LOCAL() { var_row(f, g, rnum(rf)) } else { g.s.ac.base.d[g.s.act] + i }
    return pl_through(f, g, g.s.vr.pl.d[r])
}

// Read one unconditional occurrence.
fn dim_read(mut f: Front, mut g: Low, paths: Ints, w: int, d: int, q: int) -> int {
    let end = w + 1 + paths.d[w]
    mut p = dim_root(f, g, paths, w, d, q)
    for j in irange(w + 2, end) { p = part_place(f, g, p, paths.d[j]) }
    return shape_at(f, g, p, paths.d[end])
}

// Name the two axes at the failing comparison. A type like Layer<_, _>
// on its own does not tell its user which fields are incompatible.
fn dim_label(mut f: Front, mut g: Low, paths: Ints, w: int, d: int) -> int {
    mut b = bytes_new(48)
    mut ty = info(f, d, I_SELF())
    if f.de.kind.d[d] == D_FN() {
        let i = paths.d[w + 1]
        if i < 0 {
            ty = info(f, d, I_RESULT())
            put_str(b, "result")
        } else {
            ty = tl_at(f.ty, info(f, d, I_PARAMS()), i)
            let p = list_at(f.ast, dec(f.ast, f.de.node.d[d], R_PARAMS()), i)
            put_name(b, f.nm, f.ast.a.d[p])
        }
        if f.ty.kind.d[ty] == K_MUT() { ty = f.ty.a.d[ty] }
    } else { put_name(b, f.nm, f.de.name.d[d]) }
    return dim_suffix(f, g, paths, w, ty, b)
}

fn dim_suffix(mut f: Front, mut g: Low, paths: Ints, w: int, ty0: int, mut b: Bytes) -> int {
    mut ty = ty0
    let end = w + 1 + paths.d[w]
    mut j = w + 2
    while j < end {
        let field = paths.d[j]
        let owner = f.ty.a.d[ty]
        j += 1
        if field == 0 - 1 {
            put_str(b, "[]")
            ty = run_elem(f, ty)
            continue
        }
        put(b, 46)
        if f.ty.kind.d[ty] == K_TUPLE() {
            put_int(b, field)
            ty = tl_at(f.ty, owner, field)
            continue
        }
        mut rec = 0
        mut index = field
        if field < 0 {
            let v = variant_rec(f, owner, 0 - 2 - field)
            put_name(b, f.nm, f.de.pool.d[v + VI_NAME()])
            put(b, 46)
            index = paths.d[j]
            j += 1
            rec = f.de.pool.d[v + VI_FIELDS()] + index * FI_SIZE()
        } else { rec = field_rec(f, owner, field) }
        let name = f.de.pool.d[rec + FI_NAME()]
        if name == 0 { put_int(b, index) } else { put_name(b, f.nm, name) }
        ty = field_type(f, ty, owner, rec)
    }
    put(b, 91)
    put_int(b, paths.d[end])
    put(b, 93)
    return name_of(g.m.names, b.d, 0, b.n)
}

fn dim_site(mut f: Front, mut g: Low, left: int, right: int, n: int, t: int) -> int {
    mut b = bytes_new(96)
    put_str(b, "expected equal sizes for dimension ")
    put_name(b, f.nm, f.pa.name.d[f.ty.a.d[t]])
    put_str(b, " (")
    if left == 0 { put_str(b, "first present size") } else { put_name(b, g.m.names, left) }
    put_str(b, " == ")
    put_name(b, g.m.names, right)
    put(b, 41)
    let site = site_text(f, g, K_SLICE(), n, name_of(g.m.names, b.d, 0, b.n))
    // Equality is symmetric. Optimisation can exchange the operands,
    // so the message names both axes and shows the unordered size pair.
    g.m.sites.shape.d[site] = 1
    return site
}

// Compare each occurrence against the same size, including a result
// reached by an early return. Keep the entry size, not a reference to
// the argument: a mutable parameter can be replaced inside the function.
struct DimBound { node: int, param: int, size: int, label: int }

// A zero label means that every path can be empty. Carry the first
// present size through branches and loop iterations. The initial -1
// cannot be a tensor extent, whereas 0 is a valid one.
struct DimMatch { size: int, slot: int }
fn dim_match(mut g: Low, size: int, label: int) -> DimMatch {
    if label != 0 { return DimMatch { size: size, slot: 0 - 1 } }
    let slot = cur_new(g, 1)
    cur_set(g, slot, size)
    return DimMatch { size: size, slot: slot }
}

fn dim_inputs(mut f: Front, mut g: Low, paths: Ints, d: int, q: int, n: int, t: int) -> DimBound {
    let anchor = dim_anchor(paths)
    let x = if anchor < 0 { num(g, 0 - 1) } else { dim_read(f, g, paths, anchor, d, q) }
    let label = if anchor < 0 { 0 } else { dim_label(f, g, paths, anchor, d) }
    mut bound = DimBound { node: n, param: t, size: x, label: label }
    bound.size = dim_compare(f, g, paths, anchor, d, q, bound)
    return bound
}

fn dim_compare(mut f: Front, mut g: Low, paths: Ints, skip: int, d: int, q: int, bound: DimBound) -> int {
    let expected = dim_match(g, bound.size, bound.label)
    mut w = 0
    while w < paths.n && g.dead == 0 {
        let end = w + 1 + paths.d[w]
        if w != skip {
            let right = dim_label(f, g, paths, w, d)
            let site = dim_site(f, g, bound.label, right, bound.node, bound.param)
            dim_check(f, g, paths, w + 2, end, dim_root(f, g, paths, w, d, q), expected, site)
        }
        w = end + 1
    }
    return if expected.slot < 0 { expected.size } else { g.cur.d[expected.slot] }
}

// Lower a single path. Tests for a list or an enum surround the
// remaining steps, so no field or element is read speculatively.
fn dim_check(mut f: Front, mut g: Low, path: Ints, from: int, end: int, q: int, expected: DimMatch, site: int) {
    mut p = q
    mut i = from
    while i < end && g.dead == 0 {
        let step = path.d[i]
        i += 1
        if step >= 0 { p = part_place(f, g, p, step) ; continue }
        if step == 0 - 1 {
            let e = run_elem(f, g.s.pl.ty.d[p])
            let v = run_seen(f, g, p)
            mem_use(g, v, g.m.pos)
            let w = g.w.n
            if expected.slot >= 0 { ints_push(g.w, expected.slot) }
            let c = count_open(g, num(g, 0), part(g, v, 1), w)
            if g.dead == 0 { dim_check(f, g, path, i, end, run_place(f, g, v, e, count_at(g, c)), expected, site) }
            count_close(g, c)
        } else {
            let which = 0 - 2 - step
            let yes = join_open(g, 0)
            let next = join_open(g, 0)
            edge_pair(g, is_variant(g, p, which), yes, next)
            join_close(g, yes)
            if g.dead == 0 { dim_check(f, g, path, i, end, place_variant(g, p, which), expected, site) }
            edge_to(g, next, no_val())
            join_close(g, next)
        }
        return
    }
    if g.dead != 0 { return }
    let actual = shape_at(f, g, p, path.d[end])
    mut size = expected.size
    if expected.slot >= 0 {
        let prev = g.cur.d[expected.slot]
        size = choose(g, icmp(g, C_LT(), T_I64(), prev, num(g, 0)), actual, prev)
        cur_set(g, expected.slot, size)
    }
    must(g, icmp(g, C_EQ(), T_I64(), size, actual), site)
}

fn dim_axes(f: Front, arg: int) -> int {
    if f.ty.kind.d[arg] == K_DIMS() { return tl_len(f.ty, f.ty.a.d[arg]) }
    return if size_open(f, arg) { 1 } else { 0 }
}

fn dim_layer(f: Front, ty: int) -> bool {
    if f.ty.kind.d[ty] != K_NOM() || f.ty.b.d[ty] == 0 || f.de.kind.d[f.ty.a.d[ty]] != D_STRUCT() { return false }
    let args = f.ty.b.d[ty]
    for i in irange(0, tl_len(f.ty, args)) {
        let arg = tl_at(f.ty, args, i)
        for axis in irange(0, dim_axes(f, arg)) { if dim_dynamic(f, arg, axis) { return true } }
    }
    return false
}

fn dim_dynamic(f: Front, arg: int, axis: int) -> bool {
    if f.ty.kind.d[arg] != K_DIMS() { return size_open(f, arg) }
    return size_open(f, ty_head(f.ty, tl_at(f.ty, f.ty.a.d[arg], axis)))
}

fn dim_parameters(mut f: Front, mut g: Low, d: int) -> bool {
    mut check_result = false
    for i in irange(0, tl_len(f.ty, g.s.pars)) {
        let t = tl_at(f.ty, g.s.pars, i)
        if f.ty.kind.d[t] != K_PAR() || f.ty.b.d[t] != PK_NUM() { continue }
        let arg = cty(f, g, t)
        for axis in irange(0, dim_axes(f, arg)) {
            if !dim_dynamic(f, arg, axis) || g.dead == 1 { continue }
            let paths = dim_args(f, d, t, axis)
            if paths.n == 0 { continue }
            let result = info(f, d, I_RESULT())
            if !check_result && ty_has(f, result, t) && dim_value(f, result, t, axis).n > 0 { check_result = true }
            let bound = dim_inputs(f, g, paths, d, 0 - 1, f.de.node.d[d], t)
            ints_push(g.s.ext.sizes, g.s.act)
            ints_push(g.s.ext.sizes, t)
            ints_push(g.s.ext.sizes, axis)
            ints_push(g.s.ext.sizes, bound.size)
            ints_push(g.s.ext.sizes, bound.label)
        }
    }
    return check_result
}

fn dim_results(mut f: Front, mut g: Low, d: int, v: int, ty: int) {
    mut i = g.s.ext.sizes.n
    while i >= 5 && g.dead == 0 {
        i -= 5
        if g.s.ext.sizes.d[i] != g.s.act { break }
        let t = g.s.ext.sizes.d[i + 1]
        let paths = dim_value(f, info(f, d, I_RESULT()), t, g.s.ext.sizes.d[i + 2])
        if paths.n == 0 { continue }
        let q = pl_through(f, g, place_val(g, v, row(f, g, ty), ty))
        let bound = DimBound { node: f.de.node.d[d], param: t, size: g.s.ext.sizes.d[i + 3], label: g.s.ext.sizes.d[i + 4] }
        dim_compare(f, g, paths, 0 - 1, d, q, bound)
    }
}

// A concrete Mat<_, _> alone cannot tell whether an axis was named
// in this scope. Check the original type, including a surrounding layer.
fn dim_binding(mut f: Front, mut g: Low, raw: int, v: int, ty: int, n: int) {
    if g.s.ext.sizes.n == 0 || g.dead == 1 || v == no_val() { return }
    let h = ty_full(f.ty, raw)
    if (f.ty.flags.d[h] & TF_PAR()) == 0 { return }
    let named = if f.ty.kind.d[h] == K_MUT() { f.ty.a.d[h] } else { h }
    mut a = g.s.act
    while a >= 0 {
        mut i = g.s.ext.sizes.n
        while i >= 5 && g.dead == 0 {
            i -= 5
            if g.s.ext.sizes.d[i] != a { continue }
            let t = g.s.ext.sizes.d[i + 1]
            if !ty_has(f, named, t) { continue }
            let paths = dim_value(f, named, t, g.s.ext.sizes.d[i + 2])
            if paths.n == 0 { continue }
            let q = pl_through(f, g, place_val(g, v, row(f, g, ty), ty))
            let expected = dim_match(g, g.s.ext.sizes.d[i + 3], g.s.ext.sizes.d[i + 4])
            mut w = 0
            while w < paths.n && g.dead == 0 {
                mut b = bytes_new(48)
                put_name(b, g.m.names, src_name(f, g, n))
                let label = dim_suffix(f, g, paths, w, named, b)
                let site = dim_site(f, g, g.s.ext.sizes.d[i + 4], label, n, t)
                dim_check(f, g, paths, w + 2, w + 1 + paths.d[w], q, expected, site)
                w += paths.d[w] + 2
            }
        }
        a = g.s.ac.up.d[a]
    }
}

fn dim_struct(mut f: Front, mut g: Low, ty: int, q: int, n: int) {
    let d = f.ty.a.d[ty]
    let pars = info(f, d, I_GENS())
    for i in irange(0, tl_len(f.ty, pars)) {
        let t = tl_at(f.ty, pars, i)
        if f.ty.kind.d[t] != K_PAR() || f.ty.b.d[t] != PK_NUM() { continue }
        let arg = ty_arg(f, ty, i)
        for axis in irange(0, dim_axes(f, arg)) {
            if !dim_dynamic(f, arg, axis) || g.dead == 1 { continue }
            let paths = dim_value(f, info(f, d, I_SELF()), t, axis)
            if paths.n == 0 || (paths.d[0] + 2 == paths.n && dim_anchor(paths) >= 0) { continue }
            dim_inputs(f, g, paths, d, q, n, t)
        }
    }
}

// Refining a value such as Dense<_, _> to Dense<2, 3> needs the
// same check as refining its weight. Compare real axes, never the
// numeric arguments of the target instance (which already say 2, 3).
fn dim_fixed(mut f: Front, mut g: Low, q: int, ty: int, n: int) {
    let d = f.ty.a.d[ty]
    let pars = info(f, d, I_GENS())
    for i in irange(0, tl_len(f.ty, pars)) {
        let t = tl_at(f.ty, pars, i)
        if f.ty.kind.d[t] != K_PAR() || f.ty.b.d[t] != PK_NUM() { continue }
        let arg = ty_arg(f, ty, i)
        let count = if f.ty.kind.d[arg] == K_NUM() { 1 } else { dim_axes(f, arg) }
        for axis in irange(0, count) {
            let size = if f.ty.kind.d[arg] == K_NUM() { arg } else { tl_at(f.ty, f.ty.a.d[arg], axis) }
            if f.ty.kind.d[size] != K_NUM() || size_open(f, size) || g.dead == 1 { continue }
            let paths = dim_value(f, info(f, d, I_SELF()), t, axis)
            if paths.n == 0 { continue }
            mut b = bytes_new(16)
            put_int(b, f.ty.a.d[size])
            let bound = DimBound { node: n, param: t, size: num(g, f.ty.a.d[size]), label: name_of(g.m.names, b.d, 0, b.n) }
            dim_compare(f, g, paths, 0 - 1, d, q, bound)
        }
    }
}

// The element type can also narrow when an array becomes a list or run.
fn dim_elems(mut f: Front, mut g: Low, q: int, want: int, n: int, depth: int) {
    let e = run_elem(f, g.s.pl.ty.d[q])
    let v = run_seen(f, g, q)
    mem_use(g, v, n)
    let c = count_open(g, num(g, 0), part(g, v, 1), g.w.n)
    if g.dead == 0 {
        let p = run_place(f, g, v, e, count_at(g, c))
        dim_narrow(f, g, p, want, n, depth + 1)
    }
    count_close(g, c)
}

// A variant only promises the dimensions of its active payload. A
// collection promises them for every element, including the last one.
fn dim_narrow(mut f: Front, mut g: Low, q: int, to: int, n: int, depth: int) {
    let ty = g.s.pl.ty.d[q]
    if g.dead == 1 || shape_conversion(f, ty, to) == 0 { return }
    if depth >= DEEPEST_ARGS() {
        low_err(f, g, 901, n)
        say(f, "cannot check dimensions through a recursive value; give the tensor its sizes before storing it")
        return
    }
    let k = f.ty.kind.d[ty]
    if k == K_ARR() || k == K_RUN() || k == K_MRUN() || of_lang(f, ty, LANG_LIST()) {
        dim_elems(f, g, q, run_elem(f, to), n, depth)
        return
    }
    if k == K_TUPLE() {
        for i in irange(0, tl_len(f.ty, f.ty.a.d[to])) {
            if g.dead == 0 { dim_narrow(f, g, part_place(f, g, q, i), tl_at(f.ty, f.ty.a.d[to], i), n, depth + 1) }
        }
        return
    }
    if k != K_NOM() { return }
    let d = f.ty.a.d[ty]
    if f.de.kind.d[d] == D_STRUCT() {
        dim_fixed(f, g, q, to, n)
        if of_lang(f, ty, LANG_TENSOR()) { return }
        for i in irange(0, info(f, d, I_NFIELDS())) {
            let rec = field_rec(f, d, i)
            let ft = field_type(f, to, d, rec)
            // Direct tensor axes were compared with the structure's
            // own parameter names above. A field of type T can hide
            // an entire layer, so also descend into type arguments.
            if of_lang(f, f.de.pool.d[rec + FI_TYPE()], LANG_TENSOR()) { continue }
            if g.dead == 0 && shape_conversion(f, field_type(f, ty, d, rec), ft) != 0 {
                dim_narrow(f, g, part_place(f, g, q, i), ft, n, depth + 1)
            }
        }
    }
    if f.de.kind.d[d] == D_ENUM() {
        for i in irange(0, info(f, d, I_NFIELDS())) {
            let rec = variant_rec(f, d, i)
            if f.de.pool.d[rec + VI_NFIELDS()] == 0 || g.dead == 1 { continue }
            let yes = join_open(g, 0)
            let next = join_open(g, 0)
            edge_pair(g, is_variant(g, q, i), yes, next)
            join_close(g, yes)
            if g.dead == 0 {
                let p = place_variant(g, q, i)
                for j in irange(0, f.de.pool.d[rec + VI_NFIELDS()]) {
                    let ft = field_type(f, to, d, f.de.pool.d[rec + VI_FIELDS()] + j * FI_SIZE())
                    if g.dead == 0 { dim_narrow(f, g, part_place(f, g, p, j), ft, n, depth + 1) }
                }
            }
            edge_to(g, next, no_val())
            join_close(g, next)
        }
    }
}

// Read the size in the function that binds the parameter (also from a closure).
fn dim_of_arg(mut f: Front, mut g: Low, t: int, n: int) -> int {
    mut a = g.s.act
    while a >= 0 {
        let d = g.s.ac.d.d[a]
        if g.s.ac.clo.d[a] == 0 && f.de.kind.d[d] == D_FN() {
            mut i = g.s.ext.sizes.n
            while i >= 5 {
                i -= 5
                if g.s.ext.sizes.d[i] == a && g.s.ext.sizes.d[i + 1] == t {
                    let size = g.s.ext.sizes.d[i + 3]
                    if g.s.ext.sizes.d[i + 4] == 0 {
                        mut b = bytes_new(64)
                        put_str(b, "no input tensor supplies dimension ")
                        put_name(b, f.nm, f.pa.name.d[f.ty.a.d[t]])
                        let site = site_text(f, g, K_MISSING(), n, name_of(g.m.names, b.d, 0, b.n))
                        must(g, icmp(g, C_GE(), T_I64(), size, num(g, 0)), site)
                    }
                    return size
                }
            }
            let paths = dim_args(f, d, t, 0)
            let anchor = dim_anchor(paths)
            if anchor >= 0 { return dim_read(f, g, paths, anchor, d, 0 - 1) }
        }
        a = g.s.ac.up.d[a]
    }
    low_err(f, g, 901, n)
    say(f, "the size this name stands for is only known when the program runs, and no parameter of the function has it in its shape")
    return num(g, 0)
}
