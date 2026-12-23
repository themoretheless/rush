// Damaged programs for the fuzz tools: tokens and bytes of real programs left out, doubled, exchanged, put in
struct Fuzz { seed: int, text: Bytes, from: Bytes, ts: Ints, te: Ints, pick: int }

// A number from 0 to n - 1
fn fz(mut z: Fuzz, n: int) -> int {
    z.seed = (z.seed * 25214903917 + 11) & 281474976710655
    if n <= 0 { return 0 }
    return (z.seed >> 17) % n
}

fn fz_words() -> str {
    return "( ) [ ] { } , ; : :: . .. ..= -> => ? ?? ! = == < > >> <= && || & | ^ ~ + - * ** / % += ++ @ # fn let mut const struct enum trait impl if else match for in while loop break continue return true None self Self pub as is defer x Foo 1 2.5 'a' par sum[k] f<int> |x| test type use where requires uses invariant spawn assert forall old gpu"
}

fn fz_copy(mut z: Fuzz, from: int, to: int) { if to > from { put_slice(z.text, z.from.d, from, to - from) } }

// One damaged copy of z.from into z.text
fn fz_make(mut z: Fuzz) {
    let n = z.ts.n
    z.text.n = 0
    if n < 2 { return }
    mut at = 0
    let cuts = 1 + fz(z, 4)
    let mean = max2(n / cuts, 1)
    mut i = 0
    for c in irange(0, cuts) {
        i = min2(i + 1 + fz(z, mean), n - 1)
        fz_copy(z, at, z.ts.d[i])
        at = z.ts.d[i]
        let what = fz(z, 10)
        let far = min2(i + 1 + fz(z, 6), n - 1)
        if what == 0 || what == 1 { at = z.te.d[i] }                                 // a token less
        if what == 2 { at = z.ts.d[far] }                                             // several tokens less
        if what == 3 || what == 4 { put(z.text, 32) ; put_word(z.text, fz_words(), fz(z, 112)) ; put(z.text, 32) }
        if what == 5 { at = z.te.d[i] ; put(z.text, 32) ; put_word(z.text, fz_words(), fz(z, 112)) ; put(z.text, 32) }
        if what == 6 { fz_copy(z, z.ts.d[far], z.te.d[far]) }                         // a token twice
        if what == 7 {                                                                // two places exchanged
            fz_copy(z, z.ts.d[far], z.te.d[far])
            fz_copy(z, z.te.d[i], z.ts.d[far])
            fz_copy(z, z.ts.d[i], z.te.d[i])
            at = z.te.d[far]
        }
        if what == 8 { if fz(z, 4) == 0 { put(z.text, fz(z, 256)) } else { put(z.text, 32 + fz(z, 95)) } }
        if what == 9 && fz(z, 3) == 0 { put(z.text, 10) }
        if what == 9 && fz(z, 8) == 0 { return }                                      // the text ends here
        i = max2(i, far)
    }
    fz_copy(z, at, z.from.n)
}

// Everything that a file has added is taken back
fn fz_reset(mut f: Front) {
    f.src.text.n = 0 ; f.src.starts.n = 0 ; f.src.names.n = 0 ; f.src.tk.n = 0 ; f.src.ts.n = 0 ; f.src.te.n = 0 ; f.src.tv.n = 0 ; f.src.tnl.n = 0
    f.src.cs.n = 0 ; f.src.ce.n = 0 ; f.src.ct.n = 0 ; f.src.lits.n = 0 ; f.src.ls.n = 0 ; f.src.ln.n = 0 ; f.src.fl.n = 0 ; f.src.ft.n = 0
    f.src.notes.n = 0 ; f.src.lines.n = 0 ; f.src.lf.n = 0
    f.ast.k.n = 1 ; f.ast.a.n = 1 ; f.ast.b.n = 1 ; f.ast.c.n = 1 ; f.ast.d.n = 1 ; f.ast.at.n = 1 ; f.ast.to.n = 1 ; f.ast.pool.n = 1
    f.ast.ty.n = 1 ; f.ast.rf.n = 1 ; f.ast.cv.n = 1 ; f.ast.xt.n = 1
    diags_drop(f, 0)
    f.dg.wat.n = 0 ; f.dg.wmsg.n = 0 ; f.dg.wmsgn.n = 0 ; f.dg.wnext.n = 0
    f.dg.xat.n = 0 ; f.dg.xto.n = 0 ; f.dg.xtext.n = 0 ; f.dg.xtextn.n = 0 ; f.dg.xsafe.n = 0 ; f.dg.xtitle.n = 0 ; f.dg.xtitlen.n = 0 ; f.dg.xnext.n = 0 ; f.dg.xnode.n = 0 ; f.dg.xthen.n = 0 ; f.dg.xthenn.n = 0 ; f.dg.xmore.n = 0
    f.dg.text.n = 0
}

fn arg_int(i: int) -> int {
    let s = io_arg(i)
    mut v = 0
    for j in irange(0, len(s)) { v = v * 10 + s[j] - 48 }
    return v
}

fn arg_is(i: int, s: str) -> bool {
    let a = io_arg(i)
    if len(a) != len(s) { return false }
    for j in irange(0, len(s)) { if a[j] != s[j] { return false } }
    return true
}

fn df_table(mut t: Table) {
    ints_zero(t.slots)
    t.used = 0
    t.ka.n = 0 ; t.kb.n = 0 ; t.val.n = 0 ; t.next.n = 0 ; t.last.n = 0
}

fn ints_zero(mut b: i64_buf) { for i in irange(0, len(b)) { b[i] = 0 } }

// Types, declarations and everything that decl.r and infer.r remember
fn df_reset(mut f: Front) {
    ints_zero(f.ty.slots)
    ints_zero(f.ty.lslots)
    f.ty.kind.n = TY_LAST_FIXED() + 1 ; f.ty.a.n = f.ty.kind.n ; f.ty.b.n = f.ty.kind.n ; f.ty.flags.n = f.ty.kind.n
    f.ty.pool.n = 1 ; f.ty.lists.n = 1 ; f.ty.vto.n = 0 ; f.ty.vclass.n = 0 ; f.ty.vat.n = 0 ; f.ty.work.n = 0
    f.ty.seen.n = 0 ; f.ty.done.n = 0 ; f.ty.stamp = 0
    ints_zero(f.de.slots)
    f.de.kind.n = 1 ; f.de.node.n = 1 ; f.de.mod.n = 1 ; f.de.name.n = 1 ; f.de.own.n = 1 ; f.de.info.n = 1 ; f.de.next.n = 1 ; f.de.state.n = 1
    f.de.pool.n = 1 + I_SIZE()
    f.pa.name.n = 0 ; f.pa.own.n = 0 ; f.pa.bounds.n = 0 ; f.pa.num.n = 0 ; f.pa.uses.n = 0 ; f.pa.like.n = 0
    f.mods.n = 0 ; f.modfile.n = 0 ; f.lang.n = 0
    df_table(f.ix.tab)
    f.ix.mnode.n = 0 ; f.ix.mpkg.n = 0 ; f.ix.nname.n = 0 ; f.ix.nup.n = 0 ; f.ix.nmod.n = 0 ; f.ix.npkg.n = 0 ; f.ix.roots.n = 0 ; f.ix.native.n = 0
    f.ix.tests.n = 0 ; f.ix.benches.n = 0 ; f.ix.impls.n = 0 ; f.ix.mdone = 0 ; f.ix.idone = 0 ; f.ix.env = 0 ; f.ix.at = 0 ; f.ix.guard = 0
    f.ix.stk.n = 0 ; f.ix.words.n = 0 ; f.ix.near.n = 0 ; f.ix.nears = 0 ; f.ix.short.n = 0 ; f.ix.later.n = 0 ; f.ix.defs.n = 0 ; f.ix.nest = 0
    f.ix.se.trail.n = 0 ; f.ix.se.marks.n = 0 ; f.ix.se.busy.n = 0 ; f.ix.se.depth = 0 ; f.ix.se.lean = 0 ; f.ix.se.fuel = 0 ; f.ix.se.tired = 0
    f.ix.se.found.n = 0 ; f.ix.se.epoch = 0 ; f.ix.se.got = 0 ; f.ix.se.full = 0 ; f.ix.se.alias = 0
    f.ix.se.needs.n = 0 ; f.ix.se.calls.n = 0 ; f.ix.se.inst.n = 0 ; f.ix.se.ndone = 0 ; f.ix.se.cdone = 0 ; f.ix.se.idone = 0 ; f.ix.se.links.n = 0
}
