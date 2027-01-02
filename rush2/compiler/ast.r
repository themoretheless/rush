// The syntax tree: one table for all files of a program.
//
// A node is a number, 0 = nothing. Its meaning is its kind, its content four numbers a b c d; more than four
// go into a record in the pool. A list is a place in the pool: the number of items, then the items; 0 = empty.
// Positions are offsets into one text that holds all files one after the other.
// The checker writes its results beside the tree: ty (type), rf (what a name or call refers to), cv (conversion
// applied to the value of the node), xt (list, usually type arguments).

struct Ast { k: Ints, a: Ints, b: Ints, c: Ints, d: Ints, at: Ints, to: Ints, pool: Ints,
             ty: Ints, rf: Ints, cv: Ints, xt: Ints }

fn ast_new() -> Ast {
    mut t = Ast { k: ints_new(4096), a: ints_new(4096), b: ints_new(4096), c: ints_new(4096), d: ints_new(4096),
                  at: ints_new(4096), to: ints_new(4096), pool: ints_new(4096),
                  ty: ints_new(4096), rf: ints_new(4096), cv: ints_new(4096), xt: ints_new(4096) }
    ints_push(t.pool, 0)
    node(t, 0, 0, 0)
    return t
}

// A new node without content. One that stands for something missing has no text: to = at
fn node(mut t: Ast, kind: int, at: int, to: int) -> int {
    let n = ints_push(t.k, kind)
    ints_push(t.a, 0)
    ints_push(t.b, 0)
    ints_push(t.c, 0)
    ints_push(t.d, 0)
    ints_push(t.at, at)
    if to < at { ints_push(t.to, at) } else { ints_push(t.to, to) }
    ints_push(t.ty, 0)
    ints_push(t.rf, 0)
    ints_push(t.cv, 0)
    ints_push(t.xt, 0)
    return n
}

fn node3(mut t: Ast, kind: int, at: int, to: int, a: int, b: int, c: int) -> int { return node4(t, kind, at, to, a, b, c, 0) }

fn node4(mut t: Ast, kind: int, at: int, to: int, a: int, b: int, c: int, d: int) -> int {
    let n = node(t, kind, at, to)
    t.a.d[n] = a
    t.b.d[n] = b
    t.c.d[n] = c
    t.d.d[n] = d
    return n
}

// Lists: collect items in a scratch list of the caller, then store the part from `from` on
fn list_of(mut t: Ast, mut work: Ints, from: int) -> int {
    let n = work.n - from
    if n == 0 { return 0 }
    let at = ints_push(t.pool, n)
    mut i = from
    while i < work.n {
        ints_push(t.pool, work.d[i])
        i += 1
    }
    work.n = from
    return at
}
fn list_one(mut t: Ast, x: int) -> int {
    let at = ints_push(t.pool, 1)
    ints_push(t.pool, x)
    return at
}
fn list_len(t: Ast, list: int) -> int { return t.pool.d[list] }
fn list_at(t: Ast, list: int, i: int) -> int { return t.pool.d[list + 1 + i] }

// Records: `n` numbers in a row, all zero at first
fn rec_new(mut t: Ast, n: int) -> int {
    let at = t.pool.n
    for i in irange(0, n) { ints_push(t.pool, 0) }
    return at
}

// ---- expressions ------------------------------------------------------------------
fn N_INT() -> int { return 1 }        // a = value, b = 1 when it needs the unsigned range
fn N_FLOAT() -> int { return 2 }      // a = bits of the nearest f64, b = bits of the nearest f32
fn N_CHAR() -> int { return 3 }       // a = code point
fn N_STR() -> int { return 4 }        // a = start in the table of literals, b = bytes
fn N_BYTES() -> int { return 5 }      // the same, b"..."
fn N_BOOL() -> int { return 6 }       // a = 0 or 1
fn N_NONE() -> int { return 7 }       // None
fn N_UNIT() -> int { return 8 }       // ()
fn N_FSTR() -> int { return 9 }       // a = list of N_STR and N_FMT
fn N_FMT() -> int { return 10 }       // a = expression, b = record F_*, 0 = no format
fn N_NAME() -> int { return 11 }      // a = name
fn N_FIELD() -> int { return 12 }     // a = object, b = name; a = 0 for .circle, d = 1 for the implicit .call of a value
fn N_TUPAT() -> int { return 13 }     // a = object, b = number: t.0
fn N_CALL() -> int { return 14 }      // a = what is called, b = list of N_ARG, c = 1 when a stands in parentheses: (self.keep)(x) calls a value, not a method
fn N_ARG() -> int { return 15 }       // a = expression, b = name or 0, c = 1 for ..old, d = 1 for name: and 2 for {name} in a pattern
fn N_INST() -> int { return 16 }      // a = name or path, b = list of types: f<int>
fn N_INDEX() -> int { return 17 }     // a = object, b = list of indices (N_RANGE for a part, N_FROMEND for ^i)
fn N_RANGE() -> int { return 18 }     // a = from or 0, b = to or 0, c = 1 for ..=
fn N_FROMEND() -> int { return 19 }   // a = distance from the end
fn N_UN() -> int { return 20 }        // a = operator OP_NEG OP_NOT OP_INV, b
fn N_BIN() -> int { return 21 }       // a = operator, b, c
fn N_CHAIN() -> int { return 22 }     // a = list: expression, operator, expression, operator, expression ...
fn N_IS() -> int { return 23 }        // a = expression, b = pattern
fn N_TRY() -> int { return 24 }       // a = expression: e?
fn N_MUT() -> int { return 25 }       // a = place: mut x
fn N_IF() -> int { return 26 }        // a = condition, b = block, c = block, N_IF or 0
fn N_LETCOND() -> int { return 27 }   // a = pattern, b = expression, only inside conditions
fn N_MATCH() -> int { return 28 }     // a = value, b = list of N_ARM
fn N_ARM() -> int { return 29 }       // a = pattern, b = guard or 0, c = body. In select: b = channel or delay, d = source call
fn N_BLOCK() -> int { return 30 }     // a = list of statements, b = last expression or 0, c = select arms for formatting, d = 1 for a callable bound as a closure
fn N_CLOSURE() -> int { return 31 }   // a = list of N_CPAR, b = result type or 0, c = body, d = local function number; the body may be a statement: |mut v| v += 1
fn N_CPAR() -> int { return 32 }      // a = pattern, b = type or 0, c = 1 for mut
fn N_ARRAY() -> int { return 33 }     // a = list
fn N_REPEAT() -> int { return 34 }    // a = value, b = count
fn N_TUPLE() -> int { return 35 }     // a = list
fn N_LOOP() -> int { return 36 }      // a = block, b = record L_*
fn N_SPAWN() -> int { return 37 }     // a = expression
fn N_SCOPE() -> int { return 38 }     // a = block, b = list of N_ARG
fn N_ATTEMPT() -> int { return 39 }   // a = block
fn N_REGION() -> int { return 40 }    // a = block
fn N_HOLE() -> int { return 41 }      // a = name or 0; after checking: b, c = lists of visible and fitting locals, d = diagnostic + 1
fn N_OLD() -> int { return 42 }       // a = expression, only in contracts
fn N_QUANT() -> int { return 43 }     // a = 0 forall 1 exists, b = name, c = sequence, or a type (forall x: u8), d = body; several names are nested
fn N_REDUCE() -> int { return 44 }    // a = name of the reduction, b = list of N_ARG (index name, range or 0), c = body: sum[k](...)
fn N_CONST_IF() -> int { return 45 }  // as N_IF, chosen while compiling
fn N_ERROR() -> int { return 46 }     // something that could not be read; reported already
fn N_MAP() -> int { return 47 }       // a = list of N_PAIR, b = 1 when the first key is a name: {a: 1}; {} is an empty N_BLOCK
fn N_PAIR() -> int { return 48 }      // a = key, b = value, only in N_MAP; c = 1 for a name in parentheses, {(a): 1}: the value of a is the key

// ---- statements -------------------------------------------------------------------
// N_RETURN, N_BREAK, N_CONTINUE may stand where an expression is expected (x ?? return, Some(_) => break).
// The body of a match arm or of a closure that is another statement is a block with this statement.
fn N_LET() -> int { return 60 }       // a = pattern, b = type or 0, c = value or 0, d = else block or 0; mut is in the pattern
fn N_ASSIGN() -> int { return 61 }    // a = place, b = operator or 0, c = value; the place may be a tuple of places: (a, b) = (b, a)
fn N_WHILE() -> int { return 62 }     // a = condition, b = record L_*, c = block
fn N_FOR() -> int { return 63 }       // a = pattern, b = sequence, c = block, d = record L_*
fn N_BREAK() -> int { return 64 }     // a = label or 0, b = value or 0
fn N_CONTINUE() -> int { return 65 }  // a = label or 0
fn N_RETURN() -> int { return 66 }    // a = value or 0
fn N_DEFER() -> int { return 67 }     // a = expression, or a block that holds one statement: defer n = 0
fn N_ASSERT() -> int { return 68 }    // a = condition, b = text or 0, c = 1 for by exhaust
fn N_DO() -> int { return 69 }        // a = expression whose value is not used
fn N_TLET() -> int { return 70 }      // a = name, b = list of N_ARG (index name, range or 0), c = value, d = record L_*

// Record of a loop: 0 label, 1 list of invariants (D_CLAUSE), 2 list of decreases (expressions), 3 kind (0 plain, 1 par, 2 par(gpu), 3 strict), 4 list of N_ARG of par
fn L_LABEL() -> int { return 0 }
fn L_INV() -> int { return 1 }
fn L_DEC() -> int { return 2 }
fn L_PAR() -> int { return 3 }
fn L_ARGS() -> int { return 4 }
fn L_PAIR() -> int { return 5 }     // 1: `for a, b in e`: a pair of e, or the number of the round and a value; the checker decides
fn L_SIZE() -> int { return 6 }
fn L_STRICT() -> int { return 3 }     // value of L_PAR: strict for

// Record of a format: 0 fill, 1 align (0 none, 1 <, 2 >, 3 ^), 2 sign (0, 1 = +), 3 width expression, 4 precision expression,
// 5 kind (0 plain, or the letter x X b o e ?), 6 zero padding, 7 group digits, 8 show the text of the expression (x=), 9 prefix 0x
fn F_FILL() -> int { return 0 }
fn F_ALIGN() -> int { return 1 }
fn F_SIGN() -> int { return 2 }
fn F_WIDTH() -> int { return 3 }
fn F_PREC() -> int { return 4 }
fn F_KIND() -> int { return 5 }
fn F_ZERO() -> int { return 6 }
fn F_GROUP() -> int { return 7 }
fn F_ECHO() -> int { return 8 }       // position behind the =; the text that is shown begins behind the brace
fn F_PREFIX() -> int { return 9 }
fn F_SIZE() -> int { return 10 }

// ---- patterns ---------------------------------------------------------------------
fn P_WILD() -> int { return 80 }      // _
fn P_LIT() -> int { return 81 }       // a = literal expression (N_UN for a negative number, N_NONE)
fn P_RANGE() -> int { return 82 }     // a = from or 0, b = to or 0, c = 1 for ..=
fn P_BIND() -> int { return 83 }      // a = name, b = pattern or 0, c = 1 for mut, d = 1 in the pattern of a loop or of a closure; rf = local, or the variant or constant when the name is one
fn P_CTOR() -> int { return 84 }      // a = path, 0 to infer the structure in {x, y}, b = N_ARG patterns, c = 1 for ..
fn P_TUPLE() -> int { return 85 }     // a = list
fn P_RUN() -> int { return 86 }       // a = list of patterns in front, b = list behind, c = 1 with .., d = name of the middle or 0
fn P_OR() -> int { return 87 }        // a = list

// ---- types ------------------------------------------------------------------------
fn Y_NAME() -> int { return 90 }      // a = path expression (N_NAME, N_FIELD), b = list of arguments: types, Y_DIMS, or expressions made of numbers;
                                      // a single name is always a Y_NAME, also where it stands for a number (dot<n>)
fn Y_RUN() -> int { return 91 }       // a = element
fn Y_ARR() -> int { return 92 }       // a = element, b = count expression
fn Y_TUPLE() -> int { return 93 }     // a = list, empty = ()
fn Y_FN() -> int { return 94 }        // a = list of parameters, b = result or 0, c = 1 for dyn fn
fn Y_DYN() -> int { return 95 }       // a = Y_NAME
fn Y_OPT() -> int { return 96 }       // a
fn Y_RES() -> int { return 97 }       // a = value, b = error or 0
fn Y_MUT() -> int { return 98 }       // a
fn Y_SELF() -> int { return 99 }
fn Y_DIMS() -> int { return 100 }     // a = list of expressions or Y_ANY: [m, n] as an argument of Tensor
fn Y_ANY() -> int { return 101 }      // _
fn Y_GIVEN() -> int { return 102 }    // a = number of a type: the checker puts it where f.Type of `for f in fields(T)` was written

// ---- declarations: a = record, b = name ----------------------------------------------
fn D_FN() -> int { return 110 }
fn D_STRUCT() -> int { return 111 }
fn D_ENUM() -> int { return 112 }
fn D_TRAIT() -> int { return 113 }
fn D_IMPL() -> int { return 114 }
fn D_CONST() -> int { return 115 }
fn D_STATIC() -> int { return 116 }
fn D_ALIAS() -> int { return 117 }
fn D_TEST() -> int { return 118 }
fn D_BENCH() -> int { return 119 }
fn D_USE() -> int { return 120 }
fn D_PARAM() -> int { return 121 }    // a = name, b = type or 0 for self, c = default or 0, d = 1 for mut; xt = record M_* or 0
fn D_GENERIC() -> int { return 122 }  // a = name, b = list of bounds (types), c = type that counts when nothing else says it, or 0
fn D_FIELD() -> int { return 123 }    // a = name (0 = position), b = type, c = default or 0, d = 1 for pub; xt = record M_* or 0
fn D_VARIANT() -> int { return 124 }  // a = name, b = list of D_FIELD, c = number or 0; xt = record M_* or 0
fn D_CLAUSE() -> int { return 125 }   // a = kind CL_*, b = name or 0, c = expression or list
fn D_ATTR() -> int { return 126 }     // a = name, b = list of N_ARG
fn D_ATYPE() -> int { return 127 }    // a = name, b = type or 0, c = list of bounds: type Item = int, type Item: Show

// Record of what stands in front of a parameter, field or variant
fn M_DOC() -> int { return 0 }        // start of the documentation text, M_DOC + 1 = its end, 0 0 = none
fn M_ATTRS() -> int { return 2 }      // list of D_ATTR
fn M_GROUP() -> int { return 3 }      // on the first member only, all members sharing a written type
fn M_SIZE() -> int { return 4 }

// Record of a declaration. Not every kind uses every field. The name of a test or bench is its text.
// use: R_RESULT = path expression, R_ITEMS = list of N_NAME for use a.{b, c}, the name of the node is the new one (0 for a list)
fn R_FLAGS() -> int { return 0 }      // RF_*
fn R_ATTRS() -> int { return 1 }      // list of D_ATTR
fn R_DOC() -> int { return 2 }        // start of the documentation text, R_DOC + 1 = its end
fn R_GENS() -> int { return 4 }       // list of D_GENERIC
fn R_WHERE() -> int { return 5 }      // list of D_CLAUSE CL_WHERE
fn R_PARAMS() -> int { return 6 }     // fn, test: list of D_PARAM
fn R_RESULT() -> int { return 7 }     // fn: type or 0; const, static, alias: type
fn R_CLAUSES() -> int { return 8 }    // fn: list of D_CLAUSE; struct: invariants
fn R_BODY() -> int { return 9 }       // fn, test, bench: block or 0; const, static: value
fn R_FIELDS() -> int { return 10 }    // struct: list of D_FIELD; enum: list of D_VARIANT
fn R_ITEMS() -> int { return 11 }     // trait, impl, struct: list of declarations inside
fn R_TRAIT() -> int { return 12 }     // impl: type of the trait or 0
fn R_SELF() -> int { return 13 }      // impl: type; enum: type of the numbers or 0; trait: list of parents
fn R_NAME_AT() -> int { return 14 }   // position of the name
fn R_HEAD_TO() -> int { return 15 }   // end of the signature
fn R_SIZE() -> int { return 16 }

fn RF_PUB() -> int { return 1 }
fn RF_SELF() -> int { return 2 }      // the first parameter is self
fn RF_LEMMA() -> int { return 4 }
fn RF_PROVE() -> int { return 8 }
fn RF_NOALLOC() -> int { return 16 }
fn RF_NOTRAP() -> int { return 32 }
fn RF_TOTAL() -> int { return 64 }
fn RF_TUPLE() -> int { return 128 }   // struct S(int, int)
fn RF_LAYOUT_C() -> int { return 256 }
fn RF_EXTERN() -> int { return 512 }
fn RF_SCRIPT() -> int { return 1024 } // function made of the statements outside of functions; the last expression of its body is the value of a cell
fn RF_CELL() -> int { return 2048 }   // with RF_SCRIPT: the statements of a cell, which names in its first line what is known only while it runs

fn CL_REQUIRES() -> int { return 1 }  // c = expression
fn CL_ENSURES() -> int { return 2 }
fn CL_DECREASES() -> int { return 3 } // c = list
fn CL_USES() -> int { return 4 }      // c = list of path expressions, or calls of them: fs.read("data/"); empty for `uses none`
fn CL_INVARIANT() -> int { return 5 }
fn CL_WHERE() -> int { return 6 }     // b = 0, c = type, d = list of bounds

// ---- operators ----------------------------------------------------------------------
fn OP_ADD() -> int { return 1 }
fn OP_SUB() -> int { return 2 }
fn OP_MUL() -> int { return 3 }
fn OP_DIV() -> int { return 4 }
fn OP_REM() -> int { return 5 }
fn OP_WADD() -> int { return 6 }      // +%
fn OP_WSUB() -> int { return 7 }
fn OP_WMUL() -> int { return 8 }
fn OP_SADD() -> int { return 9 }      // +|
fn OP_SSUB() -> int { return 10 }
fn OP_SMUL() -> int { return 11 }
fn OP_AND() -> int { return 12 }      // &
fn OP_OR() -> int { return 13 }
fn OP_XOR() -> int { return 14 }
fn OP_SHL() -> int { return 15 }
fn OP_SHR() -> int { return 16 }
fn OP_EQ() -> int { return 17 }
fn OP_NE() -> int { return 18 }
fn OP_LT() -> int { return 19 }
fn OP_LE() -> int { return 20 }
fn OP_GT() -> int { return 21 }
fn OP_GE() -> int { return 22 }
fn OP_LAND() -> int { return 23 }     // &&
fn OP_LOR() -> int { return 24 }
fn OP_ELSE() -> int { return 25 }     // ??
fn OP_NEG() -> int { return 26 }
fn OP_NOT() -> int { return 27 }      // !
fn OP_INV() -> int { return 28 }      // ~

// ---- access to declarations -----------------------------------------------------------
fn dec(t: Ast, decl: int, field: int) -> int { return t.pool.d[t.a.d[decl] + field] }
fn dec_has(t: Ast, decl: int, flag: int) -> bool { return (dec(t, decl, 0) & flag) != 0 }
fn loop_rec(t: Ast, rec: int, field: int) -> int {
    if rec == 0 { return 0 }
    return t.pool.d[rec + field]
}
