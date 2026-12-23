// From proofs to machine code: the lowering drops a check when the outcome of its goal stands in g.s.ext.say.out.

// all = false: nobody uses the outcomes of checks, only what the author said has to be proved, and what certainly fails has to be found
fn proofs_want(mut o: Ob, all: bool) { o.sm.full = b2i(all) }

// Proves the bodies of the program and those of the library that it uses. ob is empty before; the answer is the number of bodies
fn proofs_make(mut f: Front, mut o: Ob) -> int {
    mut n = 0
    for d in irange(1, f.de.kind.n) {
        let k = f.de.kind.d[d]
        if (k == D_FN() || k == D_TEST() || k == D_BENCH()) && f.de.state.d[d] >= 4 { prove_body(f, o, d) ; n += 1 }
    }
    return n
}

// Only what is proved in every way that leads through the node: all other outcomes leave the check where it is
fn proofs_give(o: Ob, mut g: Low, keep: bool) {
    for i in irange(0, o.go.key.n) { if o.go.val.d[i] == OUT_PROVED() { imap_put(g.s.ext.say.out, o.go.key.d[i], 1) } }
    g.s.ext.say.keep = b2i(keep)
}

// Checks that are proved and were kept all the same (rushc -P): one line for each, so that a run can tell a proved check that fails
fn proofs_sites(mut o: Bytes, g: Low) {
    for i in irange(0, g.s.ext.say.sites.n) { put_str(o, "; proved ") ; put_int(o, g.s.ext.say.sites.d[i]) ; put(o, 10) }
}

// ---- certificates between two builds ------------------------------------------------------------------------------------------------------------
// Before the first body: the file of the last build, empty for a new one. At the end: the file for the next. Every entry is checked before it counts,
// so the file needs no trust. But steps that a certificate saves are there for other goals, so in rare cases a build with a file proves something that
// one without does not, or the other way round. Which checks a program keeps must not depend on a folder: `build` gives a file only when it was
// written for the same compiler, library, program and options (docs/oblig.md, section 6); `check`, `run` and `test` may always use it.
fn proofs_load(mut o: Ob, bytes: Bytes) { pv_load(o.p, bytes) }
fn proofs_save(mut o: Ob, mut out: Bytes) { pv_save(o.p, out) }
