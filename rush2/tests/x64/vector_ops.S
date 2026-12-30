// Use the runtime operations with Mach-O symbol names for the test loader.
.intel_syntax noprefix
.text
.macro FUNC name
.globl _\name
_\name:
.endm
#include "../../runtime/x64/vector_ops.inc"
