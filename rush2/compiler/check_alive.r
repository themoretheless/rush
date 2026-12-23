// Rule X for closures with a name (spec 2.4, 3.4): from `let add = |x| n += x` to the last use of add the variable n is changed only through it.
// Reading n in between is accepted: a closure is expanded where it is called, so what is read is what the last call left.
//
// The state of each way through the body has an entry for such a closure, beside the variables without a value (c.fl.una): number of the closure,
// AL_CLEAN or AL_CHANGED, node of the change. A use of the closure in the state AL_CHANGED is the mistake.
// c.us.mp.moves: pairs of closure and outer variable that it changes. c.us.mp.refs: pairs of closure and place in the text where it is used.

fn AL_CLEAN() -> int { return 4 }
fn AL_CHANGED() -> int { return 8 }

// The closure that a let gives a name to, 0 = v is something else
fn alive_closure(f: Front, c: Check, v: int) -> int {
    let s = made_by(c, v)
    if s == 0 { return 0 }
    if f.ast.k.d[s] != N_LET() || f.ast.c.d[s] == 0 { return 0 }
    let x = f.ast.c.d[s]
    if f.ast.k.d[x] != N_CLOSURE() { return 0 }
    return f.ast.d.d[x]
}

// `let add = |x| …` is done
fn alive_begin(f: Front, mut c: Check, s: int) {
    let x = f.ast.c.d[s]
    if x == 0 { return }
    if f.ast.k.d[x] != N_CLOSURE() || f.ast.d.d[x] == 0 { return }
    c.us.mp.watch = 1
    ints_push(c.fl.una, f.ast.d.d[x])
    ints_push(c.fl.una, AL_CLEAN())
    ints_push(c.fl.una, 0)
}

// Node n changes w; by = the closure that does it, 0 = none with a name
fn alive_change(mut c: Check, w: int, n: int, by: int) {
    if c.fl.dead != 0 { return }
    mut i = 0
    while i < c.fl.una.n {
        if c.fl.una.d[i + 1] >= AL_CLEAN() && c.fl.una.d[i] != c.clo && c.fl.una.d[i] != by {
            let q = c.fl.una.d[i]
            mut j = 0
            while j < c.us.mp.moves.n {
                if c.us.mp.moves.d[j] == q && c.us.mp.moves.d[j + 1] == w { c.fl.una.d[i + 1] = AL_CHANGED() ; c.fl.una.d[i + 2] = n ; break }
                j += 2
            }
        }
        i += 3
    }
}

// Closure q in node n changes the variables that its body changes, for all others at the place where it stands
fn alive_made(mut c: Check, q: int, n: int, from: int) {
    let to = c.us.mp.moves.n
    // A closure without types waits for its first call, which may stand inside of another one: it was made where its `let` stands
    let late = una_find(c, q) >= 0
    mut j = from
    while j < to {
        let w = c.us.mp.moves.d[j + 1]
        if c.us.mp.moves.d[j] == q {
            alive_change(c, w, n, q)
            if c.clo > w && !late { ints_push(c.us.mp.moves, c.clo) ; ints_push(c.us.mp.moves, w) }
        }
        j += 2
    }
}

// Variable v is named in node n
fn alive_use(mut f: Front, mut c: Check, n: int, v: int) {
    let q = alive_closure(f, c, v)
    if q == 0 || c.fl.dead != 0 { return }
    ints_push(c.us.mp.refs, q)
    ints_push(c.us.mp.refs, f.ast.at.d[n])
    let i = una_find(c, q)
    if i < 0 { return }
    if (c.fl.una.d[i + 1] & AL_CHANGED()) == 0 { return }
    alive_tell(f, c, q, c.fl.una.d[i + 2], n)
    c.fl.una.d[i + 1] = AL_CLEAN()
}

// The end of a round: what was changed in it is met by a use further up in the next one
fn alive_round(mut f: Front, mut c: Check, open: int, around: int) {
    let n = c.fl.snap.d[open] / 3
    for i in irange(0, n) {
        let state = c.fl.una.d[i * 3 + 1]
        if (state & AL_CHANGED()) != 0 && (c.fl.snap.d[open + 2 + i] & AL_CHANGED()) == 0 {
            let q = c.fl.una.d[i * 3]
            mut j = 0
            while j < c.us.mp.refs.n {
                if c.us.mp.refs.d[j] == q && c.us.mp.refs.d[j + 1] >= f.ast.at.d[around] {
                    alive_tell(f, c, q, c.fl.una.d[i * 3 + 2], 0)
                    c.fl.una.d[i * 3 + 1] = AL_CLEAN()
                    break
                }
                j += 2
            }
        }
    }
}

fn alive_tell(mut f: Front, mut c: Check, q: int, n: int, use: int) {
    let d = err_at(f, 401, n)
    mut w = 0
    mut j = 0
    while j < c.us.mp.moves.n && w == 0 { if c.us.mp.moves.d[j] == q { w = c.us.mp.moves.d[j + 1] } ; j += 2 }
    say(f, "a closure that is used again changes ")
    tell_name(f, f.lo.name.d[w])
    say(f, " too; until its last use ")
    tell_name(f, f.lo.name.d[w])
    say(f, " is changed only through it")
    why_node(f, d, f.lo.node.d[q])
    say(f, "the closure is made here")
    if use != 0 { why_node(f, d, use) ; say(f, "and used here once more") } else { why_node(f, d, f.lo.node.d[q]) ; say(f, "the next round of the loop uses it again") }
    why(f, d, f.ast.at.d[n])
    say(f, "change the variable behind the last use, or give it to the closure: `|mut ")
    say_name(f, f.lo.name.d[w])
    say(f, "| …`")
}
