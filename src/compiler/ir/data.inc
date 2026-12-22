// =========================================================================
// Loop backend. The single-pass generator compiles a loop first; if every
// construct in it is a scalar, buffer, array or structure operation, a
// structure literal or a plain call of a function of the program, the same
// tokens are read again into an SSA graph and the loop is replaced by code
// with values kept in registers. Anything else leaves the first version
// untouched.
//
//   graph.inc     nodes, folding, value numbering
//   blocks.inc    blocks, edges, phis, loops
//   expr.inc      expressions -> nodes
//   stmt.inc      statements -> blocks
//   optimize.inc  liveness, instruction selection, code motion
//   regalloc.inc  linear order, live intervals, registers
//   spill.inc     values that give their register up
//   versions.inc  loops without bounds checks, loops on vectors
//   arm64.inc     machine words
//   driver.inc    eligibility, replacement, fallback
//
// x28 = state, x27 = node table, x19 = RushComp*. Every other file of the
// compiler sees only .Lir_loop.
// =========================================================================

// State (x28), one page
#define IR_SP                   0       // sp of the attempt, .Lir_bail unwinds to it
#define IR_NNODES               8
#define IR_NBLOCKS              16
#define IR_NSNAPS               24
#define IR_NEDGES               32
#define IR_NPHIOPS              40
#define IR_NLOOPS               48
#define IR_CURBLK               56
#define IR_LOOP                 64      // innermost open loop, 0 = none
#define IR_SCOPE0               72      // locals that existed before the loop
#define IR_JT                   80      // edge lists of an IR_JUMP result
#define IR_JF                   88
#define IR_FMUL                 96      // 1 when the last factor chain ended in a float '*'
#define IR_BRK                  104     // pending edges of the innermost loop
#define IR_CONT                 112
#define IR_ASSIGNED             120     // slots written anywhere in the nest
#define IR_LIVEOUT              128     // slots whose final value must reach their home
#define IR_ENDBLK               136     // block that falls out of the nest, 0 = none
#define IR_NFIX                 144
#define IR_NSTUBS               152
#define IR_POOL                 160     // allocatable registers: int, then float
#define IR_KEEP                 176     // registers a pending loop value wants back
#define IR_NMOVES               192
#define IR_TRAP                 200     // pending div-by-zero branches exist
#define IR_VERSIONS             208     // 1 when some loop has a fast version (pairs with IR_TRAP)
#define IR_POS_END              216     // token index one past the loop
#define IR_DECLARED             224     // slots that have been given a value
#define IR_CHECKS               232     // latest null check
#define IR_ORIGINAL             240     // loop whose original version is being written
#define IR_STOP                 248     // block the current pass ends in front of
#define IR_OWNER                256     // u16[64]: node holding each register (32 int, 32 float)
#define IR_MOVES                384     // 16B records: dst, src, kind, imm
#define IR_CALLSEQ              1920    // COMP_CALL_SEQ before the first pass compiled the nest
#define IR_NCALLS               1928
#define IR_SAVED                1936    // 1 = the nest borrows x21..x26 and gives them back
#define IR_NARGS                1944    // parameters + 1 while a called function is written out in place
#define IR_INLINED              1952    // functions written out in place in this attempt
#define IR_ATTEMPT              1960    // ATTEMPT_* flags of this attempt
#define ATTEMPT_NOINLINE        1       // every call stays a call
#define ATTEMPT_BORROW          2       // x21..x26 join the pool of a nest outside a function
#define ATTEMPT_SPILL           4       // values may wait in stack slots of the nest
#define IR_SHORT                1968    // 1 = the attempt ran out of integer registers
#define IR_SPILLED              1976    // 1 = some value gave its register up
#define IR_SPILL_SLOTS          1984    // stack slots in use
#define IR_SPILL_SLOT           1992    // slot of the value being spilled, -1 = made again
#define IR_SPILL_CHEAP          2000    // .Lsp_cheap of that value
#define IR_SPILL_NODE           2008    // the node that stands for its slot, 0 = none yet
#define IR_PUSHED               2016    // words a call has pushed below the stack slots
#define IR_CUR                  2048    // u16[80]: value of every slot at this point
#define IR_CALLS                2304    // u16[IR_MAX_CALLS]: the calls of the nest
#define IR_ARGS                 3328    // LocalEntry[IR_MAX_ARGS]; LOC_SLOT_OFF = the argument's node

#define IR_NODES                0x1000
#define IR_BLOCKS               0x41000
#define IR_SNAPS                0x51000
#define IR_EDGES                0x65000
#define IR_PHIOPS               0x69000
#define IR_HASH                 0x71000
#define IR_LOOPS                0x72000
#define IR_FIX                  0x73000
#define IR_STUBS                0x77000
#define IR_STACK                0x7B000 // u16 worklist
#define IR_OUT                  0x80000 // machine words, up to IR_BYTES
#define IR_BYTES                0x100000

#define IR_MAX_NODES            4096
#define IR_MAX_BLOCKS           1024
#define IR_MAX_SNAPS            512
#define IR_MAX_EDGES            2048
#define IR_MAX_PHIOPS           16384
#define IR_MAX_LOOPS            128
#define IR_MAX_FIX              2048
#define IR_MAX_STUBS            1024
#define IR_MAX_MOVES            96
#define IR_MAX_CALLS            512
#define IR_MAX_ARGS             8       // x0..x7, two words of u16 node ids or type tags
#define IR_INLINE_TOKENS        48      // longest expression written out in place of a call
#define IR_HASH_SIZE            2048
#define IR_SNAP_SIZE            160

// Slots of IR_CUR past the 64 locals
#define IR_SLOT_MEM             64      // version of buffer memory
#define IR_SLOT_FIELDS          65      // version of structure memory
#define IR_SLOT_TMP             66      // value of a materialized && / ||
#define IR_NSLOTS               67

// Node, 64 bytes. The first word is compared as a whole by value numbering.
#define N_OP                    0       // u8 IR_*
#define N_TY                    1       // u8 IR_T_*
#define N_AUX                   2       // u8 condition, element kind or shift
#define N_FLAGS                 3       // u8 NF_*, zero while the graph is built
#define N_BLK                   4       // u16
#define N_USES                  6       // u16
#define N_A                     8       // u16 operands; the four are compared as one u64
#define N_B                     10
#define N_C                     12
#define N_D                     14
#define N_IMM                   16      // u64
#define N_HNEXT                 24      // u16 hash chain
#define N_FWD                   26      // u16 replacement of a redundant phi
#define N_NEXT                  28      // u16 next node (or phi) of the block
#define N_HINT                  30      // u16 phi this value flows into
#define N_REG                   32      // u8
#define N_PREF                  33      // u8 wanted register + 1
#define N_EARLY                 34      // u16
#define N_LATE                  36      // u16
#define N_START                 40      // u32 live interval
#define N_END                   44      // u32
#define N_E                     48      // u16 arguments 5..8 of a call, zero for every other node
#define N_H                     (N_E + 6)
#define N_SIZE_LOG2             6

#define NF_LIVE                 1
#define NF_SELECTED             2       // N_IMM already holds instruction bits
#define NF_DIRECT               4       // the null check runs before this read
#define NF_INRANGE              8       // the guard of the loop covers this access
#define NF_GUARD                16      // the guard computes this node as well
#define NF_SPILLED              32      // gave its register up, or reads such a value back

#define REG_NONE                0xFF    // N_REG before allocation

#define IR_T_INT                0
#define IR_T_FP                 1
#define IR_T_MEM                2

// Block, 64 bytes
#define B_TERM                  0       // u8 BT_*
#define B_DEAD                  1       // u8 no path reaches it
#define B_PINS                  2       // u16 nodes with an effect or a memory read
#define B_IDOM                  4       // u16
#define B_DDEPTH                6       // u16 depth in the dominator tree
#define B_LOOP                  8       // u16
#define B_LDEPTH                10      // u16 loop nesting
#define B_COND                  12      // u16 compare of BT_BR, value of BT_RET
#define B_NPRED                 14      // u16
#define B_T                     16      // u16 successor, then its predecessor index
#define B_TI                    18
#define B_F                     20      // u16 successor when the compare is false
#define B_FI                    22
#define B_PHIS                  24      // u16
#define B_HEAD                  26      // u16 scheduled nodes
#define B_TAIL                  28      // u16
#define B_GUARD                 30      // u16 loop whose guard ends this block
#define B_START                 32      // u32 linear positions
#define B_END                   36      // u32
#define B_WORD                  40      // u32 code word of the first instruction
#define B_SLOW                  44      // u32 the same in the original version of a fast loop

#define BT_NONE                 0
#define BT_JMP                  1
#define BT_BR                   2
#define BT_RET                  3
#define BT_END                  4

// Edge, 8 bytes: a terminator whose successor is not known yet
#define E_BLK                   0       // u16
#define E_WHICH                 2       // u16 0 = B_T, 4 = B_F
#define E_SNAP                  4       // u16
#define E_NEXT                  6       // u16

// Loop, 32 bytes
#define L_PARENT                0       // u16
#define L_HEAD                  2       // u16 first and last block
#define L_LAST                  4       // u16
#define L_VARIES                6       // u16 1 when a test in the loop can change
#define L_NODE0                 8       // u16 first node created inside
#define L_FAST                  10      // u16 FAST_* bits (ir/versions.inc)
#define L_IND                   12      // u16 phi of the loop variable
#define L_END                   14      // u16 its limit, 0 = L_ENDIMM
#define L_STEP                  16      // u16
#define L_BIAS                  18      // u16 1 = stays below the limit, 0 = may reach it
#define L_ENDIMM                24      // i64

// Operations. Most are one instruction, see .Lia_words.
#define IR_CONST                1
#define IR_FCONST               2
#define IR_LIVEIN               3       // imm = slot
#define IR_PHI                  4       // imm = first operand in IR_PHIOPS, aux = count, A = slot
#define IR_ADD                  5
#define IR_SUB                  6
#define IR_MUL                  7
#define IR_DIV                  8
#define IR_AND                  9
#define IR_OR                   10
#define IR_XOR                  11
#define IR_SHL                  12
#define IR_SAR                  13
#define IR_SHLI                 14      // aux = shift
#define IR_SARI                 15
#define IR_SHRI                 16
#define IR_DIVP2                17      // aux = log2 of the divisor
#define IR_MODP2                18
#define IR_IABS                 19
#define IR_ICMP                 20      // aux = condition
#define IR_FCMP                 21
#define IR_SELECT               22      // A = compare, B when true, C when false
#define IR_HDR                  23      // A = buffer, aux = BUF_DATA_OFF or BUF_LEN_OFF
#define IR_LOAD                 24      // A data, B length, C index, imm memory, aux kind
#define IR_FIELD                25      // A structure, aux number, imm memory | null check << 16
#define IR_STORE                26      // A data, B length, C index, D value, aux kind
#define IR_PUT                  27      // A structure, B value, aux number, imm memory before
#define IR_NULLCHK              28      // A pointer, imm next check
#define IR_DIVCHK               29      // A = divisor
#define IR_CALL                 30      // A..H = arguments, aux = how many, imm = specialization
#define IR_CALL_NEW             0x8000000000000000  // in imm: allocate a structure of imm fields instead
#define IR_CALL_LEAF            0x4000000000000000  // in imm: row imm of .Lleaves (ir/leaf.inc)
#define IR_FADD                 31
#define IR_FSUB                 32
#define IR_FMUL_                33
#define IR_FDIV                 34
#define IR_FSQRT                35
#define IR_FMADD                36      // C + A * B
#define IR_FMSUB                37      // C - A * B
#define IR_FNEG                 38
#define IR_FABS                 39
#define IR_ITOF                 40
#define IR_FTOI                 41
// Produced by instruction selection only
#define IR_ADDI                 42
#define IR_SUBI                 43
#define IR_ANDI                 44
#define IR_ORI                  45
#define IR_XORI                 46
#define IR_MVN                  47      // B = operand
#define IR_MADD                 48      // C + A * B
#define IR_MSUB                 49      // C - A * B
#define IR_MULH                 50      // upper half of A * B, signed
// Produced by the register allocator only
#define IR_RELOAD               51      // imm = stack slot
#define IR_SPILL                52      // A = value, imm = stack slot
#define IR_NOPS                 53

// Element kinds of IR_LOAD / IR_STORE
#define EK_I64                  0
#define EK_F64                  1
#define EK_F32                  2
#define EK_U8                   3
#define EK_STR                  4       // bytes behind an inline length, only read
#define EK_REF                  5       // word of a T[]; out of range reads the word in front of the data
#define EK_FREF                 6       // the same for float[]
#define EK_VAL                  7       // structure kept in a T[] itself; never the kind of a node

#define IR_JUMP                 0x1000  // expression result is control flow: IR_JT / IR_JF

// Condition codes are the AArch64 ones: inverting the low bit negates them,
// for floats including the unordered case.
#define CC_EQ                   0
#define CC_NE                   1
#define CC_HI                   8
#define CC_MI                   4
#define CC_LS                   9
#define CC_GE                   10
#define CC_LT                   11
#define CC_GT                   12
#define CC_LE                   13

.macro IR_ENTER
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x23, [sp, #32]
    stp x24, x25, [sp, #48]
.endm

.macro IR_LEAVE
    ldp x24, x25, [sp, #48]
    ldp x22, x23, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
.endm

// The parser's own limit, but running out of stack only ends the attempt
.macro IR_STACK_GUARD
    ldr x17, [x19, #COMP_STACK_LIMIT]
    mov x16, sp
    cmp x16, x17
    b.lo .Lir_bail
.endm

// \ptr = address of node / block \id, an x register with a clean high half
.macro IR_NODE ptr, id
    add \ptr, x27, \id, lsl #N_SIZE_LOG2
.endm

// Visit both operand words in order when rewriting node ids. Uses x11.
.macro IR_NEXT_OPERAND off, ptr, again, done
    add \off, \off, #2
    cmp \off, #N_D
    b.ls \again
    cmp \off, #(N_D + 2)
    b.ne 97f
    ldr x11, [\ptr, #N_E]
    cbz x11, \done
    mov \off, #N_E
97:
    cmp \off, #N_H
    b.ls \again
.endm

.macro IR_BLOCK ptr, id
    add \ptr, x28, \id, lsl #6
    add \ptr, \ptr, #IR_BLOCKS
.endm

// "ls" when operation \reg happens exactly where it was written
.macro IS_PINNED reg
    sub w17, \reg, #IR_STORE
    cmp w17, #(IR_CALL - IR_STORE)
.endm

// "ls" when operation \reg reads memory that can be written
.macro IS_READ reg
    sub w17, \reg, #IR_LOAD
    cmp w17, #(IR_FIELD - IR_LOAD)
.endm

// Z set when \reg is one of the given values
.macro IS_ONE_OF reg, a, b, c, d, e
    cmp \reg, #\a
    b.eq 97f
    cmp \reg, #\b
.ifnb \c
    b.eq 97f
    cmp \reg, #\c
.endif
.ifnb \d
    b.eq 97f
    cmp \reg, #\d
.endif
.ifnb \e
    b.eq 97f
    cmp \reg, #\e
.endif
97:
.endm
