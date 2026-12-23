// Shared by the parts of the interpreter: types, decoded instructions
#ifndef PTXI_IN_H
#define PTXI_IN_H
#include "ptxi.h"

// Types: kind and width. A predicate has the width 1
enum { K_NONE, K_PRED, K_B, K_U, K_S, K_F, K_BF };
typedef uint16_t Ty;
#define TY(kind, bits) ((Ty)((kind) * 256 + (bits)))
#define TK(t) ((t) >> 8)
#define TB(t) ((t) & 255)

enum { SP_GENERIC, SP_GLOBAL, SP_CONST, SP_SHARED, SP_LOCAL, SP_PARAM };

enum Op {
    I_BAD, I_BRA, I_BRX, I_EXIT, I_TRAP,                    // control, up to here
    I_ADD, I_SUB, I_MULLO, I_MULHI, I_MULWIDE, I_MADLO, I_MADHI, I_MADWIDE, I_DIV, I_REM, I_ABS, I_NEG, I_MIN, I_MAX,
    I_POPC, I_CLZ, I_BREV, I_AND, I_OR, I_XOR, I_NOT, I_SHL, I_SHR, I_SHFL, I_SHFR, I_SHFLC, I_SHFRC, I_PRMT, I_BFE, I_BFI,
    I_SETP, I_SELP, I_MOV, I_SPLIT, I_JOIN, I_SREG,
    I_FMA, I_SQRT, I_RCP, I_CVT, I_TOGENERIC, I_TOLOCAL,
    I_LD, I_ST, I_ATOM, I_CAS, I_FENCE, I_COPYSIGN
};

enum { R_NONE, R_RN, R_RZ, R_RM, R_RP, R_RNI, R_RZI, R_RMI, R_RPI };
enum { CC_EQ, CC_NE, CC_LT, CC_LE, CC_GT, CC_GE, CC_EQU, CC_NEU, CC_LTU, CC_LEU, CC_GTU, CC_GEU, CC_NUM, CC_NAN };
enum { AT_ADD, AT_MIN, AT_MAX, AT_AND, AT_OR, AT_XOR, AT_EXCH };

typedef struct {
    uint8_t op, sub, rnd, space, neg, ftz;       // sub: comparison, atomic operation, number of a special register
    Ty ty, ty2;                             // types of the operation: result, source
    Ty dreg, sreg;                          // types of the registers where they may be wider
    int32_t d, a, b, c, d2;                 // places of registers, -1 = none
    int32_t guard;                          // -1 or the predicate
    int64_t off;                            // offset of an address, or the address itself when a < 0
    int32_t target;                         // of a jump; first of its targets in Entry.targets
    int32_t count;
    int32_t line;
} Ins;

typedef struct { char *name; uint64_t offset, size, align; int space; uint64_t addr; } Var;

struct PtxEntry {
    char *name;
    Var *param; int nparam; uint32_t param_bytes;
    Var *local; int nlocal; uint32_t local_bytes;
    Ins *code; int ncode;
    int32_t *targets; int ntargets;
    uint64_t *imm; int32_t *imm_at; Ty *imm_ty; int nimm;       // numbers in the text live in registers of their own
    uint32_t reg_bytes;                                         // of all registers of one thread
};

struct PtxModule {
    PtxEntry *entry; int nentry;
    Var *global; int nglobal;
};
#endif
