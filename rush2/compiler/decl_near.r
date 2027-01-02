// Texts of types and signatures, and answers to names that do not exist: the nearest real ones by spelling and kind,
// and the names other languages have for the same thing.

// ---- types as text ---------------------------------------------------------------------------------------------------
fn put_type(mut o: Bytes, f: Front, ty: int) { put_type_in(o, f, ty, 0, false) }

// Qualified names use logical module paths, never source directories.
// Keep the ordinary type spelling for diagnostics and generated source.
fn put_named_origin(mut o: Bytes, f: Front, d: int, qualified: bool) {
    if qualified {
        if pkg_of(f, d) == 1 { put_str(o, "std.") }
        let node = f.ix.mnode.d[f.de.mod.d[d]]
        if node > 1 { put_module(o, f, node) ; put(o, 46) }
    }
    put_name(o, f.nm, f.de.name.d[d])
}

// `inner` = 1 where ? or a further part follows, so that a function or a result needs parentheses
fn put_type_in(mut o: Bytes, f: Front, ty: int, inner: int, qualified: bool) {
    let t = ty_head(f.ty, ty)
    let k = f.ty.kind.d[t]
    let a = f.ty.a.d[t]
    let b = f.ty.b.d[t]
    if o.n > 4000 { put_str(o, "...") ; return }
    if k == K_FIXED() { put_fixed(o, a) ; return }
    if k == K_NOM() { put_nominal(o, f, a, b, inner, qualified) ; return }
    if k == K_ITEM() { put_str(o, "fn ") ; put_named_origin(o, f, a, qualified) ; put_type_args(o, f, b, qualified) ; return }
    if k == K_TRAIT() { put_named_origin(o, f, a, qualified) ; put_type_args(o, f, b, qualified) ; return }
    if k == K_PAR() { put_name(o, f.nm, f.pa.name.d[a]) ; return }
    if k == K_NUM() { if a < 0 { put(o, 95) } else { put_int(o, a) } ; return }
    if k == K_VAR() {
        if f.ty.vclass.d[a] == VC_INT() { put_str(o, "int") ; return }
        if f.ty.vclass.d[a] == VC_FLOAT() { put_str(o, "f64") ; return }
        put(o, 95)
        return
    }
    if k == K_RANK() || k == K_BLANK() { put_str(o, "[_; ") ; put_type_in(o, f, a, 0, qualified) ; put(o, 93) ; return }
    if k == K_ARR() && f.ty.kind.d[ty_head(f.ty, b)] == K_RANK() { put_str(o, "Shape<") ; put_type_in(o, f, f.ty.a.d[ty_head(f.ty, b)], 0, qualified) ; put(o, 62) ; return }
    if k == K_RUN() || k == K_MRUN() || k == K_ARR() {
        if k == K_MRUN() { put_str(o, "mut ") }
        put(o, 91)
        put_type_in(o, f, a, 0, qualified)
        if k == K_ARR() { put_str(o, "; ") ; put_type_in(o, f, b, 0, qualified) }
        put(o, 93)
        return
    }
    if k == K_TUPLE() { put(o, 40) ; put_types(o, f, a, qualified) ; put(o, 41) ; return }
    if k == K_DIMS() { put(o, 91) ; put_types(o, f, a, qualified) ; put(o, 93) ; return }
    if k == K_FN() || k == K_DFN() {
        if inner == 1 { put(o, 40) }
        if k == K_DFN() { put_str(o, "dyn ") }
        put_str(o, "fn(")
        put_types(o, f, a, qualified)
        put(o, 41)
        if b != TY_UNIT() { put_str(o, " -> ") ; put_type_in(o, f, b, 0, qualified) }
        if inner == 1 { put(o, 41) }
        return
    }
    if k == K_DYN() { put_str(o, "dyn ") ; put_type_in(o, f, a, 0, qualified) ; return }
    if k == K_MUT() { put_str(o, "mut ") ; put_type_in(o, f, a, inner, qualified) ; return }
    if k == K_META() { put_str(o, "type ") ; put_type_in(o, f, a, inner, qualified) ; return }
    if k == K_PTR() { put_str(o, "Ptr<") } else { put_str(o, "simd<") }
    put_type_in(o, f, a, 0, qualified)
    if k == K_SIMD() { put_str(o, ", ") ; put_type_in(o, f, b, 0, qualified) }
    put(o, 62)
}

fn put_fixed(mut o: Bytes, t: int) {
    if t == TY_ERR() { put(o, 95) ; return }
    if t == TY_UNIT() { put_str(o, "()") ; return }
    put_word_of(o, "never bool char i8 i16 i32 int u8 u16 u32 u64 f16 bf16 f32 f64 str Region", t - TY_NEVER())
}

// The n-th word of s
fn put_word_of(mut o: Bytes, s: str, n: int) {
    mut k = 0
    for i in irange(0, len(s)) {
        if s[i] == 32 { k += 1 } else { if k == n { put(o, s[i]) } }
    }
}

fn put_types(mut o: Bytes, f: Front, list: int, qualified: bool) {
    for i in irange(0, tl_len(f.ty, list)) {
        if i > 0 { put_str(o, ", ") }
        put_type_in(o, f, tl_at(f.ty, list, i), 0, qualified)
    }
}

fn put_args(mut o: Bytes, f: Front, list: int) { put_type_args(o, f, list, false) }

fn put_type_args(mut o: Bytes, f: Front, list: int, qualified: bool) {
    if list == 0 { return }
    put(o, 60)
    put_types(o, f, list, qualified)
    put(o, 62)
}

fn put_nominal(mut o: Bytes, f: Front, d: int, args: int, inner: int, qualified: bool) {
    if d == f.lang.d[LANG_OPTION()] && args != 0 {
        put_type_in(o, f, tl_at(f.ty, args, 0), 1, qualified)
        put(o, 63)
        return
    }
    if d == f.lang.d[LANG_RESULT()] && args != 0 {
        if inner == 1 { put(o, 40) }
        put_type_in(o, f, tl_at(f.ty, args, 0), 1, qualified)
        put_str(o, " !")
        // T ! means T ! Error
        let e = ty_head(f.ty, tl_at(f.ty, args, 1))
        if f.ty.kind.d[e] != K_NOM() || f.ty.a.d[e] != f.lang.d[LANG_ERROR()] { put(o, 32) ; put_type_in(o, f, e, 1, qualified) }
        if inner == 1 { put(o, 41) }
        return
    }
    put_named_origin(o, f, d, qualified)
    put_type_args(o, f, args, qualified)
}

fn say_ty(mut f: Front, ty: int) {
    mut b = bytes_new(64)
    put_type(b, f, ty)
    put_slice(f.dg.text, b.d, 0, b.n)
}

// say_ writes text of a program, tell_ puts it into a sentence, between backquotes
fn say_tick(mut f: Front) { put(f.dg.text, 96) }
fn tell_name(mut f: Front, name: int) { say_tick(f) ; say_name(f, name) ; say_tick(f) }
fn tell_ty(mut f: Front, ty: int) { say_tick(f) ; say_ty(f, ty) ; say_tick(f) }

// a `str`, an `int`, an `Image`
fn tell_a(mut f: Front, ty: int) {
    let at = f.dg.text.n
    say(f, "an ")
    tell_ty(f, ty)
    let x = f.dg.text.d[at + 4]
    let y = f.dg.text.d[at + 5]
    // i32 and f64 are spoken like vowels, u8 and User are not
    if x == 105 || x == 65 || x == 69 || x == 73 || x == 79 || (x == 102 && y >= 48 && y <= 57) { return }
    for i in irange(at + 2, f.dg.text.n) { f.dg.text.d[i - 1] = f.dg.text.d[i] }
    f.dg.text.n -= 1
}

// ---- signatures as text ------------------------------------------------------------------------------------------------
fn put_bounds(mut o: Bytes, f: Front, list: int, from: int) {
    for i in irange(from, tl_len(f.ty, list)) {
        if i > from { put_str(o, " + ") }
        put_type(o, f, tl_at(f.ty, list, i))
    }
}

fn put_generics(mut o: Bytes, f: Front, d: int) {
    let list = info(f, d, I_GENS())
    if list == 0 { return }
    put(o, 60)
    for i in irange(0, tl_len(f.ty, list)) {
        if i > 0 { put_str(o, ", ") }
        let p = f.ty.a.d[tl_at(f.ty, list, i)]
        put_name(o, f.nm, f.pa.name.d[p])
        if f.pa.bounds.d[p] != 0 { put_str(o, ": ") ; put_bounds(o, f, f.pa.bounds.d[p], 0) }
    }
    put(o, 62)
}

fn put_where(mut o: Bytes, f: Front, d: int) {
    let list = info(f, d, I_BOUNDS())
    if list == 0 { return }
    put_str(o, " where ")
    for i in irange(0, f.de.pool.d[list]) {
        if i > 0 { put_str(o, ", ") }
        put_type(o, f, f.de.pool.d[list + 1 + i * 2])
        put_str(o, ": ")
        put_type(o, f, f.de.pool.d[list + 2 + i * 2])
    }
}

fn put_source(mut o: Bytes, f: Front, n: int) { put_slice(o, f.src.text.d, f.ast.at.d[n], f.ast.to.d[n] - f.ast.at.d[n]) }

// The signature of a function; sig(f, d) comes first
fn put_fn(mut o: Bytes, f: Front, d: int) {
    put_str(o, "fn ")
    put_name(o, f.nm, f.de.name.d[d])
    put_generics(o, f, d)
    put(o, 40)
    let pars = info(f, d, I_PARAMS())
    for i in irange(0, info(f, d, I_NPAR())) {
        if i > 0 { put_str(o, ", ") }
        let p = param_node(f, d, i)
        if f.ast.d.d[p] == 1 { put_str(o, "mut ") }
        put_name(o, f.nm, f.ast.a.d[p])
        if f.ast.b.d[p] != 0 { put_str(o, ": ") ; put_type(o, f, tl_at(f.ty, pars, i)) }
        if f.ast.c.d[p] != 0 { put_str(o, " = ") ; put_source(o, f, f.ast.c.d[p]) }
    }
    put(o, 41)
    let r = info(f, d, I_RESULT())
    if r != TY_UNIT() { put_str(o, " -> ") ; put_type(o, f, r) }
    put_where(o, f, d)
}

fn put_fields(mut o: Bytes, f: Front, at: int, count: int) {
    for i in irange(0, count) {
        let r = at + i * FI_SIZE()
        if i > 0 { put_str(o, ", ") }
        if f.de.pool.d[r + FI_NAME()] != 0 { put_name(o, f.nm, f.de.pool.d[r + FI_NAME()]) ; put_str(o, ": ") }
        put_type(o, f, f.de.pool.d[r + FI_TYPE()])
        if f.de.pool.d[r + FI_DEFAULT()] != 0 { put_str(o, " = ") ; put_source(o, f, f.de.pool.d[r + FI_DEFAULT()]) }
    }
}

// One line for a declaration of any kind
fn put_decl(mut o: Bytes, f: Front, d: int) {
    let k = f.de.kind.d[d]
    let name = f.de.name.d[d]
    if k == D_FN() { put_fn(o, f, d) ; return }
    if k == D_STRUCT() {
        put_str(o, "struct ") ; put_name(o, f.nm, name) ; put_generics(o, f, d) ; put_where(o, f, d)
        put_str(o, " { ") ; put_fields(o, f, info(f, d, I_FIELDS()), info(f, d, I_NFIELDS())) ; put_str(o, " }")
        return
    }
    if k == D_ENUM() {
        put_str(o, "enum ") ; put_name(o, f.nm, name) ; put_generics(o, f, d)
        if info(f, d, I_RESULT()) != 0 { put_str(o, ": ") ; put_type(o, f, info(f, d, I_RESULT())) }
        put_str(o, " { ")
        for i in irange(0, info(f, d, I_NFIELDS())) {
            let r = variant_rec(f, d, i)
            if i > 0 { put_str(o, ", ") }
            put_name(o, f.nm, f.de.pool.d[r + VI_NAME()])
            if f.de.pool.d[r + VI_NFIELDS()] > 0 { put(o, 40) ; put_fields(o, f, f.de.pool.d[r + VI_FIELDS()], f.de.pool.d[r + VI_NFIELDS()]) ; put(o, 41) }
            put_str(o, " = ") ; put_int(o, f.de.pool.d[r + VI_NUMBER()])
        }
        put_str(o, " }")
        return
    }
    if k == D_TRAIT() {
        put_str(o, "trait ") ; put_name(o, f.nm, name) ; put_generics(o, f, d)
        let me = info(f, d, I_SELF())
        if me != 0 {
            let bs = f.pa.bounds.d[f.ty.a.d[me]]
            if tl_len(f.ty, bs) > 1 { put_str(o, ": ") ; put_bounds(o, f, bs, 1) }
        }
        return
    }
    if k == D_IMPL() {
        put_str(o, "impl") ; put_generics(o, f, d) ; put(o, 32)
        if info(f, d, I_TRAIT()) != 0 { put_type(o, f, info(f, d, I_TRAIT())) ; put_str(o, " for ") }
        put_type(o, f, info(f, d, I_SELF())) ; put_where(o, f, d)
        return
    }
    put_other(o, f, d, k, name)
}

fn put_other(mut o: Bytes, f: Front, d: int, k: int, name: int) {
    if k == D_TEST() { put_str(o, "test ") ; put(o, 34) ; put_name(o, f.nm, name) ; put(o, 34) ; return }
    if k == D_BENCH() { put_str(o, "bench ") ; put(o, 34) ; put_name(o, f.nm, name) ; put(o, 34) ; return }
    if k == D_CONST() { put_str(o, "const ") }
    if k == D_STATIC() { put_str(o, "static ") }
    if k == D_ALIAS() || k == D_ATYPE() { put_str(o, "type ") }
    put_name(o, f.nm, name)
    if k == D_ALIAS() { put_generics(o, f, d) ; put_str(o, " = ") } else { put_str(o, ": ") }
    if info(f, d, I_RESULT()) == 0 { put(o, 95) } else { put_type(o, f, info(f, d, I_RESULT())) }
}

fn say_decl(mut f: Front, d: int) {
    mut b = bytes_new(128)
    sig(f, d)
    put_decl(b, f, d)
    put_slice(f.dg.text, b.d, 0, b.n)
}

// ---- foreign names --------------------------------------------------------------------------------------------------------
// Tables are texts of pairs a=b; in b stands ~ for a blank and ^ for a quote, | between several things that could be meant. Other names of
// functions of the library stand at the functions: @alias("a", "b")
fn foreign_types() -> str {
    return "Vec=List vec=List ArrayList=List Array=List array=List list=List vector=List HashMap=Map BTreeMap=SortedMap TreeMap=SortedMap Dictionary=Map dict=Map Dict=Map map=Map unordered_map=Map OrderedDict=Map LinkedHashMap=Map IndexMap=Map Record=Map HashSet=Set BTreeSet=SortedSet TreeSet=SortedSet set=Set unordered_set=Set frozenset=Set VecDeque=Deque deque=Deque ArrayDeque=Deque Queue=Deque Stack=List BinaryHeap=MaxHeap Heap=MinHeap|MaxHeap PriorityQueue=MinHeap|MaxHeap priority_queue=MaxHeap|MinHeap isize=int usize=int size_t=int ssize_t=int ptrdiff_t=int i128=int u128=u64 uint=u64 uintptr=u64 long=int integer=int Integer=int Long=int BigInt=int bigint=int number=f64 Number=f64 double=f64 Double=f64 float=f64 float32=f32 float64=f64 Float32=f32 Float64=f64 half=f16 short=i16 byte=u8 Byte=u8 sbyte=i8 int8=i8 int16=i16 int32=i32 int64=int uint8=u8 uint16=u16 uint32=u32 uint64=u64 int8_t=i8 int16_t=i16 int32_t=i32 int64_t=int uint8_t=u8 uint16_t=u16 uint32_t=u32 uint64_t=u64 Int8=i8 Int16=i16 Int32=i32 Int64=int UInt8=u8 UInt16=u16 UInt32=u32 UInt64=u64 UInt=u64 Bool=bool boolean=bool Boolean=bool string=str Str=str StringBuilder=String Character=char Char=char rune=char void=() Void=() Unit=() Nothing=never NoReturn=never Display=Show Debug=Show ToString=Show Stringer=Show PartialEq=Eq Equatable=Eq PartialOrd=Ord Comparable=Ord Hashable=Hash Clone=Copy Iterator=Iter IntoIterator=Seq Iterable=Iter Sequence=Seq ExactSizeIterator=Seq Collection=Seq FromIterator=Gather Into=From Exception=Error Throwable=Error"
}

fn foreign_values() -> str {
    return "println=print printf=print puts=print echo=print printLn=print eprintln=eprint fprintf=eprint print_r=print len=x.len() length=x.len() sizeof=size_of abs=x.abs() sqrt=x.sqrt() pow=x.pow(n) floor=x.floor() ceil=x.ceil() round=x.round() sin=x.sin() cos=x.cos() exp=x.exp() log=x.ln() ln=x.ln() exit=proc.exit(status) input=term.read_line() range=0..n enumerate=xs.enumerate() zip=xs.zip(ys) sorted=xs.sorted() reversed=xs.rev() sum=xs.sum() any=xs.any(f) all=xs.all(f) str=f^{x}^ float=f64(x) list=xs.collect() open=fs.read_text(path) time=time.now() sleep=time.sleep(d) malloc=List<T>() free=nothing clone=nothing typeof=T.name null=None nil=None undefined=None NULL=None nullptr=None this=self True=true False=false Infinity=f64.INFINITY NaN=f64.NAN INT_MAX=int.MAX INT_MIN=int.MIN heapq=MinHeap|MaxHeap defaultdict=Map collections=Deque|Map math=x.sqrt()"
}

// What members of other languages are written as here when that is more than another name
fn foreign_methods() -> str {
    return "unwrap_or=?? unwrapOr=?? getOrElse=?? get_or_else=?? orElse=?? or_else=?? unwrap_or_else=?? unwrap_or_default=?? valueOr=?? into_iter=for~x~in~xs iter_mut=for~x~in~mut~xs containsValue=values().any(f) substring=s[a..b] substr=s[a..b] slice=xs[a..b] subList=xs[a..b] as_slice=nothing as_str=nothing as_ref=nothing as_mut=nothing to_owned=nothing padStart=f^{x:>8}^ padEnd=f^{x:<8}^ rjust=f^{x:>8}^ ljust=f^{x:<8}^ zfill=f^{x:08}^ format=f^{x}^ wrapping_add=+% wrapping_sub=-% wrapping_mul=*% saturating_add=+| saturating_sub=-| saturating_mul=*| checked_add=+ entrySet=for~(k,~v)~in~m items=for~(k,~v)~in~m iteritems=for~(k,~v)~in~m values_mut=for~(k,~v)~in~mut~m get_mut=mut~m[k] getOrDefault=get(k)~??~v get_or_insert=entry(k,~v) or_insert=entry(k,~v) setdefault=entry(k,~v) sum_by=map(f).sum() lock=with borrow=nothing borrow_mut=nothing deref=nothing await=wait join_all=wait cast=T(x) astype=T(x)"
}

// Where the replacement for `name` begins in the table, -1 = it is not there
fn foreign_at(f: Front, table: str, name: int) -> int {
    let size = f.nm.size.d[name]
    let s = f.nm.start.d[name]
    let end = len(table) - size - 1
    if size == 0 { return 0 - 1 }
    let c0 = f.nm.text.d[s]
    mut i = 0
    while i < end {
        if table[i] == c0 && table[i + size] == 61 {
            mut j = 1
            while j < size && table[i + j] == f.nm.text.d[s + j] { j += 1 }
            if j == size { return i + size + 1 }
        }
        while i < end && table[i] != 32 { i += 1 }
        i += 1
    }
    return 0 - 1
}

// The replacement as text
fn put_foreign(mut o: Bytes, table: str, at: int) {
    mut i = at
    while i < len(table) {
        if table[i] == 32 { return }
        if table[i] == 126 { put(o, 32) } else { if table[i] == 94 { put(o, 34) } else { put(o, table[i]) } }
        i += 1
    }
}

fn say_foreign(mut f: Front, table: str, at: int) {
    mut b = bytes_new(32)
    put_foreign(b, table, at)
    put_slice(f.dg.text, b.d, 0, b.n)
}

// Does the entry offer several things?
fn several_at(table: str, at: int) -> bool {
    mut i = at
    while i < len(table) {
        if table[i] == 32 { return false }
        if table[i] == 124 && i > at && table[i - 1] != 43 && table[i - 1] != 45 && table[i - 1] != 42 { return true }
        i += 1
    }
    return false
}

// Offers all names of the entry as relatives, in their order
fn near_several(mut f: Front, table: str, at: int) {
    mut b = bytes_new(32)
    put_foreign(b, table, at)
    put(b, 124)
    mut from = 0
    for i in irange(0, b.n) {
        if b.d[i] == 124 {
            let name = name_of(f.nm, b.d, from, i - from)
            let d = tab_get(f.ix.tab, KT_PRELUDE(), name)
            near_put(f, from / 100, name, max2(d, 0))
            from = i + 1
        }
    }
}

// The word at this place of a table as a name
fn foreign_name(mut f: Front, table: str, at: int) -> int {
    mut b = bytes_new(32)
    put_foreign(b, table, at)
    return name_of(f.nm, b.d, 0, b.n)
}

fn FT_INNER() -> int { return 0 - 1000 }
fn FT_BAD() -> int { return 0 - 1001 }

// A type with a foreign name: reports it with the repair and answers with the declaration that is meant, with 0 - number
// of a built-in type, with FT_INNER for Box<T> and its relatives, with FT_BAD when the library lacks it. 0 = no foreign name either
fn foreign_type(mut f: Front, path: int, m: int) -> int {
    let name = last_name(f, path)
    if name == 0 || f.nm.size.d[name] > 24 { return 0 }
    if foreign_at(f, "Box=T Rc=T Arc=T RefCell=T Cell=T Ref=T Pin=T Cow=T unique_ptr=T shared_ptr=T Weak=T", name) >= 0 { return FT_INNER() }
    let at = foreign_at(f, foreign_types(), name)
    if at < 0 { return 0 }
    if several_at(foreign_types(), at) { return 0 }
    let real = foreign_name(f, foreign_types(), at)
    mut found = 0
    if name_is(f.nm, real, "()") { found = 0 - TY_UNIT() } else {
        let e = tab_first(f.ix.tab, KT_BUILTIN(), real)
        if e >= 0 { found = 0 - f.ix.tab.val.d[e] } else {
            let mark = diags_mark(f)
            found = name_decl(f, m, real, f.ast.at.d[path])
            diags_drop(f, mark)
            if found < 0 { found = 0 }
        }
    }
    let x = err(f, 202, f.ast.at.d[path], f.ast.to.d[path])
    tell_name(f, name)
    say(f, " is called ")
    tell_name(f, real)
    say(f, " here")
    fix(f, x, f.ast.at.d[path], f.ast.to.d[path], b2i(found != 0))
    say_name(f, real)
    if found == 0 { return FT_BAD() }
    return found
}

// Box<T>, Rc<T>, …: values are values, so only T is left
fn foreign_inner(mut f: Front, n: int, d: int) -> int {
    let args = f.ast.b.d[n]
    let x = err(f, 202, f.ast.at.d[n], f.ast.to.d[n])
    say_source(f, f.ast.at.d[f.ast.a.d[n]], f.ast.to.d[f.ast.a.d[n]])
    say(f, " is not needed: a type may contain itself, and values are shared by the compiler until somebody changes them")
    if list_len(f.ast, args) != 1 { return TY_ERR() }
    let a = list_at(f.ast, args, 0)
    fix(f, x, f.ast.at.d[n], f.ast.to.d[n], 1)
    say_source(f, f.ast.at.d[a], f.ast.to.d[a])
    return type_node(f, a, d)
}

// ---- nearest names -----------------------------------------------------------------------------------------------------------
// What the unknown name should have been
fn NW_VALUE() -> int { return 0 }
fn NW_TYPE() -> int { return 1 }
fn NW_TRAIT() -> int { return 2 }
fn NW_CONST() -> int { return 3 }
fn NW_MODULE() -> int { return 4 }

// The letters of a name that count: small, without _; at most 30 into w from `at` on. Returns their number
fn letters(f: Front, name: int, mut w: Ints, at: int) -> int {
    let s = f.nm.start.d[name]
    mut k = 0
    for i in irange(0, min2(f.nm.size.d[name], 40)) {
        mut c = f.nm.text.d[s + i]
        if c >= 65 && c <= 90 { c += 32 }
        if c != 95 && k < 30 {
            w.d[at + k] = c
            k += 1
        }
    }
    return k
}

// Changes (insert, delete, replace, swap of neighbours) between the letters w[0..n] and w[32..32 + m]; more than `most` counts as 99
fn changes(mut w: Ints, n: int, m: int, most: int) -> int {
    if n - m > most || m - n > most { return 99 }
    // rows of 32 numbers at 64 (two back), 96 (last), 128 (present)
    for j in irange(0, m + 1) { w.d[96 + j] = j }
    for i in irange(1, n + 1) {
        w.d[128] = i
        mut best = i
        for k in irange(1, m + 1) {
            let same = w.d[i - 1] == w.d[31 + k]
            mut v = w.d[95 + k] + b2i(!same)
            v = min2(v, w.d[96 + k] + 1)
            v = min2(v, w.d[127 + k] + 1)
            if i > 1 && k > 1 { if w.d[i - 1] == w.d[30 + k] && w.d[i - 2] == w.d[31 + k] { v = min2(v, w.d[62 + k] + 1) } }
            w.d[128 + k] = v
            best = min2(best, v)
        }
        if best > most { return 99 }
        for q in irange(0, m + 1) {
            w.d[64 + q] = w.d[96 + q]
            w.d[96 + q] = w.d[128 + q]
        }
    }
    return w.d[96 + m]
}

// Offers `name` as a relative of `wanted`; the best four stay in f.ix.near as (score, name, declaration).
// The checker offers its variables before it calls name_unknown. extra: what makes it less likely
fn near_try(mut f: Front, wanted: int, name: int, d: int, extra: int) {
    if f.ix.nears > 60 || name == wanted || name == 0 { return }
    if f.ix.row.n == 0 { ints_fill(f.ix.row, 192, 0) }
    let n = letters(f, wanted, f.ix.row, 0)
    let m = letters(f, name, f.ix.row, 32)
    if n == 0 || m == 0 { return }
    // One letter of three may differ
    let most = min2(n / 3, 3)
    let c = changes(f.ix.row, n, m, most)
    mut score = c * 4 + extra
    if c == 99 {
        // The beginning of a longer name, or the other way round
        let k = min2(n, m)
        if k < 3 || k * 3 < max2(n, m) { return }
        for i in irange(0, k) { if f.ix.row.d[i] != f.ix.row.d[32 + i] { return } }
        score = 8 + (max2(n, m) - k) / 2 + extra
    }
    // Prefer pop_front over pow for pop, but keep sum ahead of sum_exact
    // when the user has just typed one extra letter after sum.
    if n < 5 && c > 0 && c != 99 {
        mut trailing = m >= 3 && n == m + 1
        for i in irange(0, m) { if f.ix.row.d[i] != f.ix.row.d[32 + i] { trailing = false } }
        if !trailing { score += 18 }
    }
    if n < 3 && c > 0 && c != 99 { if f.ix.row.d[0] != f.ix.row.d[32] { return } }
    near_put(f, score, name, d)
}

fn near_put(mut f: Front, score: int, name: int, d: int) {
    mut i = 0
    while i < f.ix.near.n {
        if f.ix.near.d[i + 1] == name && f.ix.near.d[i + 2] == d { return }
        i += 3
    }
    if f.ix.near.n == 12 {
        if f.ix.near.d[9] <= score { return }
        f.ix.near.n = 9
    }
    i = f.ix.near.n
    ints_push(f.ix.near, score)
    ints_push(f.ix.near, name)
    ints_push(f.ix.near, d)
    while i > 0 && f.ix.near.d[i - 3] > score {
        for k in irange(0, 3) {
            f.ix.near.d[i + k] = f.ix.near.d[i - 3 + k]
        }
        i -= 3
        f.ix.near.d[i] = score
        f.ix.near.d[i + 1] = name
        f.ix.near.d[i + 2] = d
    }
}

// Is a declaration of this kind what is wanted?
fn near_kind(k: int, want: int) -> bool {
    if want == NW_TYPE() { return k == D_STRUCT() || k == D_ENUM() || k == D_ALIAS() }
    if want == NW_TRAIT() { return k == D_TRAIT() }
    if want == NW_CONST() { return k == D_CONST() }
    if want == NW_MODULE() { return false }
    return k == D_FN() || k == D_CONST() || k == D_STATIC() || k == D_STRUCT() || k == D_ENUM() || k == D_ALIAS()
}

// Relatives of a name among everything that can be seen from module m
// Has the module at this node something for programs? incell belongs to the text around a cell
fn module_open(f: Front, node: int) -> bool {
    let m = f.ix.nmod.d[node]
    if m < 0 { return true }
    if name_is(f.nm, f.ix.nname.d[node], "incell") { return false }
    for d in irange(1, f.de.kind.n) { if f.de.mod.d[d] == m { if is_pub(f, d) { return true } } }
    return false
}

// dot: a dot follows, so the name may be that of a module
fn near_decls(mut f: Front, m: int, name: int, want: int, dot: bool) {
    let p = f.ix.mpkg.d[m]
    let long = f.nm.size.d[name] > 4
    let c0 = f.nm.text.d[f.nm.start.d[name]]
    let capital = c0 >= 65 && c0 <= 90
    for d in irange(1, f.de.kind.n) {
        let k = f.de.kind.d[d]
        if f.de.own.d[d] == 0 && near_kind(k, want) {
            let q = pkg_of(f, d)
            if q == p { near_try(f, name, f.de.name.d[d], d, 0) } else {
                // hold, ode: a short name that differs is no hint at a function of a module that the program does not name
                if is_pub(f, d) && (has_flag(f, d, DF_PRELUDE()) || (long && !name_is(f.nm, f.ix.nname.d[f.ix.mnode.d[f.de.mod.d[d]]], "incell"))) { near_try(f, name, f.de.name.d[d], d, 1 + b2i(!has_flag(f, d, DF_PRELUDE())) * 2) }
            }
        }
        if k == D_ENUM() && want == NW_VALUE() && capital && (pkg_of(f, d) == p || has_flag(f, d, DF_PRELUDE())) {
            let vs = dec(f.ast, f.de.node.d[d], R_FIELDS())
            for v in irange(0, list_len(f.ast, vs)) { near_try(f, name, f.ast.a.d[list_at(f.ast, vs, v)], 0, 1) }
        }
    }
    if want == NW_TYPE() {
        for t in irange(TY_NEVER(), TY_LAST_FIXED()) {
            f.ix.tmp.n = 0
            put_fixed(f.ix.tmp, t)
            near_try(f, name, name_of(f.nm, f.ix.tmp.d, 0, f.ix.tmp.n), 0, 1)
        }
    }
    if want == NW_MODULE() || (want == NW_VALUE() && dot) {
        for node in irange(2, f.ix.nname.n) {
            if f.ix.npkg.d[node] == p { near_try(f, name, f.ix.nname.d[node], 0, 2) }
            if f.ix.npkg.d[node] == 1 && p != 1 { if module_open(f, node) { near_try(f, name, f.ix.nname.d[node], 0, 2) } }
        }
    }
}

// Appends what is in f.ix.near to message x: the relatives as reasons and repairs for the text at..to
// toLowerCase and to_lowercase: the text at at..to and the name have the same letters
fn is_capitals(f: Front, at: int, to: int) -> bool {
    if to - at < 2 { return false }
    for i in irange(at, to) { if f.src.text.d[i] >= 97 && f.src.text.d[i] <= 122 { return false } }
    return true
}

fn same_letters_only(f: Front, at: int, to: int, name: int) -> bool {
    mut i = at
    mut j = f.nm.start.d[name]
    let end = j + f.nm.size.d[name]
    while true {
        while i < to && f.src.text.d[i] == 95 { i += 1 }
        while j < end && f.nm.text.d[j] == 95 { j += 1 }
        if i >= to || j >= end { return i >= to && j >= end }
        mut a = f.src.text.d[i]
        mut b = f.nm.text.d[j]
        if a >= 65 && a <= 90 { a += 32 }
        if b >= 65 && b <= 90 { b += 32 }
        if a != b { return false }
        i += 1
        j += 1
    }
    return false
}

fn near_say(mut f: Front, x: int, at: int, to: int) {
    mut i = 0
    mut best = 0
    if f.ix.near.n > 0 { best = f.ix.near.d[0] }
    while i < f.ix.near.n && i < 9 {
        let name = f.ix.near.d[i + 1]
        let d = f.ix.near.d[i + 2]
        // Two functions of one name are one repair
        mut again = false
        for q in irange(0, i / 3) { if f.ix.near.d[q * 3 + 1] == name { again = true } }
        if f.ix.near.d[i] <= best + 6 {
            if d > 0 {
                why(f, x, decl_at(f, d))
                say(f, "near: ")
                say_decl(f, d)
            }
            // Only the way of writing differs, or the name of its module is missing, and nothing else is as near: this must be meant
            // (two functions of one name are one thing; two types are not)
            mut one = f.ix.near.n == 3
            if f.ix.near.n == 6 && d > 0 { one = f.ix.near.d[4] == name && f.de.kind.d[d] == D_FN() }
            let sure = (f.ix.near.d[i] < 4 && one) || (i == 0 && same_letters_only(f, at, to, name))
            if again { i += 3 ; continue }
            // MAX is a constant and max a function: one is not a way of writing the other
            let other = d > 0 && is_capitals(f, at, to) && f.de.kind.d[d] == D_FN()
            fix(f, x, at, to, b2i(sure && !other))
            if d > 0 { if f.de.own.d[d] == 0 && !has_flag(f, d, DF_PRELUDE()) && f.ix.mpkg.d[f.de.mod.d[d]] == 1 { say_path(f, d) } else { say_name(f, f.de.name.d[d]) } } else { say_name(f, name) }
        }
        i += 3
    }
    f.ix.near.n = 0
}

fn name_unknown(mut f: Front, m: int, name: int, at: int, to: int, want: int) {
    f.ix.nears += 1
    let ft = foreign_at(f, foreign_types(), name)
    if ft >= 0 { near_several(f, foreign_types(), ft) } else { if f.ix.nears <= 60 { near_decls(f, m, name, want, f.src.text.d[to] == 46) } }
    mut code = 201
    if want == NW_TYPE() || want == NW_TRAIT() { code = 202 }
    if want == NW_MODULE() { code = 209 }
    let x = err(f, code, at, to)
    if want == NW_TYPE() { say(f, "there is no type ") }
    if want == NW_TRAIT() { say(f, "there is no trait ") }
    if want == NW_CONST() { say(f, "there is no constant ") }
    if want == NW_MODULE() { say(f, "there is no module ") }
    if name == 0 { say_source(f, at, to) } else { tell_name(f, name) }
    if want == NW_VALUE() { say(f, " is not known here") }
    if want == NW_VALUE() && name != 0 {
        let t = foreign_at(f, foreign_values(), name)
        if t >= 0 {
            why(f, x, at)
            say(f, "in this language: ")
            say_foreign(f, foreign_values(), t)
        }
    }
    near_say(f, x, at, to)
}

// Function d of a module was called by a name from its @alias; the caller goes on with d
fn name_renamed(mut f: Front, d: int, at: int, name: int) {
    if tab_first(f.ix.tab, KT_TOLD(), at) >= 0 { return }
    tab_add(f.ix.tab, KT_TOLD(), at, 1)
    let to = at + f.nm.size.d[name]
    let x = err(f, 205, at, to)
    tell_name(f, name)
    say(f, " is called ")
    tell_name(f, f.de.name.d[d])
    say(f, " here")
    why(f, x, decl_at(f, d))
    say_decl(f, d)
    fix(f, x, at, to, 1)
    say_name(f, f.de.name.d[d])
}

// Has the part, parameter or variant that x declares this other name in an @alias?
fn node_alias(mut f: Front, x: int, name: int) -> bool {
    if x == 0 || f.ast.xt.d[x] == 0 { return false }
    let list = f.ast.pool.d[f.ast.xt.d[x] + M_ATTRS()]
    for i in irange(0, list_len(f.ast, list)) {
        let a = list_at(f.ast, list, i)
        if f.ast.a.d[a] == word(f, WD_ATTR() + AT_ALIAS()) {
            for j in irange(0, list_len(f.ast, f.ast.b.d[a])) {
                let s = f.ast.a.d[list_at(f.ast, f.ast.b.d[a], j)]
                if f.ast.k.d[s] == N_STR() { if name_of(f.nm, f.src.lits.d, f.ast.a.d[s], f.ast.b.d[s]) == name { return true } }
            }
        }
    }
    return false
}

// The part among the nf records from `first` on that people also call `name`: reported with its real name; -1 = there is none
fn part_renamed(mut f: Front, first: int, nf: int, name: int, at: int) -> int {
    for i in irange(0, nf) {
        let r = first + i * FI_SIZE()
        if node_alias(f, f.de.pool.d[r + FI_NODE()], name) { told_renamed(f, f.de.pool.d[r + FI_NAME()], f.de.pool.d[r + FI_NODE()], name, at) ; return i }
    }
    return 0 - 1
}

fn told_renamed(mut f: Front, real: int, node: int, name: int, at: int) {
    let to = at + f.nm.size.d[name]
    let x = err(f, 205, at, to)
    tell_name(f, name)
    say(f, " is called ")
    tell_name(f, real)
    say(f, " here")
    why(f, x, f.ast.at.d[node])
    say(f, "it is declared here")
    fix(f, x, at, to, 1)
    say_name(f, real)
}

// An attribute the compiler does not know
fn attr_unknown(mut f: Front, a: int) {
    let x = err(f, 207, f.ast.at.d[a], f.ast.to.d[a])
    say(f, "there is no attribute ")
    tell_name(f, f.ast.a.d[a])
    f.ix.nears += 1
    for i in irange(WD_ATTR(), WD_ATTR() + AT_SIZE()) {
        let w = f.ix.words.d[i]
        let k = i - WD_ATTR()
        if w > 0 && (k < 2 || k == AT_LAYOUT() || k == 5 || k == AT_STEPS() || k == AT_ALIAS() || k == AT_SIMD() || k == AT_COMPTIME()) { near_try(f, f.ast.a.d[a], w, 0, 0) }
    }
    if f.ix.near.n == 0 {
        fix(f, x, f.ast.at.d[a], f.ast.to.d[a], 0)
        return
    }
    let at = f.ast.at.d[a] + 1
    near_say(f, x, at, at + f.nm.size.d[f.ast.a.d[a]])
}

// ---- unknown members ----------------------------------------------------------------------------------------------------------------
// Offers all functions and fields of a type as relatives of `name`
fn near_members(mut f: Front, t: int, name: int, extra: int) {
    let h = head_of(f, t)
    let from = env_pkg(f)
    if f.ty.kind.d[t] == K_NOM() {
        let d = f.ty.a.d[t]
        sig(f, d)
        near_list(f, info(f, d, I_MEMBERS()), name, extra, from)
        if f.de.kind.d[d] == D_STRUCT() {
            for x in irange(0, info(f, d, I_NFIELDS())) { if field_seen(f, d, x, from) { near_try(f, name, f.de.pool.d[field_rec(f, d, x) + FI_NAME()], 0, extra) } }
        }
    }
    for i in irange(0, f.ix.impls.n) {
        let m = f.ix.impls.d[i]
        let hh = info(f, m, I_NPAR())
        if (hh == h || hh == HEAD_ANY()) && dec(f.ast, f.de.node.d[m], R_TRAIT()) == 0 { near_list(f, info(f, m, I_MEMBERS()), name, extra, from) }
    }
}

// The functions of a list of members that can be seen from package `from`
fn near_list(mut f: Front, list: int, name: int, extra: int, from: int) {
    for j in irange(0, pool_len(f, list)) {
        let g = pool_at(f, list, j)
        if (pkg_of(f, g) == from || is_pub(f, g) || f.de.kind.d[f.de.own.d[g]] == D_TRAIT()) && f.de.kind.d[g] != D_ATYPE() { near_try(f, name, f.de.name.d[g], g, extra) }
    }
}

// Can field i of structure d be reached from package `from`?
fn field_seen(f: Front, d: int, i: int, from: int) -> bool {
    return pkg_of(f, d) == from || f.ast.d.d[f.de.pool.d[field_rec(f, d, i) + FI_NODE()]] == 1
}

// The same for the functions of all traits the type has
fn near_traits(mut f: Front, t: int, name: int, extra: int) {
    let from = env_pkg(f)
    for d in irange(1, f.de.kind.n) {
        if f.de.kind.d[d] == D_TRAIT() {
            let mark = trail_open(f)
            let r = trait_of(f, d, t)
            trail_close(f, mark, false)
            if r != 0 && r != IMPL_LATER() {
                near_list(f, info(f, d, I_MEMBERS()), name, extra, from)
                // Seq also exposes the methods of Iter, even if a different trait
                // has a similarly spelled name (for instance sume, sum and same).
                let it = f.lang.d[LANG_ITER()]
                if d == f.lang.d[LANG_SEQ()] && it != 0 { near_list(f, info(f, it, I_MEMBERS()), name, extra, from) }
            }
        }
    }
}

// Reports that a value of type ty has no member `name` (written at..to), with what it has instead. call: 1 = it stands in front of (.
// Names in @alias are the business of the caller: he can repair the call and go on
fn member_unknown(mut f: Front, ty: int, name: int, at: int, to: int, call: int) {
    let t = ty_full(f.ty, ty)
    if t == TY_ERR() { return }
    let view = frozen(f, t)
    let table = foreign_at(f, foreign_methods(), name)
    f.ix.nears += 1
    if f.ix.nears <= 60 && table < 0 {
        near_members(f, t, name, 0)
        if view != 0 {
            near_members(f, view, name, 0)
            if f.ty.kind.d[view] == K_RUN() { near_members(f, ty_make(f.ty, K_MRUN(), f.ty.a.d[view], 0), name, 0) }
        }
        near_traits(f, t, name, 1)
        if view != 0 { near_traits(f, view, name, 1) }
        let w = f.lang.d[LANG_ITER()]
        if w != 0 && f.ix.near.n == 0 { near_list(f, info(f, w, I_MEMBERS()), name, 2, env_pkg(f)) }
    }
    let x = err(f, 206, at, to)
    tell_ty(f, t)
    if call == 1 { say(f, " has no method ") } else { say(f, " has no field ") }
    tell_name(f, name)
    if table >= 0 {
        why(f, x, at)
        say(f, "in this language: ")
        say_foreign(f, foreign_methods(), table)
    }
    exists_elsewhere(f, x, t, view, name)
    if f.ix.near.n == 0 && table < 0 { there_say(f, x, at, t, call) }
    near_say(f, x, at, to)
}

// Nothing has a name like that: what is there instead, `Vec` has `x`, `y`, `len()`. call: 1 = something in front of ( is wanted, 2 = something
// of the type itself, not of a value
fn there_say(mut f: Front, x: int, at: int, t: int, call: int) {
    if f.ty.kind.d[t] != K_NOM() { return }
    let d = f.ty.a.d[t]
    let from = env_pkg(f)
    let k = f.de.kind.d[d]
    let start = f.ix.stk.n
    // Pairs name, 1 = with parentheses
    if k == D_STRUCT() && call != 2 { for i in irange(0, info(f, d, I_NFIELDS())) { if field_seen(f, d, i, from) { there_push(f, f.de.pool.d[field_rec(f, d, i) + FI_NAME()], 0) } } }
    if k == D_ENUM() && call == 2 {
        let vs = dec(f.ast, f.de.node.d[d], R_FIELDS())
        for v in irange(0, list_len(f.ast, vs)) { there_push(f, f.ast.a.d[list_at(f.ast, vs, v)], 0) }
    }
    there_list(f, info(f, d, I_MEMBERS()), call, from)
    let h = head_of(f, t)
    for j in irange(0, f.ix.impls.n) {
        let m = f.ix.impls.d[j]
        if info(f, m, I_NPAR()) == h && pkg_of(f, m) == pkg_of(f, d) { there_list(f, info(f, m, I_MEMBERS()), call, from) }
    }
    let count = (f.ix.stk.n - start) / 2
    if count > 0 {
        why(f, x, at)
        tell_name(f, f.de.name.d[d])
        say(f, " has ")
        for q in irange(0, min2(count, 16)) {
            if q > 0 { say(f, ", ") }
            say_tick(f)
            say_name(f, f.ix.stk.d[start + 2 * q])
            if f.ix.stk.d[start + 2 * q + 1] == 1 { say(f, "()") }
            say_tick(f)
        }
        if count > 16 { say(f, " and ") ; say_int(f, count - 16) ; say(f, " more") }
    }
    f.ix.stk.n = start
}

// Is function d a method?
fn has_self(f: Front, d: int) -> bool {
    if info(f, d, I_NPAR()) == 0 { return false }
    let p = param_node(f, d, 0)
    return f.ast.b.d[p] == 0 && f.ast.k.d[p] == D_PARAM()
}

fn there_push(mut f: Front, name: int, call: int) {
    if name == 0 { return }
    ints_push(f.ix.stk, name)
    ints_push(f.ix.stk, call)
}

fn there_list(mut f: Front, list: int, call: int, from: int) {
    for j in irange(0, pool_len(f, list)) {
        let g = pool_at(f, list, j)
        if f.de.kind.d[g] == D_FN() && f.de.name.d[g] > 0 && (pkg_of(f, g) == from || is_pub(f, g)) {
            // Unused library signatures are lazy. Read the receiver from the
            // declaration so that a method is visible before its first call.
            let ps = dec(f.ast, f.de.node.d[g], R_PARAMS())
            let receiver = list_len(f.ast, ps) > 0 && is_self(f, list_at(f.ast, ps, 0))
            if receiver == (call != 2) { there_push(f, f.de.name.d[g], 1) }
        }
    }
}

// A function with this name exists for the type, but with other arguments or a bound that is not met: says for which
fn exists_elsewhere(mut f: Front, x: int, t: int, view: int, name: int) {
    for side in irange(0, 2) {
        mut s = t
        if side == 1 { s = view }
        mut e = 0 - 1
        if s != 0 { e = tab_first(f.ix.tab, KT_METHOD(head_of(f, s)), name) }
        if e >= 0 {
            let g = f.ix.tab.val.d[e]
            why(f, x, decl_at(f, g))
            say(f, "it exists for ")
            say_decl(f, f.de.own.d[g])
        }
    }
}
