// Declarations: which names exist, what they mean, what their signatures say.
//
// collect(f) enters all files that were parsed since the last call: modules, declarations, members, impls. It looks at names only.
// Everything else happens when somebody asks: sig(f, d) reads one signature, type_node(f, n, d) one written type.
// The whole library is present in each compilation, most of it is never asked for.
//
// Files: decl.r (tables, collecting, names), decl_sig.r (signatures, types, constants in types), decl_near.r (texts of types and
// signatures, nearest names, foreign names), decl_impl.r (impls compared with their traits), infer.r (unify, search of impls and methods),
// decl_need.r (what generic bodies need of their parameters).
//
// ---- for the other passes ------------------------------------------------------------------------------
//   root_add(mut f, prefix, p, name, native)       files whose name begins with prefix belong to package p; before collect
//   collect(mut f)                                after parse_file (its list in f.mods, the file in f.modfile); may be called again when files were added
//   sig(mut f, d) -> bool                         afterwards info(f, d, I_*) is filled; false = an error was reported
//   sig_all(mut f, pkg)                           signatures of all declarations of a package, impls compared with their traits, bounds of written types
//   type_node(mut f, n, d) -> ty                  a type written inside declaration d; reports everything itself, TY_ERR after an error
//   type_path(mut f, n, d) -> ty                  an expression (N_NAME, N_FIELD, N_INST) that may name a type; 0 = it does not.
//                                                 Arguments that are not written become unknowns: List(...) is List<?>
//   name_find(mut f, m, name, at) -> ref          a bare name in module m: own module, unique in the package, library, modules; 0 = unknown.
//                                                 A name that fits several things is reported, answer 0 - 1
//   mod_find(mut f, node, name, m, at) -> ref     the same inside a module (node = rnum of an RK_MODULE)
//   path_find(mut f, n, d) -> ref                 a.b.c made of modules, types, functions, variants; 0 = its first name is unknown or a value
//   name_unknown(mut f, m, name, at, to, want)    reports an unknown name with its nearest relatives; want: NW_*
//   generic_find(mut f, d, name) -> ty            generic parameter of d or of the declaration around it
//   fn_pars(mut f, d) -> list                     all generic parameters of a function in the order of xt: Self of a trait, those of the owner, its own
//   fn_type(mut f, d) -> ty                       a function as a value (K_FN; K_MUT around the types of mut parameters)
//   field_find(mut f, d, name) -> int             number of a field, -1; variant_find for enums in the same way
//   member_find(f, d, name) -> decl               function or constant inside an impl, a trait or the braces of a structure
//   attr_find(f, d, name) -> node, has_flag(f, d, DF_*), lang_no(f, d), builtin_no(f, d)
// A constant without a type whose value is a number has the flag DF_NUMBER: each use behaves like the number itself, I_RESULT (int or f64) is
// only its type when nothing else is wanted. I_RESULT 0 of a constant: the checker has to look at the value.
// A function with @builtin has no body; calls of it look like all others, builtin_no tells the operation B_*.
//
// References: RK_DECL + declaration; RK_TYPE + type (a generic type carries its own parameters as arguments, a trait is K_TRAIT);
// RK_VARIANT + variant_make(enum, number); RK_MODULE + node of the tree of modules.

// ---- items of the language, filled from @lang("name"); the order is that of lang_words -------------------------
fn LANG_OPTION() -> int { return 1 }
fn LANG_RESULT() -> int { return 2 }
fn LANG_LIST() -> int { return 3 }
fn LANG_STRING() -> int { return 4 }
fn LANG_MAP() -> int { return 5 }
fn LANG_SET() -> int { return 6 }
fn LANG_RANGE() -> int { return 7 }
fn LANG_ERROR() -> int { return 8 }
fn LANG_TENSOR() -> int { return 9 }
fn LANG_CURSOR() -> int { return 10 }     // what iter() of a Seq gives
fn LANG_FORMAT() -> int { return 11 }     // structure with the wishes after the colon in f-text
fn LANG_TASK() -> int { return 12 }
fn LANG_CHANNEL() -> int { return 13 }
fn LANG_MUTEX() -> int { return 14 }
fn LANG_ATOMIC() -> int { return 15 }
fn LANG_ONCE() -> int { return 16 }
fn LANG_TRAP() -> int { return 17 }
fn LANG_SOA() -> int { return 18 }
fn LANG_ORDERING() -> int { return 19 }   // enum Ordering { Less = -1, Equal = 0, Greater = 1 }
fn LANG_TEMPLATE() -> int { return 20 }   // an f-string whose pieces stay apart
fn LANG_VALUE() -> int { return 21 }      // one value in it
fn LANG_JSON() -> int { return 22 }
fn LANG_PACKED() -> int { return 23 }     // trait of structures that hold several numbers of a tensor
fn LANG_EQ() -> int { return 24 }         // traits
fn LANG_ORD() -> int { return 25 }
fn LANG_HASH() -> int { return 26 }
fn LANG_SHOW() -> int { return 27 }
fn LANG_DEFAULT() -> int { return 28 }
fn LANG_COPY() -> int { return 29 }
fn LANG_ADD() -> int { return 30 }
fn LANG_SUB() -> int { return 31 }
fn LANG_MUL() -> int { return 32 }
fn LANG_DIV() -> int { return 33 }
fn LANG_REM() -> int { return 34 }
fn LANG_NEG() -> int { return 35 }
fn LANG_INDEX() -> int { return 36 }
fn LANG_FROM() -> int { return 37 }
fn LANG_SEQ() -> int { return 38 }
fn LANG_ITER() -> int { return 39 }
fn LANG_NUM() -> int { return 40 }
fn LANG_INT() -> int { return 41 }
fn LANG_FLOAT() -> int { return 42 }
fn LANG_GATHER() -> int { return 43 }     // what collect() can fill; List when nothing else is wanted
fn LANG_WRITER() -> int { return 44 }
fn LANG_ORDER() -> int { return 45 }      // answers of a before b: bool, Ordering, numbers below zero
fn LANG_INDEX_MUT() -> int { return 46 }
fn LANG_RESOURCE() -> int { return 47 }   // structures with @resource("routine"); the machine answers it
fn LANG_NAMED() -> int { return 57 }     // functions with a name (decl_item.r): the trait, the structure of their parameters, the type of their result
fn LANG_ARGS() -> int { return 58 }
fn LANG_RESULT_OF() -> int { return 59 }
fn LANG_PARTIAL() -> int { return 48 }    // a value that is filled field by field
fn LANG_PRINT() -> int { return 50 }      // functions
fn LANG_PANIC() -> int { return 51 }
fn LANG_REDUCE_ADD() -> int { return 52 }
fn LANG_REDUCE_DOT() -> int { return 53 }
fn LANG_REDUCE_MIN() -> int { return 54 }
fn LANG_REDUCE_MAX() -> int { return 55 }
fn LANG_JOIN_TEXT() -> int { return 56 }  // str + str
fn LANG_SIZE() -> int { return 64 }

fn lang_words() -> str {
    return "option result list string map set range error tensor cursor format task channel mutex atomic once trap soa ordering template value json packed eq ord hash show default copy add sub mul div rem neg index from seq iter num int float gather writer order index_mut resource partial - print panic reduce_add reduce_dot reduce_min reduce_max join_text named args result_of"
}

// ---- operations of the compiler, declared in the library with @builtin("name") ---------------------------------
fn B_LOAD() -> int { return 1 }           // p.load(i)
fn B_STORE() -> int { return 2 }          // p.store(i, v)
fn B_AT() -> int { return 3 }             // p.at(i): place
fn B_ADD() -> int { return 4 }            // p.add(n)
fn B_SUB() -> int { return 5 }            // p.minus(q): elements between two addresses
fn B_PTR_OF() -> int { return 6 }         // Ptr.of(mut place)
fn B_EMPTY() -> int { return 7 }          // Ptr.empty(): address 16
fn B_CAST() -> int { return 8 }           // p.cast<U>()
fn B_ALLOC() -> int { return 9 }          // mem.alloc<T>(r, n)
fn B_GIVE() -> int { return 10 }          // mem.give(r, p, n)
fn B_COPY() -> int { return 11 }          // mem.copy(to, from, n)
fn B_MOVE() -> int { return 12 }          // mem.move(to, from, n)
fn B_FILL() -> int { return 13 }          // mem.fill(p, byte, n)
fn B_REGION_OF() -> int { return 14 }     // region_of(mut place) -> (Region, bool): home of the container that grows, and whether its old buffer may go back
fn B_OWNED() -> int { return 15 }         // mem.owned<T>()
fn B_COPY_TO() -> int { return 16 }       // mem.copy_to(x, r): deep copy
fn B_GIVE_VALUE() -> int { return 17 }    // mem.give_value(x, r): the memory it owns goes back
fn B_RUN() -> int { return 18 }           // mem.run(p, n) -> [T]: memory that lives as long as the program or belongs to nobody the compiler knows
fn B_MRUN() -> int { return 19 }          // mem.mrun(p, n) -> mut [T]
fn B_TEXT() -> int { return 20 }          // mem.text(p, n) -> str
fn B_RUN_PTR() -> int { return 21 }       // mem.ptr(xs) -> Ptr<T>
fn B_TEXT_PTR() -> int { return 22 }      // mem.text_ptr(s) -> Ptr<u8>
fn B_SIZE_OF() -> int { return 23 }
fn B_ALIGN_OF() -> int { return 24 }
fn B_LEN() -> int { return 25 }           // length of a run
fn B_TEXT_LEN() -> int { return 26 }
fn B_TAKE() -> int { return 27 }          // p.take(i): the element leaves its place, which counts as empty from then on
fn B_ZERO() -> int { return 28 }          // mem.zero<T>(): a value whose bytes are 0, to be filled part by part
fn B_TAG() -> int { return 29 }           // mem.tag(x): number of the variant
fn B_POPCOUNT() -> int { return 30 }      // integers
fn B_CLZ() -> int { return 31 }
fn B_CTZ() -> int { return 32 }
fn B_BSWAP() -> int { return 33 }
fn B_ROTR() -> int { return 34 }
fn B_MULHI() -> int { return 35 }         // upper half of the 128 bit product of two u64
fn B_WRAP() -> int { return 36 }          // T.wrap(x)
fn B_SAT() -> int { return 37 }           // T.sat(x)
fn B_BITS() -> int { return 38 }          // T.bits(x)
fn B_OWN_EQ() -> int { return 39 }        // mem.own_eq<T>(): somebody wrote an impl of Eq for T
fn B_SQRT() -> int { return 40 }          // floats
fn B_FLOOR() -> int { return 41 }
fn B_CEIL() -> int { return 42 }
fn B_TRUNC() -> int { return 43 }
fn B_ROUND() -> int { return 44 }         // halves away from zero
fn B_FABS() -> int { return 45 }
fn B_FMA() -> int { return 46 }
fn B_FMIN() -> int { return 47 }
fn B_FMAX() -> int { return 48 }
fn B_CMP() -> int { return 49 }           // order of two values of a built-in type: negative, 0, positive
fn B_HERE() -> int { return 50 }          // file:line of the expression around it
fn B_TYPE_NAME() -> int { return 51 }
fn B_STOP() -> int { return 52 }          // stop(kind, text): the task ends with this kind of failure (docs/ir.md 3)
fn B_PART() -> int { return 53 }          // mem.part(xs, a, n) -> [T]: elements a to a + n - 1 without a test; the result looks at what xs looks at
fn B_MPART() -> int { return 54 }         // mem.mpart(mut xs, a, n) -> mut [T]
fn B_TEXT_PART() -> int { return 55 }     // mem.text_part(s, a, n) -> str
fn B_TOUCH() -> int { return 56 }         // mem.touch(mut place): elements behind it have changed or are gone (written through an address, or the container got shorter)
// Lanes: v is a simd<T, N>, m a simd<bool, N>. Loads and stores are those of Ptr<simd<T, N>>, which need no alignment
fn B_V_SPLAT() -> int { return 57 }       // splat(x)
fn B_V_LANE() -> int { return 58 }        // v.lane(i)
fn B_V_WITH() -> int { return 59 }        // v.with(i, x)
fn B_V_SUM() -> int { return 60 }         // l[j] + l[j + w] for w = N / 2 … 1
fn B_V_LEAST() -> int { return 61 }       // smallest and largest lane
fn B_V_MOST() -> int { return 62 }
fn B_V_ANY() -> int { return 63 }         // m.any()
fn B_V_ALL() -> int { return 64 }
fn B_V_BITS() -> int { return 65 }        // m.bits() -> u64: bit i = lane i, at most 64 lanes
fn B_V_SELECT() -> int { return 66 }      // m.select(a, b)
fn B_V_TABLE() -> int { return 67 }       // t.table(ix): bytes of t, 0 for an index outside
fn B_V_SHUFFLE() -> int { return 68 }     // a.shuffle(b, [0, 4, 1, 5]): the indices are constants, first the lanes of a, then those of b
fn B_V_LOW() -> int { return 69 }         // the lower, the upper half of the lanes, each converted to a type twice as wide
fn B_V_HIGH() -> int { return 70 }
fn B_V_NARROW() -> int { return 71 }      // narrow_sat(a, b): lanes half as wide, saturated
fn B_V_DOT4() -> int { return 72 }        // dot4(a, b, c): a + the sums of four products of bytes each
fn B_V_MIN() -> int { return 73 }         // lane by lane
fn B_V_MAX() -> int { return 74 }
fn B_V_ABS() -> int { return 75 }
fn B_V_SQRT() -> int { return 76 }
fn B_V_FMA() -> int { return 77 }
fn B_V_ROUND() -> int { return 78 }       // v.round(k): k = 0 floor, 1 ceil, 2 trunc, 3 to the even neighbour, 4 away from zero
fn B_V_CAST() -> int { return 79 }        // v.cast<U>(): each lane converted, as many lanes
fn B_V_SAME() -> int { return 80 }        // T.bits(v): the same bits as lanes of another type
fn B_ROUND_EVEN() -> int { return 81 }    // halves to the even neighbour
fn B_CLOSE() -> int { return 82 }         // x.close(), mem.close(x): the routine of the resource runs now and never again; gives its answer
fn B_EMBED() -> int { return 83 }          // embed(name), embed_text(name): consts_embed.r
fn B_EMBED_TEXT() -> int { return 84 }
fn B_PLAIN() -> int { return 106 }         // mem.plain<T>()
fn B_COMPUTING() -> int { return 105 }     // does this code run while compiling?
fn B_RECORD() -> int { return 85 }         // runs a function and records what depends on its argument (docs/grad.md)

// Tasks and what they share (std/core/task.rush, low_res.r, low_task.r)
fn B_JOIN() -> int { return 86 }
fn B_LOCK() -> int { return 87 }
fn B_LOCK_RESET() -> int { return 88 }
fn B_LOCK_PEEK() -> int { return 89 }
fn B_LOCK_BOTH() -> int { return 90 }
fn B_A_LOAD() -> int { return 91 }
fn B_A_STORE() -> int { return 92 }
fn B_A_SWAP() -> int { return 93 }
fn B_A_ADD() -> int { return 94 }
fn B_A_SUB() -> int { return 95 }
fn B_A_MAX() -> int { return 96 }
fn B_A_MIN() -> int { return 97 }
fn B_A_CAS() -> int { return 98 }
fn B_A_PTR() -> int { return 99 }
fn B_C_AT() -> int { return 100 }          // c_at(p, cap, i): element i of a Soa as a place; every number of it stands in a column of its own (low_col.r)
fn B_C_LOAD() -> int { return 101 }        // c_load(p, cap, i)
fn B_C_STORE() -> int { return 102 }       // c_store(p, cap, i, v)
fn B_NUMBER() -> int { return 104 }         // number(x): the number of the variant of an enum without parts, as int(x) gives it
fn B_STORE_FREE() -> int { return 107 }   // p.store_free(i, v): nobody reads place i before it is written again, so the write may come early or in vain
fn B_V_NIBBLES() -> int { return 108 }    // m.nibbles() -> u64: 4 bits per lane for n <= 16
fn B_V_COUNT() -> int { return 109 }      // m.count() -> int: number of true lanes
fn B_V_LOAD2() -> int { return 110 }      // interleaved load of 2, 3, or 4 vectors (ld2..ld4)
fn B_V_LOAD3() -> int { return 111 }
fn B_V_LOAD4() -> int { return 112 }
fn B_V_STORE2() -> int { return 113 }     // interleaved store of 2, 3, or 4 vectors (st2..st4)
fn B_V_STORE3() -> int { return 114 }
fn B_V_STORE4() -> int { return 115 }
fn B_CELLS() -> int { return 116 }        // mem.cells<T>(n): the cells of the next n values of T lie side by side
fn B_RING_HINT() -> int { return 117 }
fn B_C_SIZE() -> int { return 103 }        // c_size<T>(): the bytes of one element in all columns together

fn builtin_words() -> str {
    return "load store at add minus ptr_of empty cast alloc give copy move fill region_of owned copy_to give_value run mrun text run_ptr text_ptr size_of align_of len text_len take zero tag popcount clz ctz bswap rotr mulhi wrap sat bits own_eq sqrt floor ceil trunc round fabs fma fmin fmax cmp here type_name stop part mpart text_part touch v_splat v_lane v_with v_sum v_least v_most v_any v_all v_bits v_select v_table v_shuffle v_low v_high v_narrow v_dot4 v_min v_max v_abs v_sqrt v_fma v_round v_cast v_same round_even close embed embed_text record join lock lock_reset lock_peek lock_both a_load a_store a_swap a_add a_sub a_max a_min a_cas a_ptr c_at c_load c_store c_size number computing plain store_free v_nibbles v_count v_load2 v_load3 v_load4 v_store2 v_store3 v_store4 cells ring_hint"
}

// Attributes, bits of I_FLAGS. Bits 16..27 number of the language item, bits 28..39 operation of the compiler
fn DF_INLINE() -> int { return 1 }
fn DF_COLD() -> int { return 2 }
fn DF_TRUSTED() -> int { return 4 }
fn DF_APPENDS() -> int { return 8 }
fn DF_LAYOUT_C() -> int { return 16 }
fn DF_TOOL() -> int { return 32 }
fn DF_PRELUDE() -> int { return 64 }      // library: known without the name of its module
fn DF_RESOURCE() -> int { return 128 }    // structure that exists once: never copied
fn DF_STEPS() -> int { return 256 }
fn DF_ALIAS() -> int { return 512 }       // has @alias: other names under which people look for it
fn DF_NUMBER() -> int { return 1024 }     // constant without a type whose value is a number
fn DF_SYMBOL() -> int { return 2048 }     // extern: the name for the linker is in @symbol
fn DF_GENS() -> int { return 4096 }       // generic parameters are entered
fn DF_HEAD() -> int { return 8192 }       // impl: type of Self is known
fn DF_BAD() -> int { return 16384 }       // an error in the signature was reported
fn DF_SIMD() -> int { return 1099511627776 }      // structure of equal numbers that travels in one vector register (bit 40)
fn DF_COMPTIME() -> int { return 2199023255552 }  // function that runs only while compiling
fn DF_NO_WAIT() -> int { return 4398046511104 }   // its closures may not wait for other tasks (E0703)

fn DF_VARTIME() -> int { return 8796093022208 }   // @variable_time (bit 43)

fn attr_words() -> str { return "inline cold trusted appends layout tool prelude resource steps lang builtin alias symbol reads writes keeps simd comptime no_wait twin variable_time differentiable" }
fn AT_TRUSTED() -> int { return 2 }       // number of the word
fn AT_APPENDS() -> int { return 3 }
fn AT_LAYOUT() -> int { return 4 }
fn AT_PRELUDE() -> int { return 6 }
fn AT_RESOURCE() -> int { return 7 }      // the routine that closes it is in @resource
fn AT_STEPS() -> int { return 8 }
fn AT_LANG() -> int { return 9 }
fn AT_BUILTIN() -> int { return 10 }
fn AT_ALIAS() -> int { return 11 }
fn AT_SYMBOL() -> int { return 12 }
fn AT_READS() -> int { return 13 }        // names of the parameters whose memory an extern function reads, writes, keeps
fn AT_WRITES() -> int { return 14 }
fn AT_KEEPS() -> int { return 15 }
fn AT_SIMD() -> int { return 16 }
fn AT_COMPTIME() -> int { return 17 }
fn AT_NO_WAIT() -> int { return 18 }
fn AT_TWIN() -> int { return 19 }         // @twin("KEY"): the recorded form of a kernel, for derivatives (docs/grad.md)
fn AT_VARTIME() -> int { return 20 }      // @variable_time("why"): its time depends on a secret and has to (secret.r)
fn AT_DIFF() -> int { return 21 }         // a typed layer interface, or a library structure whose tensors are parameters
fn AT_SIZE() -> int { return 32 }

// ---- keys of the table f.ix.tab ---------------------------------------------------------------------------------
fn KT_MODULE(m: int) -> int { return m * 16 + 1 }     // names of a module: declaration, or 0 - 2 - node for a module
fn KT_PACKAGE(p: int) -> int { return p * 16 + 2 }    // names of a package: declarations
fn KT_PRELUDE() -> int { return 3 }
fn KT_BUILTIN() -> int { return 4 }                   // built-in types
fn KT_CHILD(node: int) -> int { return node * 16 + 5 } // tree of modules: node below
fn KT_LAST(p: int) -> int { return p * 16 + 6 }       // tree of modules: nodes by the last part of the name
fn KT_VARIANT(p: int) -> int { return p * 16 + 7 }    // variants of the enums of a package
fn KT_MEMBER(d: int) -> int { return d * 16 + 8 }     // functions and constants inside a declaration
fn KT_METHOD(head: int) -> int { return head * 16 + 9 } // functions and constants of a type, by its outermost constructor
fn KT_TRAITFN() -> int { return 10 }                  // functions and constants of all traits
fn KT_IMPL(d: int) -> int { return d * 16 + 11 }      // impls of trait d, by the outermost constructor of the type
fn KT_FOUND(ty: int) -> int { return ty * 16 + 12 }   // remembered answers of impl_find
fn KT_FIELD(d: int) -> int { return d * 16 + 13 }     // fields of a structure, variants of an enum: their numbers
fn KT_ALIAS(head: int) -> int { return head * 16 + 14 } // the same as KT_METHOD by the names in @alias
fn KT_TRAITALIAS() -> int { return 15 }
fn KT_ANYARGS(d: int) -> int { return d * 16 + 15 }   // remembered answers of trait_of
fn KT_NEED(d: int) -> int { return d * 16 + 16 }      // records of needs of function d, below 0
fn KT_CALLS(d: int) -> int { return 0 - d * 16 - 1 }  // records of calls of function d
fn KT_INST(d: int) -> int { return 0 - d * 16 - 2 }   // instances of function d, by the list of type arguments
fn KT_TOLD() -> int { return 0 - 3 }                  // positions of messages that were given already
fn KT_ENV() -> int { return 0 - 7 }          // surroundings of expressions computed while compiling (consts_expr.r)
fn KT_CONST() -> int { return 0 - 5 }                 // values of constants that lengths of types depend on
fn KT_HEADER(t: int) -> int { return 0 - t * 16 - 4 } // impls of trait type t, by the type they are for
fn KT_INNER(m: int) -> int { return 0 - m * 16 - 8 }   // functions inside of bodies of module m, visible in that body only
fn KT_AROUND(d: int) -> int { return 0 - d * 16 - 10 } // the node of the function around such a function d
fn KT_TYPEALIAS() -> int { return 0 - 16777215 * 16 - 6 } // public types of all modules of the library, by the names in @alias
fn KT_FNALIAS(m: int) -> int { return 0 - m * 16 - 6 } // functions of module m, by the names in @alias

fn tab_slot(t: Table, a: int, b: int) -> int {
    let mask = len(t.slots) - 1
    mut p = m31(m31((a & 2147483647) * t.k1) + m31((b & 2147483647) * t.k2)) & mask
    while t.slots[p] != 0 {
        let e = t.slots[p] - 1
        if t.ka.d[e] == a && t.kb.d[e] == b { return p }
        p = (p + 1) & mask
    }
    return p
}

// The first entry with this key, -1 = none; the others follow in t.next. The value of entry e is t.val.d[e]
fn tab_first(t: Table, a: int, b: int) -> int { return t.slots[tab_slot(t, a, b)] - 1 }

fn tab_get(t: Table, a: int, b: int) -> int {
    let e = t.slots[tab_slot(t, a, b)] - 1
    if e < 0 { return 0 }
    return t.val.d[e]
}

fn tab_add(mut t: Table, a: int, b: int, v: int) -> int {
    if t.used * 2 >= len(t.slots) { tab_grow(t) }
    let p = tab_slot(t, a, b)
    let e = ints_push(t.ka, a)
    ints_push(t.kb, b)
    ints_push(t.val, v)
    ints_push(t.next, 0 - 1)
    ints_push(t.last, e)
    if t.slots[p] == 0 {
        t.slots[p] = e + 1
        t.used += 1
    } else {
        let first = t.slots[p] - 1
        t.next.d[t.last.d[first]] = e
        t.last.d[first] = e
    }
    return e
}

fn tab_grow(mut t: Table) {
    let old = t.slots
    let n = len(old) * 2
    t.slots = i64_buf(n)
    if len(t.slots) < n { no_memory() }
    for i in irange(0, len(old)) {
        if old[i] != 0 { t.slots[tab_slot(t, t.ka.d[old[i] - 1], t.kb.d[old[i] - 1])] = old[i] }
    }
}

// ---- words -------------------------------------------------------------------------------------------------------
// Appends the names of the words in s to `out`; 0 for the word -
fn words_of(mut nm: Names, s: str, mut out: Ints) {
    mut b = bytes_new(len(s) + 1)
    put_str(b, s)
    put(b, 32)
    mut from = 0
    for i in irange(0, b.n) {
        if b.d[i] == 32 {
            if i > from {
                if i == from + 1 && b.d[from] == 45 { ints_push(out, 0) } else { ints_push(out, name_of(nm, b.d, from, i - from)) }
            }
            from = i + 1
        }
    }
}

// Parts of f.ix.words
fn WD_LANG() -> int { return 0 }
fn WD_BUILTIN() -> int { return LANG_SIZE() }
fn WD_ATTR() -> int { return LANG_SIZE() + 160 }
fn WD_REST() -> int { return LANG_SIZE() + 192 }
fn WR_SELF() -> int { return WD_REST() }              // Self
fn WR_PTR() -> int { return WD_REST() + 1 }
fn WR_SIMD() -> int { return WD_REST() + 2 }
fn WR_ITER() -> int { return WD_REST() + 3 }          // iter
fn WR_EACH() -> int { return WD_REST() + 4 }          // visit, which calls a function with every element: loops are made of it
fn WR_CORE() -> int { return WD_REST() + 5 }
fn WR_C() -> int { return WD_REST() + 6 }
fn WR_OUTPUT() -> int { return WD_REST() + 7 }
fn WR_ITEM() -> int { return WD_REST() + 8 }
fn WR_FROM() -> int { return WD_REST() + 9 }
fn WR_ME() -> int { return WD_REST() + 10 }           // self
fn WR_SHAPE() -> int { return WD_REST() + 11 }        // Shape
fn WR_ITER_MUT() -> int { return WD_REST() + 12 }     // iter_mut
fn WR_MEM() -> int { return WD_REST() + 13 }          // mem; decimal, unicode and inputs behind it

fn word(f: Front, i: int) -> int { return f.ix.words.d[i] }

fn words_init(mut f: Front) {
    if f.ix.words.n > 0 { return }
    f.ix.tab.k1 = f.ty.k2
    f.ix.tab.k2 = f.ty.k3
    mut w = ints_new(256)
    words_part(f, w, lang_words(), WD_LANG() + 1, WD_BUILTIN())
    words_part(f, w, builtin_words(), WD_BUILTIN() + 1, WD_ATTR())
    words_part(f, w, attr_words(), WD_ATTR(), WD_REST())
    words_part(f, w, "Self Ptr simd iter visit core c Output Item from self Shape iter_mut mem decimal unicode inputs", WD_REST(), WD_REST() + 17)
    f.ix.words = w
    // Built-in types in the order of their numbers, then other names for them
    w = ints_new(32)
    words_of(f.nm, "never bool char i8 i16 i32 int u8 u16 u32 u64 f16 bf16 f32 f64 str Region", w)
    for i in irange(0, w.n) { tab_add(f.ix.tab, KT_BUILTIN(), w.d[i], TY_NEVER() + i) }
    tab_add(f.ix.tab, KT_BUILTIN(), name_of_str(f.nm, "i64"), TY_INT())
    ints_fill(f.lang, LANG_SIZE(), 0)
    // Roots of the tree of modules: the program and the library
    node_new(f, 0, 0 - 1, 0)
    node_new(f, name_of_str(f.nm, "std"), 0 - 1, 1)
    root_add(f, "std/", 1, "", true)
}

// Words at from.., the rest up to `to` filled with -1 (no name)
fn words_part(mut f: Front, mut w: Ints, s: str, from: int, to: int) {
    while w.n < from { ints_push(w, 0 - 1) }
    words_of(f.nm, s, w)
    for i in irange(from, w.n) { if w.d[i] == 0 { w.d[i] = 0 - 1 } }
    while w.n < to { ints_push(w, 0 - 1) }
}

// Number of the word with this name in words[from..to], -1 = it is none of them
fn word_no(f: Front, name: int, from: int, to: int) -> int {
    mut i = from
    while i < to {
        if f.ix.words.d[i] == name { return i - from }
        i += 1
    }
    return 0 - 1
}

// ---- modules -----------------------------------------------------------------------------------------------------
// Files whose name begins with `prefix` belong to package p; the rest of the name is the path of the module.
// 0 = the program, 1 = the library, from 2 on packages the program depends on: their modules stand below `name`.
// native: the user has accepted that the compiler believes this package where it cannot check (spec 5.1)
fn root_add(mut f: Front, prefix: str, p: int, name: str, native: bool) {
    words_init(f)
    ints_push(f.ix.roots, name_of_str(f.nm, prefix))
    ints_push(f.ix.roots, p)
    if p < 2 { ints_push(f.ix.roots, p) } else { ints_push(f.ix.roots, node_new(f, name_of_str(f.nm, name), 0, p)) }
    if native { ints_push(f.ix.native, p) }
}

fn node_new(mut f: Front, name: int, up: int, p: int) -> int {
    let n = ints_push(f.ix.nname, name)
    ints_push(f.ix.nup, up)
    ints_push(f.ix.nmod, 0 - 1)
    ints_push(f.ix.npkg, p)
    if up >= 0 {
        tab_add(f.ix.tab, KT_CHILD(up), name, n)
        tab_add(f.ix.tab, KT_LAST(p), name, n)
    }
    return n
}

fn node_below(mut f: Front, up: int, name: int) -> int {
    let e = tab_first(f.ix.tab, KT_CHILD(up), name)
    if e >= 0 { return f.ix.tab.val.d[e] }
    return node_new(f, name, up, f.ix.npkg.d[up])
}

// Does the text at..to begin with the text of this name?
fn text_begins(f: Front, at: int, to: int, name: int) -> bool {
    let s = f.nm.start.d[name]
    let n = f.nm.size.d[name]
    if to - at < n { return false }
    for i in irange(0, n) { if f.nm.text.d[s + i] != f.nm.text.d[at + i] { return false } }
    return true
}

// The place of module m in the tree of names: geo/mesh.rush is mesh below geo
fn module_enter(mut f: Front, m: int) {
    let name = f.src.names.d[f.modfile.d[m]]
    mut at = f.nm.start.d[name]
    mut to = at + f.nm.size.d[name]
    mut p = 0
    mut node = 0
    mut cut = 0
    mut i = 0
    while i < f.ix.roots.n {
        let r = f.ix.roots.d[i]
        if f.nm.size.d[r] > cut && text_begins(f, at, to, r) {
            cut = f.nm.size.d[r]
            p = f.ix.roots.d[i + 1]
            node = f.ix.roots.d[i + 2]
        }
        i += 3
    }
    at += cut
    // Without a root only the last part counts when the path leads out of the directory
    if cut == 0 && at < to && (f.nm.text.d[at] == 47 || f.nm.text.d[at] == 46) {
        for j in irange(at, to) { if f.nm.text.d[j] == 47 { at = j + 1 } }
    }
    // A copy, because name_of may move the text it reads
    f.ix.tmp.n = 0
    put_slice(f.ix.tmp, f.nm.text.d, at, to - at)
    mut stop = f.ix.tmp.n
    for q in irange(1, f.ix.tmp.n) { if f.ix.tmp.d[q] == 46 { stop = q } }
    if stop < f.ix.tmp.n { f.ix.tmp.n = stop }
    put(f.ix.tmp, 47)
    mut from = 0
    for k in irange(0, f.ix.tmp.n) {
        if f.ix.tmp.d[k] == 47 {
            if k > from { node = node_below(f, node, name_of(f.nm, f.ix.tmp.d, from, k - from)) }
            from = k + 1
        }
    }
    if f.ix.nmod.d[node] < 0 { f.ix.nmod.d[node] = m }
    while f.ix.mnode.n <= m { ints_push(f.ix.mnode, 0) ; ints_push(f.ix.mpkg, 0) }
    f.ix.mnode.d[m] = node
    f.ix.mpkg.d[m] = p
}

// Path of a module as text: geo.mesh
fn put_module(mut o: Bytes, f: Front, node: int) {
    if f.ix.nup.d[node] > 1 {
        put_module(o, f, f.ix.nup.d[node])
        put(o, 46)
    }
    put_name(o, f.nm, f.ix.nname.d[node])
}

fn say_module(mut f: Front, node: int) {
    mut b = bytes_new(32)
    put_module(b, f, node)
    put_slice(f.dg.text, b.d, 0, b.n)
}

fn pkg_of(f: Front, d: int) -> int { return f.ix.mpkg.d[f.de.mod.d[d]] }

// ---- collecting --------------------------------------------------------------------------------------------------
fn collect(mut f: Front) {
    words_init(f)
    let first = f.ix.mdone
    for m in irange(first, f.mods.n) { module_enter(f, m) }
    let d0 = f.de.kind.n
    let uses = f.ix.stk.n
    for m2 in irange(first, f.mods.n) { collect_list(f, f.mods.d[m2], m2, 0) }
    f.ix.mdone = f.mods.n
    for d in irange(d0, f.de.kind.n) { attrs_read(f, d) }
    // `use` lines look at names of all files
    mut u = uses
    while u < f.ix.stk.n {
        use_one(f, f.ix.stk.d[u], f.ix.stk.d[u + 1])
        u += 2
    }
    f.ix.stk.n = uses
    impls_enter(f)
}

// The declarations of a list, in module m, inside declaration own (0 = at the top)
fn collect_list(mut f: Front, list: int, m: int, own: int) {
    mut around = 0
    for i in irange(0, list_len(f.ast, list)) {
        let n = list_at(f.ast, list, i)
        let k = f.ast.k.d[n]
        // The parser puts a declaration inside of a body behind the function around it
        if around != 0 && f.ast.at.d[n] < f.ast.to.d[around] && k >= D_FN() && k <= D_BENCH() {
            collect_inner(f, list, i, n, m)
            continue
        }
        around = n
        if k >= D_FN() && k <= D_BENCH() {
            let d = decl_new(f.de, k, n, m, f.ast.b.d[n], own)
            f.ast.rf.d[n] = ref_make(RK_DECL(), d)
            if own == 0 { collect_top(f, d, k) } else { collect_member(f, d, k, own) }
            if k == D_IMPL() { ints_push(f.ix.impls, d) }
            if k == D_IMPL() || k == D_TRAIT() || k == D_STRUCT() || k == D_ENUM() { collect_inside(f, d, k, m) }
        }
        if k == D_ATYPE() && own != 0 {
            let a = decl_new(f.de, k, n, m, f.ast.a.d[n], own)
            collect_member(f, a, k, own)
        }
        if k == D_USE() && own == 0 { ints_push(f.ix.stk, m) ; ints_push(f.ix.stk, n) }
    }
}

// Declaration n, number i of the list, stands in the body of a function in front of it in the list: the innermost one that contains it
fn collect_inner(mut f: Front, list: int, i: int, n: int, m: int) {
    let k = f.ast.k.d[n]
    let d = decl_new(f.de, k, n, m, f.ast.b.d[n], 0)
    f.ast.rf.d[n] = ref_make(RK_DECL(), d)
    mut j = i - 1
    while j > 0 && f.ast.to.d[list_at(f.ast, list, j)] <= f.ast.at.d[n] { j -= 1 }
    mut around = list_at(f.ast, list, j)
    // A method: the one of the block that contains it
    let ak = f.ast.k.d[around]
    if ak == D_IMPL() || ak == D_TRAIT() || ak == D_STRUCT() || ak == D_ENUM() {
        let items = dec(f.ast, around, R_ITEMS())
        for q in irange(0, list_len(f.ast, items)) {
            let one = list_at(f.ast, items, q)
            if f.ast.at.d[one] <= f.ast.at.d[n] && f.ast.at.d[n] < f.ast.to.d[one] { around = one }
        }
    }
    let name = f.de.name.d[d]
    if name == 0 { return }
    mut e = tab_first(f.ix.tab, KT_INNER(m), name)
    while e >= 0 {
        if tab_get(f.ix.tab, KT_AROUND(f.ix.tab.val.d[e]), 0) == around { twice(f, d, f.ix.tab.val.d[e]) ; return }
        e = f.ix.tab.next.d[e]
    }
    tab_add(f.ix.tab, KT_INNER(m), name, d)
    tab_add(f.ix.tab, KT_AROUND(d), 0, around)
}

// The function `name` that a body around the place `at` contains, the innermost one; 0 = none
fn inner_find(f: Front, m: int, name: int, at: int) -> int {
    mut e = tab_first(f.ix.tab, KT_INNER(m), name)
    mut hit = 0
    mut least = 0
    while e >= 0 {
        let d = f.ix.tab.val.d[e]
        let n = tab_get(f.ix.tab, KT_AROUND(d), 0)
        let size = f.ast.to.d[n] - f.ast.at.d[n]
        if f.ast.at.d[n] <= at && at < f.ast.to.d[n] && (hit == 0 || size < least) { hit = d ; least = size }
        e = f.ix.tab.next.d[e]
    }
    return hit
}

fn collect_top(mut f: Front, d: int, k: int) {
    if k == D_TEST() { ints_push(f.ix.tests, d) ; return }
    if k == D_BENCH() { ints_push(f.ix.benches, d) ; return }
    let name = f.de.name.d[d]
    if k == D_IMPL() || name == 0 { return }
    let m = f.de.mod.d[d]
    let e = tab_first(f.ix.tab, KT_MODULE(m), name)
    if e >= 0 { twice(f, d, f.ix.tab.val.d[e]) ; return }
    tab_add(f.ix.tab, KT_MODULE(m), name, d)
    tab_add(f.ix.tab, KT_PACKAGE(f.ix.mpkg.d[m]), name, d)
}

fn collect_member(mut f: Front, d: int, k: int, own: int) {
    let name = f.de.name.d[d]
    if name == 0 { return }
    let e = tab_first(f.ix.tab, KT_MEMBER(own), name)
    if e >= 0 { twice(f, d, f.ix.tab.val.d[e]) ; return }
    tab_add(f.ix.tab, KT_MEMBER(own), name, d)
    let ok = f.de.kind.d[own]
    if ok == D_TRAIT() && k != D_ATYPE() { tab_add(f.ix.tab, KT_TRAITFN(), name, d) }
    if ok == D_STRUCT() || ok == D_ENUM() { tab_add(f.ix.tab, KT_METHOD(own * 32 + K_NOM()), name, d) }
}

fn collect_inside(mut f: Front, d: int, k: int, m: int) {
    let n = f.de.node.d[d]
    let first = f.de.kind.n
    collect_list(f, dec(f.ast, n, R_ITEMS()), m, d)
    if f.de.kind.n > first {
        let at = ints_push(f.de.pool, f.de.kind.n - first)
        for i in irange(first, f.de.kind.n) { ints_push(f.de.pool, i) }
        info_set(f, d, I_MEMBERS(), at)
    }
    if k == D_ENUM() {
        let vs = dec(f.ast, n, R_FIELDS())
        let p = f.ix.mpkg.d[m]
        for v in irange(0, list_len(f.ast, vs)) {
            let vn = f.ast.a.d[list_at(f.ast, vs, v)]
            if vn != 0 { tab_add(f.ix.tab, KT_VARIANT(p), vn, variant_make(d, v)) }
        }
    }
}

fn variant_make(d: int, number: int) -> int { return d * 65536 + number }
fn variant_decl(v: int) -> int { return v / 65536 }
fn variant_number(v: int) -> int { return v & 65535 }

fn decl_at(f: Front, d: int) -> int {
    let n = f.de.node.d[d]
    if f.de.kind.d[d] == D_ATYPE() { return f.ast.at.d[n] }
    let at = dec(f.ast, n, R_NAME_AT())
    if at > 0 { return at }
    return f.ast.at.d[n]
}

fn decl_to(f: Front, d: int) -> int {
    let at = decl_at(f, d)
    if at == f.ast.at.d[f.de.node.d[d]] { return at + 1 }
    return at + f.nm.size.d[f.de.name.d[d]]
}

// Declaration d has the name of declaration old
fn twice(mut f: Front, d: int, old: int) {
    let x = err(f, 204, decl_at(f, d), decl_to(f, d))
    tell_name(f, f.de.name.d[d])
    say(f, " is defined twice")
    why(f, x, decl_at(f, old))
    say(f, "the first definition; give one of them another name")
}

// ---- attributes --------------------------------------------------------------------------------------------------
fn has_flag(f: Front, d: int, flag: int) -> bool { return (info(f, d, I_FLAGS()) & flag) != 0 }
fn flag_set(mut f: Front, d: int, flag: int) { info_set(f, d, I_FLAGS(), bor(info(f, d, I_FLAGS()), flag)) }
fn flag_drop(mut f: Front, d: int, flag: int) { if has_flag(f, d, flag) { info_set(f, d, I_FLAGS(), info(f, d, I_FLAGS()) - flag) } }
fn lang_no(f: Front, d: int) -> int { return (info(f, d, I_FLAGS()) >> 16) & 4095 }
fn builtin_no(f: Front, d: int) -> int { return (info(f, d, I_FLAGS()) >> 28) & 4095 }

fn attr_find(f: Front, d: int, name: int) -> int {
    if f.de.kind.d[d] == D_ATYPE() { return 0 }
    let list = dec(f.ast, f.de.node.d[d], R_ATTRS())
    for i in irange(0, list_len(f.ast, list)) {
        let a = list_at(f.ast, list, i)
        if f.ast.a.d[a] == name { return a }
    }
    return 0
}

// The name with the text of the first argument of an attribute; an argument that is a bare name counts too: @layout(c)
fn attr_word(mut f: Front, a: int) -> int {
    let args = f.ast.b.d[a]
    if list_len(f.ast, args) == 0 { return 0 }
    let x = f.ast.a.d[list_at(f.ast, args, 0)]
    if f.ast.k.d[x] == N_STR() { return name_of(f.nm, f.src.lits.d, f.ast.a.d[x], f.ast.b.d[x]) }
    if f.ast.k.d[x] == N_NAME() { return f.ast.a.d[x] }
    return 0
}

// An attribute with one text, which means something only to code that asks for it
fn attr_mark(f: Front, a: int) -> bool {
    let args = f.ast.b.d[a]
    if list_len(f.ast, args) != 1 { return false }
    let k = f.ast.k.d[f.ast.a.d[list_at(f.ast, args, 0)]]
    return k == N_STR() || k == N_NAME()
}

fn attrs_read(mut f: Front, d: int) {
    let k = f.de.kind.d[d]
    if k == D_ATYPE() { return }
    let n = f.de.node.d[d]
    if f.ix.mpkg.d[f.de.mod.d[d]] == 1 { prelude_enter(f, d, k) }
    let list = dec(f.ast, n, R_ATTRS())
    if list == 0 { return }
    for i in irange(0, list_len(f.ast, list)) {
        let a = list_at(f.ast, list, i)
        let w = word_no(f, f.ast.a.d[a], WD_ATTR(), WD_REST())
        // @tag("kind") and @names(camel) in front of a type are for T.attr("tag") and T.attr("names")
        if w < 0 { if (k != D_STRUCT() && k != D_ENUM()) || !attr_mark(f, a) { attr_unknown(f, a) } } else { attr_apply(f, d, k, a, w) }
    }
}

fn attr_apply(mut f: Front, d: int, k: int, a: int, w: int) {
    // What the compiler believes without a check is for native packages, its own items for the library
    let core = w == AT_LANG() || w == AT_BUILTIN() || w == AT_PRELUDE()
    if core || w == AT_TRUSTED() || w == AT_APPENDS() || w == AT_RESOURCE() || (w >= AT_SYMBOL() && w <= AT_KEEPS()) || w == AT_NO_WAIT() || w == AT_TWIN() || w == AT_VARTIME() {
        let p = pkg_of(f, d)
        if p != 1 && (core || !is_native(f, p)) { native_only(f, f.ast.at.d[a], f.ast.to.d[a], core) ; return }
    }
    if w < AT_LANG() {
        if w == AT_LAYOUT() && attr_word(f, a) != word(f, WR_C()) { attr_argument(f, a, "write @layout(c)") ; return }
        flag_set(f, d, 1 << w)
        return
    }
    if w == AT_LANG() {
        let item = word_no(f, attr_word(f, a), WD_LANG(), WD_BUILTIN())
        if item <= 0 { attr_argument(f, a, "the compiler does not know this item") ; return }
        info_set(f, d, I_FLAGS(), info(f, d, I_FLAGS()) + (item << 16))
        f.lang.d[item] = d
        if item == LANG_ARGS() { f.ty.args_d = d }
        if item == LANG_RESULT_OF() { f.ty.res_d = d }
    }
    if w == AT_BUILTIN() {
        let op = word_no(f, attr_word(f, a), WD_BUILTIN(), WD_ATTR())
        if op <= 0 { attr_argument(f, a, "the compiler does not know this operation") ; return }
        info_set(f, d, I_FLAGS(), info(f, d, I_FLAGS()) + (op << 28))
    }
    if w == AT_ALIAS() {
        let own = f.de.own.d[d]
        if k != D_FN() && k != D_STRUCT() && k != D_ENUM() { attr_argument(f, a, "@alias lists other names for a function or a type") ; return }
        flag_set(f, d, DF_ALIAS())
        if own == 0 {
            aliases_enter(f, d, KT_FNALIAS(f.de.mod.d[d]))
            if k != D_FN() && pkg_of(f, d) == 1 && is_pub(f, d) { aliases_enter(f, d, KT_TYPEALIAS()) }
            return
        }
        // Those in an impl follow in impls_enter
        let ok = f.de.kind.d[own]
        if ok == D_TRAIT() { aliases_enter(f, d, KT_TRAITALIAS()) }
        if ok == D_STRUCT() || ok == D_ENUM() { aliases_enter(f, d, KT_ALIAS(own * 32 + K_NOM())) }
    }
    if w == AT_SIMD() {
        if k != D_STRUCT() { attr_argument(f, a, "@simd is for structures of 2 to 16 equal numbers") ; return }
        flag_set(f, d, DF_SIMD())
    }
    if w == AT_COMPTIME() {
        if k != D_FN() { attr_argument(f, a, "@comptime is for functions") ; return }
        flag_set(f, d, DF_COMPTIME())
    }
    if w == AT_NO_WAIT() { flag_set(f, d, DF_NO_WAIT()) }
    if w == AT_DIFF() && ((k != D_TRAIT() && k != D_STRUCT()) || list_len(f.ast, f.ast.b.d[a]) != 0) {
        attr_argument(f, a, "write @differentiable before a layer trait or structure, without arguments")
        return
    }
    if w == AT_VARTIME() {
        if k != D_FN() || !attr_mark(f, a) { attr_argument(f, a, "write the reason: @variable_time(^RFC 9106 takes places from the password^)") ; return }
        flag_set(f, d, DF_VARTIME())
    }
    if w == AT_SYMBOL() {
        if attr_word(f, a) == 0 { attr_argument(f, a, "the name of the symbol is a text: @symbol(^name^)") ; return }
        flag_set(f, d, DF_SYMBOL())
    }
}

fn is_native(f: Front, p: int) -> bool {
    for i in irange(0, f.ix.native.n) { if f.ix.native.d[i] == p { return true } }
    return false
}

fn native_only(mut f: Front, at: int, to: int, core: bool) {
    let x = err(f, 801, at, to)
    if core { say(f, "this attribute is only for the library") } else {
        say(f, "this is native code: the compiler believes it without a check, so it is possible only in the library and in packages accepted with `rush deps accept`")
    }
    if core { fix(f, x, at, to, 0) }
}

fn attr_argument(mut f: Front, a: int, s: str) {
    err(f, 207, f.ast.at.d[a], f.ast.to.d[a])
    say_quoted(f, s)
}

// Text in which ^ stands for a quotation mark
fn say_quoted(mut f: Front, s: str) { for i in irange(0, len(s)) { if s[i] == 94 { put(f.dg.text, 34) } else { put(f.dg.text, s[i]) } } }

// Public names of the modules of core and everything with @prelude are known without the name of a module. The modules that only serve
// the others (mem, decimal, unicode, inputs) keep their names to themselves
fn prelude_enter(mut f: Front, d: int, k: int) {
    if f.de.own.d[d] != 0 || f.de.name.d[d] == 0 || k == D_IMPL() || k == D_TEST() || k == D_BENCH() { return }
    let up = f.ix.nup.d[f.ix.mnode.d[f.de.mod.d[d]]]
    mut core = up > 1 && f.ix.nname.d[up] == word(f, WR_CORE())
    let own = f.ix.nname.d[f.ix.mnode.d[f.de.mod.d[d]]]
    for i in irange(0, 4) { if own == word(f, WR_MEM() + i) { core = false } }
    if (core && dec_has(f.ast, f.de.node.d[d], RF_PUB())) || attr_find(f, d, word(f, WD_ATTR() + AT_PRELUDE())) != 0 {
        tab_add(f.ix.tab, KT_PRELUDE(), f.de.name.d[d], d)
        flag_set(f, d, DF_PRELUDE())
    }
}

// ---- names -------------------------------------------------------------------------------------------------------
// The reference to a declaration
fn ref_of(mut f: Front, d: int) -> int {
    let k = f.de.kind.d[d]
    if k == D_FN() || k == D_CONST() || k == D_STATIC() { return ref_make(RK_DECL(), d) }
    if k == D_ALIAS() {
        sig(f, d)
        return ref_make(RK_TYPE(), info(f, d, I_RESULT()))
    }
    gens(f, d)
    if k == D_TRAIT() { return ref_make(RK_TYPE(), ty_make(f.ty, K_TRAIT(), d, info(f, d, I_GENS()))) }
    return ref_make(RK_TYPE(), info(f, d, I_SELF()))
}

fn is_pub(f: Front, d: int) -> bool { return dec_has(f.ast, f.de.node.d[d], RF_PUB()) }

// The root file of a program, the one with `main` or the only one, has no name as a module (spec 7.2)
fn is_root(mut f: Front, m: int) -> bool {
    let p = f.ix.mpkg.d[m]
    if p == 1 { return false }
    if tab_first(f.ix.tab, KT_MODULE(m), NM_MAIN()) >= 0 { return true }
    for i in irange(0, f.ix.mpkg.n) { if i != m && f.ix.mpkg.d[i] == p { return false } }
    return true
}

fn name_find(mut f: Front, m: int, name: int, at: int) -> int {
    let d = name_decl(f, m, name, at)
    if d > 0 { return ref_of(f, d) }
    if d < 0 { return d }
    let v = tab_first(f.ix.tab, KT_BUILTIN(), name)
    if v >= 0 { return ref_make(RK_TYPE(), f.ix.tab.val.d[v]) }
    let node = module_find(f, m, name, at)
    if node >= 0 { if f.ix.nmod.d[node] != m || !is_root(f, m) { return ref_make(RK_MODULE(), node) } }
    return variant_bare(f, m, name, at)
}

// The declaration a bare name means in module m: that of the module itself, otherwise the only one among the other modules of the package
// and the names that are known everywhere; 0 = none, -1 = several (reported)
// The constants and functions that are known without their module (spec 9, rule 11); those of the core are known anyway
fn known_const(f: Front, name: int) -> bool {
    let size = f.nm.size.d[name]
    if size > 8 { return false }
    let words = " PI TAU E KIB MIB GIB MM CM radians softmax re tool fma embed "
    let at = f.nm.start.d[name]
    mut i = 0
    while i + size + 1 < len(words) {
        if words[i] == 32 && words[i + size + 1] == 32 {
            mut same = true
            for j in irange(0, size) { if words[i + 1 + j] != f.nm.text.d[at + j] { same = false } }
            if same { return true }
        }
        i += 1
    }
    return false
}

// The name of a type of the library exists once (spec 9, rule 11): it needs no module
fn library_type(f: Front, name: int) -> int {
    mut e = tab_first(f.ix.tab, KT_PACKAGE(1), name)
    mut hit = 0
    while e >= 0 {
        let d = f.ix.tab.val.d[e]
        let k = f.de.kind.d[d]
        if (k == D_STRUCT() || k == D_ENUM() || k == D_TRAIT() || k == D_ALIAS() || ((k == D_CONST() || k == D_FN()) && known_const(f, name))) && is_pub(f, d) {
            if hit != 0 { return 0 }
            hit = d
        }
        e = f.ix.tab.next.d[e]
    }
    return hit
}

fn name_decl(mut f: Front, m: int, name: int, at: int) -> int {
    let inner = inner_find(f, m, name, at)
    if inner != 0 { return inner }
    let e = tab_first(f.ix.tab, KT_MODULE(m), name)
    if e >= 0 && f.ix.tab.val.d[e] > 0 { return f.ix.tab.val.d[e] }
    let p = f.ix.mpkg.d[m]
    let g = tab_first(f.ix.tab, KT_PACKAGE(p), name)
    let l = tab_first(f.ix.tab, KT_PRELUDE(), name)
    // Inside of the library its own modules see the names that are known everywhere first
    if l >= 0 && (g < 0 || p == 1) { return f.ix.tab.val.d[l] }
    if g >= 0 {
        if f.ix.tab.next.d[g] >= 0 || l >= 0 {
            // text.find: in front of a dot the module is meant, when there is one
            if f.src.text.d[at + f.nm.size.d[name]] == 46 { if module_find(f, m, name, at) >= 0 { return 0 } }
            let near = if p == 1 { name_beside(f, m, g) } else { 0 }
            return if near != 0 { near } else { name_many(f, name, at, g, l) }
        }
        let d = f.ix.tab.val.d[g]
        if p != 1 { ints_push(f.ix.short, at) ; ints_push(f.ix.short, d) }
        return d
    }
    if p != 1 { return library_type(f, name) }
    return 0
}

// The only one among the declarations from entry e on whose module lies in the folder of module m, 0 = none or several. The private names
// of std/core stay what they are, whatever other modules of the library are called
fn name_beside(f: Front, m: int, first: int) -> int {
    let up = f.ix.nup.d[f.ix.mnode.d[m]]
    mut e = first
    mut found = 0
    while e >= 0 {
        let d = f.ix.tab.val.d[e]
        if f.ix.nup.d[f.ix.mnode.d[f.de.mod.d[d]]] == up { if found != 0 { return 0 } ; found = d }
        e = f.ix.tab.next.d[e]
    }
    return found
}

// first = entry of the first one in the package, known = entry of the one that is known everywhere or -1
fn name_many(mut f: Front, name: int, at: int, first: int, known: int) -> int {
    let x = err(f, 203, at, at + f.nm.size.d[name])
    tell_name(f, name)
    say(f, if known >= 0 { " is a name of the library and of the package" } else { " is defined in several modules" })
    mut e = first
    mut k = 0
    while e >= 0 && k < 4 {
        let d = f.ix.tab.val.d[e]
        why(f, x, decl_at(f, d))
        say(f, "one of them")
        fix(f, x, at, at + f.nm.size.d[name], 0)
        say_path(f, d)
        e = f.ix.tab.next.d[e]
        k += 1
        if e < 0 && known >= 0 && f.ix.tab.val.d[known] != d { e = known }
    }
    return 0 - 1
}

// mesh.area: the shortest way to write declaration d from another module
fn say_path(mut f: Front, d: int) {
    let known = has_flag(f, d, DF_PRELUDE()) && pkg_of(f, d) == 1
    let node = if known { 1 } else { f.ix.mnode.d[f.de.mod.d[d]] }
    if node > 1 || known {
        say_name(f, f.ix.nname.d[node])
        say(f, ".")
    }
    say_name(f, f.de.name.d[d])
}

// The node of the tree of modules a name means in module m; -1 = none
fn module_find(mut f: Front, m: int, name: int, at: int) -> int {
    let e = tab_first(f.ix.tab, KT_MODULE(m), name)
    if e >= 0 && f.ix.tab.val.d[e] < 0 { return 0 - 2 - f.ix.tab.val.d[e] }
    // std.max is always the one of the library
    if name == f.ix.nname.d[1] { return 1 }
    let p = f.ix.mpkg.d[m]
    // The file csv.rush of a program uses csv.rows of the library: a file does not mean itself (spec 7.2)
    if p != 1 && f.ix.nname.d[f.ix.mnode.d[m]] == name {
        let own1 = tab_first(f.ix.tab, KT_CHILD(1), name)
        if own1 >= 0 { return f.ix.tab.val.d[own1] }
        let own2 = tab_first(f.ix.tab, KT_LAST(1), name)
        if own2 >= 0 { return f.ix.tab.val.d[own2] }
    }
    // A neighbour, the beginning of a full path, the last part of one; then the same in the library
    let up = f.ix.nup.d[f.ix.mnode.d[m]]
    if up >= 0 {
        let n = tab_first(f.ix.tab, KT_CHILD(up), name)
        if n >= 0 { return f.ix.tab.val.d[n] }
    }
    if p != 1 {
        let a = tab_first(f.ix.tab, KT_CHILD(root_of(f, p)), name)
        if a >= 0 { return f.ix.tab.val.d[a] }
        let q = tab_first(f.ix.tab, KT_CHILD(0), name)
        if q >= 0 { return f.ix.tab.val.d[q] }
    }
    let b = tab_first(f.ix.tab, KT_LAST(p), name)
    if b >= 0 {
        if f.ix.tab.next.d[b] >= 0 { module_many(f, name, at, b) }
        return f.ix.tab.val.d[b]
    }
    if p == 1 { return 0 - 1 }
    let c = tab_first(f.ix.tab, KT_CHILD(1), name)
    if c >= 0 { return f.ix.tab.val.d[c] }
    let s = tab_first(f.ix.tab, KT_LAST(1), name)
    if s >= 0 { return f.ix.tab.val.d[s] }
    return 0 - 1
}

// The node above all modules of package p
fn root_of(f: Front, p: int) -> int {
    mut i = 0
    while i < f.ix.roots.n {
        if f.ix.roots.d[i + 1] == p { return f.ix.roots.d[i + 2] }
        i += 3
    }
    return 0
}

fn module_many(mut f: Front, name: int, at: int, first: int) {
    if tab_first(f.ix.tab, KT_TOLD(), at) >= 0 { return }
    tab_add(f.ix.tab, KT_TOLD(), at, 1)
    let x = err(f, 203, at, at + f.nm.size.d[name])
    say(f, "several modules are called ")
    tell_name(f, name)
    mut e = first
    mut k = 0
    while e >= 0 && k < 4 {
        fix(f, x, at, at + f.nm.size.d[name], 0)
        say_module(f, f.ix.tab.val.d[e])
        e = f.ix.tab.next.d[e]
        k += 1
    }
}

// A variant without the name of its enum: the only one of its own module, otherwise the only one of the package, otherwise the only one of
// the library, where the enums that are known everywhere go first. So a new enum of the library breaks no program
fn variant_bare(mut f: Front, m: int, name: int, at: int) -> int {
    let e = tab_first(f.ix.tab, KT_VARIANT(f.ix.mpkg.d[m]), name)
    if e >= 0 { return variant_only(f, m, name, at, e) }
    let s = tab_first(f.ix.tab, KT_VARIANT(1), name)
    if s >= 0 { return variant_only(f, 0 - 1, name, at, s) }
    return 0
}

// The variant among those from entry e on: the only one of module m (-1: of an enum that is known everywhere), or the only one at all
fn variant_only(mut f: Front, m: int, name: int, at: int, e: int) -> int {
    mut own = 0
    mut count = 0
    mut i = e
    while i >= 0 {
        let v = f.ix.tab.val.d[i]
        let d = variant_decl(v)
        let mine = if m >= 0 { f.de.mod.d[d] == m } else { has_flag(f, d, DF_PRELUDE()) }
        if mine { own = v ; count += 1 }
        i = f.ix.tab.next.d[i]
    }
    if count == 1 { return ref_make(RK_VARIANT(), own) }
    mut library = m < 0
    if !library { library = f.ix.mpkg.d[m] == 1 }
    if library {
        // Enums inside of modules of the library are none of the program's, nor of its other modules
        own = 0
        count = 0
        i = e
        while i >= 0 {
            if is_pub(f, variant_decl(f.ix.tab.val.d[i])) { own = f.ix.tab.val.d[i] ; count += 1 }
            i = f.ix.tab.next.d[i]
        }
        if count == 0 { return 0 }
        if count == 1 { return ref_make(RK_VARIANT(), own) }
        // Those of the core are known everywhere and go before the others
        own = 0
        count = 0
        i = e
        while i >= 0 {
            if has_flag(f, variant_decl(f.ix.tab.val.d[i]), DF_PRELUDE()) { own = f.ix.tab.val.d[i] ; count += 1 }
            i = f.ix.tab.next.d[i]
        }
        if count == 1 { return ref_make(RK_VARIANT(), own) }
    }
    if f.ix.tab.next.d[e] < 0 { return ref_make(RK_VARIANT(), f.ix.tab.val.d[e]) }
    return variant_many(f, name, at, e)
}

fn variant_many(mut f: Front, name: int, at: int, first: int) -> int {
    let x = err(f, 203, at, at + f.nm.size.d[name])
    say(f, "several enums have a variant ")
    tell_name(f, name)
    mut e = first
    mut k = 0
    while e >= 0 && k < 4 {
        let d = variant_decl(f.ix.tab.val.d[e])
        // An inner enum of the library cannot be meant
        if pkg_of(f, d) == 1 && !is_pub(f, d) { e = f.ix.tab.next.d[e] ; continue }
        why(f, x, decl_at(f, d))
        say(f, "one of them")
        fix(f, x, at, at, 0)
        say_name(f, f.de.name.d[d])
        say(f, ".")
        e = f.ix.tab.next.d[e]
        k += 1
    }
    return 0 - 1
}

// A name inside a module or a directory of modules, looked at from module m
fn mod_find(mut f: Front, node: int, name: int, m: int, at: int) -> int {
    let mm = f.ix.nmod.d[node]
    if mm >= 0 {
        let e = tab_first(f.ix.tab, KT_MODULE(mm), name)
        if e >= 0 && f.ix.tab.val.d[e] > 0 {
            let d = f.ix.tab.val.d[e]
            if pkg_of(f, d) != f.ix.mpkg.d[m] && !is_pub(f, d) { not_pub(f, d, at) }
            return ref_of(f, d)
        }
    }
    let c = tab_first(f.ix.tab, KT_CHILD(node), name)
    if c >= 0 { return ref_make(RK_MODULE(), f.ix.tab.val.d[c]) }
    // mail.send: a public name of the package mail, whichever file it stands in
    if f.ix.nup.d[node] == 0 && f.ix.npkg.d[node] > 1 {
        let g = tab_get(f.ix.tab, KT_PACKAGE(f.ix.npkg.d[node]), name)
        if g > 0 { if is_pub(f, g) { return ref_of(f, g) } }
    }
    // core.list.List may be written list.List and core.List
    let l = tab_first(f.ix.tab, KT_PRELUDE(), name)
    if l >= 0 && is_std(f, node) { return ref_of(f, f.ix.tab.val.d[l]) }
    // path.dirname: the name other languages have for path.parent
    if mm >= 0 {
        let g2 = tab_get(f.ix.tab, KT_FNALIAS(mm), name)
        if g2 > 0 { if pkg_of(f, g2) == f.ix.mpkg.d[m] || is_pub(f, g2) { name_renamed(f, g2, at, name) ; return ref_of(f, g2) } }
    }
    return 0
}

fn not_pub(mut f: Front, d: int, at: int) {
    let name = f.de.name.d[d]
    let x = err(f, 208, at, at + f.nm.size.d[name])
    tell_name(f, name)
    say(f, " belongs to the inside of another package")
    why(f, x, decl_at(f, d))
    say(f, "it is declared here without `pub`")
    if pkg_of(f, d) != 1 {
        fix(f, x, f.ast.at.d[f.de.node.d[d]], f.ast.at.d[f.de.node.d[d]], 0)
        say(f, "pub ")
    }
}

// A path written as an expression in declaration d (or, d < 0, in module 0 - 1 - d)
fn path_find(mut f: Front, n: int, d: int) -> int {
    mut m = 0 - 1 - d
    if d >= 0 { m = f.de.mod.d[d] }
    let k = f.ast.k.d[n]
    if k == N_NAME() {
        let name = f.ast.a.d[n]
        if d > 0 {
            let g = generic_find(f, d, name)
            if g != 0 { return ref_make(RK_TYPE(), g) }
        }
        return name_find(f, m, name, f.ast.at.d[n])
    }
    if k == Y_SELF() {
        if d > 0 { return ref_make(RK_TYPE(), self_type(f, d)) }
        return 0
    }
    if k == N_INST() {
        let t = type_path(f, n, d)
        if t != 0 { return ref_make(RK_TYPE(), t) }
        return path_find(f, f.ast.a.d[n], d)
    }
    if k != N_FIELD() { return 0 }
    let obj = f.ast.a.d[n]
    let name2 = f.ast.b.d[n]
    mut r = path_find(f, obj, d)
    // The name of a function in front of a dot can only be a module of the same name
    if f.ast.k.d[obj] == N_NAME() && (r == 0 || rk(r) == RK_DECL() || rk(r) == RK_VARIANT()) {
        let node = module_find(f, m, f.ast.a.d[obj], f.ast.at.d[obj])
        if node >= 0 && (r == 0 || f.de.kind.d[rnum(r)] == D_FN()) { r = ref_make(RK_MODULE(), node) }
    }
    if r <= 0 { return r }
    if rk(r) == RK_MODULE() { return mod_find(f, rnum(r), name2, m, f.ast.to.d[n] - f.nm.size.d[name2]) }
    if rk(r) != RK_TYPE() { return 0 }
    return path_member(f, rnum(r), name2)
}

// T.name: variant, or a function or constant of the type that needs no search in traits
fn path_member(mut f: Front, ty: int, name: int) -> int {
    let k = f.ty.kind.d[ty]
    if k == K_NOM() {
        let d = f.ty.a.d[ty]
        if f.de.kind.d[d] == D_ENUM() {
            let v = variant_find(f, d, name)
            if v >= 0 { return ref_make(RK_VARIANT(), variant_make(d, v)) }
        }
    }
    if k == K_TRAIT() {
        let t = member_find(f, f.ty.a.d[ty], name)
        if t != 0 { return ref_make(RK_DECL(), t) }
    }
    return 0
}

fn member_find(f: Front, d: int, name: int) -> int { return tab_get(f.ix.tab, KT_MEMBER(d), name) }

// Generic parameter visible in d, 0 = none; a K_PAR
fn generic_find(mut f: Front, d: int, name: int) -> int {
    mut x = d
    while x > 0 {
        gens(f, x)
        let list = info(f, x, I_GENS())
        for i in irange(0, tl_len(f.ty, list)) {
            let p = tl_at(f.ty, list, i)
            if f.pa.name.d[f.ty.a.d[p]] == name { return p }
        }
        x = f.de.own.d[x]
    }
    return 0
}

// ---- use ------------------------------------------------------------------------------------------------------------
// use a.b as c, use a.b, use a.{b, c}: a name of module m gets one more thing to mean
fn use_one(mut f: Front, m: int, n: int) {
    let path = dec(f.ast, n, R_RESULT())
    let list = dec(f.ast, n, R_ITEMS())
    if path == 0 { return }
    let t = thing_path(f, path, m)
    if t == 0 { use_unknown(f, path, m) }
    if t == 0 || t == 0 - 1 { return }
    if list == 0 {
        mut name = f.ast.b.d[n]
        if name == 0 { name = last_name(f, path) }
        use_enter(f, m, name, t, f.ast.at.d[path])
        return
    }
    if t > 0 {
        err(f, 209, f.ast.at.d[path], f.ast.to.d[path])
        say(f, "a list in braces needs a module in front of it")
        return
    }
    for i in irange(0, list_len(f.ast, list)) {
        let x = list_at(f.ast, list, i)
        let one = thing_in(f, 0 - 2 - t, f.ast.a.d[x], f.ast.at.d[x])
        if one == 0 { name_unknown(f, m, f.ast.a.d[x], f.ast.at.d[x], f.ast.to.d[x], NW_VALUE()) }
        if one != 0 && one != 0 - 1 { use_enter(f, m, f.ast.a.d[x], one, f.ast.at.d[x]) }
    }
}

fn last_name(f: Front, path: int) -> int {
    if f.ast.k.d[path] == N_FIELD() { return f.ast.b.d[path] }
    if f.ast.k.d[path] == N_NAME() { return f.ast.a.d[path] }
    return 0
}

fn use_enter(mut f: Front, m: int, name: int, t: int, at: int) {
    if name == 0 { return }
    let old = tab_first(f.ix.tab, KT_MODULE(m), name)
    if old >= 0 {
        if f.ix.tab.val.d[old] == t { return }
        let x = err(f, 204, at, at + f.nm.size.d[name])
        tell_name(f, name)
        say(f, " has a meaning in this file already")
        fix(f, x, at, at, 0)
        return
    }
    tab_add(f.ix.tab, KT_MODULE(m), name, t)
}

fn use_unknown(mut f: Front, path: int, m: int) {
    mut x = path
    while f.ast.k.d[x] == N_FIELD() && thing_path(f, f.ast.a.d[x], m) == 0 { x = f.ast.a.d[x] }
    let name = last_name(f, x)
    if name != 0 { name_unknown(f, m, name, f.ast.to.d[x] - f.nm.size.d[name], f.ast.to.d[x], NW_MODULE()) }
}

// What a path of names means, without looking at any signature: a declaration, 0 - 2 - node for a module, 0 = unknown, -1 = reported
fn thing_path(mut f: Front, n: int, m: int) -> int {
    if f.ast.k.d[n] == N_NAME() {
        let name = f.ast.a.d[n]
        let node = module_find(f, m, name, f.ast.at.d[n])
        if node >= 0 { return 0 - 2 - node }
        return name_decl(f, m, name, f.ast.at.d[n])
    }
    if f.ast.k.d[n] != N_FIELD() { return 0 }
    let t = thing_path(f, f.ast.a.d[n], m)
    if t > 0 { return 0 }
    if t == 0 || t == 0 - 1 { return t }
    return thing_in(f, 0 - 2 - t, f.ast.b.d[n], f.ast.to.d[n] - f.nm.size.d[f.ast.b.d[n]])
}

fn thing_in(mut f: Front, node: int, name: int, at: int) -> int {
    let mm = f.ix.nmod.d[node]
    if mm >= 0 {
        let d = tab_get(f.ix.tab, KT_MODULE(mm), name)
        if d > 0 { return d }
    }
    let c = tab_first(f.ix.tab, KT_CHILD(node), name)
    if c >= 0 { return 0 - 2 - f.ix.tab.val.d[c] }
    if f.ix.nup.d[node] == 0 && f.ix.npkg.d[node] > 1 {
        let g = tab_get(f.ix.tab, KT_PACKAGE(f.ix.npkg.d[node]), name)
        if g > 0 { if is_pub(f, g) { return g } }
    }
    if is_std(f, node) { return tab_get(f.ix.tab, KT_PRELUDE(), name) }
    // sdf.Solid: another name for sdf.Sdf
    if mm >= 0 { let o = tab_get(f.ix.tab, KT_FNALIAS(mm), name) ; if o > 0 { name_renamed(f, o, at, name) ; return o } }
    return 0
}

// std and std.core hold the names that are known everywhere, whichever file they stand in
fn is_std(f: Front, node: int) -> bool { return node == 1 || (f.ix.nup.d[node] == 1 && f.ix.nname.d[node] == word(f, WR_CORE())) }

fn is_enum_ty(f: Front, ty: int) -> bool { return f.ty.kind.d[ty] == K_NOM() && f.de.kind.d[f.ty.a.d[ty]] == D_ENUM() }
