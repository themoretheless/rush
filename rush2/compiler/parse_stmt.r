// Blocks and statements

// The statements up to p.stop, onto p.work
fn p_statements(mut f: Front, mut p: Parser) {
    while p.pos < p.stop {
        if p.k == PU_SEMI() { p_semi(f, p) ; continue }
        let before = p.pos
        p_statement(f, p)
        if p.pos == before { p_next(f, p) }
    }
}

fn p_statement(mut f: Front, mut p: Parser) {
    p.stat = p.pos
    mut s = p_stmt(f, p)
    if p.k == PU_COMMA() && s != 0 && p.pos < p.stop { if f.src.tnl.d[p.pos] == 0 { s = foreign_commas(f, p, s) } }
    if s != 0 { p_push(p, s) }
    if p.com < p.coms { p_slash(f, p, s) }
    if p.pos >= p.stop || p.k == PU_SEMI() { return }
    if f.src.tnl.d[p.pos] == 1 { return }
    p_behind(f, p)
}

// Something stands behind a statement in the same line
fn p_behind(mut f: Front, mut p: Parser) {
    // } ends a statement as well
    if p.pos > p.base { if f.src.tk.d[p.pos - 1] == PU_RBRC() { return } }
    let to = p_to(f, p)
    let d = p_err(f, p, 115, p_at(f, p), f.src.te.d[p.pos])
    let fresh = p_begins(p.k)
    if d >= 0 {
        if fresh { say(f, "a new statement begins on a new line") } else {
            say(f, "the statement should end before ")
            say_found(f, p)
        }
        why(f, d, f.src.ts.d[p.stat])
        say(f, "it begins here")
        if fresh || p.k == TK_NAME() || p.k == PU_LBRK() {
            fix(f, d, to, p_at(f, p), b2i(fresh))
            put(f.dg.text, 10)
            for i in irange(0, p_column(f, p.stat)) { put(f.dg.text, 32) }
        } else {
            // nothing begins with this: what remains of the line goes
            mut last = p.pos
            while last + 1 < p.stop && f.src.tnl.d[last + 1] == 0 && f.src.tk.d[last + 1] != PU_SEMI() { last += 1 }
            fix(f, d, to, f.src.te.d[last], 0)
        }
    }
    if !fresh { p_skip_line(f, p) }
}

// Words that can only begin a statement
fn p_begins(k: int) -> bool {
    if k == KW_LET() || k == KW_FOR() || k == KW_WHILE() || k == KW_RETURN() || k == KW_BREAK() { return true }
    return k == KW_CONTINUE() || k == KW_FN() || k == KW_IF() || k == KW_MATCH() || k == KW_LOOP() || k == KW_MUT()
}

// Takes the statements from p.work: all but a value at the end are wrapped into N_DO when they are expressions. The value or 0
fn p_value_last(mut f: Front, mut p: Parser, from: int) -> int {
    let n = p.work.n
    if n == from { return 0 }
    mut last = p.work.d[n - 1]
    if f.ast.k.d[last] < N_LET() { p.work.n = n - 1 } else { last = 0 }
    mut i = from
    while i < p.work.n {
        let s = p.work.d[i]
        if f.ast.k.d[s] < N_LET() { p.work.d[i] = node3(f.ast, N_DO(), f.ast.at.d[s], f.ast.to.d[s], s, 0, 0) }
        i += 1
    }
    return last
}

fn p_block(mut f: Front, mut p: Parser) -> int {
    if p.depth >= P_DEEPEST() { return p_too_deep(f, p) }
    let at = p_at(f, p)
    let mode = p.mode
    let stop = p.stop
    let stat = p.stat
    let from = p.work.n
    let end = p_mate(p)
    let around = p.high
    p.high = 1
    p.depth += 1
    p.stop = end
    p.mode = p.mode & PM_PROOF()
    p_next(f, p)
    p_statements(f, p)
    p.mode = mode
    p.stop = stop
    p.stat = stat
    p.depth -= 1
    p_go(f, p, end)
    p_next(f, p)
    if p_frame(f, p, around, 2, at) { p.work.n = from }
    let last = p_value_last(f, p, from)
    return node3(f.ast, N_BLOCK(), at, p_to(f, p), p_list(f, p, from), last, 0)
}

// A block that may have lost its first lines to the clauses in front of it
fn p_block_behind(mut f: Front, mut p: Parser) -> int {
    if p.fo.brace >= 0 { return foreign_block(f, p) }
    return p_block(f, p)
}

// The block behind the head of if, for, while, fn and so on
fn p_body(mut f: Front, mut p: Parser) -> int {
    if p.fo.brace >= 0 { return foreign_block(f, p) }
    if p.k == PU_LBRC() { if p_map_here(f, p) { return p_map_as_body(f, p) } ; return p_block(f, p) }
    return p_no_brace(f, p)
}

// if c {"a": 1}: these braces belong to the map, the ones of the body are missing
fn p_map_as_body(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    let to = f.src.te.d[p_mate(p)]
    let d = p_err(f, p, 111, at, at + 1)
    if d >= 0 {
        say(f, "`{` is missing before the body: this one opens a map")
        fix(f, d, at, to, 1)
        say(f, "{ ")
        say_source(f, at, to)
        say(f, " }")
    }
    let mode = p.mode
    p.mode = p.mode & PM_PROOF()
    let x = p_map(f, p)
    p.mode = mode
    p.high += 1
    return node3(f.ast, N_BLOCK(), at, p_to(f, p), 0, x, 0)
}

// The body has no brace. What follows in the line, or the lines that stand further to the right, are taken as the body
fn p_no_brace(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    let to = p_to(f, p)
    let from = p.work.n
    let mode = p.mode
    let same = f.src.tnl.d[p.pos] == 0
    if p.k == PU_COLON() && same && f.src.tnl.d[p.pos + 1] == 1 { return foreign_colon_body(f, p) }
    if same && p.pos < p.stop && p.pos > p.base {
        let before = f.src.tk.d[p.pos - 1]
        if (before == PU_RPAR() && p.k == TK_NAME()) || p.k == KW_RETURN() || p.k == KW_BREAK() || p.k == KW_CONTINUE() || (before == KW_ELSE() && p.sta.d[p.k] > 0) { return foreign_line_body(f, p) }
    }
    p_missing(f, p, PU_LBRC(), "before the body")
    p.mode = p.mode & PM_PROOF()
    if p.pos >= p.stop || p_over(p) { p.mode = mode ; return node(f.ast, N_BLOCK(), to, to) }
    if p.depth >= P_DEEPEST() { return p_too_deep(f, p) }
    let around = p.high
    p.high = 1
    p.depth += 1
    if same { p_statement(f, p) } else { p_lines(f, p, p.stat) }
    p.depth -= 1
    p.mode = mode
    if p_frame(f, p, around, 2, at) { p.work.n = from }
    let last = p_value_last(f, p, from)
    return node3(f.ast, N_BLOCK(), at, p_to(f, p), p_list(f, p, from), last, 0)
}

// Statements of the lines that begin further to the right than the line of token `head`
fn p_lines(mut f: Front, mut p: Parser, head: int) {
    mut first = head
    while first > p.base && f.src.tnl.d[first] == 0 { first -= 1 }
    let column = p_column(f, first)
    let stat = p.stat
    let stop = p.stop
    mut i = p.pos
    while i < stop && (f.src.tnl.d[i] == 0 || p_column(f, i) > column) {
        if p_is_opener(f.src.tk.d[i]) { i = max2(i, p.mate.d[i - p.base]) }
        i += 1
    }
    p.stop = min2(i, stop)
    // the token behind the lines looks like the end of the text until they are read
    let end = p.stop
    let behind = f.src.tk.d[end]
    f.src.tk.d[end] = TK_END()
    p_statements(f, p)
    f.src.tk.d[end] = behind
    p_go(f, p, end)
    p.stop = stop
    p.stat = stat
}

// ---- statements ------------------------------------------------------------------------------------
fn p_stmt(mut f: Front, mut p: Parser) -> int {
    let k = p.k
    if k == TK_NAME() {
        let id = p_val(f, p)
        if id <= NM_LAST() || p_peek(f, p, 1) == PU_COLON() {
            let s = p_stmt_word(f, p, id)
            if s >= 0 { return s }
        }
        let next = p_peek(f, p, 1)
        if (id >= FW_VAR() && id <= FW_LAST()) || next == TK_NAME() || next == PU_WALRUS() || next == PU_COLON() || next == PU_LT() || id == NM_DEFER() {
            let y = foreign_stmt(f, p, id, next)
            if y >= 0 { return y }
            if id > NM_LAST() { if p_item_here(f, p) { return p_inner_item(f, p) } }
        }
        return p_stmt_expr(f, p)
    }
    if k == KW_CONST() { if foreign_const_here(f, p) { return foreign_const(f, p) } }
    if k == TK_LIFE() && p_peek(f, p, 1) == PU_COLON() {
        let start = p_at(f, p)
        let label = foreign_life(f, p)
        p_next(f, p)
        if p.k == KW_FOR() || p.k == KW_WHILE() || p.k == KW_LOOP() { return p_labelled(f, p, start, label) }
        return p_stmt(f, p)
    }
    if k == KW_LET() || k == KW_MUT() { return p_let(f, p) }
    if k == KW_FOR() { return p_for(f, p, p_at(f, p), 0, 0, 0) }
    if k == KW_WHILE() { return p_while(f, p, p_at(f, p), 0) }
    if p_item_here(f, p) { return p_inner_item(f, p) }
    return p_stmt_expr(f, p)
}

// A statement that begins with a word of its own; -1 when the word is an ordinary name here
fn p_stmt_word(mut f: Front, mut p: Parser, id: int) -> int {
    let at = p_at(f, p)
    let next = p_peek(f, p, 1)
    if next == PU_COLON() {
        let then = p_peek(f, p, 2)
        mut loops = then == KW_FOR() || then == KW_WHILE() || then == KW_LOOP()
        if then == TK_NAME() {
            let word = f.src.tv.d[p.pos + 2]
            if word == NM_PAR() || (word == NM_STRICT() && p_peek(f, p, 3) == KW_FOR()) { loops = true }
        }
        if !loops { return 0 - 1 }
        p_next(f, p)
        p_next(f, p)
        return p_labelled(f, p, at, id)
    }
    if id == NM_PAR() {
        mut q = p.pos + 1
        if next == PU_LPAR() { q = min2(p.mate.d[q - p.base] + 1, p.end) }
        let then = f.src.tk.d[q]
        if f.src.tnl.d[q] == 1 { return 0 - 1 }
        if then == KW_FOR() || then == KW_LET() || (then == TK_NAME() && f.src.tv.d[q] == NM_STRICT() && f.src.tk.d[q + 1] == KW_FOR()) { return p_par(f, p, at, 0) }
        return 0 - 1
    }
    if id == NM_STRICT() && next == KW_FOR() && f.src.tnl.d[p.pos + 1] == 0 {
        p_next(f, p)
        return p_for(f, p, at, 0, L_STRICT(), 0)
    }
    if id == NM_ASSERT() {
        if p.sta.d[next] == 0 || next == PU_DOT() { return 0 - 1 }
        // assert!( … )
        if next == PU_BANG() && f.src.ts.d[p.pos + 1] == f.src.te.d[p.pos] && p_peek(f, p, 2) == PU_LPAR() { return 0 - 1 }
        return p_assert(f, p)
    }
    if p_item_here(f, p) { return p_inner_item(f, p) }
    if foreign_contract_at(f, p, p.pos) { return foreign_contract_late(f, p) }
    return 0 - 1
}

fn p_labelled(mut f: Front, mut p: Parser, at: int, label: int) -> int {
    if p.k == KW_FOR() { return p_for(f, p, at, label, 0, 0) }
    if p.k == KW_WHILE() { return p_while(f, p, at, label) }
    if p.k == KW_LOOP() { return p_loop(f, p, at, label) }
    if p_word(f, p, NM_STRICT()) {
        p_next(f, p)
        return p_for(f, p, at, label, L_STRICT(), 0)
    }
    return p_par(f, p, at, label)
}

fn p_assign_op(k: int) -> int {
    if k == PU_ADDEQ() { return OP_ADD() }
    if k == PU_SUBEQ() { return OP_SUB() }
    if k == PU_MULEQ() { return OP_MUL() }
    if k == PU_DIVEQ() { return OP_DIV() }
    if k == PU_REMEQ() { return OP_REM() }
    if k == PU_ANDEQ() { return OP_AND() }
    if k == PU_OREQ() { return OP_OR() }
    if k == PU_XOREQ() { return OP_XOR() }
    if k == PU_SHLEQ() { return OP_SHL() }
    if k == PU_SHREQ() { return OP_SHR() }
    if k == PU_WADDEQ() { return OP_WADD() }
    if k == PU_WSUBEQ() { return OP_WSUB() }
    if k == PU_WMULEQ() { return OP_WMUL() }
    if k == PU_SADDEQ() { return OP_SADD() }
    if k == PU_SSUBEQ() { return OP_SSUB() }
    if k == PU_SMULEQ() { return OP_SMUL() }
    return 0
}

fn p_assigns(k: int) -> bool { return k == PU_EQ() || (k >= PU_ADDEQ() && k <= PU_SHREQ()) || (k >= PU_WADDEQ() && k <= PU_SMULEQ()) }

// An expression, or the assignment that begins with it
fn p_stmt_expr(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    let x = p_expr(f, p)
    let k = p.k
    if !p_assigns(k) { return x }
    p_next(f, p)
    let v = p_expr(f, p)
    return node3(f.ast, N_ASSIGN(), at, p_to(f, p), x, p_assign_op(k), v)
}

// The body of an arm or closure: an expression, or one statement
fn p_small(mut f: Front, mut p: Parser) -> int {
    if p.k == PU_LBRC() { if !p_map_here(f, p) { return p_block(f, p) } }
    let stat = p.stat
    p.stat = p.pos
    let from = p.work.n
    let s = p_stmt(f, p)
    p.stat = stat
    if s != 0 && p.work.n == from {
        let k = f.ast.k.d[s]
        if k < N_LET() || k == N_BREAK() || k == N_CONTINUE() || k == N_RETURN() { return s }
    }
    if s != 0 { p_push(p, s) }
    if p.work.n == from { return node(f.ast, N_BLOCK(), p_to(f, p), p_to(f, p)) }
    let at = f.ast.at.d[p.work.d[from]]
    let last = p_value_last(f, p, from)
    return node3(f.ast, N_BLOCK(), at, p_to(f, p), p_list(f, p, from), last, 0)
}

// let pattern: type = value else { … }, mut pattern …, let name[i, j] = value
fn p_let(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    mut changes = p.k == KW_MUT()
    p_next(f, p)
    if !changes && p.k == KW_MUT() {
        // let mut x
        foreign_swap(f, p, 1504, at, p_at(f, p), "", "`let mut x` is written `mut x`")
        changes = true
        p_next(f, p)
    }
    if !changes && p.k == TK_NAME() && p_peek(f, p, 1) == PU_LBRK() { return p_tensor(f, p, at, 0) }
    let pat = p_pattern(f, p)
    if changes { p_all_mut(f, pat) }
    mut ty = 0
    if p_take(f, p, PU_COLON()) { ty = p_type(f, p) }
    mut v = 0
    mut other = 0
    if p_take(f, p, PU_EQ()) {
        v = p_expr(f, p)
        if p_take(f, p, KW_ELSE()) { other = p_body(f, p) }
    } else {
        // a name may get its value later
        if ty == 0 && (f.ast.k.d[pat] != P_BIND() || p_value_here(f, p)) { p_missing(f, p, PU_EQ(), "behind the name") }
    }
    return node4(f.ast, N_LET(), at, p_to(f, p), pat, ty, v, other)
}

// Marks every name of a pattern as changeable: mut (a, b) = …
fn p_all_mut(mut f: Front, pat: int) {
    let k = f.ast.k.d[pat]
    if k == P_BIND() {
        f.ast.c.d[pat] = 1
        if f.ast.b.d[pat] != 0 { p_all_mut(f, f.ast.b.d[pat]) }
    }
    if k == P_TUPLE() || k == P_RUN() || k == P_OR() { p_all_mut_list(f, f.ast.a.d[pat]) }
    if k == P_RUN() || k == P_CTOR() { p_all_mut_list(f, f.ast.b.d[pat]) }
    if k == N_ARG() { p_all_mut(f, f.ast.a.d[pat]) }
}
fn p_all_mut_list(mut f: Front, list: int) {
    for i in irange(0, list_len(f.ast, list)) { p_all_mut(f, list_at(f.ast, list, i)) }
}

// name[i, j in 0..n] = value; the word let is read already
fn p_tensor(mut f: Front, mut p: Parser, at: int, rec: int) -> int {
    let name = p_val(f, p)
    p_next(f, p)
    let list = p_indices(f, p)
    p_want(f, p, PU_EQ())
    let v = p_expr(f, p)
    return node4(f.ast, N_TLET(), at, p_to(f, p), name, list, v, rec)
}

// [i, j in 0..n] as a list of N_ARG: the names of the indices and their ranges
fn p_indices(mut f: Front, mut p: Parser) -> int {
    let from = p.work.n
    p_enter(f, p)
    while p.pos < p.stop {
        let before = p.pos
        let at = p_at(f, p)
        let name = p_name(f, p, "an index")
        mut span = 0
        if p_take(f, p, KW_IN()) { span = p_expr(f, p) }
        p_push(p, node3(f.ast, N_ARG(), at, p_to(f, p), span, name, 0))
        p_list_next(f, p)
        if p.pos == before { p_next(f, p) }
    }
    p_leave(f, p)
    return p_list(f, p, from)
}

// assert c by exhaust, "text", in either order. A bracket around everything is that of a call: assert(c, "text")
fn p_assert(mut f: Front, mut p: Parser) -> int {
    let at = p_at(f, p)
    p_next(f, p)
    let mode = p.mode
    let stop = p.stop
    p.mode = bor(p.mode, PM_PROOF() + PM_TEST())
    mut end = 0
    if p.k == PU_LPAR() {
        end = p_mate(p)
        let then = f.src.tk.d[min2(end + 1, p.end)]
        if end + 1 < p.stop && f.src.tnl.d[min2(end + 1, p.end)] == 0 && then != PU_SEMI() && then != PU_COMMA() { end = 0 }
    }
    if end > 0 {
        p.mode = bor(PM_PROOF() + PM_TEST(), PM_FLAT())
        p.stop = end
        p_next(f, p)
    }
    let c = p_expr(f, p)
    mut all = p_by_exhaust(f, p)
    mut text = 0
    if p.k == PU_COMMA() {
        p_next(f, p)
        if p.pos < p.stop { text = p_expr(f, p) }
        if end > 0 { p_take(f, p, PU_COMMA()) }
    }
    if end > 0 {
        if p.pos < end { p_list_junk(f, p) }
        p.stop = stop
        p_go(f, p, end)
        p_next(f, p)
        // assert (c), "text"
        p.mode = bor(mode, PM_PROOF() + PM_TEST())
        if text == 0 && p.k == PU_COMMA() && p.pos < p.stop { p_next(f, p) ; text = p_expr(f, p) }
    }
    p.mode = mode
    all = max2(all, p_by_exhaust(f, p))
    return node3(f.ast, N_ASSERT(), at, p_to(f, p), c, text, all)
}

fn p_by_exhaust(f: Front, mut p: Parser) -> int {
    if !p_word(f, p, NM_BY()) || p_peek(f, p, 1) != TK_NAME() { return 0 }
    if f.src.tv.d[p.pos + 1] != NM_EXHAUST() { return 0 }
    p_next(f, p)
    p_next(f, p)
    return 1
}

// ---- loops --------------------------------------------------------------------------------------------
// The expression between the word of a loop or condition and its body
fn p_head(mut f: Front, mut p: Parser, more: int) -> int {
    let mode = p.mode
    let lets = p.fo.lets
    p.fo.lets = 0
    p.mode = bor(p.mode & (PM_FLAT() + PM_PROOF()), PM_HEAD() + more)
    let x = p_expr(f, p)
    p.mode = mode
    p.fo.lets = lets
    return x
}

// The names in a pattern that was just read run through the values of a loop or of the caller of a closure (accum.r)
fn p_runs(mut f: Front, from: int) {
    for n in irange(from, f.ast.k.n) { if f.ast.k.d[n] == P_BIND() { f.ast.d.d[n] = 1 } }
}

fn p_for(mut f: Front, mut p: Parser, at: int, label: int, par: int, args: int) -> int {
    p_next(f, p)
    if p.k == PU_LPAR() || p.k == PU_LBRC() || (p.k == TK_NAME() && p_peek(f, p, 1) != KW_IN()) {
        let y = foreign_for(f, p, at, label, par, args)
        if y != 0 { return y }
    }
    let from = f.ast.k.n
    let pat = p_pattern(f, p)
    p_runs(f, from)
    p_want(f, p, KW_IN())
    let seq = p_head(f, p, 0)
    let rec = p_loop_record(f, p, label, par, args)
    let b = p_loop_body(f, p, label)
    return node4(f.ast, N_FOR(), at, p_to(f, p), pat, seq, b, rec)
}

fn p_while(mut f: Front, mut p: Parser, at: int, label: int) -> int {
    p_next(f, p)
    let first = p.pos
    let c = p_head(f, p, PM_COND())
    foreign_parens(f, p, first)
    let rec = p_loop_record(f, p, label, 0, 0)
    let b = p_loop_body(f, p, label)
    return node3(f.ast, N_WHILE(), at, p_to(f, p), c, rec, b)
}

fn p_loop(mut f: Front, mut p: Parser, at: int, label: int) -> int {
    p_next(f, p)
    let rec = p_loop_record(f, p, label, 0, 0)
    let b = p_loop_body(f, p, label)
    return node3(f.ast, N_LOOP(), at, p_to(f, p), b, rec, 0)
}

fn p_loop_body(mut f: Front, mut p: Parser, label: int) -> int {
    ints_push(p.labels, label)
    let b = p_body(f, p)
    p.labels.n -= 1
    return b
}

// The clauses of a loop and its record; 0 when there is nothing to record
fn p_loop_record(mut f: Front, mut p: Parser, label: int, par: int, args: int) -> int {
    let from = p.work.n
    while p.k == TK_NAME() {
        let id = p_val(f, p)
        if id != NM_INVARIANT() && id != NM_DECREASES() { break }
        p_clause(f, p, id)
    }
    if p.k == PU_LBRC() { foreign_contracts(f, p, true) }
    if label == 0 && par == 0 && p.work.n == from { return 0 }
    let rec = rec_new(f.ast, L_SIZE())
    let n = p.work.n
    mut dec = 0
    mut i = from
    while i < n {
        let c = p.work.d[i]
        if f.ast.a.d[c] == CL_INVARIANT() { p_push(p, c) } else { dec = f.ast.c.d[c] }
        i += 1
    }
    let inv = p_list(f, p, n)
    p.work.n = from
    f.ast.pool.d[rec + L_LABEL()] = label
    f.ast.pool.d[rec + L_INV()] = inv
    f.ast.pool.d[rec + L_DEC()] = dec
    f.ast.pool.d[rec + L_PAR()] = par
    f.ast.pool.d[rec + L_ARGS()] = args
    return rec
}

// par strict for: one word fixes the order of the sums, the other one gives it up
fn p_par_strict(mut f: Front, mut p: Parser, at: int) {
    let s = p_at(f, p)
    let d = p_err(f, p, 138, s, f.src.te.d[p.pos])
    p_next(f, p)
    if d < 0 { return }
    say(f, "`strict` adds floats in the order of the loop, `par` in many places at once: only one of them can stand here")
    fix(f, d, at, s, 0)
    let x = fix(f, d, s, p_at(f, p), 0)
    fix_title(f, x)
    say(f, "sums have the same bits with every number of cores, rounded in another order than in a loop")
}

// par for …, par(gpu) for …, par(grain: 64) let c[i, j] = …
fn p_par(mut f: Front, mut p: Parser, at: int, label: int) -> int {
    p_next(f, p)
    mut kind = 1
    mut args = 0
    if p.k == PU_LPAR() {
        let from = p.work.n
        let list = p_args(f, p)
        for i in irange(0, list_len(f.ast, list)) {
            let a = list_at(f.ast, list, i)
            let x = f.ast.a.d[a]
            if f.ast.b.d[a] == NM_GPU() { kind = 2 }
            if f.ast.b.d[a] == 0 && f.ast.k.d[x] == N_NAME() && f.ast.a.d[x] == NM_GPU() { kind = 2 } else { p_push(p, a) }
        }
        args = p_list(f, p, from)
    }
    if p_word(f, p, NM_STRICT()) && p_peek(f, p, 1) == KW_FOR() { p_par_strict(f, p, at) }
    if p.k == KW_FOR() { return p_for(f, p, at, label, kind, args) }
    p_next(f, p)
    let rec = p_loop_record(f, p, label, kind, args)
    if p.k == TK_NAME() && p_peek(f, p, 1) == PU_LBRK() { return p_tensor(f, p, at, rec) }
    p_missing(f, p, PU_LBRK(), "behind the name: `par let` defines the elements of a tensor")
    p_skip_line(f, p)
    return node(f.ast, N_ERROR(), at, p_to(f, p))
}
