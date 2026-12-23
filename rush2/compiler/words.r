// Words with a meaning only in their position, and names that the parser writes itself. They follow the hard keywords
// in the table of names, in the order of the text in words_new, so each has a fixed number.

fn NM_NOTHING() -> int { return 22 }     // None
fn NM_SELF() -> int { return 23 }        // hard keywords have the numbers kind - 19
fn NM_SELFTYPE() -> int { return 24 }
fn NM_DEFER() -> int { return 28 }       // no word of the language any more
fn NM_USES() -> int { return 29 }
fn NM_REQUIRES() -> int { return 30 }
fn NM_ENSURES() -> int { return 31 }
fn NM_INVARIANT() -> int { return 32 }
fn NM_DECREASES() -> int { return 33 }
fn NM_WHERE() -> int { return 34 }
fn NM_NOALLOC() -> int { return 35 }
fn NM_NOTRAP() -> int { return 36 }
fn NM_TOTAL() -> int { return 37 }
fn NM_OLD() -> int { return 38 }
fn NM_RESULT() -> int { return 39 }
fn NM_FORALL() -> int { return 40 }
fn NM_EXISTS() -> int { return 41 }
fn NM_ASSERT() -> int { return 42 }
fn NM_LEMMA() -> int { return 43 }
fn NM_PROVE() -> int { return 44 }
fn NM_PAR() -> int { return 45 }
fn NM_GPU() -> int { return 46 }
fn NM_SCOPE() -> int { return 47 }
fn NM_SPAWN() -> int { return 48 }
fn NM_ATTEMPT() -> int { return 49 }
fn NM_REGION() -> int { return 50 }
fn NM_TEST() -> int { return 51 }
fn NM_BENCH() -> int { return 52 }
fn NM_TYPE() -> int { return 53 }
fn NM_USE() -> int { return 54 }
fn NM_TRUSTED() -> int { return 55 }
fn NM_EXTERN() -> int { return 56 }
fn NM_DYN() -> int { return 57 }
fn NM_NEVER() -> int { return 58 }
fn NM_BY() -> int { return 59 }
fn NM_EXHAUST() -> int { return 60 }
fn NM_NONE() -> int { return 61 }
fn NM_WILD() -> int { return 62 }
fn NM_MAIN() -> int { return 63 }
fn NM_CELL() -> int { return 64 }
fn NM_TENSOR() -> int { return 65 }
fn NM_SOME() -> int { return 66 }
fn NM_OK() -> int { return 67 }
fn NM_ERR() -> int { return 68 }
fn NM_GET() -> int { return 69 }
fn NM_SET() -> int { return 70 }
fn NM_INT() -> int { return 71 }
fn NM_BOOL() -> int { return 72 }
fn NM_STR() -> int { return 73 }
fn NM_CHAR() -> int { return 74 }
fn NM_I8() -> int { return 75 }
fn NM_I16() -> int { return 76 }
fn NM_I32() -> int { return 77 }
fn NM_U8() -> int { return 78 }
fn NM_U16() -> int { return 79 }
fn NM_U32() -> int { return 80 }
fn NM_U64() -> int { return 81 }
fn NM_F16() -> int { return 82 }
fn NM_BF16() -> int { return 83 }
fn NM_F32() -> int { return 84 }
fn NM_F64() -> int { return 85 }
fn NM_SIMD() -> int { return 86 }
fn NM_SUM() -> int { return 87 }
fn NM_PRODUCT() -> int { return 88 }
fn NM_MAX() -> int { return 89 }
fn NM_MIN() -> int { return 90 }
fn NM_MEAN() -> int { return 91 }
fn NM_ANY() -> int { return 92 }
fn NM_ALL() -> int { return 93 }
fn NM_PRINT() -> int { return 94 }
fn NM_EPRINT() -> int { return 95 }
fn NM_PANIC() -> int { return 96 }
fn NM_TODO() -> int { return 97 }
fn NM_UNREACHABLE() -> int { return 98 }
fn NM_TEXT() -> int { return 99 }
fn NM_LEN() -> int { return 100 }
fn NM_PUSH() -> int { return 101 }
fn NM_POW() -> int { return 102 }
fn NM_STEP() -> int { return 103 }
fn NM_REV() -> int { return 104 }
fn NM_ENUMERATE() -> int { return 105 }
fn NM_UNWRAP() -> int { return 106 }
fn NM_EXPECT() -> int { return 107 }
fn NM_COPY() -> int { return 108 }
fn NM_LAYOUT() -> int { return 109 }
fn NM_INLINE() -> int { return 110 }
fn NM_COLLECT() -> int { return 111 }
fn NM_FILTER() -> int { return 112 }
fn NM_MAP() -> int { return 113 }
fn NM_IT() -> int { return 114 }
fn NM_WRITE() -> int { return 115 }
fn NM_STRICT() -> int { return 116 }
fn NM_ARGMIN() -> int { return 117 }
fn NM_ARGMAX() -> int { return 118 }
fn NM_COUNT() -> int { return 119 }
fn NM_LOGSUMEXP() -> int { return 120 }
fn NM_SOFTMAX() -> int { return 121 }
fn NM_SKIP() -> int { return 122 }
fn NM_TAKE() -> int { return 123 }
fn NM_LAST() -> int { return 123 }

// Interns the words of a text; blanks stand between them
fn words_add(mut nm: Names, s: str) {
    mut b = bytes_new(len(s))
    put_str(b, s)
    mut p = 0
    while p < b.n {
        mut q = p
        while q < b.n && b.d[q] != 32 { q += 1 }
        if q > p { name_of(nm, b.d, p, q - p) }
        p = q + 1
    }
}

fn words_new(mut nm: Names) {
    words_add(nm, "uses requires ensures invariant decreases where noalloc notrap total old result forall exists assert")
    words_add(nm, "lemma prove par gpu scope spawn attempt region test bench type use trusted extern dyn never by exhaust")
    words_add(nm, "none _ main cell Tensor Some Ok Err get set int bool str char i8 i16 i32 u8 u16 u32 u64 f16 bf16 f32")
    words_add(nm, "f64 simd sum product max min mean any all print eprint panic todo unreachable text len push pow step_by")
    words_add(nm, "rev enumerate unwrap expect copy layout inline collect filter map it write")
    words_add(nm, "strict argmin argmax count logsumexp softmax skip take")
    if !name_is(nm, NM_USES(), "uses") || !name_is(nm, NM_LAST(), "take") { die("words_new has to follow lexer_new directly") }
}

// The n-th word of a text, counted from 0
fn put_word(mut o: Bytes, s: str, n: int) {
    let size = len(s)
    mut p = 0
    mut left = n
    while p < size && left > 0 {
        if s[p] == 32 { left -= 1 }
        p += 1
    }
    while p < size {
        let c = s[p]
        if c == 32 { return }
        put(o, c)
        p += 1
    }
}

// Text of a token that always looks the same; nothing for names and literals
fn put_token(mut o: Bytes, nm: Names, kind: int) {
    if kind >= KW_FN() && kind <= KW_LAST() { put_name(o, nm, kind - KW_FN() + 1) ; return }
    if kind == PU_BSLASH() { put(o, 92) ; return }
    if kind == TK_FBEGIN() { put(o, 123) ; return }
    if kind == TK_FEND() { put(o, 125) ; return }
    if kind == TK_FOPEN() { put(o, 102) ; put(o, 34) ; return }
    if kind == TK_FCLOSE() { put(o, 34) ; return }
    if kind >= PU_AND() { put_word(o, "& | |> ^ ~ + +% +| ++ - -% -| -- * *% *| ** / % += -= *= /= %= &= |= ^= <<= >>= := ? +%= -%= *%= +|= -|= *|=", kind - PU_AND()) ; return }
    if kind >= PU_LPAR() { put_word(o, "( ) [ ] { } , ; : :: . .. ..= ... -> => ? ?? - @ # $ = == === != !== !  < <= > >= << >> && ||", kind - PU_LPAR()) }
}

// Text of an operator OP_*
fn put_op(mut o: Bytes, op: int) {
    put_word(o, "+ - * / % +% -% *% +| -| *| & | ^ << >> == != < <= > >= && || ?? - ! ~", op - 1)
}

// ---- words of other languages: foreign*.r ----
fn FW_VAR() -> int { return 124 }
fn FW_VAL() -> int { return 125 }
fn FW_AUTO() -> int { return 126 }
fn FW_DEF() -> int { return 127 }
fn FW_FUNC() -> int { return 128 }
fn FW_FUNCTION() -> int { return 129 }
fn FW_FUN() -> int { return 130 }
fn FW_CLASS() -> int { return 131 }
fn FW_INTERFACE() -> int { return 132 }
fn FW_PROTOCOL() -> int { return 133 }
fn FW_EXTENSION() -> int { return 134 }
fn FW_RECORD() -> int { return 135 }
fn FW_OBJECT() -> int { return 136 }
fn FW_PUBLIC() -> int { return 137 }
fn FW_PRIVATE() -> int { return 138 }
fn FW_PROTECTED() -> int { return 139 }
fn FW_INTERNAL() -> int { return 140 }
fn FW_EXPORT() -> int { return 141 }
fn FW_DEFAULT() -> int { return 142 }
fn FW_ASYNC() -> int { return 143 }
fn FW_AWAIT() -> int { return 144 }
fn FW_UNSAFE() -> int { return 145 }
fn FW_FINAL() -> int { return 146 }
fn FW_OPEN() -> int { return 147 }
fn FW_OVERRIDE() -> int { return 148 }
fn FW_VIRTUAL() -> int { return 149 }
fn FW_CONSTEXPR() -> int { return 150 }
fn FW_MUTATING() -> int { return 151 }
fn FW_ABSTRACT() -> int { return 152 }
fn FW_SEALED() -> int { return 153 }
fn FW_IMPORT() -> int { return 154 }
fn FW_FROM() -> int { return 155 }
fn FW_INCLUDE() -> int { return 156 }
fn FW_PACKAGE() -> int { return 157 }
fn FW_USING() -> int { return 158 }
fn FW_NAMESPACE() -> int { return 159 }
fn FW_CRATE() -> int { return 160 }
fn FW_SUPER() -> int { return 161 }
fn FW_STD() -> int { return 162 }
fn FW_CORE() -> int { return 163 }
fn FW_ALLOC() -> int { return 164 }
fn FW_MOD() -> int { return 165 }
fn FW_ELIF() -> int { return 166 }
fn FW_ELSIF() -> int { return 167 }
fn FW_ELSEIF() -> int { return 168 }
fn FW_UNLESS() -> int { return 169 }
fn FW_SWITCH() -> int { return 170 }
fn FW_WHEN() -> int { return 171 }
fn FW_CASE() -> int { return 172 }
fn FW_FOREACH() -> int { return 173 }
fn FW_DO() -> int { return 174 }
fn FW_TRY() -> int { return 175 }
fn FW_CATCH() -> int { return 176 }
fn FW_EXCEPT() -> int { return 177 }
fn FW_FINALLY() -> int { return 178 }
fn FW_THROW() -> int { return 179 }
fn FW_RAISE() -> int { return 180 }
fn FW_THROWS() -> int { return 181 }
fn FW_GUARD() -> int { return 182 }
fn FW_PASS() -> int { return 183 }
fn FW_GO() -> int { return 184 }
fn FW_YIELD() -> int { return 185 }
fn FW_WITH() -> int { return 186 }
fn FW_DEL() -> int { return 187 }
fn FW_DELETE() -> int { return 188 }
fn FW_NEW() -> int { return 189 }
fn FW_MOVE() -> int { return 190 }
fn FW_REF() -> int { return 191 }
fn FW_LAMBDA() -> int { return 192 }
fn FW_AND() -> int { return 193 }
fn FW_OR() -> int { return 194 }
fn FW_NOT() -> int { return 195 }
fn FW_NULL() -> int { return 196 }
fn FW_NIL() -> int { return 197 }
fn FW_UNDEFINED() -> int { return 198 }
fn FW_NULLPTR() -> int { return 199 }
fn FW_THIS() -> int { return 200 }
fn FW_OF() -> int { return 201 }
fn FW_UNTIL() -> int { return 202 }
fn FW_DOWNTO() -> int { return 203 }
fn FW_IMPLIES() -> int { return 204 }
fn FW_PRINTLN() -> int { return 205 }
fn FW_EPRINTLN() -> int { return 206 }
fn FW_PRINTF() -> int { return 207 }
fn FW_FORMAT() -> int { return 208 }
fn FW_WRITELN() -> int { return 209 }
fn FW_VEC() -> int { return 210 }
fn FW_ASSERT_EQ() -> int { return 211 }
fn FW_ASSERT_NE() -> int { return 212 }
fn FW_DEBUG_ASSERT() -> int { return 213 }
fn FW_DEBUG_ASSERT_EQ() -> int { return 214 }
fn FW_DEBUG_ASSERT_NE() -> int { return 215 }
fn FW_UNIMPLEMENTED() -> int { return 216 }
fn FW_DBG() -> int { return 217 }
fn FW_MATCHES() -> int { return 218 }
fn FW_CONSOLE() -> int { return 219 }
fn FW_LOG() -> int { return 220 }
fn FW_FMT() -> int { return 221 }
fn FW_GO_PRINTLN() -> int { return 222 }
fn FW_GO_PRINTF() -> int { return 223 }
fn FW_SPRINTF() -> int { return 224 }
fn FW_SYSTEM() -> int { return 225 }
fn FW_OUT() -> int { return 226 }
fn FW_BIG_CONSOLE() -> int { return 227 }
fn FW_WRITELINE() -> int { return 228 }
fn FW_HASHMAP() -> int { return 229 }
fn FW_BTREEMAP() -> int { return 230 }
fn FW_BIG_MAP() -> int { return 231 }
fn FW_BIG_LIST() -> int { return 232 }
fn FW_DICT() -> int { return 233 }
fn FW_STATIC_CAST() -> int { return 234 }
fn FW_BIG_DEFAULT() -> int { return 235 }
fn FW_OPTION() -> int { return 236 }
fn FW_OPTIONAL() -> int { return 237 }
fn FW_BIG_RESULT() -> int { return 238 }
fn FW_BOX() -> int { return 239 }
fn FW_BIG_RC() -> int { return 240 }
fn FW_ARC() -> int { return 241 }
fn FW_FN() -> int { return 242 }
fn FW_FNMUT() -> int { return 243 }
fn FW_FNONCE() -> int { return 244 }
fn FW_CALLABLE() -> int { return 245 }
fn FW_VOID() -> int { return 246 }
fn FW_UNSIGNED() -> int { return 247 }
fn FW_SIGNED() -> int { return 248 }
fn FW_LONG() -> int { return 249 }
fn FW_SHORT() -> int { return 250 }
fn FW_I64() -> int { return 251 }
fn FW_I128() -> int { return 252 }
fn FW_U128() -> int { return 253 }
fn FW_USIZE() -> int { return 254 }
fn FW_ISIZE() -> int { return 255 }
fn FW_FLOAT() -> int { return 256 }
fn FW_DOUBLE() -> int { return 257 }
fn FW_STRING() -> int { return 258 }
fn FW_BIG_STRING() -> int { return 259 }
fn FW_SECONDS() -> int { return 260 }
fn FW_SECOND() -> int { return 261 }
fn FW_MINUTES() -> int { return 262 }
fn FW_MINUTE() -> int { return 263 }
fn FW_HOURS() -> int { return 264 }
fn FW_HOUR() -> int { return 265 }
fn FW_MILLIS() -> int { return 266 }
fn FW_MILLISECONDS() -> int { return 267 }
fn FW_MICROS() -> int { return 268 }
fn FW_NANOS() -> int { return 269 }
fn FW_S() -> int { return 270 }
fn FW_MS() -> int { return 271 }
fn FW_US() -> int { return 272 }
fn FW_NS() -> int { return 273 }
fn FW_H() -> int { return 274 }
fn FW_BIG_L() -> int { return 275 }
fn FW_BIG_UL() -> int { return 276 }
fn FW_SMALL_U() -> int { return 277 }
fn FW_SMALL_L() -> int { return 278 }
fn FW_N() -> int { return 279 }
fn FW_F() -> int { return 280 }
fn FW_D() -> int { return 281 }
fn FW_BIG_F() -> int { return 282 }
fn FW_DERIVE() -> int { return 283 }
fn FW_CFG() -> int { return 284 }
fn FW_TYPEOF() -> int { return 285 }
fn FW_INSTANCEOF() -> int { return 286 }
fn FW_COLLECTIONS() -> int { return 287 }
fn FW_SYNC() -> int { return 288 }
fn FW_RC() -> int { return 289 }
fn FW_CMP() -> int { return 290 }
fn FW_BIG_ERROR() -> int { return 291 }
fn FW_DISPLAY() -> int { return 292 }
fn FW_BIG_DEBUG() -> int { return 293 }
fn FW_OUTPUT() -> int { return 294 }
fn FW_ITEM() -> int { return 295 }
fn FW_APPEND() -> int { return 296 }
fn FW_INSERT() -> int { return 297 }
fn FW_REMOVE() -> int { return 298 }
fn FW_CLEAR() -> int { return 299 }
fn FW_POP() -> int { return 300 }
fn FW_EXTEND() -> int { return 301 }
fn FW_ADD() -> int { return 302 }
fn FW_TRUNCATE() -> int { return 303 }
fn FW_PUSH_BACK() -> int { return 304 }
fn FW_SHIFT() -> int { return 305 }
fn FW_RANGE() -> int { return 306 }
fn FW_CLOSE() -> int { return 307 }
fn FW_BIG_CLOSE() -> int { return 308 }
fn FW_UNLOCK() -> int { return 309 }
fn FW_BIG_UNLOCK() -> int { return 310 }
fn FW_CONTAINS() -> int { return 311 }
fn FW_MATMUL() -> int { return 312 }
fn FW_SHOW() -> int { return 313 }
fn FW_ERROR() -> int { return 314 }
fn FW_WARN() -> int { return 315 }
fn FW_INFO() -> int { return 316 }
fn FW_DEBUG() -> int { return 317 }
fn FW_EXTENDS() -> int { return 318 }
fn FW_IMPLEMENTS() -> int { return 319 }
fn FW_UNIT() -> int { return 320 }
fn FW_BIG_VOID() -> int { return 321 }
fn FW_ERR() -> int { return 322 }
fn FW_CONSTS() -> int { return 323 }
fn FW_IO() -> int { return 324 }
fn FW_ANYHOW() -> int { return 325 }
fn FW_FORMATTER() -> int { return 326 }
fn FW_BIG_SHOW() -> int { return 327 }
fn FW_KNOWN() -> int { return 235 }     // up to here words can begin an expression
fn FW_LAST() -> int { return 327 }

fn foreign_words(mut nm: Names) {
    words_add(nm, "var val auto def func function fun class interface protocol extension record object")
    words_add(nm, "public private protected internal export default async await unsafe final open override virtual constexpr mutating abstract sealed")
    words_add(nm, "import from include package using namespace crate super std core alloc mod")
    words_add(nm, "elif elsif elseif unless switch when case foreach do try catch except finally throw raise throws guard pass go yield with del delete new move ref")
    words_add(nm, "lambda and or not null nil undefined nullptr this of until downTo implies")
    words_add(nm, "println eprintln printf format writeln vec assert_eq assert_ne debug_assert debug_assert_eq debug_assert_ne unimplemented dbg matches")
    words_add(nm, "console log fmt Println Printf Sprintf System out Console WriteLine")
    words_add(nm, "HashMap BTreeMap Map List dict static_cast Default")
    words_add(nm, "Option Optional Result Box Rc Arc Fn FnMut FnOnce Callable")
    words_add(nm, "void unsigned signed long short i64 i128 u128 usize isize float double string String")
    words_add(nm, "seconds second minutes minute hours hour millis milliseconds micros nanos s ms us ns h L UL u l n f d F")
    words_add(nm, "derive cfg typeof instanceof collections sync rc cmp Error Display Debug Output Item")
    words_add(nm, "append insert remove clear pop extend add truncate push_back shift range close Close unlock Unlock contains matmul show error warn info debug extends implements Unit Void err consts io anyhow Formatter Show")
    if !name_is(nm, FW_VAR(), "var") || !name_is(nm, FW_LAST(), "Show") { die("foreign_words has to follow words_new directly") }
}
// ---- end of the words of other languages ----
