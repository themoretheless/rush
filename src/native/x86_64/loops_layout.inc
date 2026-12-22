// Loops with their values in registers. The one-pass generator compiles a
// loop first and reports every error. If the loop turns out to be nothing
// but scalar and buffer arithmetic, its tokens are read twice more: once to
// count how often each variable is used, once to write code that keeps the
// most used ones in registers. That code then takes the place of the first
// version. Anything unknown leaves the first version as it is (Lx_bail).
//
//   loops_layout.inc  state, operands
//   loops_emit.inc    instruction encoding, registers, jumps
//   loops_expr.inc    expressions
//   loops.inc         statements, allocation, replacement
//
// rbx = state, r14 = token, r15 = output, r12d = type of an operand.
// Generated code: rax, rcx, rdx, xmm0 and xmm1 are scratch. A loop taken
// here calls nothing, so every other register can be borrowed from the
// surrounding code, r9-r11 and r13 included, and is given back on the way
// out and before a fault.

// An operand is eax = kind, rdx = payload, r12d = TY_INT or TY_FLOAT
#define K_IMM 0                 // 64 bits
#define K_REG 1                 // number of an integer or xmm register
#define K_MEM 2                 // frame slot
#define K_FLAGS 3               // condition code of a comparison just emitted
#define K_JUMP 4                // jumps when true << 32 | jumps when false
#define K_SAVED 5               // pending left operand, becomes K_MEM after RHS

#define X_INTS 11
#define X_FLOATS 14
#define X_FRAME_SLOTS 64        // Lprologue reserves 512 bytes

// Condition codes are those of jcc and setcc. Equality of floats takes two.
#define CC_FEQ 16
#define CC_FNE 17

// Values that can live in a register
#define V_DATA 64               // first element of the buffer in slot v - 64
#define V_LEN 128               // its length; allocated together with V_DATA
#define V_COUNT 192
#define V_NONE 0xff

#define X_SP 0                  // stack of the attempt
#define X_TOKEN 8               // the loop
#define X_CODE 16               // first version
#define X_CODE_END 24
#define X_TOKEN_END 32
#define X_LIVE 40               // locals with a value in front of the loop
#define X_FRESH 48
#define X_WRITTEN 56            // slots assigned in the loop
#define X_BREAK 64              // jumps out of the innermost loop
#define X_CONTINUE 68
#define X_FAULT 72              // jumps to the division fault
#define X_DEAD 76
#define X_SHIFT 80              // log2 of the weight of one use
#define X_NSLOTS 84
#define X_IFREE 88              // free temporaries
#define X_FFREE 92
#define X_ITEMPS 96             // registers that are temporaries at all
#define X_FTEMPS 100
#define X_IUSED 104             // most temporaries in use at once
#define X_FUSED 108
#define X_SAVED 112             // registers the loop borrows
#define X_OP 116
#define X_L 120                 // left operand: kind, type, payload
#define X_R 136
#define X_PRODUCT 152           // output position after a bare a*b
#define X_PSTART 160            // and before it
#define X_PMASK 168
#define X_PTYPES 172
#define X_PL 176                // its operands
#define X_PR 192
#define X_WEIGHT 208            // u32[V_COUNT]
#define X_REG (X_WEIGHT + 4*V_COUNT)
#define X_PREFER (X_REG + V_COUNT)       // register + 1 a result is wanted in
#define X_PREFER_FLOAT (X_PREFER + 4)
#define X_PINS (X_PREFER + 8)            // temporaries that hold arguments
#define X_PINS_FLOAT (X_PINS + 4)
// A function written out in place of its call. Its parameters are operands.
#define X_INLINE (X_PINS + 8)            // parameters + 1 while its body is read
#define X_ARGS (X_INLINE + 8)
#define ARG_LIMIT 4
#define ARG_NAME 0
#define ARG_KIND 8
#define ARG_TYPE 12
#define ARG_VALUE 16
#define ARG_SIZE 24
#define X_CALLS (X_ARGS + ARG_LIMIT*ARG_SIZE)   // 1 = a function was written out
#define X_FUSED_CODE (X_CALLS + 4)       // 1 = the code needs FMA3
#define X_FIXUPS (X_CALLS + 8)           // relocations in front of the loop
#define X_SPILL_TOP (X_FIXUPS + 4)       // first saved slot, -1 before retry
#define X_REFS (X_CALLS + 16)            // slots whose references are checked
#define X_END (X_CALLS + 24)
#define X_SIZE ((X_END + 15) & -16)
#define O_KIND 0
#define O_TYPE 4
#define O_VALUE 8

// Opcode in the low byte, then what surrounds it
#define OP_W 0x100
#define OP_0F 0x200
#define OP_66 0x400
#define OP_F2 0x800
#define OP_F3 0x1000
#define OP_LOAD (OP_W|0x8b)
#define OP_STORE (OP_W|0x89)
#define OP_FLOAD (OP_F2|OP_0F|0x10)
#define OP_FSTORE (OP_F2|OP_0F|0x11)
#define ALU_ADD 0
#define ALU_AND 4
#define ALU_SUB 5
#define ALU_XOR 6
#define ALU_CMP 7

#define X_FEATURES (4|RX_DEBUG|RX_LOCKED|RX_TOOLS|RX_VIEWS|RX_LEASE|RX_TRACK)
