// What stands inside of the compiler besides its code: the runtime as an archive for executables, and the library. tools/parts.sh
// names the files with -D
.section __TEXT,__const
.macro INSIDE name, file
.p2align 4
.globl _\name
.globl _\name\()_end
_\name:
    .incbin "\file"
_\name\()_end:
.byte 0
.endm
#ifdef RUNTIME
INSIDE rush_runtime, RUNTIME
#endif
#ifdef RUNTIME_LINUX
INSIDE rush_runtime_linux, RUNTIME_LINUX
#endif
#ifdef RUNTIME_WINDOWS
INSIDE rush_runtime_windows, RUNTIME_WINDOWS
#endif
#ifdef VALUES
INSIDE rush_values, VALUES
#endif
#ifdef TABLES
INSIDE rush_tables, TABLES
#endif
#ifdef HOME
INSIDE rush_home, HOME
#endif
#ifdef LIBRARY
INSIDE rush_std, LIBRARY
#endif
