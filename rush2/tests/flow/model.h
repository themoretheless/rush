// Tests of the memory analysis (compiler/flow*.r): a small typed language, its translation into traces, a machine that runs a program once
// with value semantics (every share and move copies everything) and once with the answers of the solver, a generator, a reducer.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <stdarg.h>
#include <unistd.h>
#include <stddef.h>

typedef int64_t I;

// ---- flags, kinds and answers of compiler/mt.r ----
enum { MV_OWN = 1, MV_SEE = 2, MV_RES = 4, MF_LOOK = 8, MF_THRU = 16, MF_EACH = 32, MF_OUT = 64, MF_ADDR = 128, MF_KEEP = 256, MF_BELOW = 512,
       MF_MUT = 1024, MF_PART = 2048, MF_FLAT = 4096, MF_SHORT = 8192, MF_TASK = 16384, MF_ONLY = 32768 };
enum { MR_TASK = -1, MR_STATIC = -2, MR_D = -3, MR_P0 = -16, MR_S0 = -1048576 };

// ---- types ----
enum { T_INT, T_STR, T_STRING, T_LIST, T_RUN, T_STRUCT };
typedef struct { int kind, elem, nf, ft[8], off[8], words, own, see, parts, big; char fn[8][16], name[24]; } Type;
extern Type ty[64];
extern int nty;
enum { INT = 0, STR = 1, STRING = 2 };
int type_of(int kind, int elem);
const char *type_name(int t);
void types_reset(void);
void type_finish(int t);

// ---- programs ----
enum { E_INT, E_TEXT, E_PLACE, E_SLICE, E_LIST, E_STRUCT, E_CALL, E_POP, E_FMT };
enum { ST_FIELD, ST_ELEM };
enum { IX_RANDOM, IX_CONST, IX_COUNTER };
typedef struct { int k, f, ik, iv; } Step;
typedef struct Expr Expr;
struct Expr { int k, t, var, ns, fn, val, n; Step st[6]; Expr *x[8]; };
enum { S_LET, S_ASSIGN, S_PUSH, S_ADD, S_BITS, S_CLEAR, S_EXCL, S_USE, S_IF, S_LOOP, S_FOR, S_FORMUT, S_BREAK, S_CONTINUE, S_RETURN, S_CALL, S_REGION, S_SPAWN, S_JOIN, S_SCOPE };
typedef struct Block Block;
typedef struct { int k, line, var, flag; Expr *pl, *e; Block *b1, *b2; } Stmt;
struct Block { int n, cap; Stmt **s; };
enum { PAR = 4 };                         // Stmt.flag of a loop: its rounds run at the same time
enum { V_LOCAL, V_READ, V_MUT, V_EXCL, V_ELEM, V_COUNTER, V_TASK };
typedef struct { char name[16]; int t, kind, addr; } Var;
typedef struct { char name[16]; int np, ret, nv, closed, line; Var v[80]; Block *body; } Fn;
typedef struct { int nf; Fn *f[12]; int opts; } Prog;
extern Prog prog;
void *mem(size_t n);
void mem_reset(void);
Block *block_new(void);
void block_add(Block *b, Stmt *s);
Stmt *stmt_new(int k);
Expr *expr_new(int k, int t);
int type_after(const Fn *f, const Expr *e, int steps);

void print_prog(FILE *o);
extern void (*print_mark)(FILE *o, int line);
int parse_prog(const char *text);
void generate(uint64_t seed);
uint64_t rnd64(void);
int rnd(int n);
void rnd_seed(uint64_t s);

// ---- code of the machine ----
enum { I_DEF, I_TEXT, I_LIST, I_GET, I_SET, I_APPEND, I_ADDTEXT, I_BITS, I_CLEAR, I_USE, I_DROP, I_EXCL, I_CALL, I_RET, I_JMP, I_MAYBE, I_EACH, I_ENTER, I_ROUND,
       I_LEAVE, I_RAND, I_READINT, I_SHRINK, I_SPAWN, I_AWAIT, I_PAR, I_COUNT };
typedef struct { int k, f, slot, t; } RStep;            // field: offset in words; element: slot of the index or -1 = the last one; t: type behind it
typedef struct { int who, n, t0; RStep st[8]; } RPlace; // who >= ALIAS: exclusive alias; t0: its type
typedef struct { int op, line, pt, fl, t, st, a, b, c, n; RPlace d, s; RPlace arg[6]; int af[6], at[6]; } Ins;
enum { ALIAS = 1 << 20 };
typedef struct { Ins *c; int n, cap, nv, na, ns, nslot, npt; int vt[400], va[400], vs[400]; int skind[200], sup[200]; int res; } Code;
extern Code code[24];                     // instances: the functions, then closed variants of some
extern int ninst, inst_fn[24], inst_closed[24];
extern char *trace;
extern int ntrace;
void lower_prog(void);

// ---- answers ----
typedef struct { int how, reg, giv, tmp, clr; } Ans;
extern Ans *ans[24];
extern int nerr, err_kind[64], err_line[64];
int read_answers(const char **p);

// ---- runs ----
typedef struct { int fail, line, steps, copies, words, cut; char msg[160]; int nlog; uint64_t log[4000]; int lline[4000]; I peak, left; } Run;
void run_prog(Run *r, int reference, uint64_t seed);
extern int trace_run;
