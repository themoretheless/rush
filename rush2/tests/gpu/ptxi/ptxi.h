// Interpreter of PTX for tests on machines without a card of NVIDIA. It accepts the part of PTX that compiler/ptx.r
// writes and a little more (what LLVM writes for small kernels), and it is strict: types of registers, sizes of
// operands, state spaces, required and forbidden rounding, versions of the language and of the target, reserved words,
// registers that are read before they are written. A mistake that passes here is found only by somebody with a card.
#ifndef PTXI_H
#define PTXI_H
#include <stddef.h>
#include <stdint.h>

typedef struct PtxModule PtxModule;
typedef struct PtxEntry PtxEntry;

// Device memory, given by whoever uses the interpreter
typedef struct {
    void *user;
    // Host pointer of the object that contains the address, its first address and its end; 0 = nothing there
    uint8_t *(*find)(void *user, uint64_t address, int write, uint64_t *low, uint64_t *high);
    // Memory for a variable of the module
    uint64_t (*alloc)(void *user, uint64_t size, uint64_t align, uint8_t **host);
} PtxMemory;

typedef struct {
    uint32_t grid[3], block[3];
    const uint8_t *params;          // laid out as ptx_param says
    PtxMemory mem;
    uint64_t seed;                  // not 0: threads of a block run in random order and are interrupted anywhere
    uint64_t max_steps;             // instructions of one block, 0 = 2^40
    int unaligned;                  // 1 = addresses need no alignment, as in the interpreter of RIR
    char err[600];
    uint64_t close;                 // f32 results a hair below the smallest normal number, see flush_ in ptxi_run.c
    uint64_t issued, executed;      // instructions for groups of threads and for threads: how well threads stay together
} PtxLaunch;

// 0 and a message in log when the text is not valid. sm = number of the card (80, 90, ...)
PtxModule *ptx_load(const char *text, size_t size, int sm, const PtxMemory *mem, char *log, size_t log_size);
void ptx_free(PtxModule *m);
PtxEntry *ptx_entry(PtxModule *m, const char *name);
PtxEntry *ptx_entry_at(PtxModule *m, int i);
const char *ptx_entry_name(PtxEntry *e);
int ptx_params(PtxEntry *e, uint32_t *bytes);
void ptx_param(PtxEntry *e, int i, uint32_t *offset, uint32_t *size);
int ptx_run(PtxEntry *e, PtxLaunch *l);      // 0 = done
#endif
