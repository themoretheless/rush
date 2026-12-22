#ifndef RUSH_OBJECT_FORMAT_INC
#define RUSH_OBJECT_FORMAT_INC

// Object conventions for standalone kernels with no OS calls.
#if defined(__ELF__)
#define RUSH_ENTRY(name) .globl name ; .type name,%function ; name:
#define RUSH_LOCAL_ENTRY(name) .globl name ; .hidden name ; .type name,%function ; name:
#define RUSH_ZERO_WORD(name) .local name ; .comm name,4,4
#define RUSH_CONST .section .rodata
#elif defined(__MACH__)
.macro RUSH_MACH_ENTRY symbol
    .globl \symbol
\symbol:
.endm
#define RUSH_ENTRY(name) RUSH_MACH_ENTRY _##name
#define RUSH_LOCAL_ENTRY(name) .private_extern _##name ; _##name:
#define RUSH_ZERO_WORD(name) .zerofill __DATA,__bss,name,4,2
#define RUSH_CONST .const
#else
#error Unsupported object format
#endif
#endif
