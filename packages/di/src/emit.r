// Pure.DI zero-overhead Rush code emitter (uses codegen CgOut + lifecycle Scope/SyncGate).
//
// Rush 0.1.0 invariants honored by generated code:
// - Never names a field or variable `scope` (reserved keyword); uses `di_scope` / `sc_ref`.
// - Partial struct literals zero-initialize omitted cache slots safely.
// - Returning `dyn Trait` always returns either a direct literal/factory call or a struct field.
// - `scope_register` always receives a concrete `T: Disposable` and a `mut sc_ref: Scope` local.

fn _di_emit_comp_name(mut o: CgOut, sp: DiSpec) -> int {
    return cg_emit_slice(o, sp.pool, sp.meta[6], sp.meta[7])
}

fn _di_emit_pool(mut o: CgOut, sp: DiSpec, off: int, n: int) -> int {
    return cg_emit_slice(o, sp.pool, off, n)
}

fn _di_emit_dep_expr(mut o: CgOut, sp: DiSpec, di: int) -> int {
    let tk = sp.deps.target_kind[di]
    let ti = sp.deps.target_idx[di]
    if tk == 1 {
        cg_emit_str(o, "comp.arg_")
        return _di_emit_pool(o, sp, sp.args.name_off[ti], sp.args.name_len[ti])
    }
    cg_emit_str(o, "_")
    _di_emit_comp_name(o, sp)
    cg_emit_str(o, "_resolve_")
    cg_emit_int(o, ti)
    if sp.binds.needs_scope[ti] != 0 {
        return cg_emit_str(o, "(comp, sc)")
    }
    return cg_emit_str(o, "(comp)")
}

fn _di_emit_ctor_expr(mut o: CgOut, sp: DiSpec, bi: int) -> int {
    let f_len = sp.binds.factory_len[bi]
    if f_len > 0 {
        _di_emit_pool(o, sp, sp.binds.factory_off[bi], f_len)
        cg_emit_str(o, "(")
        mut di = sp.binds.dfirst[bi]
        mut k = 0
        while di >= 0 {
            if k > 0 { cg_emit_str(o, ", ") }
            cg_emit_str(o, "d")
            cg_emit_int(o, k)
            k += 1
            di = sp.deps.next[di]
        }
        return cg_emit_str(o, ")")
    }
    _di_emit_pool(o, sp, sp.binds.impl_off[bi], sp.binds.impl_len[bi])
    cg_emit_str(o, " { ")
    mut di = sp.binds.dfirst[bi]
    mut k = 0
    while di >= 0 {
        if k > 0 { cg_emit_str(o, ", ") }
        _di_emit_pool(o, sp, sp.deps.field_off[di], sp.deps.field_len[di])
        cg_emit_str(o, ": d")
        cg_emit_int(o, k)
        k += 1
        di = sp.deps.next[di]
    }
    return cg_emit_str(o, " }")
}

fn _di_emit_dep_locals(mut o: CgOut, sp: DiSpec, bi: int, indent: str) -> int {
    mut di = sp.binds.dfirst[bi]
    mut k = 0
    while di >= 0 {
        cg_emit_str(o, indent)
        cg_emit_str(o, "mut d")
        cg_emit_int(o, k)
        cg_emit_str(o, " = ")
        _di_emit_dep_expr(o, sp, di)
        cg_emit_nl(o)
        k += 1
        di = sp.deps.next[di]
    }
    return cg_out_err(o)
}

fn _di_emit_comp_struct(mut o: CgOut, sp: DiSpec) -> int {
    let na = sp.meta[0]
    let nb = sp.meta[1]
    let has_ts_disp = sp.meta[13]

    cg_emit_str(o, "struct ")
    _di_emit_comp_name(o, sp)
    cg_emit_str(o, " {")
    cg_emit_nl(o)

    mut ai = 0
    while ai < na {
        cg_emit_str(o, "    arg_")
        _di_emit_pool(o, sp, sp.args.name_off[ai], sp.args.name_len[ai])
        cg_emit_str(o, ": ")
        _di_emit_pool(o, sp, sp.args.ty_off[ai], sp.args.ty_len[ai])
        cg_emit_str(o, ",")
        cg_emit_nl(o)
        ai += 1
    }

    mut bi = 0
    while bi < nb {
        if sp.binds.lifetime[bi] == 2 {
            let fl = sp.binds.flags[bi]
            if (fl & 2) != 0 {
                cg_emit_str(o, "    s_")
                cg_emit_int(o, bi)
                cg_emit_str(o, "_gate: SyncGate,")
                cg_emit_nl(o)
            } else {
                cg_emit_str(o, "    s_")
                cg_emit_int(o, bi)
                cg_emit_str(o, "_init: int,")
                cg_emit_nl(o)
            }
            cg_emit_str(o, "    s_")
            cg_emit_int(o, bi)
            cg_emit_str(o, "_val: ")
            _di_emit_pool(o, sp, sp.binds.impl_off[bi], sp.binds.impl_len[bi])
            cg_emit_str(o, ",")
            cg_emit_nl(o)
        }
        bi += 1
    }

    if has_ts_disp != 0 {
        cg_emit_str(o, "    di_scope_lock: atomic_i64,")
        cg_emit_nl(o)
    }
    cg_emit_str(o, "    di_scope: Scope")
    cg_emit_nl(o)
    cg_emit_str(o, "}")
    cg_emit_nl(o)
    cg_emit_nl(o)

    // Constructor: pub fn <Comp>_new(...) -> <Comp>
    cg_emit_str(o, "pub fn ")
    _di_emit_comp_name(o, sp)
    cg_emit_str(o, "_new(")
    ai = 0
    while ai < na {
        if ai > 0 { cg_emit_str(o, ", ") }
        cg_emit_str(o, "mut ")
        _di_emit_pool(o, sp, sp.args.name_off[ai], sp.args.name_len[ai])
        cg_emit_str(o, ": ")
        _di_emit_pool(o, sp, sp.args.ty_off[ai], sp.args.ty_len[ai])
        ai += 1
    }
    cg_emit_str(o, ") -> ")
    _di_emit_comp_name(o, sp)
    cg_emit_str(o, " {")
    cg_emit_nl(o)
    cg_emit_str(o, "    return ")
    _di_emit_comp_name(o, sp)
    cg_emit_str(o, " {")
    cg_emit_nl(o)
    ai = 0
    while ai < na {
        cg_emit_str(o, "        arg_")
        _di_emit_pool(o, sp, sp.args.name_off[ai], sp.args.name_len[ai])
        cg_emit_str(o, ": ")
        _di_emit_pool(o, sp, sp.args.name_off[ai], sp.args.name_len[ai])
        cg_emit_str(o, ",")
        cg_emit_nl(o)
        ai += 1
    }
    bi = 0
    while bi < nb {
        if sp.binds.lifetime[bi] == 2 {
            let fl = sp.binds.flags[bi]
            if (fl & 2) != 0 {
                cg_emit_str(o, "        s_")
                cg_emit_int(o, bi)
                cg_emit_str(o, "_gate: sync_gate_new(),")
                cg_emit_nl(o)
            } else {
                cg_emit_str(o, "        s_")
                cg_emit_int(o, bi)
                cg_emit_str(o, "_init: 0,")
                cg_emit_nl(o)
            }
        }
        bi += 1
    }
    if has_ts_disp != 0 {
        cg_emit_str(o, "        di_scope_lock: atomic_i64(0),")
        cg_emit_nl(o)
    }
    cg_emit_str(o, "        di_scope: scope_new(8)")
    cg_emit_nl(o)
    cg_emit_str(o, "    }")
    cg_emit_nl(o)
    cg_emit_str(o, "}")
    cg_emit_nl(o)
    cg_emit_nl(o)

    // Destructor: pub fn <Comp>_close(mut comp: <Comp>) -> int
    cg_emit_str(o, "pub fn ")
    _di_emit_comp_name(o, sp)
    cg_emit_str(o, "_close(mut comp: ")
    _di_emit_comp_name(o, sp)
    cg_emit_str(o, ") -> int {")
    cg_emit_nl(o)
    cg_emit_str(o, "    mut sc_ref: Scope = comp.di_scope")
    cg_emit_nl(o)
    cg_emit_str(o, "    return scope_close(sc_ref)")
    cg_emit_nl(o)
    cg_emit_str(o, "}")
    cg_emit_nl(o)
    cg_emit_nl(o)
    return cg_out_err(o)
}

fn _di_emit_scope_struct(mut o: CgOut, sp: DiSpec) -> int {
    let nb = sp.meta[1]
    cg_emit_str(o, "struct ")
    _di_emit_comp_name(o, sp)
    cg_emit_str(o, "Scope {")
    cg_emit_nl(o)

    mut bi = 0
    while bi < nb {
        let lt = sp.binds.lifetime[bi]
        let fl = sp.binds.flags[bi]
        if lt == 1 {
            cg_emit_str(o, "    sc_")
            cg_emit_int(o, bi)
            cg_emit_str(o, "_init: int,")
            cg_emit_nl(o)
            cg_emit_str(o, "    sc_")
            cg_emit_int(o, bi)
            cg_emit_str(o, "_val: ")
            _di_emit_pool(o, sp, sp.binds.impl_off[bi], sp.binds.impl_len[bi])
            cg_emit_str(o, ",")
            cg_emit_nl(o)
        } else if lt == 0 && (fl & 1) != 0 {
            cg_emit_str(o, "    t_")
            cg_emit_int(o, bi)
            cg_emit_str(o, "_val: ")
            _di_emit_pool(o, sp, sp.binds.impl_off[bi], sp.binds.impl_len[bi])
            cg_emit_str(o, ",")
            cg_emit_nl(o)
        }
        bi += 1
    }

    cg_emit_str(o, "    di_scope: Scope")
    cg_emit_nl(o)
    cg_emit_str(o, "}")
    cg_emit_nl(o)
    cg_emit_nl(o)

    // Constructor: pub fn <Comp>_scope_new() -> <Comp>Scope
    cg_emit_str(o, "pub fn ")
    _di_emit_comp_name(o, sp)
    cg_emit_str(o, "_scope_new() -> ")
    _di_emit_comp_name(o, sp)
    cg_emit_str(o, "Scope {")
    cg_emit_nl(o)
    cg_emit_str(o, "    return ")
    _di_emit_comp_name(o, sp)
    cg_emit_str(o, "Scope {")
    cg_emit_nl(o)
    bi = 0
    while bi < nb {
        if sp.binds.lifetime[bi] == 1 {
            cg_emit_str(o, "        sc_")
            cg_emit_int(o, bi)
            cg_emit_str(o, "_init: 0,")
            cg_emit_nl(o)
        }
        bi += 1
    }
    cg_emit_str(o, "        di_scope: scope_new(8)")
    cg_emit_nl(o)
    cg_emit_str(o, "    }")
    cg_emit_nl(o)
    cg_emit_str(o, "}")
    cg_emit_nl(o)
    cg_emit_nl(o)

    // Destructor: pub fn <Comp>_scope_close(mut sc: <Comp>Scope) -> int
    cg_emit_str(o, "pub fn ")
    _di_emit_comp_name(o, sp)
    cg_emit_str(o, "_scope_close(mut sc: ")
    _di_emit_comp_name(o, sp)
    cg_emit_str(o, "Scope) -> int {")
    cg_emit_nl(o)
    cg_emit_str(o, "    mut sc_ref: Scope = sc.di_scope")
    cg_emit_nl(o)
    cg_emit_str(o, "    return scope_close(sc_ref)")
    cg_emit_nl(o)
    cg_emit_str(o, "}")
    cg_emit_nl(o)
    cg_emit_nl(o)
    return cg_out_err(o)
}

fn _di_emit_resolver(mut o: CgOut, sp: DiSpec, bi: int) -> int {
    let lt = sp.binds.lifetime[bi]
    let fl = sp.binds.flags[bi]
    let disp = (fl & 1) != 0
    let ts = (fl & 2) != 0

    cg_emit_str(o, "fn _")
    _di_emit_comp_name(o, sp)
    cg_emit_str(o, "_resolve_")
    cg_emit_int(o, bi)
    cg_emit_str(o, "(mut comp: ")
    _di_emit_comp_name(o, sp)
    if sp.binds.needs_scope[bi] != 0 {
        cg_emit_str(o, ", mut sc: ")
        _di_emit_comp_name(o, sp)
        cg_emit_str(o, "Scope")
    }
    cg_emit_str(o, ") -> ")
    _di_emit_pool(o, sp, sp.binds.contract_off[bi], sp.binds.contract_len[bi])
    cg_emit_str(o, " {")
    cg_emit_nl(o)

    if lt == 2 && ts {
        cg_emit_str(o, "    let gate: SyncGate = comp.s_")
        cg_emit_int(o, bi)
        cg_emit_str(o, "_gate")
        cg_emit_nl(o)
        cg_emit_str(o, "    if gate.is_ready() != 0 { return comp.s_")
        cg_emit_int(o, bi)
        cg_emit_str(o, "_val }")
        cg_emit_nl(o)
        cg_emit_str(o, "    if gate.try_begin() != 0 {")
        cg_emit_nl(o)
        _di_emit_dep_locals(o, sp, bi, "        ")
        cg_emit_str(o, "        comp.s_")
        cg_emit_int(o, bi)
        cg_emit_str(o, "_val = ")
        _di_emit_ctor_expr(o, sp, bi)
        cg_emit_nl(o)
        if disp {
            cg_emit_str(o, "        let slock: atomic_i64 = comp.di_scope_lock")
            cg_emit_nl(o)
            cg_emit_str(o, "        while slock.cas(0, 1) == 0 {}")
            cg_emit_nl(o)
            cg_emit_str(o, "        mut sc_ref: Scope = comp.di_scope")
            cg_emit_nl(o)
            cg_emit_str(o, "        let _dr = scope_register(sc_ref, comp.s_")
            cg_emit_int(o, bi)
            cg_emit_str(o, "_val)")
            cg_emit_nl(o)
            cg_emit_str(o, "        slock.swap(0)")
            cg_emit_nl(o)
        }
        cg_emit_str(o, "        gate.finish()")
        cg_emit_nl(o)
        cg_emit_str(o, "        return comp.s_")
        cg_emit_int(o, bi)
        cg_emit_str(o, "_val")
        cg_emit_nl(o)
        cg_emit_str(o, "    }")
        cg_emit_nl(o)
        cg_emit_str(o, "    gate.wait_ready()")
        cg_emit_nl(o)
        cg_emit_str(o, "    return comp.s_")
        cg_emit_int(o, bi)
        cg_emit_str(o, "_val")
        cg_emit_nl(o)
    } else if lt == 2 {
        cg_emit_str(o, "    if comp.s_")
        cg_emit_int(o, bi)
        cg_emit_str(o, "_init != 0 { return comp.s_")
        cg_emit_int(o, bi)
        cg_emit_str(o, "_val }")
        cg_emit_nl(o)
        _di_emit_dep_locals(o, sp, bi, "    ")
        cg_emit_str(o, "    comp.s_")
        cg_emit_int(o, bi)
        cg_emit_str(o, "_val = ")
        _di_emit_ctor_expr(o, sp, bi)
        cg_emit_nl(o)
        cg_emit_str(o, "    comp.s_")
        cg_emit_int(o, bi)
        cg_emit_str(o, "_init = 1")
        cg_emit_nl(o)
        if disp {
            cg_emit_str(o, "    mut sc_ref: Scope = comp.di_scope")
            cg_emit_nl(o)
            cg_emit_str(o, "    let _dr = scope_register(sc_ref, comp.s_")
            cg_emit_int(o, bi)
            cg_emit_str(o, "_val)")
            cg_emit_nl(o)
        }
        cg_emit_str(o, "    return comp.s_")
        cg_emit_int(o, bi)
        cg_emit_str(o, "_val")
        cg_emit_nl(o)
    } else if lt == 1 {
        cg_emit_str(o, "    if sc.sc_")
        cg_emit_int(o, bi)
        cg_emit_str(o, "_init != 0 { return sc.sc_")
        cg_emit_int(o, bi)
        cg_emit_str(o, "_val }")
        cg_emit_nl(o)
        _di_emit_dep_locals(o, sp, bi, "    ")
        cg_emit_str(o, "    sc.sc_")
        cg_emit_int(o, bi)
        cg_emit_str(o, "_val = ")
        _di_emit_ctor_expr(o, sp, bi)
        cg_emit_nl(o)
        cg_emit_str(o, "    sc.sc_")
        cg_emit_int(o, bi)
        cg_emit_str(o, "_init = 1")
        cg_emit_nl(o)
        if disp {
            cg_emit_str(o, "    mut sc_ref: Scope = sc.di_scope")
            cg_emit_nl(o)
            cg_emit_str(o, "    let _dr = scope_register(sc_ref, sc.sc_")
            cg_emit_int(o, bi)
            cg_emit_str(o, "_val)")
            cg_emit_nl(o)
        }
        cg_emit_str(o, "    return sc.sc_")
        cg_emit_int(o, bi)
        cg_emit_str(o, "_val")
        cg_emit_nl(o)
    } else if disp {
        _di_emit_dep_locals(o, sp, bi, "    ")
        cg_emit_str(o, "    sc.t_")
        cg_emit_int(o, bi)
        cg_emit_str(o, "_val = ")
        _di_emit_ctor_expr(o, sp, bi)
        cg_emit_nl(o)
        cg_emit_str(o, "    mut sc_ref: Scope = sc.di_scope")
        cg_emit_nl(o)
        cg_emit_str(o, "    let _dr = scope_register(sc_ref, sc.t_")
        cg_emit_int(o, bi)
        cg_emit_str(o, "_val)")
        cg_emit_nl(o)
        cg_emit_str(o, "    return sc.t_")
        cg_emit_int(o, bi)
        cg_emit_str(o, "_val")
        cg_emit_nl(o)
    } else {
        _di_emit_dep_locals(o, sp, bi, "    ")
        cg_emit_str(o, "    return ")
        _di_emit_ctor_expr(o, sp, bi)
        cg_emit_nl(o)
    }

    cg_emit_str(o, "}")
    cg_emit_nl(o)
    cg_emit_nl(o)
    return cg_out_err(o)
}

fn _di_emit_root(mut o: CgOut, sp: DiSpec, ri: int) -> int {
    cg_emit_str(o, "pub fn ")
    _di_emit_comp_name(o, sp)
    cg_emit_str(o, "_")
    _di_emit_pool(o, sp, sp.roots.name_off[ri], sp.roots.name_len[ri])
    cg_emit_str(o, "(mut comp: ")
    _di_emit_comp_name(o, sp)
    if sp.roots.is_scoped[ri] != 0 {
        cg_emit_str(o, ", mut sc: ")
        _di_emit_comp_name(o, sp)
        cg_emit_str(o, "Scope")
    }
    cg_emit_str(o, ") -> ")
    _di_emit_pool(o, sp, sp.roots.contract_off[ri], sp.roots.contract_len[ri])
    cg_emit_str(o, " {")
    cg_emit_nl(o)
    cg_emit_str(o, "    return ")
    let tk = sp.roots.target_kind[ri]
    let ti = sp.roots.target_idx[ri]
    if tk == 1 {
        cg_emit_str(o, "comp.arg_")
        _di_emit_pool(o, sp, sp.args.name_off[ti], sp.args.name_len[ti])
    } else {
        cg_emit_str(o, "_")
        _di_emit_comp_name(o, sp)
        cg_emit_str(o, "_resolve_")
        cg_emit_int(o, ti)
        if sp.binds.needs_scope[ti] != 0 {
            cg_emit_str(o, "(comp, sc)")
        } else {
            cg_emit_str(o, "(comp)")
        }
    }
    cg_emit_nl(o)
    cg_emit_str(o, "}")
    cg_emit_nl(o)
    cg_emit_nl(o)

    if sp.roots.is_scoped[ri] != 0 {
        cg_emit_str(o, "pub fn ")
        _di_emit_comp_name(o, sp)
        cg_emit_str(o, "_with_")
        _di_emit_pool(o, sp, sp.roots.name_off[ri], sp.roots.name_len[ri])
        cg_emit_str(o, "(mut comp: ")
        _di_emit_comp_name(o, sp)
        cg_emit_str(o, ", f: fn(")
        _di_emit_pool(o, sp, sp.roots.contract_off[ri], sp.roots.contract_len[ri])
        cg_emit_str(o, ") -> int) -> int {")
        cg_emit_nl(o)
        cg_emit_str(o, "    mut sc = ")
        _di_emit_comp_name(o, sp)
        cg_emit_str(o, "_scope_new()")
        cg_emit_nl(o)
        cg_emit_str(o, "    let root = ")
        _di_emit_comp_name(o, sp)
        cg_emit_str(o, "_")
        _di_emit_pool(o, sp, sp.roots.name_off[ri], sp.roots.name_len[ri])
        cg_emit_str(o, "(comp, sc)")
        cg_emit_nl(o)
        cg_emit_str(o, "    let res = f(root)")
        cg_emit_nl(o)
        cg_emit_str(o, "    let _ce = ")
        _di_emit_comp_name(o, sp)
        cg_emit_str(o, "_scope_close(sc)")
        cg_emit_nl(o)
        cg_emit_str(o, "    return res")
        cg_emit_nl(o)
        cg_emit_str(o, "}")
        cg_emit_nl(o)
        cg_emit_nl(o)
    }
    return cg_out_err(o)
}

fn _di_emit_impl_blocks(mut o: CgOut, sp: DiSpec) -> int {
    let nr = sp.meta[3]
    let has_scope = sp.meta[12]

    cg_emit_str(o, "impl ")
    _di_emit_comp_name(o, sp)
    cg_emit_str(o, " {")
    cg_emit_nl(o)

    mut ri = 0
    while ri < nr {
        cg_emit_str(o, "    fn ")
        _di_emit_pool(o, sp, sp.roots.name_off[ri], sp.roots.name_len[ri])
        if sp.roots.is_scoped[ri] != 0 {
            cg_emit_str(o, "(mut self, mut sc: ")
            _di_emit_comp_name(o, sp)
            cg_emit_str(o, "Scope) -> ")
            _di_emit_pool(o, sp, sp.roots.contract_off[ri], sp.roots.contract_len[ri])
            cg_emit_str(o, " { return ")
            _di_emit_comp_name(o, sp)
            cg_emit_str(o, "_")
            _di_emit_pool(o, sp, sp.roots.name_off[ri], sp.roots.name_len[ri])
            cg_emit_str(o, "(self, sc) }")
            cg_emit_nl(o)

            cg_emit_str(o, "    fn with_")
            _di_emit_pool(o, sp, sp.roots.name_off[ri], sp.roots.name_len[ri])
            cg_emit_str(o, "(mut self, f: fn(")
            _di_emit_pool(o, sp, sp.roots.contract_off[ri], sp.roots.contract_len[ri])
            cg_emit_str(o, ") -> int) -> int { return ")
            _di_emit_comp_name(o, sp)
            cg_emit_str(o, "_with_")
            _di_emit_pool(o, sp, sp.roots.name_off[ri], sp.roots.name_len[ri])
            cg_emit_str(o, "(self, f) }")
            cg_emit_nl(o)
        } else {
            cg_emit_str(o, "(mut self) -> ")
            _di_emit_pool(o, sp, sp.roots.contract_off[ri], sp.roots.contract_len[ri])
            cg_emit_str(o, " { return ")
            _di_emit_comp_name(o, sp)
            cg_emit_str(o, "_")
            _di_emit_pool(o, sp, sp.roots.name_off[ri], sp.roots.name_len[ri])
            cg_emit_str(o, "(self) }")
            cg_emit_nl(o)
        }
        ri += 1
    }

    if has_scope != 0 {
        cg_emit_str(o, "    fn scope_new(self) -> ")
        _di_emit_comp_name(o, sp)
        cg_emit_str(o, "Scope { return ")
        _di_emit_comp_name(o, sp)
        cg_emit_str(o, "_scope_new() }")
        cg_emit_nl(o)
    }

    cg_emit_str(o, "    fn close(mut self) -> int { return ")
    _di_emit_comp_name(o, sp)
    cg_emit_str(o, "_close(self) }")
    cg_emit_nl(o)
    cg_emit_str(o, "}")
    cg_emit_nl(o)
    cg_emit_nl(o)

    cg_emit_str(o, "impl Disposable for ")
    _di_emit_comp_name(o, sp)
    cg_emit_str(o, " {")
    cg_emit_nl(o)
    cg_emit_str(o, "    fn dispose(mut self) -> int { return ")
    _di_emit_comp_name(o, sp)
    cg_emit_str(o, "_close(self) }")
    cg_emit_nl(o)
    cg_emit_str(o, "}")
    cg_emit_nl(o)
    cg_emit_nl(o)

    if has_scope != 0 {
        cg_emit_str(o, "impl ")
        _di_emit_comp_name(o, sp)
        cg_emit_str(o, "Scope {")
        cg_emit_nl(o)
        cg_emit_str(o, "    fn close(mut self) -> int { return ")
        _di_emit_comp_name(o, sp)
        cg_emit_str(o, "_scope_close(self) }")
        cg_emit_nl(o)
        cg_emit_str(o, "}")
        cg_emit_nl(o)
        cg_emit_nl(o)

        cg_emit_str(o, "impl Disposable for ")
        _di_emit_comp_name(o, sp)
        cg_emit_str(o, "Scope {")
        cg_emit_nl(o)
        cg_emit_str(o, "    fn dispose(mut self) -> int { return ")
        _di_emit_comp_name(o, sp)
        cg_emit_str(o, "_scope_close(self) }")
        cg_emit_nl(o)
        cg_emit_str(o, "}")
        cg_emit_nl(o)
        cg_emit_nl(o)
    }
    return cg_out_err(o)
}

// Resolves (if needed) and emits zero-overhead Pure.DI Rush source code into `out[0..out_cap]`.
// Returns generated byte length >= 0 on success, or negative DI error code.
pub fn di_emit(mut sp: DiSpec, mut out: u8_buf, out_cap: int) -> int {
    if sp.meta[11] == 0 {
        let err = di_resolve(sp)
        if err != 0 { return 0 - err }
    }

    mut o = cg_out_new(out, out_cap)
    cg_emit_str(o, "// Auto-generated by di (Pure.DI for Rush)")
    cg_emit_nl(o)
    cg_emit_nl(o)

    if _di_emit_comp_struct(o, sp) != 0 { return 0 - di_set_err(sp, 8, -1, 0) }
    if sp.meta[12] != 0 {
        if _di_emit_scope_struct(o, sp) != 0 { return 0 - di_set_err(sp, 8, -1, 0) }
    }

    let nb = sp.meta[1]
    mut bi = 0
    while bi < nb {
        if _di_emit_resolver(o, sp, bi) != 0 { return 0 - di_set_err(sp, 8, bi, 0) }
        bi += 1
    }

    let nr = sp.meta[3]
    mut ri = 0
    while ri < nr {
        if _di_emit_root(o, sp, ri) != 0 { return 0 - di_set_err(sp, 8, ri, 0) }
        ri += 1
    }

    if _di_emit_impl_blocks(o, sp) != 0 { return 0 - di_set_err(sp, 8, -1, 0) }

    return cg_out_len(o)
}

// Emits a Mermaid `graph TD` diagram of the resolved DI graph into `out[0..out_cap]`.
// Returns emitted byte length >= 0 on success, or negative DI error code.
pub fn di_emit_mermaid(mut sp: DiSpec, mut out: u8_buf, out_cap: int) -> int {
    if sp.meta[11] == 0 {
        let err = di_resolve(sp)
        if err != 0 { return 0 - err }
    }

    mut o = cg_out_new(out, out_cap)
    cg_emit_str(o, "graph TD"); cg_emit_nl(o)
    cg_emit_str(o, "    classDef arg fill:#e8f0fe,stroke:#1a73e8,color:#111"); cg_emit_nl(o)
    cg_emit_str(o, "    classDef singleton fill:#e6f4ea,stroke:#137333,color:#111"); cg_emit_nl(o)
    cg_emit_str(o, "    classDef scoped fill:#fef7e0,stroke:#b06000,color:#111"); cg_emit_nl(o)
    cg_emit_str(o, "    classDef transient fill:#f1f3f4,stroke:#5f6368,color:#111"); cg_emit_nl(o)
    cg_emit_str(o, "    classDef root fill:#fce8e6,stroke:#c5221f,color:#111"); cg_emit_nl(o)

    // Args
    let na = sp.meta[0]
    mut ai = 0
    while ai < na {
        cg_emit_str(o, "    arg_")
        cg_emit_int(o, ai)
        cg_emit_str(o, "(["); cg_emit_byte(o, 34); cg_emit_str(o, "arg ")
        _di_emit_pool(o, sp, sp.args.name_off[ai], sp.args.name_len[ai])
        cg_emit_str(o, ": ")
        _di_emit_pool(o, sp, sp.args.ty_off[ai], sp.args.ty_len[ai])
        cg_emit_byte(o, 34); cg_emit_str(o, "]):::arg")
        cg_emit_nl(o)
        ai += 1
    }

    // Bindings
    let nb = sp.meta[1]
    mut bi = 0
    while bi < nb {
        let lt = sp.binds.lifetime[bi]
        let fl = sp.binds.flags[bi]
        cg_emit_str(o, "    b_")
        cg_emit_int(o, bi)
        cg_emit_str(o, "["); cg_emit_byte(o, 34)
        _di_emit_pool(o, sp, sp.binds.contract_off[bi], sp.binds.contract_len[bi])
        if di_pool_eq(sp, sp.binds.contract_off[bi], sp.binds.contract_len[bi], sp.binds.impl_off[bi], sp.binds.impl_len[bi]) == 0 {
            cg_emit_str(o, " -> ")
            _di_emit_pool(o, sp, sp.binds.impl_off[bi], sp.binds.impl_len[bi])
        }
        cg_emit_str(o, " (")
        if lt == 2 { cg_emit_str(o, "singleton") }
        else if lt == 1 { cg_emit_str(o, "scoped") }
        else { cg_emit_str(o, "transient") }
        if (fl & 1) != 0 { cg_emit_str(o, ", disposable") }
        if (fl & 2) != 0 { cg_emit_str(o, ", threadsafe") }
        if sp.binds.tag_len[bi] > 0 {
            cg_emit_str(o, ", tag=")
            _di_emit_pool(o, sp, sp.binds.tag_off[bi], sp.binds.tag_len[bi])
        }
        cg_emit_str(o, ")"); cg_emit_byte(o, 34); cg_emit_str(o, "]:::")
        if lt == 2 { cg_emit_str(o, "singleton") }
        else if lt == 1 { cg_emit_str(o, "scoped") }
        else { cg_emit_str(o, "transient") }
        cg_emit_nl(o)
        bi += 1
    }

    // Roots
    let nr = sp.meta[3]
    mut ri = 0
    while ri < nr {
        cg_emit_str(o, "    root_")
        cg_emit_int(o, ri)
        cg_emit_str(o, "{{"); cg_emit_byte(o, 34)
        if sp.roots.is_scoped[ri] != 0 { cg_emit_str(o, "scoped_root ") }
        else { cg_emit_str(o, "root ") }
        _di_emit_pool(o, sp, sp.roots.name_off[ri], sp.roots.name_len[ri])
        cg_emit_str(o, ": ")
        _di_emit_pool(o, sp, sp.roots.contract_off[ri], sp.roots.contract_len[ri])
        cg_emit_byte(o, 34); cg_emit_str(o, "}}:::root")
        cg_emit_nl(o)
        ri += 1
    }

    // Root -> target edges
    ri = 0
    while ri < nr {
        cg_emit_str(o, "    root_")
        cg_emit_int(o, ri)
        if sp.roots.target_kind[ri] == 1 {
            cg_emit_str(o, " --> arg_")
        } else {
            cg_emit_str(o, " --> b_")
        }
        cg_emit_int(o, sp.roots.target_idx[ri])
        cg_emit_nl(o)
        ri += 1
    }

    // Binding -> dependency edges
    bi = 0
    while bi < nb {
        mut di = sp.binds.dfirst[bi]
        while di >= 0 {
            cg_emit_str(o, "    b_")
            cg_emit_int(o, bi)
            cg_emit_str(o, " -->|"); cg_emit_byte(o, 34)
            _di_emit_pool(o, sp, sp.deps.field_off[di], sp.deps.field_len[di])
            if sp.deps.tag_len[di] > 0 {
                cg_emit_str(o, " [")
                _di_emit_pool(o, sp, sp.deps.tag_off[di], sp.deps.tag_len[di])
                cg_emit_str(o, "]")
            }
            cg_emit_byte(o, 34); cg_emit_str(o, "| ")
            if sp.deps.target_kind[di] == 1 {
                cg_emit_str(o, "arg_")
            } else {
                cg_emit_str(o, "b_")
            }
            cg_emit_int(o, sp.deps.target_idx[di])
            cg_emit_nl(o)
            di = sp.deps.next[di]
        }
        bi += 1
    }

    if cg_out_err(o) != 0 { return 0 - di_set_err(sp, 8, -1, 0) }
    return cg_out_len(o)
}
