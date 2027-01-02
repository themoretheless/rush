// RIR: the graph every back end reads. docs: design/ir.md
//
// All functions of a program share one set of arrays. An instruction is a row
// number, a block is a row number, lists are links between rows, so cloning,
// inlining and removal never move anything.

// ---- types ----------------------------------------------------------------------
fn T_NONE() -> int { return 0 }
fn T_I32() -> int { return 1 }
fn T_I64() -> int { return 2 }
fn T_F32() -> int { return 3 }
fn T_F64() -> int { return 4 }
fn T_V() -> int { return 5 }

// ---- memory formats of loads and stores --------------------------------------------
fn M_U8() -> int { return 0 }
fn M_I8() -> int { return 1 }
fn M_U16() -> int { return 2 }
fn M_I16() -> int { return 3 }
fn M_U32() -> int { return 4 }
fn M_I32() -> int { return 5 }
fn M_I64() -> int { return 6 }
fn M_F16() -> int { return 7 }
fn M_BF16() -> int { return 8 }
fn M_F32() -> int { return 9 }
fn M_F64() -> int { return 10 }
fn M_V() -> int { return 11 }

// k of a load or store: format + (log2 of scale << 4) + flags + (tag << 16)
fn MF_RO() -> int { return 256 }        // nobody writes this memory while the function runs
fn MF_NT() -> int { return 512 }        // cannot fault, may be executed early
fn MF_FREE() -> int { return 2048 }     // store: nobody reads the place before it is written again, so the store may be done early or in vain
fn MF_ANY() -> int { return 1024 }      // load: some of the bytes may never have been written, then nobody uses the value

// ---- conditions -----------------------------------------------------------------------
fn C_EQ() -> int { return 0 }
fn C_NE() -> int { return 1 }
fn C_LT() -> int { return 2 }
fn C_LE() -> int { return 3 }
fn C_GT() -> int { return 4 }
fn C_GE() -> int { return 5 }
fn C_ULT() -> int { return 6 }
fn C_ULE() -> int { return 7 }
fn C_UGT() -> int { return 8 }
fn C_UGE() -> int { return 9 }
// The same condition with the operands exchanged
fn cond_swap(cc: int) -> int {
    if cc <= C_NE() { return cc }
    if cc <= C_LE() || cc == C_ULT() || cc == C_ULE() { return cc + 2 }
    return cc - 2
}

// ---- operations ------------------------------------------------------------------------
fn O_CONST() -> int { return 1 }        // x = value, or the bits of a float
fn O_PARAM() -> int { return 2 }        // x = index
fn O_PROJ() -> int { return 3 }         // a = call, x = index of the result (1 and up)
fn O_PHI() -> int { return 4 }          // a = pool start of (block, value) pairs, b = number of pairs
fn O_SLOT() -> int { return 5 }         // x = bytes, k = alignment
fn O_ADDR() -> int { return 6 }         // x = name of data or function
fn O_UNDEF() -> int { return 7 }

fn O_ADD() -> int { return 10 }
fn O_SUB() -> int { return 11 }
fn O_MUL() -> int { return 12 }
fn O_AND() -> int { return 13 }
fn O_OR() -> int { return 14 }
fn O_XOR() -> int { return 15 }
fn O_SHL() -> int { return 16 }
fn O_SHR() -> int { return 17 }
fn O_SAR() -> int { return 18 }
fn O_ROR() -> int { return 19 }
fn O_SDIV() -> int { return 20 }
fn O_UDIV() -> int { return 21 }
fn O_SREM() -> int { return 22 }
fn O_UREM() -> int { return 23 }
fn O_SMULH() -> int { return 24 }
fn O_UMULH() -> int { return 25 }
fn O_SMIN() -> int { return 26 }
fn O_SMAX() -> int { return 27 }
fn O_UMIN() -> int { return 28 }
fn O_UMAX() -> int { return 29 }
fn O_NEG() -> int { return 30 }
fn O_NOT() -> int { return 31 }
fn O_CLZ() -> int { return 32 }
fn O_CTZ() -> int { return 33 }
fn O_POPCNT() -> int { return 34 }
fn O_BSWAP() -> int { return 35 }
fn O_RBIT() -> int { return 36 }
fn O_ABS() -> int { return 37 }
fn O_SEXT8() -> int { return 38 }
fn O_SEXT16() -> int { return 39 }
fn O_ZEXT8() -> int { return 40 }
fn O_ZEXT16() -> int { return 41 }
fn O_SEXT() -> int { return 42 }        // i32 to i64
fn O_ZEXT() -> int { return 43 }
fn O_TRUNC() -> int { return 44 }       // i64 to i32

fn O_SADDT() -> int { return 50 }       // checked, x = trap site
fn O_SSUBT() -> int { return 51 }
fn O_SMULT() -> int { return 52 }
fn O_UADDT() -> int { return 53 }
fn O_USUBT() -> int { return 54 }
fn O_UMULT() -> int { return 55 }

fn O_FADD() -> int { return 60 }
fn O_FSUB() -> int { return 61 }
fn O_FMUL() -> int { return 62 }
fn O_FDIV() -> int { return 63 }
fn O_FMIN() -> int { return 64 }
fn O_FMAX() -> int { return 65 }
fn O_FNEG() -> int { return 66 }
fn O_FABS() -> int { return 67 }
fn O_FSQRT() -> int { return 68 }
fn O_FFLOOR() -> int { return 69 }
fn O_FCEIL() -> int { return 70 }
fn O_FTRUNC() -> int { return 71 }
fn O_FROUND() -> int { return 72 }
fn O_FMA() -> int { return 73 }         // a * b + c
fn O_FMS() -> int { return 74 }         // a * b - c
fn O_FNMA() -> int { return 75 }        // c - a * b

fn O_SITOF() -> int { return 80 }       // k = source type
fn O_UITOF() -> int { return 81 }
fn O_FTOSI() -> int { return 82 }
fn O_FTOUI() -> int { return 83 }
fn O_FEXT() -> int { return 84 }        // f32 to f64
fn O_FCUT() -> int { return 85 }        // f64 to f32
fn O_BITS() -> int { return 86 }        // same bits, k = source type

fn O_ICMP() -> int { return 90 }        // k = condition + (operand type << 8), x = optional correction for named check operands
fn O_FCMP() -> int { return 91 }
fn O_SELECT() -> int { return 92 }      // a = condition, b, c

fn O_LOAD() -> int { return 100 }       // a = base, b = index or -1, x = offset, k = format, scale, flags, tag
fn O_STORE() -> int { return 101 }      // the same, c = value
fn O_MCOPY() -> int { return 102 }      // a = to, b = from, c = bytes
fn O_MFILL() -> int { return 103 }      // a = to, b = byte, c = bytes
fn O_ALOAD() -> int { return 104 }
fn O_ASTORE() -> int { return 105 }     // a = address, b = value
fn O_AADD() -> int { return 106 }
fn O_AAND() -> int { return 107 }
fn O_AOR() -> int { return 108 }
fn O_AXOR() -> int { return 109 }
fn O_ASWAP() -> int { return 110 }
fn O_ACAS() -> int { return 111 }       // a = address, b = expected, c = new; the old value
fn O_FENCE() -> int { return 112 }
fn O_EXTENT() -> int { return 113 }     // no code: b elements of x bytes from address a on are valid memory

fn O_CHKIDX() -> int { return 120 }     // a = index, b = length, x = site
fn O_CHK() -> int { return 121 }        // a = condition, x = site

fn O_CALL() -> int { return 130 }       // x = name, a = pool start, b = number of arguments, k = attributes
fn O_CALLP() -> int { return 131 }      // the first argument is the address of the function
fn O_CALLX() -> int { return 132 }      // C convention, k >> 16 = fixed arguments of a variadic function + 1

fn O_BR() -> int { return 140 }         // a = condition, b = block if true, c = block if false
fn O_JMP() -> int { return 141 }        // b = block
fn O_RET() -> int { return 142 }        // a = pool start, b = number of values
fn O_SWITCH() -> int { return 143 }     // a = value, b = pool start of (number, block) pairs, x = pairs, c = default block
fn O_TRAP() -> int { return 144 }       // x = site
fn O_UNREACH() -> int { return 145 }

// Vectors: k = lane shape 0 = 16b, 1 = 8h, 2 = 4s, 3 = 2d
fn O_VSPLAT() -> int { return 160 }
fn O_VEXT() -> int { return 161 }       // x = lane
fn O_VINS() -> int { return 162 }       // a = vector, b = scalar, x = lane
fn O_VADD() -> int { return 163 }
fn O_VSUB() -> int { return 164 }
fn O_VMUL() -> int { return 165 }
fn O_VMLA() -> int { return 166 }       // a * b + c
fn O_VAND() -> int { return 167 }
fn O_VOR() -> int { return 168 }
fn O_VXOR() -> int { return 169 }
fn O_VNOT() -> int { return 170 }
fn O_VBSL() -> int { return 171 }       // a = mask, b where set, c where clear
fn O_VSHL() -> int { return 172 }       // x = count
fn O_VSHR() -> int { return 173 }
fn O_VSAR() -> int { return 174 }
fn O_VCMEQ() -> int { return 175 }
fn O_VCMGT() -> int { return 176 }
fn O_VCMGE() -> int { return 177 }
fn O_VCMHI() -> int { return 178 }
fn O_VCMHS() -> int { return 179 }
fn O_VSMIN() -> int { return 180 }
fn O_VSMAX() -> int { return 181 }
fn O_VUMIN() -> int { return 182 }
fn O_VUMAX() -> int { return 183 }
fn O_VNEG() -> int { return 184 }
fn O_VABS() -> int { return 185 }
fn O_VADDV() -> int { return 186 }      // across the lanes, result i64 (i32 for .4s and narrower)
fn O_VSMINV() -> int { return 187 }
fn O_VSMAXV() -> int { return 188 }
fn O_VUMINV() -> int { return 189 }
fn O_VUMAXV() -> int { return 190 }
fn O_VTBL() -> int { return 191 }
fn O_VZIP1() -> int { return 192 }
fn O_VZIP2() -> int { return 193 }
fn O_VUZP1() -> int { return 194 }
fn O_VUZP2() -> int { return 195 }
fn O_VREV() -> int { return 196 }       // x = 16, 32 or 64
fn O_VCNT() -> int { return 197 }
fn O_VEXTQ() -> int { return 198 }      // x = first byte
fn O_VSXTL() -> int { return 199 }      // k = shape of the source, x = 1 for the upper half
fn O_VUXTL() -> int { return 200 }
fn O_VXTN() -> int { return 201 }       // k = shape of the result, lower half; b = -1 or the source of the upper half
fn O_VSHRN() -> int { return 202 }      // k = shape of the result, x = count
fn O_VADDP() -> int { return 203 }
fn O_VSDOT() -> int { return 204 }      // c + a . b by groups of four bytes
fn O_VUDOT() -> int { return 205 }
fn O_VFADD() -> int { return 210 }
fn O_VFSUB() -> int { return 211 }
fn O_VFMUL() -> int { return 212 }
fn O_VFDIV() -> int { return 213 }
fn O_VFMA() -> int { return 214 }       // a * b + c
fn O_VFNMA() -> int { return 215 }      // c - a * b
fn O_VFNEG() -> int { return 216 }
fn O_VFABS() -> int { return 217 }
fn O_VFSQRT() -> int { return 218 }
fn O_VFMIN() -> int { return 219 }
fn O_VFMAX() -> int { return 220 }
fn O_VFCMEQ() -> int { return 221 }
fn O_VFCMGT() -> int { return 222 }
fn O_VFCMGE() -> int { return 223 }
fn O_VFADDV() -> int { return 224 }     // pairwise across the lanes
fn O_VFMINV() -> int { return 225 }
fn O_VFMAXV() -> int { return 226 }
fn O_VFFLOOR() -> int { return 227 }
fn O_VFCEIL() -> int { return 228 }
fn O_VFTRUNC() -> int { return 229 }
fn O_VFROUND() -> int { return 230 }
fn O_VSITOF() -> int { return 231 }
fn O_VUITOF() -> int { return 232 }
fn O_VFTOSI() -> int { return 233 }
fn O_VFTOUI() -> int { return 234 }
fn O_VFEXT() -> int { return 235 }      // .4s to .2d, x = 1 for the upper half
fn O_VFCUT() -> int { return 236 }      // .2d to .4s, lower half; b = -1 or the source of the upper half
// Saturating forms set a sticky flag; chkqc traps when it was set since the last qcclr
fn O_VSQADD() -> int { return 237 }
fn O_VSQSUB() -> int { return 238 }
fn O_VUQADD() -> int { return 239 }
fn O_VUQSUB() -> int { return 240 }
fn O_VSQXTN() -> int { return 241 }     // k = shape of the result; b = -1 or the source of the upper half
fn O_VUQXTN() -> int { return 242 }
fn O_VSQXTUN() -> int { return 243 }    // signed source, unsigned result
fn O_QCCLR() -> int { return 244 }
fn O_CHKQC() -> int { return 245 }      // x = site
fn O_PREFETCH() -> int { return 246 }   // a = address; no effect on results
fn O_QCGET() -> int { return 247 }      // the sticky flag as a number, 0 or 1
fn O_VSMULL() -> int { return 248 }     // k = shape of the source, x = 1 for the upper half; lanes twice as wide
fn O_VUMULL() -> int { return 249 }
fn O_VSADALP() -> int { return 250 }    // k = shape of b; a + the sums of neighbours in b, twice as wide
fn O_VUADALP() -> int { return 251 }
fn O_LOADN() -> int { return 252 }     // a = address, x = 2, 3 or 4: records of x lanes in a row, k = shape; the result is their first lanes, proj 1.. the others. k may have MF_ANY
fn O_STOREN() -> int { return 253 }    // a = place in pool, b = number of operands: the address, then 2 to 4 vectors; k = shape
fn O_VMULW() -> int { return 254 }     // k = 2d; products of the lower 32 bits of the lanes, taken as numbers without a sign
fn O_NO_RECORDS() -> int { return 255 } // no operation: flags of this row that are not 0 say that the processor has no loadn and storen: they become shuffles, too many of them for numbers of 1 or 2 bytes
fn O_LAST() -> int { return 256 }

// Shapes of operands
fn SH_UN() -> int { return 1 }
fn SH_BIN() -> int { return 2 }
fn SH_TER() -> int { return 3 }
fn SH_SPECIAL() -> int { return 4 }

// Properties of operations
fn OF_COMM() -> int { return 1 }        // a and b may be exchanged
fn OF_KEEP() -> int { return 2 }        // stays even if nobody uses the result
fn OF_TERM() -> int { return 4 }        // ends a block
fn OF_READ() -> int { return 8 }
fn OF_WRITE() -> int { return 16 }
fn OF_TRAP() -> int { return 32 }
fn OF_VEC() -> int { return 64 }
fn OF_X() -> int { return 128 }         // x is part of the operation

struct Ops { name: i64_buf, shape: i64_buf, operands: i64_buf, flags: i64_buf, of_name: Ints }

struct Ins {
    op: i64_buf, ty: i64_buf,
    a: i64_buf, b: i64_buf, c: i64_buf,
    x: i64_buf, k: i64_buf,
    blk: i64_buf, nx: i64_buf, pv: i64_buf,
    pos: i64_buf,                       // source position, 0 if unknown
    fwd: i64_buf,                       // the value that replaced this one, or itself
    n: int
}
struct Blk {
    first: i64_buf, last: i64_buf,
    nx: i64_buf, pv: i64_buf,
    fun: i64_buf,
    facts: i64_buf,                     // loop header: 1 = iterations are independent
    n: int
}
struct Fun {
    name: i64_buf, first: i64_buf, last: i64_buf,
    params: i64_buf, nparams: i64_buf,  // pool start and number of types
    rets: i64_buf, nrets: i64_buf,
    attr: i64_buf,
    n: int
}
// mode: 0 = read only, 1 = writable, 2 = writable and zero at start (no bytes are kept)
// rel, nrel: pool start and number of (offset, name) pairs, addresses inside the data
struct Dat { name: Ints, align: Ints, start: Ints, size: Ints, mode: Ints, rel: Ints, nrel: Ints }
struct Sites { kind: Ints, file: Ints, line: Ints, col: Ints, text: Ints, left: Ints, right: Ints, shape: Ints }

struct Ir {
    ins: Ins, blk: Blk, fun: Fun, dat: Dat, sites: Sites,
    pool: Ints, names: Names, bytes: Bytes, ops: Ops,
    fun_of: Ints,                       // name to function + 1
    rings: Ints,                        // lowering only: private Channel.make_ring instances
    products: Ints,                     // exact calls emitted by row_product, private to native lowering
    spawns: Ints,                       // generated task bodies, by name
    pushes: Ints,                       // pairs of pointers of private numeric list fills
    grows: Ints,                        // lowering only: element size of numeric core.mem.grow, by function
    at: Ints,                           // places of code that was expanded, see context_new
    cur: int, curfn: int, pos: int,     // where new instructions go
    apple_kernels: bool,                // native build with the Apple ARM64 runtime, never assumed for external RIR
    dense: int,                         // 1 = every instruction keeps its place, for a profile (measure.r)
    bad: int, msg: Bytes                // first problem found by the reader or the verifier
}

// Attributes of functions and calls
fn A_PURE() -> int { return 1 }
fn A_READS() -> int { return 2 }
fn A_NORET() -> int { return 4 }
fn A_COLD() -> int { return 8 }
fn A_INLINE() -> int { return 16 }
fn A_NOINLINE() -> int { return 32 }
fn A_EXPORT() -> int { return 64 }
fn A_TOTAL() -> int { return 128 }      // always returns: no trap, no endless loop
fn A_KEEPS() -> int { return 256 }      // callx: changes only x0..x3, its results, x16, x17, x30, flags

// Position in the source: file, line, column in one number
// A place in the source in one number: 14 bits of column, 21 of line, 13 of file, and 15 of context: the row + 1 of m.at that tells from which call
// this code was expanded, 0 = it stands where it was written
fn pos_make(file: int, line: int, col: int) -> int { return (if file > 8191 { 0 } else { file << 35 }) + ((if line > 2097151 { 0 } else { line }) << 14) + (if col > 16383 { 16383 } else { col }) }
fn pos_file(p: int) -> int { return (p >> 35) & 8191 }
fn pos_line(p: int) -> int { return (p >> 14) & 2097151 }
fn pos_col(p: int) -> int { return p & 16383 }
fn pos_context(p: int) -> int { return p >> 48 }
fn pos_within(p: int, context: int) -> int { return (p & 0xFFFFFFFFFFFF) + (context << 48) }

// Rows of m.at: the call that was expanded (a place with a context of its own) and the function it called. 0 when there are too many
fn context_new(mut m: Ir, call: int, name: int) -> int {
    if m.at.n >= 2 * 32766 { return 0 }
    ints_push(m.at, call)
    ints_push(m.at, name)
    return m.at.n / 2
}
fn context_call(m: Ir, context: int) -> int { return m.at.d[2 * context - 2] }
fn context_name(m: Ir, context: int) -> int { return m.at.d[2 * context - 1] }

// Is this a file of the library?
fn of_library(m: Ir, file: int) -> bool {
    if file == 0 || m.names.size.d[file] < 4 { return false }
    let at = m.names.start.d[file]
    return m.names.text.d[at] == 115 && m.names.text.d[at + 1] == 116 && m.names.text.d[at + 2] == 100 && m.names.text.d[at + 3] == 47
}

// The first place in a file of the program among pos and the calls it was expanded from, 0 = there is none; around: without pos itself
fn trap_program(m: Ir, pos: int, around: bool) -> int {
    mut p = if around { trap_around(m, pos) } else { pos }
    while p != 0 {
        if !of_library(m, pos_file(p)) { return p }
        p = trap_around(m, p)
    }
    return 0
}

// The call from which the code at pos was expanded, 0 = none
fn trap_around(m: Ir, pos: int) -> int { return if pos_context(pos) == 0 { 0 } else { context_call(m, pos_context(pos)) } }


// The printing shape also describes immediates and targets. Decode the value operands
// once per opcode: 0..3 in a/b/c, 4 in the pool, 5 interleaved with incoming blocks.
fn op_set_shape(mut m: Ir, code: int, shape: int) {
    m.ops.shape[code] = shape
    mut n = shape
    if shape >= 4 {
        if code == O_PHI() { n = 5 }
        else if code == O_CALL() || code == O_CALLP() || code == O_CALLX() || code == O_RET() || code == O_STOREN() { n = 4 }
        else if code == O_STORE() { n = 3 }
        else if code == O_LOAD() { n = 2 }
        else if code == O_BR() || code == O_SWITCH() || code == O_PROJ() { n = 1 }
        else { n = 0 }
    }
    m.ops.operands[code] = n
}

fn op_def(mut m: Ir, code: int, name: str, shape: int, flags: int) {
    let id = name_of_str(m.names, name)
    m.ops.name[code] = id
    op_set_shape(m, code, shape)
    m.ops.flags[code] = flags
    while m.ops.of_name.n <= id { ints_push(m.ops.of_name, 0) }
    m.ops.of_name.d[id] = code
}

fn ops_scalar(mut m: Ir) {
    op_def(m, O_CONST(), "const", 4, 128)
    op_def(m, O_PARAM(), "param", 4, 130)
    op_def(m, O_PROJ(), "proj", 4, 128)
    op_def(m, O_PHI(), "phi", 4, 0)
    op_def(m, O_SLOT(), "slot", 4, 128)
    op_def(m, O_ADDR(), "addr", 4, 128)
    op_def(m, O_UNDEF(), "undef", 4, 0)
    op_def(m, O_ADD(), "add", 2, 1)
    op_def(m, O_SUB(), "sub", 2, 0)
    op_def(m, O_MUL(), "mul", 2, 1)
    op_def(m, O_AND(), "and", 2, 1)
    op_def(m, O_OR(), "or", 2, 1)
    op_def(m, O_XOR(), "xor", 2, 1)
    op_def(m, O_SHL(), "shl", 2, 0)
    op_def(m, O_SHR(), "shr", 2, 0)
    op_def(m, O_SAR(), "sar", 2, 0)
    op_def(m, O_ROR(), "ror", 2, 0)
    op_def(m, O_SDIV(), "sdiv", 2, 0)
    op_def(m, O_UDIV(), "udiv", 2, 0)
    op_def(m, O_SREM(), "srem", 2, 0)
    op_def(m, O_UREM(), "urem", 2, 0)
    op_def(m, O_SMULH(), "smulh", 2, 1)
    op_def(m, O_UMULH(), "umulh", 2, 1)
    op_def(m, O_SMIN(), "smin", 2, 1)
    op_def(m, O_SMAX(), "smax", 2, 1)
    op_def(m, O_UMIN(), "umin", 2, 1)
    op_def(m, O_UMAX(), "umax", 2, 1)
    op_def(m, O_NEG(), "neg", 1, 0)
    op_def(m, O_NOT(), "not", 1, 0)
    op_def(m, O_CLZ(), "clz", 1, 0)
    op_def(m, O_CTZ(), "ctz", 1, 0)
    op_def(m, O_POPCNT(), "popcnt", 1, 0)
    op_def(m, O_BSWAP(), "bswap", 1, 0)
    op_def(m, O_RBIT(), "rbit", 1, 0)
    op_def(m, O_ABS(), "abs", 1, 0)
    op_def(m, O_SEXT8(), "sext8", 1, 0)
    op_def(m, O_SEXT16(), "sext16", 1, 0)
    op_def(m, O_ZEXT8(), "zext8", 1, 0)
    op_def(m, O_ZEXT16(), "zext16", 1, 0)
    op_def(m, O_SEXT(), "sext", 1, 0)
    op_def(m, O_ZEXT(), "zext", 1, 0)
    op_def(m, O_TRUNC(), "trunc", 1, 0)
    op_def(m, O_SADDT(), "saddt", 2, 163)
    op_def(m, O_SSUBT(), "ssubt", 2, 162)
    op_def(m, O_SMULT(), "smult", 2, 163)
    op_def(m, O_UADDT(), "uaddt", 2, 163)
    op_def(m, O_USUBT(), "usubt", 2, 162)
    op_def(m, O_UMULT(), "umult", 2, 163)
    op_def(m, O_FADD(), "fadd", 2, 1)
    op_def(m, O_FSUB(), "fsub", 2, 0)
    op_def(m, O_FMUL(), "fmul", 2, 1)
    op_def(m, O_FDIV(), "fdiv", 2, 0)
    op_def(m, O_FMIN(), "fmin", 2, 1)
    op_def(m, O_FMAX(), "fmax", 2, 1)
    op_def(m, O_FNEG(), "fneg", 1, 0)
    op_def(m, O_FABS(), "fabs", 1, 0)
    op_def(m, O_FSQRT(), "fsqrt", 1, 0)
    op_def(m, O_FFLOOR(), "ffloor", 1, 0)
    op_def(m, O_FCEIL(), "fceil", 1, 0)
    op_def(m, O_FTRUNC(), "ftrunc", 1, 0)
    op_def(m, O_FROUND(), "fround", 1, 0)
    op_def(m, O_FMA(), "fma", 3, 1)
    op_def(m, O_FMS(), "fms", 3, 1)
    op_def(m, O_FNMA(), "fnma", 3, 1)
    op_def(m, O_SITOF(), "sitof", 1, 0)
    op_def(m, O_UITOF(), "uitof", 1, 0)
    op_def(m, O_FTOSI(), "ftosi", 1, 0)
    op_def(m, O_FTOUI(), "ftoui", 1, 0)
    op_def(m, O_FEXT(), "fext", 1, 0)
    op_def(m, O_FCUT(), "fcut", 1, 0)
    op_def(m, O_BITS(), "bits", 1, 0)
    op_def(m, O_ICMP(), "icmp", 2, 0)
    op_def(m, O_FCMP(), "fcmp", 2, 0)
    op_def(m, O_SELECT(), "select", 3, 0)
}

fn ops_memory(mut m: Ir) {
    op_def(m, O_LOAD(), "load", 4, 136)
    op_def(m, O_STORE(), "store", 4, 146)
    op_def(m, O_MCOPY(), "mcopy", 3, 26)
    op_def(m, O_MFILL(), "mfill", 3, 18)
    op_def(m, O_ALOAD(), "aload", 1, 26)
    op_def(m, O_ASTORE(), "astore", 2, 26)
    op_def(m, O_AADD(), "aadd", 2, 26)
    op_def(m, O_AAND(), "aand", 2, 26)
    op_def(m, O_AOR(), "aor", 2, 26)
    op_def(m, O_AXOR(), "axor", 2, 26)
    op_def(m, O_ASWAP(), "aswap", 2, 26)
    op_def(m, O_ACAS(), "acas", 3, 26)
    op_def(m, O_FENCE(), "fence", 4, 26)
    op_def(m, O_EXTENT(), "extent", 2, 130)
    op_def(m, O_CHKIDX(), "chkidx", 2, 162)
    op_def(m, O_CHK(), "chk", 1, 162)
    op_def(m, O_CALL(), "call", 4, 154)
    op_def(m, O_CALLP(), "callp", 4, 26)
    op_def(m, O_CALLX(), "callx", 4, 154)
    op_def(m, O_BR(), "br", 4, 6)
    op_def(m, O_JMP(), "jmp", 4, 6)
    op_def(m, O_RET(), "ret", 4, 6)
    op_def(m, O_SWITCH(), "switch", 4, 6)
    op_def(m, O_TRAP(), "trap", 4, 134)
    op_def(m, O_UNREACH(), "unreachable", 4, 6)
}

fn ops_vector(mut m: Ir) {
    op_def(m, O_VSPLAT(), "vsplat", 1, 64)
    op_def(m, O_VEXT(), "vext", 1, 192)
    op_def(m, O_VINS(), "vins", 2, 192)
    op_def(m, O_VADD(), "vadd", 2, 65)
    op_def(m, O_VSUB(), "vsub", 2, 64)
    op_def(m, O_VMUL(), "vmul", 2, 65)
    op_def(m, O_VMLA(), "vmla", 3, 65)
    op_def(m, O_VAND(), "vand", 2, 65)
    op_def(m, O_VOR(), "vor", 2, 65)
    op_def(m, O_VXOR(), "vxor", 2, 65)
    op_def(m, O_VNOT(), "vnot", 1, 64)
    op_def(m, O_VBSL(), "vbsl", 3, 64)
    op_def(m, O_VSHL(), "vshl", 1, 192)
    op_def(m, O_VSHR(), "vshr", 1, 192)
    op_def(m, O_VSAR(), "vsar", 1, 192)
    op_def(m, O_VCMEQ(), "vcmeq", 2, 65)
    op_def(m, O_VCMGT(), "vcmgt", 2, 64)
    op_def(m, O_VCMGE(), "vcmge", 2, 64)
    op_def(m, O_VCMHI(), "vcmhi", 2, 64)
    op_def(m, O_VCMHS(), "vcmhs", 2, 64)
    op_def(m, O_VSMIN(), "vsmin", 2, 65)
    op_def(m, O_VSMAX(), "vsmax", 2, 65)
    op_def(m, O_VUMIN(), "vumin", 2, 65)
    op_def(m, O_VUMAX(), "vumax", 2, 65)
    op_def(m, O_VNEG(), "vneg", 1, 64)
    op_def(m, O_VABS(), "vabs", 1, 64)
    op_def(m, O_VADDV(), "vaddv", 1, 64)
    op_def(m, O_VSMINV(), "vsminv", 1, 64)
    op_def(m, O_VSMAXV(), "vsmaxv", 1, 64)
    op_def(m, O_VUMINV(), "vuminv", 1, 64)
    op_def(m, O_VUMAXV(), "vumaxv", 1, 64)
    op_def(m, O_VTBL(), "vtbl", 2, 64)
    op_def(m, O_VZIP1(), "vzip1", 2, 64)
    op_def(m, O_VZIP2(), "vzip2", 2, 64)
    op_def(m, O_VUZP1(), "vuzp1", 2, 64)
    op_def(m, O_VUZP2(), "vuzp2", 2, 64)
    op_def(m, O_VREV(), "vrev", 1, 192)
    op_def(m, O_VCNT(), "vcnt", 1, 64)
    op_def(m, O_VEXTQ(), "vextq", 2, 192)
    op_def(m, O_VSXTL(), "vsxtl", 1, 192)
    op_def(m, O_VUXTL(), "vuxtl", 1, 192)
    op_def(m, O_VXTN(), "vxtn", 2, 64)
    op_def(m, O_VSHRN(), "vshrn", 1, 192)
    op_def(m, O_VADDP(), "vaddp", 2, 64)
    op_def(m, O_VSDOT(), "vsdot", 3, 64)
    op_def(m, O_VUDOT(), "vudot", 3, 64)
    op_def(m, O_VFADD(), "vfadd", 2, 65)
    op_def(m, O_VFSUB(), "vfsub", 2, 64)
    op_def(m, O_VFMUL(), "vfmul", 2, 65)
    op_def(m, O_VFDIV(), "vfdiv", 2, 64)
    op_def(m, O_VFMA(), "vfma", 3, 65)
    op_def(m, O_VFNMA(), "vfnma", 3, 65)
    op_def(m, O_VFNEG(), "vfneg", 1, 64)
    op_def(m, O_VFABS(), "vfabs", 1, 64)
    op_def(m, O_VFSQRT(), "vfsqrt", 1, 64)
    op_def(m, O_VFMIN(), "vfmin", 2, 65)
    op_def(m, O_VFMAX(), "vfmax", 2, 65)
    op_def(m, O_VFCMEQ(), "vfcmeq", 2, 65)
    op_def(m, O_VFCMGT(), "vfcmgt", 2, 64)
    op_def(m, O_VFCMGE(), "vfcmge", 2, 64)
    op_def(m, O_VFADDV(), "vfaddv", 1, 64)
    op_def(m, O_VFMINV(), "vfminv", 1, 64)
    op_def(m, O_VFMAXV(), "vfmaxv", 1, 64)
    op_def(m, O_VFFLOOR(), "vffloor", 1, 64)
    op_def(m, O_VFCEIL(), "vfceil", 1, 64)
    op_def(m, O_VFTRUNC(), "vftrunc", 1, 64)
    op_def(m, O_VFROUND(), "vfround", 1, 64)
    op_def(m, O_VSITOF(), "vsitof", 1, 64)
    op_def(m, O_VUITOF(), "vuitof", 1, 64)
    op_def(m, O_VFTOSI(), "vftosi", 1, 64)
    op_def(m, O_VFTOUI(), "vftoui", 1, 64)
    op_def(m, O_VFEXT(), "vfext", 1, 192)
    op_def(m, O_VFCUT(), "vfcut", 2, 64)
    op_def(m, O_VSQADD(), "vsqadd", 2, 67)
    op_def(m, O_VSQSUB(), "vsqsub", 2, 66)
    op_def(m, O_VUQADD(), "vuqadd", 2, 67)
    op_def(m, O_VUQSUB(), "vuqsub", 2, 66)
    op_def(m, O_VSQXTN(), "vsqxtn", 2, 66)
    op_def(m, O_VUQXTN(), "vuqxtn", 2, 66)
    op_def(m, O_VSQXTUN(), "vsqxtun", 2, 66)
    op_def(m, O_QCCLR(), "qcclr", 4, 2)
    op_def(m, O_CHKQC(), "chkqc", 4, 162)
    op_def(m, O_PREFETCH(), "prefetch", 1, 2)
    op_def(m, O_QCGET(), "qcget", 4, 2)
    op_def(m, O_VSMULL(), "vsmull", 2, 193)
    op_def(m, O_VUMULL(), "vumull", 2, 193)
    op_def(m, O_VSADALP(), "vsadalp", 2, 64)
    op_def(m, O_VUADALP(), "vuadalp", 2, 64)
    op_def(m, O_LOADN(), "loadn", 1, 202)
    op_def(m, O_STOREN(), "storen", 4, 82)
    op_def(m, O_VMULW(), "vmulw", 2, 65)
}

fn dat_new() -> Dat { return Dat { name: ints_new(64), align: ints_new(64), start: ints_new(64), size: ints_new(64), mode: ints_new(64), rel: ints_new(64), nrel: ints_new(64) } }
fn sites_new() -> Sites { return Sites { kind: ints_new(64), file: ints_new(64), line: ints_new(64), col: ints_new(64), text: ints_new(64), left: ints_new(64), right: ints_new(64), shape: ints_new(64) } }
fn ins_store(n: int) -> Ins {
    return Ins { op: i64_buf(n), ty: i64_buf(n), a: i64_buf(n), b: i64_buf(n), c: i64_buf(n), x: i64_buf(n), k: i64_buf(n), blk: i64_buf(n), nx: i64_buf(n), pv: i64_buf(n), pos: i64_buf(n), fwd: i64_buf(n), n: 0 }
}
fn blk_store(n: int) -> Blk {
    return Blk { first: i64_buf(n), last: i64_buf(n), nx: i64_buf(n), pv: i64_buf(n), fun: i64_buf(n), facts: i64_buf(n), n: 0 }
}
fn fun_store(n: int) -> Fun {
    return Fun { name: i64_buf(n), first: i64_buf(n), last: i64_buf(n), params: i64_buf(n), nparams: i64_buf(n), rets: i64_buf(n), nrets: i64_buf(n), attr: i64_buf(n), n: 0 }
}

fn ir_new() -> Ir {
    mut m = Ir {
        ins: ins_store(4096), blk: blk_store(512), fun: fun_store(64), dat: dat_new(), sites: sites_new(),
        pool: ints_new(4096), names: names_new(), bytes: bytes_new(4096),
        ops: Ops { name: i64_buf(256), shape: i64_buf(256), operands: i64_buf(256), flags: i64_buf(256), of_name: ints_new(512) },
        fun_of: ints_new(512), grows: ints_new(16), spawns: ints_new(4), pushes: ints_new(8), rings: ints_new(4), products: ints_new(4), at: ints_new(64),
        cur: 0 - 1, curfn: 0 - 1, pos: 0, apple_kernels: false, dense: 0,
        bad: 0, msg: bytes_new(64)
    }
    ops_scalar(m)
    ops_memory(m)
    ops_vector(m)
    return m
}

// ---- building ------------------------------------------------------------------------
fn wider(b: i64_buf, n: int) -> i64_buf { return ints_wider(b, len(b), n) }

fn ins_room(mut m: Ir) {
    let n = wider_size(len(m.ins.op))
    m.ins.op = wider(m.ins.op, n)
    m.ins.ty = wider(m.ins.ty, n)
    m.ins.a = wider(m.ins.a, n)
    m.ins.b = wider(m.ins.b, n)
    m.ins.c = wider(m.ins.c, n)
    m.ins.x = wider(m.ins.x, n)
    m.ins.k = wider(m.ins.k, n)
    m.ins.blk = wider(m.ins.blk, n)
    m.ins.nx = wider(m.ins.nx, n)
    m.ins.pv = wider(m.ins.pv, n)
    m.ins.pos = wider(m.ins.pos, n)
    m.ins.fwd = wider(m.ins.fwd, n)
}

// An instruction that is in no block yet
fn ins_free(mut m: Ir, op: int, ty: int, a: int, b: int, c: int, x: int, k: int) -> int {
    if m.ins.n == len(m.ins.op) { ins_room(m) }
    let v = m.ins.n
    m.ins.op[v] = op
    m.ins.ty[v] = ty
    m.ins.a[v] = a
    m.ins.b[v] = b
    m.ins.c[v] = c
    m.ins.x[v] = x
    m.ins.k[v] = k
    m.ins.blk[v] = 0 - 1
    m.ins.nx[v] = 0 - 1
    m.ins.pv[v] = 0 - 1
    m.ins.pos[v] = m.pos
    m.ins.fwd[v] = v
    m.ins.n = v + 1
    return v
}

fn ins_link_last(mut m: Ir, v: int, blk: int) {
    let t = m.blk.last[blk]
    m.ins.blk[v] = blk
    m.ins.pv[v] = t
    m.ins.nx[v] = 0 - 1
    if t < 0 { m.blk.first[blk] = v } else { m.ins.nx[t] = v }
    m.blk.last[blk] = v
}

fn ins_link_before(mut m: Ir, v: int, at: int) {
    let blk = m.ins.blk[at]
    let p = m.ins.pv[at]
    m.ins.blk[v] = blk
    m.ins.pv[v] = p
    m.ins.nx[v] = at
    m.ins.pv[at] = v
    if p < 0 { m.blk.first[blk] = v } else { m.ins.nx[p] = v }
}

fn ins_link_after(mut m: Ir, v: int, at: int) {
    let q = m.ins.nx[at]
    if q < 0 { ins_link_last(m, v, m.ins.blk[at]) } else { ins_link_before(m, v, q) }
}

// Takes an instruction out of its block; it can be linked again
fn ins_unlink(mut m: Ir, v: int) {
    let blk = m.ins.blk[v]
    if blk < 0 { return }
    let p = m.ins.pv[v]
    let q = m.ins.nx[v]
    if p < 0 { m.blk.first[blk] = q } else { m.ins.nx[p] = q }
    if q < 0 { m.blk.last[blk] = p } else { m.ins.pv[q] = p }
    m.ins.blk[v] = 0 - 1
    m.ins.nx[v] = 0 - 1
    m.ins.pv[v] = 0 - 1
}

fn ins_remove(mut m: Ir, v: int) {
    ins_unlink(m, v)
    m.ins.op[v] = 0
}

// Appends to the current block
fn emit(mut m: Ir, op: int, ty: int, a: int, b: int, c: int, x: int, k: int) -> int {
    let v = ins_free(m, op, ty, a, b, c, x, k)
    ins_link_last(m, v, m.cur)
    return v
}

fn ir_const(mut m: Ir, ty: int, value: int) -> int { return emit(m, O_CONST(), ty, 0 - 1, 0 - 1, 0 - 1, value, 0) }
fn ir_un(mut m: Ir, op: int, ty: int, a: int) -> int { return emit(m, op, ty, a, 0 - 1, 0 - 1, 0, 0) }
fn ir_bin(mut m: Ir, op: int, ty: int, a: int, b: int) -> int { return emit(m, op, ty, a, b, 0 - 1, 0, 0) }
fn ir_checked(mut m: Ir, op: int, ty: int, a: int, b: int, site: int) -> int { return emit(m, op, ty, a, b, 0 - 1, site, 0) }
fn ir_cmp(mut m: Ir, cond: int, src: int, a: int, b: int) -> int {
    let op = if src >= T_F32() { O_FCMP() } else { O_ICMP() }
    return emit(m, op, T_I32(), a, b, 0 - 1, 0, cond + (src << 8))
}
fn ir_load(mut m: Ir, ty: int, base: int, index: int, offset: int, k: int) -> int {
    return emit(m, O_LOAD(), ty, base, index, 0 - 1, offset, k)
}
fn ir_store(mut m: Ir, base: int, index: int, value: int, offset: int, k: int) -> int {
    return emit(m, O_STORE(), T_NONE(), base, index, value, offset, k)
}
fn ir_jmp(mut m: Ir, to: int) -> int { return emit(m, O_JMP(), T_NONE(), 0 - 1, to, 0 - 1, 0, 0) }
fn ir_br(mut m: Ir, cond: int, yes: int, no: int) -> int { return emit(m, O_BR(), T_NONE(), cond, yes, no, 0, 0) }

// A sum, difference or product whose overflow is seen by a comparison: the total of a loop, whose upper half has to repeat the sign. What is compared
// there is not what was added, so the message names no numbers. 2..4 = TK_ADD..TK_MUL (back.r)
fn site_is_total(m: Ir, site: int) -> bool {
    if site < 0 || site >= m.sites.kind.n { return false }
    return m.sites.kind.d[site] >= 2 && m.sites.kind.d[site] <= 4
}

// An integer comparison whose two sides the program can name. Preserve
// their order and the original constant when the optimiser canonicalises
// the comparison. The low bits have the same meaning as in site_bound.
fn CMP_NAMED() -> int { return 8 }
fn site_comparison(mut m: Ir, condition: int, site: int) {
    if site < 0 || site >= m.sites.kind.n || m.sites.kind.d[site] != 7 { return } // TK_ASSERT
    if m.sites.left.d[site] == 0 && m.sites.right.d[site] == 0 { return }
    mut c = condition
    while m.ins.op[c] == O_TRUNC() || m.ins.op[c] == O_ZEXT() || m.ins.op[c] == O_ZEXT8() { c = m.ins.a[c] }
    if m.ins.op[c] == O_ICMP() { m.ins.x[c] = CMP_NAMED() + 2 }
}

// The bounds of a part are checked as "a <= b", and that is how the message shows them. The optimiser writes this in other
// ways when one side is a number: a < b + 1, b > a - 1, b != 0. Which way comparison c of such a site has:
// (what is missing in the number on the right side + 1) * 2 + (1 = the sides were exchanged), 2 = it is as it was
fn site_bound(m: Ir, c: int, site: int) -> int {
    if site < 0 || site >= m.sites.kind.n || m.ins.op[c] != O_ICMP() { return 2 }
    if m.sites.kind.d[site] == 7 && (m.ins.x[c] & CMP_NAMED()) != 0 { return m.ins.x[c] & 7 }
    if m.sites.kind.d[site] != 10 || m.sites.shape.d[site] != 0 { return 2 }
    let cc = m.ins.k[c] & 255
    let number = m.ins.op[m.ins.b[c]] == O_CONST()
    if cc == C_ULT() && number { return 0 }
    if cc == C_UGE() { return 3 }
    if (cc == C_UGT() || cc == C_NE() && m.ins.x[m.ins.b[c]] == 0) && number { return 5 }
    return 2
}

// Facts about blocks: 1 and 2 stand in loops.r, 4 = it hardly ever runs (opt_late.r)
fn LF_RARE() -> int { return 4 }

fn blk_new(mut m: Ir) -> int {
    if m.blk.n == len(m.blk.first) {
        let n = m.blk.n * 2
        m.blk.first = wider(m.blk.first, n)
        m.blk.last = wider(m.blk.last, n)
        m.blk.nx = wider(m.blk.nx, n)
        m.blk.pv = wider(m.blk.pv, n)
        m.blk.fun = wider(m.blk.fun, n)
        m.blk.facts = wider(m.blk.facts, n)
    }
    let b = m.blk.n
    m.blk.n = b + 1
    m.blk.first[b] = 0 - 1
    m.blk.last[b] = 0 - 1
    m.blk.nx[b] = 0 - 1
    m.blk.pv[b] = 0 - 1
    m.blk.fun[b] = m.curfn
    m.blk.facts[b] = 0
    return b
}

// Puts a block at the end of its function
fn blk_place(mut m: Ir, b: int) {
    let f = m.blk.fun[b]
    let t = m.fun.last[f]
    m.blk.pv[b] = t
    m.blk.nx[b] = 0 - 1
    if t < 0 { m.fun.first[f] = b } else { m.blk.nx[t] = b }
    m.fun.last[f] = b
}

fn blk_place_after(mut m: Ir, b: int, at: int) {
    let q = m.blk.nx[at]
    if q < 0 {
        blk_place(m, b)
        return
    }
    m.blk.pv[b] = at
    m.blk.nx[b] = q
    m.blk.nx[at] = b
    m.blk.pv[q] = b
}

fn blk_unlink(mut m: Ir, b: int) {
    let f = m.blk.fun[b]
    let p = m.blk.pv[b]
    let q = m.blk.nx[b]
    if p < 0 { m.fun.first[f] = q } else { m.blk.nx[p] = q }
    if q < 0 { m.fun.last[f] = p } else { m.blk.pv[q] = p }
    m.blk.nx[b] = 0 - 1
    m.blk.pv[b] = 0 - 1
}

// Types are pushed on the pool by the caller: params first, then results
fn fun_new(mut m: Ir, name: int, params: int, nparams: int, rets: int, nrets: int, attr: int) -> int {
    if m.fun.n == len(m.fun.name) {
        let n = m.fun.n * 2
        m.fun.name = wider(m.fun.name, n)
        m.fun.first = wider(m.fun.first, n)
        m.fun.last = wider(m.fun.last, n)
        m.fun.params = wider(m.fun.params, n)
        m.fun.nparams = wider(m.fun.nparams, n)
        m.fun.rets = wider(m.fun.rets, n)
        m.fun.nrets = wider(m.fun.nrets, n)
        m.fun.attr = wider(m.fun.attr, n)
    }
    let f = m.fun.n
    m.fun.n = f + 1
    m.fun.name[f] = name
    m.fun.first[f] = 0 - 1
    m.fun.last[f] = 0 - 1
    m.fun.params[f] = params
    m.fun.nparams[f] = nparams
    m.fun.rets[f] = rets
    m.fun.nrets[f] = nrets
    m.fun.attr[f] = attr
    while m.fun_of.n <= name { ints_push(m.fun_of, 0) }
    m.fun_of.d[name] = f + 1
    m.curfn = f
    return f
}

fn fun_find(m: Ir, name: int) -> int {
    if name >= m.fun_of.n { return 0 - 1 }
    return m.fun_of.d[name] - 1
}

fn site_new(mut m: Ir, kind: int, file: int, line: int, col: int, text: int) -> int {
    ints_push(m.sites.file, file)
    ints_push(m.sites.line, line)
    ints_push(m.sites.col, col)
    ints_push(m.sites.text, text)
    ints_push(m.sites.left, 0)
    ints_push(m.sites.right, 0)
    ints_push(m.sites.shape, 0)
    return ints_push(m.sites.kind, kind)
}

// Bytes stand in m.bytes from start; addresses inside are added with dat_ptr right afterwards
fn dat_add(mut m: Ir, name: int, align: int, start: int, size: int, mode: int) -> int {
    ints_push(m.dat.align, align)
    ints_push(m.dat.start, start)
    ints_push(m.dat.size, size)
    ints_push(m.dat.mode, mode)
    ints_push(m.dat.rel, m.pool.n)
    ints_push(m.dat.nrel, 0)
    return ints_push(m.dat.name, name)
}

// The eight bytes at offset `at` of the data added last hold the address of `name`
fn dat_ptr(mut m: Ir, at: int, name: int) {
    ints_push(m.pool, at)
    ints_push(m.pool, name)
    m.dat.nrel.d[m.dat.nrel.n - 1] += 1
}

// ---- operands ------------------------------------------------------------------------
fn op_flags(m: Ir, v: int) -> int { return m.ops.flags[m.ins.op[v]] }
fn is_term(m: Ir, v: int) -> bool { return (m.ops.flags[m.ins.op[v]] & 4) != 0 }

// Number of value operands, and each of them. Works for every operation.
fn n_uses(m: Ir, v: int) -> int {
    let n = m.ops.operands[m.ins.op[v]]
    return if n < 4 { n } else { m.ins.b[v] }
}

fn use_at(m: Ir, v: int, i: int) -> int {
    let n = m.ops.operands[m.ins.op[v]]
    if n == 5 { return m.pool.d[m.ins.a[v] + 2 * i + 1] }
    if n == 4 { return m.pool.d[m.ins.a[v] + i] }
    if i == 0 { return m.ins.a[v] }
    if i == 1 { return m.ins.b[v] }
    return m.ins.c[v]
}

fn set_use(mut m: Ir, v: int, i: int, to: int) {
    let n = m.ops.operands[m.ins.op[v]]
    if n == 5 {
        m.pool.d[m.ins.a[v] + 2 * i + 1] = to
    } else if n == 4 {
        m.pool.d[m.ins.a[v] + i] = to
    } else if i == 0 {
        m.ins.a[v] = to
    } else if i == 1 {
        m.ins.b[v] = to
    } else {
        m.ins.c[v] = to
    }
}

// Replacing a value: uses are redirected when somebody asks through resolve
fn replace_with(mut m: Ir, v: int, by: int) { m.ins.fwd[v] = by }

fn resolve(mut m: Ir, v: int) -> int {
    if v < 0 { return v }
    mut r = v
    while m.ins.fwd[r] != r { r = m.ins.fwd[r] }
    mut p = v
    while m.ins.fwd[p] != r {
        let q = m.ins.fwd[p]
        m.ins.fwd[p] = r
        p = q
    }
    return r
}

fn resolve_uses(mut m: Ir, v: int) {
    let n = n_uses(m, v)
    mut i = 0
    while i < n {
        let u = use_at(m, v, i)
        if u >= 0 {
            if m.ins.fwd[u] != u { set_use(m, v, i, resolve(m, u)) }
        }
        i += 1
    }
}

// Successors of a block
fn n_succ(m: Ir, b: int) -> int {
    let t = m.blk.last[b]
    if t < 0 { return 0 }
    let op = m.ins.op[t]
    if op == O_BR() { return 2 }
    if op == O_JMP() { return 1 }
    if op == O_SWITCH() { return m.ins.x[t] + 1 }
    return 0
}

fn succ_at(m: Ir, b: int, i: int) -> int {
    let t = m.blk.last[b]
    let op = m.ins.op[t]
    if op == O_SWITCH() {
        if i == m.ins.x[t] { return m.ins.c[t] }
        return m.pool.d[m.ins.b[t] + 2 * i + 1]
    }
    if i == 0 { return m.ins.b[t] }
    return m.ins.c[t]
}

fn set_succ(mut m: Ir, b: int, i: int, to: int) {
    let t = m.blk.last[b]
    if m.ins.op[t] == O_SWITCH() {
        if i == m.ins.x[t] { m.ins.c[t] = to } else { m.pool.d[m.ins.b[t] + 2 * i + 1] = to }
    } else if i == 0 {
        m.ins.b[t] = to
    } else {
        m.ins.c[t] = to
    }
}
