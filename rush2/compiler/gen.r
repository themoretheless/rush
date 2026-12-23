// Declarations of a module from the JSON schemas of the tools of another server. Every name is made of letters, digits and _ only, and
// texts of the server appear only in documentation lines, so nothing it says can become code. The original names stay in the server:
// it changes the words of the program into those of the other server and back (gen_words), so no attribute has to carry them.

// names: lines with the names that are taken in this module; types: structures and enums of the present tool
struct Gen { names: Bytes, types: Bytes }

// name of the server, tools: a list of tools in j. Writes the text of the module
fn gen_module(mut j: Json, tools: int, server: Bytes, mut o: Bytes) {
    mut g = Gen { names: bytes_new(256), types: bytes_new(256) }
    put_str(o, "// Tools of the server ") ; put_slice(o, server.d, 0, server.n) ; put_str(o, ", made from their schemas") ; put(o, 10)
    mut k = tools + 2
    while k < js_next(j, tools) {
        let name = js_get(j, k, "name")
        mut own = bytes_new(64)
        gen_name(j.d.d, js_at(j, name), js_size(j, name), own)
        // Of two tools that have the same name for a program the first one counts (tool_named finds the same)
        if js_size(j, name) > 0 && gen_take(g, own) {
            mut line = bytes_new(256)
            g.types.n = 0
            gen_tool(j, k, server, own, g, line)
            put_slice(o, g.types.d, 0, g.types.n)
            put(o, 10)
            put_slice(o, line.d, 0, line.n)
        }
        k = js_next(j, k)
    }
}

fn gen_take(mut g: Gen, name: Bytes) -> bool {
    if has_name(g.names, name) { return false }
    put_slice(g.names, name.d, 0, name.n)
    put(g.names, 10)
    return true
}

// The tool of a list that programs know under this name, -1 = none
fn tool_named(j: Json, list: int, d: u8_buf, at: int, n: int) -> int {
    mut k = list + 2
    while k < js_next(j, list) {
        let name = js_get(j, k, "name")
        mut own = bytes_new(64)
        gen_name(j.d.d, js_at(j, name), js_size(j, name), own)
        if own.n == n && js_size(j, name) > 0 { if same_run(own.d, 0, d, at, n) { return k } }
        k = js_next(j, k)
    }
    return 0 - 1
}

// ---- names ------------------------------------------------------------------------------------------------------
// letters: other signs become _, a digit in front gets one, words of the language get one behind
fn gen_name(d: u8_buf, at: int, n: int, mut o: Bytes) {
    let base = o.n
    if n == 0 || is_num(d[at]) { put(o, 95) }
    for i in irange(at, at + min2(n, 100)) { if word_sign(d[i]) { put(o, d[i]) } else { put(o, 95) } }
    if gen_among("fn let mut const static struct enum trait impl if else match for in while loop break continue return true false None self Self pub as is defer test bench use type uses dyn requires ensures assert mcp", o, base) { put(o, 95) }
}
fn gen_among(words: str, o: Bytes, at: int) -> bool {
    for i in irange(0, 100) {
        mut w = bytes_new(16)
        if !word_at(words, i, w) { return false }
        if o.n - at == w.n { if same_run(o.d, at, w.d, 0, w.n) { return true } }
    }
    return false
}

// list_issues, state -> ListIssuesState
fn gen_type_name(d: u8_buf, at: int, n: int, mut o: Bytes) {
    mut up = true
    for i in irange(at, at + min2(n, 60)) {
        let c = d[i]
        if !word_sign(c) || c == 95 || c > 127 { up = true } else {
            if up && c >= 97 && c <= 122 { put(o, c - 32) } else { put(o, c) }
            up = false
        }
    }
}

// not-planned -> NotPlanned, 2d -> V2d
fn gen_variant(d: u8_buf, at: int, n: int, mut o: Bytes) {
    let base = o.n
    if n == 0 || is_num(d[at]) { put(o, 86) }
    gen_type_name(d, at, n, o)
    if o.n == base { put(o, 86) }
    if gen_among("None Some Ok Err Self Other", o, base) { put(o, 95) }
}

// ---- types -------------------------------------------------------------------------------------------------------
// What a schema becomes: 0 Json, 1 enum, 2 str, 3 int, 4 f64, 5 bool, 6 list, 7 structure, 8 map with texts as keys
fn gen_kind(j: Json, s: int, depth: int) -> int {
    if depth > 6 || js_get(j, s, "oneOf") >= 0 || js_get(j, s, "anyOf") >= 0 || js_get(j, s, "allOf") >= 0 || js_get(j, s, "$ref") >= 0 { return 0 }
    let t = js_get(j, s, "type")
    if js_is(j, t, "string") { if js_count(j, js_get(j, s, "enum")) > 0 { return 1 } ; return 2 }
    if js_is(j, t, "integer") { return 3 }
    if js_is(j, t, "number") { return 4 }
    if js_is(j, t, "boolean") { return 5 }
    if js_is(j, t, "array") { return 6 }
    if js_is(j, t, "object") {
        if js_count(j, js_get(j, s, "properties")) > 0 { return 7 }
        if js_kind(j, js_get(j, s, "additionalProperties")) == 7 { return 8 }
    }
    return 0
}

// The first property with the name that programs use, -1 = none. props: an object of a schema
fn gen_prop(j: Json, props: int, d: u8_buf, at: int, n: int) -> int {
    if js_kind(j, props) != 7 { return 0 - 1 }
    mut k = props + 2
    while k < js_next(j, props) {
        mut own = bytes_new(32)
        gen_name(j.d.d, js_at(j, k), js_size(j, k), own)
        if own.n == n { if same_run(own.d, 0, d, at, n) { return k } }
        k = js_next(j, k + 2)
    }
    return 0 - 1
}
// Another property in front of this one has the same name for programs
fn gen_hidden(j: Json, props: int, k: int) -> bool {
    mut own = bytes_new(32)
    gen_name(j.d.d, js_at(j, k), js_size(j, k), own)
    return gen_prop(j, props, own.d, 0, own.n) != k
}

fn gen_needed(j: Json, must: int, key: int) -> bool {
    if js_kind(j, must) != 6 { return false }
    mut k = must + 2
    while k < js_next(j, must) {
        if js_size(j, k) == js_size(j, key) && js_kind(j, k) == 5 { if same_run(j.d.d, js_at(j, k), j.d.d, js_at(j, key), js_size(j, key)) { return true } }
        k = js_next(j, k)
    }
    return false
}

fn gen_tool(mut j: Json, t: int, server: Bytes, own: Bytes, mut g: Gen, mut o: Bytes) {
    let about = js_get(j, t, "description")
    if js_size(j, about) > 0 {
        // The first sentence, 200 bytes at most, on one line
        put_str(o, "/// ")
        let at = js_at(j, about)
        mut n = 0
        while n < js_size(j, about) && n < 200 && !(j.d.d[at + n] == 10 || (j.d.d[at + n] == 46 && (n + 1 == js_size(j, about) || j.d.d[at + n + 1] <= 32))) { n += 1 }
        put_plain(o, j.d.d, at, cut_at(j.d.d, at, n, 200))
        put(o, 10)
    }
    put_str(o, "pub fn ") ; put_slice(o, own.d, 0, own.n) ; put(o, 40)
    let input = js_get(j, t, "inputSchema")
    let props = js_get(j, input, "properties")
    let must = js_get(j, input, "required")
    mut sent = bytes_new(128)
    // Arguments that must be given stand in front of the others
    for round in irange(0, 2) {
        if js_kind(j, props) != 7 { break }
        mut k = props + 2
        while k < js_next(j, props) {
            let needed = gen_needed(j, must, k)
            if needed == (round == 0) && !gen_hidden(j, props, k) {
                if sent.n > 0 { put_str(o, ", ") ; put_str(sent, ", ") }
                mut arg = bytes_new(32)
                gen_name(j.d.d, js_at(j, k), js_size(j, k), arg)
                put(sent, 34) ; put_slice(sent, arg.d, 0, arg.n) ; put(sent, 34) ; put_str(sent, ": Json.from(") ; put_slice(sent, arg.d, 0, arg.n) ; put(sent, 41)
                put_slice(o, arg.d, 0, arg.n)
                put_str(o, ": ")
                mut ty = bytes_new(64)
                gen_type_name(own.d, 0, own.n, ty)
                gen_type_name(j.d.d, js_at(j, k), js_size(j, k), ty)
                gen_type(j, k + 2, ty, g, o, 0, true)
                if !needed { put_str(o, "? = None") }
            }
            k = js_next(j, k + 2)
        }
    }
    put_str(o, ") -> ")
    let out = js_get(j, t, "outputSchema")
    if js_kind(j, out) == 7 {
        mut ty = bytes_new(64)
        gen_type_name(own.d, 0, own.n, ty)
        put_str(ty, "Result")
        gen_type(j, out, ty, g, o, 0, false)
    } else { put_str(o, "Json") }
    put_str(o, " ! Error")
    // The body asks the server over the channel (docs/system.md 4)
    put_str(o, " { incell.ask(") ; put(o, 34) ; put_slice(o, server.d, 0, server.n) ; put(o, 34) ; put_str(o, ", ") ; put(o, 34) ; put_slice(o, own.d, 0, own.n) ; put(o, 34)
    if sent.n > 0 { put_str(o, ", {") ; put_slice(o, sent.d, 0, sent.n) ; put(o, 125) }
    put_str(o, ") }") ; put(o, 10)
}

// The type of a schema; new structures and enums go to g.types under the name `ty`. view: a parameter, whose lists are only looked at
fn gen_type(mut j: Json, s: int, ty: Bytes, mut g: Gen, mut o: Bytes, depth: int, view: bool) {
    let kind = gen_kind(j, s, depth)
    if kind == 0 { put_str(o, "Json") }
    if kind == 2 { put_str(o, "str") }
    if kind == 3 { put_str(o, "int") }
    if kind == 4 { put_str(o, "f64") }
    if kind == 5 { put_str(o, "bool") }
    if kind == 6 {
        mut item = bytes_new(64)
        put_slice(item, ty.d, 0, ty.n) ; put_str(item, "Item")
        if view { put(o, 91) } else { put_str(o, "List<") }
        gen_type(j, js_get(j, s, "items"), item, g, o, depth + 1, false)
        if view { put(o, 93) } else { put(o, 62) }
    }
    if kind == 8 {
        put_str(o, "Map<str, ")
        mut val = bytes_new(64)
        put_slice(val, ty.d, 0, ty.n) ; put_str(val, "Value")
        gen_type(j, js_get(j, s, "additionalProperties"), val, g, o, depth + 1, false)
        put(o, 62)
    }
    if kind != 1 && kind != 7 { return }
    mut own = bytes_new(64)
    put_slice(own, ty.d, 0, ty.n)
    mut n = 1
    while !gen_take(g, own) { n += 1 ; own.n = ty.n ; put_int(own, n) }
    put_slice(o, own.d, 0, own.n)
    mut b = bytes_new(256)
    if kind == 1 { gen_enum(j, js_get(j, s, "enum"), own, b) } else { gen_struct(j, s, own, g, b, depth) }
    put_slice(g.types, b.d, 0, b.n)
}

fn gen_enum(j: Json, list: int, own: Bytes, mut b: Bytes) {
    put_str(b, "pub enum ") ; put_slice(b, own.d, 0, own.n) ; put_str(b, " { ")
    mut seen = bytes_new(64)
    mut k = list + 2
    while k < js_next(j, list) {
        if js_kind(j, k) == 5 {
            mut one = bytes_new(32)
            gen_variant(j.d.d, js_at(j, k), js_size(j, k), one)
            if !has_name(seen, one) { put_slice(seen, one.d, 0, one.n) ; put(seen, 10) ; put_slice(b, one.d, 0, one.n) ; put_str(b, ", ") }
        }
        k = js_next(j, k)
    }
    put_str(b, "Other(str) }") ; put(b, 10)
}

fn gen_struct(mut j: Json, s: int, own: Bytes, mut g: Gen, mut b: Bytes, depth: int) {
    let props = js_get(j, s, "properties")
    let must = js_get(j, s, "required")
    put_str(b, "pub struct ") ; put_slice(b, own.d, 0, own.n) ; put_str(b, " { ")
    mut k = props + 2
    mut n = 0
    while k < js_next(j, props) {
        if !gen_hidden(j, props, k) {
            if n > 0 { put_str(b, ", ") }
            n += 1
            put_str(b, "pub ")
            gen_name(j.d.d, js_at(j, k), js_size(j, k), b)
            put_str(b, ": ")
            mut inner = bytes_new(64)
            put_slice(inner, own.d, 0, own.n)
            gen_type_name(j.d.d, js_at(j, k), js_size(j, k), inner)
            gen_type(j, k + 2, inner, g, b, depth + 1, false)
            if !gen_needed(j, must, k) { put_str(b, "? = None") }
        }
        k = js_next(j, k + 2)
    }
    put_str(b, " }") ; put(b, 10)
}

// ---- words of the program and of the other server --------------------------------------------------------------------------
// Writes the value i of j. js, s: its schema. out: from the program to the server, otherwise back. The names are changed where
// gen_name and gen_variant have changed them, and only as deep as the types go
fn gen_words(js: Json, s: int, j: Json, i: int, out: bool, depth: int, mut o: Bytes) {
    let kind = gen_kind(js, s, depth)
    let have = js_kind(j, i)
    if kind == 1 && have == 5 { gen_choice(js, js_get(js, s, "enum"), j, i, out, o) ; return }
    // Other("x")
    if kind == 1 && have == 7 && out && js_count(j, i) == 1 { if js_is(j, i + 2, "Other") { js_write(j, i + 4, o) ; return } }
    if kind == 6 && have == 6 {
        let items = js_get(js, s, "items")
        j_arr(o)
        mut k = i + 2
        while k < js_next(j, i) { gen_words(js, items, j, k, out, depth + 1, o) ; k = js_next(j, k) }
        j_shut(o)
        return
    }
    if kind < 7 || have != 7 { js_write(j, i, o) ; return }
    let props = js_get(js, s, "properties")
    j_obj(o)
    mut k = i + 2
    while k < js_next(j, i) {
        mut p = 0 - 1
        mut name = bytes_new(32)
        mut skip = false
        js_text(j, k, name)
        if kind == 7 && out {
            p = gen_prop(js, props, name.d, 0, name.n)
            if p >= 0 {
                name.n = 0
                js_text(js, p, name)
                // An argument without a value is left out, unless the server insists on it
                skip = js_kind(j, k + 2) == 0 && !gen_needed(js, js_get(js, s, "required"), p)
            }
        }
        if kind == 7 && !out {
            p = js_find(js, props, name.d, 0, name.n) - 2
            if p < 0 { p = 0 - 1 } else {
                name.n = 0
                gen_name(js.d.d, js_at(js, p), js_size(js, p), name)
                skip = gen_hidden(js, props, p)
            }
        }
        if !skip {
            j_sep(o) ; j_quote(o, name.d, 0, name.n) ; put(o, 58)
            if p >= 0 { gen_words(js, p + 2, j, k + 2, out, depth + 1, o) } else {
                if kind == 8 { gen_words(js, js_get(js, s, "additionalProperties"), j, k + 2, out, depth + 1, o) } else { js_write(j, k + 2, o) }
            }
        }
        k = js_next(j, k + 2)
    }
    j_end(o)
}

fn gen_choice(js: Json, list: int, j: Json, i: int, out: bool, mut o: Bytes) {
    mut k = list + 2
    while k < js_next(js, list) {
        if js_kind(js, k) == 5 {
            mut one = bytes_new(32)
            gen_variant(js.d.d, js_at(js, k), js_size(js, k), one)
            if out { if js_is_bytes(j, i, one) { js_write(js, k, o) ; return } } else {
                if js_size(js, k) == js_size(j, i) { if same_run(js.d.d, js_at(js, k), j.d.d, js_at(j, i), js_size(j, i)) { j_all(o, one) ; return } }
            }
        }
        k = js_next(js, k)
    }
    if out { js_write(j, i, o) ; return }
    j_obj(o)
    j_key(o, "Other") ; js_write(j, i, o)
    j_end(o)
}
