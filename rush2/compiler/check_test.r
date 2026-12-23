// Tests with inputs (spec 7.3), written as what they mean before their body is checked:
//
//   test "p" for xs: [int], n: int requires n > 0 { BODY }
//   test "p" { test_inputs(|(xs, n): ([int], int)| { if !(n > 0) { return Ok(false) }; { BODY }; Ok(true) }) }
//
// std/core/inputs.rush makes the inputs, counts those that `requires` lets through, and makes a failure smaller. So neither the lowering nor the
// proofs know such tests.

fn word_node(mut f: Front, at: int, to: int, s: str) -> int { return node3(f.ast, N_NAME(), at, to, name_of_str(f.nm, s), 0, 0) }
fn call_node(mut f: Front, at: int, to: int, s: str, x: int) -> int {
    let g = word_node(f, at, to, s)
    let w = f.ix.stk.n
    ints_push(f.ix.stk, node3(f.ast, N_ARG(), at, to, x, 0, 0))
    let list = list_of(f.ast, f.ix.stk, w)
    return node3(f.ast, N_CALL(), at, to, g, list, 0)
}
fn answer_node(mut f: Front, at: int, to: int, yes: int) -> int { return call_node(f, at, to, "Ok", node3(f.ast, N_BOOL(), at, to, yes, 0, 0)) }

fn test_rewrite(mut f: Front, d: int) {
    let n = f.de.node.d[d]
    let ps = dec(f.ast, n, R_PARAMS())
    let count = list_len(f.ast, ps)
    let body = dec(f.ast, n, R_BODY())
    if count == 0 || body == 0 { return }
    for i in irange(0, count) { if f.ast.k.d[list_at(f.ast, ps, i)] != D_PARAM() { return } ; if f.ast.b.d[list_at(f.ast, ps, i)] == 0 { return } }
    let at = f.ast.at.d[body]
    let to = f.ast.to.d[body]
    // The parameters of the closure
    let first = list_at(f.ast, ps, 0)
    let w = f.ix.stk.n
    for j in irange(0, count) {
        let p = list_at(f.ast, ps, j)
        ints_push(f.ix.stk, node4(f.ast, P_BIND(), f.ast.at.d[p], f.ast.to.d[p], f.ast.a.d[p], 0, f.ast.d.d[p], 1))
    }
    let one = f.ix.stk.d[w]
    let pats = list_of(f.ast, f.ix.stk, w)
    for k in irange(0, count) { ints_push(f.ix.stk, f.ast.b.d[list_at(f.ast, ps, k)]) }
    let types = list_of(f.ast, f.ix.stk, w)
    let last = f.ast.to.d[list_at(f.ast, ps, count - 1)]
    let pat = if count == 1 { one } else { node3(f.ast, P_TUPLE(), f.ast.at.d[first], last, pats, 0, 0) }
    let ty = if count == 1 { f.ast.b.d[first] } else { node3(f.ast, Y_TUPLE(), f.ast.at.d[first], last, types, 0, 0) }
    ints_push(f.ix.stk, node3(f.ast, N_CPAR(), f.ast.at.d[first], last, pat, ty, 0))
    let par = list_of(f.ast, f.ix.stk, w)
    // What `requires` does not let through
    let clauses = dec(f.ast, n, R_CLAUSES())
    for q in irange(0, list_len(f.ast, clauses)) {
        let c = list_at(f.ast, clauses, q)
        if f.ast.a.d[c] == CL_REQUIRES() {
            let e = f.ast.c.d[c]
            let ca = f.ast.at.d[e]
            let ct = f.ast.to.d[e]
            let gone = node3(f.ast, N_RETURN(), ca, ct, answer_node(f, ca, ct, 0), 0, 0)
            ints_push(f.ix.stk, gone)
            let inner = list_of(f.ast, f.ix.stk, f.ix.stk.n - 1)
            let not = node3(f.ast, N_UN(), ca, ct, OP_NOT(), e, 0)
            ints_push(f.ix.stk, node3(f.ast, N_IF(), ca, ct, not, node3(f.ast, N_BLOCK(), ca, ct, inner, 0, 0), 0))
        }
    }
    test_returns(f, body, 0)
    ints_push(f.ix.stk, body)
    let steps = list_of(f.ast, f.ix.stk, w)
    let whole = node3(f.ast, N_BLOCK(), at, to, steps, answer_node(f, at, to, 1), 0)
    // The lowering tells by their places which variables belong to a closure: it begins with its parameters
    let begin = f.ast.at.d[first]
    let clo = node3(f.ast, N_CLOSURE(), begin, to, par, 0, whole)
    let call = call_node(f, begin, to, "test_inputs", clo)
    let rec = f.ast.a.d[n]
    f.ast.pool.d[rec + R_BODY()] = node3(f.ast, N_BLOCK(), begin, to, 0, call, 0)
    // The other clauses stay: `uses`
    for z in irange(0, list_len(f.ast, clauses)) { if f.ast.a.d[list_at(f.ast, clauses, z)] != CL_REQUIRES() { ints_push(f.ix.stk, list_at(f.ast, clauses, z)) } }
    let rest = list_of(f.ast, f.ix.stk, w)
    f.ast.pool.d[rec + R_CLAUSES()] = rest
    f.ast.pool.d[rec + R_PARAMS()] = 0
    info_set(f, d, I_NPAR(), 0)
    info_set(f, d, I_PARAMS(), 0)
}

// `return` leaves the test with this input
fn test_returns(mut f: Front, n: int, depth: int) {
    let k = f.ast.k.d[n]
    if n == 0 || k == N_CLOSURE() || k >= D_FN() && k <= D_BENCH() || depth > 900 { return }
    if k == N_RETURN() && f.ast.a.d[n] == 0 { let yes = answer_node(f, f.ast.at.d[n], f.ast.to.d[n], 1) ; f.ast.a.d[n] = yes ; return }
    let from = f.ix.stk.n
    kids(f.ast, f.ix.stk, n)
    let to = f.ix.stk.n
    for i in irange(from, to) { test_returns(f, f.ix.stk.d[i], depth + 1) }
    f.ix.stk.n = from
}
