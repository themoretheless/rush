// Random statements and loops with stores of certificates. What was proved once is found again without a search, and the
// store does not grow. Damaged stores, and stores with entries of other statements, never prove anything false.
// main is in fuzz.r

fn copy_bytes(mut to: Bytes, b: Bytes) {
    to.n = 0
    put_slice(to, b.d, 0, b.n)
}

fn same_bytes(a: Bytes, b: Bytes) -> bool {
    if a.n != b.n { return false }
    mut i = 0
    while i < a.n {
        if a.d[i] != b.d[i] { return false }
        i += 1
    }
    return true
}

fn damage_bytes(mut b: Bytes, mut g: Rng) {
    if b.n < 6 { return }
    let at = 4 + rnd(g, b.n - 4)
    let k = rnd(g, 9)
    if k < 2 { b.d[at] = rnd(g, 256) }
    if k == 2 { b.d[at] = (b.d[at] + 1) & 255 }
    if k == 3 { b.d[at] = (b.d[at] + 255) & 255 }
    if k == 4 { b.d[at] = rnd(g, 12) }
    if k == 5 {
        // one byte less
        mut i = at
        while i + 1 < b.n {
            b.d[i] = b.d[i + 1]
            i += 1
        }
        b.n -= 1
    }
    if k == 6 {
        // one byte more
        put(b, 0)
        mut i = b.n - 1
        while i > at {
            b.d[i] = b.d[i - 1]
            i -= 1
        }
        b.d[at] = rnd(g, 256)
    }
    if k == 7 {
        // a piece from somewhere else
        let from = 4 + rnd(g, b.n - 4)
        mut i = 0
        while i < 9 && at + i < b.n && from + i < b.n {
            b.d[at + i] = b.d[from + i]
            i += 1
        }
    }
    if k == 8 && rnd(g, 20) == 0 { b.n = at }
}

// Makes statement or loops number i again and solves them. Each goal that is proved is one bit of the answer
fn solve_again(mut w: World, mut p: Prover, mut l: Loops, i: int) -> int {
    mut g = Rng { s: i * 7919 + 17 }
    if i % 2 == 0 {
        make_world(w, p, g)
        mut j = 0
        while j < w.facts.n {
            pv_assume(p, w.facts.d[j])
            j += 1
        }
        return b2i(pv_ask(p, w.goal, 4000) == PV_PROVED())
    }
    make_loops(w, p, l, g)
    some_guesses(w, p, l, g)
    pv_templates(p, l.l0)
    if l.heads == 2 { pv_templates(p, l.l1) }
    pv_solve(p, l.l0, 20000)
    mut r = 0
    mut j = 0
    while j < l.wf.n {
        if pv_got(p, l.wn.d[j]) == PV_PROVED() { r += 1 << j }
        j += 1
    }
    return r
}

// How many invariants or proved goals are false
fn count_false(mut o: Bytes, mut w: World, mut p: Prover, mut l: Loops, i: int, r: int) -> int {
    if i % 2 == 0 {
        if r == 0 || bf_valid(w, p.t, w.goal, 0 - 1) { return 0 }
        show(o, p, w, "FALSE, BUT PROVED WITH A STORE", i)
        return 1
    }
    mut forms = ints_new(64)
    mut places = ints_new(64)
    mut mark = ints_new(64)
    mut j = 1
    while j < p.fc.hd.cf.n {
        if p.fc.hd.ok.d[j] == 1 {
            ints_push(forms, p.fc.hd.cf.d[j])
            ints_push(places, if p.fc.hd.cl.d[j] == l.l0 { 1 } else { 2 })
        }
        j += 1
    }
    j = 0
    while j < forms.n + l.wf.n {
        ints_push(mark, 0)
        j += 1
    }
    check_all(w, p, l, forms, places, mark)
    mut bad = 0
    j = 0
    while j < mark.n {
        if j < forms.n && mark.d[j] == 1 {
            bad += 1
            show_loops(o, p, l, "FALSE INVARIANT WITH A STORE", forms.d[j], i)
        }
        if j >= forms.n && mark.d[j] == 1 && ((r >> (j - forms.n)) & 1) == 1 {
            bad += 1
            show_loops(o, p, l, "FALSE GOAL PROVED WITH A STORE", l.wf.d[j - forms.n], i)
        }
        j += 1
    }
    return bad
}

fn stores(mut o: Bytes, seed: int, count: int, each: int) -> int {
    mut p = prover_new()
    mut w = world_new()
    mut l = loops_make()
    mut g = Rng { s: seed * 104729 + 3 }
    mut clean = bytes_new(4096)
    mut again = bytes_new(4096)
    mut dirty = bytes_new(4096)
    mut pool = bytes_new(4096)
    mut wrong = 0
    mut hits = 0
    mut kept = 0
    mut less = 0
    mut size = 0
    mut i = seed
    while i < seed + count {
        clean.n = 0
        p.ce.past = pa_new()
        pv_load(p, clean)
        let r = solve_again(w, p, l, i)
        pv_save(p, clean)
        size += clean.n - 4
        wrong += count_false(o, w, p, l, i, r)
        // the same once more
        p.ce.past = pa_new()
        pv_load(p, clean)
        if solve_again(w, p, l, i) != r || (i % 2 == 0 && r != 0 && p.ce.past.lost != 0) {
            wrong += 1
            put_str(o, "OTHER ANSWER WITH THE STORE for number ")
            put_int(o, i)
            put(o, 10)
        }
        again.n = 0
        pv_save(p, again)
        if again.n > clean.n || (i % 2 == 0 && !same_bytes(clean, again)) {
            wrong += 1
            put_str(o, "OTHER STORE for number ")
            put_int(o, i)
            put(o, 10)
        }
        mut j = 0
        while j < each {
            copy_bytes(dirty, clean)
            if rnd(g, 3) == 0 {
                // entries of other statements first, or only these
                if rnd(g, 2) == 0 { dirty.n = 4 }
                put_slice(dirty, pool.d, 0, pool.n)
            }
            mut k = rnd(g, 8)
            while k > 0 {
                damage_bytes(dirty, g)
                k -= 1
            }
            p.ce.past = pa_new()
            pv_load(p, dirty)
            let q = solve_again(w, p, l, i)
            hits += p.ce.past.hits
            kept += 1
            if (q & r) != r { less += 1 }
            wrong += count_false(o, w, p, l, i, q)
            j += 1
        }
        if pool.n > 3000 { pool.n = 0 }
        put_slice(pool, clean.d, 4, clean.n - 4)
        i += 1
    }
    put_int(o, count)
    put_str(o, " statements, stores of ")
    put_int(o, size / max2(count, 1))
    put_str(o, " bytes; ")
    put_int(o, kept)
    put_str(o, " damaged stores answered ")
    put_int(o, hits)
    put_str(o, " questions, less was proved with ")
    put_int(o, less)
    put_str(o, ", mistakes ")
    put_int(o, wrong)
    put(o, 10)
    return wrong
}
