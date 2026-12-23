// The tree as text, for tests: one line per node, children further to the right.
//
// The shape of a node is a line of words: its name, then what a b c d hold. The first letter of such a word tells the kind:
//   n node   l list of nodes   N name   i number   b flag   o operator   h bits   s text literal in a and b   c chain
//   m record of a format   p record of a loop   - nothing
// and the rest is the label printed in front of the child.

fn shape_value(k: int) -> str {
    if k == N_INT() { return "int i bunsigned" }
    if k == N_FLOAT() { return "float h" }
    if k == N_CHAR() { return "char i" }
    if k == N_STR() { return "str s" }
    if k == N_BYTES() { return "bytes s" }
    if k == N_BOOL() { return "bool i" }
    if k == N_NONE() { return "none" }
    if k == N_UNIT() { return "unit" }
    if k == N_FSTR() { return "ftext l" }
    if k == N_FMT() { return "value n m" }
    if k == N_NAME() { return "name N" }
    if k == N_FIELD() { return "field n N" }
    if k == N_TUPAT() { return "part n i" }
    if k == N_CALL() { return "call n larg bvalue" }
    if k == N_ARG() { return "arg n N bspread" }
    if k == N_INST() { return "inst n ltype" }
    if k == N_INDEX() { return "index n lat" }
    if k == N_RANGE() { return "range nfrom nto bincl" }
    if k == N_FROMEND() { return "fromend n" }
    if k == N_UN() { return "unary o n" }
    if k == N_BIN() { return "binary o n n" }
    if k == N_CHAIN() { return "chain c" }
    if k == N_IS() { return "is n npat" }
    if k == N_TRY() { return "try n" }
    if k == N_MUT() { return "mut n" }
    if k == N_IF() { return "if n nthen nelse" }
    if k == N_LETCOND() { return "letcond npat nvalue" }
    if k == N_MATCH() { return "match n l" }
    if k == N_ARM() { return "arm n nif ndo" }
    if k == N_BLOCK() { return "block l nvalue" }
    if k == N_CLOSURE() { return "closure lpar nresult ndo" }
    if k == N_CPAR() { return "cpar n ntype bmut" }
    if k == N_ARRAY() { return "array l" }
    if k == N_REPEAT() { return "repeat n ncount" }
    if k == N_TUPLE() { return "tuple l" }
    if k == N_LOOP() { return "loop ndo p" }
    if k == N_SPAWN() { return "spawn n" }
    if k == N_SCOPE() { return "scope ndo larg" }
    if k == N_ATTEMPT() { return "attempt n" }
    if k == N_REGION() { return "region n" }
    if k == N_HOLE() { return "hole N" }
    if k == N_OLD() { return "old n" }
    if k == N_QUANT() { return "quant i N nin nthat" }
    if k == N_REDUCE() { return "reduce N lindex n" }
    if k == N_CONST_IF() { return "constif n nthen nelse" }
    if k == N_ERROR() { return "error" }
    return shape_other(k)
}

fn shape_other(k: int) -> str {
    if k == N_LET() { return "let n ntype nvalue nelse" }
    if k == N_ASSIGN() { return "assign n o nvalue" }
    if k == N_WHILE() { return "while n p ndo" }
    if k == N_FOR() { return "for n nin ndo p" }
    if k == N_BREAK() { return "break N n" }
    if k == N_CONTINUE() { return "continue N" }
    if k == N_RETURN() { return "return n" }
    if k == N_ASSERT() { return "assert n ntext bexhaust" }
    if k == N_DO() { return "do n" }
    if k == N_TLET() { return "tensor N lindex nvalue p" }
    if k == N_MAP() { return "map l bnamed" }
    if k == N_PAIR() { return "pair n n bvalue" }
    if k == P_WILD() { return "any" }
    if k == P_LIT() { return "const n" }
    if k == P_RANGE() { return "span nfrom nto bincl" }
    if k == P_BIND() { return "bind N n bmut" }
    if k == P_CTOR() { return "variant n l bopen" }
    if k == P_TUPLE() { return "tuple l" }
    if k == P_RUN() { return "run lfront lback bopen N" }
    if k == P_OR() { return "or l" }
    if k == Y_NAME() { return "type n larg" }
    if k == Y_RUN() { return "[T] n" }
    if k == Y_ARR() { return "[T;n] n ncount" }
    if k == Y_TUPLE() { return "(T) l" }
    if k == Y_FN() { return "fn(T) l nresult bdyn" }
    if k == Y_DYN() { return "dyn n" }
    if k == Y_OPT() { return "T? n" }
    if k == Y_RES() { return "T! n nerror" }
    if k == Y_MUT() { return "mutT n" }
    if k == Y_SELF() { return "Self" }
    if k == Y_DIMS() { return "dims l" }
    if k == Y_ANY() { return "_" }
    if k == D_PARAM() { return "param N ntype ndefault bmut" }
    if k == D_GENERIC() { return "generic N lbound nelse" }
    if k == D_FIELD() { return "field N ntype ndefault bpub" }
    if k == D_VARIANT() { return "variant N l nnumber" }
    if k == D_ATTR() { return "attribute N larg" }
    if k == D_ATYPE() { return "atype N ntype lbound" }
    if k == D_FN() { return "fn - N" }
    if k == D_STRUCT() { return "struct - N" }
    if k == D_ENUM() { return "enum - N" }
    if k == D_TRAIT() { return "trait - N" }
    if k == D_IMPL() { return "impl" }
    if k == D_CONST() { return "const - N" }
    if k == D_STATIC() { return "static - N" }
    if k == D_ALIAS() { return "alias - N" }
    if k == D_TEST() { return "test - N" }
    if k == D_BENCH() { return "bench - N" }
    if k == D_USE() { return "use - N" }
    return "?"
}

struct Tree { o: Bytes, pos: int,       // pos = 1: positions behind each node
              bad: int }                // first node whose place is wrong: outside of its parent or empty of text

// Bytes in quotes; everything that is not plain text as <hex>
fn tree_quote(mut t: Tree, d: u8_buf, at: int, n: int) {
    put(t.o, 34)
    for i in irange(at, at + n) {
        if d[i] >= 32 && d[i] != 127 { put(t.o, d[i]) } else {
            put(t.o, 60)
            put_hex(t.o, d[i], 2)
            put(t.o, 62)
        }
    }
    put(t.o, 34)
}

fn tree_line(mut t: Tree, depth: int) {
    put(t.o, 10)
    for i in irange(0, depth) { put(t.o, 32) ; put(t.o, 32) }
}

fn tree_label(mut t: Tree, depth: int, s: str, from: int, to: int) {
    tree_line(t, depth)
    if from >= to { return }
    for i in irange(from, to) { put(t.o, s[i]) }
    put(t.o, 58)
    put(t.o, 32)
}

// A node and everything below it. The line is begun already
fn tree_node(f: Front, n: int, depth: int, mut t: Tree) {
    let k = f.ast.k.d[n]
    if t.bad == 0 && (f.ast.at.d[n] > f.ast.to.d[n] || depth > 960) { t.bad = n }
    if k == D_CLAUSE() { tree_clause(f, n, depth, t) ; return }
    let s = shape_value(k)
    let size = len(s)
    mut p = 0
    while p < size {
        if s[p] == 32 { break }
        put(t.o, s[p])
        p += 1
    }
    // first what fits into this line, then the children
    let words = p
    mut round = 0
    while round < 2 {
        p = words
        mut field = 0
        while p < size {
            mut q = p + 1
            while q < size {
                if s[q] == 32 { break }
                q += 1
            }
            if round == 0 { tree_plain(f, n, field, s, p + 1, q, t) } else { tree_child(f, n, field, s, p + 1, q, depth, t) }
            field += 1
            p = q
        }
        if round == 0 && t.pos == 1 {
            put_str(t.o, " @")
            put_int(t.o, f.ast.at.d[n])
            put(t.o, 45)
            put_int(t.o, f.ast.to.d[n])
        }
        round += 1
    }
    if k >= D_FN() && k <= D_USE() { tree_decl(f, n, depth + 1, t) }
    if (k == D_PARAM() || k == D_FIELD() || k == D_VARIANT()) && f.ast.xt.d[n] != 0 {
        tree_doc(f, f.ast.xt.d[n] + M_DOC(), depth + 1, t)
        tree_named(f, f.ast.pool.d[f.ast.xt.d[n] + M_ATTRS()], "", depth + 1, t)
    }
}

fn tree_field(f: Front, n: int, i: int) -> int {
    if i == 0 { return f.ast.a.d[n] }
    if i == 1 { return f.ast.b.d[n] }
    if i == 2 { return f.ast.c.d[n] }
    return f.ast.d.d[n]
}

fn tree_plain(f: Front, n: int, field: int, s: str, from: int, to: int, mut t: Tree) {
    let c = s[from]
    let v = tree_field(f, n, field)
    if c == 78 && v != 0 { put(t.o, 32) ; put_name(t.o, f.nm, v) }
    if c == 105 { put(t.o, 32) ; put_int(t.o, v) }
    if c == 104 { put(t.o, 32) ; put_hex(t.o, v, 16) }
    if c == 111 && v != 0 { put(t.o, 32) ; put_op(t.o, v) }
    if c == 98 && v == 1 {
        put(t.o, 32)
        for i in irange(from + 1, to) { put(t.o, s[i]) }
    }
    if c == 115 { put(t.o, 32) ; tree_quote(t, f.src.lits.d, v, f.ast.b.d[n]) }
}

fn tree_child(f: Front, n: int, field: int, s: str, from: int, to: int, depth: int, mut t: Tree) {
    let c = s[from]
    let v = tree_field(f, n, field)
    if v == 0 { return }
    if c == 110 {
        tree_inside(f, n, v, t)
        tree_label(t, depth + 1, s, from + 1, to)
        tree_node(f, v, depth + 1, t)
    }
    if c == 108 {
        for j in irange(0, list_len(f.ast, v)) { tree_inside(f, n, list_at(f.ast, v, j), t) }
        tree_list(f, v, s, from + 1, to, depth + 1, t)
    }
    if c == 99 {
        for i in irange(0, list_len(f.ast, v)) {
            tree_line(t, depth + 1)
            if i % 2 == 0 { tree_node(f, list_at(f.ast, v, i), depth + 1, t) } else { put_op(t.o, list_at(f.ast, v, i)) }
        }
    }
    if c == 109 { tree_format(f, v, depth + 1, t) }
    if c == 112 { tree_loop(f, v, depth + 1, t) }
}

// A child stands inside of its parent
fn tree_inside(f: Front, n: int, child: int, mut t: Tree) {
    if t.bad != 0 || f.ast.at.d[child] == f.ast.to.d[child] { return }
    if f.ast.at.d[child] < f.ast.at.d[n] || f.ast.to.d[child] > f.ast.to.d[n] { t.bad = child }
}

fn tree_list(f: Front, list: int, s: str, from: int, to: int, depth: int, mut t: Tree) {
    for i in irange(0, list_len(f.ast, list)) {
        tree_label(t, depth, s, from, to)
        tree_node(f, list_at(f.ast, list, i), depth, t)
    }
}

fn tree_named(f: Front, list: int, label: str, depth: int, mut t: Tree) { tree_list(f, list, label, 0, len(label), depth, t) }

fn tree_one(f: Front, n: int, label: str, depth: int, mut t: Tree) {
    if n == 0 { return }
    tree_label(t, depth, label, 0, len(label))
    tree_node(f, n, depth, t)
}

fn tree_format(f: Front, r: int, depth: int, mut t: Tree) {
    tree_line(t, depth)
    put_str(t.o, "format")
    for i in irange(0, F_SIZE()) {
        let v = f.ast.pool.d[r + i]
        if v == 0 || i == F_WIDTH() || i == F_PREC() { continue }
        put(t.o, 32)
        put_word(t.o, "fill align sign width digits kind zero group echo prefix", i)
        if i != F_ECHO() { put(t.o, 61) ; put_int(t.o, v) }
    }
    tree_one(f, f.ast.pool.d[r + F_WIDTH()], "width", depth + 1, t)
    tree_one(f, f.ast.pool.d[r + F_PREC()], "digits", depth + 1, t)
}

fn tree_loop(f: Front, r: int, depth: int, mut t: Tree) {
    if f.ast.pool.d[r + L_LABEL()] != 0 { tree_line(t, depth) ; put_str(t.o, "label ") ; put_name(t.o, f.nm, f.ast.pool.d[r + L_LABEL()]) }
    if f.ast.pool.d[r + L_PAR()] != 0 { tree_line(t, depth) ; put_word(t.o, " par gpu strict", f.ast.pool.d[r + L_PAR()]) }
    tree_named(f, f.ast.pool.d[r + L_ARGS()], "with", depth, t)
    tree_named(f, f.ast.pool.d[r + L_INV()], "", depth, t)
    tree_named(f, f.ast.pool.d[r + L_DEC()], "decreases", depth, t)
}

fn tree_clause(f: Front, n: int, depth: int, mut t: Tree) {
    let k = f.ast.a.d[n]
    put_word(t.o, " requires ensures decreases uses invariant where", k)
    if f.ast.b.d[n] != 0 { put(t.o, 32) ; put_name(t.o, f.nm, f.ast.b.d[n]) }
    if t.pos == 1 { put_str(t.o, " @") ; put_int(t.o, f.ast.at.d[n]) ; put(t.o, 45) ; put_int(t.o, f.ast.to.d[n]) }
    if k == CL_USES() || k == CL_DECREASES() { tree_named(f, f.ast.c.d[n], "", depth + 1, t) } else { tree_one(f, f.ast.c.d[n], "", depth + 1, t) }
    if k == CL_WHERE() { tree_named(f, f.ast.d.d[n], "bound", depth + 1, t) }
}

fn tree_doc(f: Front, r: int, depth: int, mut t: Tree) {
    if f.ast.pool.d[r + 1] == 0 { return }
    tree_line(t, depth)
    put_str(t.o, "doc ")
    // line by line: the indentation does not count
    let to = f.ast.pool.d[r + 1]
    mut p = f.ast.pool.d[r]
    while p < to {
        mut q = p
        while q < to && f.src.text.d[q] != 10 { q += 1 }
        mut e = q
        while e > p && f.src.text.d[e - 1] <= 32 { e -= 1 }
        while p < e && f.src.text.d[p] <= 32 { p += 1 }
        tree_quote(t, f.src.text.d, p, e - p)
        p = q + 1
    }
}

fn tree_decl(f: Front, n: int, depth: int, mut t: Tree) {
    let r = f.ast.a.d[n]
    mut flags = f.ast.pool.d[r + R_FLAGS()]
    if flags != 0 {
        tree_line(t, depth)
        put_str(t.o, "flags")
        mut i = 0
        while flags != 0 {
            if (flags & 1) == 1 { put(t.o, 32) ; put_word(t.o, "pub self lemma prove noalloc notrap total tuple layout_c extern script", i) }
            flags = flags >> 1
            i += 1
        }
    }
    tree_doc(f, r + R_DOC(), depth, t)
    tree_named(f, f.ast.pool.d[r + R_ATTRS()], "", depth, t)
    tree_named(f, f.ast.pool.d[r + R_GENS()], "", depth, t)
    tree_named(f, f.ast.pool.d[r + R_WHERE()], "", depth, t)
    tree_named(f, f.ast.pool.d[r + R_PARAMS()], "", depth, t)
    tree_one(f, f.ast.pool.d[r + R_TRAIT()], "trait", depth, t)
    if f.ast.k.d[n] == D_TRAIT() { tree_named(f, f.ast.pool.d[r + R_SELF()], "parent", depth, t) } else { tree_one(f, f.ast.pool.d[r + R_SELF()], "for", depth, t) }
    tree_one(f, f.ast.pool.d[r + R_RESULT()], "result", depth, t)
    tree_named(f, f.ast.pool.d[r + R_CLAUSES()], "", depth, t)
    tree_named(f, f.ast.pool.d[r + R_FIELDS()], "", depth, t)
    tree_named(f, f.ast.pool.d[r + R_ITEMS()], "", depth, t)
    tree_one(f, f.ast.pool.d[r + R_BODY()], "body", depth, t)
}

// The declarations of a file
fn tree_file(f: Front, list: int, mut t: Tree) {
    for i in irange(0, list_len(f.ast, list)) {
        tree_node(f, list_at(f.ast, list, i), 0, t)
        put(t.o, 10)
    }
}

// ---- is the canonical text as good as the source? -------------------------------------------------------
// The signs of all comments between two places, without blanks and without the sign that begins them
fn tree_comments(f: Front, at: int, to: int, mut o: Bytes) {
    mut i = first_comment(f, at)
    while i < f.src.cs.n {
        if f.src.cs.d[i] >= to { return }
        mut p = f.src.cs.d[i]
        if f.src.text.d[p] == 35 { p += 1 } else { if f.src.text.d[p + 1] == 47 { p += 2 } }
        while p < f.src.ce.d[i] {
            if f.src.text.d[p] > 32 { put(o, f.src.text.d[p]) }
            p += 1
        }
        i += 1
    }
}

fn same_bytes(a: Bytes, b: Bytes) -> bool {
    if a.n != b.n { return false }
    for i in irange(0, a.n) { if a.d[i] != b.d[i] { return false } }
    return true
}

struct Formats { w: Pen, one: Bytes, two: Bytes, notes: Bytes, others: Bytes, file: int }

fn formats_new() -> Formats { return Formats { w: writer_new(), one: bytes_new(4096), two: bytes_new(4096), notes: bytes_new(256), others: bytes_new(256), file: 0 } }

// A file without errors. 0 = the canonical text (z.one) has the same tree and comments, and it is its own canonical text;
// 1 it has errors, 2 another tree, 3 formatting it again gives z.two, 4 other comments, 5 it could not be written
fn format_test(mut f: Front, mut x: Lexer, mut p: Parser, mut z: Formats, file: int, list: int, mut a: Tree, mut b: Tree) -> int {
    let at = f.src.starts.d[file]
    let to = file_end(f, file)
    a.o.n = 0
    tree_file(f, list, a)
    z.notes.n = 0
    tree_comments(f, at, to, z.notes)
    z.one.n = 0
    if !format_text(f, z.w, list, file, z.one) { return 5 }
    z.file = file_add(f, f.src.names.d[file], z.one)
    lex_file(f, x, z.file)
    p.open = 0
    let next = parse_file(f, p, z.file)
    b.o.n = 0
    tree_file(f, next, b)
    if w_has_errors(f, f.src.starts.d[z.file], file_end(f, z.file)) { return 1 }
    if !same_bytes(a.o, b.o) { return 2 }
    z.others.n = 0
    tree_comments(f, f.src.starts.d[z.file], file_end(f, z.file), z.others)
    if !same_bytes(z.notes, z.others) { return 4 }
    z.two.n = 0
    if !format_text(f, z.w, next, z.file, z.two) { return 5 }
    if !same_bytes(z.one, z.two) { return 3 }
    return 0
}
