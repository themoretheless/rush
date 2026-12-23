// What a program consists of: source files, literals, modules, declarations, local names, messages.
// `Front` holds everything; functions of the front end take it as `mut f: Front`.

struct Source { text: Bytes, starts: Ints, names: Ints,      // files: start in the text, name; text ends with a zero byte per file
                tk: Ints, ts: Ints, te: Ints, tv: Ints,      // tokens: kind, start, end, value
                tnl: Ints,                                   // 1 when a line ends before the token
                cs: Ints, ce: Ints, ct: Ints,                // comments: start, end, token that follows
                lits: Bytes, ls: Ints, ln: Ints,             // decoded text of literals: literal i is lits[ls[i] .. ls[i] + ln[i]]
                fl: Ints,                                    // float literals: pairs of bits (f64, f32)
                ft: Ints,                                    // files: first token
                notes: Ints,                                 // foreign spellings: (code, start, end) triples
                lines: Ints, lf: Ints,                       // where each line starts; files: number of their first line
                was: Ints, wrows: Ints, wedits: Ints, home: Bytes, mine: int, own: int }       // set by the driver after repairs in memory: files: the file with the text of the
                                                             // author, 0 = it is this one; rounds: file, first, number of its triples in
                                                             // wedits (those of fixes_apply). place_told (diag.r) reads them. home: folder of the
                                                             // program with a slash at the end, empty = the working directory. mine: number of a file of
                                                             // the library whose bodies are checked like those of the program, -1 = none (is_mine)

// Declarations. A number d names one; 0 = none
struct Decls { kind: Ints, node: Ints, mod: Ints, name: Ints, own: Ints, info: Ints, slots: i64_buf, next: Ints, pool: Ints,
               state: Ints }                                 // 0 only collected, 1 signature being read, 2 signature known, 3 body being checked, 4 body checked

// Functions that do nothing but compute, found from their text (check_calm.r): by name the first function, static or type of this name, the next one
// of the same name; of each declaration 1 = calm, 0 - n = seen by question n; declarations entered; questions so far;
// those still to be read; functions in impls of traits outside of the library
struct Calm { first: Ints, next: Ints, mark: Ints, done: int, asks: int, walk: Ints, user: Ints }

// Generic parameters: name, declaration they belong to, list of bounds (types of kind K_TRAIT), 1 for an integer
struct Pars { name: Ints, own: Ints, bounds: Ints, num: Ints,
              uses: Ints, like: Ints }                       // small letters: what they stand for (PU_* in decl_sig.r); the parameter of another declaration this one was given to

// Local names of all functions: name, node that introduces it, type, 1 = mut, function, kind (0 variable, 1 parameter, 2 index of a tensor)
struct Locals { name: Ints, node: Ints, ty: Ints, mu: Ints, own: Ints, kind: Ints, depth: Ints,
                apart: Ints }                                 // answers of the proofs: node of a par loop, local, 1 = no two rounds use the same element of it

// Messages. Texts are (start, size) in `text`
struct Diags { code: Ints, at: Ints, to: Ints, msg: Ints, msgn: Ints, want: Ints, got: Ints,
               wfirst: Ints, wlast: Ints, wat: Ints, wmsg: Ints, wmsgn: Ints, wnext: Ints,       // chain of reasons
               xfirst: Ints, xat: Ints, xto: Ints, xtext: Ints, xtextn: Ints, xsafe: Ints, xtitle: Ints, xtitlen: Ints, xnext: Ints, // repairs
               xnode: Ints,                                  // repairs: node whose canonical text is written, 0 = the text
               xthen: Ints, xthenn: Ints,                    // repairs: what is left after it: `runs`, or the next error; the driver has tried it
               xmore: Ints,                                  // repairs: number of the further edits that belong to it and lie behind it in these tables; of such an edit: minus its distance
               shown: Ints,                                  // repairs in the order in which they were printed: F1, F2 ...
               edits: Ints,                                  // of the last fixes_apply: triples start, end in the old text, size of the new
               text: Bytes, cur: Ints, errors: Ints }

struct Front { src: Source, nm: Names, ast: Ast, ty: Types, de: Decls, pa: Pars, lo: Locals, dg: Diags,
               mods: Ints, modfile: Ints, lang: Ints, opt: Ints, names: Ints, shash: i64_buf, ix: NameIndex, va: Values }

// What was computed while compiling (consts.r). A row is an expression with the types it was computed for. A blob is a value as bytes, with the places
// of the addresses inside of it
struct Values { d: Ints, xt: Ints, node: Ints, env: Ints,    // rows: declaration, its types, expression, what else was known around it (0 = nothing)
                ty: Ints, state: Ints, val: Ints,            // type of the value; 0 = new, 1 = being computed, 2 = done, 3 = failed; its blob
                slot: Ints,                                  // row + 1, by hash
                at: Ints, size: Ints, align: Ints,           // blobs: their bytes begin at `at` of `bytes`
                rel: Ints, nrel: Ints,                       // their addresses: first pair in `rels`, number of pairs
                hash: Ints, same: Ints,                      // hash of the content; blob + 1, by hash
                bytes: Bytes, rels: Ints,                    // rels: offset in the blob, the blob it leads to
                left: int, told: int,                        // steps that all constants together may still take; failures that were told with all calls
                soft: Ints,                                  // by blob: 1 = the program changes it (cells of statics)
                tabs: Ints, tabby: Ints,                     // tables of dyn values; by blob: 1 = it leads to one (consts_dyn.r)
                owed: Ints,                                  // rows of assertions `by exhaust` that wait
                lens: Ints, lack: Ints, walk: int, lenient: int,        // lengths in types that are computed (consts_len.r)
                target: int,                                 // the machine the program is built for: 0 arm64 with macos, + 1 x86_64, + 2 linux, + 4 windows. The driver sets it
                files: Ints,                                 // embedded files (consts_embed.r)
                env0: Ints,                                  // surroundings of expressions (consts_expr.r)
                kept: Bytes,                                 // values of the library's constants from the time when the compiler was built (consts_kept.r)
                strict: int }                                // 1 = the interpreter also looks for memory that nobody has written: for tests of the compiler

// From two numbers to a list of numbers that keeps the order in which they were added (decl.r: tab_add, tab_first)
struct Table { slots: i64_buf, used: int, ka: Ints, kb: Ints, val: Ints, next: Ints, last: Ints, k1: int, k2: int }

// Search of implementations (infer.r)
struct Search { trail: Ints, marks: Ints,                    // variables bound by unify since the first open mark; numbers of needs at the open marks
                busy: Ints, depth: int, lean: int,           // pairs item, type that are being decided part by part; open conditions of impls; first of the pairs an answer rests on
               fuel: int, tired: int, steps: int,           // steps left for this question; questions that ran out of them; steps of one unify
                found: Ints, epoch: int,                     // answers; those of older epochs are forgotten, impls were added since
                got: int, full: int,                         // of the last answer: type arguments of the impl, the trait with its arguments
                alias: int,                                  // 1 = methods are searched by @alias
                needs: Ints, calls: Ints, inst: Ints,        // what generic bodies need of their parameters, calls of generic functions, tested instances
               ndone: int, cdone: int, idone: int,          // needs, calls and instances that needs_test has read
                links: Ints }                                // who calls what: instance or -1, function, called function, its instance or -1, position

// Tables of decl.r and infer.r
struct NameIndex { tab: Table,                                   // names, members, implementations; keys KT_*
               mnode: Ints, mpkg: Ints,                      // of a module: its node in the tree of names, its package (0 the program, 1 the library)
               nname: Ints, nup: Ints, nmod: Ints, npkg: Ints, // tree of module names: last part, node above, module or -1, package
               roots: Ints, native: Ints,                    // triples: beginning of file names that is not part of the module name, package, node; packages that may contain native code
               tests: Ints, benches: Ints, impls: Ints,      // declarations
               mdone: int, idone: int,                       // modules and impls that are entered already
               env: int, at: int, guard: int,                // set by the checker: declaration whose body is checked, position in it, 1 inside of `if const`
               stk: Ints, words: Ints,                       // lists under construction; names this part knows
               near: Ints, nears: int, calm: Calm,           // candidates for a message; number of such messages
               short: Ints, later: Ints,                     // bare names to complete (position, declaration); written types whose bounds are to be checked (node, type)
               defs: Ints,                                   // of the checker: pairs unknown, type it becomes when nothing else decides
               nest: int, row: Ints, tmp: Bytes,             // depth of the type being read; scratch
               se: Search }

// Information of a declaration: a record in de.pool; de.info is its start
fn I_GENS() -> int { return 0 }       // list (Types) of K_PAR
fn I_SELF() -> int { return 1 }       // type of Self inside impl, struct, enum, trait (its own K_PAR for a trait)
fn I_PARAMS() -> int { return 2 }     // fn: list (Types) of parameter types, self first
fn I_RESULT() -> int { return 3 }     // fn: type; const, static, alias: type
fn I_LOCALS() -> int { return 4 }     // fn: first local; parameters come first, in order
fn I_NPAR() -> int { return 5 }       // fn: number of parameters, self included
fn I_FIELDS() -> int { return 6 }     // struct: start of records FI_* ; enum: start of records VI_*
fn I_NFIELDS() -> int { return 7 }
fn I_TRAIT() -> int { return 8 }      // impl: type of kind K_TRAIT or 0
fn I_MEMBERS() -> int { return 9 }    // impl, trait, struct, enum: list (de.pool) of declarations inside
fn I_BOUNDS() -> int { return 10 }    // conditions of where-clauses: list (de.pool) of pairs type, trait
fn I_EFFECTS() -> int { return 11 }   // fn: inferred effects, bits EF_*
fn I_SUMMARY() -> int { return 12 }   // fn: record of flow.r
fn I_TRAITFN() -> int { return 13 }   // fn inside an impl of a trait: the function of the trait
fn I_VALUE() -> int { return 14 }     // const: value once it is known
fn I_NLOCALS() -> int { return 15 }   // number of locals from I_LOCALS on, those of closures included
fn I_FLAGS() -> int { return 16 }     // attributes DF_*, language item, operation of the compiler: has_flag, lang_no, builtin_no
fn I_RIGHTS() -> int { return 17 }    // fn: list of rights in de.pool, 0 = none: number, then (effect, RT_*, text or parameter, node); check_effect.r
fn I_SIZE() -> int { return 18 }

// Field of a structure or of a variant
fn FI_NAME() -> int { return 0 }
fn FI_TYPE() -> int { return 1 }
fn FI_DEFAULT() -> int { return 2 }   // expression or 0
fn FI_NODE() -> int { return 3 }
fn FI_SIZE() -> int { return 4 }
// Variant of an enum
fn VI_NAME() -> int { return 0 }
fn VI_FIELDS() -> int { return 1 }    // start of its records FI_*
fn VI_NFIELDS() -> int { return 2 }
fn VI_NUMBER() -> int { return 3 }
fn VI_NODE() -> int { return 4 }
fn VI_SIZE() -> int { return 5 }

// Effects
fn EF_FS_READ() -> int { return 1 }
fn EF_FS_WRITE() -> int { return 2 }
fn EF_NET() -> int { return 4 }
fn EF_PROC() -> int { return 8 }
fn EF_ENV() -> int { return 16 }
fn EF_TIME() -> int { return 32 }
fn EF_RAND() -> int { return 64 }
fn EF_TERM() -> int { return 128 }
fn EF_GPU() -> int { return 256 }
fn EF_SHARED() -> int { return 512 }   // touches a Mutex, Atomic, Channel, Once
fn EF_LISTEN() -> int { return 1024 }
fn EF_MCP() -> int { return 2048 }     // calls a tool of another server
fn EF_EDIT() -> int { return 4096 }    // changes the project through dev
fn EF_DEPS() -> int { return 8192 }
fn EF_WAITS() -> int { return 16384 }  // may wait for another task: with, send, recv, wait, join, select
fn EF_NATIVE() -> int { return 32768 } // calls what the compiler cannot look into, in a package that may do so
fn EF_INNER() -> int { return 17376 }  // time rand term gpu shared waits: nobody is asked for them (spec 5.1)
fn EF_ALLOC() -> int { return 65536 }  // not permissions but reported in the same way
fn EF_TRAP() -> int { return 131072 }
fn EF_LOOP() -> int { return 262144 }  // may not end

// What the checker writes into rf of a node
//   RK_*  + number * 16
fn RK_LOCAL() -> int { return 1 }     // a local
fn RK_DECL() -> int { return 2 }      // function, constant, static: declaration; type arguments in xt
fn RK_FIELD() -> int { return 3 }     // number of the field
fn RK_VARIANT() -> int { return 4 }   // number of the variant; the enum is in the type
fn RK_TYPE() -> int { return 5 }      // the name is a type (value of kind K_META)
fn RK_METHOD() -> int { return 6 }    // function found by name in a type or trait; type arguments (of impl, then own) in xt
fn RK_MODULE() -> int { return 7 }
fn RK_BUILTIN() -> int { return 8 }   // operation of the compiler, number B_*
fn RK_CALLVAL() -> int { return 9 }   // call of a value of a function type
fn RK_NEW() -> int { return 10 }      // construction of a structure
fn rk(ref: int) -> int { return ref & 15 }
fn rnum(ref: int) -> int { return ref >> 4 }
fn ref_make(kind: int, number: int) -> int { return kind + (number << 4) }

// Conversions written into cv, applied from the inside out; one byte each, up to four, the first in the lowest byte.
// The upper 32 bits hold the type after all of them (docs/checked.md)
fn CV_WIDEN() -> int { return 1 }     // integer to a wider one that holds every value
fn CV_NARROW() -> int { return 2 }    // integer to a narrower one, checked
fn CV_TOFLOAT() -> int { return 3 }   // integer to float
fn CV_FWIDEN() -> int { return 4 }    // f16 bf16 f32 to a wider float
fn CV_SOME() -> int { return 5 }      // T to T?
fn CV_OK() -> int { return 6 }        // T to T ! E
fn CV_FREEZE() -> int { return 7 }    // String to str, List to run, array to run, mut run to run
fn CV_DYN() -> int { return 8 }       // value to dyn Trait, closure to dyn fn
fn CV_NEVER() -> int { return 9 }     // the value never arrives
fn CV_LITERAL() -> int { return 10 }  // the constant takes the wanted type
fn CV_ERROR() -> int { return 11 }    // error to a wider error type (From, or Error)
fn CV_GROW() -> int { return 12 }     // array or run constant to a List, str constant to a String
fn CV_ITER() -> int { return 13 }     // what the method iter() of the value gives: containers and sequences where a method of Iter is called
fn CV_CALLER() -> int { return 14 }   // stored dyn fn where a fn is wanted: calls go through its address
fn CV_EXACT() -> int { return 15 }    // run, list or text of bytes where an array is wanted: the length is checked (kind 10)
fn CV_TEXT() -> int { return 17 }     // char where a str is wanted: a text of its own, f"{c}"
fn CV_PLACES() -> int { return 18 }   // `mut xs` in the head of a loop, in front of a chain or alone: what the method iter_mut() of the container gives
fn CV_SHAPE() -> int { return 19 }    // tensor with sizes known only at run time where the type names them: they are compared (kind 10)
fn CV_TENSOR() -> int { return 20 }   // run as a tensor of one dimension that sees the same elements
fn CV_ITEMS() -> int { return 21 }    // tensor of one dimension as the run of its elements
fn CV_JSON() -> int { return 22 }     // number, text, bool, None, list, map or structure as Json: Json.from(x) is called
fn CV_ROWS() -> int { return 16 }      // List<List<T>> or [[T; N]; M] as [[T]], List<String> as [str]: a new run with a view of each row

fn front_new() -> Front { return front_keyed(1) }
// seed: a random number, so that nobody can prepare a program whose names collide in the tables
fn front_keyed(seed: int) -> Front {
    return Front {
        src: Source { text: bytes_new(65536), starts: ints_new(64), names: ints_new(64), tk: ints_new(8192), ts: ints_new(8192), te: ints_new(8192),
                      tv: ints_new(8192), tnl: ints_new(8192), cs: ints_new(256), ce: ints_new(256), ct: ints_new(256), lits: bytes_new(4096), ls: ints_new(256), ln: ints_new(256), fl: ints_new(64), ft: ints_new(64), notes: ints_new(64),
                      lines: ints_new(1024), lf: ints_new(64), was: ints_new(8), wrows: ints_new(8), wedits: ints_new(8), home: bytes_new(8), mine: 0 - 1, own: 1 },
        nm: names_keyed(seed), ast: ast_new(), ty: types_keyed(seed),
        de: decls_new(),
        pa: Pars { name: ints_new(64), own: ints_new(64), bounds: ints_new(64), num: ints_new(64), uses: ints_new(64), like: ints_new(64) },
        lo: Locals { name: ints_new(1024), node: ints_new(1024), ty: ints_new(1024), mu: ints_new(1024), own: ints_new(1024), kind: ints_new(1024), depth: ints_new(1024), apart: ints_new(16) },
        dg: diags_new(),
        mods: ints_new(64), modfile: ints_new(64), lang: ints_new(64), opt: ints_new(16), names: ints_new(256), shash: i64_buf(16), ix: index_new(),
        va: values_new() }
}
fn values_new() -> Values {
    return Values { d: ints_new(64), xt: ints_new(64), node: ints_new(64), env: ints_new(64), ty: ints_new(64), state: ints_new(64), val: ints_new(64), slot: ints_new(16),
                    at: ints_new(64), size: ints_new(64), align: ints_new(64), rel: ints_new(64), nrel: ints_new(64), hash: ints_new(64), same: ints_new(16),
                    bytes: bytes_new(4096), rels: ints_new(64), left: 1000000000, told: 0, soft: ints_new(64), tabs: ints_new(8), tabby: ints_new(64), owed: ints_new(16), lens: ints_new(8), lack: ints_new(8), walk: 0, lenient: 0, kept: bytes_new(8), target: 0, files: ints_new(16), env0: ints_new(16), strict: 0 }
}

fn table_new() -> Table {
    return Table { slots: i64_buf(4096), used: 0, ka: ints_new(2048), kb: ints_new(2048), val: ints_new(2048), next: ints_new(2048), last: ints_new(2048), k1: 1, k2: 3 }
}

fn index_new() -> NameIndex {
    return NameIndex { tab: table_new(), mnode: ints_new(64), mpkg: ints_new(64),
                   nname: ints_new(64), nup: ints_new(64), nmod: ints_new(64), npkg: ints_new(64), roots: ints_new(8), native: ints_new(4),
                   tests: ints_new(64), benches: ints_new(16), impls: ints_new(256), mdone: 0, idone: 0, env: 0, at: 0, guard: 0,
                   stk: ints_new(256), words: ints_new(256), near: ints_new(64), nears: 0, calm: Calm { first: ints_new(64), next: ints_new(64), mark: ints_new(64), done: 0, asks: 0, walk: ints_new(64), user: ints_new(16) },
                   short: ints_new(64), later: ints_new(64), defs: ints_new(16), nest: 0, row: ints_new(200), tmp: bytes_new(256),
                   se: Search { trail: ints_new(256), marks: ints_new(64), busy: ints_new(64), depth: 0, lean: 0, fuel: 0, tired: 0, steps: 0, found: ints_new(1024), epoch: 0,
                                got: 0, full: 0, alias: 0, needs: ints_new(256), calls: ints_new(1024), inst: ints_new(256), ndone: 0, cdone: 0, idone: 0, links: ints_new(1024) } }
}

fn decls_new() -> Decls {
    mut d = Decls { kind: ints_new(1024), node: ints_new(1024), mod: ints_new(1024), name: ints_new(1024), own: ints_new(1024), info: ints_new(1024),
                    slots: i64_buf(4096), next: ints_new(1024), pool: ints_new(4096), state: ints_new(1024) }
    ints_push(d.pool, 0)
    decl_new(d, 0, 0, 0, 0, 0)
    return d
}

fn decl_new(mut d: Decls, kind: int, node: int, mod: int, name: int, own: int) -> int {
    let id = ints_push(d.kind, kind)
    ints_push(d.node, node)
    ints_push(d.mod, mod)
    ints_push(d.name, name)
    ints_push(d.own, own)
    ints_push(d.next, 0)
    ints_push(d.state, 0)
    ints_push(d.info, d.pool.n)
    for i in irange(0, I_SIZE()) { ints_push(d.pool, 0) }
    return id
}

fn info(f: Front, decl: int, field: int) -> int { return f.de.pool.d[f.de.info.d[decl] + field] }
fn info_set(mut f: Front, decl: int, field: int, value: int) { f.de.pool.d[f.de.info.d[decl] + field] = value }

// ---- messages -------------------------------------------------------------------------
fn diags_new() -> Diags {
    return Diags { code: ints_new(16), at: ints_new(16), to: ints_new(16), msg: ints_new(16), msgn: ints_new(16), want: ints_new(16), got: ints_new(16),
                   wfirst: ints_new(16), wlast: ints_new(16), wat: ints_new(16), wmsg: ints_new(16), wmsgn: ints_new(16), wnext: ints_new(16),
                   xfirst: ints_new(16), xat: ints_new(16), xto: ints_new(16), xtext: ints_new(16), xtextn: ints_new(16), xsafe: ints_new(16),
                   xtitle: ints_new(16), xtitlen: ints_new(16), xnext: ints_new(16), xnode: ints_new(16), xthen: ints_new(16), xthenn: ints_new(16), xmore: ints_new(16), shown: ints_new(16), edits: ints_new(16), text: bytes_new(1024), cur: ints_new(4), errors: ints_new(4) }
}

// Codes below 1000 are errors, from 1000 on notes. The text follows with `say...`; the message is what was said until the next
// call of err, why or fix
// At most 1,000 are kept; a later one takes the place of the last. From 900 on a note only takes the place of a note
fn err(mut f: Front, code: int, at: int, to: int) -> int {
    say_end(f)
    let n = f.dg.code.n
    if n >= 1000 { diags_cut(f) } else {
        if n >= 900 && code >= 1000 { if f.dg.code.d[n - 1] >= 1000 { diags_cut(f) } }
    }
    let d = ints_push(f.dg.code, code)
    ints_push(f.dg.at, at)
    ints_push(f.dg.to, to)
    ints_push(f.dg.msg, f.dg.text.n)
    ints_push(f.dg.msgn, 0)
    ints_push(f.dg.want, 0)
    ints_push(f.dg.got, 0)
    ints_push(f.dg.wfirst, 0 - 1)
    ints_push(f.dg.wlast, 0 - 1)
    ints_push(f.dg.xfirst, 0 - 1)
    if code < 1000 { ints_push(f.dg.errors, d) }
    say_begin(f, 0, d)
    return d
}

// cur: 0 = nothing open, else what (0 message, 1 reason, 2 repair text, 3 repair title, 4 what is left after the repair), number, start of the text
fn say_begin(mut f: Front, what: int, number: int) {
    f.dg.cur.n = 0
    ints_push(f.dg.cur, what)
    ints_push(f.dg.cur, number)
    ints_push(f.dg.cur, f.dg.text.n)
}

fn say_end(mut f: Front) {
    if f.dg.cur.n == 0 { return }
    let what = f.dg.cur.d[0]
    let number = f.dg.cur.d[1]
    let size = f.dg.text.n - f.dg.cur.d[2]
    if what == 0 { f.dg.msgn.d[number] = size }
    if what == 1 { f.dg.wmsgn.d[number] = size }
    if what == 2 { f.dg.xtextn.d[number] = size }
    if what == 3 { f.dg.xtitlen.d[number] = size }
    if what == 4 { f.dg.xthenn.d[number] = size }
    f.dg.cur.n = 0
}

fn say(mut f: Front, s: str) { put_str(f.dg.text, s) }
fn say_int(mut f: Front, v: int) { put_int(f.dg.text, v) }
fn say_name(mut f: Front, name: int) { put_name(f.dg.text, f.nm, name) }
fn say_source(mut f: Front, at: int, to: int) { put_slice(f.dg.text, f.src.text.d, at, to - at) }

// One more reason, with the place it comes from
fn why(mut f: Front, d: int, at: int) {
    say_end(f)
    let w = ints_push(f.dg.wat, at)
    ints_push(f.dg.wmsg, f.dg.text.n)
    ints_push(f.dg.wmsgn, 0)
    ints_push(f.dg.wnext, 0 - 1)
    if f.dg.wfirst.d[d] < 0 { f.dg.wfirst.d[d] = w } else { f.dg.wnext.d[f.dg.wlast.d[d]] = w }
    f.dg.wlast.d[d] = w
    say_begin(f, 1, w)
}

// A repair: replace at..to by the text that is said next; call fix_title afterwards to describe it
fn fix(mut f: Front, d: int, at: int, to: int, safe: int) -> int {
    say_end(f)
    let x = ints_push(f.dg.xat, at)
    ints_push(f.dg.xto, to)
    ints_push(f.dg.xtext, f.dg.text.n)
    ints_push(f.dg.xtextn, 0)
    ints_push(f.dg.xsafe, safe)
    ints_push(f.dg.xtitle, 0)
    ints_push(f.dg.xtitlen, 0)
    ints_push(f.dg.xnode, 0)
    ints_push(f.dg.xthen, 0)
    ints_push(f.dg.xthenn, 0)
    ints_push(f.dg.xmore, 0)
    ints_push(f.dg.xnext, f.dg.xfirst.d[d])
    f.dg.xfirst.d[d] = x
    say_begin(f, 2, x)
    return x
}

// Another place that the last repair changes, behind the ones before it; its text follows. All of them are written, or none
fn fix_also(mut f: Front, at: int, to: int) {
    say_end(f)
    let x = ints_push(f.dg.xat, at)
    mut head = x - 1
    if f.dg.xmore.d[head] < 0 { head += f.dg.xmore.d[head] }
    f.dg.xmore.d[head] += 1
    ints_push(f.dg.xto, to)
    ints_push(f.dg.xtext, f.dg.text.n)
    ints_push(f.dg.xtextn, 0)
    ints_push(f.dg.xsafe, 0)
    ints_push(f.dg.xtitle, 0)
    ints_push(f.dg.xtitlen, 0)
    ints_push(f.dg.xnode, 0)
    ints_push(f.dg.xthen, 0)
    ints_push(f.dg.xthenn, 0)
    ints_push(f.dg.xmore, head - x)
    ints_push(f.dg.xnext, 0 - 1)
    say_begin(f, 2, x)
}

fn fix_title(mut f: Front, x: int) {
    say_end(f)
    f.dg.xtitle.d[x] = f.dg.text.n
    say_begin(f, 3, x)
}

// What is left when this repair has been applied to a copy
fn fix_then(mut f: Front, x: int) {
    say_end(f)
    f.dg.xthen.d[x] = f.dg.text.n
    say_begin(f, 4, x)
}

fn diags_cut(mut f: Front) {
    let last = f.dg.code.n - 1
    f.dg.text.n = f.dg.msg.d[last]
    if f.dg.wfirst.d[last] >= 0 {
        let w = f.dg.wfirst.d[last]
        f.dg.wat.n = w ; f.dg.wmsg.n = w ; f.dg.wmsgn.n = w ; f.dg.wnext.n = w
    }
    mut x = f.dg.xfirst.d[last]
    while x >= 0 {
        let older = f.dg.xnext.d[x]
        f.dg.xat.n = x ; f.dg.xto.n = x ; f.dg.xtext.n = x ; f.dg.xtextn.n = x ; f.dg.xsafe.n = x
        f.dg.xtitle.n = x ; f.dg.xtitlen.n = x ; f.dg.xnext.n = x ; f.dg.xnode.n = x ; f.dg.xthen.n = x ; f.dg.xthenn.n = x ; f.dg.xmore.n = x
        x = older
    }
    diags_drop(f, last)
}

// ---- whole files ----------------------------------------------------------------------------------------------------
// Messages of the lexer or parser about this part of the text
fn w_has_errors(f: Front, at: int, to: int) -> bool {
    for d in irange(0, f.dg.code.n) { if f.dg.code.d[d] < 200 && f.dg.at.d[d] >= at && f.dg.at.d[d] <= to { return true } }
    return false
}

// Try something and forget its messages
fn diags_mark(mut f: Front) -> int { say_end(f) ; return f.dg.code.n }
fn diags_drop(mut f: Front, mark: int) {
    say_end(f)
    f.dg.code.n = mark
    f.dg.at.n = mark
    f.dg.to.n = mark
    f.dg.msg.n = mark
    f.dg.msgn.n = mark
    f.dg.want.n = mark
    f.dg.got.n = mark
    f.dg.wfirst.n = mark
    f.dg.wlast.n = mark
    f.dg.xfirst.n = mark
    while f.dg.errors.n > 0 && f.dg.errors.d[f.dg.errors.n - 1] >= mark { f.dg.errors.n -= 1 }
}

// ---- positions --------------------------------------------------------------------------
// The last i in from..to with table[i] <= at; the table grows
fn last_below(table: Ints, from: int, to: int, at: int) -> int {
    mut lo = from
    mut hi = to
    while hi - lo > 1 {
        let mid = lo + (hi - lo) / 2
        if table.d[mid] <= at { lo = mid } else { hi = mid }
    }
    return lo
}

fn file_of(f: Front, at: int) -> int { return last_below(f.src.starts, 0, f.src.starts.n, at) }

// The number of the line in the table `lines`; needs the table that file_add makes
fn line_row(f: Front, at: int) -> int {
    let file = file_of(f, at)
    mut to = f.src.lines.n
    if file + 1 < f.src.lf.n { to = f.src.lf.d[file + 1] }
    return last_below(f.src.lines, f.src.lf.d[file], to, at)
}

fn line_of(f: Front, at: int) -> int { return line_row(f, at) - f.src.lf.d[file_of(f, at)] + 1 }
fn column_of(f: Front, at: int) -> int { return at - f.src.lines.d[line_row(f, at)] + 1 }
