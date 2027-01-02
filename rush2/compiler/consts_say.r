// Messages about values that are computed while compiling: a check that fails, with the calls that led there, a circle, too many steps, too much memory

// What the reader calls the expression of row r
fn kv_title(mut f: Front, r: int) {
    let d = f.va.d.d[r]
    if f.va.env.d[r] != 0 {
        // An expression inside of a function
        let n = f.va.node.d[r]
        put(f.dg.text, 96)
        if f.ast.to.d[n] - f.ast.at.d[n] <= 60 { say_source(f, f.ast.at.d[n], f.ast.to.d[n]) } else { say(f, "…") }
        put(f.dg.text, 96)
        return
    }
    put(f.dg.text, 96)
    say_fn_path(f, d)
    put(f.dg.text, 96)
}

// The place in the text that file, line and column of the module of the interpreter stand for, -1 = nobody knows
fn kv_where(mut f: Front, mut e: Eval, file: int, line: int, col: int) -> int {
    if file == 0 || line < 1 { return 0 - 1 }
    for i in irange(0, f.src.names.n) {
        let nm = f.src.names.d[i]
        if name_of(e.g.m.names, f.nm.text.d, f.nm.start.d[nm], f.nm.size.d[nm]) == file { return f.src.lines.d[f.src.lf.d[i] + line - 1] + col - 1 }
    }
    return 0 - 1
}
fn kv_spot(mut f: Front, mut e: Eval, own: int) -> int {
    // Of code of the library that was expanded, the call in the program
    let far = trap_program(e.g.m, own, false)
    let pos = if far != 0 { far } else { own }
    return kv_where(f, e, pos_file(pos), pos_line(pos), pos_col(pos))
}

// The instance whose code instruction v belongs to, -1 = none
fn kv_owner(e: Eval, v: int) -> int {
    if v < 0 { return 0 - 1 }
    let name = e.g.m.fun.name[e.g.m.blk.fun[e.g.m.ins.blk[v]]]
    if name >= e.inst.n { return 0 - 1 }
    return e.inst.d[name] - 1
}
fn kv_native(mut f: Front, e: Eval, y: int) -> bool {
    if y < 0 { return true }
    let d = e.g.s.ist.d.d[y]
    if d == 0 { return true }
    return pkg_of(f, d) == 1
}

// What went wrong, in the words of the runtime (runtime/arm64/text.S). v: the instruction, its operands are still there
fn kv_say_trap(mut f: Front, e: Eval, kind: int, v: int) {
    let op = if v >= 0 { e.g.m.ins.op[v] } else { 0 }
    let two = op == O_CHKIDX() || op >= O_SADDT() && op <= O_UMULT()
    if kind == 1 || kind == 10 {
        say(f, if kind == 1 { "index " } else { "slice bound " })
        if !two { say(f, "out of range") ; return }
        say_int(f, vm_operand(e.vm, 0))
        say(f, if kind == 1 { " is outside 0.." } else { " is outside 0..=" })
        say_int(f, vm_operand(e.vm, 1))
        return
    }
    if kind >= 2 && kind <= 4 {
        say(f, if kind == 2 { "addition overflows" } else if kind == 3 { "subtraction overflows" } else { "multiplication overflows" })
        if !two { return }
        say(f, ": ")
        say_int(f, vm_operand(e.vm, 0))
        say(f, if kind == 2 { " + " } else if kind == 3 { " - " } else { " * " })
        say_int(f, vm_operand(e.vm, 1))
        return
    }
    say(f, if kind == 5 { "division by zero" } else if kind == 6 { "a number does not fit the target type" } else if kind == 7 { "assertion failed" }
           else if kind == 8 { "contract not met" } else if kind == 9 { "code marked as unreachable was reached" } else if kind == 11 { "negation overflows" }
           else if kind == 12 { "shift count out of range" } else if kind == 13 { "it takes more than 512 MiB of memory" } else if kind == 14 { "stack overflow" }
           else if kind == 15 { "there is no value" } else { "check failed" })
}

// Values of the operands that have names: `i = 5, xs.len = 3`
fn kv_say_names(mut f: Front, e: Eval, site: int, v: int) {
    if site < 0 || v < 0 { return }
    let op = e.g.m.ins.op[v]
    if op != O_CHKIDX() && !(op >= O_SADDT() && op <= O_UMULT()) { return }
    for i in irange(0, 2) {
        let name = if i == 0 { e.g.m.sites.left.d[site] } else { e.g.m.sites.right.d[site] }
        if name != 0 {
            say(f, ", ")
            put_name(f.dg.text, e.g.m.names, name)
            say(f, " = ")
            say_int(f, vm_operand(e.vm, i))
        }
    }
}

// The error at the place of row r; its text follows
fn kv_err(mut f: Front, code: int, r: int) -> int {
    let n = f.va.node.d[r]
    return err(f, code, f.ast.at.d[n], f.ast.to.d[n])
}

// A check failed while row r was computed
fn kv_trapped(mut f: Front, mut e: Eval, r: int) {
    let v = vm_at(e.vm)
    let site = e.vm.site
    let kind = if e.vm.kind != 0 { e.vm.kind } else { e.g.m.sites.kind.d[site] }
    f.va.state.d[r] = 3
    let x = kv_err(f, 520, r)
    kv_title(f, r)
    say(f, " cannot be computed: ")
    if e.vm.msg.n > 0 && kind == 16 { put_slice(f.dg.text, e.vm.msg.d, 0, e.vm.msg.n) }
    else if site >= 0 && site < e.g.m.sites.kind.n && e.g.m.sites.shape.d[site] != 0 { put_name(f.dg.text, e.g.m.names, e.g.m.sites.text.d[site]) }
    else if site >= 0 && kind_has_text(kind) && e.g.m.sites.text.d[site] != 0 && e.g.m.ins.op[max2(v, 0)] == O_TRAP() { put_name(f.dg.text, e.g.m.names, e.g.m.sites.text.d[site]) }
    else { kv_say_trap(f, e, kind, v) }
    kv_calls_said(f, e, x, v, site)
}
// Kinds whose site carries a text of its own when the library stops with one
fn kind_has_text(kind: int) -> bool { return kind == 1 || kind == 13 || kind == 15 || kind == 16 }

// The way to instruction v: where it stands, unless that is the library, then the calls outside of the library
fn kv_calls_said(mut f: Front, mut e: Eval, x: int, v: int, site: int) {
    mut y = kv_owner(e, v)
    mut at = 0 - 1
    if site >= 0 { at = kv_where(f, e, e.g.m.sites.file.d[site], e.g.m.sites.line.d[site], e.g.m.sites.col.d[site]) }
    else if v >= 0 { at = kv_spot(f, e, e.g.m.ins.pos[v]) }
    mut said = 0
    // The place of the message says it already
    if !kv_native(f, e, y) && at >= 0 && at != f.dg.at.d[x] {
        why(f, x, at)
        say(f, "it fails here")
        if site >= 0 {
            if e.g.m.sites.text.d[site] != 0 && e.g.m.ins.op[v] != O_TRAP() {
                say(f, ": `")
                put_name(f.dg.text, e.g.m.names, e.g.m.sites.text.d[site])
                put(f.dg.text, 96)
            }
            kv_say_names(f, e, site, v)
        }
        said = 1
    }
    mut i = 0
    mut more = 0
    while true {
        let c = vm_caller(e.vm, i)
        i += 1
        if c < 0 { break }
        let up = kv_owner(e, c)
        let to = kv_spot(f, e, e.g.m.ins.pos[c])
        if !kv_native(f, e, up) && to >= 0 && to != f.dg.at.d[x] {
            if said < 6 {
                why(f, x, to)
                put(f.dg.text, 96)
                if y >= 0 { say_fn_path(f, e.g.s.ist.d.d[y]) }
                say(f, "` is called here")
                said += 1
            } else { more += 1 }
        }
        y = up
    }
    if more == 0 { return }
    why(f, x, f.ast.at.d[f.va.node.d[e.todo.d[e.todo.n - 2]]])
    say(f, "and ")
    say_int(f, more)
    say(f, " more calls lead there")
}

// The steps are used up
fn kv_tired(mut f: Front, mut e: Eval, r: int, own: int) {
    let x = kv_err(f, 521, r)
    kv_title(f, r)
    if own > 0 {
        say(f, " needs more than the ")
        say_int(f, own)
        say(f, " steps that `@steps` gives it")
    } else { say(f, " takes too long: all constants of a program together have 1,000,000,000 steps while compiling") }
    kv_calls_said(f, e, x, vm_at(e.vm), 0 - 1)
    why(f, x, f.ast.at.d[f.va.node.d[r]])
    if own > 0 { say(f, "either it does not end, or it needs a larger number there") }
    else { say(f, "either it does not end, or `@steps(n)` in front of the constant has to give it n steps of its own") }
}

// The interpreter does not understand its program: a mistake of the compiler
fn kv_left(mut f: Front, mut e: Eval, r: int) {
    let x = kv_err(f, 520, r)
    kv_title(f, r)
    say(f, " cannot be computed: the computation ends the program with `exit`")
    kv_calls_said(f, e, x, vm_at(e.vm), 0 - 1)
}

// Does the message of the interpreter contain these words?
fn kv_says(e: Eval, s: str) -> bool {
    let n = len(s)
    for from in irange(0, e.vm.msg.n - n + 1) {
        mut same = true
        for i in irange(0, n) { if e.vm.msg.d[from + i] != s[i] { same = false ; break } }
        if same { return true }
    }
    return false
}

fn kv_wrong(mut f: Front, mut e: Eval, r: int) {
    if kv_says(e, "the simulated memory is full") {
        let y = kv_err(f, 520, r)
        kv_title(f, r)
        say(f, " cannot be computed: it needs more memory than a computation may take while compiling")
        kv_calls_said(f, e, y, vm_at(e.vm), 0 - 1)
        return
    }
    let x = kv_err(f, 900, r)
    say(f, "mistake in the compiler: while ")
    kv_title(f, r)
    say(f, " was computed, ")
    put_slice(f.dg.text, e.vm.msg.d, 0, e.vm.msg.n)
    kv_calls_said(f, e, x, vm_at(e.vm), 0 - 1)
}

// The value cannot be kept
fn kv_uncopied(mut f: Front, mut e: Eval, r: int) {
    let bad = e.c.bad
    let x = kv_err(f, if bad == 2 { 523 } else if bad == 3 { 901 } else if bad == 4 { 512 } else { 900 }, r)
    if bad == 4 {
        say(f, "a value that is computed while compiling cannot keep a closure that uses variables around it")
        why(f, x, f.ast.at.d[f.va.node.d[r]])
        say(f, "write the closure as a function with a name and put that name here")
        return
    }
    if bad == 2 {
        kv_title(f, r)
        say(f, " is too large: one value has at most 64 MiB, all together 256 MiB")
        why(f, x, f.ast.at.d[f.va.node.d[r]])
        say(f, "compute it when the program starts, or read it from a file")
        return
    }
    if bad == 3 {
        say(f, "constants of type ")
        say_ty(f, f.va.ty.d[r])
        say(f, " cannot be compiled yet")
        return
    }
    say(f, "mistake in the compiler: ")
    kv_title(f, r)
    say(f, " refers to memory that is gone")
}

// Row w is needed, at node n, while it is being computed
fn kv_circle(mut f: Front, mut e: Eval, w: int, n: int) {
    mut i = 0
    while e.todo.d[i] != w { i += 2 }
    let x = kv_err(f, 522, w)
    say(f, "the value of ")
    kv_title(f, w)
    say(f, " needs itself")
    mut last = w
    while i < e.todo.n {
        let r = e.todo.d[i]
        if f.va.state.d[r] == 1 {
            if r != w {
                why(f, x, f.ast.at.d[e.todo.d[i + 1]])
                kv_title(f, last)
                say(f, " needs ")
                kv_title(f, r)
                last = r
            }
            f.va.state.d[r] = 3
        }
        i += 2
    }
    why(f, x, f.ast.at.d[n])
    kv_title(f, last)
    say(f, " needs ")
    kv_title(f, w)
    say(f, "; give one of them a value that does not need the others")
}
